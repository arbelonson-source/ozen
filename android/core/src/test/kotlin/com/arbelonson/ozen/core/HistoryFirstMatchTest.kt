package com.arbelonson.ozen.core

import java.util.Random
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class HistoryFirstMatchTest {
    @Test
    fun `the first line a search finds is the first of all the lines it finds`() {
        val random = Random(1209)
        val words = listOf("doctor", "pills", "זברה", "Dana", "room", "tuesday", "half", "10:30", "שלום", "xyzzy")
        val lines = (0 until 400).map { i ->
            val text = (0 until random.nextInt(6)).joinToString(" ") { words[random.nextInt(words.size)] }
            SavedSegment(UUID(3, i.toLong()), text, if (random.nextInt(4) == 0) "Dana" else null, null, i.toDouble(), true)
        }
        val saved = TranscriptSessionRecord(startedAt = 1.0, engine = TranscriptionEngineKind.HomeServer, modelVariant = null, inputName = null, segments = lines)
        val queries = listOf("", "  ", "doctor", "doctor pills", "pills doctor tuesday", "זברה שלום", "xyzzy room", "nowhere", "Dana", "dana half", "10:30", "1030", "doctor nowhere")
        for (query in queries + words.flatMap { a -> words.map { b -> "$a $b" } }) {
            assertEquals(TranscriptHistoryStore.matchingSegmentIDs(saved, query).firstOrNull(), TranscriptHistoryStore.firstMatchingSegmentID(saved, query), query)
        }
    }

    @Test
    fun `a search told to stop stops early and hands back nothing`() {
        val lines = (0 until 1_000).map { SavedSegment(UUID(4, it.toLong()), "doctor pills $it", null, null, it.toDouble(), true) }
        val saved = TranscriptSessionRecord(startedAt = 1.0, engine = TranscriptionEngineKind.HomeServer, modelVariant = null, inputName = null, segments = lines)
        var asked = 0
        val stopped = TranscriptHistoryStore.matchingSegmentIDs(saved, "doctor") { ++asked < 3 }
        assertNull(stopped)
        assertEquals(3, asked)
        assertEquals(1_000, TranscriptHistoryStore.matchingSegmentIDs(saved, "doctor") { true }?.size)
        assertEquals(TranscriptHistoryStore.matchingSegmentIDs(saved, "doctor"), TranscriptHistoryStore.matchingSegmentIDs(saved, "doctor") { true })
    }
}
