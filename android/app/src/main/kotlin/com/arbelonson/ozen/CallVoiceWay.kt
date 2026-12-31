package com.arbelonson.ozen

import android.content.Context
import android.media.AudioDeviceInfo
import android.os.PowerManager

internal data class CallVoiceWay(val isHeard: Boolean, val isAtTheEar: Boolean, val cancelsEcho: Boolean) {
    companion object {
        val Silent = CallVoiceWay(isHeard = false, isAtTheEar = false, cancelsEcho = false)

        fun of(outputs: List<Int>, aloud: Boolean, phoneSpeaks: Boolean): CallVoiceWay {
            if (phoneSpeaks) return Silent
            if (aloud) return CallVoiceWay(isHeard = true, isAtTheEar = false, cancelsEcho = true)
            val own = outputs.filter(CallVoicePlayer::isPrivate)
            return CallVoiceWay(own.isNotEmpty(), own.isNotEmpty() && own.all { it == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE }, cancelsEcho = false)
        }
    }
}

internal class ScreenOffAtTheEar(private val lock: TimedLock?) {
    private var held = false

    fun set(on: Boolean) {
        if (on == held) return
        held = on
        if (on) lock?.acquire(LONGEST_CALL_MILLIS) else lock?.release()
    }

    companion object {
        const val TAG = "ozen:call-at-the-ear"
        const val LONGEST_CALL_MILLIS = 5 * 60 * 60_000L

        fun of(context: Context) = ScreenOffAtTheEar(proximityLock(context.getSystemService(PowerManager::class.java)))

        private fun proximityLock(power: PowerManager): TimedLock? {
            if (!power.isWakeLockLevelSupported(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK)) return null
            val raw = power.newWakeLock(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK, TAG).apply { setReferenceCounted(false) }
            return object : TimedLock {
                override fun acquire(timeoutMillis: Long) = raw.acquire(timeoutMillis)

                override fun release() {
                    if (raw.isHeld) raw.release(PowerManager.RELEASE_FLAG_WAIT_FOR_NO_PROXIMITY)
                }
            }
        }
    }
}
