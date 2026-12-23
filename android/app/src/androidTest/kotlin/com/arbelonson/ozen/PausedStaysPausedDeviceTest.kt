package com.arbelonson.ozen

import android.Manifest
import android.content.ComponentName
import android.content.Intent
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.PipelinePhase
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PausedStaysPausedDeviceTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val app = context.applicationContext as OzenApplication
    private val soundsBefore = app.settings.current.value.soundAlerts

    @Before
    fun setUp() {
        instrumentation.uiAutomation.grantRuntimePermission(app.packageName, Manifest.permission.RECORD_AUDIO)
        app.settings.change {
            it.hasCompletedOnboarding = true
            it.soundAlerts = it.soundAlerts.copy(isEnabled = true)
        }
        stopEverything()
        PreferencesHandPauseStore(context).pausedAt = null
        PreferencesSoundsOnlyStore(context).chosen = false
    }

    @After
    fun restore() {
        stopEverything()
        PreferencesHandPauseStore(context).pausedAt = null
        PreferencesSoundsOnlyStore(context).chosen = false
        app.settings.change { it.soundAlerts = soundsBefore }
    }

    private fun stopEverything() {
        instrumentation.runOnMainSync {
            app.captions.launchHandled = true
            if (app.captions.pipeline.phase != PipelinePhase.Idle || app.captions.pipeline.soundsOnlyChosen) app.captions.pipeline.stop()
        }
        waitFor("captions never stopped: ${app.captions.pipeline.phase}", seconds = 30) { app.captions.pipeline.phase == PipelinePhase.Idle && !app.captions.pipeline.soundsOnlyChosen }
    }

    private fun waitFor(failure: String, seconds: Int = 15, what: () -> Boolean) {
        val until = System.currentTimeMillis() + seconds * 1_000L
        while (!what() && System.currentTimeMillis() < until) Thread.sleep(100)
        assertTrue(failure, what())
    }

    private fun captionsRunning() = app.captions.pipeline.phase != PipelinePhase.Idle && app.captions.pipeline.phase != PipelinePhase.Paused

    private fun captionsStayOff(seconds: Int) {
        val until = System.currentTimeMillis() + seconds * 1_000L
        while (System.currentTimeMillis() < until) {
            assertTrue("the captions started: ${app.captions.pipeline.phase}", !captionsRunning())
            Thread.sleep(100)
        }
    }

    // What is left after Android ends the app in the background: nothing in
    // memory, the screen gone, and only what was written to the phone.
    private fun androidEndsTheApp() {
        instrumentation.runOnMainSync {
            if (app.captions.pipeline.phase != PipelinePhase.Idle) app.captions.pipeline.stop()
            app.captions.launchHandled = false
        }
    }

    private fun runCaptionsThenPauseThem() {
        ActivityScenario.launch(MainActivity::class.java).use {
            ListeningService.start(context)
            waitFor("captions never started") { captionsRunning() }
            ListeningService.pause(context)
            waitFor("captions never paused: ${app.captions.pipeline.phase}") { !captionsRunning() }
        }
    }

    @Test
    fun captionsPausedByHandStayPausedWhenTheAppIsOpenedAgainAfterAndroidEndedIt() {
        runCaptionsThenPauseThem()
        androidEndsTheApp()
        ActivityScenario.launch(MainActivity::class.java).use {
            captionsStayOff(8)
        }
    }

    @Test
    fun captionsStartedAgainAfterAPauseStartByThemselvesAfterAndroidEndedTheApp() {
        runCaptionsThenPauseThem()
        ActivityScenario.launch(MainActivity::class.java).use {
            ListeningService.start(context)
            waitFor("captions never started again") { captionsRunning() }
        }
        androidEndsTheApp()
        ActivityScenario.launch(MainActivity::class.java).use {
            waitFor("captions did not start on opening") { captionsRunning() }
        }
    }

    @Test
    fun theStartCaptionsShortcutStillStartsCaptionsPausedByHand() {
        runCaptionsThenPauseThem()
        androidEndsTheApp()
        val shortcut = Intent().setComponent(ComponentName(context, StartCaptionsRequest.ENTRY)).setAction(StartCaptionsRequest.ACTION)
        ActivityScenario.launch<MainActivity>(shortcut).use {
            waitFor("the shortcut did not start captions") { captionsRunning() }
        }
    }

    @Test
    fun aNightOfSoundsOnlyOpenedAfterAndroidEndedTheAppListensForSoundsAloneAgain() {
        PreferencesSoundsOnlyStore(context).chosen = true
        androidEndsTheApp()
        ActivityScenario.launch(MainActivity::class.java).use {
            waitFor("sounds alone did not come back: ${app.captions.pipeline.phase}") { app.captions.pipeline.isListeningForSoundsOnly }
            captionsStayOff(5)
        }
    }

    @Test
    fun aNightOfSoundsOnlyThatThePhoneRestartedStaysSoundsOnlyWhenTheAppIsOpened() {
        PreferencesSoundsOnlyStore(context).chosen = true
        androidEndsTheApp()
        instrumentation.runOnMainSync {
            assertTrue(app.captions.resumeAfterRestart())
            app.captions.listen(afterRestart = true)
        }
        waitFor("the restart did not listen for sounds alone: ${app.captions.pipeline.phase}") { app.captions.pipeline.isListeningForSoundsOnly }
        ActivityScenario.launch(MainActivity::class.java).use {
            captionsStayOff(8)
            assertEquals("sounds alone was dropped", true, app.captions.pipeline.soundsOnlyChosen)
        }
    }
}
