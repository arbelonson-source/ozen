package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals

class WhisperResultFilterAcceptsTest {
    private val filter = WhisperResultFilter()

    private data class Case(val text: String, val noSpeech: Float, val logprob: Float, val compression: Float, val accepted: Boolean)

    private val cases = listOf(
        Case("תודה רבה.", 0.05f, -0.35f, 1.2f, true),
        Case("תודה רבה.", 0.45f, -0.4f, 1.2f, false),
        Case("[תודה רבה]", 0.1f, -1.0f, 1.2f, false),
        Case("תודה רבה. תודה רבה.", 0.45f, -0.4f, 1.2f, false),
        Case("תודה רבה, תודה רבה!", 0.05f, -0.35f, 1.2f, true),
        Case("Thank you for watching", 0.1f, -0.3f, 1.2f, false),
        Case("Thank you.", 0.6f, -0.3f, 1.2f, false),
        Case("...", 0.1f, -0.3f, 1.2f, false),
        Case("[Music] Hello there", 0.1f, -0.3f, 1.2f, true),
        Case("[Music]", 0.1f, -0.3f, 1.2f, false),
        Case("di di di di", 0.1f, -0.3f, 2.8f, true),
        Case("di di di di", 0.1f, -0.3f, 25.0f, false),
        Case("Come on, come on, come on, come on, let's go!", 0.0f, -0.1f, 2.8f, true),
        Case("Subtitles by default are off", 0.05f, -0.2f, 1.2f, true),
        Case("Subtitles by John Smith", 0.05f, -0.2f, 1.2f, false),
        Case("Subtitles by default are off", 0.6f, -1.5f, 1.2f, false),
    )

    @Test
    fun `accepts says what it said when it normalised the text more than once`() {
        for (case in cases) {
            val segment = WhisperSegmentSummary(text = case.text, noSpeechProb = case.noSpeech, avgLogprob = case.logprob, compressionRatio = case.compression)
            assertEquals(case.accepted, filter.accepts(segment), case.text)
        }
    }
}
