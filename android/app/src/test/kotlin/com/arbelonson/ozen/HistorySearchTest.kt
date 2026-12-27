package com.arbelonson.ozen

import com.arbelonson.ozen.core.TranscriptSessionSummary
import com.arbelonson.ozen.core.TranscriptionEngineKind
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class HistorySearchTest {
    private fun summary(name: String) = TranscriptSessionSummary(
        id = UUID.randomUUID(), startedAt = 0.0, endedAt = null, segmentCount = 1,
        preview = "Lunch", engine = TranscriptionEngineKind.WhisperKit, speakerNames = listOf(name),
    )

    @Test
    fun `only current search results are shown and a filtered list never offers bulk actions`() {
        val saved = listOf(summary("Dana"))
        for (search in listOf(
            HistorySearch("", null, null),
            HistorySearch("Tuesday", null, "Monday"),
            HistorySearch("", null, "Monday"),
        )) {
            assertFalse(search.isCurrent)
            assertFalse(search.showsAll)
            assertTrue(search.results(saved).isEmpty())
            assertTrue(search.speakers(saved).isEmpty())
        }
        val all = HistorySearch("   ", null, "")
        assertTrue(all.showsAll)
        assertEquals(saved, all.results(saved))
    }

    @Test
    fun `a text search can be narrowed by speaker and cleared even after no matches`() {
        val first = summary("Dana")
        val second = summary("רוני")
        val saved = listOf(first, first, second)
        val text = HistorySearch(" Lunch ", null, "Lunch")
        assertTrue(text.isCurrent)
        assertFalse(text.showsAll)
        assertEquals(listOf("Dana", "רוני"), text.speakers(saved))
        val speaker = HistorySearch("Lunch", "רוני", "Lunch")
        assertEquals(listOf(second), speaker.results(saved))
        assertEquals(listOf("רוני", "Dana"), speaker.speakers(saved))
        assertTrue(speaker.results(listOf(first)).isEmpty())
        assertEquals(listOf("רוני", "Dana"), speaker.speakers(listOf(first)))
        assertEquals(listOf("רוני"), speaker.speakers(emptyList()))
        val alone = HistorySearch("", "Dana", "")
        assertFalse(alone.showsAll)
        assertEquals(listOf(first), alone.results(listOf(first, second)))
    }
}
