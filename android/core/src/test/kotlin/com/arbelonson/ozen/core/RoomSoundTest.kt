package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.test.runTest

class RoomSoundTest {
    @Test fun button() = switchToRoom()
    @Test fun restart() = switchToRoom(restart = true)
    @Test fun recording() = switchToRoom(recording = true)
    @Test fun waitingForCaptions() = switchToRoom(waiting = true)

    @Test fun warnsBeforeSharing() {
        Localization.withLanguage(UILanguage.English) {
            assertTrue("sounds in the room" in PhoneSound.summary, PhoneSound.summary)
        }
    }

    private fun switchToRoom(restart: Boolean = false, recording: Boolean = false, waiting: Boolean = false) = runTest {
        val detector = FakeSoundDetector()
        val engine = FakeEngine().apply { if (waiting) pendingDownload = 626 }
        val audio = FakeAudioCapturer()
        val pipeline = captionPipeline(
            audio = audio, scope = backgroundScope,
            engineFactory = { engine },
            soundDetector = detector,
            recovery = AutoRecoveryPolicy(),
            network = FakeNetworkMonitor(NetworkConditions.wifi),
            availableStorageBytes = { 300L * 1_000_000 },
        )
        audio.availableInputs += PhoneSound.entry
        audio.selectInput(PhoneSound.UID)
        audio.capturingPlayback = true
        pipeline.start(AppSettings.default)
        if (!waiting) {
            assertTrue(pipeline.phase.isListening)
            audio.push(FloatArray(1024) { 0.1f })
            assertTrue(eventually { detector.chunksSeen > 0 })
            if (recording) {
                pipeline.stopFromNotification()
                pipeline.releaseModels()
            }
            pipeline.listenForSoundsOnly(AppSettings.default, broughtBack = restart)
        }
        assertTrue(pipeline.isListeningForSoundsOnly)
        assertFalse(audio.capturingPlayback, "Still recording playback")
        assertEquals("builtin", audio.selectedInputUID)
        audio.push(FloatArray(1024) { 0.7f })
        assertTrue(eventually { detector.heard.lastOrNull()?.firstOrNull() == 0.7f })
        detector.push(SoundObservation("smoke_detector", 0.9, 100.0))
        assertTrue(eventually { pipeline.soundAlerts.singleOrNull()?.event?.identifier == "smoke_detector" })
        pipeline.stop()
    }
}
