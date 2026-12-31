package com.arbelonson.ozen.core

import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.flow.flow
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
     * call is connected, and closes it for mute and at
     * the end. Closed at first.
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
 * [enter] and [leave] are for [CallCaptions]; they take effect at the next
 * [startCapture].
 */
class CallAudioSwitch(private val microphone: AudioCapturing) : AudioCapturing {
    private var call: CallSound? = null
    private val capturing = MutableStateFlow(false)
    private var room: Channel<FloatArray>? = null

    /** The microphone is running, in a call or not. */
    val isCapturing: StateFlow<Boolean> get() = capturing
    val isInCall: Boolean get() = call != null

    fun enter(call: CallSound) {
        this.call = call
    }

    fun leave() {
        call = null
    }

    override val availableInputs: List<AudioInputDescriptor> get() = microphone.availableInputs
    override val selectedInputUID: String? get() = microphone.selectedInputUID
    override val inputInUse: AudioInputDescriptor? get() = microphone.inputInUse
    override val capturingPlayback: Boolean get() = microphone.capturingPlayback
    override val inputLevel: Float get() = microphone.inputLevel
    override var onInputsChanged: (() -> Unit)? by microphone::onInputsChanged
    override var onCaptureLost: (() -> Unit)? by microphone::onCaptureLost

    override fun silenceIsCall(): Boolean = microphone.silenceIsCall()

    override suspend fun requestPermission(): AudioPermission = microphone.requestPermission()

    override suspend fun prepareSession(preferredInputUID: String?) = microphone.prepareSession(preferredInputUID)

    override fun selectInput(uid: String) = microphone.selectInput(uid)

    override fun refreshInputs() = microphone.refreshInputs()

    override val roomSound: Flow<FloatArray>? get() = room?.receiveAsFlow()

    override fun startCapture(): Flow<FloatArray> {
        endCall()
        val source = microphone.startCapture()
        capturing.value = true
        val call = call ?: return source
        return callerSound(call, source)
    }

    override fun startTaggedCapture(): Flow<CapturedChunk> {
        if (call != null) return super.startTaggedCapture()
        endCall()
        return microphone.startTaggedCapture().also { capturing.value = true }
    }

    override fun stopCapture() {
        microphone.stopCapture()
        capturing.value = false
        endCall()
    }

    private fun endCall() {
        room?.close()
        room = null
    }

    private fun callerSound(call: CallSound, source: Flow<FloatArray>): Flow<FloatArray> {
        val heard = Channel<FloatArray>(AudioFanOut.DEFAULT_BUFFER_LIMIT, BufferOverflow.DROP_OLDEST)
        room = heard
        val listening = call.listen()
        return channelFlow {
            val pace = CallPace { trySend(it) }
            val caller = launch { listening.collect(pace::callerSaid) }
            source.collect { chunk ->
                heard.trySend(chunk)
                call.sendRoom(chunk)
                pace.timePassed(chunk.size)
            }
            caller.cancel()
            heard.close()
        }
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
