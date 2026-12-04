package com.arbelonson.ozen.core

object CaptionSpeechLanguage {
    private val nonLatin = setOf(
        "he", "iw", "yi", "am", "ar", "fa", "ur", "ru", "uk", "bg", "sr", "el", "hi", "th", "zh", "ja", "ko", "ka", "hy",
    )

    fun bcp47(line: String, languageCode: String): String {
        val setting = languageCode.trim()
        val fallback = setting.ifEmpty { "en" }
        val letters = line.codePoints().toArray()
        if (letters.any(::isHebrewLetter)) return "he"
        if (letters.none(::isLatinLetter)) return fallback
        val base = fallback.split('-', '_').firstOrNull { it.isNotEmpty() }?.lowercase() ?: ""
        val hasOtherLetters = letters.any { Character.isAlphabetic(it) && !isLatinLetter(it) }
        if (hasOtherLetters) return fallback
        return if (base in nonLatin) "en" else fallback
    }

    fun sameVoice(tag: String, phoneTag: String): Boolean = base(tag) == base(phoneTag)

    private fun base(tag: String): String {
        val language = tag.split('-', '_').firstOrNull { it.isNotEmpty() }?.lowercase() ?: ""
        return if (language == "iw") "he" else language
    }

    private fun isHebrewLetter(cp: Int) = cp in 0x05D0..0x05EA || cp in 0xFB1D..0xFB4F

    private fun isLatinLetter(cp: Int) = Character.isAlphabetic(cp) && (cp < 0x250 || cp in 0x1E00..0x1EFF)
}
