package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

class FirstCaptionCoverLiveSettingsTest {
    private val chosen: AppSettings
        get() = AppSettings.default.apply {
            engine = TranscriptionEngineKind.WhisperKit
            allowCellularModelDownload = true
            soundAlerts = SoundAlertPreferences(isEnabled = false)
        }

    private fun TestScope.pipeline(model: FakeEngine, builtIn: FakeEngine): CaptionPipeline {
        val pipeline = captionPipeline(
            audio = FakeAudioCapturer(),
            engineFactory = { settings -> if (settings.engine == TranscriptionEngineKind.AppleSpeech) builtIn else model },
            recovery = AutoRecoveryPolicy.disabled(),
            network = FakeNetworkMonitor(NetworkConditions.cellular),
        )
        pipeline.networkFirstReportWaitSeconds = 0.3
        pipeline.handOverCheckSeconds = 0.02
        pipeline.switchBackBreathWaitSeconds = 0.3
        pipeline.builtInCoversFirstDownload = true
        return pipeline
    }

    private fun downloadingModel(gate: PrepareGate) = FakeEngine(TranscriptionEngineKind.WhisperKit).apply {
        pendingDownload = 626
        duringPrepare = { pendingDownload = null }
        prepareGate = gate
    }

    private fun waitsForWiFi(pipeline: CaptionPipeline) =
        pipeline.phase.failure?.engineUnavailability?.kind == EngineUnavailability.Kind.WaitingForWiFi

    @Test
    fun `cellular downloads turned off while an unavailable built-in recognition is asked keep the download from starting`() = runTest {
        val probeGate = PrepareGate()
        val model = downloadingModel(PrepareGate())
        val builtIn = FakeEngine(
            TranscriptionEngineKind.AppleSpeech,
            availability = EngineAvailability.Unavailable(EngineUnavailability(EngineUnavailability.Kind.LanguageNotSupportedOnDevice, "no on-device Hebrew")),
        ).apply { prepareGate = probeGate }
        val pipeline = pipeline(model, builtIn)

        val started = async { pipeline.start(chosen) }
        try {
            assertTrue(eventually { builtIn.heldPrepares == 1 }, "the built-in recognition was never asked")
            pipeline.setAllowCellularModelDownload(false)
            probeGate.open()
            started.await()
            assertTrue(waitsForWiFi(pipeline), "captions did not wait for Wi-Fi: ${pipeline.phase}")
            assertEquals(0, model.prepareCount, "the model started downloading on cellular after it was turned off")
        } finally {
            probeGate.open()
        }
    }

    @Test
    fun `sound alerts turned on while the built-in recognition is asked are on when the cover starts`() = runTest {
        val probeGate = PrepareGate()
        val gate = PrepareGate()
        val builtIn = FakeEngine(TranscriptionEngineKind.AppleSpeech).apply { prepareGate = probeGate }
        val pipeline = pipeline(downloadingModel(gate), builtIn)

        val started = async { pipeline.start(chosen) }
        try {
            assertTrue(eventually { builtIn.heldPrepares == 1 }, "the built-in recognition was never asked")
            pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = true, minimumImportance = SoundEvent.Importance.High))
            probeGate.open()
            assertTrue(eventually { pipeline.isCoveringForCloud && pipeline.phase == PipelinePhase.Listening }, "no cover: ${pipeline.phase}")
            val active = pipeline.activeSettings
            assertTrue(active?.soundAlerts?.isEnabled == true, "the cover started with the sound alerts as they were")
            assertEquals(SoundEvent.Importance.High, active?.soundAlerts?.minimumImportance)
            assertEquals(TranscriptionEngineKind.AppleSpeech, active?.engine)
            assertFalse(active?.allowServerFallbackForAppleSpeech == true)
        } finally {
            probeGate.open()
            gate.open()
        }
        started.await()
    }

    @Test
    fun `stopping while the covered model's room is checked keeps its download from starting`() = runTest {
        val model = downloadingModel(PrepareGate()).apply {
            ignoresCancellation = true
            checksBeforePendingGate = 1
        }
        val checkGate = PrepareGate()
        model.pendingCheckGate = checkGate
        val pipeline = pipeline(model, FakeEngine(TranscriptionEngineKind.AppleSpeech))

        val started = async { pipeline.start(chosen) }
        try {
            assertTrue(eventually { model.heldChecks == 1 }, "the covered model never reached its room check")
            pipeline.stop()
            checkGate.open()
            started.await()
            delay(1.seconds)
            assertEquals(0, model.prepareCount, "the model's download started after Stop")
        } finally {
            checkGate.open()
        }
    }

    @Test
    fun `cellular downloads turned off while the covered model's room is checked are not written back`() = runTest {
        val model = downloadingModel(PrepareGate()).apply {
            ignoresCancellation = true
            checksBeforePendingGate = 1
        }
        val checkGate = PrepareGate()
        model.pendingCheckGate = checkGate
        val pipeline = pipeline(model, FakeEngine(TranscriptionEngineKind.AppleSpeech))

        val started = async { pipeline.start(chosen) }
        try {
            assertTrue(eventually { model.heldChecks == 1 }, "the covered model never reached its room check")
            pipeline.setAllowCellularModelDownload(false)
            checkGate.open()
            started.await()
            delay(1.seconds)
            assertEquals(0, model.prepareCount, "the model started downloading on cellular after it was turned off: ${model.cellularAllowedSeen}")
            pipeline.stop()
        } finally {
            checkGate.open()
        }
    }
}
