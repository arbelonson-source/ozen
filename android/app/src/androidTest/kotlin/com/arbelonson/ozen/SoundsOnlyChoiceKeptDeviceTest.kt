package com.arbelonson.ozen

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AudioCapturing
import com.arbelonson.ozen.core.AudioPermission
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
        PreferencesMarkerStore(app).clear()
        val work = File(context.cacheDir, "sounds-only-kept-test").apply { deleteRecursively(); mkdirs() }
        val refused = object : AudioCapturing by AndroidAudioCapture(context) {
            override suspend fun requestPermission() = AudioPermission.Denied
        }
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        settings.change { it.soundAlerts = it.soundAlerts.copy(isEnabled = true) }
        var made: CaptionSession? = null
        instrumentation.runOnMainSync {
            made = CaptionSession(
                context,
                settings,
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                refused,
                historyFolder = File(work, "history"),
                soundsOnlyChoice = choice,
                handPauseStore = NoPause(),
            ).also { it.microphoneGranted = { false } }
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
}
