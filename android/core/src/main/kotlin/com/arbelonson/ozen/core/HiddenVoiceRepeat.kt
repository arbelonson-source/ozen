package com.arbelonson.ozen.core

import java.text.Normalizer

object HiddenVoiceRepeat {
    internal const val RECENT_LINES = 4
    private const val RECENT_SECONDS = 20.0

    fun matches(candidate: TranscriptSegment, segments: List<TranscriptSegment>, now: Double, allowShort: Boolean = false): Boolean {
        if (segments.isEmpty()) return false
        val words = tokens(candidate.text)
        if (!distinctive(words, allowShort)) return false
        return recentMatch(candidate, segments, now) { it == words }
    }

    fun isPossiblePrefix(candidate: TranscriptSegment, segments: List<TranscriptSegment>, now: Double, allowShort: Boolean = false): Boolean {
        if (segments.isEmpty()) return false
        val words = tokens(candidate.text)
        if (words.isEmpty()) return false
        return recentMatch(candidate, segments, now) { shown ->
            if (words.size > shown.size || !distinctive(shown, allowShort)) return@recentMatch false
            for (index in 0 until words.lastIndex) {
                if (words[index] != shown[index]) return@recentMatch false
            }
            val last = words.last()
            val target = shown[words.lastIndex]
            target == last || (target.startsWith(last) && target.codePoints().allMatch { Character.isLetter(it) })
        }
    }

    private inline fun recentMatch(
        candidate: TranscriptSegment,
        segments: List<TranscriptSegment>,
        now: Double,
        match: (List<String>) -> Boolean,
    ): Boolean = segments.takeLast(RECENT_LINES).any { shown ->
        shown.isCommitted && shown.id != candidate.id &&
            now - shown.lastUpdateTimestamp in 0.0..RECENT_SECONDS && match(tokens(shown.text))
    }

    private fun distinctive(tokens: List<String>, allowShort: Boolean = false): Boolean {
        if (allowShort && tokens.size == 1 && tokens.single().codePoints().allMatch { Character.isDigit(it) }) return true
        var letters = 0
        var han = 0
        var wordCount = 0
        val distinctWords = HashSet<String>()
        for (token in tokens) {
            var hasWord = false
            var index = 0
            while (index < token.length) {
                val point = token.codePointAt(index)
                index += Character.charCount(point)
                if (Character.isLetter(point)) {
                    if (allowShort) return true
                    hasWord = true
                    letters++
                    if (point in 0x4E00..0x9FFF || point in 0x3400..0x4DBF || point in 0x20000..0x323AF) han++
                } else if (Character.isDigit(point)) {
                    hasWord = true
                }
            }
            if (hasWord) {
                wordCount++
                distinctWords += token
            }
            if (han >= 12 || (letters >= 12 && wordCount >= 4 && distinctWords.size >= 3)) return true
        }
        return false
    }

    private val enclosedAmount = Regex("""\(\p{Zs}*(\p{Sc}\p{Zs}*\p{Nd}+(?:[.,\u066B]\p{Nd}+)*)\p{Zs}*\)""")

    private fun tokens(text: String): List<String> {
        val plain = HebrewText.stripNiqqud(HebrewText.removingDirectionMarks(text))
        val signed = if ('(' in plain) enclosedAmount.replace(plain, " -\$1 ") else plain
        val points = Normalizer.normalize(signed.lowercase(), Normalizer.Form.NFC).codePoints().toArray()
        val tokens = mutableListOf<String>()
        val current = StringBuilder()
        fun finish() {
            if (current.isEmpty()) return
            tokens.add(current.toString())
            current.clear()
        }
        for ((index, point) in points.withIndex()) {
            if (isSpace(point) || (isPunctuation(point) && !numericMark(points, index))) {
                finish()
            } else {
                current.appendCodePoint(point)
            }
        }
        finish()
        return tokens
    }

    private fun numericMark(points: IntArray, index: Int): Boolean {
        val mark = points[index]
        if (mark == '%'.code || mark == 0x066A || mark == 0x2030) return true
        if (mark == '*'.code || mark == '#'.code) {
            return (index > 0 && Character.isDigit(points[index - 1])) ||
                (index < points.lastIndex && Character.isDigit(points[index + 1]))
        }
        var next = index + 1
        if (mark == '-'.code) {
            while (next < points.size && isSpace(points[next])) next++
            if (next < points.size && Character.getType(points[next]).toByte() == Character.CURRENCY_SYMBOL) {
                next++
                while (next < points.size && isSpace(points[next])) next++
            }
            if (next < points.size && isDecimalMark(points[next])) next++
        }
        if (next >= points.size || !Character.isDigit(points[next])) return false
        return (index > 0 && Character.isDigit(points[index - 1])) || mark == '-'.code || isDecimalMark(mark)
    }

    private fun isDecimalMark(point: Int) = point == '.'.code || point == ','.code || point == 0x066B

    private fun isSpace(point: Int) = Character.isSpaceChar(point) || point in 0x09..0x0D || point == 0x85

    private fun isPunctuation(point: Int): Boolean = when (Character.getType(point).toByte()) {
        Character.CONNECTOR_PUNCTUATION, Character.DASH_PUNCTUATION, Character.START_PUNCTUATION,
        Character.END_PUNCTUATION, Character.INITIAL_QUOTE_PUNCTUATION, Character.FINAL_QUOTE_PUNCTUATION,
        Character.OTHER_PUNCTUATION,
        -> true
        else -> false
    }
}
