package com.arbelonson.ozen.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class HomeServerRefusedAfterWaitSharedCasesTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/home-computer-refused-after-wait.json").readText(Charsets.UTF_8)).jsonObject

    private fun JsonObject.why(key: String): EngineUnavailability {
        val part = getValue(key).jsonObject
        val raw = part.getValue("kind").jsonPrimitive.content
        return EngineUnavailability(EngineUnavailability.Kind.entries.first { it.rawValue == raw }, part.getValue("detail").jsonPrimitive.content)
    }

    private val offline = table.why("offline")
    private val cases = table.getValue("cases").jsonArray.map { it.jsonObject }

    private fun TestScope.captions(server: FakeEngine, onPhone: FakeEngine): CaptionPipeline {
        val captions = captionPipeline(
            audio = FakeAudioCapturer(),
            engineFactory = { if (it.engine == TranscriptionEngineKind.HomeServer) server else onPhone },
            recovery = AutoRecoveryPolicy(glitchDelays = listOf(0.01), downloadDelays = emptyList()),
            timeSource = testScheduler.timeSource,
        )
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        return captions
    }

    private fun onTheComputer() = AppSettings.default.apply {
        engine = TranscriptionEngineKind.HomeServer
        homeServerAddress = "10.0.0.5"
    }

    private suspend fun TestScope.stopped(answer: EngineUnavailability, next: EngineUnavailability?, expected: EngineUnavailability, name: String) {
        val server = FakeEngine(kind = TranscriptionEngineKind.HomeServer, availability = EngineAvailability.Unavailable(offline))
        val onPhone = FakeEngine(kind = TranscriptionEngineKind.WhisperKit).apply { pendingDownload = 819 }
        val captions = captions(server, onPhone)
        captions.start(onTheComputer())
        assertTrue(eventually { captions.phase.failure?.engineUnavailability == offline && captions.scheduledRetry == null }, name)
        delay(200.milliseconds)
        var refusedAt: Int? = null
        server.duringPrepare = {
            val at = refusedAt
            if (at == null) {
                if (server.availability.unavailability == answer) refusedAt = server.prepareCount
            } else if (next != null && server.prepareCount > at) {
                server.availability = EngineAvailability.Unavailable(next)
            }
        }
        server.availability = EngineAvailability.Unavailable(answer)
        assertTrue(eventually { captions.phase.failure?.engineUnavailability == expected }, "$name: still ${captions.phase.failure?.engineUnavailability}")
        assertEquals(AutoRecoveryPolicy.Schedule.Never, AutoRecoveryPolicy.schedule(checkNotNull(captions.phase.failure)), name)
        assertEquals(refusedAt, server.prepareCount, "$name: connected again to show the refusal it already had")
        delay(500.milliseconds)
        assertEquals(refusedAt, server.prepareCount, "$name: the refusal was asked again by itself")
        captions.stop()
    }

    private suspend fun TestScope.covering(answer: EngineUnavailability, expected: EngineUnavailability, name: String) {
        val server = FakeEngine(kind = TranscriptionEngineKind.HomeServer)
        val onPhone = FakeEngine(kind = TranscriptionEngineKind.WhisperKit)
        val captions = captions(server, onPhone)
        captions.start(onTheComputer())
        assertTrue(eventually { captions.activeEngineKind == TranscriptionEngineKind.HomeServer && captions.phase == PipelinePhase.Listening }, name)
        server.availability = EngineAvailability.Unavailable(offline)
        server.endStream(throwing = offline)
        assertTrue(eventually { captions.activeEngineKind == TranscriptionEngineKind.WhisperKit && captions.phase == PipelinePhase.Listening }, name)
        assertEquals(offline.kind, captions.coverReason, name)
        delay(200.milliseconds)
        server.availability = EngineAvailability.Unavailable(answer)
        assertTrue(eventually { captions.coverReason == expected.kind }, "$name: still covering for ${captions.coverReason} ${captions.coverDetail}")
        assertEquals(expected.detail, captions.coverDetail, name)
        server.availability = EngineAvailability.Available
        delay(2_000.milliseconds)
        assertTrue(captions.isCoveringForCloud, name)
        assertEquals(TranscriptionEngineKind.WhisperKit, captions.activeEngineKind, name)
        assertEquals(PipelinePhase.Listening, captions.phase, name)
        captions.stop()
    }

    /** The phone's own model finishes downloading meanwhile, so nothing but the recording keeps it from taking over. */
    private suspend fun TestScope.transcribing(answer: EngineUnavailability, next: EngineUnavailability?, expected: EngineUnavailability, name: String) {
        val server = FakeEngine(kind = TranscriptionEngineKind.HomeServer, availability = EngineAvailability.Unavailable(offline))
        val onPhone = FakeEngine(kind = TranscriptionEngineKind.WhisperKit).apply { pendingDownload = 819 }
        val captions = captions(server, onPhone)
        captions.start(onTheComputer())
        assertTrue(eventually { captions.phase.failure?.engineUnavailability == offline && captions.scheduledRetry == null }, name)
        captions.beginRecordingTranscription()
        onPhone.pendingDownload = null
        server.availability = EngineAvailability.Unavailable(answer)
        delay(1_000.milliseconds)
        assertEquals(0, onPhone.prepareCount, "$name: a second speech model was loaded beside the recording's")
        assertEquals(offline, captions.phase.failure?.engineUnavailability, "$name: not left waiting")
        val checks = server.prepareCount
        if (next != null) server.availability = EngineAvailability.Unavailable(next)
        captions.endRecordingTranscription()
        assertTrue(eventually { captions.activeEngineKind == TranscriptionEngineKind.WhisperKit && captions.phase == PipelinePhase.Listening }, "$name: ${captions.phase}")
        assertTrue(eventually { captions.coverReason == expected.kind && captions.coverDetail == expected.detail }, "$name: still covering for ${captions.coverReason} ${captions.coverDetail}")
        assertEquals(checks, server.prepareCount, "$name: asked again after the refusal")
        captions.stop()
    }

    @Test
    fun `a computer that comes back after a wait and refuses the pairing reaches the person`() = runTest {
        assertTrue(cases.size >= 4)
        for (case in cases) {
            val name = case.getValue("name").jsonPrimitive.content
            when (val mode = case.getValue("while").jsonPrimitive.content) {
                "stopped" -> stopped(case.why("answer"), case["nextConnection"]?.let { case.why("nextConnection") }, case.why("expect"), name)
                "transcribing" -> transcribing(case.why("answer"), case["nextConnection"]?.let { case.why("nextConnection") }, case.why("expect"), name)
                "covering" -> covering(case.why("answer"), case.why("expect"), name)
                else -> error("unknown mode $mode")
            }
        }
    }
}
