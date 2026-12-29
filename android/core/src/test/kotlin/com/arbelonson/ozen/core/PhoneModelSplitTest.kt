package com.arbelonson.ozen.core

import java.util.UUID
import java.util.concurrent.Executor
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class PhoneModelSplitTest {
    @Test
    fun lateSplitAfterDeletingTheReaderCannotPublishTheirReplyOnANewID() = runTest {
        val room = Room(this)
        with(room) {
            try {
                start(listOf(reader), listOf(-0.5f, -0.5f, 0.5f, 0.5f))
                val question = "are you coming tonight"
                say(question, 0, 48_000)
                repeat(2) { finishWindow() }
                testScheduler.advanceTimeBy(4_000)
                testScheduler.runCurrent()
                val preview = pipeline.segments.single()
                assertEquals(question, preview.text)
                assertTrue(!preview.isCommitted)

                say("$question yes I will", 0, 72_000)
                finishWindow()
                say("$question yes I will bring Dana tomorrow", 0, 96_000)
                assertEquals(setOf(id), pipeline.pendingLineIDs())
                assertTrue(splits.isEmpty())
                pipeline.setSpeakerProfiles(emptyList())
                finishWindow()
                pipeline.stop()
                assertEquals(setOf(question), shown)
                assertEquals(listOf(question), pipeline.segments.map { it.text })
                assertTrue(pipeline.segments.single().isSettled)
                assertTrue(alerts.isEmpty())
                assertTrue(pipeline.keywordHits.isEmpty())
            } finally {
                close()
            }
        }
    }

    @Test
    fun splitAfterTheDiscardedAudioKeepsTheGuestAndTheirAlert() = runTest {
        val room = Room(this)
        with(room) {
            try {
                val other = SpeakerProfile(name = "Other", embedding = floatArrayOf(0f, 0f, 1f), hidden = true)
                start(listOf(reader, other), listOf(0.0002f, 0.0002f))
                pipeline.setSpeakerProfiles(listOf(reader))
                val question = "are you coming tonight"
                val reply = "yes I will bring Dana tomorrow"
                queue(0.5f)
                say(question, 48_000, 72_000)
                finishWindow()
                queue(0.5f)
                say(question, 48_000, 96_000)
                finishWindow()
                queue(-0.5f)
                say("$question yes I will", 48_000, 120_000)
                finishWindow()
                queue(-0.5f)
                say("$question yes I will bring Dana", 48_000, 144_000)
                finishWindow()
                val (head, tail) = splits.single()
                assertEquals(id, head)
                say("$question $reply", 48_000, 144_000, final = true)
                pipeline.stop()
                assertEquals(setOf(reply), shown)
                assertEquals(listOf(tail), pipeline.segments.map { it.id })
                assertEquals(reply, pipeline.segments.single().text)
                assertTrue(pipeline.segments.single().isSettled)
                assertEquals(listOf(reply), alerts)
                assertEquals(listOf(tail), pipeline.keywordHits.map { it.segmentID })
            } finally {
                close()
            }
        }
    }

    private class Room(private val scope: TestScope) {
        private val audio = FakeAudioCapturer()
        private val current = FakeEngine()
        private val gate = PrepareGate()
        private val ready = FakeEngine().apply {
            prepareGate = gate
            reportsSpeechPositions = true
        }
        private val voices = ArrayDeque<Runnable>()
        val pipeline = scope.captionPipeline(
            audio, { if (it.whisperModelVariant == "small") ready else current },
            audioWatchdog = AudioStallWatchdog.disabled,
            embedderContext = Executor { voices.addLast(it) }.asCoroutineDispatcher(),
        )
        val id = UUID.randomUUID()
        val reader = SpeakerProfile(name = "Reader", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
        val splits = mutableListOf<Pair<UUID, UUID>>()
        val shown = mutableSetOf<String>()
        val alerts = mutableListOf<String>()

        suspend fun start(profiles: List<SpeakerProfile>, buffered: List<Float>) {
            val settings = AppSettings.default.apply {
                engine = TranscriptionEngineKind.WhisperKit
                whisperModelVariant = "base"
                speakerProfiles = profiles
                keywordAlerts = listOf(KeywordAlert(phrase = "Dana"))
            }
            pipeline.onLineSplit = { head, tail -> splits.add(head to tail) }
            pipeline.onCaptionsChanged = { shown.addAll(pipeline.segments.map { it.text }) }
            pipeline.onKeywordHits = { _, line -> alerts.add(line.text) }
            pipeline.enroll(reader)
            pipeline.setSpeakerProfiles(profiles)
            pipeline.start(settings)
            val changed = settings.copy().apply { whisperModelVariant = "small" }
            val switching = scope.launch { pipeline.phoneModelChanged("small", null) { changed } }
            assertTrue(eventually { ready.heldPrepares == 1 && audio.isCapturing })
            for (sample in buffered) queue(sample)
            assertEquals(buffered.size * 24_000, pipeline.recentAudioSamples.size)
            gate.open()
            switching.join()
            scope.testScheduler.runCurrent()
            assertEquals(buffered.size * 24_000, ready.samplesSeen.size)
        }

        fun queue(sample: Float) {
            audio.push(FloatArray(24_000) { sample })
            scope.testScheduler.runCurrent()
        }

        fun say(text: String, start: Int, end: Int, final: Boolean = false) {
            val before = pipeline.stats.tokensReceived
            ready.emit(TranscriptToken(id, text, final, scope.virtualNow(), speechStartSample = start, speechEndSample = end))
            scope.testScheduler.runCurrent()
            assertEquals(before + 1, pipeline.stats.tokensReceived)
        }

        fun finishWindow() {
            assertTrue(voices.isNotEmpty())
            voices.removeFirst().run()
            scope.testScheduler.runCurrent()
        }

        suspend fun close() {
            gate.open()
            pipeline.stop()
            scope.testScheduler.runCurrent()
            while (voices.isNotEmpty()) {
                voices.removeFirst().run()
                scope.testScheduler.runCurrent()
            }
        }
    }
}
