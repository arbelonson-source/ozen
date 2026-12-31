package com.arbelonson.ozen

import android.os.Build
import android.os.ParcelFileDescriptor
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isToggleable
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.LiveMeasurement
import com.arbelonson.ozen.core.NetworkConditions
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.PhoneSpeed
import com.arbelonson.ozen.core.ReleaseFileFetching
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import java.io.File
import java.io.RandomAccessFile
import java.net.URI
import java.util.concurrent.CopyOnWriteArrayList
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PhoneModelSettingsDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as OzenApplication
    private val before = app.settings.current.value.copy()
    private val modelFiles = ModelFilesAside(app.filesDir)

    @Before
    fun nothingOnThePhoneAndNothingChosen() {
        modelFiles.hold()
        app.settings.change {
            it.languageCode = "he"
            it.phoneModelFile = null
            it.forgetMeasuredSpeed()
        }
    }

    @After
    fun putBack() {
        modelFiles.putBack()
        app.settings.change {
            it.languageCode = before.languageCode
            it.phoneModelFile = before.phoneModelFile
            it.takeMeasuredSpeedFrom(before)
            it.whisperModelVariant = before.whisperModelVariant
            it.engine = before.engine
        }
        ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand("settings put system font_scale 1.0")).use { it.readBytes() }
    }

    private fun openSection() {
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Transcription engine").performScrollTo().performClick()
        compose.onNodeWithText("Speech model on the phone").performScrollTo().assertExists()
    }

    @Test
    fun settingsListsTheModelsOfTheSpokenLanguageRecommendedFirstAndAChoiceSurvivesTurningThePhone() {
        openSection()
        compose.onNodeWithTag("phone-model-ggml-ozen-a3-q5_0.bin").performScrollTo().assertIsSelected()
        compose.onNodeWithText("Recommended").performScrollTo().assertExists()
        compose.onNodeWithTag("phone-model-ggml-base-q5_1.bin").performScrollTo().performClick()
        compose.waitUntil(5_000) { app.settings.current.value.phoneModelFile == "ggml-base-q5_1.bin" }
        compose.activityRule.scenario.recreate()
        compose.onNodeWithText("Speech model on the phone").performScrollTo().assertExists()
        compose.onNodeWithTag("phone-model-ggml-base-q5_1.bin").performScrollTo().assertIsSelected()
        compose.onNodeWithTag("phone-model-ggml-ozen-a3-q5_0.bin").performScrollTo().performClick()
        compose.waitUntil(5_000) { app.settings.current.value.phoneModelFile == null }
    }

    @Test
    fun aPhoneWhereOnlyALightModelKeepsUpIsToldOfTheComputerAndTheCloud() {
        val now = System.currentTimeMillis() / 1_000.0
        val noNote = { compose.onAllNodesWithTag("light-model-note").fetchSemanticsNodes().isEmpty() }
        app.settings.change {
            it.languageCode = "en"
            it.engine = TranscriptionEngineKind.WhisperKit
            it.phoneSpeed = PhoneSpeed(gflops = 20.0, threads = 4, measuredAt = now)
        }
        openSection()
        compose.onNodeWithTag("light-model-note").performScrollTo().assertExists()
        app.settings.change { it.phoneSpeed = PhoneSpeed(gflops = 2_000.0, threads = 4, measuredAt = now) }
        compose.waitUntil(5_000, noNote)
        app.settings.change {
            it.phoneSpeed = PhoneSpeed(gflops = 20.0, threads = 4, measuredAt = now)
            it.engine = TranscriptionEngineKind.HomeServer
        }
        compose.waitUntil(5_000, noNote)
        app.settings.change { it.engine = TranscriptionEngineKind.WhisperKit }
        compose.waitUntil(5_000) { !noNote() }
        app.settings.change { it.engine = TranscriptionEngineKind.HomeServer }
        compose.waitUntil(5_000, noNote)
        app.settings.change { it.engine = TranscriptionEngineKind.AppleSpeech }
        compose.waitUntil(5_000) { !noNote() }
    }

    @Test
    fun withTheCloudAsTheEngineTheCellularDownloadSwitchStaysBesideTheModelDownloads() {
        app.settings.change { it.engine = TranscriptionEngineKind.Cloud }
        openSection()
        compose.onNodeWithTag("phone-model-list").performScrollTo().assertExists()
        compose.onNodeWithText("Download models on cellular data too").performScrollTo().assertExists()
    }

    @Test
    fun anotherLanguageIsNotOfferedTheHebrewOnlyModels() {
        app.settings.change { it.languageCode = "en" }
        openSection()
        compose.onNodeWithTag("phone-model-ggml-large-v3-turbo-q5_0.bin").performScrollTo().assertIsSelected()
        assertTrue(compose.onAllNodesWithText("Hebrew only").fetchSemanticsNodes().isEmpty())
        assertTrue(PhoneModelCatalog.offered(UILanguage.English).none { it.isHebrewOnly })
    }

    @Test
    fun aLanguageNoPhoneModelWritesIsSaidInWordsTalkBackReadsAndNothingIsRecommended() {
        app.settings.change { it.languageCode = "am" }
        openSection()
        compose.onNodeWithTag("phone-model-language-note").performScrollTo().assertIsDisplayed()
            .assert(hasText("Phone models can’t write Amharic well yet. A cloud service that takes Amharic may do better."))
        assertTrue(compose.onAllNodesWithText("Recommended").fetchSemanticsNodes().isEmpty())
        compose.onNodeWithTag("phone-model-ggml-base-q5_1.bin").performScrollTo()
            .assert(hasContentDescription("Accuracy 0 out of 5"))
        app.settings.change { it.languageCode = "hi" }
        compose.waitUntil(5_000) { compose.onAllNodesWithTag("phone-model-language-note").fetchSemanticsNodes().isEmpty() }
        compose.onNodeWithTag("phone-model-ggml-base-q5_1.bin").performScrollTo()
            .assert(hasText("This model can’t write Hindi well yet. For Hindi captions, use your home computer or the cloud."))
    }

    @Test
    fun testingThePhoneShowsProgressSavesTheSpeedAndRatesEveryModel() {
        openSection()
        compose.onNodeWithTag("phone-test").performScrollTo().performClick()
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Testing this phone", substring = true).fetchSemanticsNodes().isNotEmpty() }
        compose.waitUntil(40_000) { app.settings.current.value.phoneSpeed != null }
        val speed: PhoneSpeed = app.settings.current.value.phoneSpeed!!
        assertTrue(speed.gflops > 0.5)
        compose.onNodeWithText("Test this phone again").performScrollTo().assertExists()
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Recommended for this phone").fetchSemanticsNodes().size == 1 }
        val rated = listOf("Keeps up", "A little behind", "Too slow on this phone")
            .sumOf { compose.onAllNodesWithText(it).fetchSemanticsNodes().size }
        assertEquals(PhoneModelCatalog.offered(UILanguage.Hebrew).size, rated)
        assertNull(app.settings.current.value.phoneModelFile)
    }

    // Settings moved to a new phone bring the old phone's test and live
    // timing with them. Read as this phone's, they rated every model and
    // recommended one for a phone the person no longer holds.
    @Test
    fun aSpeedMeasuredOnAnotherPhoneRatesNothingHereUntilThisPhoneIsTested() {
        val now = System.currentTimeMillis() / 1_000.0
        val shown = { text: String -> compose.onAllNodesWithText(text).fetchSemanticsNodes().size }
        val rated = { listOf("Keeps up", "A little behind", "Too slow on this phone").sumOf(shown) }
        app.settings.change {
            it.phoneSpeed = PhoneSpeed(gflops = 2_000.0, threads = 4, measuredAt = now, device = "another phone")
            it.phoneLiveMeasurement = LiveMeasurement("ggml-base-q5_1.bin", 0.1, 20, 2_000.0, now + 1, device = "another phone")
        }
        openSection()
        assertEquals("the other phone's test counted as this phone's", 0, shown("Test this phone again"))
        compose.onNodeWithText("Test this phone").performScrollTo().assertExists()
        assertEquals("a model was recommended by the other phone's speed", 0, shown("Recommended for this phone"))
        compose.onNodeWithText("Recommended").performScrollTo().assertExists()
        assertEquals("models were rated by the other phone's speed", 0, rated())
        app.settings.change { it.phoneSpeed = PhoneSpeed(gflops = 2_000.0, threads = 4, measuredAt = now + 2, device = Build.MODEL.orEmpty()) }
        compose.waitUntil(5_000) { shown("Test this phone again") == 1 }
        compose.waitUntil(5_000) { shown("Recommended for this phone") == 1 }
        assertEquals(PhoneModelCatalog.offered(UILanguage.Hebrew).size, rated())
    }

    @Test
    fun atTheLargestTextTheListStaysReachableAndTurningSidewaysKeepsTheChoice() {
        val shell = { command: String -> ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).use { it.readBytes() } }
        try {
            shell("settings put system font_scale 2.0")
            compose.waitForTheSystemRebuildAt(2f)
            compose.activityRule.scenario.recreate()
            compose.waitUntil(10_000) { compose.activity.resources.configuration.fontScale == 2f }
            openSection()
            compose.onNodeWithTag("phone-model-ggml-small-q5_1.bin").performScrollTo().performClick()
            compose.waitUntil(5_000) { app.settings.current.value.phoneModelFile == "ggml-small-q5_1.bin" }
            compose.turnTheScreen(sideways = true)
            compose.onNodeWithTag("phone-model-ggml-small-q5_1.bin").performScrollTo().assertIsSelected()
            assertNotNull(app.settings.current.value.phoneModelFile)
        } finally {
            shell("settings put system font_scale 1.0")
            try {
                compose.waitForTheSystemRebuildAt(1f)
            } finally {
                compose.turnTheScreen(sideways = false)
            }
        }
    }

    @Test
    fun aModelOnThePhoneCanBeDeletedAfterConfirmingButTheOneInUseCannot() {
        val inUse = File(app.filesDir, "ggml-ozen-a3-q5_0.bin").also { it.writeBytes(ByteArray(10)) }
        val other = File(app.filesDir, "ggml-base-q5_1.bin").also { it.writeBytes(ByteArray(10)) }
        try {
            openSection()
            compose.onNodeWithTag("phone-model-ggml-base-q5_1.bin").performScrollTo().assertExists()
            assertTrue(compose.onAllNodesWithTag("phone-model-delete-ggml-ozen-a3-q5_0.bin").fetchSemanticsNodes().isEmpty())
            compose.onNodeWithTag("phone-model-delete-ggml-base-q5_1.bin").performScrollTo().performClick()
            compose.onNodeWithText("It can be downloaded again anytime.").assertExists()
            compose.onNodeWithTag("phone-model-delete-confirm").performClick()
            compose.waitUntil(5_000) { !other.exists() }
            compose.waitUntil(5_000) { compose.onAllNodesWithTag("phone-model-delete-ggml-base-q5_1.bin").fetchSemanticsNodes().isEmpty() }
            assertTrue(inUse.exists())
        } finally {
            inUse.delete()
            other.delete()
        }
    }

    @Test
    fun aHebrewOnlyModelOnThePhoneStaysListedInEnglishWithDeleteButCannotBeChosen() {
        app.settings.change { it.languageCode = "en" }
        val hebrewOnly = PhoneModelCatalog.all.first { it.isHebrewOnly }.file
        val file = File(app.filesDir, hebrewOnly).also { it.writeBytes(ByteArray(10)) }
        try {
            openSection()
            compose.onNodeWithTag("phone-model-" + hebrewOnly).performScrollTo().assertExists()
            compose.onNodeWithTag("phone-model-hebrew-only-note-" + hebrewOnly, useUnmergedTree = true).assertExists()
            compose.onNodeWithTag("phone-model-" + hebrewOnly).performClick()
            compose.waitForIdle()
            assertTrue(app.settings.current.value.phoneModelFile != hebrewOnly)
            compose.onNodeWithTag("phone-model-delete-" + hebrewOnly).performScrollTo().performClick()
            compose.onNodeWithTag("phone-model-delete-confirm").performClick()
            compose.waitUntil(5_000) { !file.exists() }
            compose.waitUntil(5_000) { compose.onAllNodesWithTag("phone-model-" + hebrewOnly).fetchSemanticsNodes().isEmpty() }
        } finally {
            file.delete()
        }
    }

    @Test
    fun aLeftoverPartialDownloadIsListedWithItsSizeAndCanBeDeleted() {
        val part = File(app.filesDir, "ggml-base-q5_1.bin.part").also { it.writeBytes(ByteArray(2048)) }
        try {
            openSection()
            compose.onNodeWithTag("phone-model-ggml-base-q5_1.bin").performScrollTo().assertExists()
            compose.onNodeWithText("Unfinished download", substring = true).performScrollTo().assertExists()
            compose.onNodeWithTag("phone-model-delete-ggml-base-q5_1.bin").performScrollTo().performClick()
            compose.onNodeWithTag("phone-model-delete-confirm").performClick()
            compose.waitUntil(5_000) { !part.exists() }
            compose.waitUntil(5_000) { compose.onAllNodesWithTag("phone-model-delete-ggml-base-q5_1.bin").fetchSemanticsNodes().isEmpty() }
        } finally {
            part.delete()
        }
    }

    @Test
    fun aModelWaitingForWiFiStartsDownloadingWhenCellularDownloadsAreAllowed() {
        val inUse = File(app.filesDir, "ggml-ozen-a3-q5_0.bin").also { it.writeBytes(ByteArray(10)) }
        val networkBefore = app.captions.networkNow
        val fetcherBefore = app.captions.modelFetcher
        val allowedBefore = app.settings.current.value.allowCellularModelDownload
        val fetched = CopyOnWriteArrayList<String>()
        try {
            app.settings.change { it.allowCellularModelDownload = false }
            app.captions.networkNow = { NetworkConditions.cellular }
            app.captions.modelFetcher = object : ReleaseFileFetching {
                override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) {
                    val model = PhoneModelCatalog.all.first { it.source.url == url }
                    fetched += model.file
                    RandomAccessFile(appendingTo, "rw").use { it.setLength(model.bytes) }
                    received(model.bytes - from)
                }

                override fun sha256(file: File): String = PhoneModelCatalog.all.first { it.bytes == file.length() }.source.sha256
            }
            openSection()
            compose.onNodeWithTag("phone-model-ggml-base-q5_1.bin").performScrollTo().performClick()
            compose.onNodeWithText("Waiting for Wi", substring = true).performScrollTo().assertExists()
            assertTrue(fetched.isEmpty())
            compose.onNode(hasText("Download models on cellular data too") and isToggleable()).performScrollTo().assertIsOff().performClick()
            compose.waitUntil(10_000) { app.settings.current.value.phoneModelFile == "ggml-base-q5_1.bin" }
            assertEquals(listOf("ggml-base-q5_1.bin"), fetched.toList())
        } finally {
            app.captions.networkNow = networkBefore
            app.captions.modelFetcher = fetcherBefore
            app.settings.change { it.allowCellularModelDownload = allowedBefore }
            File(app.filesDir, "ggml-base-q5_1.bin").delete()
            inUse.delete()
        }
    }
}
