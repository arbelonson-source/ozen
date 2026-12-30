package com.arbelonson.ozen

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AudioCapturing
import com.arbelonson.ozen.core.AudioPermission
import com.arbelonson.ozen.core.PipelineFailure
import com.arbelonson.ozen.core.SettingsStore
import com.arbelonson.ozen.whisper.PreferencesMarkerStore
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SoundsOnlyChoiceKeptDeviceTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val app = context.applicationContext as OzenApplication

    private class Choice(override var chosen: Boolean) : SoundsOnlyStore

    private class NoPause : HandPauseStore {
        override var pausedAt: Long? = null

        override fun save(pausedAt: Long?): Boolean {
            this.pausedAt = pausedAt
            return true
        }
    }

    private fun withAMicrophoneThatWillNotOpen(choice: Choice, body: (CaptionSession) -> Unit) {
        val refused = object : AudioCapturing by AndroidAudioCapture(context) {
            override suspend fun requestPermission() = AudioPermission.Denied
        }
        withSession(choice, refused, granted = false, body = body)
    }

    private fun withSession(choice: Choice, microphone: AudioCapturing, granted: Boolean, body: (CaptionSession) -> Unit) {
        PreferencesMarkerStore(app).clear()
        val work = File(context.cacheDir, "sounds-only-kept-test").apply { deleteRecursively(); mkdirs() }
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        settings.change { it.soundAlerts = it.soundAlerts.copy(isEnabled = true) }
        var made: CaptionSession? = null
        instrumentation.runOnMainSync {
            made = CaptionSession(
                context,
                settings,
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                microphone,
                historyFolder = File(work, "history"),
                soundsOnlyChoice = choice,
                handPauseStore = NoPause(),
            ).also { it.microphoneGranted = { granted } }
        }
        val session = made!!
        try {
            body(session)
        } finally {
            instrumentation.runOnMainSync { session.close() }
        }
    }

    private fun settle(session: CaptionSession, choice: Choice) {
        val until = System.currentTimeMillis() + 10_000
        while (choice.chosen && !session.pipeline.soundsOnlyStoppedByItself && System.currentTimeMillis() < until) Thread.sleep(100)
        Thread.sleep(1_000)
    }

    @Test
    fun denyingSoundsOnlyCancelsThePreviousCaptionRetryOnReturn() {
        val choice = Choice(false)
        withAMicrophoneThatWillNotOpen(choice) { session ->
            fun denyCaptions() {
                instrumentation.runOnMainSync { session.microphoneDenied(soundsOnly = false) }
                instrumentation.waitForIdleSync()
                instrumentation.runOnMainSync {
                    assertEquals(PipelineFailure.Kind.MicrophonePermissionDenied, session.pipeline.phase.failure?.kind)
                    assertTrue("direct caption denial should allow recovery", session.retriesOnReturn)
                }
            }
            instrumentation.runOnMainSync { session.screenStarted() }
            denyCaptions()
            instrumentation.runOnMainSync {
                session.microphoneDenied(soundsOnly = true)
                assertTrue(session.screenStopped())
                session.microphoneGranted = { true }
                assertTrue(session.screenStarted())
                assertFalse("return would start the earlier captions", session.retriesOnReturn)
                assertFalse(choice.chosen)
                session.microphoneGranted = { false }
            }
            denyCaptions()
            instrumentation.runOnMainSync { session.screenStopped() }
        }
    }

    @Test
    fun stopCancelsAnOutstandingMicrophoneGrantButAFreshSoundsOnlyRequestStillWorks() {
        withAMicrophoneThatWillNotOpen(Choice(false)) { session ->
            instrumentation.runOnMainSync {
                session.screenStarted()
                session.listen(afterRestart = true)
            }
            instrumentation.waitForIdleSync()
            val phase = session.pipeline.phase
            assertEquals(PipelineFailure.Kind.MicrophonePermissionDenied, phase.failure?.kind)
            assertFalse(ServiceKeepAlive.ends(phase, pausedForSpeech = false, soundsOnly = false))

            var staleStart = false
            val freshStarts = mutableListOf<Boolean>()
            instrumentation.runOnMainSync {
                val request = session.choices
                session.pauseByHand()
                session.microphoneAnswered(request, granted = true, soundsOnly = true) { staleStart = true }
                session.microphoneAnswered(session.choices, granted = true, soundsOnly = true) { freshStarts.add(it) }
                session.screenStopped()
            }
            assertFalse("the permission result restarted listening after Stop", staleStart)
            assertEquals(listOf(true), freshStarts)
        }
    }

    @Test
    fun stopCancelsAQueuedSoundsOnlyTap() = stopBeforeSoundsOnlyStarts(restoring = false)

    @Test
    fun stopCancelsAQueuedSoundsOnlyRestore() = stopBeforeSoundsOnlyStarts(restoring = true)

    private fun stopBeforeSoundsOnlyStarts(restoring: Boolean) {
        val choice = Choice(restoring)
        val clip = ClipAudio(FloatArray(0))
        var starts = 0
        val microphone = object : AudioCapturing by clip {
            override fun startCapture() = clip.startCapture().also { starts++ }
        }
        withSession(choice, microphone, granted = true) { session ->
            // Both service commands run before the posted request can leave the main queue.
            instrumentation.runOnMainSync {
                if (restoring) session.listen(afterRestart = true) else session.listenForSoundsOnly()
                session.pauseByHand()
            }
            instrumentation.runOnMainSync {}
            assertEquals("Stop was followed by microphone capture", 0, starts)
            assertFalse(session.pipeline.isListeningForSoundsOnly)
            assertFalse(session.pipeline.soundsOnlyChosen)
            assertFalse(choice.chosen)

            // A fresh tap must still open this microphone and save the choice.
            instrumentation.runOnMainSync { session.listenForSoundsOnly() }
            instrumentation.runOnMainSync {}
            assertEquals(1, starts)
            assertTrue(session.pipeline.isListeningForSoundsOnly)
            assertTrue(choice.chosen)
            instrumentation.runOnMainSync { session.pauseByHand() }
            assertFalse(choice.chosen)
        }
    }

    @Test
    fun aTileStartKeepsTheServiceUntilTheFileEndsUnlessStopped() {
        withAMicrophoneThatWillNotOpen(Choice(false)) { session ->
            var held = false
            var stopped = false
            instrumentation.runOnMainSync {
                CaptionState.clear()
                session.pipeline.beginRecordingTranscription()
                session.listen()
                session.listen()
                val screen = CaptionState.screen.value
                held = screen.pausedForRecording && screen.startsAgainAfterRecording &&
                    !ServiceKeepAlive.ends(screen.phase, screen.pausedForSpeech, screen.soundsOnly, screen.pausedForRecording, screen.startsAgainAfterRecording)
                session.stopFromNotification()
                session.pipeline.endRecordingTranscription()
                session.giveCaptionsBack()
                stopped = !CaptionState.screen.value.pausedForRecording && !CaptionState.screen.value.startsAgainAfterRecording
            }
            assertTrue("the waiting start lost the listening service", held)
            assertTrue("Stop left captions waiting to start", stopped)
        }
    }

    @Test
    fun aNightOfSoundsOnlyThePhoneRestartedWithTheMicrophoneRefusedIsStillTheSavedChoice() {
        val choice = Choice(true)
        withAMicrophoneThatWillNotOpen(choice) { session ->
            instrumentation.runOnMainSync { session.listen(afterRestart = true) }
            settle(session, choice)
            assertFalse(session.pipeline.isListeningForSoundsOnly)
            assertTrue("the start that failed erased the saved choice", choice.chosen)
        }
    }

    @Test
    fun stopAfterDeniedRestoreClearsSoundsOnlyAcrossRestart() {
        val choice = Choice(true)
        lateinit var saved: Choice
        withAMicrophoneThatWillNotOpen(choice) { session ->
            instrumentation.runOnMainSync { session.listen(afterRestart = true) }
            instrumentation.runOnMainSync {
                assertTrue(session.pipeline.soundsOnlyStoppedByItself)
                assertTrue("Denial alone must preserve recovery", choice.chosen)
                session.pauseByHand()
                assertEquals(FirstAppearanceStart.StayStopped, session.takeFirstAppearanceStart())
                // Snapshot before close() runs its own stop, which process death skips.
                saved = Choice(choice.chosen)
            }
        }

        // A fresh pause store models opening after the manual pause has expired.
        assertFalse("Stop left sounds only saved", saved.chosen)
        withAMicrophoneThatWillNotOpen(saved) { restarted ->
            lateinit var start: FirstAppearanceStart
            instrumentation.runOnMainSync { start = restarted.takeFirstAppearanceStart() }
            assertEquals(FirstAppearanceStart.Captions, start)
        }
    }

    @Test
    fun aNightOfSoundsOnlyOpenedWithTheMicrophoneRefusedIsStillSoundsOnlyAtTheNextOpening() {
        val choice = Choice(true)
        withAMicrophoneThatWillNotOpen(choice) { session ->
            instrumentation.runOnMainSync {
                assertEquals(FirstAppearanceStart.SoundsOnly, session.takeFirstAppearanceStart())
                session.listenForSoundsOnly()
            }
            settle(session, choice)
            assertTrue("the start that failed erased the saved choice", choice.chosen)
            instrumentation.runOnMainSync {
                session.launchHandled = false
                assertEquals(FirstAppearanceStart.SoundsOnly, session.takeFirstAppearanceStart())
            }
        }
    }

    @Test
    fun soundsOnlyTappedWithTheMicrophoneRefusedIsNotSavedAsTheChoice() {
        val choice = Choice(false)
        withAMicrophoneThatWillNotOpen(choice) { session ->
            instrumentation.runOnMainSync { session.listenForSoundsOnly() }
            Thread.sleep(3_000)
            assertFalse(session.pipeline.soundsOnlyChosen)
            assertFalse("a tap that opened nothing was saved as the choice", choice.chosen)
        }
    }

    @Test
    fun denyingTheMicrophoneForSoundsOnlyKeepsTheManualPauseAndQueuesNoCaptions() {
        withAMicrophoneThatWillNotOpen(Choice(false)) { session ->
            var feedback: String? = null
            lateinit var denied: CaptionScreenState
            lateinit var nextOpening: FirstAppearanceStart
            var requested = false
            instrumentation.runOnMainSync {
                CaptionState.clear()
                session.pauseByHand()
                session.pipeline.beginRecordingTranscription()
                feedback = session.microphoneDenied(soundsOnly = true)
                denied = CaptionState.screen.value
                nextOpening = session.takeFirstAppearanceStart()

                session.listen()
                requested = CaptionState.screen.value.startsAgainAfterRecording
                session.stopFromNotification()
                session.pipeline.endRecordingTranscription()
                session.giveCaptionsBack()
            }
            assertFalse("denying sounds queued captions after the recording", denied.startsAgainAfterRecording)
            assertFalse(denied.soundsOnly)
            assertEquals(FirstAppearanceStart.StayStopped, nextOpening)
            assertFalse(feedback.isNullOrBlank())
            assertTrue("an explicit caption request should still queue", requested)
        }
    }
}
