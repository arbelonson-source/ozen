package com.arbelonson.ozen

import com.arbelonson.ozen.core.UILanguage
import java.util.Locale

internal data class ReplyVoice(
    val name: String,
    val locale: Locale,
    val quality: Int,
    val network: Boolean,
    val needsDownload: Boolean,
) {
    private fun matches(language: UILanguage): Boolean =
        locale.language == Locale.forLanguageTag(language.speechVoiceCode).language

    fun canRead(language: UILanguage): Boolean = !network && !needsDownload && matches(language)

    companion object {
        fun keepLooking(
            voices: List<ReplyVoice>,
            found: Set<UILanguage>,
            requested: UILanguage?,
            installed: Set<UILanguage>?,
            elapsed: Long,
        ): Boolean {
            // A restarted engine took 20 seconds to restore a voice that
            // worked moments earlier. Only that pending reply gets extra time.
            if (requested != null && requested in installed.orEmpty() && requested !in found &&
                voices.any { !it.network && it.needsDownload && it.matches(requested) }
            ) return elapsed < 30_000L
            val waitMillis = if (requested != null) 15_000L else 7_000L
            return found.isEmpty() && voices.any { !it.network && it.needsDownload } && elapsed < waitMillis
        }

        fun choose(voices: List<ReplyVoice>, language: UILanguage, preferred: String?): ReplyVoice? {
            val target = Locale.forLanguageTag(language.speechVoiceCode)
            return voices.filter { it.canRead(language) }
                .maxWithOrNull(compareBy<ReplyVoice> { it.name == preferred }.thenBy { it.locale == target }.thenBy { it.quality })
        }
    }
}
