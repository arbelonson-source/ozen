package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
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
    fun newestChoiceAtThePause() = runTest {
        val gate = PrepareGate()
        val old = downloadingModel(gate)
        val builtIn = FakeEngine(TranscriptionEngineKind.AppleSpeech)
        val newest = FakeEngine(TranscriptionEngineKind.WhisperKit)
        val pipeline = captionPipeline(
            FakeAudioCapturer(), {
                when {
                    it.engine == TranscriptionEngineKind.AppleSpeech -> builtIn
                    it.whisperModelVariant == "small" -> newest
                    else -> old
                }
            },
            recovery = AutoRecoveryPolicy.disabled(),
            network = FakeNetworkMonitor(NetworkConditions.wifi),
            audioWatchdog = AudioStallWatchdog.disabled,
        )
        pipeline.builtInCoversFirstDownload = true
        pipeline.homeServerSwitchBackQuietSeconds = 0.0
        val initial = chosen.apply { whisperModelVariant = "base" }
        val starting = async { pipeline.start(initial) }
        try {
            assertTrue(eventually { pipeline.phase.isListening && old.heldPrepares == 1 })
            val id = UUID.randomUUID()
            builtIn.emit(TranscriptToken(id, "Meet", false, virtualNow()))
            testScheduler.runCurrent()
            assertEquals("Meet", pipeline.segments.single().text)
            val selected = initial.copy().apply { whisperModelVariant = "small" }
            val switching = async { pipeline.phoneModelChanged("small", null) { selected } }
            testScheduler.runCurrent()
            assertFalse(switching.isCompleted)
            builtIn.emit(TranscriptToken(id, "Meet at noon", true, virtualNow()))
            testScheduler.runCurrent()
            gate.open()
            testScheduler.advanceTimeBy(1_000)
            assertTrue(switching.isCompleted)
            assertEquals("small", pipeline.activeSettings?.whisperModelVariant)
            assertEquals(0, old.streamsStarted)
            assertEquals(1, newest.streamsStarted)
            assertEquals("Meet at noon", pipeline.segments.single().text)
        } finally {
            gate.open()
            starting.cancel()
            pipeline.stop()
        }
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

    @Test
    fun `stopping right after the first captions began leaves the next start able to go on`() = runTest {
        val gate = PrepareGate()
        val pipeline = pipeline(FakeNetworkMonitor(NetworkConditions.wifi), downloadingModel(gate), FakeEngine(TranscriptionEngineKind.AppleSpeech))

        pipeline.start(chosen)
        pipeline.stop()
        val again = async { pipeline.start(chosen) }
        try {
            assertTrue(eventually { pipeline.phase == PipelinePhase.Listening }, "the next start stayed on: ${pipeline.phase}")
            assertEquals(TranscriptionEngineKind.AppleSpeech, pipeline.activeEngineKind)
        } finally {
            gate.open()
        }
        again.await()
    }

    @Test
    fun `a microphone wait of over ten seconds still ends with captions are ready`() = runTest {
        val gate = PrepareGate()
        val audio = FakeAudioCapturer().apply { holdPrepare = true }
        val pipeline = captionPipeline(
            audio = audio,
            engineFactory = { settings -> if (settings.engine == TranscriptionEngineKind.AppleSpeech) FakeEngine(TranscriptionEngineKind.AppleSpeech) else downloadingModel(gate) },
            recovery = AutoRecoveryPolicy.disabled(),
            network = FakeNetworkMonitor(NetworkConditions.wifi),
        )
        pipeline.builtInCoversFirstDownload = true
        val announcer = CaptionsStopAnnouncer()
        val said = mutableListOf<CaptionsStopAnnouncer.Event>()
        val heard: (PipelinePhase) -> Unit = { phase ->
            announcer.phaseChanged(phase, true, testScheduler.currentTime / 1000.0)?.let { said += it }
        }
        pipeline.onPhaseChange = heard
        pipeline.onPreparationProgress = heard

        val started = async { pipeline.start(chosen) }
        try {
            assertTrue(eventually { audio.isHoldingPrepare })
            delay(11.seconds)
            audio.holdPrepare = false
            audio.releasePrepare()
            assertTrue(eventually { pipeline.phase == PipelinePhase.Listening }, "captions did not start: ${pipeline.phase}")
            assertEquals(listOf(CaptionsStopAnnouncer.Event.Ready), said)
        } finally {
            gate.open()
        }
        started.await()
    }

    @Test
    fun `stopping the captions during the covered download stops the download too`() = runTest {
        val gate = PrepareGate()
        val model = downloadingModel(gate)
        val pipeline = pipeline(FakeNetworkMonitor(NetworkConditions.wifi), model, FakeEngine(TranscriptionEngineKind.AppleSpeech))

        val started = async { pipeline.start(chosen) }
        try {
            assertTrue(eventually { pipeline.phase == PipelinePhase.Listening && model.heldPrepares == 1 })
            pipeline.stop()
            assertTrue(eventually { model.downloadCancels == 1 }, "the model kept downloading after stop: ${model.downloadCancels} cancels")
        } finally {
            gate.open()
        }
        started.await()
    }

    @Test
    fun `cellular downloads turned off while the built-in recognition is being asked keep the download from starting`() = runTest {
        val gate = PrepareGate()
        val probeGate = PrepareGate()
        val model = downloadingModel(gate)
        val builtIn = FakeEngine(TranscriptionEngineKind.AppleSpeech).apply { prepareGate = probeGate }
        val pipeline = pipeline(FakeNetworkMonitor(NetworkConditions.cellular), model, builtIn)

        val started = async { pipeline.start(chosen.apply { allowCellularModelDownload = true }) }
        try {
            assertTrue(eventually { builtIn.heldPrepares == 1 }, "the built-in recognition was never asked")
            pipeline.setAllowCellularModelDownload(false)
            probeGate.open()
            assertTrue(eventually { pipeline.phase == PipelinePhase.Listening }, "captions did not start: ${pipeline.phase}")
            delay(2.seconds)
            assertEquals(0, model.prepareCount, "the model started downloading on cellular after it was turned off")
        } finally {
            probeGate.open()
            gate.open()
        }
        started.await()
    }
}
