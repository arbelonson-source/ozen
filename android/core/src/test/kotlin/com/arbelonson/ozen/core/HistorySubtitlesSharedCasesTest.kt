package com.arbelonson.ozen.core

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class HistorySubtitlesSharedCasesTest {
    @Test
    fun `every case in the shared table gives the same subtitles on this platform`() {
        val text = File(System.getProperty("ozen.fixtures"), "logic/history-subtitles.json").readText(Charsets.UTF_8)
        val cases = Json.parseToJsonElement(text).jsonObject.getValue("cases").jsonArray
        val failures = mutableListOf<String>()
        for (element in cases) {
            val item = element.jsonObject
            val segments = item.getValue("segments").jsonArray.map { part ->
                val parts = part.jsonArray
                val speaker = parts[2].takeIf { it !is JsonNull }?.jsonPrimitive?.content
                SavedSegment(UUID.randomUUID(), parts[1].jsonPrimitive.content, speaker, null, parts[0].jsonPrimitive.double, true)
            }
            val record = TranscriptSessionRecord(
                startedAt = item.getValue("startedAt").jsonPrimitive.double,
                endedAt = item.getValue("endedAt").jsonPrimitive.doubleOrNull,
                engine = TranscriptionEngineKind.entries.first(),
                modelVariant = null,
                inputName = null,
                segments = segments,
            )
            val expected = item.getValue("expected").jsonPrimitive.content
            val actual = HistorySubtitles.srt(record, item.getValue("language").jsonPrimitive.content)
            if (actual != expected) failures += "${item.getValue("name").jsonPrimitive.content}: table \"$expected\", Kotlin \"$actual\""
        }
        assertTrue(cases.size >= 14)
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }
}
