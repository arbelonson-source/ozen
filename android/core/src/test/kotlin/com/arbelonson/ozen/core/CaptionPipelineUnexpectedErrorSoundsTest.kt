package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

private class Crash(text: String) : IllegalStateException(text)

private data class WaitingForRoom(
    val pipeline: CaptionPipeline,
    val detector: FakeSoundDetector,
    val audio: FakeAudioCapturer,
    val scope: CoroutineScope,
)

private fun TestScope.waitingForRoom(): WaitingForRoom {
    val detector = FakeSoundDetector()
    val audio = FakeAudioCapturer()
    val engine = FakeEngine().apply { pendingDownload = 626 }
    lateinit var made: CaptionPipeline
    val guarded = errorGuardedScope(StandardTestDispatcher(testScheduler)) { made.unexpectedError(it) }
    made = captionPipeline(
        audio = audio,
        engineFactory = { engine },
        soundDetector = detector,
        recovery = AutoRecoveryPolicy(),
        network = FakeNetworkMonitor(NetworkConditions.wifi),
        availableStorageBytes = { 300L * 1_000_000 },
        scope = guarded,
    )
    return WaitingForRoom(made, detector, audio, guarded)
}

private fun CaptionPipeline.stoppedCause() = StoppedCaptionsNotice.cause(
    phase = phase,
    retryScheduled = isRecoveringByItself,
    systemInterrupted = false,
    callEndedDuringInterruption = false,
    soundsOnlyStopped = soundsOnlyStoppedByItself,
)

private fun CaptionPipeline.notes(): List<String> =
    eventLog.events.map { it.kind }.filterIsInstance<PipelineEvent.Kind.Note>().map { it.text }

class CaptionPipelineUnexpectedErrorSoundsTest {

    @Test
    fun `a stalled microphone while waiting for room is retried and eventually reported`() = runTest {
        val (pipeline, _, audio, scope) = waitingForRoom()
        try {
            pipeline.start(AppSettings.default)
            val waiting = pipeline.phase
            assertEquals(EngineUnavailability.Kind.NotEnoughStorage, waiting.failure?.engineUnavailability?.kind)
            assertTrue(pipeline.isListeningForSoundsOnly)
            val starts = audio.calls.count { it == "startCapture" }

            testScheduler.advanceTimeBy(660_000)
            testScheduler.runCurrent()

            assertEquals(starts + CaptionPipeline.SOUNDS_ONLY_RETRY_SECONDS.size, audio.calls.count { it == "startCapture" })
            assertTrue(pipeline.soundsOnlyStoppedByItself)
            assertEquals(StoppedCaptionsNotice.Cause.SoundAlertsStopped, pipeline.stoppedCause())
            assertFalse(pipeline.isListeningForSoundsOnly)
            assertFalse(pipeline.soundsOnlyChosen)
            assertEquals(waiting, pipeline.phase)
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `a lost microphone returns during a storage wait and a stale loss cannot close it`() = runTest {
        val (pipeline, detector, audio, scope) = waitingForRoom()
        try {
            pipeline.start(AppSettings.default)
            val waiting = pipeline.phase
            assertEquals(EngineUnavailability.Kind.NotEnoughStorage, waiting.failure?.engineUnavailability?.kind)
            assertTrue(pipeline.isListeningForSoundsOnly)
            val lost = checkNotNull(audio.onCaptureLost)
            val starts = audio.calls.count { it == "startCapture" }

            lost()
            assertFalse(pipeline.isListeningForSoundsOnly)
            testScheduler.advanceTimeBy(1_000)
            testScheduler.runCurrent()
            assertEquals(starts + 1, audio.calls.count { it == "startCapture" })
            lost()
            assertFalse(pipeline.soundsOnlyChosen)
            assertEquals(waiting, pipeline.phase)
            assertTrue(pipeline.isListeningForSoundsOnly)
            audio.push(FloatArray(1_024) { 0.1f })
            assertTrue(eventually { detector.chunksSeen > 0 })
            detector.push(SoundObservation("smoke_detector", 0.9, 100.0))
            assertTrue(eventually { pipeline.soundAlerts.any { it.event.identifier == "smoke_detector" } })
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `sounds kept while captions wait for a person come back after an error stopped them`() = runTest {
        val (pipeline, detector, audio, scope) = waitingForRoom()
        try {
            pipeline.start(AppSettings.default)
            assertTrue(eventually { pipeline.isListeningForSoundsOnly })
            val reason = pipeline.phase.failure
            assertEquals(EngineUnavailability.Kind.NotEnoughStorage, reason?.engineUnavailability?.kind)
            val opened = audio.calls.count { it == "startCapture" }

            detector.fail(Crash("classifier broke"))

            assertTrue(eventually { audio.calls.count { it == "startCapture" } > opened })
            assertTrue(eventually { pipeline.isListeningForSoundsOnly })
            assertEquals(reason, pipeline.phase.failure)
            assertTrue(pipeline.phase is PipelinePhase.Failed)
            assertTrue(pipeline.notes().any { it.contains("unexpected error") && it.contains("Crash") })
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `sounds that are still running are left alone and only the log line is written`() = runTest {
        val (pipeline, _, audio, scope) = waitingForRoom()
        try {
            pipeline.start(AppSettings.default)
            assertTrue(eventually { pipeline.isListeningForSoundsOnly })
            val before = audio.calls.toList()
            val reason = pipeline.phase.failure

            pipeline.unexpectedError(Crash("somewhere else"))
            repeat(500) {
                audio.push(FloatArray(1_024) { 0.1f })
                testScheduler.advanceTimeBy(2_000)
            }
            testScheduler.runCurrent()

            assertEquals(before, audio.calls.toList())
            assertFalse(pipeline.soundsOnlyStoppedByItself)
            assertTrue(pipeline.isListeningForSoundsOnly)
            assertEquals(reason, pipeline.phase.failure)
            assertEquals(1, pipeline.notes().count { it.contains("unexpected error") })
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `repeated errors wait longer each time and stop after the last wait`() = runTest {
        val (pipeline, detector, audio, scope) = waitingForRoom()
        try {
            pipeline.start(AppSettings.default)
            assertTrue(eventually { pipeline.isListeningForSoundsOnly })
            for (wait in CaptionPipeline.SOUNDS_ONLY_RETRY_SECONDS) {
                val opened = audio.calls.count { it == "startCapture" }
                val millis = (wait * 1000).toLong()
                detector.fail(Crash("again"))
                testScheduler.runCurrent()
                testScheduler.advanceTimeBy(millis - 10)
                testScheduler.runCurrent()
                assertEquals(opened, audio.calls.count { it == "startCapture" }, "restarted before $wait s")
                testScheduler.advanceTimeBy(20)
                testScheduler.runCurrent()
                assertEquals(opened + 1, audio.calls.count { it == "startCapture" }, "not restarted after $wait s")
                assertTrue(pipeline.isListeningForSoundsOnly)
            }
            detector.fail(Crash("one too many"))
            testScheduler.advanceTimeBy(1_000_000)
            testScheduler.runCurrent()
            assertTrue(pipeline.notes().any { it.contains("sound alerts stopped") })
            assertTrue(pipeline.soundsOnlyStoppedByItself)
            assertEquals(StoppedCaptionsNotice.Cause.SoundAlertsStopped, pipeline.stoppedCause())
            assertFalse(pipeline.isListeningForSoundsOnly)
            assertTrue(pipeline.phase is PipelinePhase.Failed)
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `a microphone that will not open does not reset the count however long the waits`() = runTest {
        val (pipeline, detector, audio, scope) = waitingForRoom()
        try {
            pipeline.start(AppSettings.default)
            assertTrue(eventually { pipeline.isListeningForSoundsOnly })
            audio.startError = Crash("microphone busy")
            detector.fail(Crash("first"))
            testScheduler.advanceTimeBy(2_000_000)
            testScheduler.runCurrent()
            assertTrue(pipeline.notes().any { it.contains("sound alerts stopped") })
            assertTrue(pipeline.soundsOnlyStoppedByItself)
            assertEquals(CaptionPipeline.SOUNDS_ONLY_RETRY_SECONDS.size, audio.calls.count { it == "startCapture" } - 1)
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `a failed recorder flow retries once and an old loss cannot restart a stopped wait`() = runTest {
        val (pipeline, _, audio, scope) = waitingForRoom()
        try {
            audio.captureFlow = { flow { throw Crash("could not open the recorder") } }
            pipeline.start(AppSettings.default)
            val waiting = pipeline.phase
            assertEquals(EngineUnavailability.Kind.NotEnoughStorage, waiting.failure?.engineUnavailability?.kind)
            val starts = audio.calls.count { it == "startCapture" }
            testScheduler.runCurrent()
            assertEquals(1, pipeline.stats.audioStalls)
            assertFalse(pipeline.isListeningForSoundsOnly)
            assertEquals(waiting, pipeline.phase)

            audio.captureFlow = null
            testScheduler.advanceTimeBy(1_000)
            testScheduler.runCurrent()
            assertTrue(pipeline.isListeningForSoundsOnly)
            assertEquals(starts + 1, audio.calls.count { it == "startCapture" })
            val oldLoss = checkNotNull(audio.onCaptureLost)
            pipeline.stop()
            oldLoss()
            testScheduler.advanceTimeBy(10_000)
            testScheduler.runCurrent()
            assertEquals(PipelinePhase.Idle, pipeline.phase)
            assertFalse(pipeline.isListeningForSoundsOnly)
            assertEquals(starts + 1, audio.calls.count { it == "startCapture" })

            pipeline.start(AppSettings.default)
            val resumed = pipeline.phase
            assertEquals(EngineUnavailability.Kind.NotEnoughStorage, resumed.failure?.engineUnavailability?.kind)
            val stalls = pipeline.stats.audioStalls
            oldLoss()
            testScheduler.runCurrent()
            assertEquals(stalls, pipeline.stats.audioStalls)
            assertTrue(pipeline.isListeningForSoundsOnly)
            assertEquals(resumed, pipeline.phase)
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `a new session starts with its own wait after the old one used some`() = runTest {
        val (pipeline, detector, audio, scope) = waitingForRoom()
        try {
            pipeline.start(AppSettings.default)
            assertTrue(eventually { pipeline.isListeningForSoundsOnly })
            for (millis in listOf(1_100L, 3_100L)) {
                detector.fail(Crash("old session"))
                testScheduler.runCurrent()
                testScheduler.advanceTimeBy(millis)
                testScheduler.runCurrent()
            }
            pipeline.stop()
            pipeline.start(AppSettings.default)
            assertTrue(eventually { pipeline.isListeningForSoundsOnly })
            val opened = audio.calls.count { it == "startCapture" }
            detector.fail(Crash("new session"))
            testScheduler.runCurrent()
            testScheduler.advanceTimeBy(1_100)
            testScheduler.runCurrent()
            assertEquals(opened + 1, audio.calls.count { it == "startCapture" })
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `the stopped notice stays while a switch back on cannot open the microphone`() = runTest {
        val (pipeline, detector, audio, scope) = waitingForRoom()
        try {
            pipeline.start(AppSettings.default)
            assertTrue(eventually { pipeline.isListeningForSoundsOnly })
            audio.startError = Crash("microphone busy")
            detector.fail(Crash("first"))
            testScheduler.advanceTimeBy(2_000_000)
            testScheduler.runCurrent()
            assertTrue(pipeline.soundsOnlyStoppedByItself)
            pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = false))
            pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = true))
            testScheduler.runCurrent()
            assertTrue(pipeline.soundsOnlyStoppedByItself)
            audio.startError = null
            pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = false))
            pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled = true))
            assertTrue(eventually { pipeline.isListeningForSoundsOnly })
            assertFalse(pipeline.soundsOnlyStoppedByItself)
        } finally {
            scope.cancel()
        }
    }
}
