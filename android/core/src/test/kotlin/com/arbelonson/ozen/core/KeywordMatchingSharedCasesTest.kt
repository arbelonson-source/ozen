package com.arbelonson.ozen.core

import java.io.File
import java.util.UUID
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class KeywordMatchingSharedCasesTest {
    @Test
    fun `every case in the shared table finds the same alerts on this platform`() {
        val text = File(System.getProperty("ozen.fixtures"), "logic/keyword-matching.json").readText(Charsets.UTF_8)
        val cases = Json.parseToJsonElement(text).jsonObject.getValue("cases").jsonArray
        assertTrue(cases.size > 50)
        var checked = 0
        val wrong = mutableListOf<String>()
        for (element in cases) {
            val item = element.jsonObject
            val line = item.getValue("text").jsonPrimitive.content
            item["knownDifference"]?.jsonPrimitive?.contentOrNull?.let {
                println("skipped (known difference): $line - $it")
                continue
            }
            checked++
            val alerts = item.getValue("alerts").jsonArray.map {
                val alert = it.jsonObject
                KeywordAlert(phrase = alert.getValue("phrase").jsonPrimitive.content, isEnabled = alert["isEnabled"]?.jsonPrimitive?.boolean ?: true)
            }
            val matcher = KeywordAlertMatcher(alerts, item["language"]?.jsonPrimitive?.contentOrNull ?: "")
            val found = if (item["live"]?.jsonPrimitive?.boolean == true) matcher.matchesInLiveText(line) else matcher.matches(line)
            val expected = item.getValue("matches").jsonArray.map {
                val match = it.jsonObject
                Triple(match.getValue("phrase").jsonPrimitive.content, match.getValue("matchedText").jsonPrimitive.content, match.getValue("wordIndex").jsonPrimitive.int)
            }
            val actual = found.map { Triple(it.phrase, it.matchedText, it.wordIndex) }
            if (actual != expected) wrong += "text: $line expected: $expected found: $actual"
            for (element in item["search"]?.jsonArray ?: emptyList()) {
                val search = element.jsonObject
                val query = search.getValue("query").jsonPrimitive.content
                val saved = SavedSegment(id = UUID.randomUUID(), text = line, speakerName = null, speakerClusterID = null, startTimestamp = 0.0, isCommitted = true)
                val record = TranscriptSessionRecord(id = UUID.randomUUID(), startedAt = 0.0, endedAt = null, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null, segments = listOf(saved))
                val hit = TranscriptHistoryStore.matchingSegmentIDs(record, query).isNotEmpty()
                assertEquals(search.getValue("found").jsonPrimitive.boolean, hit, "search $query in: $line")
            }
        }
        assertEquals(emptyList(), wrong)
        assertTrue(checked > 50)
    }
}
