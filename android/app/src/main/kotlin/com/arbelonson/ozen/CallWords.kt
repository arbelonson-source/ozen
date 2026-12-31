package com.arbelonson.ozen

import com.arbelonson.ozen.core.HebrewText
import java.util.UUID

/**
 * How a call's words flow on the simple call screen: like captions on
 * television, in one size for the whole call, by whole lines, and without a
 * break where only the engine began a new row. The numbers and cases are
 * shared with the iPhone (Tests/Fixtures/logic/call-words.json).
 */
internal object CallWords {
    /** At least so many lines have room, and so many with the phone sideways. */
    const val WHOLE_LINES = 7
    const val WHOLE_LINES_SIDEWAYS = 3

    /**
     * Smaller than this it isn't a screen of very large words any more, and
     * on the smallest screens fewer lines have to do.
     */
    const val SMALLEST = 30.0

    /** Between two paragraphs, in lines. */
    const val PARAGRAPH_GAP = 0.5
    const val PAUSE_SECONDS = 1.5
    const val SPOKEN_WORDS_PER_SECOND = 2.5

    /** After a finger pulled earlier words back. */
    const val RETURNS_AFTER_SECONDS = 5.0

    /**
     * The one size of a call: the screen's largest, or smaller so that
     * enough whole lines fit. It follows only from the room and from the
     * person's own setting, never from the words.
     */
    fun size(largest: Double, room: Double, sideways: Boolean, lineHeight: (Double) -> Double): Double {
        val lines = if (sideways) WHOLE_LINES_SIDEWAYS else WHOLE_LINES
        var size = largest
        while (size > SMALLEST && lineHeight(size) * lines > room) size = maxOf(SMALLEST, size - 1)
        return size
    }

    /**
     * How many whole lines fit, counted from the newest one up. The
     * paragraphs' numbers of lines, the oldest first.
     */
    fun linesShown(room: Double, lineHeight: Double, paragraphs: List<Int>): Int {
        var shown = 0
        var left = room + 0.5
        for ((above, lines) in paragraphs.asReversed().withIndex()) {
            if (above > 0) left -= lineHeight * PARAGRAPH_GAP
            val fit = minOf(lines, maxOf(0, (left / lineHeight).toInt()))
            shown += fit
            if (fit < lines) break
            left -= fit * lineHeight
        }
        return shown
    }

    /**
     * How much stays empty under the newest line, in pixels. A correction
     * that takes a line away leaves its place free for the next words: moved
     * back down, they would jump under the reader's eyes.
     */
    fun emptyBelow(height: Float, tallest: Float, lineHeight: Float): Float =
        (tallest - height).takeIf { it > 0 && it <= lineHeight * 1.5f + 1 } ?: 0f
}

/**
 * Puts the engine's rows together into paragraphs. A row that follows
 * without a pause goes on where the last one ended, so no word stands alone
 * because of a cut that nobody heard. What was decided when a row came
 * stays: the words never move because its times were corrected.
 */
internal class CallParagraphs {
    /** [start] and [last]: when its first and its latest words came. [spoken] is without the marks for drawing. */
    data class Row(val id: UUID, val text: String, val start: Double, val last: Double, val spoken: String = text, val rightToLeft: Boolean = false)

    /** [id] is its first row's. */
    data class Paragraph(val id: UUID, val text: String, val spoken: String, val rightToLeft: Boolean)

    private val beginsParagraph = HashMap<UUID, Boolean>()

    fun join(rows: List<Row>): List<Paragraph> {
        val paragraphs = ArrayList<Paragraph>()
        var before: Row? = null
        for (row in rows) {
            val text = row.text.trim()
            if (text.isEmpty()) continue
            val above = before
            val begins = above == null || beginsParagraph.getOrPut(row.id) { isAfterAPause(row, above) }
            before = row
            val last = paragraphs.lastOrNull()
            if (begins || last == null) {
                paragraphs += Paragraph(row.id, text, row.spoken.trim(), row.rightToLeft)
            } else {
                paragraphs[paragraphs.lastIndex] = last.copy(text = joined(last.text, text), spoken = joined(last.spoken, row.spoken.trim()))
            }
        }
        return paragraphs
    }

    companion object {
        /**
         * A row shows up only once some of it was said. An engine that gives
         * whole sentences shows it when all of it was: that time was no
         * silence.
         */
        private fun isAfterAPause(row: Row, before: Row): Boolean {
            val words = wordCount(row.spoken)
            val said = if (row.start == row.last) words else minOf(words, 2)
            return row.start - before.last - said / CallWords.SPOKEN_WORDS_PER_SECOND >= CallWords.PAUSE_SECONDS
        }

        private fun wordCount(text: String): Int {
            val han = text.codePoints().filter(::isHan).count().toInt()
            if (han == 0) return HebrewText.words(text).size
            val rest = buildString { text.codePoints().forEach { if (isHan(it)) append(' ') else appendCodePoint(it) } }
            return han + HebrewText.words(rest).size
        }

        private fun isHan(letter: Int) = letter in 0x3400..0x4DBF || letter in 0x4E00..0x9FFF || letter in 0x20000..0x323AF

        /** Chinese and Japanese are written without spaces. */
        private fun joined(first: String, second: String): String {
            if (first.isEmpty() || second.isEmpty()) return first + second
            val close = isWrittenWithoutSpaces(first.codePointBefore(first.length)) && isWrittenWithoutSpaces(second.codePointAt(0))
            return if (close) first + second else "$first $second"
        }

        private fun isWrittenWithoutSpaces(letter: Int) =
            letter in 0x3000..0x30FF || letter in 0xFF00..0xFFEF || isHan(letter)
    }
}
