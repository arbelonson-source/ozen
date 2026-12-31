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
            assertEquals(case.number("size"), CallWords.size(case.number("largest"), case.number("room"), case.getValue("sideways").jsonPrimitive.boolean) { it * 1.3 }, "$case")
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
    fun `a screen reader hears the words as they were recognized`() {
        val joined = CallParagraphs().join(listOf(CallParagraphs.Row(UUID.randomUUID(), "\u200Fone", 0.0, 1.0, spoken = "one"), CallParagraphs.Row(UUID.randomUUID(), "\u200Ftwo", 1.2, 2.0, spoken = "two")))
        assertEquals("one two", joined.single().spoken)
        assertEquals("\u200Fone \u200Ftwo", joined.single().text)
    }

    @Test
    fun `a line that a correction takes away leaves its place empty, and more than that moves the words down`() {
        assertEquals(0f, CallWords.emptyBelow(height = 500f, tallest = 400f, lineHeight = 100f))
        assertEquals(100f, CallWords.emptyBelow(height = 400f, tallest = 500f, lineHeight = 100f))
        assertEquals(150f, CallWords.emptyBelow(height = 350f, tallest = 500f, lineHeight = 100f))
        assertEquals(0f, CallWords.emptyBelow(height = 200f, tallest = 500f, lineHeight = 100f))
    }
}
