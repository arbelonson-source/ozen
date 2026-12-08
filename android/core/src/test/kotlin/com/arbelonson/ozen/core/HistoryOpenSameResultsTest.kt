package com.arbelonson.ozen.core

import java.util.Random
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class HistoryOpenSameResultsTest {
    private val pieces = listOf(
        " ", " ", " ", " ", "  ", "\n", " ", "　", "-", "־", "/", "—", ",", ".", ":", "?", "…", "\"", "'", "’", "(", ")", "%", "₪", "$", "+", "^", "`",
        "‎", "‏", "​", "­", "️", "́", "̆", "̃", "َ", "ـ", "ָ", "׀",
        "a", "b", "e", "n", "é", "İ", "A", "ё", "и", "й", "ñ", "7", "3", "10:30", "050-1234567", "½", "Ⅳ", "😀", "𝐀", "𝟗",
        "的", "三", "点", "两", "片", "한", "é", "ع", "ل", "ى",
        "היום", "שלוש", "שלושה", "ובשש", "פעם", "ביום", "אחת", "אחד", "שני", "השני", "חצי", "כדורים", "אף", "של", "הרופא",
        "three", "twenty", "once", "a day", "pills", "half", "one", "the", "o'clock", "at", "trois", "fois", "par jour", "tres", "veces", "drei", "Uhr", "три", "раза", "في", "ثلاث", "مرات", "तीन", "ሦስት",
    )

    private fun lines(count: Int): List<String> {
        val random = Random(20261208)
        return (0 until count).map { buildString { repeat(random.nextInt(14)) { append(pieces[random.nextInt(pieces.size)]) } } }
    }

    private fun wordsBefore(text: String): Int {
        var han = 0
        val rest = StringBuilder()
        var i = 0
        while (i < text.length) {
            val cp = text.codePointAt(i)
            i += Character.charCount(cp)
            if (cp in 0x3400..0x4DBF || cp in 0x4E00..0x9FFF || cp in 0x20000..0x323AF) {
                han++
                rest.append(' ')
            } else {
                rest.appendCodePoint(cp)
            }
        }
        if (han == 0) return HebrewText.words(text).size
        return han + HebrewText.words(rest.toString()).count { token -> token.any { it.isLetterOrDigit() } }
    }

    private fun words(text: String) =
        ConversationStats.compute(listOf(SavedSegment(UUID(0, 0), text, null, null, 0.0, true))).totalWords

    @Test
    fun `the summary counts the words of any line as it did when it made a normalised copy of it`() {
        val spaces = (0..0x3100).map { "ab${String(Character.toChars(it))}cd ${String(Character.toChars(it))} 的" }
        val every = (0..0x3FFFF).filter { it !in 0xD800..0xDFFF }.map { "x ${String(Character.toChars(it))} y" }
        for (text in lines(20_000) + spaces + every) {
            val before = wordsBefore(text)
            val now = words(text)
            if (before != now) assertEquals(before, now, text.codePoints().toArray().joinToString(" ") { "U+%04X".format(it) })
        }
    }

    @Test
    fun `the same lines are picked for numbers mentioned in every language as before the scan was made cheaper`() {
        val found = listOf("he", "en", "fr", "es", "de", "pt", "ru", "uk", "ar", "hi", "am", "zh").joinToString("\n") { language ->
            val bits = lines(6_000).map { NumberEmphasis.hasListableNumber(it, language, NumberText.usesDecimalComma(UILanguage.match(language)!!)) }
            var mix = 1_125_899_906_842_597L
            for (bit in bits) mix = 31 * mix + if (bit) 1 else 2
            "$language ${bits.count { it }} $mix"
        }
        assertEquals(FOUND_BEFORE, found)
    }

    @Test
    fun `a line with no digit and nothing that ends like a counting word is passed over before it is split`() {
        for (line in listOf("", "היום נדבר על העיר", "A long lecture about the pharmacy", "כן, בסדר גמור.", "הרופא דיבר אתנו")) {
            assertFalse(NumberEmphasis.mayHaveACount(line), line)
        }
        for (line in listOf("בחדר 214", "שלושה כדורים", "ובשש.", "פעם ביום", "שָׁלוֹשׁ", "½ כוס", "𝟗", "אחד")) {
            assertTrue(NumberEmphasis.mayHaveACount(line), line)
        }
    }

    @Test
    fun `a saved conversation with a replacement character in it is read, and one with broken bytes is not`() {
        val directory = kotlin.io.path.createTempDirectory("history-utf8").toFile()
        try {
            val store = TranscriptHistoryStore(directory)
            val said = SavedSegment(UUID(1, 2), "a \uFFFD שלום 😀", null, null, 1.0, true)
            val record = TranscriptSessionRecord(startedAt = 1.0, engine = TranscriptionEngineKind.HomeServer, modelVariant = null, inputName = null, segments = listOf(said))
            store.save(record)
            assertEquals(listOf(said), store.loadThrowing(record.id)?.segments)
            val file = directory.listFiles()!!.single { it.name.endsWith(".json") && it.readText().contains("startedAt") && it.readText().contains("segments") }
            val whole = file.readBytes()
            val at = whole.decodeToString().substringBefore("a \uFFFD").encodeToByteArray().size
            for (broken in listOf(byteArrayOf(0xC3.toByte()), byteArrayOf(0xED.toByte(), 0xA0.toByte(), 0x80.toByte()), byteArrayOf(0xFF.toByte()))) {
                file.writeBytes(whole.copyOfRange(0, at) + broken + whole.copyOfRange(at, whole.size))
                assertNull(store.loadThrowing(record.id))
            }
        } finally {
            directory.deleteRecursively()
        }
    }

    private companion object {
        const val FOUND_BEFORE =
            "he 2016 2714685581795957181\nen 2055 204000127635479200\nfr 2036 6822982135902754233\nes 2061 -5115834869147481344\nde 2040 7050043938789868917\npt 2016 2714685581795957181\nru 2043 4629857842204150300\nuk 2043 4629857842204150300\nar 2035 4799717120120920028\nhi 2033 -8027942199991193318\nam 2029 4070225839131167838\nzh 1209 3928589774001948346"
    }
}
