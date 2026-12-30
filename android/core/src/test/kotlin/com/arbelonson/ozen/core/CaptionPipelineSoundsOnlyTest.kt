package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.yield

private fun chunk() = FloatArray(1_024) { 0.1f }

private fun FakeAudioCapturer.captures(): Int = calls.count { it == "startCapture" }

private class SlowSoundDetector(private val perChunk: Duration) : SoundEventDetecting {
    var chunksSeen = 0
        private set

    override fun observations(audio: Flow<FloatArray>): Flow<SoundObservation> = flow {
        audio.collect {
            chunksSeen += 1
            delay(perChunk)
        }
    }
}

private suspend fun CaptionPipeline.assertSoundsOnlyAlerts(audio: FakeAudioCapturer, detector: FakeSoundDetector) {
    assertTrue(isListeningForSoundsOnly)
    assertTrue(soundsOnlyChosen)
    assertTrue(stats.soundDetectionRunning)
    audio.push(chunk())
    assertTrue(eventually { detector.chunksSeen >= 1 })
    detector.push(SoundObservation("smoke_detector", 0.9, 100.0))
    assertTrue(eventually { soundAlerts.any { it.event.identifier == "smoke_detector" } })
}

class CaptionPipelineSoundsOnlyTest {
    @Test
    fun `from listening the model is let go and the microphone and classifier go on`() = runTest {
        val engine = FakeEngine()
        val detector = FakeSoundDetector()
        val (pipeline, audio, _) = makePipeline(engines = mapOf(TranscriptionEngineKind.WhisperKit to engine), soundDetector = detector)
        pipeline.start(AppSettings.default)
        assertEquals(1, pipeline.loadedModelCount)

        pipeline.listenForSoundsOnly()

        assertEquals(0, pipeline.loadedModelCount)
        assertFalse(engine.holdsModel)
        assertEquals(1, engine.releaseCount)
        assertEquals(PipelinePhase.Paused, pipeline.phase)
        pipeline.assertSoundsOnlyAlerts(audio, detector)
    }

    @Test
    fun `no engine object is left alive once only sounds are listened for`() = runTest {
        val built = BuiltEngines()
        val detector = FakeSoundDetector()
        val pipeline = captionPipeline(
            audio = FakeAudioCapturer(),
            engineFactory = { settings -> FakeEngine(kind = settings.engine).also(built::add) },
            soundDetector = detector,
            recovery = AutoRecoveryPolicy.disabled(),
        )
        pipeline.start(AppSettings.default)
        assertEquals(1, built.aliveCount)

        pipeline.listenForSoundsOnly()

        assertTrue(eventually(within = 3.seconds) { built.aliveCount == 0 })
    }

    @Test
    fun `from paused it listens for sounds alone and raises alerts`() = runTest {
        val detector = FakeSoundDetector()
        val audio = FakeAudioCapturer().apply { requiresPreparedSession = true }
        val (pipeline, _, _) = makePipeline(audio = audio, soundDetector = detector)
        pipeline.start(AppSettings.default)
        pipeline.pause()
        assertEquals(PipelinePhase.Paused, pipeline.phase)

        pipeline.listenForSoundsOnly()

        assertEquals(0, pipeline.loadedModelCount)
        assertEquals(PipelinePhase.Paused, pipeline.phase)
        pipeline.assertSoundsOnlyAlerts(audio, detector)
    }

    @Test
    fun `from idle, with no session ever opened, it opens one and listens for sounds alone`() = runTest {
        val detector = FakeSoundDetector()
        val audio = FakeAudioCapturer().apply { requiresPreparedSession = true }
        val (pipeline, _, _) = makePipeline(audio = audio, soundDetector = detector)

        pipeline.listenForSoundsOnly(AppSettings.default)

        assertEquals(PipelinePhase.Idle, pipeline.phase)
        assertTrue("prepareSession" in audio.calls)
        pipeline.assertSoundsOnlyAlerts(audio, detector)
    }

    @Test
    fun `the screen is told when sounds-only starts from idle, where the phase does not change`() = runTest {
        val (pipeline, _, _) = makePipeline(soundDetector = FakeSoundDetector())
        var told = 0
        pipeline.onPhaseChange = { told += 1 }

        pipeline.listenForSoundsOnly(AppSettings.default)

        assertTrue(told >= 1)
    }

    @Test
    fun `during a call nothing starts`() = runTest {
        val (pipeline, audio, _) = makePipeline(soundDetector = FakeSoundDetector())
        pipeline.systemInterruptionChanged(true)

        pipeline.listenForSoundsOnly(AppSettings.default)

        assertFalse(pipeline.soundsOnlyChosen)
        assertFalse(pipeline.isListeningForSoundsOnly)
        assertEquals(0, audio.captures())
    }

    @Test
    fun `sounds-only asked for during a call starts when the call ends`() = runTest {
        val (pipeline, _, _) = makePipeline(soundDetector = FakeSoundDetector())
        pipeline.start(AppSettings.default)
        pipeline.systemInterruptionChanged(true)
        pipeline.listenForSoundsOnly()
        assertFalse(pipeline.isListeningForSoundsOnly)

        pipeline.systemInterruptionChanged(false)

        assertTrue(eventually { pipeline.isListeningForSoundsOnly })
    }

    @Test
    fun `sound alerts turned off during the call leave nothing to start when it ends`() = runTest {
        val (pipeline, _, _) = makePipeline(soundDetector = FakeSoundDetector())
        pipeline.start(AppSettings.default)
        pipeline.systemInterruptionChanged(true)
        pipeline.listenForSoundsOnly()
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = false))

        pipeline.systemInterruptionChanged(false)

        assertFalse(eventually(500.milliseconds) { pipeline.isListeningForSoundsOnly })
        assertFalse(pipeline.soundsOnlyChosen)
    }

    @Test
    fun `notification Stop during a call keeps sounds off until a fresh tap`() = runTest {
        val (pipeline, audio, _) = makePipeline(soundDetector = FakeSoundDetector())
        pipeline.systemInterruptionChanged(true)
        pipeline.listenForSoundsOnly(AppSettings.default)
        assertTrue(pipeline.soundsOnlyWaitsForCall)

        pipeline.stopFromNotification()
        pipeline.systemInterruptionChanged(false)
        testScheduler.runCurrent()

        assertEquals(0, audio.captures())
        assertFalse(pipeline.soundsOnlyChosen)
        pipeline.listenForSoundsOnly(AppSettings.default)
        assertEquals(1, audio.captures())
        assertTrue(pipeline.isListeningForSoundsOnly)
    }

    @Test
    fun `notification Stop cancels a queued switch to sounds only as the call ends`() = runTest {
        val (pipeline, audio, _) = makePipeline(soundDetector = FakeSoundDetector())
        pipeline.start(AppSettings.default)
        pipeline.systemInterruptionChanged(true)
        pipeline.listenForSoundsOnly()
        assertTrue(pipeline.soundsOnlyWaitsForCall)

        pipeline.systemInterruptionChanged(false)
        pipeline.stopFromNotification()
        testScheduler.runCurrent()

        assertEquals(1, audio.captures())
        assertEquals(PipelinePhase.Paused, pipeline.phase)
        assertFalse(pipeline.soundsOnlyChosen)
    }

    @Test
    fun `captions stopped during the call leave nothing to start when it ends`() = runTest {
        val (pipeline, _, _) = makePipeline(soundDetector = FakeSoundDetector())
        pipeline.start(AppSettings.default)
        pipeline.systemInterruptionChanged(true)
        pipeline.listenForSoundsOnly()
        pipeline.stop()

        pipeline.systemInterruptionChanged(false)

        assertFalse(eventually(500.milliseconds) { pipeline.isListeningForSoundsOnly })
    }

    @Test
    fun `a Stop pressed just as the call ends keeps sound alerts off, when they were asked for during the call`() = runTest {
        val (pipeline, _, _) = makePipeline(soundDetector = FakeSoundDetector())
        pipeline.start(AppSettings.default)
        pipeline.systemInterruptionChanged(true)
        pipeline.listenForSoundsOnly()
        pipeline.systemInterruptionChanged(false)
        pipeline.stop()

        assertFalse(eventually(500.milliseconds) { pipeline.isListeningForSoundsOnly })
        assertFalse(pipeline.soundsOnlyChosen)
    }

    @Test
    fun `a Stop pressed just as the call ends keeps sound alerts off, when the call had paused them`() = runTest {
        val (pipeline, _, _) = makePipeline(soundDetector = FakeSoundDetector())
        pipeline.start(AppSettings.default)
        pipeline.listenForSoundsOnly()
        pipeline.systemInterruptionChanged(true)
        pipeline.systemInterruptionChanged(false)
        pipeline.stop()

        assertFalse(eventually(500.milliseconds) { pipeline.isListeningForSoundsOnly })
        assertFalse(pipeline.soundsOnlyChosen)
    }

    @Test
    fun `a call that ends while captions wait for a model to load does not stop those captions`() = runTest {
        val slow = FakeEngine()
        val gate = PrepareGate()
        slow.prepareGate = gate
        val (pipeline, _, _) = makePipeline(
            engines = mapOf(TranscriptionEngineKind.WhisperKit to slow),
            soundDetector = FakeSoundDetector(),
        )
        val first = launch { pipeline.start(AppSettings.default) }
        while (slow.prepareCount == 0) yield()
        pipeline.stop()
        pipeline.systemInterruptionChanged(true)
        pipeline.listenForSoundsOnly()
        val second = launch { pipeline.start(AppSettings.default) }
        repeat(50) { yield() }
        pipeline.systemInterruptionChanged(false)
        repeat(50) { yield() }

        gate.open()
        first.join()
        second.join()
        assertEquals(PipelinePhase.Listening, pipeline.phase)
        assertFalse(pipeline.isListeningForSoundsOnly)
    }

    @Test
    fun `a call pauses sounds-only and its end brings it back by itself`() = runTest {
        val detector = FakeSoundDetector()
        val (pipeline, audio, _) = makePipeline(soundDetector = detector)
        pipeline.start(AppSettings.default)
        pipeline.listenForSoundsOnly()
        assertTrue(pipeline.isListeningForSoundsOnly)

        pipeline.systemInterruptionChanged(true)
        assertFalse(pipeline.isListeningForSoundsOnly)
        assertTrue(pipeline.soundsOnlyChosen)
        assertEquals(PipelinePhase.Paused, pipeline.phase)

        pipeline.systemInterruptionChanged(false)
        assertTrue(eventually { pipeline.isListeningForSoundsOnly })
        assertEquals(0, pipeline.loadedModelCount)
        pipeline.assertSoundsOnlyAlerts(audio, detector)
    }

    @Test
    fun `captions started afterwards stop the sounds first and clear the choice`() = runTest {
        val detector = FakeSoundDetector()
        val (pipeline, audio, _) = makePipeline(soundDetector = detector)
        pipeline.start(AppSettings.default)
        pipeline.listenForSoundsOnly()
        assertTrue(pipeline.isListeningForSoundsOnly)

        pipeline.resume()

        assertFalse(pipeline.isListeningForSoundsOnly)
        assertFalse(pipeline.soundsOnlyChosen)
        assertEquals(PipelinePhase.Listening, pipeline.phase)
        assertEquals(1, pipeline.loadedModelCount)
        assertTrue(audio.calls.lastIndexOf("stopCapture") < audio.calls.lastIndexOf("startCapture"))
    }

    @Test
    fun `stopping by hand ends the sounds too`() = runTest {
        val (pipeline, _, _) = makePipeline(soundDetector = FakeSoundDetector())
        pipeline.listenForSoundsOnly(AppSettings.default)
        assertTrue(pipeline.isListeningForSoundsOnly)

        pipeline.stop()

        assertFalse(pipeline.isListeningForSoundsOnly)
        assertFalse(pipeline.soundsOnlyChosen)
        assertFalse(pipeline.stats.soundDetectionRunning)
        assertEquals(PipelinePhase.Idle, pipeline.phase)
    }

    @Test
    fun `the notification's stop ends sounds-only`() = runTest {
        val (pipeline, _, _) = makePipeline(soundDetector = FakeSoundDetector())
        pipeline.start(AppSettings.default)
        pipeline.listenForSoundsOnly()

        pipeline.stopFromNotification()

        assertFalse(pipeline.isListeningForSoundsOnly)
        assertFalse(pipeline.soundsOnlyChosen)
        assertEquals(PipelinePhase.Idle, pipeline.phase)
    }

    @Test
    fun `a memory warning in sounds-only frees nothing more and does not stop the sounds`() = runTest {
        val (pipeline, _, _) = makePipeline(soundDetector = FakeSoundDetector())
        pipeline.start(AppSettings.default)
        pipeline.listenForSoundsOnly()

        pipeline.handleMemoryWarning(200_000_000)

        assertTrue(pipeline.isListeningForSoundsOnly)
        assertTrue(pipeline.soundsOnlyChosen)
        assertTrue(pipeline.stats.soundDetectionRunning)
    }

    @Test
    fun `a microphone that will not open leaves nothing chosen`() = runTest {
        val audio = FakeAudioCapturer().apply { permissionAnswer = AudioPermission.Denied; requiresPreparedSession = true }
        val (pipeline, _, _) = makePipeline(audio = audio, soundDetector = FakeSoundDetector())

        pipeline.listenForSoundsOnly(AppSettings.default)

        assertFalse(pipeline.soundsOnlyChosen)
        assertFalse(pipeline.isListeningForSoundsOnly)
    }

    @Test
    fun `a microphone that will not open on the tap leaves nothing chosen`() = runTest {
        val audio = FakeAudioCapturer().apply { prepareError = FakeAudioError("FakeAudio", 4); requiresPreparedSession = true }
        val (pipeline, _, _) = makePipeline(audio = audio, soundDetector = FakeSoundDetector())

        pipeline.listenForSoundsOnly(AppSettings.default)

        assertFalse(pipeline.soundsOnlyChosen)
        assertFalse(pipeline.isListeningForSoundsOnly)
        assertFalse(pipeline.soundsOnlyStoppedByItself)
    }

    @Test
    fun `a capture lost to a route change is opened again, and the alerts still come`() = runTest {
        val detector = FakeSoundDetector()
        val (pipeline, audio, _) = makePipeline(soundDetector = detector)
        pipeline.start(AppSettings.default)
        pipeline.listenForSoundsOnly()
        val before = audio.captures()

        audio.onCaptureLost?.invoke()

        assertTrue(eventually(within = 30.seconds) { audio.captures() > before && pipeline.isListeningForSoundsOnly })
        assertTrue(pipeline.soundsOnlyChosen)
        pipeline.assertSoundsOnlyAlerts(audio, detector)
    }

    @Test
    fun `a microphone that delivers nothing is opened again rather than left claiming to listen`() = runTest {
        val (pipeline, audio, _) = makePipeline(soundDetector = FakeSoundDetector())
        pipeline.listenForSoundsOnly(AppSettings.default)
        assertEquals(1, audio.captures())

        assertTrue(eventually(within = 30.seconds) { audio.captures() >= 2 })
        assertTrue(pipeline.soundsOnlyChosen)
    }

    @Test
    fun `a classifier slower than the stall check does not get a working microphone opened again`() = runTest {
        val detector = SlowSoundDetector(perChunk = 10.seconds)
        val audio = FakeAudioCapturer()
        val pipeline = captionPipeline(
            audio = audio,
            engineFactory = { settings -> FakeEngine(kind = settings.engine) },
            soundDetector = detector,
            recovery = AutoRecoveryPolicy.disabled(),
        )
        pipeline.listenForSoundsOnly(AppSettings.default)
        assertEquals(1, audio.captures())

        val feeding = launch {
            repeat(60) {
                audio.push(chunk())
                delay(500.milliseconds)
            }
        }
        delay(30.seconds)
        feeding.cancel()

        assertTrue(detector.chunksSeen >= 2)
        assertEquals(1, audio.captures(), "the microphone was opened again while it delivered")
        assertEquals(0, pipeline.stats.audioStalls)
        assertTrue(pipeline.isListeningForSoundsOnly)
    }

    @Test
    fun `sounds alone brought back after the app was ended, with a microphone that will not open, are tried again and then stop by themselves`() = runTest {
        val audio = FakeAudioCapturer().apply { prepareError = FakeAudioError("FakeAudio", 4); requiresPreparedSession = true }
        val (pipeline, _, _) = makePipeline(audio = audio, soundDetector = FakeSoundDetector())

        pipeline.listenForSoundsOnly(AppSettings.default, broughtBack = true)

        assertTrue(pipeline.soundsOnlyChosen)
        assertFalse(pipeline.soundsOnlyStoppedByItself)
        assertTrue(eventually(within = 20.minutes) { !pipeline.soundsOnlyChosen })
        assertTrue(pipeline.soundsOnlyStoppedByItself)
        assertEquals(1 + CaptionPipeline.SOUNDS_ONLY_RETRY_SECONDS.size, audio.calls.count { it == "prepareSession" })
    }

    @Test
    fun `sounds alone brought back after the app was ended listen once the microphone opens again`() = runTest {
        val detector = FakeSoundDetector()
        val audio = FakeAudioCapturer().apply { prepareError = FakeAudioError("FakeAudio", 4); requiresPreparedSession = true }
        val (pipeline, _, _) = makePipeline(audio = audio, soundDetector = detector)

        pipeline.listenForSoundsOnly(AppSettings.default, broughtBack = true)
        assertFalse(pipeline.isListeningForSoundsOnly)
        audio.prepareError = null

        assertTrue(eventually(within = 30.seconds) { pipeline.isListeningForSoundsOnly })
        pipeline.assertSoundsOnlyAlerts(audio, detector)
    }

    @Test
    fun `sounds alone brought back with the microphone permission taken away stop by themselves, not as if never chosen`() = runTest {
        val audio = FakeAudioCapturer().apply { permissionAnswer = AudioPermission.Denied; requiresPreparedSession = true }
        val (pipeline, _, _) = makePipeline(audio = audio, soundDetector = FakeSoundDetector())

        pipeline.listenForSoundsOnly(AppSettings.default, broughtBack = true)

        assertFalse(pipeline.soundsOnlyChosen)
        assertTrue(pipeline.soundsOnlyStoppedByItself)
    }

    @Test
    fun `sounds alone brought back during a call wait for it to end, and are then tried again like any coming back`() = runTest {
        val audio = FakeAudioCapturer().apply { prepareError = FakeAudioError("FakeAudio", 4); requiresPreparedSession = true }
        val (pipeline, _, _) = makePipeline(audio = audio, soundDetector = FakeSoundDetector())
        pipeline.systemInterruptionChanged(true)

        pipeline.listenForSoundsOnly(AppSettings.default, broughtBack = true)
        assertTrue(pipeline.soundsOnlyWaitsForCall)
        assertFalse(pipeline.soundsOnlyChosen)

        pipeline.systemInterruptionChanged(false)
        assertTrue(eventually { audio.calls.count { it == "prepareSession" } >= 2 })
        assertFalse(pipeline.soundsOnlyWaitsForCall)
        assertTrue(pipeline.soundsOnlyChosen)
    }

    @Test
    fun `a microphone that dies in the night and never comes back ends the chosen state and says so`() = runTest {
        val audio = FakeAudioCapturer().apply {
            captureFlow = { flow<FloatArray> { throw FakeAudioError("FakeAudio", 3) } as Flow<FloatArray> }
        }
        val (pipeline, _, _) = makePipeline(audio = audio, soundDetector = FakeSoundDetector())
        var told = 0
        pipeline.onPhaseChange = { told += 1 }

        pipeline.listenForSoundsOnly(AppSettings.default)
        assertTrue(pipeline.soundsOnlyChosen)

        assertTrue(eventually(within = 20.minutes) { !pipeline.soundsOnlyChosen })
        assertFalse(pipeline.isListeningForSoundsOnly)
        assertTrue(pipeline.soundsOnlyStoppedByItself)
        assertEquals(1 + CaptionPipeline.SOUNDS_ONLY_RETRY_SECONDS.size, audio.captures())
        assertTrue(told >= 2)
    }

    @Test
    fun `a capture that just ends is tried again a bounded number of times`() = runTest {
        val audio = FakeAudioCapturer().apply { captureFlow = { emptyFlow() } }
        val (pipeline, _, _) = makePipeline(audio = audio, soundDetector = FakeSoundDetector())

        pipeline.listenForSoundsOnly(AppSettings.default)

        assertTrue(eventually(within = 20.minutes) { !pipeline.soundsOnlyChosen })
        assertTrue(pipeline.soundsOnlyStoppedByItself)
        assertEquals(1 + CaptionPipeline.SOUNDS_ONLY_RETRY_SECONDS.size, audio.captures())
    }

    @Test
    fun `after a call one failed attempt is tried again until the microphone comes back`() = runTest {
        val detector = FakeSoundDetector()
        val audio = FakeAudioCapturer().apply { requiresPreparedSession = true }
        val (pipeline, _, _) = makePipeline(audio = audio, soundDetector = detector)
        pipeline.listenForSoundsOnly(AppSettings.default)
        pipeline.systemInterruptionChanged(true)
        audio.startError = FakeAudioError("FakeAudio", 5)
        audio.prepareError = FakeAudioError("FakeAudio", 6)

        pipeline.systemInterruptionChanged(false)
        assertTrue(eventually { audio.calls.count { it == "prepareSession" } >= 2 })
        assertFalse(pipeline.isListeningForSoundsOnly)
        assertTrue(pipeline.soundsOnlyChosen)
        audio.startError = null
        audio.prepareError = null

        assertTrue(eventually(within = 30.seconds) { pipeline.isListeningForSoundsOnly })
        assertTrue(pipeline.soundsOnlyChosen)
        pipeline.assertSoundsOnlyAlerts(audio, detector)
    }

    @Test
    fun `while captions load the button stops the start and listens for sounds alone, and the loaded model is let go`() = runTest {
        val gate = PrepareGate()
        val engine = FakeEngine().apply { prepareGate = gate }
        val detector = FakeSoundDetector()
        val (pipeline, audio, _) = makePipeline(engines = mapOf(TranscriptionEngineKind.WhisperKit to engine), soundDetector = detector)
        backgroundScope.launch { pipeline.start(AppSettings.default) }
        assertTrue(eventually { pipeline.phase is PipelinePhase.PreparingEngine && engine.heldPrepares == 1 })

        pipeline.listenForSoundsOnly(AppSettings.default)

        assertEquals(PipelinePhase.Idle, pipeline.phase)
        pipeline.assertSoundsOnlyAlerts(audio, detector)
        gate.open()
        assertTrue(eventually { engine.releaseCount == 1 })
        assertEquals(0, pipeline.loadedModelCount)
        assertTrue(pipeline.isListeningForSoundsOnly)
        assertEquals(PipelinePhase.Idle, pipeline.phase)
    }

    @Test
    fun `after a failure the button listens for sounds alone`() = runTest {
        val engine = FakeEngine().apply { availability = EngineAvailability.unavailable(EngineUnavailability.Kind.ModelLoadFailed, "test") }
        val detector = FakeSoundDetector()
        val (pipeline, audio, _) = makePipeline(engines = mapOf(TranscriptionEngineKind.WhisperKit to engine), soundDetector = detector)
        pipeline.start(AppSettings.default)
        assertTrue(pipeline.phase is PipelinePhase.Failed)

        pipeline.listenForSoundsOnly(AppSettings.default)

        assertEquals(PipelinePhase.Idle, pipeline.phase)
        pipeline.assertSoundsOnlyAlerts(audio, detector)
    }

    @Test
    fun `a microphone busy from the start of a model wait is retried and reported if it stays busy`() = runTest {
        val engine = FakeEngine(availability = EngineAvailability.unavailable(EngineUnavailability.Kind.ModelLoadFailed, "test"))
        val (pipeline, audio, _) = makePipeline(
            engines = mapOf(TranscriptionEngineKind.WhisperKit to engine), soundDetector = FakeSoundDetector(),
        )
        try {
            audio.startError = FakeAudioError("FakeAudio", 5)
            pipeline.start(AppSettings.default)
            val waiting = pipeline.phase
            assertEquals(EngineUnavailability.Kind.ModelLoadFailed, waiting.failure?.engineUnavailability?.kind)
            assertEquals(1, audio.captures())
            delay(11.minutes)
            assertEquals(1 + CaptionPipeline.SOUNDS_ONLY_RETRY_SECONDS.size, audio.captures())
            assertTrue(pipeline.soundsOnlyStoppedByItself)
            assertFalse(pipeline.isListeningForSoundsOnly)
            assertEquals(waiting, pipeline.phase)
        } finally {
            pipeline.stop()
        }
    }

    @Test
    fun `a stalled microphone during a caption wait is retried and eventually reported`() = runTest {
        val engine = FakeEngine(availability = EngineAvailability.unavailable(EngineUnavailability.Kind.ModelLoadFailed, "test"))
        val (pipeline, audio, _) = makePipeline(
            engines = mapOf(TranscriptionEngineKind.WhisperKit to engine), soundDetector = FakeSoundDetector(),
        )
        pipeline.start(AppSettings.default)
        val waiting = pipeline.phase
        assertTrue(waiting is PipelinePhase.Failed && pipeline.isListeningForSoundsOnly)
        val starts = audio.captures()
        delay(11.minutes)
        assertEquals(starts + CaptionPipeline.SOUNDS_ONLY_RETRY_SECONDS.size, audio.captures())
        assertTrue(pipeline.soundsOnlyStoppedByItself)
        assertFalse(pipeline.isListeningForSoundsOnly)
        assertFalse(pipeline.soundsOnlyChosen)
        assertEquals(waiting, pipeline.phase)
        pipeline.stop()
    }

    @Test
    fun `a lost microphone returns during a caption wait and a stale loss cannot close it`() = runTest {
        val engine = FakeEngine(availability = EngineAvailability.unavailable(EngineUnavailability.Kind.ModelLoadFailed, "test"))
        val detector = FakeSoundDetector()
        val (pipeline, audio, _) = makePipeline(
            engines = mapOf(TranscriptionEngineKind.WhisperKit to engine), soundDetector = detector,
        )
        pipeline.start(AppSettings.default)
        val waiting = pipeline.phase
        val lost = checkNotNull(audio.onCaptureLost)
        val starts = audio.captures()
        lost()
        assertFalse(pipeline.isListeningForSoundsOnly)
        delay(2.seconds)
        assertEquals(starts + 1, audio.captures())
        lost()
        assertFalse(pipeline.soundsOnlyChosen)
        assertEquals(waiting, pipeline.phase)
        assertTrue(pipeline.isListeningForSoundsOnly)
        audio.push(chunk())
        assertTrue(eventually { detector.chunksSeen > 0 })
        detector.push(SoundObservation("smoke_detector", 0.9, 100.0))
        assertTrue(eventually { pipeline.soundAlerts.any { it.event.identifier == "smoke_detector" } })
        pipeline.stop()
    }

    @Test
    fun `captions that stop until somebody acts keep listening for sounds`() = runTest {
        val cases = listOf(
            EngineUnavailability.Kind.CloudKeyNeeded to TranscriptionEngineKind.Cloud,
            EngineUnavailability.Kind.CloudOutOfCredit to TranscriptionEngineKind.Cloud,
            EngineUnavailability.Kind.HomeServerRejected to TranscriptionEngineKind.HomeServer,
            EngineUnavailability.Kind.ModelLoadFailed to TranscriptionEngineKind.WhisperKit,
            EngineUnavailability.Kind.LanguageNotSupportedOnDevice to TranscriptionEngineKind.WhisperKit,
        )
        for ((kind, chosen) in cases) {
            val audio = FakeAudioCapturer()
            val detector = FakeSoundDetector()
            val pipeline = captionPipeline(
                audio = audio,
                engineFactory = { settings ->
                    FakeEngine(kind = settings.engine, availability = EngineAvailability.unavailable(kind, "test"))
                        .also { if (settings.engine != chosen) it.modelOnPhone = false }
                },
                soundDetector = detector,
            )
            pipeline.start(AppSettings.default.also { it.engine = chosen })
            assertTrue(eventually { pipeline.phase is PipelinePhase.Failed && pipeline.isListeningForSoundsOnly }, "$kind")
            assertFalse(pipeline.soundsOnlyChosen)
            audio.push(chunk())
            assertTrue(eventually { detector.chunksSeen >= 1 }, "$kind")
            detector.push(SoundObservation("smoke_detector", 0.9, 100.0))
            assertTrue(eventually { pipeline.soundAlerts.any { it.event.identifier == "smoke_detector" } }, "$kind")
            pipeline.stop()
        }
    }

    @Test
    fun `sounds alone from idle are not off, so the walkthrough shown again stops them`() = runTest {
        val (pipeline, _, _) = makePipeline(soundDetector = FakeSoundDetector())
        assertTrue(pipeline.isOff)

        pipeline.listenForSoundsOnly(AppSettings.default)
        assertEquals(PipelinePhase.Idle, pipeline.phase)
        assertFalse(pipeline.isOff)

        pipeline.stop()
        assertTrue(pipeline.isOff)
    }

    @Test
    fun `with sound alerts switched off nothing starts, and switching them off later ends it`() = runTest {
        val off = AppSettings.default.apply { soundAlerts = SoundAlertPreferences(isEnabled = false) }
        val (silent, silentAudio, _) = makePipeline(soundDetector = FakeSoundDetector())
        silent.listenForSoundsOnly(off)
        assertFalse(silent.soundsOnlyChosen)
        assertEquals(0, silentAudio.captures())

        val (pipeline, audio, _) = makePipeline(soundDetector = FakeSoundDetector())
        pipeline.listenForSoundsOnly(AppSettings.default)
        assertTrue(pipeline.soundsOnlyChosen)
        var told = 0
        pipeline.onPhaseChange = { told += 1 }
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = false))
        assertTrue(pipeline.soundsOnlyChosen)
        assertFalse(pipeline.soundsOnlyShown)
        assertFalse(pipeline.isListeningForSoundsOnly)
        assertFalse(pipeline.stats.soundDetectionRunning)
        assertEquals("stopCapture", audio.calls.last())
        assertTrue(told >= 1)
        assertEquals(PipelinePhase.Idle, pipeline.phase)
    }

    @Test
    fun `sound alerts switched off while sounds alone are listened for close the microphone, and on again opens it`() = runTest {
        val (pipeline, audio, _) = makePipeline(soundDetector = FakeSoundDetector())
        pipeline.listenForSoundsOnly(AppSettings.default)
        assertTrue(pipeline.isListeningForSoundsOnly)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = false))
        assertFalse(pipeline.isListeningForSoundsOnly)
        assertEquals("stopCapture", audio.calls.last())
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = true))
        assertTrue(eventually { pipeline.isListeningForSoundsOnly })
        assertTrue(pipeline.soundsOnlyShown)
    }

    @Test
    fun `an opening left behind by Stop does not keep the next choice from resuming after a lost microphone`() = runTest {
        val audio = FakeAudioCapturer().apply { holdPrepare = true }
        val (pipeline, _, _) = makePipeline(audio = audio, soundDetector = FakeSoundDetector())
        val stale = launch { pipeline.listenForSoundsOnly(AppSettings.default) }
        assertTrue(eventually { audio.isHoldingPrepare })
        pipeline.stop()
        audio.holdPrepare = false
        pipeline.listenForSoundsOnly(AppSettings.default)
        assertTrue(pipeline.isListeningForSoundsOnly)
        audio.startError = FakeAudioError("FakeAudio", 5)
        audio.onCaptureLost?.invoke()
        assertFalse(pipeline.isListeningForSoundsOnly)
        audio.startError = null
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = false))
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = true))
        assertTrue(eventually(within = 100.milliseconds) { pipeline.isListeningForSoundsOnly })
        audio.holdPrepare = true
        audio.releasePrepare()
        stale.join()
    }

    @Test
    fun `a second tap while the microphone is still being opened waits for the first`() = runTest {
        val audio = FakeAudioCapturer().apply { holdPrepare = true }
        val (pipeline, _, _) = makePipeline(audio = audio, soundDetector = FakeSoundDetector())
        val first = launch { pipeline.listenForSoundsOnly(AppSettings.default) }
        assertTrue(eventually { audio.isHoldingPrepare })
        audio.holdPrepare = false
        pipeline.listenForSoundsOnly(AppSettings.default)
        audio.holdPrepare = true
        audio.releasePrepare()
        first.join()
        assertEquals(1, audio.calls.count { it == "prepareSession" })
        assertTrue(pipeline.isListeningForSoundsOnly)
    }

    @Test
    fun `a voice sample taken in sounds-only gives the microphone back to the sounds afterwards`() = runTest {
        val detector = FakeSoundDetector()
        val (pipeline, audio, _) = makePipeline(soundDetector = detector)
        pipeline.start(AppSettings.default)
        pipeline.listenForSoundsOnly()

        val recording = async { pipeline.captureEnrollmentSamples(0.5) }
        assertTrue(eventually { pipeline.isRecordingVoice })
        assertFalse(pipeline.isListeningForSoundsOnly)
        audio.push(FloatArray(8_000) { 0.1f })
        recording.await()

        assertTrue(pipeline.isListeningForSoundsOnly)
        assertTrue(pipeline.soundsOnlyChosen)
        assertEquals(PipelinePhase.Paused, pipeline.phase)
    }

    @Test
    fun `sound alerts turned back on after the retry wait start listening again`() = runTest {
        val (pipeline, audio, _) = makePipeline(soundDetector = FakeSoundDetector())
        pipeline.listenForSoundsOnly(AppSettings.default)
        audio.startError = FakeAudioError("FakeAudio", 5)
        audio.onCaptureLost?.invoke()
        assertFalse(pipeline.isListeningForSoundsOnly)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = false))
        delay(10.seconds)
        assertFalse(pipeline.isListeningForSoundsOnly)
        assertTrue(pipeline.soundsOnlyChosen)
        audio.startError = null
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = true))
        assertTrue(eventually(within = 30.seconds) { pipeline.isListeningForSoundsOnly })
    }

    @Test
    fun `sound alerts turned off during the retry wait are not listened for, and no stopped notice is raised`() = runTest {
        val (pipeline, audio, _) = makePipeline(soundDetector = FakeSoundDetector())
        pipeline.listenForSoundsOnly(AppSettings.default)
        audio.startError = FakeAudioError("FakeAudio", 5)
        audio.onCaptureLost?.invoke()
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = false))
        val before = audio.captures()
        delay(20.minutes)
        assertEquals(before, audio.captures())
        assertFalse(pipeline.isListeningForSoundsOnly)
        assertTrue(pipeline.soundsOnlyChosen)
        assertFalse(pipeline.soundsOnlyStoppedByItself)
    }

    @Test
    fun `sound alerts turned off and straight back on during the retry wait listen at once`() = runTest {
        val (pipeline, audio, _) = makePipeline(soundDetector = FakeSoundDetector())
        pipeline.listenForSoundsOnly(AppSettings.default)
        audio.startError = FakeAudioError("FakeAudio", 5)
        audio.onCaptureLost?.invoke()
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = false))
        audio.startError = null
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = true))
        assertTrue(eventually(within = 100.milliseconds) { pipeline.isListeningForSoundsOnly })
    }

    @Test
    fun `the retry waits are the ones the iPhone uses`() {
        val table = kotlinx.serialization.json.Json.parseToJsonElement(
            java.io.File(System.getProperty("ozen.fixtures"), "logic/sounds-only-retry.json").readText(Charsets.UTF_8),
        ).let { it as kotlinx.serialization.json.JsonObject }
        val waits = (table.getValue("retrySeconds") as kotlinx.serialization.json.JsonArray).map { (it as kotlinx.serialization.json.JsonPrimitive).content.toDouble() }
        assertEquals(waits, CaptionPipeline.SOUNDS_ONLY_RETRY_SECONDS)
        assertEquals((table.getValue("healthySeconds") as kotlinx.serialization.json.JsonPrimitive).content.toDouble(), CaptionPipeline.SOUNDS_ONLY_HEALTHY_SECONDS)
    }

    @Test
    fun `sound alerts switched off while the microphone is still being opened never open it`() = runTest {
        val audio = FakeAudioCapturer().apply { holdPrepare = true }
        val (pipeline, _, _) = makePipeline(audio = audio, soundDetector = FakeSoundDetector())
        val opening = launch { pipeline.listenForSoundsOnly(AppSettings.default) }
        assertTrue(eventually { audio.isHoldingPrepare })

        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = false))
        audio.releasePrepare()
        opening.join()

        assertEquals(0, audio.captures())
        assertFalse(pipeline.isListeningForSoundsOnly)
        assertFalse(pipeline.soundsOnlyShown)
    }

    @Test
    fun `sound alerts switched on while the microphone is still being opened do not open it a second time`() = runTest {
        val audio = FakeAudioCapturer().apply { holdPrepare = true }
        val (pipeline, _, _) = makePipeline(audio = audio, soundDetector = FakeSoundDetector())
        val opening = launch { pipeline.listenForSoundsOnly(AppSettings.default) }
        assertTrue(eventually { audio.isHoldingPrepare })

        audio.holdPrepare = false
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = true))
        delay(1.seconds)
        audio.holdPrepare = true
        audio.releasePrepare()
        opening.join()

        assertEquals(1, audio.calls.count { it == "prepareSession" })
        assertEquals(1, audio.captures())
        assertTrue(pipeline.isListeningForSoundsOnly)
    }

    @Test
    fun `with alerts off between two tries the screen does not say sounds are listened for`() = runTest {
        val (pipeline, audio, _) = makePipeline(soundDetector = FakeSoundDetector())
        pipeline.listenForSoundsOnly(AppSettings.default)
        assertTrue(pipeline.soundsOnlyShown)
        audio.startError = FakeAudioError("FakeAudio", 5)
        audio.onCaptureLost?.invoke()
        var told = 0
        pipeline.onPhaseChange = { told += 1 }
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = false))

        assertFalse(pipeline.soundsOnlyShown)
        assertTrue(told >= 1)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = true))
        assertTrue(pipeline.soundsOnlyShown)
    }

    @Test
    fun `a microphone that will not open again is not called listening for longer than a few seconds, and is once it hears`() = runTest {
        val detector = FakeSoundDetector()
        val audio = FakeAudioCapturer().apply { requiresPreparedSession = true }
        val (pipeline, _, _) = makePipeline(audio = audio, soundDetector = detector)
        pipeline.listenForSoundsOnly(AppSettings.default)
        assertFalse(pipeline.soundsOnlyStartingAgain)
        audio.push(chunk())
        assertTrue(eventually { detector.chunksSeen >= 1 })
        val told = mutableListOf<Boolean>()
        pipeline.onPhaseChange = { told += pipeline.soundsOnlyStartingAgain }

        audio.prepareError = FakeAudioError("FakeAudio", 4)
        audio.onCaptureLost?.invoke()
        assertTrue(eventually { !pipeline.isListeningForSoundsOnly })
        delay(2.seconds)
        assertFalse(pipeline.soundsOnlyStartingAgain, "the first tries, over in a moment, make the title flicker")
        delay(8.seconds)
        assertTrue(pipeline.soundsOnlyStartingAgain)
        assertEquals(listOf(true), told)
        assertTrue(pipeline.soundsOnlyShown)

        audio.prepareError = null
        assertTrue(eventually(within = 2.minutes) { pipeline.isListeningForSoundsOnly })
        assertTrue(pipeline.soundsOnlyStartingAgain, "open, but nothing heard yet")
        audio.push(chunk())
        assertTrue(eventually(within = 10.seconds) { !pipeline.soundsOnlyStartingAgain })
        assertEquals(false, told.last())
    }

    @Test
    fun `a microphone another app takes again and again is called listening only once it hears`() = runTest {
        val detector = FakeSoundDetector()
        val (pipeline, audio, _) = makePipeline(soundDetector = detector)
        pipeline.listenForSoundsOnly(AppSettings.default)
        audio.push(chunk())
        assertTrue(eventually { detector.chunksSeen >= 1 })
        repeat(2) {
            pipeline.systemInterruptionChanged(true)
            pipeline.systemInterruptionChanged(false)
            assertTrue(eventually(within = 5.seconds) { pipeline.isListeningForSoundsOnly })
        }
        assertTrue(pipeline.soundsOnlyStartingAgain, "open, but nothing heard yet")
        audio.push(chunk())
        assertTrue(eventually(within = 10.seconds) { !pipeline.soundsOnlyStartingAgain })
    }

    @Test
    fun `a microphone that opens and dies each time is not called listening between the tries`() = runTest {
        val audio = FakeAudioCapturer().apply { captureFlow = { emptyFlow() } }
        val (pipeline, _, _) = makePipeline(audio = audio, soundDetector = FakeSoundDetector())
        pipeline.listenForSoundsOnly(AppSettings.default)

        delay(10.seconds)
        val saidWhileGone = mutableSetOf<Boolean>()
        repeat(100) {
            saidWhileGone += pipeline.soundsOnlyStartingAgain
            delay(1.seconds)
        }
        assertEquals(setOf(true), saidWhileGone)
        assertTrue(pipeline.soundsOnlyShown)

        assertTrue(eventually(within = 20.minutes) { !pipeline.soundsOnlyChosen })
        assertFalse(pipeline.soundsOnlyStartingAgain)
    }

    @Test
    fun `sounds alone chosen again or turned off are no longer starting again`() = runTest {
        val audio = FakeAudioCapturer().apply { captureFlow = { emptyFlow() } }
        val (pipeline, _, _) = makePipeline(audio = audio, soundDetector = FakeSoundDetector())
        pipeline.listenForSoundsOnly(AppSettings.default)
        delay(10.seconds)
        assertTrue(pipeline.soundsOnlyStartingAgain)

        pipeline.stop()
        assertFalse(pipeline.soundsOnlyStartingAgain)

        pipeline.listenForSoundsOnly(AppSettings.default)
        assertFalse(pipeline.soundsOnlyStartingAgain)
    }
}
