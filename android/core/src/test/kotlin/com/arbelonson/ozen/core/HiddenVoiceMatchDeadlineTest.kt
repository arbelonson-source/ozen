package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class HiddenVoiceMatchDeadlineTest {
    private val reader = floatArrayOf(1f, 0f)
    private val line = TranscriptSegment(UUID.randomUUID(), "Come in", false, startTimestamp = 0.0, lastUpdateTimestamp = 0.0)
    private val visibility = CaptionPipelineVisibility()
    private val published = mutableListOf<TranscriptSegment>()

    private fun release(now: Double) = visibility.release(now, false, { published }) { published.add(it) }

    private fun startThirdWindow(): AudioSpan {
        visibility.setSpeakerProfiles(listOf(SpeakerProfile(name = "Reader", embedding = reader, hidden = true)))
        fun start(end: Long, now: Double): AudioSpan {
            val speech = AudioSpan(end - 24_000, end)
            visibility.received(end)
            visibility.offer(line.copy(lastUpdateTimestamp = now), AudioSpan(0, end), end, now)
            visibility.beginWindow(line.id, speech)
            return speech
        }
        for ((end, now) in listOf(24_000L to 0.0, 48_000L to 1.5)) {
            val speech = start(end, now)
            assertTrue(visibility.endWindow(line.id, speech, reader, end, now))
            release(now)
        }
        return start(72_000, 3.0)
    }

    @Test
    fun aStalledWindowCannotKeepATimedReaderMatchPendingAfterEightSeconds() {
        startThirdWindow()
        release(4.0)
        assertEquals(8.0, visibility.deadline)
        release(7.99)
        assertEquals(setOf(line.id), visibility.pendingLineIDs())
        assertFalse(visibility.withheld(line.id))
        release(8.0)
        assertTrue(published.isEmpty())
        assertFalse(visibility.pending, "A stalled voice match stayed pending at its eight-second deadline")
        assertTrue(visibility.withheld(line.id))
    }

    @Test
    fun aCompletedReaderMatchStillAllowsTheGuestFinalOnTheSameLine() {
        val speech = startThirdWindow()
        assertTrue(visibility.endWindow(line.id, speech, reader, speech.end, 3.5))
        release(4.0)
        release(8.0)
        assertEquals(setOf(line.id), visibility.pendingLineIDs())
        assertFalse(visibility.withheld(line.id))
        assertTrue(published.isEmpty())

        val guest = AudioSpan(speech.end, 96_000)
        visibility.received(guest.end)
        visibility.beginWindow(line.id, guest)
        assertTrue(visibility.endWindow(line.id, guest, floatArrayOf(0f, 1f), guest.end, 8.5))
        val final = line.copy(text = "I am already here", isCommitted = true, lastUpdateTimestamp = 9.0)
        visibility.offer(final, guest, guest.end, 9.0)
        release(9.0)
        assertEquals(listOf(final), published)
        assertFalse(visibility.pending)
        assertFalse(visibility.withheld(line.id))
    }
}
