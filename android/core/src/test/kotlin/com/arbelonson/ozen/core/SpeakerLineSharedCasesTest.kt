package com.arbelonson.ozen.core

import java.io.File
import java.util.UUID
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class SpeakerLineSharedCasesTest {
    private val cases = Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/speaker-line.json").readText(Charsets.UTF_8))
        .jsonObject.getValue("cases").jsonArray.map { it.jsonObject }

    private fun bare(text: String) = text.filterNot { it in "‎‏⁨⁩" }

    @Test
    fun `a name before a line keeps the line's own direction, as on the iPhone`() {
        val failures = mutableListOf<String>()
        for (item in cases) {
            val name = item.getValue("name").takeUnless { it is JsonNull }?.jsonPrimitive?.content
            val text = item.getValue("text").jsonPrimitive.content
            val wanted = item.getValue("expected").jsonPrimitive.content
            val actual = SpeakerLine.joined(name, text)
            val note = item.getValue("note").jsonPrimitive.content
            if (actual != wanted) failures += "$note: table \"$wanted\", Kotlin \"$actual\""
            val spoken = if (name.isNullOrEmpty()) bare(text) else "$name: ${bare(text)}"
            if (bare(wanted) != spoken) failures += "$note: the table does not read name then text"
            val parts = SpeakerLine.parts(name, text)
            if (parts.mark + parts.name + parts.text != actual || parts.name.isEmpty() != name.isNullOrEmpty()) failures += "$note: parts $parts"
        }
        assertTrue(cases.size >= 25)
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }

    @Test
    fun `a shared conversation, starred lines and subtitles keep an English line left to right after a Hebrew name`() {
        val segment = SavedSegment(id = UUID.randomUUID(), text = "how did you sleep?", speakerName = "סבתא", speakerClusterID = null, startTimestamp = 1.0, isCommitted = true)
        val record = TranscriptSessionRecord(startedAt = 0.0, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null, segments = listOf(segment))
        val shared = TranscriptHistoryStore.exportText(record)
        assertTrue(shared.endsWith("\n\n‎[00:00:01] סבתא: how did you sleep?"), shared)
        val starred = TranscriptHistoryStore.exportStarredText(listOf(StarredLine(UUID.randomUUID(), 0.0, segment)))
        assertTrue(starred.endsWith("\n‎[00:00:01] סבתא: how did you sleep?"), starred)
        val srt = HistorySubtitles.srt(record, "he")
        assertTrue("\n‎סבתא: how did you sleep?\n" in srt, srt)
        val avi = SavedSegment(id = UUID.randomUUID(), text = "קח Acamol", speakerName = "Avi", speakerClusterID = null, startTimestamp = 1.0, isCommitted = true)
        val hebrew = HistorySubtitles.srt(record.copy(segments = listOf(avi)), "en")
        assertTrue("\n‏Avi: קח Acamol\n" in hebrew, hebrew)
    }
}
