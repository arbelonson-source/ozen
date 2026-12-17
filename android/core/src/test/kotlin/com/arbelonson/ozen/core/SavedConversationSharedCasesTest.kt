package com.arbelonson.ozen.core

import java.io.File
import java.nio.file.Files
import java.util.UUID
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class SavedConversationSharedCasesTest {
    private fun strings(values: List<String?>): JsonElement = JsonArray(values.map { if (it == null) JsonNull else JsonPrimitive(it) })

    private fun observed(item: JsonObject): Map<String, JsonElement> {
        val dir = Files.createTempDirectory("ozen-saved-cases").toFile()
        try {
            val id = UUID.fromString(item.getValue("id").jsonPrimitive.content)
            File(dir, "${id.toString().uppercase()}.json").writeBytes(item.getValue("file").jsonPrimitive.content.toByteArray(Charsets.UTF_8))
            val store = TranscriptHistoryStore(dir)
            val rows = store.listSummaries()
            val stars = strings(store.starredLines().map { it.segment.text })
            val record = store.load(id)
                ?: return mapOf("loaded" to JsonPrimitive(false), "lines" to strings(emptyList()), "listed" to JsonPrimitive(rows.size), "starredLines" to stars)
            val row = rows.firstOrNull()
            return mapOf(
                "loaded" to JsonPrimitive(true),
                "lines" to strings(record.segments.map { it.text }),
                "speakers" to strings(record.segments.map { it.speakerName }),
                "starred" to strings(record.segments.filter { it.isStarred }.map { it.text }),
                "title" to JsonPrimitive(record.title),
                "titleIsAutomatic" to JsonPrimitive(record.titleIsAutomatic),
                "languageCode" to JsonPrimitive(record.languageCode),
                "fromRecording" to JsonPrimitive(record.fromRecording),
                "cutShort" to JsonPrimitive(record.cutShort),
                "utcOffsetSeconds" to JsonPrimitive(record.utcOffsetSeconds),
                "engine" to JsonPrimitive(record.engine.rawValue),
                "timeZone" to JsonPrimitive(record.timeZoneId),
                "listed" to JsonPrimitive(rows.size),
                "rowLines" to JsonPrimitive(row?.segmentCount ?: -1),
                "rowStarred" to JsonPrimitive(row?.starredCount ?: -1),
                "rowSpeakers" to strings(row?.speakerNames ?: emptyList()),
                "starredLines" to stars,
            )
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun `every saved file reads the same on this platform as in the shared table`() {
        val text = File(System.getProperty("ozen.fixtures"), "logic/saved-conversations.json").readText(Charsets.UTF_8)
        val cases = Json.parseToJsonElement(text).jsonObject.getValue("cases").jsonArray
        val failures = mutableListOf<String>()
        var gaps = 0
        for (element in cases) {
            val item = element.jsonObject
            val note = item.getValue("note").jsonPrimitive.content
            var expected = item.getValue("expected").jsonObject.toMap() + (item["kotlin"]?.jsonObject?.toMap() ?: emptyMap())
            if ("gap" in item) gaps += 1
            val loaded = expected.getValue("loaded").jsonPrimitive.content == "true"
            if (!loaded) expected = expected.filterKeys { it == "loaded" || it == "lines" }
            val actual = observed(item)
            for ((key, wanted) in expected) {
                if (actual[key] != wanted) failures += "$note: $key was ${actual[key]}, table says $wanted"
            }
            if (actual["listed"] != JsonPrimitive(if (loaded) 1 else 0)) failures += "$note: history list was ${actual["listed"]}"
            if (loaded) {
                if (actual["rowSpeakers"] != (expected["rowSpeakers"] ?: strings(emptyList()))) failures += "$note: row speakers were ${actual["rowSpeakers"]}"
                if (actual["rowLines"] != JsonPrimitive(expected.getValue("lines").jsonArray.size)) failures += "$note: row line count was ${actual["rowLines"]}"
                if (actual["rowStarred"] != JsonPrimitive(expected.getValue("starred").jsonArray.size)) failures += "$note: row star count was ${actual["rowStarred"]}"
            }
            val wantedStars = if (loaded) expected.getValue("starred") else strings(emptyList())
            if (actual["starredLines"] != wantedStars) failures += "$note: starred list was ${actual["starredLines"]}"
        }
        assertTrue(cases.size >= 25 && gaps >= 2)
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }
}
