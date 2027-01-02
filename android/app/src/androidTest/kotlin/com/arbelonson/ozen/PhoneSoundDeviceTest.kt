package com.arbelonson.ozen

import android.Manifest
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.ParcelFileDescriptor
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isSelectable
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AppLanguage
import com.arbelonson.ozen.core.PhoneSound
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.TranscriptionEngineKind
import java.io.File
import kotlin.math.PI
import kotlin.math.sin
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PhoneSoundDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as OzenApplication

    private val language = app.settings.current.value.appLanguage
    private val preferred = app.settings.current.value.preferredInputUID

    @After
    fun stopCaptions() {
        compose.runOnUiThread {
            app.captions.pipeline.stop()
            app.captions.endPhoneSound()
            app.getSharedPreferences("ozen-caption-source", 0).edit().remove("playback").remove("microphone-notice").commit()
            app.settings.change {
                it.appLanguage = language
                it.preferredInputUID = preferred
            }
        }
    }

    private fun shell(command: String) {
        ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).use { it.readBytes() }
    }

    private fun within(millis: Long, check: () -> Boolean): Boolean {
        val until = System.currentTimeMillis() + millis
        while (System.currentTimeMillis() < until) {
            if (check()) return true
            Thread.sleep(100)
        }
        return check()
    }

    private fun assertWithin(millis: Long, message: () -> String, check: () -> Boolean) {
        if (!within(millis, check)) fail(message())
    }

    private fun toneForTwoSeconds() {
        val rate = 16_000
        val samples = ShortArray(rate * 2) { (sin(2 * PI * 1_000 * it / rate) * 3_000).toInt().toShort() }
        val track = AudioTrack.Builder()
            .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
            .setAudioFormat(AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT).setSampleRate(rate).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
            .setBufferSizeInBytes(samples.size * 2)
            .setTransferMode(AudioTrack.MODE_STATIC)
            .build()
        track.write(samples, 0, samples.size)
        track.play()
    }

    private fun startOnMicrophone() {
        instrumentation.uiAutomation.grantRuntimePermission(app.packageName, Manifest.permission.RECORD_AUDIO)
        shell("appops set ${app.packageName} PROJECT_MEDIA allow")
        app.settings.change { it.appLanguage = AppLanguage.English }
        compose.activityRule.scenario.recreate()
        // The input only changes while captions listen, and on the phone's
        // own engine they listen only with its model on the phone. GitHub's
        // emulator has no model files, and the captions there never got past
        // starting.
        val settings = app.settings.current.value
        val model = File(app.filesDir, settings.phoneModel.file)
        assumeTrue("put the model at ${model.path}", settings.engine != TranscriptionEngineKind.WhisperKit || model.exists())
        compose.runOnUiThread { app.captions.listen() }
        assertWithin(90_000, { "captions never listened: ${app.captions.pipeline.phase}" }) { app.captions.pipeline.phase == PipelinePhase.Listening }
    }

    @Test fun handStop() = handEnd(stop = true)
    @Test fun handPause() = handEnd(stop = false)
    @Test fun handStopThenRecreation() = handEnd(stop = true, recreate = true)

    private fun handEnd(stop: Boolean, recreate: Boolean = false) {
        startOnMicrophone()
        choosePhoneSound()
        compose.onNodeWithText("Close").performClick()
        compose.onNodeWithText("Close").performClick()
        if (stop) compose.onNodeWithTag(STATUS_BUTTON).performClick()
        else compose.runOnUiThread { app.captions.pause() }
        assertWithin(10_000, { "the old sharing service never stopped" }) {
            !ListeningService.running && !app.captions.pipeline.phase.isListening
        }
        if (recreate) {
            assertTrue("fresh capture still blocked", !AndroidAudioCapture(app).needsCaptionSource)
            recreateSession()
        }
        compose.onNodeWithTag(STATUS_BUTTON).performClick()
        assertWithin(30_000, {
            val session = app.captions
            "microphone captions did not return: ${session.pipeline.phase}, blocked=${session.audio.needsCaptionSource}, playback=${session.audio.capturingPlayback}, route=${session.audio.inputInUse?.uid}"
        }) {
            app.captions.pipeline.phase.isListening && !app.captions.audio.capturingPlayback &&
                app.captions.audio.inputInUse != null
        }
        assertTrue(CaptionState.screen.value.phoneSoundStopped)
    }

    private fun recreateSession() {
        compose.runOnUiThread {
            app.captions.close()
            CaptionState.clear()
            val fresh = CaptionSession(app, app.settings, app.homeServerCode, app.cloudKeys)
            fresh.launchHandled = true
            app.replaceCaptions(fresh)
        }
        compose.activityRule.scenario.recreate()
    }

    @Test fun processLostWhileSharingRequiresChoice() {
        startOnMicrophone()
        choosePhoneSound()
        compose.onNodeWithText("Close").performClick()
        compose.onNodeWithText("Close").performClick()
        assertTrue(AndroidAudioCapture(app).needsCaptionSource)
        compose.runOnUiThread {
            app.captions.endPhoneSound()
            app.captions.stopFromNotification(byHand = false)
        }
        assertTrue(within(10_000) { !ListeningService.running })
        recreateSession()
        compose.runOnUiThread { app.captions.listen(afterRestart = true) }
        assertWithin(10_000, { "restart lost the sharing choice" }) {
            CaptionState.screen.value.needsCaptionSource && app.captions.pipeline.isListeningForSoundsOnly
        }
        assertTrue(!app.captions.pipeline.phase.isListening)
        compose.onNodeWithText(PhoneSound.chooseAgain).assertIsDisplayed()
    }

    @Test fun startAfterUnexpectedLossOpensPicker() {
        startOnMicrophone()
        choosePhoneSound()
        compose.onNodeWithText("Close").performClick()
        compose.onNodeWithText("Close").performClick()
        assertTrue(AndroidAudioCapture(app).needsCaptionSource)
        compose.runOnUiThread { (app.captions.audio as AndroidAudioCapture).projectionEnded() }
        compose.onNodeWithTag(STATUS_BUTTON).performClick()
        compose.waitUntil(5_000) {
            compose.onAllNodes(hasText("Sound playing on this phone") and isSelectable()).fetchSemanticsNodes().isNotEmpty()
        }
        assertTrue(app.captions.audio.needsCaptionSource && !app.captions.pipeline.phase.isListening)
    }

    @Test
    fun aToneThePhonePlaysRaisesTheInputLevelAndTheProjectionStoppingBringsTheMicrophoneBack() {
        startOnMicrophone()
        val savedBefore = app.settings.current.value.preferredInputUID
        val microphone = app.captions.pipeline.selectedInputUID
        assertNotEquals(PhoneSound.UID, microphone)
        Thread.sleep(1_000)
        val roomTone = app.captions.pipeline.inputLevel

        choosePhoneSound()
        compose.onNodeWithText("Close").performClick()
        compose.onNodeWithText("Close").performClick()
        assertEquals(savedBefore, app.settings.current.value.preferredInputUID)

        assertTrue(AndroidAudioCapture(app).needsCaptionSource)
        val capture = app.captions.audio as AndroidAudioCapture
        compose.runOnUiThread {
            capture.silencedChanged(true)
            assertTrue(!CaptionState.screen.value.interruptedBySystem)
            assertEquals(PhoneSound.UID, capture.selectedInputUID)
        }
        var loudest = 0f
        Thread { toneForTwoSeconds() }.start()
        val until = System.currentTimeMillis() + 2_000
        while (System.currentTimeMillis() < until) {
            loudest = maxOf(loudest, app.captions.pipeline.inputLevel)
            Thread.sleep(50)
        }
        assertTrue("level $loudest never rose above the room tone $roomTone", loudest > roomTone + 0.05f)

        compose.runOnUiThread { (app.captions.audio as AndroidAudioCapture).projectionEnded() }
        assertTrue("the microphone did not come back", within(10_000) { app.captions.pipeline.selectedInputUID == microphone })
        assertEquals(savedBefore, app.settings.current.value.preferredInputUID)
        compose.waitUntil(5_000) {
            compose.onAllNodesWithText(PhoneSound.chooseAgain).fetchSemanticsNodes().isNotEmpty()
        }

        assertTrue(!app.captions.pipeline.phase.isListening && AndroidAudioCapture(app).needsCaptionSource)
        compose.onNodeWithText(PhoneSound.chooseAgain).assertIsDisplayed().assertHasClickAction().performClick()
        choosePhoneSound(openPicker = false)
        val audio = app.captions.audio
        // Sound alerts alone release the model. Give the second load the
        // same budget as the first, then check the recorder separately.
        assertWithin(90_000, { "captions never resumed: ${app.captions.pipeline.phase}" }) {
            app.captions.pipeline.phase.isListening
        }
        assertTrue("playback never reached the recorder", within(10_000) { audio.capturingPlayback })
        toneForTwoSeconds()
        compose.runOnUiThread { app.captions.listenForSoundsOnly() }
        assertTrue("sound alerts did not return to the microphone", within(10_000) {
            app.captions.pipeline.isListeningForSoundsOnly && !audio.capturingPlayback &&
                audio.selectedInputUID == microphone && audio.inputInUse?.uid == microphone
        })
        assertEquals(savedBefore, app.settings.current.value.preferredInputUID)
        compose.runOnUiThread { app.captions.listen(afterRestart = true) }
        compose.waitForIdle()
        assertTrue(audio.needsCaptionSource && !app.captions.pipeline.phase.isListening)
        compose.runOnUiThread { assertTrue(app.captions.selectInput(requireNotNull(microphone))) }
        assertTrue(!audio.needsCaptionSource && !AndroidAudioCapture(app).needsCaptionSource)
    }

    private fun choosePhoneSound(openPicker: Boolean = true) {
        if (openPicker) {
            // A slow start can outlast the toolbar. Reveal it just as a listener would.
            if (compose.onAllNodesWithText("Show the buttons").fetchSemanticsNodes().isNotEmpty()) {
                compose.onNodeWithContentDescription("Show the buttons").performClick()
            }
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithContentDescription("Choose microphone").performClick()
        }
        val playback = hasText("Sound playing on this phone") and isSelectable()
        compose.waitUntil(5_000) { compose.onAllNodes(playback).fetchSemanticsNodes().isNotEmpty() }
        compose.onNode(playback).performScrollTo().performClick()
        if (app.settings.current.value.soundAlerts.isEnabled) {
            compose.onNodeWithText(PhoneSound.roomWarning).assertExists()
            compose.onNodeWithText("Share").performClick()
        }
        assertTrue(
            "phone sound was not chosen; if the system's sharing dialog is showing, the appops route did not skip it on this image",
            within(15_000) { app.captions.pipeline.selectedInputUID == PhoneSound.UID },
        )
    }
}
