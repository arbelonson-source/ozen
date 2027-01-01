package com.arbelonson.ozen.core

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.math.abs
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class RecordingTextSharedCasesTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/recording-text.json").readText(Charsets.UTF_8)).jsonObject

    private val failures = mutableListOf<String>()

    private fun <T> same(expected: T, actual: T, note: String) {
        if (expected != actual) failures += "$note: expected $expected, was $actual"
    }

    private fun done() = assertEquals(emptyList<String>(), failures, failures.joinToString("\n"))

    private fun rows(key: String) = table.getValue(key).jsonArray.map { it.jsonObject }

    private fun JsonObject.answer(key: String = "expected"): JsonElement =
        this["android"]?.jsonObject?.get(key) ?: getValue(key)

    private fun JsonElement.text(): String? = if (this is JsonNull) null else jsonPrimitive.contentOrNull

    private fun escaped(text: String) = text.codePoints().toArray().toList()

    @Test
    fun `a recording stays on its original day when the phone changes zones`() {
        val trips = rows("travel")
        assertEquals(2, trips.size)
        for (row in trips) {
            val offset = java.util.TimeZone.getDefault().getOffset(0L) / 1000
            val finish = row.getValue("localFinish").jsonPrimitive.double - offset
            val record = FileTranscriptRecord.make("Trip", listOf(TranscribedLine(0.0, 30.0, "Hello")), finish, 30.0, null)
            val shift = row.getValue("phoneShift").jsonPrimitive.double.toInt()
            val saved = record.utcOffsetSeconds({ offset + shift }, record.startedAt)
            assertEquals(row.getValue("expectedDay").jsonPrimitive.double.toLong(), CivilDate.localDay(record.startedAt, saved))
        }
    }

    @Test
    fun `every recording becomes the same title, start and lines on this platform`() {
        val rows = rows("records")
        assertTrue(rows.size > 20)
        for (row in rows) {
            val note = row.getValue("note").jsonPrimitive.content
            val lines = row.getValue("lines").jsonArray.map {
                val parts = it.jsonArray
                TranscribedLine(parts[0].jsonPrimitive.double, parts[1].jsonPrimitive.double, parts[2].jsonPrimitive.content)
            }
            val finished = row.getValue("finishedAt").jsonPrimitive.double
            val record = FileTranscriptRecord.make(
                fileName = row.getValue("fileName").text(),
                lines = lines,
                finishedAt = finished,
                recordingSeconds = row.getValue("recordingSeconds").jsonPrimitive.doubleOrNull,
                modelVariant = null,
            )
            same(row.answer("expectedTitle").text(), record.title, "$note: title")
            same(row.answer("expectedAutomatic").jsonPrimitive.boolean, record.titleIsAutomatic, "$note: automatic")
            val start = row.answer("expectedStart").jsonPrimitive.double
            same(true, abs(record.startedAt - start) < 1e-6 && record.endedAt == finished, "$note: start")
            val expected = row.answer("expectedSegments").jsonArray.map { it.jsonArray }
            same(expected.map { it[1].jsonPrimitive.content }, record.segments.map { it.text }, "$note: text")
            same(true, record.segments.zip(expected).all { (segment, want) -> abs(segment.startTimestamp - (start + want[0].jsonPrimitive.double)) < 1e-6 }, "$note: offsets")
            val back = FileTranscriptRecord.lines(record)
            same(expected.map { it[1].jsonPrimitive.content }, back.map { it.text }, "$note: lines back")
            for ((line, want) in back.zip(expected)) {
                val offset = want[0].jsonPrimitive.double
                same(true, abs(line.startSeconds - offset) < 1e-6, "$note: line start")
                same(lines.first { it.startSeconds == offset }.endSeconds, line.endSeconds, "$note: line end")
            }
        }
        done()
    }

    @Test
    fun `every file name gives the same person name on this platform`() {
        val rows = rows("people")
        assertTrue(rows.size > 20)
        for (row in rows) {
            val name = row.getValue("fileName").jsonPrimitive.content
            same(row.answer().text(), RecordingImport.personName(name), escaped(name).toString())
        }
        done()
    }

    @Test
    fun `every name is made into the same file name on this platform`() {
        val rows = rows("names")
        assertTrue(rows.size > 30)
        for (row in rows) {
            val name = row.getValue("name").jsonPrimitive.content
            same(row.answer().text(), SharedFileName.make(name), escaped(name).toString())
        }
        done()
    }
}
