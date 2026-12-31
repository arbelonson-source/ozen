package com.arbelonson.ozen.core

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.buffer
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.launch

/**
 * Both directions of one connected call's sound, 16 kHz mono. Safe from
 * any thread: the caller's sound arrives from the network and the room's
 * from the microphone, neither on the main thread.
 *
 * What the caller says while nobody listens is kept, up to
 * [KEPT_SAMPLES], for the next [listen]. Captions can take many seconds to
 * load their model, or start over in the middle of a call, and the first
 * words of a call are the ones that say who it is.
 */
class CallSound(private val toCaller: (FloatArray) -> Unit = {}) {
    private val lock = Any()
    private var listener: Channel<FloatArray>? = null
    private val kept = ArrayDeque<FloatArray>()
    private var keptCount = 0
    private var finished = false
    private var open = false

    /**
     * Whether [sendRoom] reaches the caller. The line opens it once the
     * call is connected, and closes it for mute and at the end. Closed at
     * first.
     */
    var sendsRoom: Boolean
        get() = synchronized(lock) { open && !finished }
        set(value) = synchronized(lock) { open = value }

    /** What the microphone hears. Dropped unless [sendsRoom]. */
    fun sendRoom(samples: FloatArray) {
        // Under the lock: once the line has closed the microphone, not even
        // a chunk that was already on its way goes out.
        synchronized(lock) { if (open && !finished && samples.isNotEmpty()) toCaller(samples) }
    }

    /** What the caller says, as it arrives. */
    fun hear(samples: FloatArray) {
        if (samples.isEmpty()) return
        synchronized(lock) {
            if (finished) return
            if (listener?.trySend(samples)?.isSuccess == true) return
            kept.addLast(samples)
            keptCount += samples.size
            while (keptCount > KEPT_SAMPLES && kept.size > 1) keptCount -= kept.removeFirst().size
        }
    }

    /**
     * The caller's sound from here on, after whatever was kept. A new
     * listener takes over from the one before, whose flow ends. For one
     * collector.
     */
    fun listen(): Flow<FloatArray> {
        val channel = Channel<FloatArray>(AudioFanOut.DEFAULT_BUFFER_LIMIT, BufferOverflow.DROP_OLDEST)
        synchronized(lock) {
            listener?.close()
            kept.forEach { channel.trySend(it) }
            kept.clear()
            keptCount = 0
            listener = if (finished) null else channel
            if (finished) channel.close()
        }
        return flow {
            try {
                for (chunk in channel) emit(chunk)
            } finally {
                synchronized(lock) { if (listener === channel) listener = null }
            }
        }
    }

    /**
     * The listener stopped. Said at once rather than when its coroutine gets
     * round to ending: what the caller says in between would go to nobody.
     */
    fun stopListening() = synchronized(lock) {
        listener?.close()
        listener = null
    }

    /** The call is over: the listener's flow ends once it is read. */
    fun finish() = synchronized(lock) {
        finished = true
        listener?.close()
        listener = null
    }

    companion object {
        /** One minute. */
        const val KEPT_SAMPLES = 16_000 * 60
    }
}

/**
 * The microphone the caption pipeline gets when calls are possible. With
 * no call it hands everything to the real microphone and back unchanged.
 * In a call [startCapture] gives the caller's sound, [roomSound] is the
 * microphone, for the sound detector, and the microphone also goes to the
 * caller for as long as the call's [CallSound] lets it.
 *
 * A call goes on when captions don't: while their model loads, or when
 * they can't start at all. The caller still has to hear the person, so in
 * a call the microphone stays open here even while nobody captures.
 *
 * [enter] and [leave] are for [CallCaptions]. What [startCapture] gives
 * changes at the next [startCapture].
 */
class CallAudioSwitch(private val microphone: AudioCapturing) : AudioCapturing {
    private var call: CallSound? = null
    private var scope: CoroutineScope? = null
    private val capturing = MutableStateFlow(false)
    private var room: Channel<FloatArray>? = null

    // Open for the caller alone.
    private var holding: Job? = null

    /** The microphone is running, in a call or not. */
    val isCapturing: StateFlow<Boolean> get() = capturing
    val isInCall: Boolean get() = call != null

    // The microphone remembers what was here when a recording began, and a
    // late word that an old one was lost must not reach the newer captions:
    // so it gets the very callback, never a stand-in for the latest one.
    override var onCaptureLost: (() -> Unit)? = microphone.onCaptureLost
        set(value) {
            field = value
            if (holding == null) microphone.onCaptureLost = value
        }

    /** [scope] is the pipeline's: the microphone is read there. */
    fun enter(call: CallSound, scope: CoroutineScope) {
        this.call = call
        this.scope = scope
        if (!capturing.value) hold()
    }

    fun leave() {
        call = null
        if (holding != null) letGo()
    }

    override val availableInputs: List<AudioInputDescriptor> get() = microphone.availableInputs
    override val selectedInputUID: String? get() = microphone.selectedInputUID
    override val inputInUse: AudioInputDescriptor? get() = microphone.inputInUse
    override val capturingPlayback: Boolean get() = microphone.capturingPlayback
    override val inputLevel: Float get() = microphone.inputLevel
    override var onInputsChanged: (() -> Unit)? by microphone::onInputsChanged

    override fun silenceIsCall(): Boolean = microphone.silenceIsCall()

    override suspend fun requestPermission(): AudioPermission = microphone.requestPermission()

    override suspend fun prepareSession(preferredInputUID: String?) {
        microphone.prepareSession(preferredInputUID)
        if (call != null && !capturing.value) hold()
    }

    override fun selectInput(uid: String) = microphone.selectInput(uid)

    override fun refreshInputs() = microphone.refreshInputs()

    override val roomSound: Flow<FloatArray>? get() = room?.receiveAsFlow()

    override fun startCapture(): Flow<FloatArray> {
        val call = call
        if (call != null) return callerSound(call)
        letGoOfHold()
        return microphone.startCapture().also { capturing.value = true }
    }

    /**
     * The caller's chunks are tagged as playback: nothing but zeros from a
     * caller who is silent says nothing about the microphone.
     */
    override fun startTaggedCapture(): Flow<CapturedChunk> {
        val call = call
        if (call != null) return callerSound(call).map { CapturedChunk(it, playback = true) }
        letGoOfHold()
        return microphone.startTaggedCapture().also { capturing.value = true }
    }

    /**
     * For whoever wants the room and nothing else, call or no call: sound
     * alerts on their own, and a voice being enrolled.
     */
    override fun startRoomCapture(): Flow<FloatArray> {
        val call = call ?: return startCapture()
        return openMicrophone().map { chunk ->
            carry(chunk, call)
            chunk.samples
        }
    }

    override fun stopCapture() {
        letGo()
        hold()
    }

    private fun openMicrophone(): Flow<CapturedChunk> {
        letGoOfHold()
        return microphone.startTaggedCapture().also { capturing.value = true }
    }

    private fun hold() {
        val call = call ?: return
        val scope = scope ?: return
        lateinit var job: Job
        microphone.onCaptureLost = {
            if (holding === job) {
                letGo()
                hold()
            }
        }
        val source = try {
            microphone.startTaggedCapture()
        } catch (_: Exception) {
            microphone.onCaptureLost = onCaptureLost
            return
        }
        capturing.value = true
        job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                source.collect { carry(it, call) }
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
            }
            if (holding === job) {
                holding = null
                microphone.onCaptureLost = onCaptureLost
                capturing.value = false
            }
        }
        holding = job
        job.start()
    }

    private fun letGo() {
        call?.stopListening()
        letGoOfHold()
        microphone.stopCapture()
        capturing.value = false
        room?.close()
        room = null
    }

    private fun letGoOfHold() {
        val held = holding ?: return
        holding = null
        microphone.onCaptureLost = onCaptureLost
        held.cancel()
        microphone.stopCapture()
        capturing.value = false
    }

    // What another app plays, captioned in the microphone's place, is
    // nothing the person says to the caller.
    private fun carry(chunk: CapturedChunk, call: CallSound) {
        if (!chunk.playback) call.sendRoom(chunk.samples)
    }

    private fun callerSound(call: CallSound): Flow<FloatArray> {
        val source = openMicrophone()
        room?.close()
        val heard = Channel<FloatArray>(AudioFanOut.DEFAULT_BUFFER_LIMIT, BufferOverflow.DROP_OLDEST)
        room = heard
        val listening = call.listen()
        // The first read can bring a minute of what the caller said while
        // captions were getting ready, so the buffer is as long as theirs.
        return channelFlow {
            val pace = CallPace { trySend(it) }
            val caller = launch { listening.collect(pace::callerSaid) }
            try {
                source.collect { chunk ->
                    heard.trySend(chunk.samples)
                    carry(chunk, call)
                    pace.timePassed(chunk.samples.size)
                }
            } finally {
                caller.cancel()
                heard.close()
            }
        }.buffer(AudioFanOut.DEFAULT_BUFFER_LIMIT, BufferOverflow.DROP_OLDEST)
    }
}

/**
 * Keeps the caller's sound running at the pace of the microphone. A page
 * sends nothing while its connection stutters or once the call is over;
 * the speech engines finish a line at the silence after it, so without
 * this the caller's last words would never become a finished line.
 */
private class CallPace(private val out: (FloatArray) -> Unit) {
    private var quiet = 0

    @Synchronized
    fun callerSaid(samples: FloatArray) {
        quiet = 0
        out(samples)
    }

    @Synchronized
    fun timePassed(samples: Int) {
        quiet += samples
        if (quiet > GRACE) out(FloatArray(samples))
    }

    private companion object {
        /** How late the caller's sound may be before silence takes its place. */
        const val GRACE = 4_800
    }
}
