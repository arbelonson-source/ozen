package com.arbelonson.ozen.core

import java.util.UUID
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
}
