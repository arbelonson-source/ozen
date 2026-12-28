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
    fun canRead(language: UILanguage): Boolean =
        !network && !needsDownload && locale.language == Locale.forLanguageTag(language.speechVoiceCode).language

    companion object {
        fun choose(voices: List<ReplyVoice>, language: UILanguage, preferred: String?): ReplyVoice? {
            val target = Locale.forLanguageTag(language.speechVoiceCode)
            return voices.filter { it.canRead(language) }
                .maxWithOrNull(compareBy<ReplyVoice> { it.name == preferred }.thenBy { it.locale == target }.thenBy { it.quality })
        }
    }
}
