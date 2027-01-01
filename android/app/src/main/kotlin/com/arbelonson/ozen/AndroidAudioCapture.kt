package com.arbelonson.ozen

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioRecordingConfiguration
import android.media.AudioRouting
import android.media.MediaRecorder
import android.media.projection.MediaProjection
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.arbelonson.ozen.core.AndroidInputChoice
import com.arbelonson.ozen.core.AudioCapturing
import com.arbelonson.ozen.core.AudioInputDescriptor
import com.arbelonson.ozen.core.AudioPermission
import com.arbelonson.ozen.core.AudioPortType
import com.arbelonson.ozen.core.CapturedChunk
import com.arbelonson.ozen.core.EnergyVoiceDetector
import com.arbelonson.ozen.core.PhoneSound
import com.arbelonson.ozen.core.PhoneSoundListening
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.map

/**
 * The microphone for the caption pipeline: 16 kHz mono from the source
 * Android tunes for speech recognition, in tenth-of-a-second chunks.
 *
 * A phone call doesn't take the microphone away on Android, it silences
 * it: the recording carries on, all zeros. That is reported through
 * [onInterruption], the way the iPhone reports a call taking its
 * microphone. The recording is kept running through the call, so the
 * call's end is heard too.
 *
 * On Android 10 and later the phone's own sound is one more input, after
 * the microphones: what other apps play, heard once she has agreed in the
 * system's sharing dialog. Sharing ends with the captions. Only the need to choose
 * again survives, never the permission to record playback.
 */
class AndroidAudioCapture(private val context: Context) : AudioCapturing {
    private val manager = context.getSystemService(AudioManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val service = AudioServiceWorkers(main)
    internal var stuckDelay: Long
        get() = service.delayMillis
        set(value) { service.delayMillis = value }
    internal val checksStuck get() = service.stuck
    internal var onStuck: ((Boolean) -> Unit)?
        get() = service.changed
        set(value) { service.changed = value }

    override var availableInputs: List<AudioInputDescriptor> = emptyList()
        private set
    @Volatile override var selectedInputUID: String? = null
        private set

    override val inputLevel: Float get() = active.get()?.inputLevel ?: 0f

    /** The listed input the recording is really routed to, once it runs; null when the system can't say. */
    override var inputInUse: AudioInputDescriptor? = null
        private set

    override var onInputsChanged: (() -> Unit)? = null
    override var onCaptureLost: (() -> Unit)? = null

    /** Told once when the system ends the sharing and the microphone is back. */
    var onPhoneSoundStopped: (() -> Unit)? = null

    /** True while a call silences the recording, false once it is heard again. */
    var onInterruption: ((Boolean) -> Unit)? = null

    private var preferredInputUID: String? = null
    @Volatile private var devices: Map<String, AudioDeviceInfo> = emptyMap()
    private var deviceIds: List<Pair<Int, AudioInputDescriptor>> = emptyList()
    private var listening = false
    private val phoneSound = PhoneSoundListening()
    private val captionSource = PreferencesOpening.aside(context, "ozen-caption-source", PLAYBACK)

    // Android cannot restore a projection after killing the process. Record
    // the choice before accepting playback, even if the service never stops.
    override val needsCaptionSource: Boolean
        get() = !phoneSound.active && captionSource.preferences.getBoolean(PLAYBACK, false)

    @Volatile
    private var projection: MediaProjection? = null

    // Counts changes of what is recorded, so the recording thread swaps it.
    @Volatile
    private var sourceVersion = 0

    private var projectionCallback: MediaProjection.Callback? = null

    // Only the main thread changes the attempt budget. A reader takes
    // the identity and the clean report together, before it asks for audio.
    private data class Interruption(
        val number: Long,
        var replacements: Int = 0,
        var nextTry: Long = 0L,
        var manual: ((Boolean) -> Unit)? = null,
        var call: Boolean = false,
        var rounds: Int = 0,
        @Volatile var reopening: Restart? = null,
    ) {
        @Volatile var clean: Source? = null
    }

    private var number = 0L
    @Volatile private var interruption: Interruption? = null
    private val silenced get() = interruption != null
    internal var resumePipeline: (() -> Boolean)? = null
    internal var onAttemptsSpent: (() -> Unit)? = null

    /** The Android version the silence is judged on; a seam for tests. */
    internal var sdk: Int = Build.VERSION.SDK_INT

    /** The phone's audio mode, read to tell a call's end with nothing recording; a seam for tests. */
    internal var audioMode: () -> Int = { manager.mode }

    /** True while the phone is in a call or a voice call from an app, as opposed to another app merely recording. */
    internal var modeSnapshot: () -> Boolean = { interruption?.call == true }
    val callInProgress: Boolean get() = modeSnapshot()

    /** Device tests can delay the start or a read independently. */
    internal var otherRecording: (Int?) -> Boolean = { own ->
        manager.activeRecordingConfigurations.any { it.clientAudioSessionId != own && it.clientAudioSessionId !in retiring }
    }
    internal var stopRecording: (AudioRecord) -> Unit = { it.stop() }
    internal var beforeOpen: () -> Unit = {}
    internal var currentSilence: (AudioRecord) -> Boolean? = {
        if (Build.VERSION.SDK_INT >= 29 && sdk >= 29) it.activeRecordingConfiguration?.isClientSilenced else null
    }
    internal var prefer: (AudioRecord, AudioDeviceInfo) -> Unit = { recorder, device -> recorder.setPreferredDevice(device) }
    internal var startRecording: (AudioRecord) -> Unit = { it.startRecording() }
    internal var readChunk: (AudioRecord, ShortArray) -> Int = { record, buffer -> record.read(buffer, 0, buffer.size) }

    // AudioManager may wait on a stalled audio service. Only the answer
    // returns to the main thread. A newer observation beats a late one.
    private var requested = 0L
    private var answered = 0L

    private val callEndCheck = object : Runnable {
        override fun run() {
            val state = interruption ?: return
            checkMicrophone()
            main.postDelayed(this, if (++state.rounds < 60) CALL_CHECK_MS else 5_000L)
        }
    }

    private fun canRecord(mode: Int, manual: Boolean, session: Int?): Boolean =
        mode != AudioManager.MODE_IN_CALL && mode != AudioManager.MODE_RINGTONE &&
            (manual || !otherRecording(session))

    internal fun checkMicrophone(tap: ((Boolean) -> Unit)? = null) {
        val state = interruption ?: return
        if (tap != null) state.manual = tap
        if (checksStuck) return
        val manual = state.manual
        val current = active.get()
        val source = current?.source
        val ticket = ++requested
        service.submit {
            val mode = audioMode()
            val free = canRecord(mode, manual != null, source?.session)
            main.post {
                if (interruption?.number != state.number || state.manual !== manual || current !== active.get() ||
                    source !== current?.source || ticket <= answered
                ) return@post
                answered = ticket
                state.call = mode != AudioManager.MODE_NORMAL && !free
                if (manual != null) {
                    state.manual = null
                    if (free) state.replacements = 0
                    manual(free)
                } else if (free && opening.get() == null &&
                    android.os.SystemClock.elapsedRealtime() >= state.nextTry
                ) {
                    if (state.reopening != null && parked.get() == null) return@post
                    if (state.replacements >= 3) {
                        state.nextTry = Long.MAX_VALUE
                        onAttemptsSpent?.invoke()
                    } else {
                        state.replacements++
                        requestFreshRecorder(automatic = true)
                    }
                }
            }
        }
    }

    internal fun cancelManualCheck() {
        interruption?.manual = null
    }

    private val parked = AtomicReference<CompletableDeferred<Restart>?>()

    override val waitingForMicrophone: Boolean get() = parked.get() != null

    internal fun requestFreshRecorder(automatic: Boolean = false) {
        if (opening.get() != null) return
        val reason = if (automatic) Restart.Automatic else Restart.Tap
        interruption?.nextTry = android.os.SystemClock.elapsedRealtime() + 3_000
        parked.get()?.let { it.complete(reason); return }
        active.get()?.let { stopCapture(it, reason); return }
        // Sound alerts stop their stream during a call. Keep the screen
        // interrupted through the pipeline's delayed start and first read.
        val state = interruption ?: return
        state.reopening = reason
        if (resumePipeline?.invoke() != true) silencedChanged(false)
    }

    internal fun closeInterruptions() {
        resumePipeline = null
        onAttemptsSpent = null
        if (listening) {
            listening = false
            service.submit(cleanup = true) {
                manager.unregisterAudioDeviceCallback(deviceCallback)
                manager.unregisterAudioRecordingCallback(recordingCallback)
            }
        }
        onStuck = null
        onInterruption = null
        interruption = null
        main.removeCallbacks(callEndCheck)
    }

    // [sharing] is the screen sharing a phone-sound recording hears through; null for a microphone.
    private enum class Restart { Automatic, Tap }

    private class Source(val record: AudioRecord, val sharing: MediaProjection?) {
        val session = record.audioSessionId
        val playback: Boolean get() = sharing != null
    }

    private inner class Recording(
        @Volatile var source: Source,
        val finish: (Restart?) -> Unit,
        read: Recording.() -> Unit,
    ) {
        @Volatile var inputLevel = 0f
        val running: Boolean get() = active.get() === this
        val worker = thread(start = false, name = "ozen-microphone", isDaemon = true) { read() }
    }

    private val active = AtomicReference<Recording?>()
    override val capturingPlayback: Boolean get() = active.get()?.source?.playback == true

    private val deviceCallback = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>) = inputsChanged()

        override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>) = inputsChanged()
    }

    private val recordingCallback = object : AudioManager.AudioRecordingCallback() {
        override fun onRecordingConfigChanged(configs: MutableList<AudioRecordingConfiguration>) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || sdk < 29) return
            val current = active.get() ?: return
            val session = current.source.session
            val ours = configs.firstOrNull { it.clientAudioSessionId == session } ?: return
            reportSilence(current.source, ours.isClientSilenced)
        }
    }

    private fun reportSilence(source: Source, quiet: Boolean) {
        if (quiet) silencedChanged(true) else interruption?.clean = source
    }

    private val routingListener = AudioRouting.OnRoutingChangedListener { main.post { routingChanged() } }

    private var routeQuery = 0L
    private var inputQuery = 0L
    private var appliedInputQuery = 0L

    internal fun routingChanged() {
        val query = ++routeQuery
        val source = active.get()?.source ?: return
        service.refresh("route") {
            val id = source.record.routedDevice?.id
            main.post {
                if (query != routeQuery || source !== active.get()?.source) return@post
                val now = if (phoneSound.active) null else routedInput(id, deviceIds)
                if (now != inputInUse) {
                    inputInUse = now
                    onInputsChanged?.invoke()
                }
            }
        }
    }

    private fun adopted(source: Source) {
        val current = active.get() ?: return
        if (source !== current.source || source.playback) return
        val revision = selection
        val device = selectedInputUID?.let(devices::get)
        val epoch = number
        service.refresh("adopt") {
            if (!current.running || source !== current.source) return@refresh
            if (device != null && revision == selection) runCatching { prefer(source.record, device) }
            val quiet = currentSilence(source.record)
            main.post {
                if (!current.running || source !== current.source) return@post
                if (revision != selection) { adopted(source); return@post }
                if (epoch == number && quiet != null) reportSilence(source, quiet)
                routingChanged()
            }
        }
    }

    private fun retire(finished: AudioRecord) {
        runCatching { finished.removeOnRoutingChangedListener(routingListener) }
        runCatching { finished.stop() }
        finished.release()
    }

    internal fun silencedChanged(now: Boolean) {
        if (!phoneSound.heedsMicrophoneSilence) return
        val previous = interruption
        if (now) {
            // Duplicate begins invalidate even a read already in flight,
            // without replenishing the automatic attempts.
            number++
            interruption = previous?.copy(number = number) ?: Interruption(number)
            if (previous != null) return
            main.postDelayed(callEndCheck, CALL_CHECK_MS)
        } else {
            if (previous == null) return
            interruption = null
            main.removeCallbacks(callEndCheck)
        }
        onInterruption?.invoke(now)
    }

    /** Before Android 10 a run of zeros during a call stands in for the missing silence notification. */
    override fun silenceIsCall(): Boolean {
        if (sdk >= Build.VERSION_CODES.Q || silenced || !phoneSound.heedsMicrophoneSilence) return false
        val current = active.get() ?: return false
        val epoch = number
        return service.submit {
            val mode = audioMode()
            main.post {
                if (!current.running || epoch != number) return@post
                if (mode == AudioManager.MODE_NORMAL) onCaptureLost?.invoke()
                else {
                    silencedChanged(true)
                    interruption?.call = true
                }
            }
        }
    }

    override suspend fun requestPermission(): AudioPermission =
        if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            AudioPermission.Granted
        } else {
            AudioPermission.Denied
        }

    override suspend fun prepareSession(preferredInputUID: String?) {
        this.preferredInputUID = preferredInputUID?.takeUnless(PhoneSound::isPhoneSound)
        val query = ++inputQuery
        val register = !listening
        val found = service.ask {
            if (register) {
                manager.registerAudioDeviceCallback(deviceCallback, main)
                manager.registerAudioRecordingCallback(recordingCallback, main)
            }
            inputs()
        }
        listening = true
        // Registering the callback can immediately request a second snapshot.
        // Return with inputs ready unless that newer answer is already here.
        if (query > appliedInputQuery) applyInputs(query, found)
    }

    override fun startCapture(): Flow<FloatArray> = capture().map { it.samples }

    // A recorder swap can take several reads. Never feed a leftover
    // microphone chunk to captions while switching to or losing playback.
    override fun startTaggedCapture(): Flow<CapturedChunk> = capture().filter {
        !needsCaptionSource && it.playback == phoneSound.active
    }

    private val stream = AtomicInteger()

    private fun capture(): Flow<CapturedChunk> = flow {
        stopCapture()
        val id = stream.get()
        var restart = interruption?.reopening
        do {
            val reason = restart
            restart = null
            emitAll(recording(id, reason) { restart = it })
        } while (restart != null && stream.get() == id)
    }

    private fun recording(id: Int, reason: Restart?, replace: (Restart) -> Unit): Flow<CapturedChunk> = callbackFlow {
        if (stream.get() != id) {
            close()
            return@callbackFlow
        }
        val captureLost = onCaptureLost
        val seen = sourceVersion
        val first = try {
            openFirstSource(reason)
        } catch (_: Occupied) {
            // Leave the flow attached but dormant. Only the ordinary
            // interruption checks or a tap can authorize another open.
            val resume = CompletableDeferred<Restart>()
            parked.set(resume)
            try {
                if (id == stream.get()) {
                    main.post {
                        if (parked.get() !== resume) return@post
                        if (phoneSound.active) {
                            resume.complete(Restart.Tap)
                            return@post
                        }
                        if (!silenced) silencedChanged(true)
                        // An unopened recorder did not use up an attempt.
                        if (reason == Restart.Automatic) interruption?.let {
                            it.replacements = (it.replacements - 1).coerceAtLeast(0)
                        }
                    }
                    replace(resume.await())
                }
            } finally { parked.compareAndSet(resume, null) }
            null
        }
        if (first == null) {
            close()
            return@callbackFlow
        }
        val current = Recording(first, { restart ->
            if (restart != null) replace(restart)
            close()
        }) {
            var reading: Interruption? = null
            var clean = false
            val loop = CaptureLoop(
                first = first,
                seen = seen,
                version = { sourceVersion },
                serves = { it.sharing === wantedSharing() },
                open = { kotlinx.coroutines.runBlocking { openFirstSource() } },
                read = { input, buffer ->
                    reading = interruption
                    clean = reading?.clean === input
                    readChunk(input.record, buffer)
                },
                retire = { old -> service.submit(cleanup = true) { retire(old.record) } },
                adopted = {
                    source = it
                    if (running) main.post { adopted(it) }
                },
                heard = { from, buffer, read ->
                    if (running) {
                        val proof = reading
                        if (proof != null && read > 0 && (clean || (0 until read).any { buffer[it].toInt() != 0 })) {
                            main.post {
                                if (running && source === from && interruption === proof) silencedChanged(false)
                            }
                        }
                        val chunk = FloatArray(read) { buffer[it] / 32768f }
                        inputLevel = EnergyVoiceDetector.meterLevel(EnergyVoiceDetector.rms(chunk))
                        // Its source is told here, where it is recorded: by the time a
                        // waiting chunk is read, the recording may be of something else.
                        trySend(CapturedChunk(chunk, from.playback))
                    }
                },
                running = { running },
            )
            var lost = false
            try {
                lost = loop.run()
            } finally {
                inputLevel = 0f
                if (running) {
                    if (lost) main.post { if (id == stream.get()) captureLost?.invoke() }
                    channel.close()
                }
                retire(loop.current.record)
            }
        }
        if (stream.get() != id || !active.compareAndSet(null, current)) {
            service.submit(cleanup = true) { retire(first.record) }
            close()
            return@callbackFlow
        }
        interruption?.reopening = null
        current.worker.start()
        main.post { adopted(first) }
        if (stream.get() != id) stopCapture(current)
        awaitClose { stopCapture(current) }
    }

    override fun stopCapture() {
        stream.incrementAndGet()
        parked.getAndSet(null)?.cancel()
        opening.getAndSet(null)?.close()
        stopCapture(active.get())
    }

    @Volatile private var stopping: CompletableDeferred<Unit>? = null
    private val retiring = java.util.concurrent.ConcurrentHashMap.newKeySet<Int>()

    @Synchronized
    private fun stopCapture(current: Recording?, replace: Restart? = null) {
        if (!active.compareAndSet(current, null)) return
        inputInUse = null
        if (current != null) {
            val stopped = CompletableDeferred<Unit>()
            val source = current.source
            retiring.add(source.session)
            stopping = stopped
            current.finish(replace)
            service.submit(cleanup = true) {
                try {
                    runCatching { stopRecording(source.record) }
                } finally {
                    retiring.remove(source.session)
                    stopped.complete(Unit)
                }
                // Count a stranded reader against the same limit until the
                // owning worker has released the recorder.
                current.worker.join()
            }
        }
    }

    @Volatile private var selection = 0L

    override fun selectInput(uid: String) {
        if (PhoneSound.isPhoneSound(uid)) {
            if (!phoneSound.active) throw IllegalArgumentException("no input $uid")
            return
        }
        devices[uid] ?: throw IllegalArgumentException("no input $uid")
        if (phoneSound.active) leavePhoneSound()
        captionSource.preferences.edit().remove(PLAYBACK).remove(MIC_NOTICE).commit()
        preferredInputUID = uid
        selectedInputUID = uid
        selection++
        active.get()?.source?.let(::adopted)
    }

    override fun refreshInputs() = inputsChanged()

    internal var inputs = {
        manager.getDevices(AudioManager.GET_DEVICES_INPUTS)
            .mapNotNull { device -> portType(device.type)?.let { device to descriptor(device, it) } }
    }

    private fun applyInputs(query: Long, found: List<Pair<AudioDeviceInfo, AudioInputDescriptor>>) {
        appliedInputQuery = query
        selection++
        devices = found.associate { (device, descriptor) -> descriptor.uid to device }
        deviceIds = found.map { (device, descriptor) -> device.id to descriptor }
        availableInputs = PhoneSound.inputs(found.map { it.second }, Build.VERSION.SDK_INT)
        // With nothing picked, a wired or USB microphone is used, as Android
        // and the iPhone would by themselves. Only Ozen's own last choice
        // went in before: nothing at launch, so the phone's own microphone,
        // and every recording is held to the choice, so a USB-C or lapel
        // microphone plugged in before or during captions was never heard.
        selectedInputUID = if (phoneSound.active) {
            PhoneSound.UID
        } else {
            AndroidInputChoice.resolve(availableInputs, preferredInputUID, selectedInputUID)
        }
    }

    /** She agreed in the system's dialog: [granted] is the sharing, and the phone's sound is heard from now on. */
    fun startPhoneSound(granted: MediaProjection): Boolean {
        if (!captionSource.preferences.edit().putBoolean(PLAYBACK, true).remove(MIC_NOTICE).commit()) {
            granted.stop()
            return false
        }
        if (phoneSound.active) leavePhoneSound()
        if (silenced) silencedChanged(false)
        phoneSound.begin(selectedInputUID)
        selectedInputUID = PhoneSound.UID
        inputInUse = null
        projection = granted
        val callback = object : MediaProjection.Callback() {
            override fun onStop() {
                if (projection === granted) projectionEnded()
            }
        }
        projectionCallback = callback
        granted.registerCallback(callback, main)
        refreshInputs()
        sourceVersion++
        parked.get()?.complete(Restart.Tap)
        onInputsChanged?.invoke()
        return true
    }

    // Only an explicit stop or pause authorizes a later microphone start.
    // Finish the recorder before lifting the block on microphone chunks.
    internal fun stoppedByHand() {
        endPhoneSound()
        if (needsCaptionSource) {
            captionSource.preferences.edit().remove(PLAYBACK).putBoolean(MIC_NOTICE, true).commit()
            onInputsChanged?.invoke()
        }
    }

    internal fun takeMicrophoneNotice(): Boolean {
        val saved = captionSource.preferences
        if (!saved.getBoolean(MIC_NOTICE, false)) return false
        saved.edit().remove(MIC_NOTICE).apply()
        return true
    }

    /** The captions ended, or the app is closing: the microphone again, nothing said. */
    override fun endPhoneSound() {
        if (!phoneSound.active) return
        leavePhoneSound()
        refreshInputs()
        sourceVersion++
        onInputsChanged?.invoke()
    }

    internal fun projectionEnded() {
        if (!phoneSound.active) return
        stopCapture()
        val stop = phoneSound.projectionStopped() ?: return
        releaseProjection()
        selectedInputUID = stop.returnTo
        refreshInputs()
        sourceVersion++
        onInputsChanged?.invoke()
        onPhoneSoundStopped?.invoke()
    }

    private fun leavePhoneSound() {
        val back = phoneSound.leave()
        releaseProjection()
        selectedInputUID = back
        sourceVersion++
    }

    private fun releaseProjection() {
        val ended = projection ?: return
        projection = null
        projectionCallback?.let { runCatching { ended.unregisterCallback(it) } }
        projectionCallback = null
        runCatching { ended.stop() }
    }

    // Opening a recorder can wait on the audio service. Stop closes only
    // the pending handoff. A recorder delivered after that is retired by
    // its own worker and can never replace the next recording.
    private val opening = AtomicReference<Channel<Source?>?>()

    private class Occupied : Exception()

    private suspend fun openFirstSource(reason: Restart? = null): Source? {
        val handoff = Channel<Source?>(1, onUndeliveredElement = { source ->
            if (source != null) service.submit(cleanup = true) { retire(source.record) }
        })
        if (!opening.compareAndSet(null, handoff)) return null
        val deadline = Runnable { handoff.close(IllegalStateException("the microphone did not answer")) }
        main.postDelayed(deadline, 5_000)
        try {
            stopping?.let { withTimeoutOrNull(500) { it.await() } }
            if (opening.get() !== handoff) return null
            check(service.submit {
                try {
                    if (opening.get() === handoff) {
                        val source = openSource(reason) { opening.get() === handoff }
                        if (handoff.trySend(source).isFailure && source != null) retire(source.record)
                    }
                } catch (error: Exception) {
                    handoff.close(error)
                }
            }) { "the microphone did not answer" }
            val result = handoff.receiveCatching()
            result.exceptionOrNull()?.let { throw it }
            val source = result.getOrNull()
            if (!opening.compareAndSet(handoff, null)) {
                if (source != null) service.submit(cleanup = true) { retire(source.record) }
                return null
            }
            return source ?: throw IllegalStateException("the microphone could not be opened")
        } finally {
            main.removeCallbacks(deadline)
            opening.compareAndSet(handoff, null)
            handoff.cancel()
        }
    }

    private fun openSource(reason: Restart?, current: () -> Boolean): Source? {
        val generation = sourceVersion
        beforeOpen()
        if (!current()) return null
        val minimum = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        if (minimum <= 0) return openFailed(generation)
        val size = maxOf(minimum, CHUNK * 2 * 4)
        val shared = wantedSharing()
        val made = try {
            if (shared != null) phoneRecord(shared, size) else microphoneRecord(size)
        } catch (error: SecurityException) {
            null
        } catch (error: IllegalArgumentException) {
            null
        } catch (error: UnsupportedOperationException) {
            null
        } catch (error: IllegalStateException) {
            null
        }
        if (made == null || made.state != AudioRecord.STATE_INITIALIZED) {
            made?.release()
            return openFailed(generation)
        }
        try {
            if (shared == null) selectedInputUID?.let { uid -> devices[uid]?.let { prefer(made, it) } }
            if (shared == null && reason != null && !canRecord(audioMode(), reason == Restart.Tap, made.audioSessionId)) {
                made.release()
                throw Occupied()
            }
            if (!current()) { made.release(); return null }
            startRecording(made)
            made.addOnRoutingChangedListener(routingListener, main)
        } catch (error: RuntimeException) {
            retire(made)
            return openFailed(generation)
        }
        return Source(made, shared)
    }

    /** What a recording opened now would hear through: the sharing while the phone's sound is on, else the microphone (null). */
    private fun wantedSharing(): MediaProjection? = projection.takeIf { phoneSound.active }

    /** A failed playback open ends only that sharing session and waits for a new choice. */
    private fun openFailed(generation: Int): Source? {
        if (phoneSound.active) main.post { if (generation == sourceVersion) projectionEnded() }
        return null
    }

    @SuppressLint("MissingPermission")
    private fun microphoneRecord(size: Int) =
        AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, size)

    @SuppressLint("MissingPermission")
    private fun phoneRecord(shared: MediaProjection, size: Int): AudioRecord? {
        if (Build.VERSION.SDK_INT < PhoneSound.FIRST_API) return null
        val config = AudioPlaybackCaptureConfiguration.Builder(shared)
            .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
            .addMatchingUsage(AudioAttributes.USAGE_GAME)
            .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
            .build()
        val format = AudioFormat.Builder()
            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
            .setSampleRate(RATE)
            .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
            .build()
        return AudioRecord.Builder().setAudioPlaybackCaptureConfig(config).setAudioFormat(format).setBufferSizeInBytes(size).build()
    }

    private fun inputsChanged() {
        val query = ++inputQuery
        service.refresh("inputs") {
            val found = inputs()
            main.post {
                if (query != inputQuery) return@post
                applyInputs(query, found)
                active.get()?.source?.let(::adopted)
                onInputsChanged?.invoke()
            }
        }
    }

    private fun descriptor(device: AudioDeviceInfo, type: AudioPortType): AudioInputDescriptor {
        val place = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) device.address.orEmpty() else ""
        val name = device.productName?.toString().orEmpty()
        return AudioInputDescriptor(
            uid = "${type.rawValue}:${place.ifEmpty { name }}",
            portName = name.ifEmpty { type.rawValue },
            portType = AudioPortType.of(type, name),
        )
    }

    companion object {
        private const val PLAYBACK = "playback"
        private const val MIC_NOTICE = "microphone-notice"
        const val RATE = 16_000
        const val CHUNK = 1_600
        internal const val CALL_CHECK_MS = 1_000L

        /** Inputs a person speaks into; tuners, call audio and loopbacks are left out. */
        fun portType(type: Int): AudioPortType? = when (type) {
            AudioDeviceInfo.TYPE_BUILTIN_MIC -> AudioPortType.BuiltInMic
            AudioDeviceInfo.TYPE_BLUETOOTH_SCO, AudioDeviceInfo.TYPE_BLE_HEADSET -> AudioPortType.Bluetooth
            AudioDeviceInfo.TYPE_WIRED_HEADSET -> AudioPortType.Wired
            AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_ACCESSORY -> AudioPortType.Usb
            AudioDeviceInfo.TYPE_HEARING_AID -> AudioPortType.HearingAid
            else -> null
        }
    }
}

/**
 * The recording thread's loop, apart from the Android classes so it can be
 * tested: reads chunks, swaps the recording when the source changes, and
 * reports whether the capture was lost. A swap that fails (null or any
 * exception) keeps the old recording, is not counted as done, and is tried
 * again after a growing pause (a newly requested source starts with a fresh
 * count and is tried at once). After [MAX_SWAP_ATTEMPTS] failures for one
 * requested source, an old recording that already hears what was asked for
 * ([serves]: the microphone, when a failed phone-sound start handed back to
 * it) stays for good, is told to [adopted] and is lost only when its own
 * reads fail. An old recording that hears something else counts as lost, so
 * the existing restart path opens everything afresh: kept, the app would name
 * one source and hear another.
 */
internal class CaptureLoop<R : Any>(
    first: R,
    private var seen: Int,
    private val version: () -> Int,
    private val serves: (R) -> Boolean,
    private val open: () -> R?,
    private val read: (R, ShortArray) -> Int,
    private val retire: (R) -> Unit,
    private val adopted: (R) -> Unit,
    private val heard: (R, ShortArray, Int) -> Unit,
    private val running: () -> Boolean,
    private val now: () -> Long = { System.nanoTime() / 1_000_000 },
    private val pause: (Long) -> Unit = { Thread.sleep(it) },
) {
    var current: R = first
        private set

    /** Runs until stopped or lost; true when the capture was lost. */
    fun run(): Boolean {
        val buffer = ShortArray(AndroidAudioCapture.CHUNK)
        var failures = 0
        var retryAt = 0L
        var tryingFor = seen
        while (running()) {
            val wanted = version()
            if (wanted != tryingFor) {
                tryingFor = wanted
                failures = 0
                retryAt = 0L
            }
            if (wanted != seen && now() >= retryAt) {
                val next = try {
                    open()
                } catch (error: Exception) {
                    null
                }
                if (next != null) {
                    seen = wanted
                    failures = 0
                    retire(current)
                    current = next
                    adopted(next)
                } else if (++failures < MAX_SWAP_ATTEMPTS) {
                    retryAt = now() + SWAP_RETRY_MS * failures
                } else if (serves(current)) {
                    seen = wanted
                    failures = 0
                    adopted(current)
                } else {
                    return true
                }
                if (!running()) return false
            }
            val count = read(current, buffer)
            if (count < 0) return true
            if (count == 0) {
                pause(EMPTY_READ_PAUSE_MS)
                continue
            }
            heard(current, buffer, count)
        }
        return false
    }

    companion object {
        const val MAX_SWAP_ATTEMPTS = 4
        const val SWAP_RETRY_MS = 250L
        const val EMPTY_READ_PAUSE_MS = 10L
    }
}
