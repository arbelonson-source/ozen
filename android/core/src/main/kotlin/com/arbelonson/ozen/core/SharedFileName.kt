package com.arbelonson.ozen.core

import java.text.BreakIterator
import java.util.Locale

object SharedFileName {
    private const val FALLBACK = "recording"
    private const val LONGEST = 80
    private const val MOST_BYTES = 200
    private val REFUSED = Regex("[\\\\/:*?\"<>|\\p{Cntrl}]")
    private val INVISIBLE = Regex("[\\u202A-\\u202E\\u2066-\\u2069\\u200E\\u200F\\u061C\\u2028\\u2029\\u200B\\uFEFF]")

    fun make(name: String): String {
        val cleaned = withoutInvisible(name).replace(REFUSED, "_").trimEdges()
        val cut = cutToBytes(cutToCount(cleaned, LONGEST), MOST_BYTES).trimEdges()
        return cut.ifEmpty { FALLBACK }
    }

    internal fun clean(name: String, limitBytes: Int): String =
        cutToBytes(withoutInvisible(name).replace(REFUSED, "_").trimEdges(), limitBytes).trimEdges()

    private fun String.trimEdges() = trim { it == '.' || it == '‌' || it.isWhitespace() }

    private fun isPictographic(point: Int) =
        point in 0x1F000..0x1FAFF || point in 0x2190..0x2BFF || point == 0xFE0F

    private fun isTag(point: Int) = point in 0xE0020..0xE007F

    private fun canJoin(point: Int) =
        Character.isLetter(point) || isPictographic(point) ||
            Character.getType(point).let { it == Character.NON_SPACING_MARK.toInt() || it == Character.COMBINING_SPACING_MARK.toInt() || it == Character.ENCLOSING_MARK.toInt() }

    private fun withoutInvisible(text: String): String {
        val stripped = INVISIBLE.replace(text, "")
        val out = StringBuilder()
        var index = 0
        while (index < stripped.length) {
            val point = stripped.codePointAt(index)
            var next = index + Character.charCount(point)
            if (point == 0x1F3F4) {
                var end = next
                while (end < stripped.length && stripped.codePointAt(end).let { isTag(it) && it != 0xE007F }) end += 2
                if (end > next && end < stripped.length && stripped.codePointAt(end) == 0xE007F) next = end + 2
                out.append(stripped, index, next)
            } else if (point == 0x200D) {
                val joins = out.isNotEmpty() && next < stripped.length &&
                    canJoin(out.codePointBefore(out.length)) && canJoin(stripped.codePointAt(next))
                if (joins) out.appendCodePoint(point)
            } else if (!isTag(point)) {
                out.appendCodePoint(point)
            }
            index = next
        }
        return out.toString()
    }

    private fun cutToCount(text: String, limit: Int): String {
        val clusters = BreakIterator.getCharacterInstance(Locale.ROOT)
        clusters.setText(text)
        var end = 0
        var count = 0
        var next = clusters.next()
        while (next != BreakIterator.DONE && count < limit) {
            end = next
            count++
            next = clusters.next()
        }
        return text.substring(0, end)
    }

    private fun cutToBytes(text: String, limit: Int): String {
        val clusters = BreakIterator.getCharacterInstance(Locale.ROOT)
        clusters.setText(text)
        var bytes = 0
        var end = 0
        var next = clusters.next()
        while (next != BreakIterator.DONE) {
            bytes += text.substring(end, next).toByteArray(Charsets.UTF_8).size
            if (bytes > limit) break
            end = next
            next = clusters.next()
        }
        return text.substring(0, end)
    }
}
