package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.math.sqrt
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class HiddenVoiceEditSplitTest {
    @Test
    fun splittingOffAGuestAfterEditingAnotherSpeakerKeepsTheReaderPrivate() {
        val visibility = CaptionPipelineVisibility()
        val reader = SpeakerProfile(name = "Reader", embedding = floatArrayOf(1f, 0f), hidden = true)
        val other = SpeakerProfile(name = "Other", embedding = floatArrayOf(-1f, 0f), hidden = true)
        val head = TranscriptSegment(UUID.randomUUID(), "Come in", true, startTimestamp = 0.0, lastUpdateTimestamp = 3.0)
        val tail = TranscriptSegment(UUID.randomUUID(), "They are on their way home", true, startTimestamp = 3.0, lastUpdateTimestamp = 4.5)
        val earlier = tail.copy(id = UUID.randomUUID(), startTimestamp = 0.0, lastUpdateTimestamp = 1.0)
        val published = mutableListOf<TranscriptSegment>()
        // A repeated caption needs a distinct guest vote to stay visible.
        fun release(now: Double) = visibility.release(now, false, { listOf(earlier) + published }) { published.add(it) }
        fun hear(end: Long, voice: FloatArray) {
            val speech = AudioSpan(end - 24_000, end)
            visibility.received(end)
            visibility.beginWindow(head.id, speech)
            assertTrue(visibility.endWindow(head.id, speech, voice, end, end / 16_000.0))
        }

        visibility.setSpeakerProfiles(listOf(reader, other))
        visibility.offer(head.copy(isCommitted = false, lastUpdateTimestamp = 0.0), null, 0, 0.0)
        hear(24_000, reader.embedding)
        hear(48_000, reader.embedding)
        visibility.setSpeakerProfiles(listOf(reader, other.copy(hidden = false)))
        release(3.0)
        hear(72_000, floatArrayOf(0f, 1f))
        visibility.split(head.id, tail.id, 1)
        visibility.offer(head, AudioSpan(0, 48_000), 72_000, 4.5)
        visibility.offer(tail, AudioSpan(48_000, 72_000), 72_000, 4.5)
        release(4.5)
        release(10.0)
        assertEquals(listOf(tail), published)
        assertTrue(visibility.withheld(head.id))
    }

    @Test
    fun splittingOffAGuestKeepsAWeakEndedReaderRepeatPrivate() {
        for (guestWindows in 1..2) {
            checkSplitAfterWeakEnding("Avi is coming tomorrow at 10:30", guestWindows, hideHead = true)
        }
    }

    @Test
    fun splittingOffAGuestKeepsAChangedTimeVisible() {
        for (guestWindows in 1..2) {
            checkSplitAfterWeakEnding("Avi is coming tomorrow at 10:35", guestWindows, hideHead = false)
        }
    }

    private fun checkSplitAfterWeakEnding(words: String, guestWindows: Int, hideHead: Boolean) {
        fun voice(score: Float, shared: Float, axis: Int) = FloatArray(512).apply {
            this[0] = score
            this[1] = shared
            this[axis] = sqrt(1f - score * score - shared * shared)
        }
        val visibility = CaptionPipelineVisibility()
        val reader = SpeakerProfile(name = "Reader", embedding = FloatArray(512).apply { this[0] = 1f }, hidden = true)
        val end = 72_000L + guestWindows * 24_000
        val head = TranscriptSegment(UUID.randomUUID(), words, true, startTimestamp = 0.0, lastUpdateTimestamp = 4.5)
        val tail = TranscriptSegment(UUID.randomUUID(), "Please tell the others", true, startTimestamp = 4.5, lastUpdateTimestamp = end / 16_000.0)
        val earlier = head.copy(id = UUID.randomUUID(), text = "Avi is coming tomorrow at 10:30", lastUpdateTimestamp = 1.0)
        val published = mutableListOf<TranscriptSegment>()
        fun release(now: Double) = visibility.release(now, false, { listOf(earlier) + published }) { published.add(it) }
        fun hear(windowEnd: Long, voice: FloatArray) {
            val speech = AudioSpan(windowEnd - 24_000, windowEnd)
            visibility.received(windowEnd)
            visibility.beginWindow(head.id, speech)
            assertTrue(visibility.endWindow(head.id, speech, voice, windowEnd, windowEnd / 16_000.0))
        }

        visibility.setSpeakerProfiles(listOf(reader))
        visibility.offer(head.copy(isCommitted = false, lastUpdateTimestamp = 0.0), null, 0, 0.0)
        hear(24_000, voice(0.70f, 0.50f, 2))
        hear(48_000, voice(0.70f, 0.50f, 2))
        hear(72_000, voice(0.22f, 0.45f, 3))
        repeat(guestWindows) { hear(96_000L + it * 24_000, voice(0f, 0f, 4)) }
        visibility.split(head.id, tail.id, guestWindows)
        visibility.offer(head, AudioSpan(0, 72_000), end, 7.5)
        visibility.offer(tail, AudioSpan(72_000, end), end, 7.5)
        release(7.5)
        release(12.0)
        val expected = if (hideHead) listOf(tail) else listOf(head, tail)
        assertEquals(expected, published, "Guest windows: $guestWindows")
    }
}
