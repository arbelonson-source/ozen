package com.arbelonson.ozen.core

object CaptionSpeechLanguage {
    private val nonLatin = setOf(
        "he", "iw", "yi", "am", "ar", "fa", "ur", "ru", "uk", "bg", "sr", "el", "hi", "th", "zh", "ja", "ko", "ka", "hy",
    )

    private val ukrainianOnly = setOf(0x0404, 0x0406, 0x0407, 0x0454, 0x0456, 0x0457, 0x0490, 0x0491)

    private class Script(val ranges: List<IntRange>, val tag: String, val keeps: Set<String>)

    private val scripts = listOf(
        Script(listOf(0x05D0..0x05EA, 0xFB1D..0xFB4F), "he", emptySet()),
        Script(listOf(0x0600..0x06FF, 0x0750..0x077F, 0x08A0..0x08FF, 0xFB50..0xFDFF, 0xFE70..0xFEFF), "ar", setOf("ar", "fa", "ur")),
        Script(listOf(0x1200..0x139F, 0x2D80..0x2DDF, 0xAB00..0xAB2F), "am", setOf("am")),
        Script(listOf(0x0900..0x097F, 0xA8E0..0xA8FF), "hi", setOf("hi", "mr", "ne")),
        Script(listOf(0x3040..0x30FF, 0x31F0..0x31FF, 0xFF66..0xFF9F), "ja", setOf("ja")),
        Script(listOf(0xAC00..0xD7AF, 0x1100..0x11FF, 0x3130..0x318F, 0xA960..0xA97F, 0xD7B0..0xD7FF), "ko", setOf("ko")),
        Script(listOf(0x3400..0x4DBF, 0x4E00..0x9FFF, 0xF900..0xFAFF, 0x20000..0x2A6DF), "zh-Hans", setOf("zh", "ja", "ko")),
        Script(listOf(0x0400..0x052F, 0x1C80..0x1C8F, 0x2DE0..0x2DFF, 0xA640..0xA69F), "ru", setOf("ru", "uk")),
    )

    fun bcp47(line: String, languageCode: String): String {
        val setting = languageCode.trim()
        val fallback = setting.ifEmpty { "en" }
        val base = fallback.split('-', '_').firstOrNull { it.isNotEmpty() }?.lowercase() ?: ""
        val letters = line.codePoints().toArray().filter { Character.isAlphabetic(it) }
        val script = scripts.firstOrNull { s -> letters.any { cp -> s.ranges.any { cp in it } } }
        if (script != null) {
            if (base in script.keeps) return withScript(fallback)
            if (script.tag == "ru" && letters.any { it in ukrainianOnly }) return "uk"
            return script.tag
        }
        if (letters.none(::isLatinLetter)) return withScript(fallback)
        if (letters.any { !isLatinLetter(it) }) return withScript(fallback)
        return if (base in nonLatin) "en" else fallback
    }

    private fun withScript(tag: String): String =
        if (base(tag) == "zh" && script(tag) == null) "zh-Hans" else tag

    fun sameVoice(tag: String, phoneTag: String): Boolean {
        if (base(tag) != base(phoneTag)) return false
        val first = script(tag) ?: bareChinese(tag)
        val second = script(phoneTag)
        return first == null || second == null || first == second
    }

    private fun bareChinese(tag: String) = if (base(tag) == "zh" && parts(tag).size == 1) "hans" else null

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

    private fun isLatinLetter(cp: Int) = Character.isAlphabetic(cp) && (cp < 0x250 || cp in 0x1E00..0x1EFF)
}
