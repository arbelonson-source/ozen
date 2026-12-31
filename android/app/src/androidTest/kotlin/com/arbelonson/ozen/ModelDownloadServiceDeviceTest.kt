package com.arbelonson.ozen

import android.Manifest
import android.app.ActivityManager
import android.app.Notification
import android.app.NotificationManager
import android.os.ParcelFileDescriptor
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.NetworkConditions
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.PhoneModelDownloader
import com.arbelonson.ozen.core.PhoneModelSwitch
import com.arbelonson.ozen.core.ReleaseFileFetching
import java.io.File
import java.io.RandomAccessFile
import java.net.URI
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ModelDownloadServiceDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as OzenApplication
    private val modelFiles = ModelFilesAside(app.filesDir)
    private val inUse = File(app.filesDir, "ggml-ozen-a3-q5_0.bin")
    private val target = PhoneModelCatalog.all.first { it.file == "ggml-base-q5_1.bin" }
    private val networkBefore = app.captions.networkNow
    private val fetcherBefore = app.captions.modelFetcher
    private val before = app.settings.current.value.copy()
    private val started = CountDownLatch(1)
    private val release = CountDownLatch(1)

    private val held = object : ReleaseFileFetching {
        override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) {
            started.countDown()
            assertTrue("the test never released the download", release.await(60, TimeUnit.SECONDS))
            RandomAccessFile(appendingTo, "rw").use { it.setLength(target.bytes) }
            received(target.bytes - from)
        }

        override fun sha256(file: File): String = target.source.sha256
    }

    @Before
    fun aModelIsInUseAndTheNextOneIsAboutToDownload() {
        modelFiles.hold()
        inUse.writeBytes(ByteArray(10))
        app.settings.change {
            it.languageCode = "he"
            it.phoneModelFile = null
            it.phoneSpeed = null
        }
        runCatching { instrumentation.uiAutomation.grantRuntimePermission(app.packageName, Manifest.permission.POST_NOTIFICATIONS) }
        app.captions.networkNow = { NetworkConditions.wifi }
        app.captions.modelFetcher = held
    }

    @After
    fun putBack() {
        // A download still waiting for Wi-Fi outlives the test in the app,
        // and the model list in a later test showed it as the choice.
        if (app.captions.phoneModels.switching.value != PhoneModelSwitch.Idle) {
            compose.runOnUiThread { app.captions.phoneModels.choose(inUse.name) }
        }
        release.countDown()
        app.getSystemService(NotificationManager::class.java).cancel(ModelDownloadService.ENDED_NOTIFICATION_ID)
        app.captions.networkNow = networkBefore
        app.captions.modelFetcher = fetcherBefore
        // A fetch released just above can still write the .part file, so the
        // files go once the download has let go of them.
        compose.waitUntil(10_000) {
            PhoneModelDownloader.ifNotDownloading(File(app.filesDir, target.file)) {
                File(app.filesDir, target.file).delete()
                File(app.filesDir, target.file + ".part").delete()
            }
        }
        inUse.delete()
        modelFiles.putBack()
        app.settings.change {
            it.languageCode = before.languageCode
            it.phoneModelFile = before.phoneModelFile
            it.phoneSpeed = before.phoneSpeed
            it.whisperModelVariant = before.whisperModelVariant
        }
        // The CPU lock can be released before the service stops. A new
        // download would reuse it and skip the first notification.
        compose.waitUntil("the previous download service stayed up", 10_000) {
            !ModelDownloadService.running && shown() == null && !runningInTheForeground()
        }
    }

    private fun shown(): Notification? =
        app.getSystemService(NotificationManager::class.java).activeNotifications.firstOrNull { it.id == ModelDownloadService.NOTIFICATION_ID }?.notification

    private fun ended(): Notification? =
        app.getSystemService(NotificationManager::class.java).activeNotifications.firstOrNull { it.id == ModelDownloadService.ENDED_NOTIFICATION_ID }?.notification

    @Suppress("DEPRECATION")
    private fun runningInTheForeground(): Boolean =
        app.getSystemService(ActivityManager::class.java).getRunningServices(100)
            .any { it.service.className == ModelDownloadService::class.java.name && it.foreground }

    @Test
    fun aDownloadChosenInSettingsRunsAForegroundServiceWithItsNotificationUntilTheModelIsThere() {
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Transcription engine").performScrollTo().performClick()
        compose.onNodeWithText("Speech model on the phone").performScrollTo()
        compose.onNodeWithTag("phone-model-" + target.file).performScrollTo().performClick()
        assertTrue("the download never began", started.await(10, TimeUnit.SECONDS))
        // Android may hold a new foreground service's notification back for
        // up to 10 s (once every few minutes per app).
        compose.waitUntil(15_000) { runningInTheForeground() && shown() != null }
        val notification = shown()!!
        assertEquals(target.displayName, notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString())
        assertNotNull(notification.extras.getCharSequence(Notification.EXTRA_TEXT))
        assertEquals(ModelDownloadService.CHANNEL_ID, notification.channelId)
        assertEquals(NotificationManager.IMPORTANCE_LOW, app.getSystemService(NotificationManager::class.java).getNotificationChannel(ModelDownloadService.CHANNEL_ID).importance)
        release.countDown()
        compose.waitUntil(15_000) { app.settings.current.value.phoneModelFile == target.file }
        compose.waitUntil(10_000) { !ModelDownloadService.running && shown() == null && !runningInTheForeground() }
        assertNull("a finished download left a failure notice", ended())
    }

    // Swiping Ozen out of Recents removes its task; the download, which only
    // asked to be kept going for when the person leaves the screen, went too.
    @Test
    fun aDownloadKeepsGoingWhenOzenIsSwipedAwayFromRecents() {
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Transcription engine").performScrollTo().performClick()
        compose.onNodeWithText("Speech model on the phone").performScrollTo()
        compose.onNodeWithTag("phone-model-" + target.file).performScrollTo().performClick()
        assertTrue("the download never began", started.await(10, TimeUnit.SECONDS))
        compose.waitUntil(15_000) { runningInTheForeground() && shown() != null }
        compose.runOnUiThread { app.getSystemService(ActivityManager::class.java).appTasks.forEach { it.finishAndRemoveTask() } }
        Thread.sleep(5_000)
        assertTrue("swiping Ozen away ended the download service", ModelDownloadService.running)
        assertTrue("the service left the foreground", runningInTheForeground())
        assertNotNull("the download notification went", shown())
        release.countDown()
        compose.waitUntil(15_000) { app.settings.current.value.phoneModelFile == target.file }
        compose.waitUntil(10_000) { !ModelDownloadService.running && shown() == null && !runningInTheForeground() }
    }

    @Test
    fun aDownloadThatFailsItsCheckLeavesANoticeSayingSoWhenItsNotificationGoes() {
        app.captions.modelFetcher = object : ReleaseFileFetching {
            override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) {
                RandomAccessFile(appendingTo, "rw").use { it.setLength(target.bytes) }
                received(target.bytes - from)
            }

            override fun sha256(file: File): String = "0".repeat(64)
        }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Transcription engine").performScrollTo().performClick()
        compose.onNodeWithText("Speech model on the phone").performScrollTo()
        compose.onNodeWithTag("phone-model-" + target.file).performScrollTo().performClick()
        compose.waitUntil(15_000) { app.captions.phoneModels.switching.value is PhoneModelSwitch.Failed }
        // Android can start the service after the download has failed, and until
        // it does there is no service and no notification to see either.
        compose.waitUntil("a failed download left nothing in the shade, like a finished one", 15_000) { ended() != null }
        compose.waitUntil(15_000) { !ModelDownloadService.running && shown() == null }
        val notice = ended()
        assertNotNull("a failed download left nothing in the shade, like a finished one", notice)
        assertEquals(target.displayName, notice!!.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString())
        assertEquals("The download failed. To try again, choose the model again in Settings.", notice.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString())
        assertEquals(ModelDownloadService.CHANNEL_ID, notice.channelId)
        assertEquals(null, app.settings.current.value.phoneModelFile)
    }

    private fun actionTitled(notification: Notification, title: String) =
        notification.actions?.firstOrNull { it.title.toString() == title }

    @Test
    fun theProgressNotificationHasACancelActionThatStopsTheDownload() {
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Transcription engine").performScrollTo().performClick()
        compose.onNodeWithText("Speech model on the phone").performScrollTo()
        compose.onNodeWithTag("phone-model-" + target.file).performScrollTo().performClick()
        assertTrue("the download never began", started.await(10, TimeUnit.SECONDS))
        compose.waitUntil(15_000) { runningInTheForeground() && shown() != null }
        val cancel = actionTitled(shown()!!, "Cancel")
        assertNotNull("the progress notification has no Cancel action", cancel)
        cancel!!.actionIntent.send()
        compose.waitUntil(15_000) { app.captions.phoneModels.switching.value is PhoneModelSwitch.Idle }
        compose.waitUntil(10_000) { !ModelDownloadService.running && shown() == null && !runningInTheForeground() }
        release.countDown()
        Thread.sleep(2_000)
        assertEquals(null, app.settings.current.value.phoneModelFile)
    }

    @Test
    fun theFailureNoticeHasATryAgainActionThatStartsTheDownloadAgain() {
        app.captions.modelFetcher = object : ReleaseFileFetching {
            override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) {
                RandomAccessFile(appendingTo, "rw").use { it.setLength(target.bytes) }
                received(target.bytes - from)
            }

            override fun sha256(file: File): String = "0".repeat(64)
        }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Transcription engine").performScrollTo().performClick()
        compose.onNodeWithText("Speech model on the phone").performScrollTo()
        compose.onNodeWithTag("phone-model-" + target.file).performScrollTo().performClick()
        compose.waitUntil(15_000) { app.captions.phoneModels.switching.value is PhoneModelSwitch.Failed }
        compose.waitUntil(15_000) { ended() != null }
        val again = actionTitled(ended()!!, "Try again")
        assertNotNull("the failure notice has no Try again action", again)
        app.captions.modelFetcher = held
        again!!.actionIntent.send()
        assertTrue("trying again never fetched the model", started.await(15, TimeUnit.SECONDS))
        compose.waitUntil(15_000) { ModelDownloadService.running && runningInTheForeground() }
        release.countDown()
        compose.waitUntil(15_000) { app.settings.current.value.phoneModelFile == target.file }
        // A new download reuses a running service and skips its startup path.
        compose.waitUntil(10_000) { !ModelDownloadService.running && shown() == null && !runningInTheForeground() }
    }

    @Test
    fun aDownloadThatLosesWiFiKeepsTheServiceUpAndFinishesWhenWiFiIsBack() {
        val cellularBefore = app.settings.current.value.allowCellularModelDownload
        try {
            app.settings.change { it.allowCellularModelDownload = false }
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Transcription engine").performScrollTo().performClick()
            compose.onNodeWithText("Speech model on the phone").performScrollTo()
            compose.onNodeWithTag("phone-model-" + target.file).performScrollTo().performClick()
            assertTrue("the download never began", started.await(10, TimeUnit.SECONDS))
            app.captions.networkNow = { NetworkConditions.cellular }
            release.countDown()
            compose.waitUntil(10_000) { app.captions.phoneModels.switching.value is PhoneModelSwitch.WaitingForWiFi }
            Thread.sleep(3_000)
            assertTrue("the service went while the download waited for Wi-Fi", ModelDownloadService.running)
            compose.waitUntil(15_000) { runningInTheForeground() && shown()?.extras?.getCharSequence(Notification.EXTRA_TEXT)?.startsWith("Waiting for Wi") == true }

            app.captions.networkNow = { NetworkConditions.wifi }
            compose.runOnUiThread { app.captions.phoneModels.resumeWaiting() }
            compose.waitUntil(15_000) { app.settings.current.value.phoneModelFile == target.file }
            compose.waitUntil(10_000) { !ModelDownloadService.running && shown() == null && !runningInTheForeground() }
        } finally {
            app.settings.change { it.allowCellularModelDownload = cellularBefore }
        }
    }

    @Test
    fun theCpuIsKeptAwakeOnlyWhileTheDownloadTransfersAndLetGoWhenItIsDone() {
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Transcription engine").performScrollTo().performClick()
        compose.onNodeWithText("Speech model on the phone").performScrollTo()
        compose.onNodeWithTag("phone-model-" + target.file).performScrollTo().performClick()
        assertTrue("the download never began", started.await(10, TimeUnit.SECONDS))
        compose.waitUntil(15_000) { ModelDownloadService.wakeLockHeld }
        assertTrue(heldWakeLocks(), heldWakeLocks().contains("ozen:model-download"))
        release.countDown()
        compose.waitUntil(15_000) { app.settings.current.value.phoneModelFile == target.file }
        compose.waitUntil(10_000) { !ModelDownloadService.wakeLockHeld }
        assertFalse(heldWakeLocks(), heldWakeLocks().contains("ozen:model-download"))
    }

    @Test
    fun theCpuLockIsLetGoWhileTheDownloadWaitsForWiFi() {
        val cellularBefore = app.settings.current.value.allowCellularModelDownload
        try {
            app.settings.change { it.allowCellularModelDownload = false }
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Transcription engine").performScrollTo().performClick()
            compose.onNodeWithText("Speech model on the phone").performScrollTo()
            compose.onNodeWithTag("phone-model-" + target.file).performScrollTo().performClick()
            assertTrue("the download never began", started.await(10, TimeUnit.SECONDS))
            compose.waitUntil(15_000) { ModelDownloadService.wakeLockHeld }
            app.captions.networkNow = { NetworkConditions.cellular }
            release.countDown()
            compose.waitUntil(10_000) { app.captions.phoneModels.switching.value is PhoneModelSwitch.WaitingForWiFi }
            compose.waitUntil(10_000) { !ModelDownloadService.wakeLockHeld }
            assertTrue("the service went while the download waited for Wi-Fi", ModelDownloadService.running)
            assertFalse(heldWakeLocks(), heldWakeLocks().contains("ozen:model-download"))
        } finally {
            app.settings.change { it.allowCellularModelDownload = cellularBefore }
        }
    }

    @Test
    fun anErrorWhilePostingTheProgressNotificationEndsTheServiceButNotTheAppOrTheDownload() {
        val attempts = AtomicInteger()
        ModelDownloadService.progressNotification = { context, state ->
            if (attempts.incrementAndGet() >= 2) throw IllegalStateException("fake progress notification failure")
            ModelDownloadService.notification(context, state)
        }
        try {
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Transcription engine").performScrollTo().performClick()
            compose.onNodeWithText("Speech model on the phone").performScrollTo()
            compose.onNodeWithTag("phone-model-" + target.file).performScrollTo().performClick()
            assertTrue("the download never began", started.await(10, TimeUnit.SECONDS))
            compose.waitUntil("the service never tried to update the notification", 15_000) { attempts.get() >= 2 }
            compose.waitUntil("the service did not end after its error", 15_000) { !ModelDownloadService.running && !runningInTheForeground() }
            release.countDown()
            compose.waitUntil("the download did not finish after the service's error", 15_000) { app.settings.current.value.phoneModelFile == target.file }
        } finally {
            ModelDownloadService.progressNotification = { context, state -> ModelDownloadService.notification(context, state) }
        }
    }

    @Test
    fun theServiceEntersTheForegroundEvenWhenDownloadChannelSetupThrows() {
        val setup = ModelDownloadService.channel
        val report = ModelDownloadService.reportError
        val failure = IllegalStateException("fake download channel failure")
        val foreground = AtomicReference<Boolean>()
        ModelDownloadService.channel = { throw failure }
        ModelDownloadService.reportError = { app, error ->
            // The service removes the notification immediately after reporting the error.
            if (error === failure) foreground.set(runningInTheForeground())
            report(app, error)
        }
        try {
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Transcription engine").performScrollTo().performClick()
            compose.onNodeWithText("Speech model on the phone").performScrollTo()
            compose.onNodeWithTag("phone-model-" + target.file).performScrollTo().performClick()
            assertTrue("the download never began", started.await(10, TimeUnit.SECONDS))
            compose.waitUntil("the service never reported the channel failure", 15_000) { foreground.get() != null }
            assertEquals("the service never entered the foreground before stopping", true, foreground.get())
            compose.waitUntil(15_000) { !ModelDownloadService.running && !runningInTheForeground() && shown() == null }
            release.countDown()
            compose.waitUntil(15_000) { app.settings.current.value.phoneModelFile == target.file }
        } finally {
            ModelDownloadService.channel = setup
            ModelDownloadService.reportError = report
        }
    }

    @Test
    fun anErrorBuildingTheFirstNotificationEndsTheServiceButNotTheAppOrTheDownload() {
        val attempts = AtomicInteger()
        ModelDownloadService.progressNotification = { context, state ->
            if (attempts.incrementAndGet() == 1) throw IllegalStateException("fake first notification failure")
            ModelDownloadService.notification(context, state)
        }
        try {
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Transcription engine").performScrollTo().performClick()
            compose.onNodeWithText("Speech model on the phone").performScrollTo()
            compose.onNodeWithTag("phone-model-" + target.file).performScrollTo().performClick()
            assertTrue("the download never began", started.await(10, TimeUnit.SECONDS))
            compose.waitUntil("the service did not end after its error", 15_000) { attempts.get() > 0 && !ModelDownloadService.running && !runningInTheForeground() }
            release.countDown()
            compose.waitUntil("the download did not finish after the service's error", 15_000) { app.settings.current.value.phoneModelFile == target.file }
        } finally {
            ModelDownloadService.progressNotification = { context, state -> ModelDownloadService.notification(context, state) }
        }
    }

    @Test
    fun aDownloadThatFailsAfterTheServiceHadAnErrorIsStillShownAsFailedInSettings() {
        app.captions.modelFetcher = object : ReleaseFileFetching {
            override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) {
                started.countDown()
                assertTrue("the test never released the download", release.await(60, TimeUnit.SECONDS))
                RandomAccessFile(appendingTo, "rw").use { it.setLength(target.bytes) }
                received(target.bytes - from)
            }

            override fun sha256(file: File): String = "0".repeat(64)
        }
        val attempted = CountDownLatch(1)
        ModelDownloadService.progressNotification = { _, _ ->
            attempted.countDown()
            throw IllegalStateException("fake notification failure")
        }
        try {
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Transcription engine").performScrollTo().performClick()
            compose.onNodeWithText("Speech model on the phone").performScrollTo()
            compose.onNodeWithTag("phone-model-" + target.file).performScrollTo().performClick()
            assertTrue("the download never began", started.await(10, TimeUnit.SECONDS))
            assertTrue("the notification failure never ran", attempted.await(10, TimeUnit.SECONDS))
            compose.waitUntil("the service did not end after its error", 15_000) { !ModelDownloadService.running && !runningInTheForeground() }
            release.countDown()
            compose.waitUntil(15_000) { app.captions.phoneModels.switching.value is PhoneModelSwitch.Failed }
            compose.onNodeWithText("The download failed. Choose the model again to try again.").performScrollTo().assertExists()
        } finally {
            ModelDownloadService.progressNotification = { context, state -> ModelDownloadService.notification(context, state) }
        }
    }

    /** The wake locks held now; the report's log further down keeps released ones too. */
    private fun heldWakeLocks(): String {
        val output = instrumentation.uiAutomation.executeShellCommand("dumpsys power")
        val report = ParcelFileDescriptor.AutoCloseInputStream(output).bufferedReader().use { it.readLines() }
        return report.dropWhile { !it.startsWith("Wake Locks: size=") }.takeWhile { it.isNotBlank() }.joinToString("\n")
    }
}
