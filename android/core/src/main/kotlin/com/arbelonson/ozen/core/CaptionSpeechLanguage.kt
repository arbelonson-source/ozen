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

    fun sameVoice(tag: String, phoneTag: String): Boolean {
        if (base(tag) != base(phoneTag)) return false
        val first = script(tag)
        val second = script(phoneTag)
        return first == null || second == null || first == second
    }

    private fun parts(tag: String) = tag.split('-', '_').filter { it.isNotEmpty() }

    private fun base(tag: String): String {
        val language = parts(tag).firstOrNull()?.lowercase() ?: ""
        return if (language == "iw") "he" else language
    }

    private fun script(tag: String): String? {
        val subtags = parts(tag).drop(1)
        subtags.firstOrNull { it.length == 4 && it.all(Char::isLetter) }?.let { return it.lowercase() }
        if (base(tag) != "zh") return null
        return when (subtags.firstOrNull { it.length == 2 && it.all(Char::isLetter) }?.uppercase()) {
            "TW", "HK", "MO" -> "hant"
            "CN", "SG" -> "hans"
            else -> null
        }
    }

    private fun isHebrewLetter(cp: Int) = cp in 0x05D0..0x05EA || cp in 0xFB1D..0xFB4F

    private fun isLatinLetter(cp: Int) = Character.isAlphabetic(cp) && (cp < 0x250 || cp in 0x1E00..0x1EFF)
}
