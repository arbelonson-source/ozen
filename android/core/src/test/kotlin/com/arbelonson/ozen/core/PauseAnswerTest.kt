package com.arbelonson.ozen.core

import java.io.File
import java.net.URI
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json

@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class PauseAnswerTest {
    @Test
    fun busyRecognizerKeepsBufferedAudioInOrder() = runTest {
        val phone = FakeEngine(TranscriptionEngineKind.AppleSpeech)
        var open = false
        var busy = 0
        val exclusive = object : TranscriptionEngine by phone {
            override fun stream(languageCode: String, audio: Flow<FloatArray>) = flow {
                if (open) {
                    busy++
                    error("recognizer busy")
                }
                open = true
                try {
                    emitAll(phone.stream(languageCode, audio))
                } finally {
                    open = false
                }
            }
        }
        val audio = FakeAudioCapturer()
        val pipeline = captionPipeline(audio, { exclusive })
        val excluded = mutableSetOf<UUID>()
        pipeline.onPrivateLine = { excluded.add(it) }
        pipeline.start(AppSettings.default.apply { engine = phone.kind; saveHistory = false })
        try {
            audio.push(FloatArray(1600) { 0.4f })
            assertTrue(eventually { phone.samplesSeen.size == 1600 })
            pipeline.historySavingResumed()
            val samples = FloatArray(32_000) { (it % 997) / 1000f }
            repeat(20) {
                audio.push(samples.copyOfRange(it * 1600, (it + 1) * 1600))
                delay(100)
            }
            assertEquals(0, busy)
            val privateID = UUID.randomUUID()
            phone.emit(TranscriptToken(privateID, "Private question", true, 1000.0))
            phone.endStream()
            runCurrent()
            kotlin.test.assertContentEquals(FloatArray(1600) { 0.4f } + samples, phone.samplesSeen)
            phone.emit(TranscriptToken(UUID.randomUUID(), "Public reply", true, 1002.0))
            runCurrent()
            assertEquals(listOf("Private question", "Public reply"), pipeline.segments.map { it.text })
            assertEquals(setOf(privateID), excluded)
        } finally {
            pipeline.stop()
        }
    }

    @Test
    fun anotherSwitchStopOrRestartDuringDrain() = runTest {
        for (action in listOf("switch", "stop", "restart", "timeout")) {
            val phone = FakeEngine(TranscriptionEngineKind.AppleSpeech)
            val other = FakeEngine()
            val (pipeline, audio) = makePipeline(engines = mapOf(phone.kind to phone, other.kind to other))
            pipeline.start(AppSettings.default.apply { engine = phone.kind })
            try {
                audio.push(FloatArray(1600) { 0.1f })
                runCurrent()
                pipeline.historySavingResumed()
                audio.push(FloatArray(1600) { 0.2f })
                delay(500)
                phone.emit(TranscriptToken(UUID.randomUUID(), "Last answer", true, 1000.0))
                runCurrent()
                when (action) {
                    "stop" -> pipeline.stop()
                    "restart" -> pipeline.restart(AppSettings.default.apply { engine = other.kind })
                    "switch" -> {
                        pipeline.historySavingResumed()
                        audio.push(FloatArray(1600) { 0.3f })
                        phone.endStream()
                        runCurrent()
                        assertEquals(3200, phone.samplesSeen.size)
                        phone.endStream()
                    }
                    "timeout" -> delay(2100)
                }
                runCurrent()
                assertEquals(listOf("Last answer"), pipeline.segments.map { it.text }, action)
                when (action) {
                    "stop", "restart" -> {
                        delay(3000)
                        assertEquals(1, phone.streamsStarted)
                        if (action == "restart") assertEquals(1, other.streamsStarted)
                    }
                    "switch" -> assertEquals(4800, phone.samplesSeen.size)
                    "timeout" -> assertEquals(3200, phone.samplesSeen.size)
                }
            } finally {
                pipeline.stop()
            }
        }
    }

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
            val cloud = kind == TranscriptionEngineKind.Cloud
            runCurrent()
            if (cloud) {
                assertTrue(engine.samplesSeen.size == 17_600 && engine.request !== old)
            } else {
                assertTrue(engine.request === old)
            }
            if (pause) {
                pipeline.pause()
                if (cloud) engine.endStream()
                delay(if (olderFirst) 3_000 else 1_000)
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
            assertTrue(engine.samplesSeen.size == 17_600 && engine.request !== old)
            if (pause && !cloud && !olderFirst) {
                engine.endStream()
                runCurrent()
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
