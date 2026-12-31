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
    /**
     * At least so many lines have room: a word stays about seven seconds then,
     * for somebody who reads slowly. Whoever asks for large text gets larger
     * letters and fewer lines. The last is with the phone sideways.
     */
    const val WHOLE_LINES = 9
    const val WHOLE_LINES_LARGE = 7
    const val WHOLE_LINES_SIDEWAYS = 5

    /**
     * Smaller than this it isn't a screen of very large words any more, and
     * on the smallest screens fewer lines have to do.
     */
    const val SMALLEST = 30.0

    /** Captions drawn larger than this are large text: one and a half times the usual size, with the phone's own text size in it. */
    const val LARGE_CAPTIONS = 45.0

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
    fun size(largest: Double, room: Double, sideways: Boolean, large: Boolean, lineHeight: (Double) -> Double): Double {
        val lines = if (sideways) WHOLE_LINES_SIDEWAYS else if (large) WHOLE_LINES_LARGE else WHOLE_LINES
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
}

/**
 * Puts the engine's rows together into paragraphs. A row that follows
 * without a pause goes on where the last one ended, so no word stands alone
 * because of a cut that nobody heard. What was decided when a row came
 * stays: the words never move because its times were corrected.
 */
internal class CallParagraphs(
    /** With so many rows given, one that is missing at the top is not taken back but only too old. */
    private val many: Int = 100,
) {
    /** [start] and [last]: when its first and its latest words came. */
    data class Row(val id: UUID, val text: String, val start: Double, val last: Double, val rightToLeft: Boolean = false)

    /** [id] is its first row's. */
    data class Paragraph(val id: UUID, val text: String, val rightToLeft: Boolean)

    private val paragraphOf = HashMap<UUID, UUID>()
    private var all = emptyList<Row>()

    fun join(rows: List<Row>): List<Paragraph> {
        // The oldest rows of a long call still stand on the screen above the others.
        val tooOld = if (rows.size < many) 0 else all.indexOfFirst { it.id == rows.first().id }
        all = if (tooOld > 0) all.subList(0, tooOld) + rows else rows
        val paragraphs = ArrayList<Paragraph>()
        val text = StringBuilder()
        var first: Row? = null
        var before: Row? = null
        fun close() {
            first?.let { paragraphs += Paragraph(it.id, text.toString(), it.rightToLeft) }
            text.clear()
        }
        for (row in all) {
            val said = row.text.trim()
            if (said.isEmpty()) continue
            val above = before
            val id = paragraphOf.getOrPut(row.id) { if (above == null || isAfterAPause(row, above)) row.id else paragraphOf.getValue(above.id) }
            before = row
            if (id != first?.id) {
                close()
                first = row
            } else if (!isWrittenWithoutSpaces(text.codePointBefore(text.length)) || !isWrittenWithoutSpaces(said.codePointAt(0))) {
                text.append(' ')
            }
            text.append(said)
        }
        close()
        return paragraphs
    }

    companion object {
        /**
         * A row shows up only once some of it was said. An engine that gives
         * whole sentences shows it when all of it was: that time was no
         * silence.
         */
        private fun isAfterAPause(row: Row, before: Row): Boolean {
            val words = wordCount(row.text)
            val said = if (row.start == row.last) words else minOf(words, 2)
            return row.start - before.last - said / CallWords.SPOKEN_WORDS_PER_SECOND >= CallWords.PAUSE_SECONDS
        }

        private fun wordCount(text: String): Int {
            val han = text.codePoints().filter(::isHan).count().toInt()
            if (han == 0) return HebrewText.words(text).size
            val rest = buildString { text.codePoints().forEach { if (isHan(it)) append(' ') else appendCodePoint(it) } }
            return han + HebrewText.words(rest).size
        }

        internal fun isHan(letter: Int) = letter in 0x3400..0x4DBF || letter in 0x4E00..0x9FFF || letter in 0x20000..0x323AF

        /** Chinese and Japanese. */
        private fun isWrittenWithoutSpaces(letter: Int) = letter in 0x3000..0x30FF || letter in 0xFF00..0xFFEF || isHan(letter)
    }
}

/**
 * The lines of one paragraph on the simple call screen. The words are still
 * being corrected while they are read, so a line that has moved up stays as
 * it is: a full stop that comes or goes changes nothing but itself, and only
 * a word that no longer has room in its line makes the lines from there on
 * wrap anew. The last line takes the new words.
 *
 * The paragraph never gets shorter either. Lines a correction left over stay
 * free for the next words, so nothing moves down and up again. Shared with
 * the iPhone (Tests/Fixtures/logic/call-words.json).
 */
internal class CallLines {
    /** [key] is the word as it is compared: a comma or a capital changes nothing. */
    private class Word(val key: String, val from: Int, val to: Int)

    private var text = ""
    private var words = emptyList<Word>()

    /** Where each line begins. */
    private var starts = emptyList<Int>()

    var lines = emptyList<String>()
        private set

    /** [fits] says whether some words have room in one line. */
    fun update(text: String, fits: (String) -> Boolean) {
        if (text == this.text) return
        val new = wordsOf(text, fits)
        val kept = arrayListOf(0)
        if (starts.isNotEmpty()) {
            val origins = originsOf(new, words)
            for (start in starts.drop(1)) {
                val from = kept.last()
                val next = origins.indexOfLast { it != null && it < start } + 1
                if (next <= from || next >= new.size || !fits(text.part(new, from, next))) break
                kept += next
            }
        }
        this.text = text
        words = new
        if (new.isEmpty()) {
            kept.clear()
        } else {
            for (end in kept.last() + 1 until new.size) if (!fits(text.part(new, kept.last(), end + 1))) kept += end
        }
        starts = kept
        val now = kept.indices.map { text.part(new, kept[it], kept.getOrElse(it + 1) { new.size }) }
        lines = now + List(maxOf(0, lines.size - now.size)) { "" }
    }

    /** Another paragraph begins under it, and takes one of its free lines. */
    fun finish() {
        if (lines.lastOrNull() == "") lines = lines.dropLast(1)
    }

    private fun String.part(words: List<Word>, from: Int, to: Int) = substring(words[from].from, words[to - 1].to)

    companion object {
        /**
         * Only an ordinary space ends a word: a number and what it counts are
         * held together by another one. Chinese and Japanese are written
         * without spaces, and there every character can begin a line, but not
         * a comma. A word that no line holds is cut.
         */
        private fun wordsOf(text: String, fits: (String) -> Boolean): List<Word> {
            val words = ArrayList<Word>()
            var at = 0
            while (at < text.length) {
                if (text[at] == ' ' || text[at] == '\n') {
                    at += 1
                    continue
                }
                val first = words.size
                var from = at
                fun close(end: Int) {
                    if (words.size > first) {
                        while (from < end && !Character.isLetterOrDigit(text.codePointAt(from))) from = text.offsetByCodePoints(from, 1)
                        words[words.lastIndex] = words.last().let { Word(it.key, it.from, from) }
                    }
                    while (from < end) {
                        var cut = end
                        if (!fits(text.substring(from, end))) {
                            cut = text.offsetByCodePoints(from, 1)
                            while (cut < end && fits(text.substring(from, text.offsetByCodePoints(cut, 1)))) cut = text.offsetByCodePoints(cut, 1)
                        }
                        words += Word(keyOf(text.substring(from, cut)), from, cut)
                        from = cut
                    }
                }
                while (at < text.length && text[at] != ' ' && text[at] != '\n') {
                    val letter = text.codePointAt(at)
                    val next = at + Character.charCount(letter)
                    if (standsAlone(letter)) {
                        close(at)
                        words += Word(text.substring(at, next), at, next)
                        from = next
                    }
                    at = next
                }
                close(at)
            }
            return words
        }

        private fun keyOf(piece: String): String = piece.lowercase().filter(Char::isLetterOrDigit).ifEmpty { piece }

        private fun standsAlone(letter: Int) = letter in 0x3040..0x30FF || CallParagraphs.isHan(letter)

        /** Where each word stood before the text was changed; null for a new one. */
        private fun originsOf(new: List<Word>, old: List<Word>): List<Int?> {
            var same = 0
            while (same < new.size && same < old.size && new[same].key == old[same].key) same += 1
            var end = 0
            while (end < new.size - same && end < old.size - same && new[new.size - 1 - end].key == old[old.size - 1 - end].key) end += 1
            val origins = arrayOfNulls<Int>(new.size)
            for (at in 0 until same) origins[at] = at
            for (at in 1..end) origins[new.size - at] = old.size - at
            val rows = old.size - same - end
            val columns = new.size - same - end
            if (rows == 0 || columns == 0) return origins.asList()
            // The most words that can stay, for the rest of both texts from each place on.
            val most = Array(rows + 1) { IntArray(columns + 1) }
            for (i in rows - 1 downTo 0) for (j in columns - 1 downTo 0) {
                most[i][j] = if (old[same + i].key == new[same + j].key) most[i + 1][j + 1] + 1 else maxOf(most[i + 1][j], most[i][j + 1])
            }
            var i = 0
            var j = 0
            while (i < rows && j < columns) when {
                old[same + i].key == new[same + j].key -> origins[same + j++] = same + i++
                most[i + 1][j] >= most[i][j + 1] -> i += 1
                else -> j += 1
            }
            return origins.asList()
        }
    }
}
