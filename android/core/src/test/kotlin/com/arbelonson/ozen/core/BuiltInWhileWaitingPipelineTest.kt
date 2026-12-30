package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

class BuiltInWhileWaitingPipelineTest {
    private class Built {
        val settings = ArrayList<AppSettings>()
    }

    private fun TestScope.pipeline(
        network: FakeNetworkMonitor,
        model: FakeEngine,
        builtIn: FakeEngine,
        built: Built = Built(),
        soundDetector: FakeSoundDetector? = null,
        storage: FakeStorage? = null,
        scope: CoroutineScope = backgroundScope,
    ): CaptionPipeline {
        val pipeline = captionPipeline(
            audio = FakeAudioCapturer(),
            engineFactory = { settings ->
                built.settings += settings.copy()
                if (settings.engine == TranscriptionEngineKind.AppleSpeech) builtIn else model
            },
            soundDetector = soundDetector,
            recovery = AutoRecoveryPolicy.disabled(),
            network = network,
            scope = scope,
            availableStorageBytes = storage?.let { { it.available() } },
        )
        pipeline.networkFirstReportWaitSeconds = 0.3
        pipeline.handOverCheckSeconds = 0.02
        pipeline.switchBackBreathWaitSeconds = 0.3
        return pipeline
    }

    private fun waitingModel() = FakeEngine(TranscriptionEngineKind.WhisperKit).apply {
        pendingDownload = 626
        duringPrepare = { pendingDownload = null }
    }

    private fun builtInEngine() = FakeEngine(TranscriptionEngineKind.AppleSpeech)

    private val chosen: AppSettings
        get() = AppSettings.default.apply {
            engine = TranscriptionEngineKind.WhisperKit
            allowServerFallbackForAppleSpeech = true
        }

    private fun TestScope.line(id: UUID, text: String, final: Boolean) =
        TranscriptToken(utteranceID = id, text = text, isFinal = final, timestamp = virtualNow())

    private suspend fun onBuiltIn(pipeline: CaptionPipeline) {
        pipeline.start(chosen)
        assertEquals(EngineUnavailability.Kind.WaitingForWiFi, pipeline.phase.failure?.engineUnavailability?.kind)
        pipeline.captionWithBuiltInWhileWaiting(chosen)
        assertEquals(PipelinePhase.Listening, pipeline.phase)
        assertEquals(TranscriptionEngineKind.AppleSpeech, pipeline.activeEngineKind)
    }

    @Test
    fun `on cellular, captions start now on the built-in recognition, on the phone only, and nothing downloads`() = runTest {
        val model = waitingModel()
        val built = Built()
        val pipeline = pipeline(FakeNetworkMonitor(NetworkConditions.cellular), model, builtInEngine(), built)
        onBuiltIn(pipeline)

        assertTrue(pipeline.isCoveringForCloud)
        assertEquals(EngineUnavailability.Kind.WaitingForWiFi, pipeline.coverReason)
        val builtInSettings = built.settings.filter { it.engine == TranscriptionEngineKind.AppleSpeech }
        assertTrue(builtInSettings.isNotEmpty())
        assertTrue(builtInSettings.none { it.allowServerFallbackForAppleSpeech }, "the built-in was allowed to send audio to a server")
        assertEquals(0, model.prepareCount)
        assertFalse(pipeline.waitingModelGettingReady)
    }

    @Test
    fun `a built-in recognition that can't run here leaves captions waiting for Wi-Fi, still listening for sounds`() = runTest {
        val builtIn = FakeEngine(
            TranscriptionEngineKind.AppleSpeech,
            availability = EngineAvailability.Unavailable(EngineUnavailability(EngineUnavailability.Kind.LanguageNotSupportedOnDevice, "no on-device Hebrew")),
        )
        val pipeline = pipeline(FakeNetworkMonitor(NetworkConditions.cellular), waitingModel(), builtIn, soundDetector = FakeSoundDetector())
        pipeline.start(chosen)
        assertTrue(eventually { pipeline.isListeningForSoundsOnly })

        pipeline.captionWithBuiltInWhileWaiting(chosen)
        assertEquals(EngineUnavailability.Kind.WaitingForWiFi, pipeline.phase.failure?.engineUnavailability?.kind)
        assertFalse(pipeline.isCoveringForCloud)
        assertEquals(TranscriptionEngineKind.WhisperKit, pipeline.activeSettings?.engine)
        assertTrue(pipeline.isListeningForSoundsOnly)
    }

    @Test
    fun `a built-in recognition that refuses when tried again gives way to the waiting model, not a failure about it`() = runTest {
        val builtIn = builtInEngine()
        val pipeline = pipeline(FakeNetworkMonitor(NetworkConditions.cellular), waitingModel(), builtIn)
        onBuiltIn(pipeline)
        builtIn.availability = EngineAvailability.Unavailable(EngineUnavailability(EngineUnavailability.Kind.LanguageNotSupportedOnDevice, "refused Ozen's audio"))
        builtIn.endStream(IllegalStateException("the built-in recognition stopped with error 13"))
        assertTrue(eventually { pipeline.phase.failure?.kind == PipelineFailure.Kind.TranscriptionStopped })

        pipeline.retryAfterTap()
        assertEquals(EngineUnavailability.Kind.WaitingForWiFi, pipeline.phase.failure?.engineUnavailability?.kind)
        assertFalse(pipeline.isCoveringForCloud)
        assertEquals(TranscriptionEngineKind.WhisperKit, pipeline.activeSettings?.engine)
    }

    @Test
    fun `a built-in recognition whose language left the phone during a pause gives way to the waiting model on resume`() = runTest {
        val builtIn = builtInEngine()
        val pipeline = pipeline(FakeNetworkMonitor(NetworkConditions.cellular), waitingModel(), builtIn)
        onBuiltIn(pipeline)
        pipeline.pause()
        builtIn.availability = EngineAvailability.Unavailable(EngineUnavailability(EngineUnavailability.Kind.LanguageNotSupportedOnDevice, "no on-device Hebrew"))

        pipeline.resume()
        assertEquals(EngineUnavailability.Kind.WaitingForWiFi, pipeline.phase.failure?.engineUnavailability?.kind)
        assertFalse(pipeline.isCoveringForCloud)
        assertEquals(TranscriptionEngineKind.WhisperKit, pipeline.activeSettings?.engine)
    }

    @Test
    fun `once Wi-Fi is back the model gets ready behind the built-in, then captions switch to it by themselves`() = runTest {
        val network = FakeNetworkMonitor(NetworkConditions.cellular)
        val model = waitingModel()
        val builtIn = builtInEngine()
        val gate = PrepareGate()
        model.prepareGate = gate
        val built = Built()
        val pipeline = pipeline(network, model, builtIn, built)
        onBuiltIn(pipeline)
        builtIn.emit(line(UUID.randomUUID(), "said before the model came", final = true))
        assertTrue(eventually { pipeline.segments.size == 1 })

        network.change(NetworkConditions.wifi)
        assertTrue(eventually { model.heldPrepares == 1 })
        assertTrue(pipeline.waitingModelGettingReady)
        assertEquals(PipelinePhase.Listening, pipeline.phase)
        assertEquals(TranscriptionEngineKind.AppleSpeech, pipeline.activeEngineKind)
        assertEquals(listOf(false), model.cellularAllowedSeen)
        val modelsMade = built.settings.count { it.engine == TranscriptionEngineKind.WhisperKit }
        val releases = model.releaseCount

        gate.open()
        assertTrue(eventually { pipeline.activeEngineKind == TranscriptionEngineKind.WhisperKit && pipeline.phase == PipelinePhase.Listening })
        assertFalse(pipeline.isCoveringForCloud)
        assertEquals(1, pipeline.builtInHandOvers)
        assertFalse(pipeline.waitingModelGettingReady)
        assertEquals(listOf("said before the model came"), pipeline.segments.map { it.text })
        assertEquals(modelsMade, built.settings.count { it.engine == TranscriptionEngineKind.WhisperKit }, "the model was made again to take over")
        assertEquals(releases, model.releaseCount, "the ready model was let go on its way to taking over")
    }

    @Test
    fun `the switch waits for the line being said to finish`() = runTest {
        val network = FakeNetworkMonitor(NetworkConditions.cellular)
        val model = waitingModel()
        val builtIn = builtInEngine()
        val pipeline = pipeline(network, model, builtIn)
        onBuiltIn(pipeline)
        val id = UUID.randomUUID()
        builtIn.emit(line(id, "still talking", final = false))
        assertTrue(eventually { pipeline.segments.size == 1 })

        network.change(NetworkConditions.wifi)
        assertTrue(eventually { model.prepareCount >= 1 && !pipeline.waitingModelGettingReady })
        delay(400.milliseconds)
        assertEquals(TranscriptionEngineKind.AppleSpeech, pipeline.activeEngineKind, "switched in the middle of a line")

        builtIn.emit(line(id, "still talking, and done", final = true))
        assertTrue(eventually { pipeline.activeEngineKind == TranscriptionEngineKind.WhisperKit && pipeline.phase == PipelinePhase.Listening })
        assertEquals(1, pipeline.builtInHandOvers)
    }

    @Test
    fun `a model that fails to get ready leaves the built-in captioning, and is tried again when the connection changes`() = runTest {
        val network = FakeNetworkMonitor(NetworkConditions.cellular)
        val model = waitingModel()
        model.duringPrepare = null
        model.availability = EngineAvailability.Unavailable(EngineUnavailability(EngineUnavailability.Kind.ModelDownloadFailed, "cut off"))
        val pipeline = pipeline(network, model, builtInEngine())
        pipeline.waitingModelRetrySeconds = 600.0
        onBuiltIn(pipeline)

        network.change(NetworkConditions.wifi)
        assertTrue(eventually { model.prepareCount == 1 && !pipeline.waitingModelGettingReady })
        assertEquals(PipelinePhase.Listening, pipeline.phase)
        assertEquals(TranscriptionEngineKind.AppleSpeech, pipeline.activeEngineKind)
        assertTrue(pipeline.isCoveringForCloud)

        model.availability = EngineAvailability.Available
        model.duringPrepare = { model.pendingDownload = null }
        network.change(NetworkConditions.cellular)
        network.change(NetworkConditions.wifi)
        assertTrue(eventually { pipeline.activeEngineKind == TranscriptionEngineKind.WhisperKit && pipeline.phase == PipelinePhase.Listening })
        assertEquals(1, pipeline.builtInHandOvers)
    }

    @Test
    fun aBackgroundLoadThatThrowsWhilePausedCanRetryWhenWiFiReturns() = runTest {
        val network = FakeNetworkMonitor(NetworkConditions.cellular)
        val model = waitingModel()
        model.duringPrepare = {
            if (model.prepareCount == 1) throw OutOfMemoryError("the model did not fit")
            model.pendingDownload = null
        }
        lateinit var captions: CaptionPipeline
        val guarded = errorGuardedScope(StandardTestDispatcher(testScheduler)) { captions.unexpectedError(it) }
        captions = pipeline(network, model, builtInEngine(), scope = guarded)
        try {
            onBuiltIn(captions)
            captions.pause()
            network.change(NetworkConditions.wifi)
            testScheduler.runCurrent()
            assertEquals(1, model.prepareCount)
            assertFalse(captions.waitingModelGettingReady)
            assertEquals(PipelinePhase.Paused, captions.phase)
            assertTrue(captions.isCoveringForCloud)

            network.change(NetworkConditions.cellular)
            network.change(NetworkConditions.wifi)
            testScheduler.runCurrent()
            assertEquals(2, model.prepareCount)
            assertFalse(captions.waitingModelGettingReady)
            assertEquals(PipelinePhase.Paused, captions.phase)

            captions.resume(chosen)
            assertEquals(PipelinePhase.Listening, captions.phase)
            assertEquals(chosen.engine, captions.activeEngineKind)
            assertFalse(captions.isCoveringForCloud)
        } finally {
            captions.stop()
            guarded.cancel()
        }
    }

    @Test
    fun `a model that fails to get ready on Wi-Fi is tried again after a while without a change of connection`() = runTest {
        val network = FakeNetworkMonitor(NetworkConditions.cellular)
        val model = waitingModel()
        model.duringPrepare = null
        model.availability = EngineAvailability.Unavailable(EngineUnavailability(EngineUnavailability.Kind.ModelDownloadFailed, "server hiccup"))
        val pipeline = pipeline(network, model, builtInEngine())
        pipeline.waitingModelRetrySeconds = 0.2
        onBuiltIn(pipeline)

        network.change(NetworkConditions.wifi)
        assertTrue(eventually { model.prepareCount == 1 && !pipeline.waitingModelGettingReady })
        assertEquals(TranscriptionEngineKind.AppleSpeech, pipeline.activeEngineKind)

        model.availability = EngineAvailability.Available
        model.duringPrepare = { model.pendingDownload = null }
        assertTrue(eventually { pipeline.activeEngineKind == TranscriptionEngineKind.WhisperKit && pipeline.phase == PipelinePhase.Listening })
        assertTrue(model.prepareCount >= 2)
    }

    @Test
    fun `a phone too full for the model keeps the built-in captioning and starts no download, and a return to the app with room gets it ready`() = runTest {
        val network = FakeNetworkMonitor(NetworkConditions.cellular)
        val model = waitingModel()
        val storage = FakeStorage(300)
        val pipeline = pipeline(network, model, builtInEngine(), storage = storage)
        pipeline.waitingModelRetrySeconds = 0.1
        onBuiltIn(pipeline)

        network.change(NetworkConditions.wifi)
        assertTrue(eventually { model.pendingDownloadChecks >= 2 && !pipeline.waitingModelGettingReady })
        delay(400.milliseconds)
        assertEquals(0, model.prepareCount)
        assertEquals(TranscriptionEngineKind.AppleSpeech, pipeline.activeEngineKind)
        assertEquals(PipelinePhase.Listening, pipeline.phase)

        storage.set(20_000)
        pipeline.appDidBecomeActive()
        assertTrue(eventually { pipeline.activeEngineKind == TranscriptionEngineKind.WhisperKit && pipeline.phase == PipelinePhase.Listening })
        assertEquals(1, pipeline.builtInHandOvers)
    }

    @Test
    fun `stopping captions ends the built-in, and Wi-Fi afterwards gets nothing ready`() = runTest {
        val network = FakeNetworkMonitor(NetworkConditions.cellular)
        val model = waitingModel()
        val pipeline = pipeline(network, model, builtInEngine())
        onBuiltIn(pipeline)

        pipeline.stop()
        network.change(NetworkConditions.wifi)
        delay(200.milliseconds)
        assertEquals(0, model.prepareCount)
        assertEquals(PipelinePhase.Idle, pipeline.phase)
    }

    @Test
    fun `stopping while the model gets ready stops its download and lets it go`() = runTest {
        val network = FakeNetworkMonitor(NetworkConditions.cellular)
        val model = waitingModel()
        val gate = PrepareGate()
        model.prepareGate = gate
        val pipeline = pipeline(network, model, builtInEngine())
        onBuiltIn(pipeline)
        network.change(NetworkConditions.wifi)
        assertTrue(eventually { model.heldPrepares == 1 })
        val releases = model.releaseCount

        pipeline.stop()
        assertTrue(eventually { model.downloadCancels == 1 })
        gate.open()
        assertTrue(eventually { model.releaseCount == releases + 1 })
        delay(200.milliseconds)
        assertEquals(releases + 1, model.releaseCount, "let go twice")
        assertFalse(pipeline.waitingModelGettingReady)
        assertEquals(PipelinePhase.Idle, pipeline.phase)
    }

    @Test
    fun `turning cellular downloads off while the model downloads behind the built-in reaches that download`() = runTest {
        val network = FakeNetworkMonitor(NetworkConditions.cellular)
        val model = waitingModel()
        val gate = PrepareGate()
        model.prepareGate = gate
        val pipeline = pipeline(network, model, builtInEngine())
        onBuiltIn(pipeline)

        pipeline.setAllowCellularModelDownload(true)
        assertTrue(eventually { model.heldPrepares == 1 })
        assertEquals(listOf(true), model.cellularAllowedSeen)

        pipeline.setAllowCellularModelDownload(false)
        assertEquals(listOf(true, false), model.cellularAllowedSeen, "the download kept its permission for cellular")
        gate.open()
    }

    private class LoadingEngine(val inner: FakeEngine) : TranscriptionEngine by inner {
        override suspend fun cancelDownload() {}
    }

    @Test
    fun `a model loading behind the built-in recognition counts as loading, then as loaded`() = runTest {
        val network = FakeNetworkMonitor(NetworkConditions.cellular)
        val model = waitingModel()
        val gate = PrepareGate()
        model.prepareGate = gate
        val pipeline = pipeline(network, model, builtInEngine())
        onBuiltIn(pipeline)
        var told = 0
        var countedWhenTold = -1
        pipeline.onWaitingModelLoading = {
            told += 1
            countedWhenTold = pipeline.loadingModelCount
        }
        network.change(NetworkConditions.wifi)
        assertTrue(eventually { model.heldPrepares == 1 })
        assertEquals(1, told, "the clean-up was not told a model began to load")
        assertEquals(1, countedWhenTold, "the model did not count as loading when the clean-up was told")
        assertEquals(1, pipeline.loadingModelCount)
        gate.open()
        assertTrue(eventually { pipeline.loadedModelCount == 1 })
        assertEquals(0, pipeline.loadingModelCount)
    }

    @Test
    fun `a model that finishes loading while a recording is transcribed is let go, then loaded again after it`() = runTest {
        val network = FakeNetworkMonitor(NetworkConditions.cellular)
        val model = waitingModel()
        val gate = PrepareGate()
        model.prepareGate = gate
        val loading = LoadingEngine(model)
        val builtIn = builtInEngine()
        val pipeline = captionPipeline(
            audio = FakeAudioCapturer(),
            engineFactory = { settings -> if (settings.engine == TranscriptionEngineKind.AppleSpeech) builtIn else loading },
            recovery = AutoRecoveryPolicy.disabled(),
            network = network,
        )
        pipeline.networkFirstReportWaitSeconds = 0.3
        pipeline.handOverCheckSeconds = 0.02
        onBuiltIn(pipeline)
        pipeline.pause()
        network.change(NetworkConditions.wifi)
        assertTrue(eventually { model.heldPrepares == 1 })

        pipeline.beginRecordingTranscription()
        val waiting = async { pipeline.waitOutAbandonedLoad() }
        gate.open()
        waiting.await()
        assertEquals(0, pipeline.loadedModelCount, "the captions' model stayed loaded beside the recording's")
        assertFalse(model.holdsModel)

        pipeline.endRecordingTranscription()
        assertTrue(eventually { model.prepareCount == 2 && model.holdsModel })
        pipeline.resume(chosen)
        assertEquals(TranscriptionEngineKind.WhisperKit, pipeline.activeEngineKind)
    }

    @Test
    fun `a pause and resume keep the built-in while the model is not ready`() = runTest {
        val pipeline = pipeline(FakeNetworkMonitor(NetworkConditions.cellular), waitingModel(), builtInEngine())
        onBuiltIn(pipeline)

        pipeline.pause()
        pipeline.resume(chosen)
        assertEquals(PipelinePhase.Listening, pipeline.phase)
        assertEquals(TranscriptionEngineKind.AppleSpeech, pipeline.activeEngineKind)
        assertTrue(pipeline.isCoveringForCloud)
    }

    @Test
    fun `with the model ready while paused, a resume starts the model itself`() = runTest {
        val network = FakeNetworkMonitor(NetworkConditions.cellular)
        val model = waitingModel()
        val built = Built()
        val pipeline = pipeline(network, model, builtInEngine(), built)
        onBuiltIn(pipeline)

        pipeline.pause()
        network.change(NetworkConditions.wifi)
        assertTrue(eventually { model.prepareCount == 1 && !pipeline.waitingModelGettingReady })
        delay(100.milliseconds)
        assertEquals(PipelinePhase.Paused, pipeline.phase)
        val modelsMade = built.settings.count { it.engine == TranscriptionEngineKind.WhisperKit }
        val releases = model.releaseCount

        pipeline.resume(chosen)
        assertEquals(PipelinePhase.Listening, pipeline.phase)
        assertEquals(TranscriptionEngineKind.WhisperKit, pipeline.activeEngineKind)
        assertFalse(pipeline.isCoveringForCloud)
        assertEquals(modelsMade, built.settings.count { it.engine == TranscriptionEngineKind.WhisperKit }, "the ready model was made again")
        assertEquals(releases, model.releaseCount, "the ready model was let go")
    }

    @Test
    fun `starting the phone's model again while it gets ready behind the built-in keeps the built-in captioning, and never prepares the model twice at once`() = runTest {
        val network = FakeNetworkMonitor(NetworkConditions.cellular)
        val model = waitingModel()
        val gate = PrepareGate()
        model.prepareGate = gate
        val pipeline = pipeline(network, model, builtInEngine())
        onBuiltIn(pipeline)
        network.change(NetworkConditions.wifi)
        assertTrue(eventually { model.heldPrepares == 1 })

        val restarting = async { pipeline.restart(chosen) }
        assertTrue(eventually { pipeline.stats.engineRestarts == 1 })
        delay(150.milliseconds)
        assertEquals(1, model.heldPrepares, "the same model was prepared twice at once")
        assertEquals(1, model.prepareCount, "the model was prepared again while it was getting ready")
        val captioning = eventually(3.seconds) { pipeline.phase == PipelinePhase.Listening && pipeline.activeEngineKind == TranscriptionEngineKind.AppleSpeech }
        assertTrue(captioning, "captions went off until the model is ready: ${pipeline.phase}")
        assertTrue(pipeline.isCoveringForCloud && pipeline.waitingModelGettingReady)

        gate.open()
        restarting.await()
        assertTrue(eventually { pipeline.activeEngineKind == TranscriptionEngineKind.WhisperKit && pipeline.phase == PipelinePhase.Listening })
    }

    @Test
    fun `a critical memory warning lets go of a ready model that waits for the line to finish`() = runTest {
        val network = FakeNetworkMonitor(NetworkConditions.cellular)
        val model = waitingModel()
        val builtIn = builtInEngine()
        val pipeline = pipeline(network, model, builtIn)
        onBuiltIn(pipeline)
        builtIn.emit(line(UUID.randomUUID(), "still talking", final = false))
        assertTrue(eventually { pipeline.segments.size == 1 })
        network.change(NetworkConditions.wifi)
        assertTrue(eventually { model.prepareCount >= 1 && !pipeline.waitingModelGettingReady })
        delay(200.milliseconds)
        assertEquals(TranscriptionEngineKind.AppleSpeech, pipeline.activeEngineKind)
        val releases = model.releaseCount

        pipeline.handleMemoryWarning(severity = MemorySeverity.Critical)

        assertEquals(releases + 1, model.releaseCount, "the ready waiting model stayed loaded")
        assertEquals(PipelinePhase.Listening, pipeline.phase)
        assertEquals(TranscriptionEngineKind.AppleSpeech, pipeline.activeEngineKind)
    }

    @Test
    fun `after a critical memory warning let go of the waiting model, a connection change does not load it again at once`() = runTest {
        val network = FakeNetworkMonitor(NetworkConditions.cellular)
        val model = waitingModel()
        val builtIn = builtInEngine()
        val pipeline = pipeline(network, model, builtIn)
        assertEquals(120.0, pipeline.memoryReliefSeconds, "the default memory hold changed")
        pipeline.memoryReliefSeconds = 5.0
        onBuiltIn(pipeline)
        builtIn.emit(line(UUID.randomUUID(), "still talking", final = false))
        assertTrue(eventually { pipeline.segments.size == 1 })
        network.change(NetworkConditions.wifi)
        assertTrue(eventually { model.prepareCount >= 1 && !pipeline.waitingModelGettingReady })
        delay(200.milliseconds)
        val prepares = model.prepareCount

        pipeline.handleMemoryWarning(severity = MemorySeverity.Critical)
        network.change(NetworkConditions.cellular)
        network.change(NetworkConditions.wifi)
        delay(1_000.milliseconds)

        assertEquals(prepares, model.prepareCount, "the model was loaded again while memory was still short")
        assertEquals(TranscriptionEngineKind.AppleSpeech, pipeline.activeEngineKind)

        delay(6_000.milliseconds)
        assertTrue(eventually { model.prepareCount > prepares }, "the model never came back after the memory pressure passed")
    }

    @Test
    fun `the model comes back when the memory hold ends even if the connection never changes again`() = runTest {
        val network = FakeNetworkMonitor(NetworkConditions.cellular)
        val model = waitingModel()
        val builtIn = builtInEngine()
        val pipeline = pipeline(network, model, builtIn)
        pipeline.memoryReliefSeconds = 5.0
        onBuiltIn(pipeline)
        builtIn.emit(line(UUID.randomUUID(), "still talking", final = false))
        assertTrue(eventually { pipeline.segments.size == 1 })
        network.change(NetworkConditions.wifi)
        assertTrue(eventually { model.prepareCount >= 1 && !pipeline.waitingModelGettingReady })
        delay(200.milliseconds)
        val prepares = model.prepareCount

        pipeline.handleMemoryWarning(severity = MemorySeverity.Critical)
        delay(1_000.milliseconds)
        assertEquals(prepares, model.prepareCount, "the model was loaded again while memory was still short")

        delay(6_000.milliseconds)
        assertTrue(eventually { model.prepareCount > prepares }, "the hold ended and nothing brought the model back")
    }

    @Test
    fun `a critical memory warning keeps the model that took over`() = runTest {
        val network = FakeNetworkMonitor(NetworkConditions.cellular)
        val model = waitingModel()
        val pipeline = pipeline(network, model, builtInEngine())
        onBuiltIn(pipeline)
        network.change(NetworkConditions.wifi)
        assertTrue(eventually { pipeline.activeEngineKind == TranscriptionEngineKind.WhisperKit && pipeline.phase == PipelinePhase.Listening })
        val releases = model.releaseCount

        pipeline.handleMemoryWarning(severity = MemorySeverity.Critical)

        assertEquals(releases, model.releaseCount, "the model in use was let go")
        assertEquals(PipelinePhase.Listening, pipeline.phase)
    }
}
