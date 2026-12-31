package com.arbelonson.ozen

import android.app.NotificationManager
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import androidx.compose.ui.text.AnnotatedString
import com.arbelonson.ozen.core.AlertSuggestions
import com.arbelonson.ozen.core.AlertVibration
import com.arbelonson.ozen.core.KeywordAttentionPolicy
import com.arbelonson.ozen.core.KeywordHit
import com.arbelonson.ozen.core.KeywordPill
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.SoundEvent
import com.arbelonson.ozen.core.TranscriptSegment
import com.arbelonson.ozen.core.UILanguage
import java.util.UUID
import kotlin.math.roundToInt
import kotlin.math.roundToLong

data class HeardWord(val id: UUID, val said: String, val at: Double, val line: UUID? = null, val quoted: Boolean = true)

class KeywordAttention(private val policy: KeywordAttentionPolicy = KeywordAttentionPolicy()) {
    fun claim(hits: List<KeywordHit>): HeardWord? =
        hits.filter { policy.claimAttention(it.match.alertID, it.timestamp) }
            .firstOrNull()
            ?.let {
                val said = AlertSuggestions.said(it.match, Localization.language)
                HeardWord(it.id, said, it.timestamp, line = it.segmentID, quoted = said == it.match.matchedText)
            }
}

fun AlertVibration.waveform(): Pair<LongArray, IntArray> {
    val timings = mutableListOf<Long>()
    val amplitudes = mutableListOf<Int>()
    var at = 0.0
    for (pulse in pulses.sortedBy { it.start }) {
        timings += ((pulse.start - at) * 1_000).roundToLong().coerceAtLeast(0)
        amplitudes += 0
        timings += (pulse.duration * 1_000).roundToLong()
        amplitudes += (pulse.intensity * 255).roundToInt().coerceIn(1, 255)
        at = pulse.end
    }
    return timings.toLongArray() to amplitudes.toIntArray()
}

fun phoneVibrator(context: Context): Vibrator? = if (Build.VERSION.SDK_INT >= 31) {
    context.getSystemService(VibratorManager::class.java)?.defaultVibrator
} else {
    context.getSystemService(Vibrator::class.java)
}

object Buzz {
    enum class Usage { Alarm, Notification }

    fun usageFor(importance: SoundEvent.Importance?): Usage =
        if (importance == SoundEvent.Importance.Critical) Usage.Alarm else Usage.Notification

    /**
     * Whether the emergency notification just posted stays still, so its buzz
     * has to be played as an alarm's. Android drops a notification's buzz
     * while the ringer is silent, even one let through Do Not Disturb, and a
     * phone on silent is what a deaf person carries. A silent channel, buzzing turned off for
     * Emergency alerts, or a Do Not Disturb they don't get through, is the
     * person's own choice and stays.
     */
    fun emergencyNeedsItsOwn(
        ringerSilent: Boolean,
        channelImportance: Int?,
        channelVibrates: Boolean,
        passesDoNotDisturb: Boolean,
        interruptionFilter: Int,
    ): Boolean =
        ringerSilent && channelVibrates && EmergencyChannelNotice.loud(channelImportance) &&
            !AlertNotifier.buzzMuted(passesDoNotDisturb, interruptionFilter, ringerSilent = false)

    var emergencyIsStill: (Context) -> Boolean = { context ->
        val manager = context.getSystemService(NotificationManager::class.java)
        val channel = manager.getNotificationChannel(AlertNotifier.ALARM_CHANNEL_ID)
        emergencyNeedsItsOwn(
            ringerSilent = context.getSystemService(AudioManager::class.java)?.ringerMode == AudioManager.RINGER_MODE_SILENT,
            channelImportance = channel?.importance,
            channelVibrates = channel?.shouldVibrate() == true,
            passesDoNotDisturb = channel?.canBypassDnd() == true,
            interruptionFilter = manager.currentInterruptionFilter,
        )
    }

    var play: (Context, AlertVibration, SoundEvent.Importance?) -> Unit = { context, vibration, importance ->
        val vibrator = phoneVibrator(context)
        val (timings, amplitudes) = vibration.waveform()
        if (vibrator?.hasVibrator() == true) {
            val effect = VibrationEffect.createWaveform(timings, amplitudes, -1)
            val usage = usageFor(importance)
            if (Build.VERSION.SDK_INT >= 33) {
                val kind = if (usage == Usage.Alarm) VibrationAttributes.USAGE_ALARM else VibrationAttributes.USAGE_NOTIFICATION
                vibrator.vibrate(effect, VibrationAttributes.Builder().setUsage(kind).build())
            } else {
                val kind = if (usage == Usage.Alarm) AudioAttributes.USAGE_ALARM else AudioAttributes.USAGE_NOTIFICATION
                @Suppress("DEPRECATION")
                vibrator.vibrate(effect, AudioAttributes.Builder().setUsage(kind).build())
            }
        }
    }
}

/** What TalkBack says when a word alert fires: the pill's own text, as the iPhone's VoiceOver says it. */
object HeardWordAnnouncement {
    fun text(word: HeardWord, segments: List<TranscriptSegment>, showSpeakerNames: Boolean, nameOf: (TranscriptSegment) -> String, language: UILanguage = Localization.language): String {
        val speaker = segments.firstOrNull { it.id == word.line }
            ?.takeIf { showSpeakerNames && it.speakerClusterID != null }
            ?.let(nameOf)
        return KeywordPill.text(word.said, speaker, language)
    }

    fun spoken(word: HeardWord, segments: List<TranscriptSegment>, showSpeakerNames: Boolean, nameOf: (TranscriptSegment) -> String, languageCode: String, language: UILanguage = Localization.language): AnnotatedString {
        val whole = text(word, segments, showSpeakerNames, nameOf, language)
        val line = segments.firstOrNull { it.id == word.line }
        val quoted = words(word.said)
        if (line == null || !word.quoted || quoted.isEmpty() || !words(line.text).contains(quoted)) return AnnotatedString(whole)
        return CaptionSpeechText.line(whole, word.said, line.languageCode(languageCode))
    }

    private val notWord = Regex("[^\\p{L}\\p{N}\\p{Mn}]+")

    private fun words(text: String): String = text.lowercase().split(notWord).filter { it.isNotEmpty() }.joinToString(" ")
}
