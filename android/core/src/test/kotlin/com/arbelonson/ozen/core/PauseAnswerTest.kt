package com.arbelonson.ozen.core

import java.io.File
import java.net.URI
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json

@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class PauseAnswerTest {
    @Test fun builtInSwitchWhileListening() = switchRequests(false)
    @Test fun builtInSwitchThenPause() = switchRequests(true)
    @Test fun streamingCloudSwitchThenPause() = switchRequests(true, TranscriptionEngineKind.Cloud)
    @Test fun builtInOlderReplyFirst() = switchRequests(true, olderFirst = true)
    @Test fun builtInSwitchDeadline() = switchRequests(true, timeout = true)

    private fun switchRequests(
        pause: Boolean,
        kind: TranscriptionEngineKind = TranscriptionEngineKind.AppleSpeech,
        timeout: Boolean = false,
        olderFirst: Boolean = false,
    ) = runTest {
        val words = Json.decodeFromString<List<String>>(
            File(System.getProperty("ozen.fixtures"), "logic/pause-answer.json").readText(),
        )
        val engine = FakeEngine(kind)
        val (pipeline, audio) = makePipeline(engines = mapOf(kind to engine))
        val excluded = mutableSetOf<UUID>()
        pipeline.onPrivateLine = { excluded.add(it) }
        var finished = 0
        pipeline.onPauseFinished = { finished++ }
        pipeline.start(AppSettings.default.apply { this.engine = kind; saveHistory = false })
        try {
            audio.push(FloatArray(16_000) { 0.2f })
            assertTrue(eventually { engine.samplesSeen.size == 16_000 })
            val old = checkNotNull(engine.request)
            pipeline.historySavingResumed()
            audio.push(FloatArray(1_600))
            assertTrue(eventually { engine.samplesSeen.size == 17_600 && engine.request !== old })
            if (pause) {
                pipeline.pause()
                if (!olderFirst) engine.endStream()
                delay(1_000)
                assertEquals(0, finished)
            }
            if (timeout) {
                delay(3_001)
                assertEquals(1, finished)
            }
            val id = UUID.randomUUID()
            old.trySend(TranscriptToken(id, words.first(), true, 1_000.0))
            old.close()
            runCurrent()
            if (timeout) {
                assertEquals(listOf(CaptionStabilizer.CUT_OFF_MARK), pipeline.segments.map { it.text })
                return@runTest
            }
            assertEquals(listOf(words.first()), pipeline.segments.map { it.text })
            assertEquals(setOf(id), excluded)
            if (!pause || olderFirst) {
                assertEquals(0, finished)
                engine.emit(TranscriptToken(UUID.randomUUID(), words.last(), true, 1_001.0))
                if (olderFirst) engine.endStream()
                runCurrent()
                assertEquals(listOf(words.last()), pipeline.segments.filterNot { it.id in excluded }.map { it.text })
            }
            if (pause) assertEquals(1, finished)
        } finally {
            pipeline.stop()
        }
    }

    @Test
    fun pauseKeepsBothReplies() = runTest {
        val words = Json.decodeFromString<List<String>>(
            File(System.getProperty("ozen.fixtures"), "logic/pause-answer.json").readText(),
        )
        val socket = ScriptedSocket(SCRIPTED_READY, words.mapIndexed { i, line -> scriptedText(i, line, true) })
        val connector = object : HomeServerConnecting {
            var checked = false
            override suspend fun open(url: URI): HomeServerSocket =
                if (checked) socket else ScriptedSocket(SCRIPTED_READY).also { checked = true }
        }
        val home = HomeServerEngine(address = "10.0.0.5", token = { "1234" }, connector = connector)
        val audio = FakeAudioCapturer()
        val pipeline = captionPipeline(audio, { home })
        val saved = mutableListOf<List<String>>()
        pipeline.onPauseFinished = { saved.add(pipeline.segments.map { it.text }) }
        pipeline.start(AppSettings.default.apply { engine = TranscriptionEngineKind.HomeServer })
        repeat(2) { audio.push(FloatArray(16000) { 0.2f }) }
        assertTrue(eventually { socket.sentBytes == 64000 })
        pipeline.pause()
        assertFalse(audio.isCapturing)
        assertEquals(PipelinePhase.Paused, pipeline.phase)
        audio.push(FloatArray(16000) { 0.3f })
        assertTrue(eventually { socket.isClosed })
        eventually { pipeline.segments.size == 2 }
        assertEquals(words, pipeline.segments.filter { it.isSettled }.map { it.text })
        assertTrue(eventually { saved.isNotEmpty() })
        assertEquals(listOf(words), saved)
        assertEquals(64000, socket.sentBytes)
        assertEquals(PipelinePhase.Paused, pipeline.phase)
    }

    @Test
    fun lastPassUpdatesTheQuestionInPlace() = runTest {
        for (kind in listOf(TranscriptionEngineKind.Cloud, TranscriptionEngineKind.WhisperKit, TranscriptionEngineKind.AppleSpeech)) {
            val engine = FakeEngine(kind = kind)
            val (pipeline, audio) = makePipeline(engines = mapOf(kind to engine))
            pipeline.start(AppSettings.default.apply { this.engine = kind })
            val question = UUID.randomUUID()
            audio.push(FloatArray(16000) { 0.2f })
            engine.emit(TranscriptToken(question, "Is it", false, 1000.0))
            assertTrue(eventually { pipeline.segments.size == 1 && engine.samplesSeen.isNotEmpty() })
            pipeline.pause()
            engine.emit(TranscriptToken(question, "Is it Monday?", true, 1000.0))
            engine.emit(TranscriptToken(UUID.randomUUID(), "No, Tuesday.", true, 1001.0))
            engine.endStream()
            runCurrent()
            assertEquals(listOf("Is it Monday?", "No, Tuesday."), pipeline.segments.map { it.text })
            pipeline.stop()
        }
    }

    @Test
    fun slowReplyLeavesOneGap() = runTest {
        val engine = FakeEngine()
        val (pipeline, audio) = makePipeline(engines = mapOf(TranscriptionEngineKind.WhisperKit to engine))
        pipeline.start(AppSettings.default)
        audio.push(FloatArray(16000) { if (it % 2 == 0) 0.2f else -0.2f })
        assertTrue(eventually { engine.samplesSeen.isNotEmpty() })
        pipeline.pause()
        delay(6000)
        engine.emit(TranscriptToken(UUID.randomUUID(), "Too late", true, 1000.0))
        runCurrent()
        assertEquals(listOf(CaptionStabilizer.CUT_OFF_MARK), pipeline.segments.map { it.text })
        assertEquals(PipelinePhase.Paused, pipeline.phase)
    }

    @Test
    fun clearAndResumeBothRejectAnOldReply() = runTest {
        for (clear in listOf(true, false)) {
            val engine = FakeEngine()
            val (pipeline, audio) = makePipeline(engines = mapOf(TranscriptionEngineKind.WhisperKit to engine))
            pipeline.start(AppSettings.default)
            audio.push(FloatArray(16000) { 0.2f })
            assertTrue(eventually { engine.samplesSeen.isNotEmpty() })
            pipeline.pause()
            engine.emit(TranscriptToken(UUID.randomUUID(), "Old answer", true, 1000.0))
            if (clear) pipeline.clearTranscript() else pipeline.resume()
            runCurrent()
            assertTrue(pipeline.segments.isEmpty())
            pipeline.stop()
        }
    }
}
