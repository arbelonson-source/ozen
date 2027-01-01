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
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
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
 * system's sharing dialog. It is never the saved choice, and it ends with
 * the captions or when the system stops the sharing.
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
    @Volatile
    private var projection: MediaProjection? = null

    // Counts changes of what is recorded, so the recording thread swaps it.
    @Volatile
    private var sourceVersion = 0

    private val projectionCallback = object : MediaProjection.Callback() {
        override fun onStop() {
            main.post { projectionEnded() }
        }
    }

    // Not reset when a recording starts: the new recording's first report
    // tells whether the call is still on.
    @Volatile
    private var silenced = false

    // Set when the silencing was told by the audio mode rather than the
    // system: its end is then watched while recording too.
    @Volatile
    private var silencedByMode = false

    /** The Android version the silence is judged on; a seam for tests. */
    internal var sdk: Int = Build.VERSION.SDK_INT

    /** The phone's audio mode, read to tell a call's end with nothing recording; a seam for tests. */
    internal var audioMode: () -> Int = { manager.mode }

    /** True while the phone is in a call or a voice call from an app, as opposed to another app merely recording. */
    internal var modeSnapshot: () -> Boolean = { observedCall }
    val callInProgress: Boolean get() = modeSnapshot()

    /** Device tests can delay the start or a read independently. */
    internal var beforeOpen: () -> Unit = {}
    internal var currentSilence: (AudioRecord) -> Boolean? = {
        if (Build.VERSION.SDK_INT >= 29) it.activeRecordingConfiguration?.isClientSilenced else null
    }
    internal var prefer: (AudioRecord, AudioDeviceInfo) -> Unit = { recorder, device -> recorder.setPreferredDevice(device) }
    internal var startRecording: (AudioRecord) -> Unit = { it.startRecording() }
    internal var readChunk: (AudioRecord, ShortArray) -> Int = { record, buffer -> record.read(buffer, 0, buffer.size) }

    // AudioManager may wait on a stalled audio service. Only the answer
    // returns to the main thread. A newer observation beats a late one.
    private var generation = 0L
    private var requested = 0L
    private var answered = 0L
    private var manualCheck: ((Boolean, Boolean) -> Unit)? = null
    private var rounds = 0
    private var observedCall = false

    private val callEndCheck = object : Runnable {
        override fun run() {
            if (!silenced) return
            checkMicrophone()
            main.postDelayed(this, if (++rounds < 60) CALL_CHECK_MS else 5_000L)
        }
    }

    internal fun checkMicrophone(tap: ((Boolean, Boolean) -> Unit)? = null) {
        if (!silenced) return
        if (tap != null) {
            // Let the first valid answer complete the tap, including an
            // answer from a later check if the first one never returns.
            generation++
            manualCheck = tap
        }
        if (checksStuck) return
        val manual = manualCheck
        val interruption = generation
        val current = active.get()
        val source = current?.source
        val ticket = ++requested
        service.submit {
            val mode = audioMode()
            val free = mode != AudioManager.MODE_IN_CALL && mode != AudioManager.MODE_RINGTONE &&
                manager.activeRecordingConfigurations.none { it.clientAudioSessionId != source?.session }
            main.post {
                if (!silenced || generation != interruption || current !== active.get() ||
                    source !== current?.source || ticket <= answered
                ) return@post
                answered = ticket
                observedCall = mode != AudioManager.MODE_NORMAL && !free
                if (manual != null) {
                    manualCheck = null
                    generation++
                    manual(free, free && current != null)
                } else if (free && opening.get() == null) {
                    if (current == null) silencedChanged(false)
                    else if (!current.verifying || android.os.SystemClock.elapsedRealtime() - current.started > 3_000) {
                        requestFreshRecorder()
                    }
                }
            }
        }
    }

    internal fun cancelManualCheck() {
        if (manualCheck != null) generation++
        manualCheck = null
    }

    internal fun requestFreshRecorder() {
        active.get()?.let { stopCapture(it, replace = true) }
    }

    internal fun closeInterruptions() {
        generation++
        manualCheck = null
        if (listening) {
            listening = false
            service.submit(cleanup = true) {
                manager.unregisterAudioDeviceCallback(deviceCallback)
                manager.unregisterAudioRecordingCallback(recordingCallback)
            }
        }
        onStuck = null
        onInterruption = null
        silenced = false
        main.removeCallbacks(callEndCheck)
    }

    // [sharing] is the screen sharing a phone-sound recording hears through; null for a microphone.
    private class Source(val record: AudioRecord, val sharing: MediaProjection?) {
        val session = record.audioSessionId
        val playback: Boolean get() = sharing != null
    }

    private inner class Recording(
        @Volatile var source: Source,
        val finish: (Boolean) -> Unit,
        read: Recording.() -> Unit,
    ) {
        val started = android.os.SystemClock.elapsedRealtime()
        @Volatile var verifying = silenced
        @Volatile var clean = false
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
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
            val current = active.get() ?: return
            val session = current.source.session
            val ours = configs.firstOrNull { it.clientAudioSessionId == session } ?: return
            current.clean = !ours.isClientSilenced
            if (ours.isClientSilenced) silencedChanged(true)
            else if (silenced && !current.verifying) checkMicrophone()
        }
    }

    private val routingListener = AudioRouting.OnRoutingChangedListener { main.post { routingChanged() } }

    internal fun routingChanged() {
        val source = active.get()?.source ?: return
        service.submit {
            val id = source.record.routedDevice?.id
            main.post {
                if (source !== active.get()?.source) return@post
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
        val epoch = generation
        service.submit(cleanup = true) {
            if (!current.running || source !== current.source) return@submit
            if (device != null && revision == selection) runCatching { prefer(source.record, device) }
            val quiet = currentSilence(source.record)
            main.post {
                if (!current.running || source !== current.source) return@post
                if (revision != selection) { adopted(source); return@post }
                if (epoch == generation) {
                    current.clean = quiet == false
                    if (quiet == true && !silenced) silencedChanged(true)
                }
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
        // Even a second begin with no intervening end invalidates a snapshot.
        generation++
        if (now == silenced) return
        manualCheck = null
        silenced = now
        main.removeCallbacks(callEndCheck)
        if (now) {
            observedCall = silencedByMode
            rounds = 0
            active.get()?.verifying = false
            main.postDelayed(callEndCheck, CALL_CHECK_MS)
        } else {
            silencedByMode = false
        }
        onInterruption?.invoke(now)
    }

    /**
     * From Android 10 the system says when a call silences the recording
     * (see [recordingCallback]). Before it the recording only turns to
     * zeros, which read as a failed microphone retried for up to five
     * minutes: silence while the phone is in a call is taken for that call,
     * and its end is the phone leaving call mode.
     */
    override fun silenceIsCall(): Boolean {
        if (sdk >= Build.VERSION_CODES.Q || silenced || !phoneSound.heedsMicrophoneSilence) return false
        val current = active.get() ?: return false
        val epoch = generation
        return service.submit {
            val mode = audioMode()
            main.post {
                if (!current.running || epoch != generation) return@post
                if (mode == AudioManager.MODE_NORMAL) onCaptureLost?.invoke()
                else {
                    silencedByMode = true
                    silencedChanged(true)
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
        val register = !listening
        val found = service.ask {
            if (register) {
                manager.registerAudioDeviceCallback(deviceCallback, main)
                manager.registerAudioRecordingCallback(recordingCallback, main)
            }
            inputs()
        }
        listening = true
        applyInputs(found)
    }

    override fun startCapture(): Flow<FloatArray> = startTaggedCapture().map { it.samples }

    private val stream = AtomicInteger()

    override fun startTaggedCapture(): Flow<CapturedChunk> = flow {
        stopCapture()
        val id = stream.get()
        var replace: Boolean
        do {
            replace = false
            emitAll(recording(id) { replace = true })
        } while (replace && stream.get() == id)
    }

    private fun recording(id: Int, replace: () -> Unit): Flow<CapturedChunk> = callbackFlow {
        if (stream.get() != id) {
            close()
            return@callbackFlow
        }
        val captureLost = onCaptureLost
        val seen = sourceVersion
        val first = openFirstSource()
        if (first == null) {
            close()
            return@callbackFlow
        }
        val current = Recording(first, { restart ->
            if (restart) replace()
            close()
        }) {
            val loop = CaptureLoop(
                first = first,
                seen = seen,
                version = { sourceVersion },
                serves = { it.sharing === wantedSharing() },
                open = { kotlinx.coroutines.runBlocking { openFirstSource() } },
                read = { input, buffer -> readChunk(input.record, buffer) },
                retire = { old -> service.submit(cleanup = true) { retire(old.record) } },
                adopted = {
                    source = it
                    if (running) main.post { adopted(it) }
                },
                heard = { from, buffer, read ->
                    if (running) {
                        if (verifying && read > 0 && (clean || (0 until read).any { buffer[it].toInt() != 0 })) {
                            main.post {
                                if (running && verifying && source === from) {
                                    verifying = false
                                    silencedChanged(false)
                                }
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
        current.worker.start()
        main.post { adopted(first) }
        if (stream.get() != id) stopCapture(current)
        awaitClose { stopCapture(current) }
    }

    override fun stopCapture() {
        stream.incrementAndGet()
        opening.getAndSet(null)?.close()
        stopCapture(active.get())
    }

    private fun stopCapture(current: Recording?, replace: Boolean = false) {
        if (!active.compareAndSet(current, null)) return
        inputInUse = null
        if (silenced) {
            main.removeCallbacks(callEndCheck)
            main.postDelayed(callEndCheck, CALL_CHECK_MS)
        }
        if (current != null) {
            current.finish(replace)
            service.submit(cleanup = true) {
                runCatching { current.source.record.stop() }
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
        preferredInputUID = uid
        selectedInputUID = uid
        selection++
        active.get()?.source?.let(::adopted)
    }

    override fun refreshInputs() = inputsChanged()

    private fun inputs() = manager.getDevices(AudioManager.GET_DEVICES_INPUTS)
        .mapNotNull { device -> portType(device.type)?.let { device to descriptor(device, it) } }

    private fun applyInputs(found: List<Pair<AudioDeviceInfo, AudioInputDescriptor>>) {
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
    fun startPhoneSound(granted: MediaProjection) {
        if (phoneSound.active) leavePhoneSound()
        if (silenced) silencedChanged(false)
        phoneSound.begin(selectedInputUID)
        projection = granted
        granted.registerCallback(projectionCallback, main)
        refreshInputs()
        sourceVersion++
        onInputsChanged?.invoke()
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
        runCatching { ended.unregisterCallback(projectionCallback) }
        runCatching { ended.stop() }
    }

    // Opening a recorder can wait on the audio service. Stop closes only
    // the pending handoff. A recorder delivered after that is retired by
    // its own worker and can never replace the next recording.
    private val opening = AtomicReference<Channel<Source?>?>()

    private suspend fun openFirstSource(): Source? {
        val handoff = Channel<Source?>(1, onUndeliveredElement = { source ->
            if (source != null) service.submit(cleanup = true) { retire(source.record) }
        })
        if (!opening.compareAndSet(null, handoff)) return null
        val deadline = Runnable { handoff.close(IllegalStateException("the microphone did not answer")) }
        main.postDelayed(deadline, 5_000)
        try {
            check(service.submit {
                try {
                    if (opening.get() === handoff) {
                        val source = openSource { opening.get() === handoff }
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

    private fun openSource(current: () -> Boolean): Source? {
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

    /**
     * A failed phone-sound open hands back to the microphone right away, with the usual
     * "back to the microphone" notice, so captions keep running: a projection that fails to
     * open is rarely transient. Only the session that failed ([generation]) is ended.
     */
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
        service.submit {
            val found = inputs()
            main.post {
                applyInputs(found)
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
