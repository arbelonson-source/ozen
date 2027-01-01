package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class HiddenVoiceSpansTest {
    private val spans = HiddenVoiceSpans()
    private val reader = floatArrayOf(1f, 0f)
    private val guest = floatArrayOf(0f, 1f)

    private fun HiddenVoiceSpans.consume(span: AudioSpan): List<FloatArray> = buildList {
        consume(span) { embedding, _ -> add(embedding) }
    }

    @Test
    fun unnamedMatchesStayWithTheirOwnWindowsThroughDelayAndReplay() {
        val source = HiddenVoiceSpans()
        source.add(guest, AudioSpan(800, 900), unnamed = 0.92f)
        source.add(reader, AudioSpan(900, 1000))
        spans.restoreReplay(source, end = 1000, samples = 200)
        spans.add(reader, AudioSpan(0, 100), unnamed = 0.12f)
        val scores = mutableListOf<Float?>()
        repeat(2) {
            spans.consume(AudioSpan(-200, 100)) { embedding, unnamed ->
                assertContentEquals(if (scores.isEmpty()) guest else reader, embedding)
                scores.add(unnamed)
            }
        }
        assertEquals(listOf(0.92f, null, 0.12f), scores)
    }

    @Test
    fun replayRequiresHalfTheSpeechAndEndsWhereLiveAudioStarts() {
        val source = HiddenVoiceSpans()
        val end = 90L * RecognitionRequestPolicy.SAMPLE_RATE
        source.add(guest, AudioSpan(end - 251, end - 151))
        source.add(reader, AudioSpan(end - 250, end - 150))
        source.add(guest, AudioSpan(end - 100, end))
        source.add(reader, AudioSpan(end, end + 100))
        spans.restoreReplay(source, end, samples = 200)
        assertTrue(spans.consume(AudioSpan(0, 100)).isEmpty())
        assertContentEquals(reader, spans.consume(AudioSpan(-200, -150)).single())
        assertContentEquals(guest, spans.consume(AudioSpan(-100, 0)).single())
        assertTrue(spans.consume(AudioSpan(-250, 0)).isEmpty())
    }

    @Test
    fun aMeasurementCanBeReplayedAgainButOnlyOncePerRun() {
        val source = HiddenVoiceSpans()
        source.add(reader, AudioSpan(800, 900))
        spans.restoreReplay(source, end = 900, samples = 0)
        assertTrue(spans.consume(AudioSpan(-100, 0)).isEmpty())
        spans.restoreReplay(source, end = 900, samples = 100)
        val first = spans.consume(AudioSpan(-100, 0)).single()
        assertContentEquals(reader, first)
        guest.copyInto(first)
        spans.restoreReplay(source, end = 900, samples = 100)
        assertTrue(spans.consume(AudioSpan(-100, 0)).isEmpty())
        spans.clear()
        spans.restoreReplay(source, end = 1000, samples = 200)
        assertContentEquals(reader, spans.consume(AudioSpan(-200, -100)).single())
    }

    @Test
    fun expandingPartialsClaimOnlyNewWindowsWithAtLeastHalfTheirSpeechInside() {
        spans.add(reader, AudioSpan(0, 100))
        spans.add(reader, AudioSpan(100, 200))
        spans.add(guest, AudioSpan(200, 300))
        assertTrue(spans.consume(AudioSpan(0, 49)).isEmpty())
        assertContentEquals(reader, spans.consume(AudioSpan(0, 50)).single())
        assertTrue(spans.consume(AudioSpan(0, 149)).isEmpty())
        assertContentEquals(reader, spans.consume(AudioSpan(0, 200)).single())
        assertContentEquals(guest, spans.consume(AudioSpan(150, 300)).single())
        assertTrue(spans.consume(AudioSpan(0, 300)).isEmpty())
    }

    @Test
    fun duplicateWindowDoesNotCountAsTwoReaderMatches() {
        repeat(2) { spans.add(reader, AudioSpan(0, 100)) }
        val matches = spans.consume(AudioSpan(0, 100))
        assertEquals(1, matches.size)
        spans.add(reader, AudioSpan(0, 100))
        assertTrue(spans.consume(AudioSpan(0, 100)).isEmpty())
    }

    @Test
    fun aLateTranscriptCannotClaimSpeechFromBeforeTheRetentionWindow() {
        spans.add(reader, AudioSpan(0, 100))
        val end = 31L * RecognitionRequestPolicy.SAMPLE_RATE
        assertTrue(spans.consume(AudioSpan(0, end)).isEmpty())
        assertTrue(spans.consume(AudioSpan(0, 100)).isEmpty())
    }

    @Test
    fun onlyTheTimedOldReplyCanClaimPendingSpeechAfterAPause() {
        val pending = HiddenVoiceSpans(retainPending = true)
        val old = AudioSpan(0, 100)
        val end = 39L * RecognitionRequestPolicy.SAMPLE_RATE
        pending.add(reader, old)
        pending.add(guest, AudioSpan(end - 100, end))
        assertTrue(pending.consume(old).isEmpty())
        val matches = mutableListOf<FloatArray>()
        pending.consume(AudioSpan(0, end), timed = true) { voice, _ -> matches.add(voice) }
        assertContentEquals(guest, matches.single())
        repeat(2) { pending.consume(old, timed = true) { voice, _ -> matches.add(voice) } }
        assertEquals(2, matches.size)
        assertContentEquals(reader, matches.last())
    }

    @Test
    fun reusingTheEmbeddingBufferDoesNotChangePendingSpeech() {
        val buffer = reader.copyOf()
        spans.add(buffer, AudioSpan(0, 100))
        guest.copyInto(buffer)
        spans.add(buffer, AudioSpan(100, 200))
        val matches = spans.consume(AudioSpan(0, 200))
        assertEquals(2, matches.size)
        assertContentEquals(reader, matches.first())
        assertContentEquals(guest, matches.last())
    }

    @Test
    fun lateAudioAndOldRunsCannotBeTransferredToAFreshLine() {
        val start = 31L * RecognitionRequestPolicy.SAMPLE_RATE
        spans.add(reader, AudioSpan(0, 100))
        spans.add(guest, AudioSpan(start, start + 100))
        spans.add(reader, AudioSpan(100, 200))
        assertContentEquals(guest, spans.consume(AudioSpan(0, start + 100)).single())
        spans.add(reader, AudioSpan(start + 100, start + 200))
        spans.clear()
        assertTrue(spans.consume(AudioSpan(0, start + 200)).isEmpty())
        spans.add(guest, AudioSpan(0, 100))
        assertContentEquals(guest, spans.consume(AudioSpan(0, 100)).single())
    }
}
