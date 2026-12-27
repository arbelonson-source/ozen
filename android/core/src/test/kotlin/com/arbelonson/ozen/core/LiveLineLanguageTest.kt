package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotEquals

class LiveLineLanguageTest {
    private fun line(text: String, heardIn: String?) =
        TranscriptSegment(id = UUID.randomUUID(), text = text, isCommitted = true, startTimestamp = 0.0, lastUpdateTimestamp = 0.0, languageCode = heardIn)

    @Test
    fun `a line on the lock screen is laid out in the language it was heard in`() {
        assertNotEquals(CaptionLayout.directed("10:30", "he"), CaptionLayout.directed("10:30", "en"))
        val segments = listOf(line("10:30", "he"), line("11:00", null))
        val lines = LockScreenCaptions.lines(segments, "en") { null }
        assertEquals(listOf(CaptionLayout.directed("10:30", "he"), CaptionLayout.directed("11:00", "en")), lines.map { it.text })
    }
}
