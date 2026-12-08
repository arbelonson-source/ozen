package com.arbelonson.ozen

import com.arbelonson.ozen.core.CaptionLayout
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.TranscriptSegment
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals

class LiveLineLanguageTest {
    private fun line(text: String, heardIn: String?) =
        TranscriptSegment(id = UUID.randomUUID(), text = text, isCommitted = true, startTimestamp = 0.0, lastUpdateTimestamp = 0.0, languageCode = heardIn)

    @Test
    fun `lines said before a language change stay laid out as they were heard`() {
        CaptionState.clear()
        val segments = listOf(line("10:30", "he"), line("11:00", "en"), line("12:00", null))
        CaptionState.show(PipelinePhase.Paused, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = segments, languageCode = "en")
        val lines = CaptionState.screen.value.lines
        assertEquals(listOf(true, false, false), lines.map { it.rightToLeft })
        assertEquals(listOf("he", "en", "en").zip(segments).map { (code, segment) -> CaptionLayout.displayText(segment.text, code) }, lines.map { it.text })
        CaptionState.clear()
    }
}
