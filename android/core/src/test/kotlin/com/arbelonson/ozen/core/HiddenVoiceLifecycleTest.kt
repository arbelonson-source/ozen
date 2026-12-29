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

        val profile = SpeakerProfile(name = "Dana", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)

        suspend fun start(timed: Boolean) {
            engine.reportsSpeechPositions = timed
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

        fun silence(count: Int) {
            if (count > 0) audio.push(FloatArray(count))
            scope.testScheduler.runCurrent()
        }

        fun bufferSpeech(sample: Float) {
            val expected = pipeline.stats.speechChunks + 1
            audio.push(FloatArray(8_000) { sample })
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

    private fun listening(timed: Boolean = false, body: suspend Room.() -> Unit) = runTest {
        val room = Room(this)
        try {
            room.start(timed)
            room.body()
        } finally {
            room.finishVoices()
        }
    }

    @Test fun aLateReaderFinalCannotDiscardTheNextReadingsFirstWindow() = overlappingReadings(guest = false)

    @Test fun aGuestAfterALateReaderFinalKeepsTheReply() = overlappingReadings(guest = true)

    private fun overlappingReadings(guest: Boolean) = listening {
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
            speechStartSample = 48_000, speechEndSample = 96_000))
        assertTrue(pipeline.pendingLineIDs().isEmpty())
        if (guest) assertEquals(second, pipeline.segments.single().id) else assertHidden()
        pipeline.stop()
        if (guest) assertEquals(second, pipeline.segments.single().id) else assertHidden()
    }

    @Test fun unhidingBeforeTheFirstWordsKeepsEarlierReaderSpeechPrivate() = editBeforeWords(delete = false)

    @Test fun deletingBeforeTheFirstWordsKeepsEarlierReaderSpeechPrivate() = editBeforeWords(delete = true)

    private fun editBeforeWords(delete: Boolean) {
        for ((timed, padding) in listOf(true to 0, true to 3_200, false to 0)) for (readerFirst in listOf(false, true)) listening(timed) {
            val alerts = mutableListOf<String>()
            pipeline.setKeywordAlerts(listOf(KeywordAlert(phrase = "Avi")), reprime = false)
            pipeline.onKeywordHits = { _, line -> alerts.add(line.text) }
            fun speak(level: Float) = repeat(2) {
                queue(level)
                finishVoices()
            }
            fun finalWords(text: String, start: Int) {
                emit(TranscriptToken(UUID.randomUUID(), text, true, scope.virtualNow(),
                    speechStartSample = start.takeIf { timed },
                    speechEndSample = (start + 48_000 + (if (start == 0) padding else 0)).takeIf { timed }))
            }
            fun checkVisible(expected: List<String>) {
                assertEquals(expected.toSet(), shown.toSet())
                assertEquals(expected, pipeline.segments.map { it.text })
                assertEquals(expected.size, pipeline.committedLineCount)
                assertEquals(expected, alerts)
                assertEquals(pipeline.segments.map { it.id }, pipeline.keywordHits.map { it.segmentID })
            }

            speak(if (readerFirst) 0.5f else -0.5f)
            silence(padding)
            assertEquals(48_000 + padding, pipeline.recentAudioSamples.size)
            assertEquals(0, pipeline.stats.tokensReceived)
            assertHidden()
            if (delete) pipeline.forgetSpeakerName(profile.name)
            val profiles = if (delete) emptyList() else listOf(profile.copy(hidden = false))
            pipeline.setSpeakerProfiles(profiles)
            assertEquals(profiles, pipeline.activeSettings?.speakerProfiles)

            val first = if (readerFirst) "Avi reads aloud" else "We saw Avi yesterday"
            val earlier = if (readerFirst) emptyList() else listOf(first)
            finalWords(first, 0)
            checkVisible(earlier)
            speak(-0.5f)
            val guest = "The train is here Avi"
            finalWords(guest, 48_000 + padding)
            checkVisible(earlier + guest)
            speak(0.5f)
            val reply = "Send Avi a message"
            finalWords(reply, 96_000 + padding)
            checkVisible(earlier + guest + reply)
            pipeline.stop()
            checkVisible(earlier + guest + reply)
        }
    }

    @Test fun clearKeepsTheInFlightReaderMatch() = delayedReaderFinal(clear = true)

    @Test fun guestSpeechDoesNotUnhideAnEarlierUntimedPreview() = delayedReaderFinal(clear = false)

    private fun delayedReaderFinal(clear: Boolean) = listening(timed = clear) {
        repeat(2) { queue(0.5f); finishVoices() }
        pipeline.setSpeakerProfiles(listOf(profile.copy(hidden = false)))
        if (clear) pipeline.clearTranscript() else words(reader, "Dana is coming")
        assertHidden()
        queue(-0.5f)
        finishVoices()
        emit(TranscriptToken(reader, "Dana is coming tomorrow", true, scope.virtualNow(),
            speechStartSample = if (clear) 0 else null, speechEndSample = if (clear) 48_000 else null))
        assertHidden()
        words(UUID.randomUUID(), "Lunch is ready", final = true)
        assertEquals(setOf("Lunch is ready"), shown.toSet())
        assertEquals("Lunch is ready", pipeline.segments.single().text)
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
        bufferSpeech(0.5f)
        pipeline.stop()
        assertHidden()
        finishVoices()
        assertHidden()
    }

    @Test fun unhidingWithSpeechStillBufferedKeepsOnlyTheGuestDraft() = editWhileBuffered(delete = false)

    @Test fun deletingWithSpeechStillBufferedKeepsOnlyTheGuestDraft() = editWhileBuffered(delete = true)

    private fun editWhileBuffered(delete: Boolean) {
        for (isReader in listOf(false, true)) for (stop in listOf(false, true)) listening {
            val text = "Reading aloud"
            val sample = if (isReader) 0.5f else -0.5f
            words(reader, text)
            queue(sample)
            finishVoices()
            bufferSpeech(sample)
            assertEquals(setOf(reader), pipeline.pendingLineIDs())
            assertHidden()

            pipeline.setSpeakerProfiles(if (delete) emptyList() else listOf(profile.copy(hidden = false)))
            if (isReader) assertHidden()
            if (stop) pipeline.stop() else pipeline.pause()
            finishVoices()
            if (isReader) assertHidden() else {
                assertEquals(CaptionStabilizer.markingCutOff(text), pipeline.segments.single().text)
                assertEquals(1, pipeline.committedLineCount)
            }
        }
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

    @Test fun revealingTheReaderDuringTheSecondMatchKeepsEarlierWordsPrivate() =
        revealDuringMatch(isReader = true)

    @Test fun revealingTheReaderDuringAGuestMatchKeepsTheGuestVisible() =
        revealDuringMatch(isReader = false)

    @Test fun deletingTheReaderDuringTheSecondMatchKeepsEarlierWordsPrivate() =
        revealDuringMatch(isReader = true, delete = true)

    @Test fun deletingTheReaderDuringAGuestMatchKeepsTheGuestVisible() =
        revealDuringMatch(isReader = false, delete = true)

    private fun revealDuringMatch(isReader: Boolean, delete: Boolean = false) = listening {
        val sample = if (isReader) 0.5f else -0.5f
        val text = "Reading aloud again"
        words(reader, "Reading aloud")
        queue(sample)
        finishVoices()
        queue(sample)
        emit(TranscriptToken(reader, text, true, scope.virtualNow(), speechStartSample = 0, speechEndSample = 48_000))
        assertEquals(setOf(reader), pipeline.pendingLineIDs())
        assertHidden()

        pipeline.setSpeakerProfiles(if (delete) emptyList() else listOf(profile.copy(hidden = false)))
        if (isReader) assertHidden()
        pipeline.pause()
        finishVoices()
        if (isReader) assertHidden() else assertEquals(text, pipeline.segments.single().text)

        pipeline.resume()
        val reply = "Lunch is ready"
        words(UUID.randomUUID(), reply, final = true)
        val expected = if (isReader) listOf(reply) else listOf(text, reply)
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
