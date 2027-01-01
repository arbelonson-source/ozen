package com.arbelonson.ozen.core

import java.util.UUID
import java.util.concurrent.Executor
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

class HiddenVoiceLifecycleTest {
    private class Room(val scope: TestScope) {
        private val audio = FakeAudioCapturer()
        private val engine = FakeEngine()
        private val pending = ArrayDeque<Runnable>()
        private val voices = Executor { pending.addLast(it) }.asCoroutineDispatcher()
        val pipeline = scope.captionPipeline(audio, { engine }, embedderContext = voices)
        val shown = mutableListOf<String>()
        val reader = UUID.randomUUID()

        suspend fun start() {
            val profile = SpeakerProfile(name = "Dana", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
            pipeline.enroll(profile)
            pipeline.onCaptionsChanged = { shown.addAll(pipeline.segments.map { it.text }) }
            pipeline.start(AppSettings.default.apply { speakerProfiles = listOf(profile) })
        }

        fun beginReader() {
            words(reader, "Reading aloud")
            queue(0.5f)
            finishVoices()
            assertHidden()
        }

        fun words(id: UUID, text: String, final: Boolean = false) {
            emit(TranscriptToken(id, text, final, scope.virtualNow()))
        }

        fun emit(token: TranscriptToken) {
            val expected = pipeline.stats.tokensReceived + 1
            engine.emit(token)
            scope.testScheduler.runCurrent()
            assertEquals(expected, pipeline.stats.tokensReceived)
        }
        fun queue(sample: Float) {
            audio.push(FloatArray(24_000) { sample })
            scope.testScheduler.runCurrent()
            assertEquals(1, pending.size)
        }

        fun bufferReaderSpeech() {
            val expected = pipeline.stats.speechChunks + 1
            audio.push(FloatArray(8_000) { 0.5f })
            scope.testScheduler.runCurrent()
            assertEquals(expected, pipeline.stats.speechChunks)
            assertTrue(pending.isEmpty())
        }

        fun finishVoices() {
            scope.testScheduler.runCurrent()
            while (pending.isNotEmpty()) {
                pending.removeFirst().run()
                scope.testScheduler.runCurrent()
            }
        }
        fun assertHidden() {
            assertTrue(shown.isEmpty(), "Caption callback exposed $shown")
            assertTrue(pipeline.segments.isEmpty())
            assertEquals(0, pipeline.committedLineCount)
        }
        fun hearGuest() {
            val guest = UUID.randomUUID()
            words(guest, "Lunch")
            finishVoices()
            queue(-0.5f)
            words(guest, "Lunch is ready", final = true)
            assertHidden()
            finishVoices()
            assertEquals("Lunch is ready", pipeline.segments.single().takeIf { it.isCommitted }?.text)
            assertEquals(setOf("Lunch is ready"), shown.toSet())
            assertEquals(1, pipeline.committedLineCount)
        }
    }

    private fun listening(body: suspend Room.() -> Unit) = runTest {
        val room = Room(this)
        try {
            room.start()
            room.body()
        } finally {
            room.finishVoices()
        }
    }

    @Test fun aLateReaderFinalCannotDiscardTheNextReadingsFirstWindow() = overlappingReadings(guest = false)

    @Test fun aGuestAfterALateReaderFinalKeepsTheReply() = overlappingReadings(guest = true)

    private fun overlappingReadings(guest: Boolean) = listening {
        pipeline.setKeywordAlerts(listOf(KeywordAlert(phrase = "aloud Reading")), reprime = false)
        fun first(final: Boolean) = TranscriptToken(
            reader, "Reading this aloud", final, scope.virtualNow(), speechStartSample = 0, speechEndSample = 48_000,
        )
        repeat(2) {
            queue(0.5f)
            finishVoices()
        }
        emit(first(false))
        assertEquals(setOf(reader), pipeline.pendingLineIDs())
        val next = if (guest) -0.5f else 0.5f
        queue(next)
        emit(first(true))
        assertTrue(pipeline.pendingLineIDs().isEmpty())
        assertHidden()
        finishVoices()
        queue(next)
        finishVoices()
        val second = UUID.randomUUID()
        emit(TranscriptToken(second, "Reading this aloud", true, scope.virtualNow(),
            speechStartSample = 48_000, speechEndSample = 96_000, continuesAfterCut = reader))
        assertTrue(pipeline.keywordHits.isEmpty())
        assertTrue(pipeline.pendingLineIDs().isEmpty())
        if (guest) assertEquals(second, pipeline.segments.single().id) else assertHidden()
        pipeline.stop()
        if (guest) assertEquals(second, pipeline.segments.single().id) else assertHidden()
    }

    @Test fun stopNeverCommitsAHeldPartial() = listening {
        beginReader()
        queue(0.5f)
        pipeline.stop()
        assertHidden()
        scope.testScheduler.advanceTimeBy(5_000)
        finishVoices()
        assertHidden()
    }

    @Test fun stopDoesNotPublishTheReaderWithSpeechStillBuffered() = listening {
        beginReader()
        bufferReaderSpeech()
        pipeline.stop()
        assertHidden()
        finishVoices()
        assertHidden()
    }

    @Test fun anUnclaimedGuestBeforeAnInterruptionCannotExposeTheReader() = listening {
        queue(-0.5f)
        finishVoices()
        pipeline.systemInterruptionChanged(active = true)
        pipeline.systemInterruptionChanged(active = false)
        beginReader()
        queue(0.5f)
        finishVoices()
        words(reader, "Reading aloud again", final = true)
        assertHidden()
        hearGuest()
    }

    @Test fun pausedReaderCannotHideTheNextGuest() = listening {
        beginReader()
        queue(0.5f)
        pipeline.pause()
        assertHidden()
        pipeline.resume()
        hearGuest()
    }

    @Test fun pauseHidesAnUnfinishedReadbackAfterOneReaderWindow() = pauseDuringPrefix(0.5f, visible = false)

    @Test fun pauseKeepsTheSameUnfinishedWordsFromAClearGuest() = pauseDuringPrefix(-0.5f, visible = true)

    @Test fun cloudDisconnectHidesAnUnfinishedReadback() = pauseDuringPrefix(0.5f, visible = false, disconnect = true)

    @Test fun cloudDisconnectKeepsTheSameWordsFromAGuest() = pauseDuringPrefix(-0.5f, visible = true, disconnect = true)

    private fun pauseDuringPrefix(sample: Float, visible: Boolean, disconnect: Boolean = false) = listening {
        val guest = UUID.randomUUID()
        val prefix = "Avi is coming tomorrow"
        val original = "$prefix at 10:30"
        words(guest, "Avi is")
        queue(-0.5f)
        finishVoices()
        words(guest, original, final = true)
        assertTrue(pipeline.segments.single().isSettled)

        val cloud = CloudStreamLines()
        if (disconnect) {
            emit(cloud.take(listOf(CloudStreamToken(prefix, isFinal = false)), scope.virtualNow()).single())
        } else {
            words(UUID.randomUUID(), prefix)
        }
        queue(sample)
        finishVoices()
        if (disconnect) emit(checkNotNull(cloud.cutOff(scope.virtualNow())))
        pipeline.pause()

        val expected = if (visible) listOf(original, CaptionStabilizer.markingCutOff(prefix)) else listOf(original)
        assertEquals(expected, pipeline.segments.map { it.text })
        assertEquals(expected.toSet(), shown.toSet())
        assertEquals(expected.size, pipeline.committedLineCount)
    }

    @Test fun finalWaitsForTheSecondMatchAndTheGuestStillAppears() = listening {
        beginReader()
        queue(0.5f)
        words(reader, "Reading aloud again", final = true)
        assertHidden()
        finishVoices()
        assertHidden()
        hearGuest()
    }
}
