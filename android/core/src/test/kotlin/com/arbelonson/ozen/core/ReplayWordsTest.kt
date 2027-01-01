package com.arbelonson.ozen.core

import java.io.File
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class ReplayWordsTest {
    private fun rows(name: String) = Json.parseToJsonElement(
        File(System.getProperty("ozen.fixtures"), "logic/$name.json").readText(),
    ).jsonArray

    @Test
    fun replayBoundary() = runTest {
        val differences = mutableListOf<String>()
        for (offset in listOf(-8_000, 0, 16_000)) for (final in listOf(false, true)) for (example in rows("replay-words")) {
            val row = example.jsonObject
            val cloud = FakeEngine(kind = TranscriptionEngineKind.Cloud)
            val phone = FakeEngine().apply { reportsSpeechPositions = true }
            val audio = FakeAudioCapturer()
            val pipeline = captionPipeline(
                audio = audio,
                engineFactory = { if (it.engine == TranscriptionEngineKind.Cloud) cloud else phone },
                recovery = AutoRecoveryPolicy.disabled(),
            )
            pipeline.start(AppSettings.default.also { it.engine = TranscriptionEngineKind.Cloud })
            fun push() = audio.push(FloatArray(1_600) { if (it % 2 == 0) 0.2f else -0.2f })
            repeat(30) { push() }
            assertTrue(eventually { pipeline.stats.audioSecondsReceived >= 2.99 })
            cloud.emit(TranscriptToken(UUID.randomUUID(), row.getValue("before").jsonPrimitive.content,
                row.getValue("finished").jsonPrimitive.boolean, virtualNow()))
            assertTrue(eventually { pipeline.segments.size == 1 })
            cloud.endStream(throwing = EngineUnavailability(EngineUnavailability.Kind.NoInternet, "gone"))
            assertTrue(eventually { pipeline.isCoveringForCloud && pipeline.phase == PipelinePhase.Listening })
            audio.push(FloatArray(1_600) { 0.5f })
            assertTrue(eventually { phone.samplesSeen.any { it == 0.5f } })
            val length = phone.samplesSeen.indexOfFirst { it == 0.5f }
            assertTrue(length >= 8_000)
            repeat(20) { push() }
            assertTrue(eventually { phone.samplesSeen.size >= length + 32_000 })
            val count = pipeline.stats.tokensReceived
            val answer = row.getValue("answer").jsonPrimitive.content
            phone.emit(TranscriptToken(UUID.randomUUID(), answer, final, virtualNow(),
                speechStartSample = length + offset, speechEndSample = length + offset + 8_000))
            assertTrue(eventually { pipeline.stats.tokensReceived > count })
            val expected = row.getValue(if (offset < 0) "replay" else "live").jsonArray.map { it.jsonPrimitive.content }
            val actual = pipeline.segments.map { it.text }
            if (actual != expected) differences.add("$offset final=$final $answer expected $expected got $actual")
            pipeline.stop()
        }
        assertEquals(emptyList(), differences)
    }

    @Test
    fun clearJoined() = runTest {
        val differences = mutableListOf<String>()
        for (example in rows("clear-joined")) {
            val (before, after, expected) = example.jsonArray.map { it.jsonPrimitive.content }
            val engine = FakeEngine()
            val pipeline = captionPipeline(audio = FakeAudioCapturer(), engineFactory = { engine })
            pipeline.start(AppSettings.default)
            val id = UUID.randomUUID()
            engine.emit(TranscriptToken(id, before, false, virtualNow()))
            assertTrue(eventually { pipeline.segments.size == 1 })
            pipeline.clearTranscript()
            engine.emit(TranscriptToken(id, after, true, virtualNow()))
            assertTrue(eventually { pipeline.segments.lastOrNull()?.isCommitted == true })
            val actual = pipeline.segments.map { it.text }
            val record = TranscriptSessionRecord.make(
                pipeline.segments, { null }, UUID.randomUUID(), virtualNow(), null,
                TranscriptionEngineKind.WhisperKit, null, null,
            )
            assertEquals(actual, record.segments.map { it.text })
            if (actual != listOf(expected)) differences.add("$before expected $expected got $actual")
            pipeline.stop()
        }
        assertEquals(emptyList(), differences)
    }
}
