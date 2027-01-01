package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.runTest

class PhoneSoundRecoveryTest {
    @Test fun cloudRetry() = outage(TranscriptionEngineKind.Cloud)
    @Test fun homeRetry() = outage(TranscriptionEngineKind.HomeServer)
    @Test fun localRetry() = outage(TranscriptionEngineKind.WhisperKit)
    @Test fun callEnds() = outage(TranscriptionEngineKind.Cloud, call = true)
    @Test fun microphoneRetry() = outage(TranscriptionEngineKind.Cloud, playback = false)

    private fun outage(kind: TranscriptionEngineKind, playback: Boolean = true, call: Boolean = false) = runTest {
        val settings = AppSettings.default.apply { engine = kind }
        val engine = FakeEngine(kind = kind)
        val detector = FakeSoundDetector()
        val (pipeline, audio, _) = makePipeline(
            engines = mapOf(kind to engine), soundDetector = detector,
            recovery = AutoRecoveryPolicy(glitchDelays = listOf(0.5), downloadDelays = emptyList()),
        )
        pipeline.start(settings)
        audio.availableInputs += PhoneSound.entry
        if (playback) {
            audio.selectInput(PhoneSound.UID)
            audio.capturingPlayback = true
            audio.onInputsChanged?.invoke()
        }
        audio.push(FloatArray(1600) { 0.1f })
        assertTrue(eventually { engine.samplesSeen.isNotEmpty() })
        engine.endStream(throwing = EngineUnavailability(EngineUnavailability.Kind.TemporarilyUnavailable, "busy"))
        assertTrue(eventually { pipeline.isListeningForSoundsOnly })
        assertFalse(audio.capturingPlayback)
        if (call) {
            pipeline.systemInterruptionChanged(true)
            pipeline.systemInterruptionChanged(false)
        }
        delay(1500)
        audio.push(FloatArray(1600) { 0.7f })
        delay(200)
        assertEquals(!playback, engine.samplesSeen.any { it == 0.7f }, "room speech reached $kind after playback=$playback")
        assertEquals(!playback, pipeline.phase.isListening)
        assertFalse(audio.capturingPlayback)
        if (playback) {
            assertTrue(pipeline.isListeningForSoundsOnly)
            assertTrue(eventually { detector.heard.any { it.firstOrNull() == 0.7f } })
            pipeline.retryAfterTap(settings)
            pipeline.restart(settings)
            assertTrue(pipeline.isListeningForSoundsOnly && !pipeline.phase.isListening)
            detector.push(SoundObservation("smoke_detector", 0.99, 100.0))
            assertTrue(eventually { pipeline.soundAlerts.any { it.event.identifier == "smoke_detector" } })
        }
        pipeline.stop()
    }

    @Test fun retryWithAlertsOffKeepsPlayback() = runTest {
        val cloud = FakeEngine(kind = TranscriptionEngineKind.Cloud)
        val (pipeline, audio, _) = makePipeline(
            engines = mapOf(cloud.kind to cloud), soundDetector = FakeSoundDetector(),
            recovery = AutoRecoveryPolicy(glitchDelays = listOf(0.5), downloadDelays = emptyList()),
        )
        pipeline.start(AppSettings.default.apply {
            engine = cloud.kind
            soundAlerts = soundAlerts.copy(isEnabled = false)
        })
        audio.availableInputs += PhoneSound.entry
        audio.selectInput(PhoneSound.UID)
        audio.capturingPlayback = true
        audio.onInputsChanged?.invoke()
        cloud.endStream(throwing = EngineUnavailability(EngineUnavailability.Kind.TemporarilyUnavailable, "busy"))
        assertTrue(eventually { pipeline.phase is PipelinePhase.Failed })
        delay(1500)
        assertTrue(pipeline.phase.isListening && audio.capturingPlayback)
        audio.push(FloatArray(1600) { 0.3f })
        assertTrue(eventually { cloud.samplesSeen.any { it == 0.3f } })
        pipeline.stop()
    }

    @Test fun phoneCoverKeepsLivePlayback() = runTest {
        val cloud = FakeEngine(kind = TranscriptionEngineKind.Cloud)
        val phone = FakeEngine()
        val (pipeline, audio, _) = makePipeline(
            engines = mapOf(cloud.kind to cloud, phone.kind to phone), soundDetector = FakeSoundDetector(),
        )
        pipeline.start(AppSettings.default.apply { engine = cloud.kind })
        audio.availableInputs += PhoneSound.entry
        audio.selectInput(PhoneSound.UID)
        audio.capturingPlayback = true
        audio.onInputsChanged?.invoke()
        cloud.endStream(throwing = EngineUnavailability(EngineUnavailability.Kind.NoInternet, "offline"))
        assertTrue(eventually { pipeline.isCoveringForCloud && pipeline.phase.isListening })
        assertTrue(audio.capturingPlayback)
        audio.push(FloatArray(1600) { 0.4f })
        assertTrue(eventually { phone.samplesSeen.any { it == 0.4f } })
        pipeline.stop()
    }

    @Test fun recordingEnds() = handover(false)
    @Test fun serviceRecreated() = handover(true)

    private fun handover(recreate: Boolean) = runTest {
        val (pipeline, audio, _) = makePipeline(soundDetector = FakeSoundDetector())
        val settings = AppSettings.default
        pipeline.start(settings)
        audio.availableInputs += PhoneSound.entry
        audio.selectInput(PhoneSound.UID)
        audio.capturingPlayback = true
        audio.onInputsChanged?.invoke()
        val handover = CaptionsHandover()
        if (!recreate) {
            assertTrue(handover.begin(pipeline.phase))
            pipeline.stopFromNotification()
            pipeline.releaseModels()
        }
        pipeline.listenForSoundsOnly(settings)
        assertFalse(audio.capturingPlayback)
        val next = if (recreate) {
            pipeline.stop()
            makePipeline(audio = audio, soundDetector = FakeSoundDetector()).pipeline
        } else {
            pipeline.beginRecordingTranscription()
            pipeline.endRecordingTranscription()
            assertTrue(handover.end(pipeline.phase))
            pipeline
        }
        if (recreate) next.start(settings) else next.resume(settings)
        assertFalse(next.phase.isListening, "captions restarted on the room microphone")
        assertTrue(next.selectInput("builtin"))
        if (recreate) next.start(settings) else next.resume(settings)
        assertTrue(next.phase.isListening)
        next.stop()
    }
}
