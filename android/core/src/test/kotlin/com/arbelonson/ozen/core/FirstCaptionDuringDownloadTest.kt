package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.async
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

class FirstCaptionDuringDownloadTest {
    private val chosen: AppSettings
        get() = AppSettings.default.apply { engine = TranscriptionEngineKind.WhisperKit }

    private fun TestScope.pipeline(network: FakeNetworkMonitor, model: FakeEngine, builtIn: FakeEngine, covers: Boolean = true): CaptionPipeline {
        val pipeline = captionPipeline(
            audio = FakeAudioCapturer(),
            engineFactory = { settings -> if (settings.engine == TranscriptionEngineKind.AppleSpeech) builtIn else model },
            recovery = AutoRecoveryPolicy.disabled(),
            network = network,
        )
        pipeline.networkFirstReportWaitSeconds = 0.3
        pipeline.handOverCheckSeconds = 0.02
        pipeline.switchBackBreathWaitSeconds = 0.3
        pipeline.builtInCoversFirstDownload = covers
        return pipeline
    }

    private fun downloadingModel(gate: PrepareGate) = FakeEngine(TranscriptionEngineKind.WhisperKit).apply {
        pendingDownload = 626
        duringPrepare = { pendingDownload = null }
        prepareGate = gate
    }

    private fun TestScope.line(text: String) =
        TranscriptToken(utteranceID = UUID.randomUUID(), text = text, isFinal = true, timestamp = virtualNow())

    @Test
    fun `on Wi-Fi with no model yet, the first words come from the built-in recognition while the model downloads`() = runTest {
        val gate = PrepareGate()
        val model = downloadingModel(gate)
        val builtIn = FakeEngine(TranscriptionEngineKind.AppleSpeech)
        val pipeline = pipeline(FakeNetworkMonitor(NetworkConditions.wifi), model, builtIn)

        val started = async { pipeline.start(chosen) }
        try {
            assertTrue(eventually { pipeline.phase == PipelinePhase.Listening }, "captions waited for the download: ${pipeline.phase}")
            assertEquals(TranscriptionEngineKind.AppleSpeech, pipeline.activeEngineKind)
            builtIn.emit(line("first words"))
            assertTrue(eventually { pipeline.segments.size == 1 }, "no caption while the model downloads")
            assertTrue(eventually { model.heldPrepares == 1 }, "the model was not downloading behind the captions")
        } finally {
            gate.open()
        }
        started.await()
        assertTrue(eventually { pipeline.activeEngineKind == TranscriptionEngineKind.WhisperKit && pipeline.phase == PipelinePhase.Listening })
        assertEquals(1, pipeline.builtInHandOvers)
        assertEquals(listOf("first words"), pipeline.segments.map { it.text })
    }

    @Test
    fun `a phone whose built-in recognition lacks the language still downloads first, as before`() = runTest {
        val gate = PrepareGate()
        val builtIn = FakeEngine(
            TranscriptionEngineKind.AppleSpeech,
            availability = EngineAvailability.Unavailable(EngineUnavailability(EngineUnavailability.Kind.LanguageNotSupportedOnDevice, "no on-device Hebrew")),
        )
        val pipeline = pipeline(FakeNetworkMonitor(NetworkConditions.wifi), downloadingModel(gate), builtIn)

        val started = async { pipeline.start(chosen) }
        try {
            assertTrue(eventually { pipeline.phase is PipelinePhase.PreparingEngine })
            assertFalse(pipeline.isCoveringForCloud)
            assertEquals(TranscriptionEngineKind.WhisperKit, pipeline.activeEngineKind)
        } finally {
            gate.open()
        }
        started.await()
    }

    @Test
    fun `a model already on the phone starts at once with no built-in recognition`() = runTest {
        val model = FakeEngine(TranscriptionEngineKind.WhisperKit)
        val pipeline = pipeline(FakeNetworkMonitor(NetworkConditions.wifi), model, FakeEngine(TranscriptionEngineKind.AppleSpeech))

        pipeline.start(chosen)
        assertEquals(PipelinePhase.Listening, pipeline.phase)
        assertEquals(TranscriptionEngineKind.WhisperKit, pipeline.activeEngineKind)
        assertFalse(pipeline.isCoveringForCloud)
    }

    @Test
    fun `with the switch off the download comes first`() = runTest {
        val gate = PrepareGate()
        val pipeline = pipeline(FakeNetworkMonitor(NetworkConditions.wifi), downloadingModel(gate), FakeEngine(TranscriptionEngineKind.AppleSpeech), covers = false)

        val started = async { pipeline.start(chosen) }
        try {
            assertTrue(eventually { pipeline.phase is PipelinePhase.PreparingEngine })
            assertEquals(TranscriptionEngineKind.WhisperKit, pipeline.activeEngineKind)
        } finally {
            gate.open()
        }
        started.await()
    }
}
