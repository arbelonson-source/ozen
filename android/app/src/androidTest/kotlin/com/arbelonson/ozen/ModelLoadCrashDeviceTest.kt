package com.arbelonson.ozen

import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AppLanguage
import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.NetworkConditions
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.PhoneModelSwitch
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.ReleaseFileFetching
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.whisper.PreferencesMarkerStore
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.net.URI
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test

class ModelLoadCrashDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OzenApplication
    private val before: AppSettings = app.settings.current.value.copy()
    private val heavy = "ggml-ivrit-large-v3-turbo.bin"
    private val modelFiles = ModelFilesAside(app.filesDir)

    @Before
    fun markTheHeavyModelAsLoadingWhenTheAppWasEnded() {
        app.settings.change {
            it.appLanguage = AppLanguage.English
            it.hasCompletedOnboarding = true
            it.engine = TranscriptionEngineKind.WhisperKit
            it.spokenLanguage = UILanguage.Hebrew
            it.phoneModelFile = heavy
        }
        PreferencesMarkerStore(app).write("loading $heavy")
        app.captions.checkLoadMarker()
        app.captions.launchHandled = false
        compose.activityRule.scenario.recreate()
        compose.waitUntil(10_000) { Localization.language == UILanguage.English }
    }

    @After
    fun restore() {
        compose.runOnUiThread { app.captions.pipeline.stop() }
        app.captions.launchHandled = true
        app.captions.dismissLoadCrash()
        PreferencesMarkerStore(app).clear()
        app.settings.change {
            it.appLanguage = before.appLanguage
            it.hasCompletedOnboarding = before.hasCompletedOnboarding
            it.engine = before.engine
            it.spokenLanguage = before.spokenLanguage
            it.phoneModelFile = before.phoneModelFile
            it.whisperModelVariant = before.whisperModelVariant
        }
    }

    @Test
    fun aMarkedModelShowsTheCardAndKeepsTheCaptionsStoppedUntilTryAgain() {
        compose.waitUntil(10_000) { compose.onAllNodesWithTag("model-load-crash").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Ozen closed while setting up the speech model").assertExists()
        val until = System.currentTimeMillis() + 3_000
        while (System.currentTimeMillis() < until) {
            assertEquals("the captions started on their own", PipelinePhase.Idle, app.captions.pipeline.phase)
            Thread.sleep(100)
        }
        compose.onNodeWithTag("model-load-crash-switch").assertExists()
        compose.onNodeWithTag("model-load-crash-retry").performClick()
        compose.waitUntil(10_000) { app.captions.pipeline.phase != PipelinePhase.Idle }
        compose.onNodeWithTag("model-load-crash").assertDoesNotExist()
    }

    @Test
    fun aScreenReaderHearsTheCardAndItsChoicesAreButtons() {
        val isOnBefore = ScreenReader.isOn
        val announceBefore = ScreenReader.announce
        val heard = CopyOnWriteArrayList<String>()
        try {
            ScreenReader.forgetSaid()
            ScreenReader.isOn = { true }
            ScreenReader.announce = { _, text -> heard += text }
            compose.activityRule.scenario.recreate()
            compose.waitUntil(10_000) { compose.onAllNodesWithTag("model-load-crash").fetchSemanticsNodes().isNotEmpty() }
            compose.waitUntil(5_000) { heard.any { it.startsWith("Ozen closed while setting up the speech model.") && "is lighter" in it } }
            compose.onNodeWithText("Ozen closed while setting up the speech model").assert(isHeading())
            for (tag in listOf("model-load-crash-retry", "model-load-crash-switch")) {
                compose.onNodeWithTag(tag).assert(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Button))
            }
        } finally {
            ScreenReader.isOn = isOnBefore
            ScreenReader.announce = announceBefore
        }
    }

    @Test
    fun switchingOfflineKeepsTheCardSayingWhyAndTheCaptionsStartOnceTheLighterModelIsIn() {
        compose.waitUntil(10_000) { compose.onAllNodesWithTag("model-load-crash").fetchSemanticsNodes().isNotEmpty() }
        val lighter = requireNotNull(app.captions.loadCrash.showing.value?.lighter).file
        // Once there is Wi-Fi again the lighter model comes back from the
        // side, where the test put it. A phone without it (GitHub's emulator)
        // starts a real download instead, and the switch it leaves running
        // took the Switch button away in the next test.
        val lighterFile = File(app.filesDir, lighter)
        assumeTrue("put the model at ${lighterFile.path}", lighterFile.exists())
        val networkBefore = app.captions.networkNow
        val freeBefore = app.captions.freeSpace
        val heavyFile = File(app.filesDir, heavy)
        val standIn = !heavyFile.exists()
        try {
            // The model that crashed has to be on the phone, or Switch only
            // changes the choice and nothing needs downloading.
            if (standIn) heavyFile.writeText("stands in for the model that crashed")
            modelFiles.hold(keep = heavy)
            app.captions.freeSpace = { 8_000_000_000L }
            app.captions.networkNow = { NetworkConditions.offline }
            compose.onNodeWithTag("model-load-crash-switch").performClick()
            compose.waitUntil(5_000) { app.captions.phoneModels.switching.value is PhoneModelSwitch.Offline }
            compose.waitForIdle()
            compose.onNodeWithTag("model-load-crash").assertExists()
            compose.onNodeWithTag("model-load-crash-status").assert(hasText("There is no internet connection to download it."))
            assertEquals(PipelinePhase.Idle, app.captions.pipeline.phase)

            modelFiles.putBack()
            app.captions.networkNow = { NetworkConditions.wifi }
            app.captions.phoneModels.resumeWaiting()
            compose.waitUntil(10_000) { app.captions.pipeline.phase != PipelinePhase.Idle }
            compose.waitUntil(5_000) { compose.onAllNodesWithTag("model-load-crash").fetchSemanticsNodes().isEmpty() }
            assertEquals(lighter, app.settings.current.value.phoneModel.file)
            assertEquals(PhoneModelSwitch.Idle, app.captions.phoneModels.switching.value)
        } finally {
            app.captions.networkNow = networkBefore
            app.captions.freeSpace = freeBefore
            modelFiles.putBack()
            if (standIn) heavyFile.delete()
        }
    }

    @Test
    fun startingTheCaptionsAnotherWayTakesTheCardAwayEvenWhenTheModelIsNotThere() {
        compose.waitUntil(10_000) { compose.onAllNodesWithTag("model-load-crash").fetchSemanticsNodes().isNotEmpty() }
        compose.runOnUiThread { app.captions.listen() }
        compose.waitUntil(10_000) { compose.onAllNodesWithTag("model-load-crash").fetchSemanticsNodes().isEmpty() }
    }

    private class PublishedFile(private val checksum: String) : ReleaseFileFetching {
        val checking = CountDownLatch(1)
        val mayEnd = CountDownLatch(1)
        val finished = CountDownLatch(1)
        @Volatile var timedOut = false

        override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) = throw IOException("device tests never download a model")

        override fun sha256(file: File): String {
            checking.countDown()
            if (!mayEnd.await(20, TimeUnit.SECONDS)) timedOut = true
            finished.countDown()
            return checksum
        }
    }

    private fun openAfterBaseCrashed(damaged: Boolean, check: (File, PublishedFile) -> Unit) {
        val base = "ggml-base-q5_1.bin"
        val file = File(app.filesDir, base)
        val networkBefore = app.captions.networkNow
        val fetcherBefore = app.captions.modelFetcher
        val source = checkNotNull(PhoneModelCatalog.byFile(base)).source
        val published = PublishedFile(source.sha256)
        try {
            compose.runOnUiThread { app.captions.pipeline.stop() }
            modelFiles.hold()
            if (damaged) file.writeText("half a download") else RandomAccessFile(file, "rw").use { it.setLength(source.bytes) }
            app.captions.modelFetcher = published
            app.captions.networkNow = { NetworkConditions.offline }
            app.settings.change {
                it.spokenLanguage = UILanguage.English
                it.phoneModelFile = base
            }
            PreferencesMarkerStore(app).write("loading $base")
            app.captions.checkLoadMarker()
            app.captions.launchHandled = false
            compose.activityRule.scenario.recreate()
            check(file, published)
        } finally {
            published.mayEnd.countDown()
            compose.runOnUiThread { app.captions.pipeline.stop() }
            app.captions.dismissDamagedModel()
            app.captions.modelFetcher = fetcherBefore
            file.delete()
            app.captions.networkNow = networkBefore
            modelFiles.putBack()
        }
    }

    // Base has no lighter model to offer, so nothing was said and nothing
    // was checked: the same damaged file ended the app at every opening.
    @Test
    fun aDamagedBaseModelIsRemovedAndSaidInsteadOfEndingTheAppAtEveryOpening() = openAfterBaseCrashed(damaged = true) { file, _ ->
        compose.waitUntil(15_000) { app.captions.damagedModelRemoved.value }
        assertEquals("the damaged file is still there", false, file.exists())
        compose.waitUntil(10_000) { compose.onAllNodesWithTag("listening-cut").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("The speech model on this phone was damaged, so Ozen removed it and will download it again.").assertExists()
        compose.onNodeWithTag("model-load-crash").assertDoesNotExist()
    }

    @Test
    fun baseThatIsNotDamagedWaitsForATapInsteadOfEndingTheAppAgain() = openAfterBaseCrashed(damaged = false) { file, published ->
        compose.waitUntil(15_000) { compose.onAllNodesWithTag("model-load-crash").fetchSemanticsNodes().isNotEmpty() }
        assertTrue("the file was never checked", published.checking.await(10, TimeUnit.SECONDS))
        published.mayEnd.countDown()
        compose.onNodeWithText("This phone may not have enough memory for Base", substring = true).assertExists()
        compose.onNodeWithTag("model-load-crash-switch").assertDoesNotExist()
        assertEquals(PipelinePhase.Idle, app.captions.pipeline.phase)
        compose.onNodeWithTag("model-load-crash-retry").performClick()
        compose.waitUntil(10_000) { app.captions.pipeline.phase != PipelinePhase.Idle }
        compose.onNodeWithTag("model-load-crash").assertDoesNotExist()
        assertTrue("an undamaged model was removed", file.exists())
    }

    @Test
    fun tryAgainPressedWhileTheFileIsCheckedWaitsForTheAnswer() = openAfterBaseCrashed(damaged = false) { _, published ->
        compose.waitUntil(15_000) { compose.onAllNodesWithTag("model-load-crash").fetchSemanticsNodes().isNotEmpty() }
        assertTrue("the file was never checked", published.checking.await(10, TimeUnit.SECONDS))
        compose.onNodeWithTag("model-load-crash-retry").performClick()
        compose.waitForIdle()
        Thread.sleep(1_500)
        assertEquals("the model was opened before its check ended", PipelinePhase.Idle, app.captions.pipeline.phase)
        published.mayEnd.countDown()
        compose.waitUntil(10_000) { app.captions.pipeline.phase != PipelinePhase.Idle }
    }

    @Test
    fun aPauseWhileTheFileIsCheckedIsNotUndoneWhenTheCheckEnds() = openAfterBaseCrashed(damaged = false) { _, published ->
        compose.waitUntil(15_000) { compose.onAllNodesWithTag("model-load-crash").fetchSemanticsNodes().isNotEmpty() }
        assertTrue("the file was never checked", published.checking.await(10, TimeUnit.SECONDS))
        val beforeRetry = compose.runOnUiThread { app.captions.choices }
        compose.onNodeWithTag("model-load-crash-retry").performClick()
        // The tap queues a service request. Pause must reach the session after that request.
        compose.waitUntil(10_000) { compose.runOnUiThread { app.captions.choices != beforeRetry } }
        compose.runOnUiThread {
            assertEquals(beforeRetry + 1, app.captions.choices)
            assertEquals(PipelinePhase.Idle, app.captions.pipeline.phase)
            app.captions.pause()
        }
        published.mayEnd.countDown()
        assertTrue("the model check never finished", published.finished.await(10, TimeUnit.SECONDS))
        Thread.sleep(2_000)
        assertTrue("the file check timed out before release", !published.timedOut)
        assertEquals("captions started after they were paused", PipelinePhase.Idle, app.captions.pipeline.phase)
    }
}
