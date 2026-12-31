package com.arbelonson.ozen

import java.io.File
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class CallWordsTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/call-words.json").readText(Charsets.UTF_8)).jsonObject

    private fun list(key: String, least: Int) = table.getValue(key).jsonArray.map { it.jsonObject }.also { assertTrue(it.size >= least) }

    private fun JsonObject.number(key: String) = getValue(key).jsonPrimitive.double

    private fun JsonObject.text(key: String) = getValue(key).jsonPrimitive.content

    @Test
    fun `both phones use the same numbers`() {
        assertEquals(table.number("wholeLines"), CallWords.WHOLE_LINES.toDouble())
        assertEquals(table.number("wholeLinesLarge"), CallWords.WHOLE_LINES_LARGE.toDouble())
        assertEquals(table.number("largeCaptions"), CallWords.LARGE_CAPTIONS)
        assertEquals(table.number("wholeLinesSideways"), CallWords.WHOLE_LINES_SIDEWAYS.toDouble())
        assertEquals(table.number("smallest"), CallWords.SMALLEST)
        assertEquals(table.number("paragraphGap"), CallWords.PARAGRAPH_GAP)
        assertEquals(table.number("pauseSeconds"), CallWords.PAUSE_SECONDS)
        assertEquals(table.number("spokenWordsPerSecond"), CallWords.SPOKEN_WORDS_PER_SECOND)
        assertEquals(table.number("returnsAfterSeconds"), CallWords.RETURNS_AFTER_SECONDS)
    }

    @Test
    fun `the size leaves enough whole lines, and only whole lines are counted`() {
        for (case in list("sizes", least = 8)) {
            assertEquals(case.number("size"), CallWords.size(case.number("largest"), case.number("room"), case.getValue("sideways").jsonPrimitive.boolean, case.getValue("large").jsonPrimitive.boolean) { it * 1.3 }, "$case")
        }
        for (case in list("shown", least = 6)) {
            assertEquals(case.getValue("shown").jsonPrimitive.int, CallWords.linesShown(case.number("room"), case.number("lineHeight"), case.getValue("paragraphs").jsonArray.map { it.jsonPrimitive.int }), "$case")
        }
    }

    @Test
    fun `rows that follow without a pause are one paragraph`() {
        for (case in list("rows", least = 7)) {
            val ids = HashMap<String, UUID>()
            val paragraphs = CallParagraphs()
            fun rows(key: String) = (case[key] as? JsonArray)?.map { row ->
                val (id, text, start, last) = row.jsonArray.map { it.jsonPrimitive }
                CallParagraphs.Row(ids.getOrPut(id.content, UUID::randomUUID), text.content, start.double, last.double)
            }
            val first = paragraphs.join(rows("rows")!!)
            val joined = rows("then")?.let(paragraphs::join) ?: first
            assertEquals(case.getValue("paragraphs").jsonArray.map { it.jsonPrimitive.content }, joined.map { it.text }, case.text("name"))
            assertEquals(ids["a"], joined.first().id, case.text("name"))
        }
    }

    @Test
    fun `the words of a paragraph never move because more rows come after it`() {
        val paragraphs = CallParagraphs()
        val rows = ArrayList<CallParagraphs.Row>()
        var before = emptyList<CallParagraphs.Paragraph>()
        for (index in 0 until 40) {
            val start = index * 3.0 + if (index % 9 == 0) 4 else 0
            rows += CallParagraphs.Row(UUID.randomUUID(), "w$index", start, start + 2)
            val now = paragraphs.join(rows)
            assertEquals(before.dropLast(1), now.take(maxOf(0, before.size - 1)))
            before.lastOrNull()?.let { assertTrue(now[before.size - 1].text.startsWith(it.text)) }
            before = now
        }
        assertTrue(before.size in 3 until 20, "${before.size}")
    }

    @Test
    fun `rows too old to be given any more still stand above the others`() {
        val paragraphs = CallParagraphs(many = 3)
        val rows = List(5) { CallParagraphs.Row(UUID.randomUUID(), "w$it", it * 2.0, it * 2.0 + 1.5) }
        val whole = paragraphs.join(rows.take(4)).single()
        assertEquals("w0 w1 w2 w3", whole.text)
        assertEquals(whole.copy(text = "w0 w1 w2 w3 w4"), paragraphs.join(rows.drop(2)).single())
        assertEquals("w1", CallParagraphs().run { join(rows.take(2)); join(rows.subList(1, 2)) }.single().text, "in a short call the engine took a row back")
    }

    @Test
    fun `a line that has moved up stays as it is, and the lines never get fewer while the words are corrected`() {
        for (case in list("lines", least = 8)) {
            val lines = CallLines()
            for (step in case.getValue("steps").jsonArray.map { it.jsonObject }) {
                lines.update(step.text("text")) { it.length <= case.number("room") }
                if (step["finish"]?.jsonPrimitive?.boolean == true) lines.finish()
                assertEquals(step.getValue("lines").jsonArray.map { it.jsonPrimitive.content }, lines.lines, "${case.text("name")}: ${step.text("text")}")
            }
        }
    }

    @Test
    fun `while a long speech comes in word by word, no line above the last ever changes, and no letter is lost`() {
        val lines = CallLines()
        var before = emptyList<String>()
        val words = List(200) { "abcdefgh".repeat(2).take(2 + it * 7 % 13) + if (it % 9 == 8) "." else "" }
        for (count in 1..words.size) {
            val text = words.take(count).joinToString(" ")
            lines.update(text) { it.length <= 18 }
            assertTrue(lines.lines.size >= before.size)
            assertEquals(before.dropLast(1), lines.lines.take(maxOf(0, before.size - 1)))
            assertEquals(text, lines.lines.joinToString(" "))
            before = lines.lines
        }
        assertTrue(before.size > 80, "${before.size}")
    }

    @Test
    fun `corrections change words in their place, and no line moves down`() {
        val random = java.util.Random(7)
        val lines = CallLines()
        var many = 0
        for (count in 1..300) {
            val text = List(count) { if (it > count - 6 && random.nextInt(4) == 0) "x$it" else "w$it" }.joinToString(" ")
            lines.update(text) { it.length <= 24 }
            assertTrue(lines.lines.size >= many, "after $count")
            assertEquals(text, lines.lines.filter(String::isNotEmpty).joinToString(" "))
            many = lines.lines.size
        }
    }
}
