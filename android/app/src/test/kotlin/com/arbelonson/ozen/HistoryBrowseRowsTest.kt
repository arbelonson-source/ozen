package com.arbelonson.ozen

import com.arbelonson.ozen.core.CaptionLayout
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.TranscriptSessionSummary
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import java.time.Instant
import java.time.ZoneOffset
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

class HistoryBrowseRowsTest {
    private val summary = TranscriptSessionSummary(
        id = UUID.randomUUID(),
        startedAt = Instant.parse("2024-12-31T22:30:00Z").epochSecond.toDouble(),
        endedAt = null,
        segmentCount = 2,
        preview = "פגישה ב־10:30",
        title = "פגישה ב־10:30",
        engine = TranscriptionEngineKind.WhisperKit,
        languageCode = "he",
        utcOffsetSeconds = 7_200,
    )

    @Test
    fun aTitleFoundBySearchAppearsOnlyOnceEvenWhenItsPreviewAddsDirectionMarks() {
        val row = ConversationRow.of(summary, languageCode = "en")
        assertNull(row.title)
        assertEquals(CaptionLayout.directed(summary.preview, "he"), row.preview)
        assertTrue(row.previewRightToLeft)
        assertEquals("he", row.previewLanguage)
    }

    @Test
    fun aDistinctMatchedLineKeepsTheConversationName() {
        val result = summary.copy(preview = "Meet at the front desk", languageCode = "en")
        val row = ConversationRow.of(result, languageCode = "he")
        assertEquals(summary.title, row.title)
        assertEquals(result.preview, row.preview)
    }

    @Test
    fun aMissingPreviewLeavesNoInvisibleLineBelowAHebrewTitle() {
        val row = ConversationRow.of(summary.copy(preview = ""), languageCode = "he")
        assertEquals(summary.title, row.title)
        assertEquals("", row.preview)
    }

    @Test
    fun earlierYearsShowTheOriginalLocalDateEvenAfterTravelling() = Localization.withLanguage(UILanguage.English) {
        val now = Instant.parse("2026-01-01T12:00:00Z").epochSecond.toDouble()
        val anniversary = ConversationRow.of(summary, ZoneOffset.UTC, languageCode = "he", anniversaryAsOf = now)
        val ordinary = ConversationRow.of(summary, ZoneOffset.UTC, languageCode = "he")
        assertEquals("Wednesday, 1 January 2025 at ${ordinary.time}", anniversary.time)
        assertEquals(clockTime(summary.startedAt, ZoneOffset.ofHours(2)), ordinary.time)
    }
}
