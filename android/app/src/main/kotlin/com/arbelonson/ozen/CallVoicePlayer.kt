package com.arbelonson.ozen

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRouting
import android.media.AudioTrack
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import com.arbelonson.ozen.core.CallerVoice
import kotlin.concurrent.thread

/**
 * The caller's own voice, for a person who hears some of it. It plays as a
 * phone call does: in the earpiece, or in the headset or hearing aids that
 * are connected, at the phone's call volume. The loudspeaker is only for
 * whoever asks for it, since a person who can't hear it has no way of
 * knowing that everyone around them does. A tablet has no earpiece, so it
 * stays silent until then, and so does any phone that plays the voice
 * somewhere else than it was asked to.
 *
 * The phone's audio mode is left alone: switching it needs a permission
 * Ozen doesn't have, and [AndroidAudioCapture] reads it to tell a real
 * phone call.
 *
 * While the phone says a typed reply aloud it is silent, and [cancelEcho] is
 * off: the caller hears the reply through the microphone, and a filter that
 * takes what the loudspeaker plays out of the microphone would take the reply
 * too. [atTheEar] is on while it plays in the earpiece: held there, the
 * screen would take a cheek for a finger, and one tap hangs up.
 */
internal class CallVoicePlayer(
    private val context: Context,
    private val cancelEcho: (Boolean) -> Unit = {},
    /** The loudspeaker went off without anybody choosing that; see [CallVoiceChoice]. */
    onNoLongerAloud: () -> Unit = {},
    /** A seam for tests, as [outputs] and [playingOn] are: an emulator has neither an earpiece nor an ear. */
    internal var atTheEar: (Boolean) -> Unit = ScreenOffAtTheEar.of(context)::set,
) {
    private val manager = context.getSystemService(AudioManager::class.java)
    private val waiting = CallVoiceQueue()

    private val main = Handler(Looper.getMainLooper())

    /** What this phone can play on now. */
    internal var outputs: () -> List<Int> = { manager.getDevices(AudioManager.GET_DEVICES_OUTPUTS).map { it.type } }

    /** Where the phone really plays the voice, whatever it was asked for; null while it doesn't say. */
    internal var playingOn: () -> Int? = { running?.track?.routedDevice?.type }

    @Volatile internal var isHeard = false
        private set

    @Volatile private var running: Playing? = null
    private val choice = CallVoiceChoice({ outputs() }, onNoLongerAloud)

    /** The loudspeaker, by somebody's choice only: here, or once for every call in the settings. */
    var aloud: Boolean
        get() = choice.aloud
        set(on) {
            if (on && choice.isTaken && running != null) manager.requestAudioFocus(focus)
            change { choice.choose(on) }
        }

    /** The phone says something aloud, from before its first sound until its last. */
    var phoneSpeaks: Boolean
        get() = choice.phoneSpeaks
        set(on) = change { choice.phoneSpeaks = on }

    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT).setAudioAttributes(ATTRIBUTES)
        .setOnAudioFocusChangeListener(::focusChanged, main).build()

    /** Sent before the sound goes on from a headset that is no longer there to the loudspeaker. */
    private val headsetGoes = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = soundWouldTurnLoud()
    }

    private val routeChanged = AudioRouting.OnRoutingChangedListener { route() }

    private fun change(what: () -> Unit) {
        synchronized(this) { what() }
        route()
    }

    internal fun soundWouldTurnLoud() {
        change(choice::headsetGoes)
        // The phone tells of the device that is gone in a moment, and if it
        // doesn't, where the voice plays then decides.
        main.postDelayed({ change(choice::headsetWent) }, HEADSET_GOES_MILLIS)
    }

    internal fun focusChanged(now: Int) {
        when (now) {
            AudioManager.AUDIOFOCUS_GAIN -> change { choice.isTaken = false }
            AudioManager.AUDIOFOCUS_LOSS, AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> change(choice::taken)
        }
    }

    internal fun outputsChanged() = change(choice::outputsChanged)

    fun play(samples: FloatArray) {
        if (running != null) waiting.add(samples)
    }

    @Synchronized
    fun start(way: CallerVoice = CallerVoice.Ear) {
        if (running != null) return
        choice.begin(way)
        waiting.clear()
        val track = runCatching { track() }.getOrNull() ?: return
        manager.requestAudioFocus(focus)
        track.addOnRoutingChangedListener(routeChanged, main)
        running = Playing(track)
        route()
        running?.worker?.start()
        manager.registerAudioDeviceCallback(devices, main)
        ContextCompat.registerReceiver(context, headsetGoes, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY), ContextCompat.RECEIVER_NOT_EXPORTED)
    }

    @Synchronized
    fun stop() {
        val playing = running ?: return
        running = null
        waiting.wake()
        route()
        playing.worker.join(500)
        context.unregisterReceiver(headsetGoes)
        manager.unregisterAudioDeviceCallback(devices)
        manager.abandonAudioFocusRequest(focus)
    }

    /** A headset or a hearing aid connected or gone in the middle of a call. */
    private val devices = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) = outputsChanged()

        override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) = outputsChanged()
    }

    @Synchronized
    private fun route() {
        val playing = running
        val way = if (playing == null) CallVoiceWay.Silent else choice.way(playingOn())
        // The loudspeaker never plays without the filter.
        if (way.cancelsEcho) cancelEcho(true)
        playing?.turn(way.isHeard)
        isHeard = way.isHeard
        if (!way.cancelsEcho) cancelEcho(false)
        atTheEar(way.isAtTheEar)
    }

    private inner class Playing(val track: AudioTrack) {
        init {
            track.setVolume(0f)
        }

        // The volume silences at once what the track already holds, and only
        // then may the sound go elsewhere.
        fun turn(on: Boolean) {
            if (!on) track.setVolume(0f)
            track.preferredDevice = if (choice.aloud) manager.getDevices(AudioManager.GET_DEVICES_OUTPUTS).firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER } else null
            if (on) track.setVolume(1f)
        }

        val worker = thread(start = false, name = "ozen-call-voice") {
            try {
                track.play()
                var last: Int? = null
                while (running === this) {
                    val chunk = waiting.take()
                    // Also with the volume at zero: the phone says where a
                    // voice plays only while there is one.
                    if (chunk != null) track.write(chunk, 0, chunk.size, AudioTrack.WRITE_BLOCKING)
                    val now = playingOn()
                    if (now != last) main.post(::route)
                    last = now
                }
            } finally {
                runCatching { track.pause() }
                track.release()
            }
        }
    }

    private fun track(): AudioTrack {
        val format = AudioFormat.Builder().setSampleRate(AndroidAudioCapture.RATE).setEncoding(AudioFormat.ENCODING_PCM_16BIT).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build()
        val least = AudioTrack.getMinBufferSize(AndroidAudioCapture.RATE, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT)
        return AudioTrack.Builder()
            .setAudioAttributes(ATTRIBUTES)
            .setAudioFormat(format)
            .setTransferMode(AudioTrack.MODE_STREAM)
            .setBufferSizeInBytes(maxOf(least, AndroidAudioCapture.RATE / 5 * 2))
            .build()
    }

    companion object {
        private const val HEADSET_GOES_MILLIS = 1_500L

        internal val ATTRIBUTES: AudioAttributes by lazy {
            AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
        }

        /**
         * Outputs a person listens through: where a call may play without
         * being asked. Many hearing aids reach the phone as ordinary
         * Bluetooth headphones.
         */
        internal fun isPrivate(type: Int): Boolean = when (type) {
            AudioDeviceInfo.TYPE_BUILTIN_EARPIECE, AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
            AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_HEARING_AID, AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_BLE_HEADSET,
            -> true
            else -> false
        }
    }
}

/**
 * Whether the caller's voice may be heard, and by whom. On the loudspeaker it
 * plays only because somebody chose that. A person who can't hear doesn't
 * notice that it plays in the room, so every other change ends it: a headset
 * that comes or goes, or another app that takes the sound. The voice is
 * silent then until the phone really plays it to that person alone.
 */
internal class CallVoiceChoice(private val outputs: () -> List<Int>, private val onNoLongerAloud: () -> Unit = {}) {
    @Volatile var aloud = false
        private set

    @Volatile var phoneSpeaks = false

    /** Another app plays its own sound now. */
    @Volatile var isTaken = false
    private var goes = false

    /** Chosen in the settings, until the loudspeaker is asked for. */
    private var isOff = false
    private var own = emptySet<Int>()

    fun begin(way: CallerVoice = CallerVoice.Ear) {
        own = ownOutputs()
        // Whoever has a headset or a hearing aid on hears it there.
        aloud = way == CallerVoice.Aloud && own.all { it == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE }
        isOff = way == CallerVoice.Off
        isTaken = false
        goes = false
    }

    fun choose(on: Boolean) {
        aloud = on
        if (on) isOff = false
        isTaken = false
        goes = false
    }

    fun headsetGoes() {
        noLongerAloud()
        goes = true
    }

    fun headsetWent() {
        goes = false
    }

    fun outputsChanged() {
        val now = ownOutputs()
        if (now == own) return
        own = now
        goes = false
        noLongerAloud()
    }

    fun taken() {
        // The phone's own voice, saying a typed reply.
        if (phoneSpeaks) return
        noLongerAloud()
        isTaken = true
    }

    fun way(playingOn: Int?): CallVoiceWay = when {
        phoneSpeaks || isTaken || goes -> CallVoiceWay.Silent
        aloud -> CallVoiceWay.Aloud
        isOff -> CallVoiceWay.Silent
        else -> CallVoiceWay.toOneself(playingOn)
    }

    private fun ownOutputs() = outputs().filter(CallVoicePlayer::isPrivate).toSet()

    private fun noLongerAloud() {
        if (!aloud) return
        aloud = false
        onNoLongerAloud()
    }
}

/**
 * The caller's sound on its way to the loudspeaker. It keeps at most
 * [LIMIT] samples and lets the oldest go: a voice that falls behind the
 * captions, or the minute kept while a speech model loads, played late
 * would talk over what is being said now.
 */
internal class CallVoiceQueue {
    private val lock = Object()
    private val chunks = ArrayDeque<ShortArray>()
    private var held = 0
    private var woken = false

    fun add(samples: FloatArray) {
        if (samples.isEmpty()) return
        val pcm = ShortArray(samples.size) { (samples[it].coerceIn(-1f, 1f) * Short.MAX_VALUE).toInt().toShort() }
        synchronized(lock) {
            chunks.addLast(pcm)
            held += pcm.size
            while (held > LIMIT && chunks.size > 1) held -= chunks.removeFirst().size
            lock.notifyAll()
        }
    }

    /** The next piece, waiting a moment for one; null when none came or [wake] was called. */
    fun take(waitMillis: Long = 200): ShortArray? = synchronized(lock) {
        if (chunks.isEmpty() && !woken) lock.wait(waitMillis)
        woken = false
        chunks.removeFirstOrNull()?.also { held -= it.size }
    }

    fun wake() = synchronized(lock) {
        woken = true
        lock.notifyAll()
    }

    fun clear() = synchronized(lock) {
        chunks.clear()
        held = 0
        woken = false
    }

    companion object {
        /** Four tenths of a second. */
        const val LIMIT = 6_400
    }
}
