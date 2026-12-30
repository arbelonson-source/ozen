package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals

class DroppedLinesTest {
    private val filter = WhisperResultFilter()
    private val names = PromptEchoDetector(listOf("אבי", "רותי", "דני"))

    private fun reasons(text: String, logprob: Float = -0.2f, noSpeech: Float = 0f, ratio: Float = 1f, voiced: Int? = 1): List<DropReason> =
        filter.passText(listOf(WhisperSegmentSummary(text, noSpeech, logprob, ratio)), voiced, names).dropped

    @Test
    fun `each way a line is dropped has its own count, and a shown or blank line has none`() {
        assertEquals(listOf(DropReason.NamesList), reasons("אבי, רותי, דני."))
        assertEquals(listOf(DropReason.StockPhrase), reasons("תודה שצפיתם"))
        assertEquals(listOf(DropReason.UnsurePhrase), reasons("תודה", voiced = 1))
        assertEquals(listOf(DropReason.UnsurePhrase), reasons("תודה", logprob = -1f, voiced = 5))
        assertEquals(listOf(DropReason.UnsureLine), reasons("מה שלומך", logprob = -1.2f, noSpeech = 0.7f))
        assertEquals(listOf(DropReason.Loop), reasons("התקדם בנושא הזה התקדם בנושא הזה התקדם בנושא הזה התקדם בנושא הזה", ratio = 2.9f))
        assertEquals(emptyList(), reasons("מה שלומך"))
        assertEquals(emptyList(), reasons("..."))
    }

    @Test
    fun firstRepeat() {
        val dropped = DroppedLines()
        val guardian = SilencePhraseGuard(dropped = dropped)
        val token = TranscriptToken(utteranceID = java.util.UUID.randomUUID(), text = "תודה, תודה", isFinal = true, timestamp = 0.0)
        assertEquals(false, guardian.admits(token, 0.0))
        assertEquals(0, dropped.count(DropReason.CameBack))
        assertEquals(1, dropped.count(DropReason.UnsurePhrase))
        val before = dropped.summary
        guardian.admits(token, 1.0, hasPreview = true)
        assertEquals(before, dropped.summary)
    }

    @Test
    fun `the quiet room guard counts finished lines only`() {
        val dropped = DroppedLines()
        val guardian = SilencePhraseGuard(dropped = dropped)
        for ((time, final) in listOf(0.0 to true, 4.0 to false, 5.0 to true)) {
            guardian.admits(TranscriptToken(utteranceID = UUID.randomUUID(), text = "תודה", isFinal = final, timestamp = time), time)
        }
        assertEquals(1, dropped.count(DropReason.CameBack))
    }

    @Test
    fun `the report names every reason with its number and no words`() {
        val dropped = DroppedLines()
        dropped.add(listOf(DropReason.Loop, DropReason.NamesList, DropReason.Loop))
        assertEquals("names list 1, stock phrase 0, unsure thanks 0, unsure line 0, loop 2, came back 0", dropped.summary)
    }
}
