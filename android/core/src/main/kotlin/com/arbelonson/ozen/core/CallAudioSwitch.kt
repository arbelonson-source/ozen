package com.arbelonson.ozen.core

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.buffer
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.flow.emptyFlow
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
class CallSound(
    private val now: () -> Long = System::nanoTime,
    private val toCaller: (FloatArray) -> Unit = {},
) {
    private val lock = Any()
    private var listener: Channel<FloatArray>? = null
    private val kept = ArrayDeque<FloatArray>()
    private var keptCount = 0
    private var finished = false

    // Since when the caller may hear the room; null while they may not.
    private var openSince: Long? = null

    /**
     * Whether [sendRoom] reaches the caller. The line opens it once the
     * call is connected, and closes it for mute and at the end. Closed at
     * first.
     */
    var sendsRoom: Boolean
        get() = synchronized(lock) { openSince != null && !finished }
        set(value) = synchronized(lock) { openSince = if (value) openSince ?: now() else null }

    /**
     * What the microphone heard, from [beganNanos] on by the clock of
     * [System.nanoTime]. Goes out only if [sendsRoom] was on when it was
     * recorded and still is: a piece can wait on its way here, and what was
     * said while muted must not go out once the mute is over. With null
     * nobody can say when it was recorded, so it stays here. True when it
     * went out.
     */
    fun sendRoom(samples: FloatArray, beganNanos: Long?): Boolean {
        // Under the lock: once the line has closed the microphone, not even
        // a chunk that was already on its way goes out.
        synchronized(lock) {
            val since = openSince ?: return false
            if (finished || samples.isEmpty() || beganNanos == null || beganNanos - since <= 0) return false
            toCaller(samples)
            return true
        }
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
 * A microphone can also deliver nothing but exact zeros, silenced by the
 * system or by a headset's own button, or nothing at all, when it could not
 * be opened. Then no alarm in the room is heard, and the caller hears
 * nothing. In a call the switch watches the room as the pipeline watches the
 * microphone otherwise, but what follows is different: captions come from
 * the caller and are fine, so they go on, while [roomIsSilent] says it and
 * the microphone is started over.
 *
 * Captions of another app's sound wait during a call: the room is what the
 * alerts and the caller need. They go on by themselves after it.
 *
 * [enter] and [leave] are for [CallCaptions]. What [startCapture] gives
 * changes at the next [startCapture].
 */
class CallAudioSwitch(private val microphone: AudioCapturing, silenceSeconds: Double = 8.0) : AudioCapturing {
    private var call: CallSound? = null
    private var scope: CoroutineScope? = null
    private val capturing = MutableStateFlow(false)
    private val reaching = MutableStateFlow(false)
    private var room: Channel<FloatArray>? = null
    private var callersPace: CallPace? = null

    // Open for the caller alone.
    private var holding: Job? = null

    // While captions capture in a call: has their microphone start again.
    private var restarts: Channel<Unit>? = null

    // Which start of the microphone counts: a late word that an earlier one
    // was lost changes nothing.
    private var start = Any()
    private var startingOver: Job? = null
    private var hasPrepared = false
    private var preferredInputUID: String? = null

    private val silence = AudioStallWatchdog(silenceSeconds = silenceSeconds)
    private var silentInput: AudioInputDescriptor? = null
    private var silentRounds = 0
    private var soundArrived = false
    private var secondsWithoutSound = 0
    private val silentRoom = MutableStateFlow(false)
    private val notAllowed = MutableStateFlow(false)
    internal var onRoomSilent: (() -> Unit)? = null

    /**
     * In a call the microphone has been delivering nothing, or nothing but
     * zeros, for seconds: neither the sound alerts nor the caller hear the
     * room. Over with the first real sound.
     */
    val roomIsSilent: StateFlow<Boolean> get() = silentRoom

    /**
     * In a call, and the person hasn't allowed Ozen to hear the microphone.
     * The room is silent then from the start.
     */
    val isNotAllowed: StateFlow<Boolean> get() = notAllowed

    /** The microphone is running, in a call or not. */
    val isCapturing: StateFlow<Boolean> get() = capturing

    /** The newest piece of the room went out to the caller. */
    val reachesCaller: StateFlow<Boolean> get() = reaching
    val isInCall: Boolean get() = call != null

    // The microphone remembers what was here when a recording began, and a
    // late word that an old one was lost must not reach the newer captions:
    // so it gets the very callback, never a stand-in for the latest one. In
    // a call it isn't told: the switch starts the microphone over itself.
    override var onCaptureLost: (() -> Unit)? = microphone.onCaptureLost
        set(value) {
            field = value
            if (call == null) microphone.onCaptureLost = value
        }

    /** [scope] is the pipeline's: the microphone is read there. */
    fun enter(call: CallSound, scope: CoroutineScope) {
        this.call = call
        reaching.value = false
        this.scope = scope
        forgetSilence()
        microphone.microphoneOnly = true
        notAllowed.value = !microphone.isAllowed
        if (notAllowed.value) {
            sayRoomIsSilent()
            scope.launch { microphone.requestPermission() }
        }
        if (!capturing.value) hold()
    }

    fun leave() {
        call = null
        notAllowed.value = false
        forgetSilence()
        startingOver?.cancel()
        microphone.onCaptureLost = onCaptureLost
        microphone.microphoneOnly = false
        if (holding != null) letGo()
    }

    override val availableInputs: List<AudioInputDescriptor> get() = microphone.availableInputs
    override val selectedInputUID: String? get() = microphone.selectedInputUID
    override val inputInUse: AudioInputDescriptor? get() = microphone.inputInUse
    override val capturingPlayback: Boolean get() = microphone.capturingPlayback
    override val inputLevel: Float get() = microphone.inputLevel
    override var onInputsChanged: (() -> Unit)? by microphone::onInputsChanged

    override fun silenceIsCall(): Boolean = microphone.silenceIsCall()

    override val isAllowed: Boolean get() = microphone.isAllowed

    /**
     * In a call captions need no permission, and don't wait for one: a call
     * answered on the lock screen can't even show the question. It is asked
     * as the call begins, and what comes of it is noticed within a second.
     */
    override suspend fun requestPermission(): AudioPermission =
        if (call == null) microphone.requestPermission() else AudioPermission.Granted

    /**
     * In a call a session that can't be set up is no error: captions hear
     * the caller and need no microphone. It is tried again meanwhile.
     */
    override suspend fun prepareSession(preferredInputUID: String?) {
        this.preferredInputUID = preferredInputUID
        hasPrepared = true
        try {
            microphone.prepareSession(preferredInputUID)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            if (call == null) throw error
            return
        }
        if (call != null && !capturing.value) startAgain()
    }

    override fun selectInput(uid: String) = microphone.selectInput(uid)

    override fun refreshInputs() = microphone.refreshInputs()

    override val roomSound: Flow<FloatArray>? get() = room?.receiveAsFlow()

    override fun startCapture(): Flow<FloatArray> {
        val call = call
        if (call != null) return callerSound(call)
        return microphone.startCapture().also { capturing.value = true }
    }

    /**
     * The caller's chunks are tagged as playback: nothing but zeros from a
     * caller who is silent says nothing about the microphone.
     */
    override fun startTaggedCapture(): Flow<CapturedChunk> {
        val call = call
        if (call != null) return callerSound(call).map { CapturedChunk(it, playback = true) }
        return microphone.startTaggedCapture().also { capturing.value = true }
    }

    /**
     * For whoever wants the room and nothing else, call or no call: sound
     * alerts on their own, and a voice being enrolled.
     */
    override fun startRoomCapture(): Flow<FloatArray> {
        val call = call ?: return startCapture()
        return roomOf(call, needsMicrophone = true).map { it.samples }
    }

    override fun stopCapture() {
        letGo()
        if (call != null) hold()
    }

    // The microphone in a call.
    private fun open(): Flow<CapturedChunk> {
        val mine = Any()
        start = mine
        capturing.value = false
        reaching.value = false
        microphone.onCaptureLost = { if (start === mine) startOver(lost = true) }
        return microphone.startTaggedCapture().also { capturing.value = true }
    }

    private fun hold() {
        val call = call ?: return
        val source = try {
            open()
        } catch (_: Exception) {
            return
        }
        val mine = start
        holding = scope?.launch {
            try {
                source.collect { carry(it, call) }
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
            }
            if (start === mine) capturing.value = false
        }
    }

    // The room while captions capture in a call. The microphone can start
    // over under whoever collects, and as long as it is gone they wait. One
    // that can't be opened at all, which a recorder may say only once it is
    // read, ends it if [needsMicrophone]. Captions of the caller don't: it
    // is tried again as if it had been lost.
    private fun roomOf(call: CallSound, needsMicrophone: Boolean): Flow<CapturedChunk> {
        letGoOfHold()
        restarts?.close()
        val starts = Channel<Unit>(Channel.CONFLATED)
        restarts = starts
        val first = try {
            open()
        } catch (error: Exception) {
            if (needsMicrophone) {
                restarts = null
                throw error
            }
            startOver(lost = true)
            emptyFlow()
        }
        return flow {
            var source = first
            var heard = false
            while (true) {
                source.catch {
                    if (heard || source !== first) return@catch
                    if (needsMicrophone) throw it
                    if (restarts === starts) startOver(lost = true)
                }.collect { chunk ->
                    heard = true
                    carry(chunk, call)
                    emit(chunk)
                }
                if (restarts === starts) capturing.value = false
                if (starts.receiveCatching().isFailure) return@flow
                source = try {
                    open()
                } catch (_: Exception) {
                    emptyFlow()
                }
            }
        }
    }

    private fun startAgain() {
        val captions = restarts
        if (captions == null) {
            letGoOfHold()
            hold()
        } else {
            captions.trySend(Unit)
            microphone.stopCapture()
        }
    }

    // With the session set up anew, because one that never came up after the
    // answer is a reason for no sound at all. If it fails, captions of the
    // caller go on without a microphone, and the next round tries again.
    private fun startOver(lost: Boolean = false) {
        val mine = call ?: return
        // Forbidden, it can't start: only the permission changes that.
        if (notAllowed.value) return
        val input = if (hasPrepared) preferredInputUID else microphone.selectedInputUID
        startingOver?.cancel()
        startingOver = scope?.launch {
            try {
                microphone.prepareSession(input)
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
            }
            if (call === mine && (lost || silentRoom.value)) startAgain()
        }
    }

    private fun letGo() {
        call?.stopListening()
        restarts?.close()
        restarts = null
        letGoOfHold()
        start = Any()
        microphone.stopCapture()
        capturing.value = false
        room?.close()
        room = null
    }

    private fun letGoOfHold() {
        val held = holding ?: return
        holding = null
        start = Any()
        held.cancel()
        microphone.stopCapture()
        capturing.value = false
    }

    // What another app plays, captioned in the microphone's place, is
    // nothing the person says to the caller.
    private fun carry(chunk: CapturedChunk, call: CallSound) {
        if (chunk.playback) return
        reaching.value = call.sendRoom(chunk.samples, chunk.beganNanos)
        checkForSilence(chunk.samples)
    }

    private fun checkForSilence(samples: FloatArray) {
        if (call == null) return
        soundArrived = true
        if (samples.any { it != 0f }) return forgetSilence()
        // Another microphone starts its own count.
        if (silentInput != microphone.inputInUse) {
            silentInput = microphone.inputInUse
            silence.reset()
        }
        silence.heard(samples, systemInterrupted = false)
        if (!silence.isSilent) return
        silence.reset()
        // Before Android 10 a real phone call says itself only this way.
        if (microphone.silenceIsCall()) return
        roomStaysSilent()
    }

    /** For [CallCaptions], once a second during a call. */
    internal fun secondPassed() {
        if (call == null) return
        if (notAllowed.value && microphone.isAllowed) {
            notAllowed.value = false
            startOver(lost = true)
        }
        if (!soundArrived) callersPace?.secondWithoutMicrophone()
        secondsWithoutSound = if (soundArrived) 0 else secondsWithoutSound + 1
        soundArrived = false
        if (secondsWithoutSound < LONGEST_WITHOUT_SOUND) return
        secondsWithoutSound = 0
        roomStaysSilent()
    }

    private fun roomStaysSilent() {
        silentRounds += 1
        sayRoomIsSilent()
        // At once, then less and less often, but for as long as the call.
        if (silentRounds and (silentRounds - 1) == 0 || silentRounds % 8 == 0) startOver()
    }

    private fun sayRoomIsSilent() {
        if (silentRoom.value) return
        silentRoom.value = true
        onRoomSilent?.invoke()
    }

    private fun forgetSilence() {
        silence.reset()
        silentRounds = 0
        secondsWithoutSound = 0
        silentRoom.value = false
    }

    private fun callerSound(call: CallSound): Flow<FloatArray> {
        val source = roomOf(call, needsMicrophone = false)
        room?.close()
        val heard = Channel<FloatArray>(AudioFanOut.DEFAULT_BUFFER_LIMIT, BufferOverflow.DROP_OLDEST)
        room = heard
        val listening = call.listen()
        // The first read can bring a minute of what the caller said while
        // captions were getting ready, so the buffer is as long as theirs.
        return channelFlow {
            val pace = CallPace { trySend(it) }
            callersPace = pace
            val caller = launch { listening.collect(pace::callerSaid) }
            try {
                source.collect { chunk ->
                    if (!chunk.playback) heard.trySend(chunk.samples)
                    pace.timePassed(chunk.samples.size)
                }
            } finally {
                if (callersPace === pace) callersPace = null
                caller.cancel()
                heard.close()
            }
        }.buffer(AudioFanOut.DEFAULT_BUFFER_LIMIT, BufferOverflow.DROP_OLDEST)
    }

    private companion object {
        /** Seconds of a call without any sound at all. */
        const val LONGEST_WITHOUT_SOUND = 3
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
    private var hasSaidMore = false

    @Synchronized
    fun callerSaid(samples: FloatArray) {
        quiet = 0
        hasSaidMore = true
        out(samples)
    }

    @Synchronized
    fun timePassed(samples: Int) {
        quiet += samples
        if (quiet > GRACE) out(FloatArray(samples))
    }

    /**
     * Once a second while the microphone, which counts the time otherwise,
     * delivers nothing. A second in which the caller spoke is no silence.
     */
    @Synchronized
    fun secondWithoutMicrophone() {
        if (!hasSaidMore) out(FloatArray(16_000))
        hasSaidMore = false
    }

    private companion object {
        /** How late the caller's sound may be before silence takes its place. */
        const val GRACE = 4_800
    }
}
