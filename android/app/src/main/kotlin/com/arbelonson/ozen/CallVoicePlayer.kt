package com.arbelonson.ozen

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.os.Handler
import android.os.Looper
import kotlin.concurrent.thread

/**
 * The caller's own voice, for a person who hears some of it. It plays as a
 * phone call does: in the earpiece, or in the headset or hearing aids that
 * are connected, at the phone's call volume. The loudspeaker is only for
 * whoever asks for it, since a person who can't hear it has no way of
 * knowing that everyone around them does. A tablet has no earpiece, so it
 * stays silent until then.
 *
 * The phone's audio mode is left alone: switching it needs a permission
 * Ozen doesn't have, and [AndroidAudioCapture] reads it to tell a real
 * phone call.
 */
internal class CallVoicePlayer(context: Context) {
    private val manager = context.getSystemService(AudioManager::class.java)
    private val waiting = CallVoiceQueue()

    @Volatile private var running: Playing? = null

    /** The loudspeaker, asked for in the call's bar; off again for the next call. */
    @Volatile var aloud = false
        set(on) {
            field = on
            running?.route()
        }

    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT).setAudioAttributes(ATTRIBUTES).build()

    fun play(samples: FloatArray) {
        if (running != null) waiting.add(samples)
    }

    @Synchronized
    fun start() {
        if (running != null) return
        aloud = false
        waiting.clear()
        val track = runCatching { track() }.getOrNull() ?: return
        manager.requestAudioFocus(focus)
        running = Playing(track).also {
            it.route()
            it.worker.start()
        }
        manager.registerAudioDeviceCallback(outputsChanged, Handler(Looper.getMainLooper()))
    }

    @Synchronized
    fun stop() {
        val playing = running ?: return
        running = null
        waiting.wake()
        playing.worker.join(500)
        manager.unregisterAudioDeviceCallback(outputsChanged)
        manager.abandonAudioFocusRequest(focus)
    }

    /** A headset or a hearing aid connected or gone in the middle of a call. */
    private val outputsChanged = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) = running?.route() ?: Unit

        override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) = running?.route() ?: Unit
    }

    private inner class Playing(val track: AudioTrack) {
        @Volatile private var heard = true

        fun route() {
            val outputs = manager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
            track.preferredDevice = if (aloud) outputs.firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER } else null
            heard = aloud || outputs.any { isPrivate(it.type) }
        }

        val worker = thread(start = false, name = "ozen-call-voice") {
            try {
                track.play()
                while (running === this) {
                    val chunk = waiting.take() ?: continue
                    if (heard) track.write(chunk, 0, chunk.size, AudioTrack.WRITE_BLOCKING)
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
