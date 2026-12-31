package com.arbelonson.ozen

import android.Manifest
import android.app.Activity
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.os.ParcelFileDescriptor
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performClick
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry
import androidx.test.runner.lifecycle.Stage
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.StartupResources
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.tr
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.TimeUnit
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executor
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class StartCaptionsDeviceTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val app = context.applicationContext as OzenApplication

    @get:Rule
    val compose = createEmptyComposeRule()

    private fun shown(text: String) = compose.onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty()

    private fun waitStarted() {
        val until = System.currentTimeMillis() + 15_000
        while (app.captions.pipeline.phase == PipelinePhase.Idle && System.currentTimeMillis() < until) Thread.sleep(100)
        assertTrue("never started: ${app.captions.pipeline.phase}", app.captions.pipeline.phase != PipelinePhase.Idle)
    }

    @After
    fun stopCaptions() {
        instrumentation.runOnMainSync {
            if (app.captions.pipeline.phase != PipelinePhase.Idle) app.captions.pipeline.stop()
            app.captions.launchHandled = true
        }
    }

    private val entry = ComponentName(context, "com.arbelonson.ozen.StartCaptions")

    private fun startIntent() = Intent().setComponent(entry).setAction(StartCaptionsRequest.ACTION)

    private fun screensOnMain(): List<Activity> {
        val monitor = ActivityLifecycleMonitorRegistry.getInstance()
        return listOf(Stage.RESUMED, Stage.STARTED, Stage.PAUSED).flatMap { monitor.getActivitiesInStage(it) }.filterIsInstance<MainActivity>()
    }

    private fun openScreens(): List<Activity> {
        var found = emptyList<Activity>()
        instrumentation.runOnMainSync { found = screensOnMain() }
        return found
    }

    private fun closeScreens() {
        instrumentation.runOnMainSync { screensOnMain().forEach { it.finish() } }
        val until = System.currentTimeMillis() + 5_000
        while (openScreens().isNotEmpty() && System.currentTimeMillis() < until) Thread.sleep(100)
    }

    private fun shell(command: String): String =
        ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).use { it.readBytes().decodeToString() }

    private fun staysStopped(seconds: Int) {
        val until = System.currentTimeMillis() + seconds * 1_000L
        while (System.currentTimeMillis() < until) {
            assertEquals("the captions started", PipelinePhase.Idle, app.captions.pipeline.phase)
            Thread.sleep(100)
        }
    }

    private fun stopped() {
        instrumentation.runOnMainSync {
            app.captions.launchHandled = true
            if (app.captions.pipeline.phase != PipelinePhase.Idle) app.captions.pipeline.stop()
        }
        val until = System.currentTimeMillis() + 10_000
        while (app.captions.pipeline.phase != PipelinePhase.Idle && System.currentTimeMillis() < until) Thread.sleep(100)
        assertEquals(PipelinePhase.Idle, app.captions.pipeline.phase)
    }

    @Test
    fun openingTheAppWithTheStartActionWhileCaptionsAreStoppedStartsThem() {
        instrumentation.uiAutomation.grantRuntimePermission(app.packageName, Manifest.permission.RECORD_AUDIO)
        stopped()
        ActivityScenario.launch<MainActivity>(startIntent()).use {
            val until = System.currentTimeMillis() + 15_000
            while (app.captions.pipeline.phase == PipelinePhase.Idle && System.currentTimeMillis() < until) Thread.sleep(100)
            assertTrue("never started: ${app.captions.pipeline.phase}", app.captions.pipeline.phase != PipelinePhase.Idle)
        }
    }

    @Test
    fun openingTheAppWithTheStartActionDuringTheWalkthroughDoesNotStartCaptions() {
        instrumentation.uiAutomation.grantRuntimePermission(app.packageName, Manifest.permission.RECORD_AUDIO)
        stopped()
        app.settings.change { it.hasCompletedOnboarding = false }
        try {
            ActivityScenario.launch<MainActivity>(startIntent()).use {
                val until = System.currentTimeMillis() + 3_000
                while (System.currentTimeMillis() < until) {
                    assertEquals("the captions started", PipelinePhase.Idle, app.captions.pipeline.phase)
                    Thread.sleep(100)
                }
            }
        } finally {
            app.settings.change { it.hasCompletedOnboarding = true }
        }
    }

    @Test
    fun anOpenAppBroughtForwardWithTheStartActionStartsStoppedCaptions() {
        instrumentation.uiAutomation.grantRuntimePermission(app.packageName, Manifest.permission.RECORD_AUDIO)
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            stopped()
            scenario.onActivity { it.startActivity(startIntent()) }
            val until = System.currentTimeMillis() + 15_000
            while (app.captions.pipeline.phase == PipelinePhase.Idle && System.currentTimeMillis() < until) Thread.sleep(100)
            assertTrue("never started: ${app.captions.pipeline.phase}", app.captions.pipeline.phase != PipelinePhase.Idle)
        }
    }

    @Test
    fun theStartActionWithSettingsOrHistoryOpenBringsTheCaptionsToTheFront() {
        instrumentation.uiAutomation.grantRuntimePermission(app.packageName, Manifest.permission.RECORD_AUDIO)
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            stopped()
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Maintenance").performScrollTo().performClick()
            compose.waitUntil(5_000) { shown("Diagnostics") }
            scenario.onActivity { it.startActivity(startIntent()) }
            waitStarted()
            compose.waitUntil(10_000) { !shown("Diagnostics") }

            stopped()
            compose.onNodeWithText("History").performClick()
            compose.waitUntil(5_000) { shown("Delete all") }
            scenario.onActivity { it.startActivity(startIntent()) }
            waitStarted()
            compose.waitUntil(10_000) { !shown("Delete all") }
            compose.onNodeWithText("Settings").assertExists()
        }
    }

    @Test
    fun theAppIconHasAStartCaptionsShortcutThatCarriesTheStartAction() {
        ShortcutManagerCompat.removeAllDynamicShortcuts(context)
        ActivityScenario.launch(MainActivity::class.java).use {
            // The shortcut is handed to the system off the main thread, which launching the app does not wait for.
            val found = { ShortcutManagerCompat.getDynamicShortcuts(context).firstOrNull { it.id == "start-captions" } }
            val until = System.currentTimeMillis() + 5_000
            while (found() == null && System.currentTimeMillis() < until) Thread.sleep(50)
            val shortcut = found()
            assertNotNull("no start-captions shortcut", shortcut)
            assertEquals(tr("התחלת כתוביות", "Start captions"), shortcut!!.shortLabel.toString())
            assertEquals(tr("התחלת כתוביות", "Start captions"), shortcut.longLabel.toString())
            assertEquals(StartCaptionsRequest.ACTION, shortcut.intent.action)
            assertEquals(entry.className, shortcut.intent.component?.className)
        }
    }

    // Handing the shortcut to the system is a call into it, made at every
    // open of the app on its main thread.
    @Test
    fun theStartCaptionsShortcutIsHandedToTheSystemOffTheMainThread() {
        val held = CopyOnWriteArrayList<Runnable>()
        val work = StartCaptionsRequest.shortcutWork
        StartCaptionsRequest.shortcutWork = Executor { held += it }
        val published = { ShortcutManagerCompat.getDynamicShortcuts(context).any { it.id == StartCaptionsRequest.SHORTCUT_ID } }
        try {
            val earlier = CountDownLatch(1)
            work.execute { earlier.countDown() }
            assertTrue("an earlier hand-off never finished", earlier.await(10, TimeUnit.SECONDS))
            ShortcutManagerCompat.removeAllDynamicShortcuts(context)
            var waited = false
            instrumentation.runOnMainSync {
                val previous = StartupResources.onMainThreadWaited
                try {
                    StartupResources.onMainThreadWaited = { waited = true }
                    Localization.withLanguage(UILanguage.French) { StartCaptionsRequest.publishShortcut(context) }
                } finally {
                    StartupResources.onMainThreadWaited = previous
                }
            }
            assertFalse("the shortcut waited for translations on the main thread", waited)
            assertFalse("the shortcut was handed to the system on the main thread", published())
            Localization.withLanguage(UILanguage.English) { held.forEach { it.run() } }
            assertTrue("the shortcut never reached the system", published())
            val shortcut = ShortcutManagerCompat.getDynamicShortcuts(context).single { it.id == StartCaptionsRequest.SHORTCUT_ID }
            assertEquals(tr("התחלת כתוביות", "Start captions", UILanguage.French), shortcut.shortLabel.toString())
        } finally {
            StartCaptionsRequest.shortcutWork = work
        }
    }

    @Test
    fun theQuickSettingsTileOpensTheAppWithTheStartActionThroughAnImmutablePendingIntent() {
        val launch = StartCaptionsRequest.launchIntent(context)
        assertEquals(StartCaptionsRequest.ACTION, launch.action)
        assertEquals(entry.className, launch.component?.className)
        assertTrue(launch.flags and Intent.FLAG_ACTIVITY_NEW_TASK != 0)
        val made = StartCaptionsRequest.launchPendingIntent(context)
        val same = PendingIntent.getActivity(context, 0, launch, PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE)
        assertNotNull(same)
        assertEquals(made, same)
    }

    @Test
    fun theTileServiceIsDeclaredForQuickSettingsAndGuardedByTheSystemPermission() {
        val info = context.packageManager.getServiceInfo(ComponentName(context, CaptionsTileService::class.java), PackageManager.GET_META_DATA)
        assertEquals("android.permission.BIND_QUICK_SETTINGS_TILE", info.permission)
        assertTrue(info.exported)
        val handlers = context.packageManager.queryIntentServices(
            Intent("android.service.quicksettings.action.QS_TILE").setPackage(context.packageName),
            0,
        )
        assertTrue(handlers.any { it.serviceInfo.name == CaptionsTileService::class.java.name })
    }

    // Another app sends the start action straight to the main screen, as an
    // app with no rights over Ozen can; the screen opens and stays stopped.
    @Test
    fun anotherAppSendingTheStartActionToTheMainScreenOnlyOpensTheApp() {
        instrumentation.uiAutomation.grantRuntimePermission(app.packageName, Manifest.permission.RECORD_AUDIO)
        stopped()
        instrumentation.runOnMainSync { app.captions.launchHandled = false }
        try {
            val target = "${context.packageName}/${MainActivity::class.java.name}"
            shell("am start -W -a ${StartCaptionsRequest.ACTION} -n $target")
            val until = System.currentTimeMillis() + 10_000
            while (openScreens().isEmpty() && System.currentTimeMillis() < until) Thread.sleep(100)
            assertTrue("the app never opened", openScreens().isNotEmpty())
            staysStopped(10)
        } finally {
            closeScreens()
        }
    }

    @Test
    fun anotherAppSendingTheStartActionToAnAppAlreadyOpenLeavesCaptionsStopped() {
        instrumentation.uiAutomation.grantRuntimePermission(app.packageName, Manifest.permission.RECORD_AUDIO)
        ActivityScenario.launch(MainActivity::class.java).use {
            stopped()
            shell("am start -W -a ${StartCaptionsRequest.ACTION} -n ${context.packageName}/${MainActivity::class.java.name}")
            staysStopped(10)
        }
    }

    @Test
    fun theStartCaptionsEntryLeadsToTheMainScreenAndIsClosedToOtherApps() {
        val info = context.packageManager.getActivityInfo(entry, 0)
        assertFalse("other apps can reach the start-captions entry", info.exported)
        assertEquals(MainActivity::class.java.name, info.targetActivity)
    }

    @Test
    fun theStartCaptionsShortcutsOwnIntentStartsStoppedCaptions() {
        instrumentation.uiAutomation.grantRuntimePermission(app.packageName, Manifest.permission.RECORD_AUDIO)
        ShortcutManagerCompat.removeAllDynamicShortcuts(context)
        ActivityScenario.launch(MainActivity::class.java).use { }
        val found = { ShortcutManagerCompat.getDynamicShortcuts(context).firstOrNull { it.id == StartCaptionsRequest.SHORTCUT_ID } }
        val until = System.currentTimeMillis() + 5_000
        while (found() == null && System.currentTimeMillis() < until) Thread.sleep(50)
        val shortcut = found()
        assertNotNull("no start-captions shortcut", shortcut)
        stopped()
        try {
            context.startActivity(Intent(shortcut!!.intent).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK))
            waitStarted()
        } finally {
            closeScreens()
        }
    }

    @Test
    fun theQuickSettingsTilesPendingIntentStartsStoppedCaptionsInAnOpenApp() {
        instrumentation.uiAutomation.grantRuntimePermission(app.packageName, Manifest.permission.RECORD_AUDIO)
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            stopped()
            scenario.onActivity { StartCaptionsRequest.launchPendingIntent(it).send() }
            waitStarted()
        }
    }
}
