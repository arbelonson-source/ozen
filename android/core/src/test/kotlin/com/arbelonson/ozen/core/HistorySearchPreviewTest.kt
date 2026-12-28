package com.arbelonson.ozen.core

import java.util.UUID
import java.util.concurrent.atomic.AtomicInteger
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

class HistorySearchPreviewTest {
    private fun line(text: String, speaker: String? = null, language: String? = null) =
        SavedSegment(UUID.randomUUID(), text, speaker, null, 100.0, true, languageCode = language)

    private fun record(lines: List<SavedSegment>) =
        TranscriptSessionRecord(startedAt = 100.0, engine = TranscriptionEngineKind.HomeServer, modelVariant = null, inputName = null, segments = lines)

    @Test
    fun cachedPreviewsReuseOneQueryAndKeepTheMatchingLanguage() {
        val directory = kotlin.io.path.createTempDirectory("history-preview").toFile()
        try {
            val store = TranscriptHistoryStore(directory)
            val lecture = LongLecture.load()
            val original = lecture.record()
            val last = original.segments.last().copy(text = "Boarding, 12:34!", speakerName = null, languageCode = "en")
            val long = original.copy(title = "Boarding", segments = original.segments.dropLast(1) + last)
            val short = record(listOf(line("", speaker = "Boarding desk", language = "fr"), line("Time 12:34")))
            store.save(long)
            store.save(short, updateSearchCaches = false)
            directory.listFiles { it.extension == "json" }!!.forEach { assertTrue(it.setLastModified(1_000L)) }
            val rebuilt = store.search("1234").single { it.id == short.id }
            assertEquals("Time 12:34", rebuilt.preview)
            assertNull(rebuilt.languageCode)

            val count = AtomicInteger()
            TranscriptHistoryStore.normalizationCounter.set(count)
            val matches = try {
                store.search("1234 BOARDING")
            } finally {
                TranscriptHistoryStore.normalizationCounter.remove()
            }
            assertEquals(listOf(long.id, short.id), matches.map { it.id })
            assertEquals(listOf("Boarding, 12:34!", "Boarding desk"), matches.map { it.preview })
            assertEquals(listOf("en", "fr"), matches.map { it.languageCode })
            assertEquals(1, count.get())
            val title = store.search(lecture.nearEndWord + " boarding").single()
            assertEquals("Boarding", title.preview)
            assertEquals("he", title.languageCode)
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun lateMatchesReplacePartialLinesAndKeepTheirSpokenOrder() {
        val lines = listOf(line("Boarding"), line("12:34"), line("12:34", speaker = "Boarding"), line("Boarding, 12:34!"), line("Boarding"))
        val saved = record(lines)
        assertEquals(listOf(lines[2].id, lines[3].id), TranscriptHistoryStore.matchingSegmentIDs(saved, "boarding 1234"))
        assertEquals(listOf(lines[0].id, lines[2].id, lines[3].id, lines[4].id), TranscriptHistoryStore.matchingSegmentIDs(saved, "boarding gate"))
    }
}
