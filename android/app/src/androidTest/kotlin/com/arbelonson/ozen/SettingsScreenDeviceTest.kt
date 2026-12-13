package com.arbelonson.ozen

import android.Manifest
import android.app.Activity
import android.app.Instrumentation
import android.app.Notification
import android.app.NotificationManager
import android.content.ClipboardManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.PowerManager
import android.os.Process
import android.os.SystemClock
import android.util.Log
import android.view.KeyEvent
import android.view.Window
import androidx.activity.compose.LocalActivityResultRegistryOwner
import androidx.activity.compose.setContent
import androidx.activity.result.ActivityResultRegistry
import androidx.activity.result.ActivityResultRegistryOwner
import androidx.activity.result.contract.ActivityResultContract
import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.assertHasClickAction
import androidx.core.app.ActivityOptionsCompat
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.ComposeTimeoutException
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasAnyDescendant
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.isDisplayed
import androidx.compose.ui.test.assertIsNotDisplayed
import androidx.compose.ui.test.hasImeAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.hasStateDescription
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.isPopup
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.isToggleable
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextClearance
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeDown
import androidx.compose.ui.test.longClick
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.unit.toSize
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.sp
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.lifecycle.Lifecycle
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.runner.lifecycle.ActivityLifecycleCallback
import androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry
import androidx.test.runner.lifecycle.Stage
import com.arbelonson.ozen.core.AppLanguage
import com.arbelonson.ozen.core.BackupModelStatus
import com.arbelonson.ozen.core.ByteSize
import com.arbelonson.ozen.core.CloudHTTP
import com.arbelonson.ozen.core.CloudHTTPResponse
import com.arbelonson.ozen.core.CloudProvider
import com.arbelonson.ozen.core.CloudSpeech
import com.arbelonson.ozen.core.ContrastRatio
import com.arbelonson.ozen.core.DisplayPreferences
import com.arbelonson.ozen.core.KeywordAlert
import com.arbelonson.ozen.core.KeywordHit
import com.arbelonson.ozen.core.KeywordMatch
import com.arbelonson.ozen.core.EngineUnavailability
import com.arbelonson.ozen.core.HomeServerEngine
import com.arbelonson.ozen.core.PipelineFailure
import com.arbelonson.ozen.core.PhoneSpeed
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.PipelineStats
import com.arbelonson.ozen.core.ProblemAudioStore
import com.arbelonson.ozen.core.ProblemSnapshot
import com.arbelonson.ozen.core.QuietHours
import com.arbelonson.ozen.core.SettingsStore
import com.arbelonson.ozen.core.SupportOzen
import com.arbelonson.ozen.core.SessionJournal
import com.arbelonson.ozen.core.TranscriptSegment
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.WhisperModelCatalog
import com.arbelonson.ozen.core.AlertVibration
import com.arbelonson.ozen.core.HomeServer
import com.arbelonson.ozen.core.SoundAlertPreferences
import com.arbelonson.ozen.core.SoundEvent
import com.arbelonson.ozen.core.SoundEventCatalog
import com.arbelonson.ozen.core.SoundObservation
import com.arbelonson.ozen.core.RecordingImport
import com.arbelonson.ozen.core.SavedSpeaker
import com.arbelonson.ozen.core.SpeakerProfile
import androidx.compose.ui.test.assertIsEnabled
import java.io.File
import java.io.IOException
import java.time.Instant
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlin.math.abs
import kotlin.math.roundToInt
import com.google.zxing.BinaryBitmap
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeFalse
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SettingsScreenDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OzenApplication
    private lateinit var engineBefore: TranscriptionEngineKind
    private lateinit var serviceBefore: CloudProvider
    private lateinit var addressBefore: String
    private var acknowledgedBefore: Set<CloudProvider> = emptySet()
    private var codeBefore: String? = null
    private var beamBefore = 0
    private lateinit var modelBefore: String
    private lateinit var displayBefore: DisplayPreferences
    private lateinit var wordsBefore: List<String>
    private lateinit var alertsBefore: List<KeywordAlert>
    private var awayAlertsBefore = true
    private var quietHoursBefore = QuietHours.default
    private var speechRateBefore = 0.45f
    private var soundsBefore = SoundAlertPreferences.default
    private var speakersBefore = emptyList<SpeakerProfile>()
    private var separationBefore = 0.45f
    private var cellularBefore = false
    private lateinit var keyCheckHTTPBefore: CloudHTTP
    private val batteryBefore = NightAlerts.batteryExempt
    private val batteryListBefore = NightAlerts.openBatteryList
    private val overrideDndBefore = AlertNotifier.alarmsOverrideDoNotDisturb

    // Skip goes to the language question first when the spoken language
    // differs from the phone's; from there it ends the walkthrough.
    private fun skipTheWalkthrough() {
        compose.onNodeWithText("Skip").performClick()
        compose.waitForIdle()
        if (!app.settings.current.value.hasCompletedOnboarding &&
            compose.onAllNodesWithText("Which language do people around you speak?").fetchSemanticsNodes().isNotEmpty()
        ) {
            compose.onNodeWithText("Skip").performClick()
        }
    }

    // Ending the walkthrough first tests a phone whose speed was never
    // measured, ten seconds and more. GitHub's emulator is new each run, so
    // there the walkthrough outlasted the wait for its end; a known speed
    // skips the test, as in OnboardingDeviceTest.
    private val knownSpeed = PhoneSpeed(1000.0, 4, 1.0)

    @Before
    fun remember() {
        keyCheckHTTPBefore = app.cloudKeyCheckHTTP
        app.cloudKeyCheckHTTP = CloudHTTP { throw IOException("device tests never reach a real service") }
        engineBefore = app.settings.current.value.engine
        serviceBefore = app.settings.current.value.cloudProvider
        addressBefore = app.settings.current.value.homeServerAddress
        acknowledgedBefore = app.settings.current.value.cloudSoundAcknowledged
        codeBefore = app.homeServerCode.read()
        beamBefore = app.settings.current.value.homeServerBeam
        modelBefore = app.settings.current.value.cloudModel
        displayBefore = app.settings.current.value.display
        wordsBefore = app.settings.current.value.vocabulary
        alertsBefore = app.settings.current.value.keywordAlerts.map { it.copy() }
        awayAlertsBefore = app.settings.current.value.notifyWhenInBackground
        quietHoursBefore = app.settings.current.value.quietHours
        speechRateBefore = app.settings.current.value.speechRate
        soundsBefore = app.settings.current.value.soundAlerts
        speakersBefore = app.settings.current.value.speakerProfiles
        separationBefore = app.settings.current.value.speakerSimilarityThreshold
        cellularBefore = app.settings.current.value.allowCellularModelDownload
        app.cloudKeys.remove(CloudProvider.Deepgram)
        app.homeServerCode.remove()
        app.settings.change {
            it.homeServerAddress = ""
            it.cloudSoundAcknowledged = emptySet()
        }
    }

    @After
    fun restore() {
        NightAlerts.batteryExempt = batteryBefore
        NightAlerts.openBatteryList = batteryListBefore
        AlertNotifier.alarmsOverrideDoNotDisturb = overrideDndBefore
        app.cloudKeyCheckHTTP = keyCheckHTTPBefore
        app.cloudKeys.remove(CloudProvider.Deepgram)
        codeBefore?.let { app.homeServerCode.save(it) } ?: app.homeServerCode.remove()
        app.settings.change {
            it.engine = engineBefore
            it.cloudProvider = serviceBefore
            it.homeServerAddress = addressBefore
            it.cloudSoundAcknowledged = acknowledgedBefore
            it.homeServerBeam = beamBefore
            it.cloudModel = modelBefore
            it.display = displayBefore
            it.vocabulary = wordsBefore
            it.keywordAlerts = alertsBefore
            it.notifyWhenInBackground = awayAlertsBefore
            it.quietHours = quietHoursBefore
            it.speechRate = speechRateBefore
            it.soundAlerts = soundsBefore
            it.speakerProfiles = speakersBefore
            it.speakerSimilarityThreshold = separationBefore
            it.allowCellularModelDownload = cellularBefore
        }
        compose.runOnUiThread {
            app.captions.pipeline.setSpeakerSimilarityThreshold(separationBefore)
            CaptionState.clear()
            app.pairing.paired.value = false
            app.pairing.pending.value = null
        }
    }

    @Test
    fun settingsOffersToDownloadModelsOverCellularDataWithAnyEngineAndKeepsTheChoice() {
        app.settings.change {
            it.engine = TranscriptionEngineKind.WhisperKit
            it.allowCellularModelDownload = false
        }
        compose.onNodeWithText("Settings").performClick()
        val cellular = compose.onNode(hasText("Download models on cellular data too") and isToggleable())
        cellular.performScrollTo().assertIsOff()
        cellular.performClick()
        compose.waitUntil(5_000) { app.settings.current.value.allowCellularModelDownload }
        cellular.assertIsOn()
        cellular.performClick()
        compose.waitUntil(5_000) { !app.settings.current.value.allowCellularModelDownload }

        compose.onNodeWithText("Cloud transcription").performScrollTo().performClick()
        compose.onNodeWithText("Download models on cellular data too").performScrollTo().assertExists()
    }

    @Test
    fun theCellularDownloadSwitchStaysReachableAndKeepsItsChoiceAtLargeText() {
        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        fun shell(command: String): String =
            ParcelFileDescriptor.AutoCloseInputStream(automation.executeShellCommand(command)).bufferedReader().use { it.readText().trim() }

        val fontScaleBefore = shell("settings get system font_scale")
        try {
            app.settings.change { it.allowCellularModelDownload = false }
            shell("settings put system font_scale 2.0")
            compose.activityRule.scenario.recreate()
            compose.waitUntil(10_000) { compose.activity.resources.configuration.fontScale == 2f }

            val settings = compose.onNodeWithText("Settings")
            val cellular = compose.onNode(hasText("Download models on cellular data too") and isToggleable())
            settings.performClick()
            cellular.performScrollTo().assertIsDisplayed().assertIsOff().performClick()
            compose.waitUntil(5_000) { app.settings.current.value.allowCellularModelDownload }
            cellular.assertIsDisplayed().assertIsOn()
            compose.onNodeWithText("Close").performClick()

            settings.performClick()
            cellular.performScrollTo().assertIsDisplayed().assertIsOn()
            compose.onNodeWithText("Close").performClick()
        } finally {
            shell(if (fontScaleBefore == "null") "settings delete system font_scale" else "settings put system font_scale $fontScaleBefore")
        }
    }

    @Test
    fun theWordsListOffersTheSavedSpeakersNamesOnlyWhileSomeAreMissingFromIt() {
        val print = FloatArray(512) { 0.1f }
        app.settings.change {
            it.vocabulary = listOf("Dana")
            it.speakerProfiles = listOf(SpeakerProfile(name = "Dana", embedding = print), SpeakerProfile(name = "Yossi", embedding = print), SpeakerProfile(name = "Yossi", embedding = print))
        }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Names and special words").performScrollTo().performClick()
        compose.onNodeWithText("Add the saved speaker names").performClick()
        compose.waitUntil(5_000) { app.settings.current.value.vocabulary == listOf("Dana", "Yossi") }
        compose.onNodeWithText("Add the saved speaker names").assertDoesNotExist()
        compose.onNodeWithText("Yossi").assertExists()
    }

    @Test
    fun showSpeakerNamesTurnsTheNamesOnTheCaptionsOffAndOnAgain() {
        app.settings.change { it.display = it.display.copy(showSpeakerNames = true) }
        compose.onNodeWithText("Settings").performClick()
        val names = compose.onNode(hasText("Show speaker names") and isToggleable())
        names.performScrollTo().assertIsOn()
        names.performClick()
        compose.waitUntil(5_000) { !app.settings.current.value.display.showSpeakerNames }
        names.assertIsOff()
        names.performClick()
        compose.waitUntil(5_000) { app.settings.current.value.display.showSpeakerNames }
        names.assertIsOn()
    }

    @Test
    fun eachSavedPersonIsListedOnceAndARenameReachesEveryOneOfTheirVoicePrints() {
        val print = FloatArray(512) { 0.1f }
        app.settings.change {
            it.speakerProfiles = listOf(SpeakerProfile(name = "Grandma", embedding = print), SpeakerProfile(name = "Grandma", embedding = print), SpeakerProfile(name = "Yossi", embedding = print))
        }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Saved speakers").performScrollTo()
        compose.onAllNodesWithText("Grandma").assertCountEquals(1)
        compose.onNodeWithText("Yossi").performScrollTo()
        compose.onNodeWithText(OLDER_PRINT).assertDoesNotExist()

        compose.onNodeWithText("Grandma").performScrollTo().performClick()
        compose.onNodeWithText("The new name will also appear on lines already in the captions.").assertExists()
        val name = compose.onNode(hasSetTextAction() and hasAnyAncestor(isDialog()))
        name.assert(hasText("Grandma"))
        name.performTextClearance()
        name.performTextInput("  Savta ")
        compose.onNode(hasText("Save") and hasAnyAncestor(isDialog())).performClick()
        compose.waitUntil(5_000) { app.settings.current.value.speakerProfiles.map { it.name } == listOf("Savta", "Savta", "Yossi") }
        compose.onNodeWithText("Savta").performScrollTo()
        compose.onNodeWithText("Grandma").assertDoesNotExist()

        compose.onNodeWithText("Savta").performScrollTo().performClick()
        compose.onNode(hasText("Cancel") and hasAnyAncestor(isDialog())).performClick()
        compose.onNode(isDialog()).assertDoesNotExist()
        assertEquals(listOf("Savta", "Savta", "Yossi"), app.settings.current.value.speakerProfiles.map { it.name })
    }

    @Test
    fun renamingOntoAnotherSavedPersonsNameAsksFirstAndAMergeJoinsThemEvenWithSpacesAroundTheSavedName() {
        val print = FloatArray(512) { 0.1f }
        app.settings.change { it.speakerProfiles = listOf(SpeakerProfile(name = "Dana", embedding = print), SpeakerProfile(name = "Yossi ", embedding = print)) }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Dana").performScrollTo().performClick()
        val name = compose.onNode(hasSetTextAction() and hasAnyAncestor(isDialog()))
        name.performTextClearance()
        name.performTextInput("yossi")
        val save = compose.onNode(hasText("Save") and hasAnyAncestor(isDialog()))
        save.performClick()

        val mergeQuestion = isDialog() and hasAnyDescendant(hasText("Merge"))
        compose.onNode(hasText("Cancel") and hasAnyAncestor(mergeQuestion)).performClick()
        compose.onNode(mergeQuestion).assertDoesNotExist()
        name.assert(hasText("yossi"))
        assertEquals(listOf("Dana", "Yossi "), app.settings.current.value.speakerProfiles.map { it.name })

        save.performClick()
        compose.onNode(hasText("Merge") and hasAnyAncestor(isDialog())).performClick()
        compose.waitForIdle()
        assertEquals(listOf("Yossi ", "Yossi "), app.settings.current.value.speakerProfiles.map { it.name })
        compose.onNode(isDialog()).assertDoesNotExist()
    }

    @Test
    fun eachSavedPersonsDeleteButtonTellsTheScreenReaderWhoItDeletes() {
        val print = FloatArray(512) { 0.1f }
        app.settings.change { it.speakerProfiles = listOf(SpeakerProfile(name = "Grandma", embedding = print), SpeakerProfile(name = "Yossi", embedding = print)) }
        compose.onNodeWithText("Settings").performClick()
        compose.onNode(hasText("Delete") and hasAnyAncestor(hasTestTag("savedSpeaker:Grandma"))).performScrollTo().assert(hasContentDescription("Delete Grandma"))
        compose.onNode(hasText("Delete") and hasAnyAncestor(hasTestTag("savedSpeaker:Yossi"))).performScrollTo().assert(hasContentDescription("Delete Yossi"))
    }

    @Test
    fun deletingASavedPersonAsksFirstAndThenForgetsEveryVoicePrintOfThem() {
        val print = FloatArray(512) { 0.1f }
        app.settings.change {
            it.speakerProfiles = listOf(SpeakerProfile(name = "Grandma", embedding = print), SpeakerProfile(name = "Yossi", embedding = print), SpeakerProfile(name = "Grandma", embedding = print))
        }
        compose.onNodeWithText("Settings").performClick()
        val delete = compose.onNode(hasText("Delete") and hasAnyAncestor(hasTestTag("savedSpeaker:Grandma")))
        delete.performScrollTo().performClick()
        compose.onNodeWithText("Delete Grandma from saved speakers?").assertExists()
        compose.onNodeWithText("To be recognized by name again, their voice needs to be recorded again.").assertExists()
        compose.onNode(hasText("Cancel") and hasAnyAncestor(isDialog())).performClick()
        assertEquals(listOf("Grandma", "Yossi", "Grandma"), app.settings.current.value.speakerProfiles.map { it.name })

        delete.performScrollTo().performClick()
        compose.onNode(hasText("Delete") and hasAnyAncestor(isDialog())).performClick()
        compose.waitUntil(5_000) { app.settings.current.value.speakerProfiles.map { it.name } == listOf("Yossi") }
        compose.onNodeWithText("Grandma").assertDoesNotExist()
        compose.onNodeWithText("Yossi").performScrollTo()
    }

    @Test
    fun aPersonWhoseVoicePrintsAreAllFromAnOlderVersionIsMarkedAsNeedingANewRecording() {
        app.settings.change {
            it.speakerProfiles = listOf(SpeakerProfile(name = "Grandma", embedding = FloatArray(192) { 0.1f }), SpeakerProfile(name = "Yossi", embedding = FloatArray(192) { 0.1f }), SpeakerProfile(name = "Yossi", embedding = FloatArray(512) { 0.1f }))
        }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText(OLDER_PRINT).performScrollTo()
        compose.onAllNodesWithText(OLDER_PRINT).assertCountEquals(1)
        compose.onNode(hasText(OLDER_PRINT) and hasAnyAncestor(hasTestTag("savedSpeaker:Grandma"))).assertExists()
    }

    @Test
    fun theSpeakerSeparationSliderKeepsItsSettingTellsTheCaptionsAndOffersTheUsualOneBack() {
        compose.onNodeWithText("Settings").performClick()
        val slider = compose.onNodeWithContentDescription("Speaker separation sensitivity")
        slider.performScrollTo().assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "Normal, 0.45"))
        compose.onNodeWithText("More merging").assertExists()
        compose.onNodeWithText("More separating").assertExists()
        compose.onNodeWithText("Back to the usual setting").assertDoesNotExist()

        slider.performSemanticsAction(SemanticsActions.SetProgress) { it(0.6f) }
        compose.waitUntil(5_000) { abs(app.settings.current.value.speakerSimilarityThreshold - 0.6f) < 0.001f }
        assertEquals(0.6f, compose.runOnUiThread { app.captions.pipeline.speakerSimilarityThreshold }, 0.001f)
        slider.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "More separating, 0.60"))

        compose.onNodeWithText("Back to the usual setting").performScrollTo().performClick()
        compose.waitUntil(5_000) { app.settings.current.value.speakerSimilarityThreshold == 0.45f }
        assertEquals(0.45f, compose.runOnUiThread { app.captions.pipeline.speakerSimilarityThreshold }, 0.001f)
        compose.onNodeWithText("Back to the usual setting").assertDoesNotExist()
    }

    @Test
    fun aScreenReaderCrossesTheSpeakerSeparationSliderInFifteenSwipesOfFiveHundredths() {
        compose.onNodeWithText("Settings").performClick()
        val slider = compose.onNodeWithContentDescription("Speaker separation sensitivity")
        val range = slider.performScrollTo().fetchSemanticsNode().config[SemanticsProperties.ProgressBarRangeInfo]
        assertEquals(0.2f..0.95f, range.range)
        assertEquals(14, range.steps)
    }

    @Test
    fun addSpeakerOpensTheRecordingScreenWhichWaitsForANameAndCancelGoesBack() {
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Add speaker").performScrollTo().performClick()
        compose.onNodeWithText("New speaker").assertExists()
        compose.onNodeWithText("Record and save (30 seconds)").assertIsNotEnabled()
        compose.onNodeWithText("For better recognition, record each person 3–4 times", substring = true).performScrollTo()
        compose.onNodeWithText("Cancel").performClick()
        compose.onNodeWithText("Saved speakers").performScrollTo()
        compose.onNodeWithText("New speaker").assertDoesNotExist()
    }

    @Test
    fun backWhileAVoiceIsRecordingKeepsRecordingAsOnTheIPhoneButCancelStillStopsIt() {
        val book = RecordingBook()
        val closed = CompletableDeferred<Unit>()
        compose.runOnUiThread { compose.activity.setContent { SpeakerEnrollmentScreen(book, onClose = { closed.complete(Unit) }) } }
        compose.onNode(SemanticsMatcher.keyIsDefined(SemanticsProperties.EditableText)).performTextInput("Grandma")
        keyboardAway()
        compose.onNodeWithText("Record and save (30 seconds)").performClick()
        compose.waitUntil(5_000) { book.asked.size == 1 }
        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
        compose.waitForIdle()
        assertFalse(book.stopped)
        assertFalse(closed.isCompleted)
        compose.onNodeWithText("Recording… 0/30 seconds").assertExists()

        compose.onNodeWithText("Cancel").performClick()
        compose.waitUntil(5_000) { book.stopped && closed.isCompleted }

        val closedAgain = CompletableDeferred<Unit>()
        compose.runOnUiThread { compose.activity.setContent { SpeakerEnrollmentScreen(RecordingBook(), onClose = { closedAgain.complete(Unit) }) } }
        compose.onNodeWithText("New speaker").assertExists()
        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
        compose.waitUntil(5_000) { closedAgain.isCompleted }
    }

    @Test
    fun recordingANewSpeakerWithoutTheMicrophoneSaysSoInsteadOfTooShortOrTooQuiet() {
        val allowedBefore = SpeakerRecordings.microphoneAllowed
        val askBefore = SpeakerRecordings.askForMicrophone
        val book = RecordingBook()
        try {
            SpeakerRecordings.microphoneAllowed = { false }
            SpeakerRecordings.askForMicrophone = { _, answer -> answer(false) }
            compose.runOnUiThread { compose.activity.setContent { SpeakerEnrollmentScreen(book, onClose = {}) } }
            compose.onNode(SemanticsMatcher.keyIsDefined(SemanticsProperties.EditableText)).performTextInput("Grandma")
            keyboardAway()
            compose.onNodeWithText("Record and save (30 seconds)").performClick()
            compose.onNodeWithText("No microphone access").assertExists()
            compose.onNodeWithText("Recording a voice needs microphone access. You can allow it in the phone’s Settings.").assertExists()
            compose.onNodeWithText("Open the phone’s settings").assertHasClickAction()
            compose.onNodeWithText("The recording is too short or too quiet").assertDoesNotExist()
            assertEquals(0, book.asked.size)

            compose.onNode(hasText("Cancel") and hasAnyAncestor(isDialog())).performClick()
            compose.onNodeWithText("No microphone access").assertDoesNotExist()
            val pending = CopyOnWriteArrayList<(Boolean) -> Unit>()
            SpeakerRecordings.askForMicrophone = { _, answer -> pending += answer }
            compose.onNodeWithText("Record and save (30 seconds)").performClick()
            compose.onNodeWithText("Record and save (30 seconds)").performClick()
            compose.waitForIdle()
            assertEquals("a second tap asked again while the first question was open", 1, pending.size)
            compose.runOnUiThread { pending.single()(true) }
            compose.waitUntil(5_000) { book.asked.size == 1 }
            compose.runOnUiThread { SpeakerRecordings.stop() }
        } finally {
            SpeakerRecordings.microphoneAllowed = allowedBefore
            SpeakerRecordings.askForMicrophone = askBefore
        }
    }

    @Test
    fun atThirtyOfThirtyTheScreenSaysItIsSavingOffersNoStopAndCancelKeepsTheVoiceprint() {
        val book = RecordingBook()
        val closed = CompletableDeferred<Unit>()
        compose.runOnUiThread { compose.activity.setContent { SpeakerEnrollmentScreen(book, onClose = { closed.complete(Unit) }) } }
        compose.onNode(SemanticsMatcher.keyIsDefined(SemanticsProperties.EditableText)).performTextInput("Grandma")
        keyboardAway()
        compose.onNodeWithText("Record and save (30 seconds)").performClick()
        compose.waitUntil(5_000) { book.asked.size == 1 }
        compose.runOnUiThread { book.progress(1.0) }
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Saving the voiceprint…").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Recording… 30/30 seconds").assertDoesNotExist()
        compose.onNodeWithText("Stop without saving").assertDoesNotExist()

        compose.onNodeWithText("Cancel").performClick()
        compose.waitUntil(5_000) { closed.isCompleted }
        compose.waitForIdle()
        assertFalse("closing at 30/30 threw the finished recording away", book.stopped)
        book.finish(true)
        compose.waitUntil(5_000) { SpeakerRecordings.progress.value == null }
        assertFalse(book.stopped)
    }

    @Test
    fun turningThePhoneWhileAVoiceIsRecordingKeepsRecordingShowsHowFarItIsAndSavesIt() {
        val book = RecordingBook()
        val closed = CompletableDeferred<Unit>()
        var showing by mutableStateOf(true)
        compose.runOnUiThread {
            compose.activity.setContent {
                val saved = rememberSaveableStateHolder()
                if (showing) saved.SaveableStateProvider("new speaker") { SpeakerEnrollmentScreen(book, onClose = { closed.complete(Unit) }) }
            }
        }
        compose.onNode(SemanticsMatcher.keyIsDefined(SemanticsProperties.EditableText)).performTextInput("Grandma")
        keyboardAway()
        compose.onNodeWithText("Record and save (30 seconds)").performClick()
        compose.waitUntil(5_000) { book.asked.size == 1 }
        compose.runOnUiThread { book.progress(0.5) }
        compose.runOnUiThread { showing = false }
        compose.waitForIdle()
        compose.runOnUiThread { showing = true }
        compose.waitForIdle()
        assertFalse("turning the phone stopped the recording", book.stopped)
        compose.onNodeWithText("Recording… 15/30 seconds").assertExists()
        book.finish(true)
        compose.waitUntil(5_000) { closed.isCompleted }

        val closedAgain = CompletableDeferred<Unit>()
        compose.runOnUiThread { compose.activity.setContent { SpeakerEnrollmentScreen(RecordingBook(), onClose = { closedAgain.complete(Unit) }) } }
        compose.onNodeWithText("New speaker").assertExists()
        compose.waitForIdle()
        assertFalse("a new screen closed on the last one's saved recording", closedAgain.isCompleted)
    }

    @Test
    fun theInputLevelGivesAScreenReaderANewValueAtMostOnceASecondWhileTheBarMoves() {
        var reads = 0
        compose.runOnUiThread { compose.activity.setContent { LevelMeter(level = { if (reads++ % 2 == 0) 0.2f else 0.8f }, active = true) } }
        val meter = compose.onNodeWithContentDescription("Input level")
        meter.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "20 percent"))

        // A screen reader says each change of the focused meter's state, so a
        // value that moved with every read (20 a second) talked over itself.
        val said = mutableListOf<String>()
        val progress = mutableListOf<Float>()
        val end = SystemClock.uptimeMillis() + 3_000
        compose.waitUntil(6_000) {
            val now = meter.fetchSemanticsNode().config
            now.getOrNull(SemanticsProperties.StateDescription)?.let { if (it != said.lastOrNull()) said += it }
            now.getOrNull(SemanticsProperties.ProgressBarRangeInfo)?.current?.let { if (it != progress.lastOrNull()) progress += it }
            SystemClock.uptimeMillis() >= end
        }
        assertTrue("the bar was read $reads times", reads >= 30)
        assertTrue("a screen reader was given $said", said.size <= 5)
        assertTrue("a screen reader was given the progress $progress", progress.size <= 5)
        assertEquals("80 percent", said.last())
    }

    @Test
    fun recordingAVoiceShowsHowFarItIsCanBeStoppedWithoutSavingAndSaysWhenItWasTooQuiet() {
        val book = RecordingBook()
        val closed = CompletableDeferred<Unit>()
        compose.runOnUiThread { compose.activity.setContent { SpeakerEnrollmentScreen(book, onClose = { closed.complete(Unit) }) } }
        val record = compose.onNodeWithText("Record and save (30 seconds)")
        val name = compose.onNode(SemanticsMatcher.keyIsDefined(SemanticsProperties.EditableText))
        record.assertIsNotEnabled()
        val howTo = compose.onNodeWithText("Captions are paused during recording", substring = true)
        assertTrue(
            "what to do is not said before Record",
            howTo.fetchSemanticsNode().positionInRoot.y < record.fetchSemanticsNode().positionInRoot.y,
        )
        name.performTextInput("   ")
        record.assertIsNotEnabled()
        name.performTextClearance()
        name.performTextInput(" Grandma ")
        keyboardAway()

        record.performClick()
        compose.waitUntil(5_000) { book.asked.size == 1 }
        assertEquals("Grandma" to 30.0, book.asked.single())
        compose.onNodeWithText("Recording… 0/30 seconds").assertExists()
        compose.onNodeWithText("Ask the person to speak naturally", substring = true).assertExists()
        compose.onNodeWithContentDescription("Input level").assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "30 percent"))
        name.assertIsNotEnabled()
        compose.runOnUiThread { book.progress(0.5) }
        compose.onNodeWithText("Recording… 15/30 seconds").assertExists()
        compose.onNodeWithText("Stop without saving").performClick()
        compose.waitUntil(5_000) { book.stopped }
        record.assertIsEnabled()
        compose.onNodeWithText("The recording is too short or too quiet").assertDoesNotExist()
        assertFalse(closed.isCompleted)

        record.performClick()
        compose.waitUntil(5_000) { book.asked.size == 2 }
        book.finish(false)
        compose.onNodeWithText("The recording is too short or too quiet").assertExists()
        compose.onNodeWithText("A voiceprint couldn’t be made", substring = true).assertExists()
        compose.onNodeWithText("Try again").assertDoesNotExist()
        compose.onNode(hasText("OK") and hasAnyAncestor(isDialog())).performClick()
        compose.onNodeWithText("The recording is too short or too quiet").assertDoesNotExist()
        assertEquals("closing the message started a recording", 2, book.asked.size)
        assertFalse(closed.isCompleted)

        record.performClick()
        compose.waitUntil(5_000) { book.asked.size == 3 }
        book.finish(true)
        compose.waitUntil(5_000) { closed.isCompleted }
    }

    @Test
    fun addFromExistingRecordingsAsksThePhoneForAudioFilesAndSaysWhoWasAddedAndWhatWasNot() {
        val book = RecordingBook()
        val files = listOf(Uri.parse("content://recordings/Savta%201.m4a"), Uri.parse("content://recordings/2.m4a"))
        val asked = CopyOnWriteArrayList<Any?>()
        val registry = object : ActivityResultRegistry() {
            override fun <I, O> onLaunch(requestCode: Int, contract: ActivityResultContract<I, O>, input: I, options: ActivityOptionsCompat?) {
                asked.add(input)
                @Suppress("UNCHECKED_CAST")
                dispatchResult(requestCode, files as O)
            }
        }
        val owner = object : ActivityResultRegistryOwner {
            override val activityResultRegistry = registry
        }
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(LocalActivityResultRegistryOwner provides owner) {
                    Column { SavedSpeakersSection(emptyList(), book, onAdd = {}) }
                }
            }
        }
        val add = compose.onNodeWithText("Add from existing recordings")
        add.performClick()
        compose.waitUntil(5_000) { book.picked.size == 1 }
        assertArrayEquals(arrayOf("audio/*"), asked.single() as Array<*>)
        assertEquals(files, book.picked.single())
        add.assertIsNotEnabled()
        val result = RecordingImport.Result(added = mapOf("Savta" to 1), unusable = listOf("2.m4a"))
        book.finishImport(result)
        compose.onNodeWithText("Recordings").assertExists()
        compose.onNodeWithText(result.summary).assertExists()
        compose.onNodeWithText("OK").performClick()
        compose.onNodeWithText("Recordings").assertDoesNotExist()
        add.assertIsEnabled()
    }

    @Test
    fun recordingsBeingAddedCarryOnWhenSettingsClosesAndSayWhoWasAddedWhenItOpensAgain() {
        val book = RecordingBook()
        val files = listOf(Uri.parse("content://recordings/Savta%201.m4a"), Uri.parse("content://recordings/Savta%202.m4a"))
        val registry = object : ActivityResultRegistry() {
            override fun <I, O> onLaunch(requestCode: Int, contract: ActivityResultContract<I, O>, input: I, options: ActivityOptionsCompat?) {
                @Suppress("UNCHECKED_CAST")
                dispatchResult(requestCode, files as O)
            }
        }
        val owner = object : ActivityResultRegistryOwner {
            override val activityResultRegistry = registry
        }
        var showing by mutableStateOf(true)
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(LocalActivityResultRegistryOwner provides owner) {
                    if (showing) Column { SavedSpeakersSection(emptyList(), book, onAdd = {}) }
                }
            }
        }
        compose.onNodeWithText("Add from existing recordings").performClick()
        compose.waitUntil(5_000) { book.picked.size == 1 }
        compose.runOnUiThread { showing = false }
        compose.waitForIdle()
        val result = RecordingImport.Result(added = mapOf("Savta" to 2), unusable = emptyList())
        book.finishImport(result)
        compose.waitForIdle()
        assertFalse("closing Settings stopped the recordings being added", book.importStopped)
        compose.runOnUiThread { showing = true }
        compose.onNodeWithText(result.summary).assertExists()
        compose.onNodeWithText("OK").performClick()
        compose.onNodeWithText("Add from existing recordings").assertIsEnabled()
    }

    private class RecordingBook : SpeakerBook {
        val asked = CopyOnWriteArrayList<Pair<String, Double>>()

        @Volatile
        var stopped = false

        @Volatile
        private var result = CompletableDeferred<Boolean>()

        @Volatile
        private var onProgress: (Double) -> Unit = {}

        override val inputLevel = 0.3f

        override fun needsNewRecording(speaker: SavedSpeaker) = false

        override fun renameSpeaker(name: String, to: String) {}

        override fun removeSpeaker(name: String) {}

        override fun setSpeakerSeparation(threshold: Float) {}

        override suspend fun recordSpeaker(name: String, seconds: Double, onProgress: (Double) -> Unit): Boolean {
            result = CompletableDeferred()
            this.onProgress = onProgress
            asked.add(name to seconds)
            return try {
                result.await()
            } catch (stop: CancellationException) {
                stopped = true
                false
            }
        }

        val picked = CopyOnWriteArrayList<List<Uri>>()

        @Volatile
        private var imported = CompletableDeferred<RecordingImport.Result>()

        @Volatile
        var importStopped = false

        override suspend fun addRecordings(recordings: List<Uri>): RecordingImport.Result {
            imported = CompletableDeferred()
            picked.add(recordings)
            return try {
                imported.await()
            } catch (stop: CancellationException) {
                importStopped = true
                throw stop
            }
        }

        fun finishImport(result: RecordingImport.Result) = imported.complete(result)

        fun progress(fraction: Double) = onProgress(fraction)

        fun finish(saved: Boolean) = result.complete(saved)
    }

    @Test
    fun aCloudKeyTypedInSettingsIsSavedForTheChosenServiceAndTheCloudBecomesTheEngine() {
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Cloud transcription").performScrollTo().performClick()
        compose.onNodeWithText("Deepgram").performScrollTo().performClick()
        compose.onNodeWithText("Paste your Deepgram key here").performScrollTo().performTextInput("dg-device-test")
        compose.onNodeWithText("Paste your Deepgram key here").performImeAction()
        compose.onNodeWithText("Allow and save").performClick()
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Key saved on the phone").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Key saved on the phone").performScrollTo()
        assertEquals("dg-device-test", app.cloudKeys.read(CloudProvider.Deepgram))
        assertEquals(TranscriptionEngineKind.Cloud, app.settings.current.value.engine)
        assertEquals(CloudProvider.Deepgram, app.settings.current.value.cloudProvider)
    }

    @Test
    fun aCloudKeyTheServiceRejectsShowsTheRejectedMessageUnderTheKeyRow() {
        app.cloudKeyCheckHTTP = CloudHTTP { CloudHTTPResponse(401, "{}".toByteArray()) }
        app.settings.change { it.cloudSoundAcknowledged = it.cloudSoundAcknowledged + CloudProvider.Deepgram }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Cloud transcription").performScrollTo().performClick()
        compose.onNodeWithText("Deepgram").performScrollTo().performClick()
        compose.onNodeWithText("Paste your Deepgram key here").performScrollTo().performTextInput("dg-rejected-by-fake")
        compose.onNodeWithText("Paste your Deepgram key here").performImeAction()
        val rejected = "The service didn’t accept this key. Check that you copied all of it."
        compose.waitUntil(5_000) { compose.onAllNodesWithText(rejected).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText(rejected).performScrollTo().assertIsDisplayed()
        assertEquals("dg-rejected-by-fake", app.cloudKeys.read(CloudProvider.Deepgram))
    }

    @Test
    fun aSavedKeyTheServiceRefusesIsCheckedWhenTheSectionShowsAndReplacesTheGreenSavedLine() {
        app.cloudKeyCheckHTTP = CloudHTTP { CloudHTTPResponse(401, "{}".toByteArray()) }
        app.settings.change { it.cloudSoundAcknowledged = it.cloudSoundAcknowledged + CloudProvider.Deepgram }
        app.engineSettings.chooseCloudService(CloudProvider.Soniox)
        app.engineSettings.chooseCloudService(CloudProvider.Deepgram)
        assertTrue(app.cloudKeys.save("dg-refused-since-saved", CloudProvider.Deepgram))
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Cloud transcription").performScrollTo().performClick()
        val rejected = "The service didn’t accept this key. Check that you copied all of it."
        compose.waitUntil(5_000) { compose.onAllNodesWithText(rejected).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText(rejected).performScrollTo().assertIsDisplayed()
        assertEquals(1, compose.onAllNodesWithText(rejected).fetchSemanticsNodes().size)
        compose.onNodeWithText("Key saved on the phone").assertDoesNotExist()
    }

    @Test
    fun withoutAKeyTheCloudSectionSaysWhatAKeyIsAndOffersTheServicesWebsite() {
        app.engineSettings.chooseCloudService(CloudProvider.Soniox)
        app.engineSettings.chooseCloudService(CloudProvider.Deepgram)
        app.cloudKeys.remove(CloudProvider.Deepgram)
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Cloud transcription").performScrollTo().performClick()
        compose.onNodeWithText("A key is a long code you get from the Deepgram website after opening an account there.").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Open the Deepgram website").performScrollTo().assertHasClickAction()
        compose.onNodeWithText("Key saved on the phone").assertDoesNotExist()
    }

    @Test
    fun aComputerAddressAndPairingCodeTypedInSettingsAreSavedWithHintsForAddressesThatWillNotWork() {
        compose.onNodeWithText("Settings").performClick()
        compose.onAllNodesWithText("Home computer").onFirst().performScrollTo().performClick()
        val address = compose.onNodeWithText("Computer address").performScrollTo()
        address.performTextInput("pc.example.net")
        compose.onNodeWithText("Outside the home network, use the address that starts with wss://").performScrollTo()
        address.performTextClearance()
        address.performTextInput("ws://bad host")
        compose.onNodeWithText("That address doesn’t look right").performScrollTo()
        address.performTextClearance()
        address.performTextInput("  ws://192.168.1.20:8765 ")
        compose.onNodeWithText("That address doesn’t look right").assertDoesNotExist()
        compose.onNodeWithText("Outside the home network, use the address that starts with wss://").assertDoesNotExist()
        address.performImeAction()
        // The address is saved off the main thread, which the test rule does not wait for.
        compose.waitUntil(5_000) { app.settings.current.value.homeServerAddress == "ws://192.168.1.20:8765" }
        assertEquals("ws://192.168.1.20:8765", app.settings.current.value.homeServerAddress)
        compose.onNodeWithText("The pairing code from the computer").performScrollTo().performTextInput(" device-test-code ")
        compose.onNodeWithText("The pairing code from the computer").performImeAction()
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Pairing code saved on the phone").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Pairing code saved on the phone").performScrollTo()
        compose.onNodeWithText("New code instead of the saved one").performScrollTo()
        assertEquals("device-test-code", app.homeServerCode.read())
        assertEquals(TranscriptionEngineKind.HomeServer, app.settings.current.value.engine)
    }

    @Test
    fun aKeyTypedButNeverSavedIsKeptWhenSettingsCloseOnceTheServiceWasAgreedTo() {
        app.settings.change { it.cloudSoundAcknowledged = it.cloudSoundAcknowledged + CloudProvider.Deepgram }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Cloud transcription").performScrollTo().performClick()
        compose.onNodeWithText("Deepgram").performScrollTo().performClick()
        compose.onNodeWithText("Paste your Deepgram key here").performScrollTo().performTextInput("dg-kept-on-close")
        compose.onNodeWithText("Close").performScrollTo().performClick()
        // Settings saves what was typed on a coroutine and only then closes.
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Close").fetchSemanticsNodes().isEmpty() }
        compose.waitUntil(5_000) { app.cloudKeys.read(CloudProvider.Deepgram) == "dg-kept-on-close" }
        assertEquals("dg-kept-on-close", app.cloudKeys.read(CloudProvider.Deepgram))
    }

    @Test
    fun aKeyTypedForAServiceNeverAgreedToIsNotSavedWhenSettingsCloseAndNothingIsSent() {
        app.settings.change { it.cloudSoundAcknowledged = emptySet() }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Cloud transcription").performScrollTo().performClick()
        compose.onNodeWithText("Deepgram").performScrollTo().performClick()
        compose.onNodeWithText("Paste your Deepgram key here").performScrollTo().performTextInput("dg-not-agreed")
        compose.onNodeWithText("Close").performScrollTo().performClick()
        compose.onNodeWithText("Send the audio to Deepgram?").assertExists()
        compose.onNodeWithText("Cancel").performClick()
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Close").fetchSemanticsNodes().isEmpty() }
        compose.waitForIdle()
        assertNull(app.cloudKeys.read(CloudProvider.Deepgram))
        assertEquals(emptySet<CloudProvider>(), app.settings.current.value.cloudSoundAcknowledged)
    }

    @Test
    fun aKeyPastedForAServiceNotYetAgreedToAsksBeforeSettingsCloseAndAllowSavesIt() {
        app.settings.change { it.cloudSoundAcknowledged = emptySet() }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Cloud transcription").performScrollTo().performClick()
        compose.onNodeWithText("Deepgram").performScrollTo().performClick()
        compose.onNodeWithText("Paste your Deepgram key here").performScrollTo().performTextInput("dg-asked-on-back")
        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
        compose.onNodeWithText("Send the audio to Deepgram?").assertExists()
        assertNull(app.cloudKeys.read(CloudProvider.Deepgram))
        compose.onNodeWithText("Allow and save").performClick()
        // As above: the key is stored on a coroutine before Settings close.
        // On GitHub's emulator Close was still there when looked for at once.
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Close").fetchSemanticsNodes().isEmpty() }
        compose.waitUntil(5_000) { app.cloudKeys.read(CloudProvider.Deepgram) == "dg-asked-on-back" }
        assertEquals(setOf(CloudProvider.Deepgram), app.settings.current.value.cloudSoundAcknowledged)
    }

    @Test
    fun aKeyThePhoneFailsToStoreAsSettingsCloseKeepsSettingsOpenAndTryAgainSavesIt() {
        app.settings.change { it.cloudSoundAcknowledged = setOf(CloudProvider.Deepgram) }
        val keyFile = File(File(app.noBackupFilesDir, "cloud-keys"), CloudProvider.Deepgram.keychainService)
        try {
            File(keyFile, "in-the-way").apply { parentFile?.mkdirs() }.writeText("blocks the key file")
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Cloud transcription").performScrollTo().performClick()
            compose.onNodeWithText("Deepgram").performScrollTo().performClick()
            compose.onNodeWithText("Paste your Deepgram key here").performScrollTo().performTextInput("dg-not-stored")
            compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
            compose.waitUntil(5_000) { compose.onAllNodesWithText("The key wasn’t saved. Try again.").fetchSemanticsNodes().isNotEmpty() }
            compose.onNodeWithText("Paste your Deepgram key here").assertExists()
            assertNull(app.cloudKeys.read(CloudProvider.Deepgram))
            keyFile.deleteRecursively()
            compose.onNodeWithText("Try again").performClick()
            compose.waitUntil(5_000) { app.cloudKeys.read(CloudProvider.Deepgram) == "dg-not-stored" }
            compose.waitUntil(5_000) { compose.onAllNodesWithText("Paste your Deepgram key here").fetchSemanticsNodes().isEmpty() }
        } finally {
            keyFile.deleteRecursively()
        }
    }

    @Test
    fun anAddressAndCodeTypedButNeverSavedAreKeptWhenBackLeavesSettings() {
        compose.onNodeWithText("Settings").performClick()
        compose.onAllNodesWithText("Home computer").onFirst().performScrollTo().performClick()
        compose.onNodeWithText("Computer address").performScrollTo().performTextInput("ws://192.168.1.21:8765")
        compose.onNodeWithText("The pairing code from the computer").performScrollTo().performTextInput("code-kept-on-back")
        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
        // Settings saves what was typed before it closes, off the main
        // thread, which the test rule does not wait for: on GitHub's slower
        // emulator Close was still there when looked for at once.
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Close").fetchSemanticsNodes().isEmpty() }
        assertEquals("ws://192.168.1.21:8765", app.settings.current.value.homeServerAddress)
        assertEquals("code-kept-on-back", app.homeServerCode.read())
    }

    @Test
    fun aFailedTestOfAnAddressOnlyTheHomeWiFiReachesSaysSoInsteadOfBlamingTheComputer() {
        compose.onNodeWithText("Settings").performClick()
        compose.onAllNodesWithText("Home computer").onFirst().performScrollTo().performClick()
        compose.onNodeWithText("Computer address").performScrollTo().performTextInput("ws://10.0.2.2:9")
        compose.onNodeWithText("The pairing code from the computer").performScrollTo().performTextInput("code-for-the-test")
        keyboardAway()
        compose.onNodeWithText("Test connection").performScrollTo().performClick()
        waitForNoAnswerFromTheComputer()
        compose.onNodeWithText("This address works only on the home Wi‑Fi", substring = true).assertExists()
        compose.onNodeWithText("Check that it’s on, awake", substring = true).assertDoesNotExist()
    }

    @Test
    fun testingAComputerThatDoesNotAnswerSavesWhatWasTypedAndSaysSo() {
        compose.onNodeWithText("Settings").performClick()
        compose.onAllNodesWithText("Home computer").onFirst().performScrollTo().performClick()
        compose.onNodeWithText("Computer address").performScrollTo().performTextInput("ws://10.0.2.2:9")
        compose.onNodeWithText("The pairing code from the computer").performScrollTo().performTextInput("code-for-the-test")
        keyboardAway()
        compose.onNodeWithText("Test connection").performScrollTo().performClick()
        waitForNoAnswerFromTheComputer()
        assertEquals("ws://10.0.2.2:9", app.settings.current.value.homeServerAddress)
        assertEquals("code-for-the-test", app.homeServerCode.read())
    }

    @Test
    fun theSpeedSliderSavesItsStepAndTheUsualSettingComesBackWithOneTap() {
        compose.onNodeWithText("Settings").performClick()
        compose.onAllNodesWithText("Home computer").onFirst().performScrollTo().performClick()
        val slider = compose.onNodeWithContentDescription("Speed or accuracy on the computer")
        slider.performScrollTo().performSemanticsAction(SemanticsActions.SetProgress) { it(3f) }
        assertEquals(3, app.settings.current.value.homeServerBeam)
        slider.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "3 of 7"))
        compose.onNodeWithText("Back to the usual setting").performScrollTo().performClick()
        assertEquals(5, app.settings.current.value.homeServerBeam)
        slider.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "5 of 7, usual"))
        compose.onNodeWithText("Back to the usual setting").assertDoesNotExist()
    }

    @Test
    fun aComputerPairedFromItsLinkWhileSettingsAreOpenShowsItsCodeAsSaved() {
        compose.onNodeWithText("Settings").performClick()
        compose.onAllNodesWithText("Home computer").onFirst().performScrollTo().performClick()
        compose.onNodeWithText("The pairing code from the computer").performScrollTo()
        compose.onNodeWithText("Pairing code saved on the phone").assertDoesNotExist()
        compose.runOnUiThread { app.pairing.open("ozen://pair?address=ws://192.168.1.20:8765&code=example-code-123") }
        compose.onNodeWithText("Connect").performClick()
        compose.waitUntil(5_000) { app.homeServerCode.read() == "example-code-123" }
        assertEquals("example-code-123", app.homeServerCode.read())
        val worked = "Connected with the code you scanned. Captions come from the computer at home."
        compose.waitUntil(5_000) { compose.onAllNodesWithText(worked).fetchSemanticsNodes().isNotEmpty() }
        compose.onNode(hasText("Close") and hasAnyAncestor(isDialog())).performClick()
        compose.onNodeWithText(worked).assertDoesNotExist()
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Pairing code saved on the phone").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Pairing code saved on the phone").performScrollTo()
        compose.onNodeWithText("Delete code").performScrollTo()
    }

    @Test
    fun aNewPairingQuestionIsNotHiddenUnderTheLastPairingsConfirmation() {
        val worked = "Connected with the code you scanned. Captions come from the computer at home."
        compose.runOnUiThread {
            app.pairing.paired.value = true
            app.pairing.open("ozen://pair?address=ws://192.168.1.20:8765&code=example-code-123")
        }
        compose.onNodeWithText("Connect to the home computer?").assertExists()
        compose.onNodeWithText(worked).assertDoesNotExist()
        compose.onNode(hasText("Cancel") and hasAnyAncestor(isDialog())).performClick()
        compose.onNodeWithText("Connect to the home computer?").assertDoesNotExist()
        compose.onNodeWithText(worked).assertExists()
    }

    @Test
    fun turningThePhoneRightAfterConnectingFromAPairingLinkStillSavesTheCodeAndShowsIt() {
        compose.onNodeWithText("Settings").performClick()
        compose.onAllNodesWithText("Home computer").onFirst().performScrollTo().performClick()
        compose.runOnUiThread { app.pairing.open("ozen://pair?address=ws://192.168.1.20:8765&code=example-code-123") }
        compose.onNodeWithText("Connect").performClick()
        compose.activityRule.scenario.recreate()
        compose.waitUntil(5_000) { app.homeServerCode.read() == "example-code-123" }
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Pairing code saved on the phone").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Connect").assertDoesNotExist()
        assertEquals("ws://192.168.1.20:8765", app.settings.current.value.homeServerAddress)
    }

    @Test
    fun deletingThePairingCodeAsksFirstThenRemovesIt() {
        app.homeServerCode.save("code-to-delete")
        compose.onNodeWithText("Settings").performClick()
        compose.onAllNodesWithText("Home computer").onFirst().performScrollTo().performClick()
        compose.onNodeWithText("Delete code").performScrollTo().performClick()
        compose.onNodeWithText("Delete the computer’s code?").assertExists()
        compose.onNodeWithText("Until the computer’s QR code is scanned again", substring = true).assertExists()
        assertEquals("code-to-delete", app.homeServerCode.read())
        compose.onNode(hasText("Delete") and hasAnyAncestor(isDialog())).performClick()
        compose.waitUntil(5_000) { app.homeServerCode.read() == null }
        assertNull(app.homeServerCode.read())
        compose.onNodeWithText("Pairing code saved on the phone").assertDoesNotExist()
        compose.onNodeWithText("Delete code").assertDoesNotExist()
    }

    @Test
    fun anOpenRouterModelChosenInSettingsIsSaved() {
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Cloud transcription").performScrollTo().performClick()
        compose.onNodeWithText("OpenRouter").performScrollTo().performClick()
        compose.onNodeWithText("Fast (Gemini Flash Lite)").performScrollTo().performClick()
        assertEquals(CloudSpeech.FAST_MODEL, app.settings.current.value.cloudModel)
        compose.onNodeWithText("More accurate, a bit slower (Gemini Flash)").performScrollTo().performClick()
        assertEquals(CloudSpeech.ACCURATE_MODEL, app.settings.current.value.cloudModel)
    }

    @Test
    fun theTextSizeAndBoldTextChosenInSettingsAreHowCaptionsAreDrawn() {
        app.settings.change { it.display = DisplayPreferences.default }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithContentDescription("Text size").performScrollTo().performSemanticsAction(SemanticsActions.SetProgress) { it(40f) }
        compose.waitForIdle()
        assertEquals(40.0, app.settings.current.value.display.fontSize, 0.0)
        compose.onNodeWithContentDescription("Text size").assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "Points: 40"))
        compose.onNodeWithText("Back to the usual size").assertExists()
        compose.onNodeWithText("Bold text").performScrollTo().performClick()
        assertTrue(app.settings.current.value.display.boldText)
        compose.onNodeWithText("Close").performScrollTo().performClick()

        val line = TranscriptSegment(id = UUID.randomUUID(), text = "Drawn as chosen", isCommitted = true, startTimestamp = 0.0, lastUpdateTimestamp = 0.0)
        compose.runOnUiThread {
            CaptionState.show(PipelinePhase.Paused, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = listOf(line))
        }
        val layouts = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText("Drawn as chosen").performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        assertEquals(40.sp, layouts.single().layoutInput.style.fontSize)
        assertEquals(FontWeight.Bold, layouts.single().layoutInput.style.fontWeight)
    }

    @Test
    fun largeTextSettingsCanSaveAndResetTheCaptionSize() {
        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        fun shell(command: String): String =
            ParcelFileDescriptor.AutoCloseInputStream(automation.executeShellCommand(command)).bufferedReader().use { it.readText().trim() }

        val fontScaleBefore = shell("settings get system font_scale")
        val displayBefore = app.settings.current.value.display
        val default = DisplayPreferences.default
        try {
            app.settings.change { it.display = default }
            shell("settings put system font_scale 2.0")
            compose.activityRule.scenario.recreate()
            compose.waitUntil(10_000) { compose.activity.resources.configuration.fontScale == 2f }

            val line = TranscriptSegment(
                id = UUID.randomUUID(), text = "Size check caption", isCommitted = true,
                startTimestamp = 0.0, lastUpdateTimestamp = 0.0,
            )
            fun showCaption() {
                compose.runOnUiThread {
                    CaptionState.show(PipelinePhase.Paused, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = listOf(line))
                }
            }
            fun captionSize(): TextUnit {
                val layouts = mutableListOf<TextLayoutResult>()
                compose.onNodeWithText(line.text).assertIsDisplayed()
                    .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
                return layouts.single().layoutInput.style.fontSize
            }
            fun savedCaptionSize(): Double {
                assertTrue("Caption size should save successfully", app.settings.waitForWrites())
                return SettingsStore(File(app.filesDir, "ozen-settings.json")).load().display.fontSize
            }
            showCaption()
            assertEquals(default.fontSize.toFloat().sp, captionSize())

            val settings = compose.onNodeWithText("Settings")
            val slider = compose.onNodeWithContentDescription("Text size")
            settings.performClick()
            slider.performScrollTo().assertIsDisplayed()
                .performSemanticsAction(SemanticsActions.SetProgress) { it(40f) }
            compose.onNodeWithText("Close").performClick()
            assertEquals(40.sp, captionSize())
            assertEquals(40.0, savedCaptionSize(), 0.0)

            compose.activityRule.scenario.recreate()
            compose.waitUntil(10_000) { compose.activity.resources.configuration.fontScale == 2f }
            assertEquals(40.0, app.settings.current.value.display.fontSize, 0.0)
            showCaption()
            assertEquals(40.sp, captionSize())

            settings.performClick()
            val density = Density(compose.activity)
            val drawnSize = with(density) { 40.sp.toDp().value.roundToInt() }
            slider.performScrollTo().assert(
                SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "Points: $drawnSize"),
            )
            assertEquals(40.0, app.settings.current.value.display.fontSize, 0.0)
            val reset = compose.onNodeWithText("Back to the usual size")
            reset.performScrollTo().assertIsDisplayed().performClick()
            reset.assertDoesNotExist()
            assertEquals(default.fontSize, app.settings.current.value.display.fontSize, 0.0)
            assertEquals(default.fontSize, savedCaptionSize(), 0.0)

            val layouts = mutableListOf<TextLayoutResult>()
            compose.onNodeWithText("Hello, Grandma", substring = true, useUnmergedTree = true)
                .performScrollTo().performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
            assertEquals(default.fontSize.toFloat().sp, layouts.single().layoutInput.style.fontSize)
            compose.onNodeWithText("Close").performClick()
            assertEquals(default.fontSize.toFloat().sp, captionSize())
        } finally {
            app.settings.change { it.display = displayBefore }
            shell(if (fontScaleBefore == "null") "settings delete system font_scale" else "settings put system font_scale $fontScaleBefore")
        }
    }

    @Test
    fun changingAppLanguageKeepsTheSavedAndRenderedCaptionSize() {
        val languageBefore = app.settings.current.value.appLanguage
        val displayBefore = app.settings.current.value.display
        try {
            app.settings.change {
                it.appLanguage = AppLanguage.English
                it.display = DisplayPreferences.default
            }
            compose.activityRule.scenario.recreate()
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithContentDescription("Text size").performScrollTo()
                .performSemanticsAction(SemanticsActions.SetProgress) { it(40f) }
            compose.onNodeWithContentDescription("App language, English").performScrollTo().performClick()
            compose.onNode(hasText("עברית") and hasAnyAncestor(isPopup())).performClick()
            compose.waitUntil(5_000) { app.settings.current.value.appLanguage == AppLanguage.Hebrew }
            val close = compose.onNodeWithText("סגירה")
            close.performScrollTo().assertIsDisplayed().performClick()

            assertTrue("Settings should save successfully", app.settings.waitForWrites())
            val saved = SettingsStore(File(app.filesDir, "ozen-settings.json")).load()
            assertEquals(AppLanguage.Hebrew, saved.appLanguage)
            assertEquals(40.0, saved.display.fontSize, 0.0)

            val caption = TranscriptSegment(
                id = UUID.randomUUID(), text = "בדיקת גודל כתובית", isCommitted = true,
                startTimestamp = 0.0, lastUpdateTimestamp = 0.0,
            )
            compose.runOnUiThread {
                CaptionState.show(PipelinePhase.Paused, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = listOf(caption))
            }
            val layouts = mutableListOf<TextLayoutResult>()
            compose.onNodeWithText(caption.text).assertIsDisplayed()
                .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
            assertEquals(40.sp, layouts.single().layoutInput.style.fontSize)
        } finally {
            app.settings.change {
                it.appLanguage = languageBefore
                it.display = displayBefore
            }
        }
    }

    @Test
    fun returningToEnglishKeepsTheSavedAndRenderedCaptionSize() {
        val languageBefore = app.settings.current.value.appLanguage
        val displayBefore = app.settings.current.value.display
        val store = SettingsStore(File(app.filesDir, "ozen-settings.json"))
        try {
            assertTrue(app.settings.changeAndSave {
                it.appLanguage = AppLanguage.Hebrew
                it.display = DisplayPreferences.default.copy(fontSize = 40.0)
            })
            compose.activityRule.scenario.recreate()
            withLargeTextWindow { resizeTo ->
                resizeTo(360)
                compose.onNodeWithText("הגדרות").performClick()
                assertEquals(LayoutDirection.Rtl, settingsHeadingDirection("שפת האפליקציה"))
                compose.onNodeWithContentDescription("שפת האפליקציה, עברית").performScrollTo().performClick()
                compose.onNode(hasText("English") and hasAnyAncestor(isPopup())).performClick()
                compose.waitUntil(5_000) { app.settings.current.value.appLanguage == AppLanguage.English }
                compose.onNodeWithText("Close").performScrollTo().performClick()

                val settings = compose.onNodeWithText("Settings")
                settings.assertIsDisplayed().performClick()
                assertEquals(LayoutDirection.Ltr, settingsHeadingDirection("App language"))
                compose.onNodeWithContentDescription("App language, English").performScrollTo().assertIsDisplayed()
                compose.onNodeWithText("Close").performScrollTo().performClick()

                assertTrue(app.settings.waitForWrites())
                val saved = store.load()
                assertEquals(AppLanguage.English, saved.appLanguage)
                assertEquals(40.0, saved.display.fontSize, 0.0)
                val caption = TranscriptSegment(
                    id = UUID.randomUUID(), text = "Size check caption", isCommitted = true,
                    startTimestamp = 0.0, lastUpdateTimestamp = 0.0,
                )
                compose.runOnUiThread {
                    CaptionState.show(PipelinePhase.Paused, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = listOf(caption))
                }
                val layouts = mutableListOf<TextLayoutResult>()
                compose.onNodeWithText(caption.text).assertIsDisplayed()
                    .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
                assertEquals(40.sp, layouts.single().layoutInput.style.fontSize)
            }
        } finally {
            app.settings.change {
                it.appLanguage = languageBefore
                it.display = displayBefore
            }
        }
    }

    @Test
    fun theUsualTextSizeComesBackWithOneTapAndTheDisplaySwitchesAreSaved() {
        app.settings.change { it.display = DisplayPreferences.default.copy(fontSize = 50.0) }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Back to the usual size").performScrollTo().performClick()
        assertEquals(DisplayPreferences.default.fontSize, app.settings.current.value.display.fontSize, 0.0)
        compose.onNodeWithText("Back to the usual size").assertDoesNotExist()
        compose.onNodeWithText("Screen doesn’t turn off while listening").performScrollTo().performClick()
        assertFalse(app.settings.current.value.display.keepScreenAwake)
        compose.onNodeWithText("Hide the buttons while captions are running").performScrollTo().performClick()
        assertFalse(app.settings.current.value.display.autoHideControls)
        compose.onNodeWithText("Question mark next to lines", substring = true).performScrollTo().performClick()
        assertFalse(app.settings.current.value.display.markUncertainLines)
    }

    @Test
    fun theColoursChosenInSettingsAreSavedAndTheSampleLineShowsThem() {
        app.settings.change { it.display = DisplayPreferences.default }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Black on white").performScrollTo().performClick()
        assertEquals(DisplayPreferences.Theme.Light, app.settings.current.value.display.theme)
        val layouts = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText("Hello, Grandma", substring = true).performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        assertEquals(Color.Black, layouts.single().layoutInput.style.color)
        compose.onNodeWithText("Yellow on black").performScrollTo().performClick()
        assertEquals(DisplayPreferences.Theme.HighContrast, app.settings.current.value.display.theme)
    }

    @Test
    fun onBlackOnWhiteTheSavedCodeAndNoAnswerNotesStayReadable() {
        app.settings.change { it.display = DisplayPreferences.default.copy(theme = DisplayPreferences.Theme.Light) }
        app.homeServerCode.save("code-for-the-test")
        compose.onNodeWithText("Settings").performClick()
        compose.onAllNodesWithText("Home computer").onFirst().performScrollTo().performClick()
        compose.onNodeWithText("Computer address").performScrollTo().performTextInput("ws://10.0.2.2:9")
        keyboardAway()
        assertReadableOnWhite("Pairing code saved on the phone")
        compose.onNodeWithText("Test connection").performScrollTo().performClick()
        waitForNoAnswerFromTheComputer()
        assertReadableOnWhite("No answer from the computer")
    }

    @Test
    fun namesAndWordsAreAddedFirstListedOnceAndDeletedInSettings() {
        app.settings.change { it.vocabulary = emptyList() }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Names and special words").performScrollTo()
        compose.onNode(hasText("Names and special words") and hasText("Empty")).assertExists()
        compose.onNodeWithText("Names and special words").performClick()
        compose.onNodeWithText("No names yet").assertExists()
        val field = compose.onNode(hasSetTextAction() and hasImeAction(ImeAction.Done))
        field.performTextInput("Shira")
        compose.onNodeWithText("Add").performClick()
        compose.waitUntil(5_000) { app.settings.current.value.vocabulary == listOf("Shira") }
        field.performTextInput("Dr. Levi")
        field.performImeAction()
        compose.waitUntil(5_000) { app.settings.current.value.vocabulary == listOf("Dr. Levi", "Shira") }
        compose.onNodeWithText("2 / 200").assertExists()

        field.performTextInput("shira")
        compose.onNodeWithText("\u201CShira\u201D is already in the list.").assertExists()
        compose.onNodeWithText("Add").assertIsNotEnabled()
        field.performImeAction()
        assertEquals(listOf("Dr. Levi", "Shira"), app.settings.current.value.vocabulary)
        field.performTextClearance()

        compose.onNodeWithText("Shira").performTouchInput { longClick() }
        compose.onNodeWithText("Delete").performClick()
        compose.waitUntil(5_000) { app.settings.current.value.vocabulary == listOf("Dr. Levi") }
        compose.onNodeWithText("Back").performClick()
        compose.onNodeWithText("Names and special words").performScrollTo()
        compose.onNode(hasText("Names and special words") and hasText("1")).assertExists()

        compose.onNodeWithText("Names and special words").performClick()
        val word = compose.onNode(hasText("Dr. Levi") and SemanticsMatcher.keyIsDefined(SemanticsActions.CustomActions)).fetchSemanticsNode()
        val delete = word.config[SemanticsActions.CustomActions].single { it.label == "Delete" }
        compose.runOnUiThread { delete.action() }
        compose.waitUntil(5_000) { app.settings.current.value.vocabulary.isEmpty() }
        compose.onNodeWithText("No names yet").assertExists()
    }

    @Test
    fun theWordsListSaysHowToMoveOrDeleteANameOnceItHasOne() {
        val hint = "Press and hold a name to move it or delete it."
        val before = app.settings.current.value.vocabulary
        try {
            app.settings.change { it.vocabulary = emptyList() }
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Names and special words").performScrollTo().performClick()
            compose.onNodeWithText("No names yet").assertExists()
            compose.onNodeWithText(hint).assertDoesNotExist()
            app.settings.change { it.vocabulary = listOf("Shira") }
            compose.waitUntil(5_000) { compose.onAllNodesWithText(hint).fetchSemanticsNodes().isNotEmpty() }
        } finally {
            app.settings.change { it.vocabulary = before }
        }
    }

    @Test
    fun theImportantWordsListSaysHowToDeleteAWordOnceItHasOne() {
        val hint = "Press and hold a word to delete it."
        val before = app.settings.current.value.keywordAlerts
        try {
            app.settings.change { it.keywordAlerts = emptyList() }
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Important words").performScrollTo().performClick()
            compose.waitUntil(5_000) { compose.onAllNodesWithText("No words yet", substring = true).fetchSemanticsNodes().isNotEmpty() }
            compose.onNodeWithText(hint).assertDoesNotExist()
            app.settings.change { it.keywordAlerts = listOf(KeywordAlert(phrase = "Shira")) }
            compose.waitUntil(5_000) { compose.onAllNodesWithText(hint).fetchSemanticsNodes().isNotEmpty() }
        } finally {
            app.settings.change { it.keywordAlerts = before }
        }
    }

    @Test
    fun aNameIsMovedUpOrDownTheWordsListFromItsHoldMenuOrTheScreenReader() {
        app.settings.change { it.vocabulary = listOf("Shira", "Dr. Levi", "Amoxicillin") }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Names and special words").performScrollTo().performClick()
        compose.onNodeWithText("Dr. Levi").performTouchInput { longClick() }
        compose.onNodeWithText("Move up").performClick()
        compose.waitUntil(5_000) { app.settings.current.value.vocabulary == listOf("Dr. Levi", "Shira", "Amoxicillin") }

        compose.onNodeWithText("Dr. Levi").performTouchInput { longClick() }
        compose.onNodeWithText("Move up").assertDoesNotExist()
        compose.onNodeWithText("Delete").assertExists()
        compose.onNodeWithText("Move down").performClick()
        compose.waitUntil(5_000) { app.settings.current.value.vocabulary == listOf("Shira", "Dr. Levi", "Amoxicillin") }

        val last = compose.onNode(hasText("Amoxicillin") and SemanticsMatcher.keyIsDefined(SemanticsActions.CustomActions)).fetchSemanticsNode()
        assertEquals(listOf("Move up", "Delete"), last.config[SemanticsActions.CustomActions].map { it.label })
        compose.runOnUiThread { last.config[SemanticsActions.CustomActions].single { it.label == "Move up" }.action() }
        compose.waitUntil(5_000) { app.settings.current.value.vocabulary == listOf("Shira", "Amoxicillin", "Dr. Levi") }
    }

    @Test
    fun turningThePhoneKeepsTheQuestionAboutDeletingAnImportantWordOpen() {
        app.settings.change { it.keywordAlerts = emptyList() }
        val phrases = { app.settings.current.value.keywordAlerts.map { it.phrase } }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Important words").performScrollTo().performClick()
        compose.onNode(hasSetTextAction()).performTextInput("Shira")
        compose.onNodeWithContentDescription("Add").performClick()
        compose.waitUntil(5_000) { phrases() == listOf("Shira") }
        compose.onNodeWithText("Shira").performTouchInput { longClick() }
        compose.onNodeWithText("Delete").performClick()
        compose.onNodeWithText("Delete “Shira”?").assertExists()
        compose.activityRule.scenario.recreate()
        compose.onNodeWithText("Delete “Shira”?").assertExists()
        compose.onNode(hasText("Delete") and hasAnyAncestor(isDialog())).performClick()
        compose.waitUntil(5_000) { phrases().isEmpty() }
    }

    private fun assertQuestionSurvivesTurning(title: String) {
        compose.onNodeWithText(title).assertExists()
        compose.activityRule.scenario.recreate()
        compose.onNodeWithText(title).assertExists()
        compose.onNodeWithText("Cancel").performClick()
        compose.waitUntil(5_000) { compose.onAllNodesWithText(title).fetchSemanticsNodes().isEmpty() }
        compose.onNodeWithText(title).assertDoesNotExist()
    }

    @Test
    fun turningThePhoneKeepsTheCloudAudioConsentQuestionOpen() {
        app.settings.change { it.cloudSoundAcknowledged = emptySet() }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Cloud transcription").performScrollTo().performClick()
        compose.onNodeWithText("Deepgram").performScrollTo().performClick()
        compose.onNodeWithText("Paste your Deepgram key here").performScrollTo().performTextInput("dg-rotate")
        compose.onNodeWithText("Paste your Deepgram key here").performImeAction()
        assertQuestionSurvivesTurning("Send the audio to Deepgram?")
    }

    @Test
    fun turningThePhoneKeepsTheDeleteKeyQuestionOpen() {
        app.settings.change { it.cloudSoundAcknowledged = it.cloudSoundAcknowledged + CloudProvider.Deepgram }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Cloud transcription").performScrollTo().performClick()
        compose.onNodeWithText("Deepgram").performScrollTo().performClick()
        compose.onNodeWithText("Paste your Deepgram key here").performScrollTo().performTextInput("dg-rotate")
        compose.onNodeWithText("Paste your Deepgram key here").performImeAction()
        compose.waitUntil(5_000) { app.cloudKeys.read(CloudProvider.Deepgram) != null }
        compose.onNodeWithText("Delete key").performScrollTo().performClick()
        assertQuestionSurvivesTurning("Delete the cloud key?")
    }

    @Test
    fun turningThePhoneKeepsTheDeleteCodeQuestionOpen() {
        app.homeServerCode.save("example-code-123")
        compose.onNodeWithText("Settings").performClick()
        compose.onAllNodesWithText("Home computer").onFirst().performScrollTo().performClick()
        compose.onNodeWithText("Delete code").performScrollTo().performClick()
        assertQuestionSurvivesTurning("Delete the computer’s code?")
    }

    @Test
    fun turningThePhoneKeepsTheWalkthroughAgainAndClearCaptionsQuestionsOpen() {
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Show the initial walkthrough again").performScrollTo().performClick()
        assertQuestionSurvivesTurning("Show the initial walkthrough again?")
        compose.onNodeWithText("Clear captions from the screen").performScrollTo().performClick()
        assertQuestionSurvivesTurning("Delete all captions from the screen?")
    }

    @Test
    fun importantWordsAreAddedSwitchedOffAndBackOnAndDeletedAfterAskingInSettings() {
        app.settings.change { it.keywordAlerts = emptyList() }
        val phrases = { app.settings.current.value.keywordAlerts.map { it.phrase to it.isEnabled } }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Important words").performScrollTo()
        compose.onNode(hasText("Important words") and hasText("None")).assertExists()
        compose.onNodeWithText("Important words").performClick()
        compose.onNodeWithText("No words yet", substring = true).assertExists()
        compose.onNodeWithText("Add: Grandma").performClick()
        compose.waitUntil(5_000) { phrases() == listOf("סבתא" to true) }
        assertTrue(compose.onAllNodesWithText("Add: Grandma").fetchSemanticsNodes().isEmpty())

        val field = compose.onNode(hasSetTextAction())
        val otherLetters = "Captions are written in the letters of the spoken language, so a word written in other letters may never be found."
        field.performTextInput("Shira")
        compose.onNodeWithText(otherLetters).assertExists()
        compose.onNodeWithContentDescription("Add").performClick()
        compose.waitUntil(5_000) { phrases() == listOf("סבתא" to true, "Shira" to true) }
        compose.onNode(hasText("Shira") and hasText(otherLetters)).assertExists()

        compose.onNode(hasText("Grandma") and isToggleable()).performClick()
        compose.waitUntil(5_000) { phrases() == listOf("סבתא" to false, "Shira" to true) }
        field.performTextInput("סבתא")
        compose.onNodeWithText("\u201CGrandma\u201D is already in the list, turned off. Tap the plus to turn it back on.").assertExists()
        compose.onNodeWithContentDescription("Turn on").performClick()
        compose.waitUntil(5_000) { phrases() == listOf("סבתא" to true, "Shira" to true) }

        compose.onNodeWithText("Shira").performTouchInput { longClick() }
        compose.onNodeWithText("Delete").performClick()
        compose.onNodeWithText("Delete \u201CShira\u201D?").assertExists()
        compose.onNodeWithText("The phone will stop alerting when this word is said.").assertExists()
        compose.onNode(hasText("Cancel") and hasAnyAncestor(isDialog())).performClick()
        compose.waitForIdle()
        assertEquals(2, phrases().size)
        val row = compose.onNode(hasText("Shira") and SemanticsMatcher.keyIsDefined(SemanticsActions.CustomActions)).fetchSemanticsNode()
        val delete = row.config[SemanticsActions.CustomActions].single { it.label == "Delete" }
        compose.runOnUiThread { delete.action() }
        compose.onNode(hasText("Delete") and hasAnyAncestor(isDialog())).performClick()
        compose.waitUntil(5_000) { phrases() == listOf("סבתא" to true) }

        compose.onNodeWithText("Back").performClick()
        compose.onNodeWithText("Important words").performScrollTo()
        compose.onNode(hasText("Important words") and hasText("1")).assertExists()
        compose.onNodeWithText("Important words").performClick()
        compose.onNode(hasText("Grandma") and isToggleable()).performClick()
        compose.waitUntil(5_000) { phrases() == listOf("סבתא" to false) }
        compose.onNodeWithText("Back").performClick()
        compose.onNodeWithText("Important words").performScrollTo()
        compose.onNode(hasText("Important words") and hasText("0")).assertExists()
    }

    @Test
    fun alertsWhileTheScreenIsOffAreSwitchedInSettings() {
        app.settings.change { it.notifyWhenInBackground = true }
        compose.onNodeWithText("Settings").performClick()
        val row = compose.onNode(hasText("Alert on phone when the screen is off") and isToggleable())
        row.performScrollTo().assertIsOn().performClick()
        compose.waitUntil(5_000) { !app.settings.current.value.notifyWhenInBackground }
        row.assertIsOff().performClick()
        compose.waitUntil(5_000) { app.settings.current.value.notifyWhenInBackground }
    }

    @Test
    fun talkBackReadingNewLinesAloudIsSwitchedWithTheDisplay() {
        app.settings.change { it.display = it.display.copy(announceNewLines = true) }
        compose.onNodeWithText("Settings").performClick()
        val row = compose.onNode(hasText("TalkBack reads new lines aloud") and isToggleable())
        row.performScrollTo().assertIsOn().performClick()
        compose.waitUntil(5_000) { !app.settings.current.value.display.announceNewLines }
        row.assertIsOff().performClick()
        compose.waitUntil(5_000) { app.settings.current.value.display.announceNewLines }
    }

    @Test
    fun captionsOnTheLockScreenAreSwitchedWithTheDisplay() {
        val before = app.settings.current.value.display
        try {
            app.settings.change { it.display = it.display.copy(lockScreenCaptions = true) }
            compose.onNodeWithText("Settings").performClick()
            val row = compose.onNode(hasText("Captions on the lock screen too") and isToggleable())
            row.performScrollTo().assertIsOn().performClick()
            compose.waitUntil(5_000) { !app.settings.current.value.display.lockScreenCaptions }
            row.assertIsOff().performClick()
            compose.waitUntil(5_000) { app.settings.current.value.display.lockScreenCaptions }
        } finally {
            app.settings.change { it.display = before }
        }
    }

    @Test
    fun theBuzzWhenSomeoneStartsTalkingAfterSilenceIsSwitchedWithTheAlerts() {
        val before = app.settings.current.value.hapticOnSpeechResume
        try {
            app.settings.change { it.hapticOnSpeechResume = true }
            compose.onNodeWithText("Settings").performClick()
            val row = compose.onNode(hasText("Vibrate when someone starts talking after silence") and isToggleable())
            row.performScrollTo().assertIsOn().performClick()
            compose.waitUntil(5_000) { !app.settings.current.value.hapticOnSpeechResume }
            row.assertIsOff().performClick()
            compose.waitUntil(5_000) { app.settings.current.value.hapticOnSpeechResume }
        } finally {
            app.settings.change { it.hapticOnSpeechResume = before }
        }
    }

    @Test
    fun quietHoursAreSetOnlyWithAlertsWhileTheScreenIsOffAndEqualHoursAreCalledTheWholeDay() {
        app.settings.change {
            it.notifyWhenInBackground = true
            it.quietHours = QuietHours(isEnabled = false, startHour = 22, endHour = 7)
        }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Starts").assertDoesNotExist()
        compose.onNode(hasText("Quiet hours") and isToggleable()).performScrollTo().assertIsOff().performClick()
        compose.waitUntil(5_000) { app.settings.current.value.quietHours.isEnabled }
        hour("Starts", "22:00").performScrollTo()
        hour("Ends", "07:00").assertExists()
        compose.onNodeWithText("Urgent sounds like a siren still alert.").assertExists()

        val laterStart = compose.onNode(hasContentDescription("+ Start: one hour later"))
        laterStart.performScrollTo().performClick()
        compose.waitUntil(5_000) { app.settings.current.value.quietHours.startHour == 23 }
        hour("Starts", "23:00").assertExists()
        laterStart.assertIsNotEnabled()
        compose.onNode(hasContentDescription("− End: one hour earlier")).performScrollTo().performClick()
        compose.waitUntil(5_000) { app.settings.current.value.quietHours.endHour == 6 }
        assertEquals(23, app.settings.current.value.quietHours.startHour)

        hour("Ends", "06:00").performSemanticsAction(SemanticsActions.SetProgress) { it(23f) }
        compose.waitUntil(5_000) { app.settings.current.value.quietHours.endHour == 23 }
        val allDayExplanation = "Starting and ending at the same hour, quiet hours last all day. Urgent sounds like a siren still alert."
        compose.onNodeWithText(allDayExplanation).performScrollTo()
        val expected = QuietHours(isEnabled = true, startHour = 23, endHour = 23)
        assertEquals(expected, app.settings.current.value.quietHours)
        compose.waitUntil(5_000) {
            SettingsStore(File(app.filesDir, "ozen-settings.json")).load().quietHours == expected
        }

        compose.onNodeWithText("Close").performClick()
        compose.activityRule.scenario.recreate()
        compose.onNodeWithText("Settings").performClick()
        compose.onNode(hasText("Quiet hours") and isToggleable()).performScrollTo().assertIsOn()
        hour("Starts", "23:00").performScrollTo().assertExists()
        hour("Ends", "23:00").performScrollTo().assertExists()
        compose.onNodeWithText(allDayExplanation).performScrollTo().assertIsDisplayed()

        compose.onNode(hasText("Alert on phone when the screen is off") and isToggleable()).performScrollTo().performClick()
        compose.waitUntil(5_000) { !app.settings.current.value.notifyWhenInBackground }
        compose.onNodeWithText("Quiet hours").assertDoesNotExist()
    }

    @Test
    fun allDayQuietHoursExplanationFollowsTheAppLanguage() {
        val languageBefore = app.settings.current.value.appLanguage
        try {
            app.settings.change {
                it.appLanguage = AppLanguage.English
                it.notifyWhenInBackground = true
                it.quietHours = QuietHours(isEnabled = true, startHour = 22, endHour = 7)
            }
            compose.activityRule.scenario.recreate()
            compose.onNodeWithText("Settings").performClick()
            hour("Ends", "07:00").performScrollTo()
                .performSemanticsAction(SemanticsActions.SetProgress) { it(22f) }
            val expected = QuietHours(isEnabled = true, startHour = 22, endHour = 22)
            compose.waitUntil(5_000) { app.settings.current.value.quietHours == expected }

            compose.onNodeWithContentDescription("App language, English").performScrollTo().performClick()
            compose.onNode(hasText("עברית") and hasAnyAncestor(isPopup())).performClick()
            compose.waitUntil(5_000) { app.settings.current.value.appLanguage == AppLanguage.Hebrew }

            hour("מתחילות", "22:00").performScrollTo().assertExists()
            hour("מסתיימות", "22:00").performScrollTo().assertExists()
            compose.onNodeWithText("נמשכות כל היום", substring = true).performScrollTo().assertIsDisplayed()
            compose.onNodeWithText("סגירה").performScrollTo().performClick()
            assertEquals(expected, app.settings.current.value.quietHours)
        } finally {
            app.settings.change { it.appLanguage = languageBefore }
        }
    }

    @Test
    fun restoringBackgroundAlertsRestoresTheSavedQuietHoursSchedule() {
        assertRestoringBackgroundAlertsRestoresQuietHours()
    }

    @Test
    fun quietHoursScheduleSurvivesActivityRecreationWithBackgroundAlertsOff() {
        assertRestoringBackgroundAlertsRestoresQuietHours(recreateWithAlertsOff = true)
    }

    @Test
    fun hebrewQuietHoursReturnsAfterRestoringBackgroundAlertsAtDoubleTextSize() {
        assertHebrewQuietHoursReturnsAfterRestoringBackgroundAlerts()
    }

    @Test
    fun hebrewQuietHoursStaysHiddenAfterRecreatingWithAlertsOffAtDoubleTextSize() {
        assertHebrewQuietHoursReturnsAfterRestoringBackgroundAlerts(recreateWithAlertsOff = true)
    }

    @Test
    fun hebrewQuietHoursReturnsAfterWideningWithBackgroundAlertsOff() {
        assertHebrewQuietHoursReturnsAfterRestoringBackgroundAlerts(widenWithAlertsOff = true)
    }

    private fun assertHebrewQuietHoursReturnsAfterRestoringBackgroundAlerts(recreateWithAlertsOff: Boolean = false, widenWithAlertsOff: Boolean = false) {
        val languageBefore = app.settings.current.value.appLanguage
        try {
            assertTrue(app.settings.changeAndSave { it.appLanguage = AppLanguage.Hebrew })
            compose.activityRule.scenario.recreate()
            withLargeTextWindow { resizeTo ->
                resizeTo(360)
                assertRestoringBackgroundAlertsRestoresQuietHours(
                    recreateWithAlertsOff = recreateWithAlertsOff,
                    hebrew = true,
                    whileAlertsOff = if (widenWithAlertsOff) ({ resizeTo(600) }) else null,
                )
                compose.onNodeWithText("סגירה").performScrollTo().assertIsDisplayed().performClick()
            }
        } finally {
            assertTrue(app.settings.changeAndSave { it.appLanguage = languageBefore })
        }
    }

    @Test
    fun restoringBackgroundAlertsAfterRecreationRestoresTheAllDayQuietHoursExplanation() {
        assertRestoringBackgroundAlertsRestoresQuietHours(recreateWithAlertsOff = true, endHour = 22)
        compose.onNodeWithText("quiet hours last all day", substring = true)
            .performScrollTo().assertIsDisplayed()
    }

    @Test
    fun changingAppLanguageWithBackgroundAlertsOffPreservesQuietHours() {
        assertLanguageChangeWithBackgroundAlertsOffPreservesQuietHours()
    }

    @Test
    fun changingAppLanguageWithBackgroundAlertsOffPreservesEditedQuietHours() {
        assertLanguageChangeWithBackgroundAlertsOffPreservesQuietHours(editSchedule = true)
    }

    private fun assertLanguageChangeWithBackgroundAlertsOffPreservesQuietHours(editSchedule: Boolean = false) {
        val languageBefore = app.settings.current.value.appLanguage
        val initial = QuietHours(isEnabled = true, startHour = 22, endHour = 7)
        val expected = QuietHours(isEnabled = true, startHour = if (editSchedule) 23 else 22, endHour = 7)
        try {
            if (Build.VERSION.SDK_INT >= 33) {
                InstrumentationRegistry.getInstrumentation().uiAutomation
                    .grantRuntimePermission(app.packageName, Manifest.permission.POST_NOTIFICATIONS)
            }
            assertTrue(app.settings.changeAndSave {
                it.appLanguage = AppLanguage.English
                it.notifyWhenInBackground = true
                it.quietHours = initial
            })
            compose.activityRule.scenario.recreate()
            compose.onNodeWithText("Settings").performClick()
            if (editSchedule) {
                hour("Starts", "22:00").performScrollTo()
                    .performSemanticsAction(SemanticsActions.SetProgress) { it(23f) }
                compose.waitUntil(5_000) { app.settings.current.value.quietHours == expected }
            }
            compose.onNode(hasText("Alert on phone when the screen is off") and isToggleable())
                .performScrollTo().assertIsOn().performClick()
            compose.waitUntil(5_000) { !app.settings.current.value.notifyWhenInBackground }
            compose.onNodeWithText("Quiet hours").assertDoesNotExist()

            compose.onNodeWithContentDescription("App language, English").performScrollTo().performClick()
            compose.onNode(hasText("עברית") and hasAnyAncestor(isPopup())).performClick()
            compose.waitUntil(5_000) { app.settings.current.value.appLanguage == AppLanguage.Hebrew }

            if (editSchedule) {
                compose.onNodeWithText("סגירה").performScrollTo().assertIsDisplayed().performClick()
                compose.onNodeWithText("הגדרות").assertIsDisplayed().performClick()
            }
            val alerts = compose.onNode(hasText("התראה בטלפון כשהמסך כבוי") and isToggleable())
            alerts.performScrollTo().assertIsOff()
            compose.onNodeWithText("שעות שקט").assertDoesNotExist()
            alerts.performClick()
            compose.waitUntil(5_000) { app.settings.current.value.notifyWhenInBackground }
            compose.onNode(hasText("שעות שקט") and isToggleable()).performScrollTo().assertIsOn()
            hour("מתחילות", if (editSchedule) "23:00" else "22:00").performScrollTo().assertExists()
            hour("מסתיימות", "07:00").performScrollTo().assertExists()
            assertEquals(expected, app.settings.current.value.quietHours)
            compose.onNodeWithText("סגירה").performScrollTo().assertIsDisplayed().performClick()
        } finally {
            assertTrue(app.settings.changeAndSave { it.appLanguage = languageBefore })
        }
    }

    private fun assertRestoringBackgroundAlertsRestoresQuietHours(
        recreateWithAlertsOff: Boolean = false,
        hebrew: Boolean = false,
        endHour: Int = 7,
        whileAlertsOff: (() -> Unit)? = null,
    ) {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        if (Build.VERSION.SDK_INT >= 33) {
            instrumentation.uiAutomation.grantRuntimePermission(app.packageName, Manifest.permission.POST_NOTIFICATIONS)
        }
        val expected = QuietHours(isEnabled = true, startHour = 22, endHour = endHour)
        assertTrue(app.settings.changeAndSave {
            it.notifyWhenInBackground = true
            it.quietHours = expected
        })
        compose.onNodeWithText(if (hebrew) "הגדרות" else "Settings").performClick()

        val alerts = compose.onNode(hasText(if (hebrew) "התראה בטלפון כשהמסך כבוי" else "Alert on phone when the screen is off") and isToggleable())
        val quietHoursLabel = if (hebrew) "שעות שקט" else "Quiet hours"
        if (whileAlertsOff != null) {
            hour("מתחילות", "22:00").performScrollTo().assertIsDisplayed()
            hour("מסתיימות", "07:00").performScrollTo().assertIsDisplayed()
        }
        alerts.performScrollTo().assertIsOn().performClick()
        compose.waitUntil(5_000) { !app.settings.current.value.notifyWhenInBackground }
        compose.onNodeWithText(quietHoursLabel).assertDoesNotExist()
        assertTrue(app.settings.waitForWrites())
        val saved = SettingsStore(File(app.filesDir, "ozen-settings.json")).load()
        assertFalse(saved.notifyWhenInBackground)
        assertEquals(expected, saved.quietHours)

        if (recreateWithAlertsOff) {
            compose.onNodeWithText(if (hebrew) "סגירה" else "Close").performScrollTo().assertIsDisplayed().performClick()
            compose.activityRule.scenario.recreate()
            compose.onNodeWithText(if (hebrew) "הגדרות" else "Settings").performClick()
            alerts.performScrollTo().assertIsOff()
            compose.onNodeWithText(quietHoursLabel).assertDoesNotExist()
        }

        whileAlertsOff?.invoke()
        compose.onNodeWithText(quietHoursLabel).assertDoesNotExist()
        alerts.performScrollTo().assertIsOff().performClick()
        compose.waitUntil(5_000) { app.settings.current.value.notifyWhenInBackground }
        compose.onNode(hasText(quietHoursLabel) and isToggleable()).performScrollTo().assertIsOn()
        hour(if (hebrew) "מתחילות" else "Starts", "22:00").performScrollTo().assertExists()
        hour(if (hebrew) "מסתיימות" else "Ends", if (endHour == 22) "22:00" else "07:00").performScrollTo().assertExists()
    }

    @Test
    fun hebrewAllDayQuietHoursControlsAreReachableAtDoubleTextSize() {
        assertHebrewQuietHoursControlsAtDoubleTextSize()
    }

    @Test
    fun hebrewQuietHoursStartChangesIndependentlyAtDoubleTextSize() {
        assertHebrewQuietHoursControlsAtDoubleTextSize(adjustStart = true)
    }

    @Test
    fun hebrewQuietHoursControlsStayReachableWhenSettingsWidens() {
        assertHebrewQuietHoursControlsAtDoubleTextSize(widenWindow = true)
    }

    @Test
    fun editedHebrewQuietHoursScheduleSurvivesNarrowingSettings() {
        assertHebrewQuietHoursControlsAtDoubleTextSize(adjustStart = true, narrowAfterAdjustment = true)
    }

    @Test
    fun editedHebrewQuietHoursScheduleSurvivesBackAtDoubleTextSize() {
        assertHebrewQuietHoursControlsAtDoubleTextSize(adjustStart = true, leaveWithBack = true)
    }

    private fun assertHebrewQuietHoursControlsAtDoubleTextSize(
        adjustStart: Boolean = false,
        widenWindow: Boolean = false,
        narrowAfterAdjustment: Boolean = false,
        leaveWithBack: Boolean = false,
    ) {
        val languageBefore = app.settings.current.value.appLanguage
        try {
            assertTrue(app.settings.changeAndSave {
                it.appLanguage = AppLanguage.Hebrew
                it.notifyWhenInBackground = true
                it.quietHours = QuietHours(isEnabled = true, startHour = 22, endHour = 22)
            })
            compose.activityRule.scenario.recreate()
            withLargeTextWindow { resizeTo ->
                if (!narrowAfterAdjustment) resizeTo(360)
                compose.onNodeWithText("הגדרות").performClick()
                hour("מתחילות", "22:00").performScrollTo().assertIsDisplayed()
                hour("מסתיימות", "22:00").performScrollTo().assertIsDisplayed()
                val allDayExplanation = compose.onNodeWithText("נמשכות כל היום", substring = true)
                allDayExplanation.performScrollTo().assertIsDisplayed()
                if (widenWindow) {
                    resizeTo(600)
                    hour("מתחילות", "22:00").performScrollTo().assertIsDisplayed()
                    hour("מסתיימות", "22:00").performScrollTo().assertIsDisplayed()
                    allDayExplanation.performScrollTo().assertIsDisplayed()
                }
                if (adjustStart) {
                    compose.onNodeWithContentDescription("+ התחלה: שעה מאוחרת יותר").performScrollTo().performClick()
                    compose.waitUntil(5_000) { app.settings.current.value.quietHours.startHour == 23 }
                    if (narrowAfterAdjustment) resizeTo(360)
                    if (leaveWithBack) {
                        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
                        ParcelFileDescriptor.AutoCloseInputStream(automation.executeShellCommand("input keyevent KEYCODE_BACK"))
                            .use { it.readBytes() }
                        compose.onNodeWithText("סגירה").assertDoesNotExist()
                        assertTrue(app.settings.waitForWrites())
                        val saved = SettingsStore(File(app.filesDir, "ozen-settings.json")).load()
                        assertEquals(QuietHours(isEnabled = true, startHour = 23, endHour = 22), saved.quietHours)
                        compose.onNodeWithText("הגדרות").assertIsDisplayed().performClick()
                    }
                    hour("מתחילות", "23:00").performScrollTo().assertIsDisplayed()
                    hour("מסתיימות", "22:00").performScrollTo().assertIsDisplayed()
                    compose.onNodeWithText("על צלילים דחופים", substring = true).performScrollTo().assertIsDisplayed()
                }
                compose.onNodeWithText("סגירה").performScrollTo().assertIsDisplayed().performClick()
            }
        } finally {
            assertTrue(app.settings.changeAndSave { it.appLanguage = languageBefore })
        }
    }

    @Test
    fun hebrewQuietHoursEndDecrementStopsAtMidnightAtDoubleTextSize() {
        assertHebrewQuietHoursEndStopsAtMidnight()
    }

    @Test
    fun hebrewQuietHoursMidnightEndStaysSavedAfterReopeningSettings() {
        assertHebrewQuietHoursEndStopsAtMidnight(reopen = true)
    }

    @Test
    fun hebrewQuietHoursEndDecrementStaysDisabledAtMidnightAfterWidening() {
        assertHebrewQuietHoursEndStopsAtMidnight(widen = true)
    }

    private fun assertHebrewQuietHoursEndStopsAtMidnight(reopen: Boolean = false, widen: Boolean = false) {
        val languageBefore = app.settings.current.value.appLanguage
        try {
            assertTrue(app.settings.changeAndSave {
                it.appLanguage = AppLanguage.Hebrew
                it.notifyWhenInBackground = true
                it.quietHours = QuietHours(isEnabled = true, startHour = 22, endHour = 1)
            })
            compose.activityRule.scenario.recreate()
            withLargeTextWindow { resizeTo ->
                resizeTo(360)
                compose.onNodeWithText("הגדרות").performClick()
                hour("מסתיימות", "01:00").performScrollTo().assertIsDisplayed()
                val earlierEnd = compose.onNodeWithContentDescription("− סיום: שעה מוקדמת יותר")
                earlierEnd.performScrollTo().assertIsDisplayed().performClick()
                compose.waitUntil(5_000) { app.settings.current.value.quietHours.endHour == 0 }
                hour("מסתיימות", "00:00").performScrollTo().assertIsDisplayed()
                earlierEnd.performScrollTo().assertIsNotEnabled()
                hour("מתחילות", "22:00").performScrollTo().assertIsDisplayed()
                if (widen) {
                    resizeTo(600)
                    hour("מסתיימות", "00:00").performScrollTo().assertIsDisplayed()
                    earlierEnd.performScrollTo().assertIsDisplayed().assertIsNotEnabled()
                    hour("מתחילות", "22:00").performScrollTo().assertIsDisplayed()
                }
                val close = compose.onNodeWithText("סגירה")
                close.performScrollTo().assertIsDisplayed().performClick()
                if (reopen) {
                    assertTrue(app.settings.waitForWrites())
                    val saved = SettingsStore(File(app.filesDir, "ozen-settings.json")).load()
                    assertEquals(QuietHours(isEnabled = true, startHour = 22, endHour = 0), saved.quietHours)
                    compose.onNodeWithText("הגדרות").assertIsDisplayed().performClick()
                    hour("מתחילות", "22:00").performScrollTo().assertIsDisplayed()
                    hour("מסתיימות", "00:00").performScrollTo().assertIsDisplayed()
                    close.performScrollTo().assertIsDisplayed().performClick()
                }
            }
        } finally {
            assertTrue(app.settings.changeAndSave { it.appLanguage = languageBefore })
        }
    }

    @Test
    fun quietHoursEditSurvivesLeavingSettingsWithSystemBack() {
        assertTrue(app.settings.changeAndSave {
            it.notifyWhenInBackground = true
            it.quietHours = QuietHours(isEnabled = true, startHour = 22, endHour = 7)
        })
        val settings = compose.onNodeWithText("Settings")
        settings.performClick()
        compose.onNodeWithContentDescription("+ Start: one hour later").performScrollTo().performClick()
        val expected = QuietHours(isEnabled = true, startHour = 23, endHour = 7)
        compose.waitUntil(5_000) { app.settings.current.value.quietHours == expected }

        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        ParcelFileDescriptor.AutoCloseInputStream(automation.executeShellCommand("input keyevent KEYCODE_BACK"))
            .use { it.readBytes() }
        compose.onNodeWithText("Close").assertDoesNotExist()
        assertTrue(app.settings.waitForWrites())
        assertEquals(expected, SettingsStore(File(app.filesDir, "ozen-settings.json")).load().quietHours)
        settings.assertIsDisplayed().performClick()
        hour("Starts", "23:00").performScrollTo().assertIsDisplayed()
        hour("Ends", "07:00").performScrollTo().assertIsDisplayed()
    }

    @Test
    fun hebrewAllDayQuietHoursExplanationReturnsWhenTheHoursMatchAgain() {
        val languageBefore = app.settings.current.value.appLanguage
        try {
            assertTrue(app.settings.changeAndSave {
                it.appLanguage = AppLanguage.Hebrew
                it.notifyWhenInBackground = true
                it.quietHours = QuietHours(isEnabled = true, startHour = 22, endHour = 22)
            })
            compose.activityRule.scenario.recreate()
            compose.onNodeWithText("הגדרות").performClick()

            val allDay = compose.onNodeWithText("נמשכות כל היום", substring = true)
            allDay.performScrollTo().assertIsDisplayed()
            compose.onNodeWithContentDescription("+ התחלה: שעה מאוחרת יותר").performScrollTo().performClick()
            compose.waitUntil(5_000) { app.settings.current.value.quietHours.startHour == 23 }
            compose.onNodeWithText("על צלילים דחופים", substring = true).performScrollTo().assertIsDisplayed()
            allDay.assertDoesNotExist()

            compose.onNodeWithContentDescription("− התחלה: שעה מוקדמת יותר").performScrollTo().performClick()
            compose.waitUntil(5_000) { app.settings.current.value.quietHours.startHour == 22 }
            hour("מתחילות", "22:00").performScrollTo().assertIsDisplayed()
            hour("מסתיימות", "22:00").performScrollTo().assertIsDisplayed()
            allDay.performScrollTo().assertIsDisplayed()
        } finally {
            assertTrue(app.settings.changeAndSave { it.appLanguage = languageBefore })
        }
    }

    @Test
    fun importantWordsHeardLatelyAreListedNewestFirstWithTheirTimes() {
        val grandma = KeywordAlert(phrase = "סבתא")
        app.settings.change { it.keywordAlerts = listOf(grandma) }
        val at = 1_800_000_000.0
        val hits = listOf(
            KeywordHit(segmentID = UUID.randomUUID(), match = KeywordMatch(grandma.id, "סבתא", "סבתא", 0), timestamp = at),
            KeywordHit(segmentID = UUID.randomUUID(), match = KeywordMatch(UUID.randomUUID(), "Shira", "Shira", 0), timestamp = at + 60),
        )
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Important words").performScrollTo().performClick()
        compose.onNodeWithText("Recently heard").assertDoesNotExist()
        compose.runOnUiThread {
            CaptionState.show(PipelinePhase.Listening, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = emptyList(), recentlyHeard = hits)
        }
        compose.onNodeWithText("Recently heard").performScrollTo()
        val older = compose.onNode(hasText("Grandma") and hasText(clockTime(at))).performScrollTo()
        val newer = compose.onNode(hasText("Shira") and hasText(clockTime(at + 60))).performScrollTo()
        assertTrue(newer.getUnclippedBoundsInRoot().top < older.getUnclippedBoundsInRoot().top)
    }

    @Test
    fun importantWordsHeardLatelySayWhoSaidThemWhileSpeakerNamesAreShown() {
        val grandma = KeywordAlert(phrase = "סבתא")
        app.settings.change {
            it.keywordAlerts = listOf(grandma)
            it.display = it.display.copy(showSpeakerNames = true)
        }
        val at = 1_800_000_000.0
        val line = TranscriptSegment(id = UUID.randomUUID(), text = "Grandma is here", isCommitted = true, speakerClusterID = 7, startTimestamp = at, lastUpdateTimestamp = at)
        val hit = KeywordHit(segmentID = line.id, match = KeywordMatch(grandma.id, "סבתא", "סבתא", 0), timestamp = at)
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Important words").performScrollTo().performClick()
        compose.runOnUiThread {
            CaptionState.show(PipelinePhase.Listening, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = listOf(line), recentlyHeard = listOf(hit), speakerName = { "Dana" })
        }
        compose.onNode(hasText("Grandma") and hasText("Dana") and hasText(clockTime(at))).performScrollTo()

        app.settings.change { it.display = it.display.copy(showSpeakerNames = false) }
        compose.waitUntil(5_000) { compose.onAllNodes(hasText("Grandma") and hasText("Dana")).fetchSemanticsNodes().isEmpty() }
        compose.onNode(hasText("Grandma") and hasText(clockTime(at))).assertExists()
    }

    @Test
    fun aTestNotificationAskedForInSettingsArrivesTenSecondsLater() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        if (Build.VERSION.SDK_INT >= 33) instrumentation.uiAutomation.grantRuntimePermission(app.packageName, Manifest.permission.POST_NOTIFICATIONS)
        val manager = app.getSystemService(NotificationManager::class.java)
        val tests = { manager.activeNotifications.filter { it.tag == "test-alert" } }
        manager.cancel("test-alert", 0)
        app.settings.change { it.notifyWhenInBackground = true }
        try {
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText(BLOCKED).assertDoesNotExist()
            compose.onNodeWithText("Test that an alert arrives when the phone is locked").performScrollTo().performClick()
            compose.onNodeWithText("Sent. Lock the phone, and it will arrive within 10 seconds").assertExists()
            Thread.sleep(8_000)
            assertTrue(tests().isEmpty())
            val until = System.currentTimeMillis() + 6_000
            while (tests().isEmpty() && System.currentTimeMillis() < until) Thread.sleep(100)
            val posted = tests().single().notification
            assertEquals("Test: doorbell", posted.extras.getString(Notification.EXTRA_TITLE))
            assertEquals(AlertNotifier.CHANNEL_ID, posted.channelId)

            compose.onNode(hasText("Alert on phone when the screen is off") and isToggleable()).performScrollTo().performClick()
            compose.waitUntil(5_000) { !app.settings.current.value.notifyWhenInBackground }
            compose.onNodeWithText("Sent. Lock the phone, and it will arrive within 10 seconds").assertDoesNotExist()
        } finally {
            manager.cancel("test-alert", 0)
        }
    }

    // It said "All set" right under the warning that no alert will arrive.
    @Test
    fun theNightRowCountsOzensNotificationsTurnedOffAsOneMoreToCheck() {
        val allowedBefore = AlertNotifier.allowed
        app.settings.change { it.notifyWhenInBackground = true }
        val others = NightAlerts.openItems(
            NightAlerts.batteryExempt(app),
            AlertNotifier.alarmsOverrideDoNotDisturb(app),
            app.settings.current.value.soundAlerts.isEnabled,
        )
        AlertNotifier.allowed = { false }
        try {
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Alerts through the night").performScrollTo()
            compose.onNodeWithText(NightAlerts.summary(others + 1)).assertExists()
            compose.onNodeWithText("All set").assertDoesNotExist()
        } finally {
            AlertNotifier.allowed = allowedBefore
        }
    }

    @Test
    fun notificationsTurnedOffInThePhoneAreSaidLeadToItsSettingsAndAreCheckedAgainOnReturn() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val shell = { command: String ->
            ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).bufferedReader().use { it.readText() }
        }
        val focused = { shell("dumpsys window").lineSequence().firstOrNull { "mCurrentFocus" in it }.orEmpty() }
        val allowedBefore = AlertNotifier.allowed
        val lockScreenBefore = ListeningService.shown
        app.settings.change { it.notifyWhenInBackground = true }
        AlertNotifier.allowed = { false }
        ListeningService.shown = { true }
        try {
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText(BLOCKED).performScrollTo()
            compose.onNodeWithText("Test that an alert arrives when the phone is locked").assertDoesNotExist()
            compose.onNodeWithText("Open the phone’s settings").performScrollTo().performClick()
            val until = System.currentTimeMillis() + 10_000
            while ("AppNotificationSettingsActivity" !in focused() && System.currentTimeMillis() < until) Thread.sleep(200)
            assertTrue(focused(), "AppNotificationSettingsActivity" in focused())

            AlertNotifier.allowed = { true }
            shell("input keyevent KEYCODE_BACK")
            val back = System.currentTimeMillis() + 10_000
            while (app.packageName !in focused() && System.currentTimeMillis() < back) Thread.sleep(200)
            compose.waitUntil(5_000) { compose.onAllNodesWithText(BLOCKED).fetchSemanticsNodes().isEmpty() }
            compose.onNodeWithText("Test that an alert arrives when the phone is locked").performScrollTo()
        } finally {
            AlertNotifier.allowed = allowedBefore
            ListeningService.shown = lockScreenBefore
        }
    }

    @Test
    fun lockScreenCaptionsSayWhenOzensNotificationsAreOffLeadToTheirSettingsAndAreCheckedAgainOnReturn() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val shell = { command: String ->
            ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).bufferedReader().use { it.readText() }
        }
        val focused = { shell("dumpsys window").lineSequence().firstOrNull { "mCurrentFocus" in it }.orEmpty() }
        val allowedBefore = AlertNotifier.allowed
        val shownBefore = ListeningService.shown
        val lockScreenBefore = app.settings.current.value.display.lockScreenCaptions
        app.settings.change { it.display = it.display.copy(lockScreenCaptions = true) }
        AlertNotifier.allowed = { true }
        ListeningService.shown = { false }
        try {
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText(LOCK_SCREEN_BLOCKED).performScrollTo()
            compose.onNodeWithText("Captions on the lock screen too").performScrollTo().performClick()
            compose.waitUntil(5_000) { compose.onAllNodesWithText(LOCK_SCREEN_BLOCKED).fetchSemanticsNodes().isEmpty() }
            compose.onNodeWithText("Captions on the lock screen too").performClick()
            compose.onNodeWithText(LOCK_SCREEN_BLOCKED).performScrollTo()
            compose.onNodeWithText("Open the phone’s settings").performScrollTo().performClick()
            val until = System.currentTimeMillis() + 10_000
            while ("AppNotificationSettingsActivity" !in focused() && System.currentTimeMillis() < until) Thread.sleep(200)
            assertTrue(focused(), "AppNotificationSettingsActivity" in focused())

            ListeningService.shown = { true }
            shell("input keyevent KEYCODE_BACK")
            val back = System.currentTimeMillis() + 10_000
            while (app.packageName !in focused() && System.currentTimeMillis() < back) Thread.sleep(200)
            compose.waitUntil(5_000) { compose.onAllNodesWithText(LOCK_SCREEN_BLOCKED).fetchSemanticsNodes().isEmpty() }
        } finally {
            AlertNotifier.allowed = allowedBefore
            ListeningService.shown = shownBefore
            app.settings.change { it.display = it.display.copy(lockScreenCaptions = lockScreenBefore) }
        }
    }

    @Test
    fun aFullWordListSaysSoAndTakesNoMore() {
        val full = (1..200).map { "Name number $it" }
        app.settings.change { it.vocabulary = full }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Names and special words").performScrollTo().performClick()
        compose.onNodeWithText("200 / 200").assertExists()
        compose.onNode(hasSetTextAction() and hasImeAction(ImeAction.Done)).performTextInput("One more")
        compose.onNodeWithText("The list is full. Delete a word to add another.").assertExists()
        compose.onNodeWithText("Add").assertIsNotEnabled()
        compose.onNode(hasSetTextAction() and hasImeAction(ImeAction.Done)).performImeAction()
        compose.waitForIdle()
        assertEquals(full, app.settings.current.value.vocabulary)
    }

    @Test
    fun theSpeechRateIsKeptAndTheSampleIsSaidThatFast() {
        assertTrue("no voice on the phone", within(15_000) { app.captions.canAskToRepeat() })
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Say something (type to speak)").performScrollTo()
        compose.onNodeWithText("Captions pause while the phone is speaking, and resume on their own.").performScrollTo()
        val rate = compose.onNodeWithContentDescription("Speech rate")
        val range = rate.performScrollTo().fetchSemanticsNode().config[SemanticsProperties.ProgressBarRangeInfo]
        assertEquals(0.2f..0.7f, range.range)
        assertEquals(9, range.steps)

        rate.performSemanticsAction(SemanticsActions.SetProgress) { it(0.7f) }
        compose.waitUntil(5_000) { abs(app.settings.current.value.speechRate - 0.7f) < 0.001f }
        rate.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "Fast, 0.70"))
        val fast = sampleMillis()
        rate.performSemanticsAction(SemanticsActions.SetProgress) { it(0.2f) }
        compose.waitUntil(5_000) { abs(app.settings.current.value.speechRate - 0.2f) < 0.001f }
        rate.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "Slow, 0.20"))
        val slow = sampleMillis()
        assertTrue("the sample took $slow ms slow and $fast ms fast", slow > fast * 1.8)
    }

    @Test
    fun theHomeComputerSectionOpensTheSetupGuideWithTheDownloadLinkToSend() {
        val started = CopyOnWriteArrayList<Intent>()
        val sheet = object : Instrumentation.ActivityMonitor() {
            override fun onStartActivity(intent: Intent): Instrumentation.ActivityResult {
                started += intent
                return Instrumentation.ActivityResult(Activity.RESULT_CANCELED, null)
            }
        }
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        app.settings.change { it.engine = TranscriptionEngineKind.HomeServer }
        instrumentation.addMonitor(sheet)
        try {
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("How to set up the home computer").performScrollTo().performClick()
            compose.onNodeWithText("Setting up the home computer").assertExists()
            val steps = listOf("1. A suitable computer", "2. Download the setup file on the computer", "3. Double-click it and answer its questions", "4. Type in the address and code it shows")
            for (step in steps) compose.onNodeWithText(step).performScrollTo().assertExists()
            compose.onNodeWithText("Under it are the computer’s address and a pairing code", substring = true).performScrollTo().assertExists()
            compose.onNodeWithText("iPhone", substring = true).assertDoesNotExist()
            compose.onNodeWithText(HomeServer.setupDownload.toString()).performScrollTo().assertExists()
            compose.onNodeWithText("A computer that has gone to sleep doesn’t answer", substring = true).performScrollTo().assertExists()

            compose.onNodeWithText("Send the download link").performScrollTo().performClick()
            compose.waitUntil(5_000) { started.isNotEmpty() }
            @Suppress("DEPRECATION")
            val send = started.single().getParcelableExtra<Intent>(Intent.EXTRA_INTENT)!!
            assertEquals(Intent.ACTION_SEND, send.action)
            assertEquals(HomeServer.setupDownload.toString(), send.getStringExtra(Intent.EXTRA_TEXT))

            compose.onNodeWithText("Back").performClick()
            compose.onNodeWithText("How to set up the home computer").assertExists()
        } finally {
            instrumentation.removeMonitor(sheet)
        }
    }

    // As on the iPhone, the guide says what captions do while the computer is
    // off, and every language now has a backup to download: Hebrew too, since
    // Ozen's Hebrew model was published for Android.
    @Test
    fun theSetupGuideSaysWhatCaptionsDoWhileTheComputerIsOffAndMentionsTheBackupInHebrewToo() {
        val languageBefore = app.settings.current.value.spokenLanguage
        app.settings.change {
            it.engine = TranscriptionEngineKind.HomeServer
            it.spokenLanguage = UILanguage.Hebrew
        }
        try {
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("How to set up the home computer").performScrollTo().performClick()
            compose.onNodeWithText("When the computer is off or out of reach, a phone that already has the backup downloaded keeps writing captions by itself, and goes back to the computer once it answers again. Without the backup, captions wait for the computer.").performScrollTo().assertExists()
            compose.onNodeWithText("Back").performClick()

            app.settings.change { it.spokenLanguage = UILanguage.German }
            compose.onNodeWithText("How to set up the home computer").performScrollTo().performClick()
            compose.onNodeWithText("When the computer is off or out of reach, a phone that already has the backup downloaded keeps writing captions by itself, and goes back to the computer once it answers again. Without the backup, captions wait for the computer.").performScrollTo().assertExists()
        } finally {
            app.settings.change { it.spokenLanguage = languageBefore }
        }
    }

    @Test
    fun diagnosticsShowWhatTheCaptionsAreDoingNewestEventFirstAndTheReportGoesOutWithoutThePairingCode() {
        val started = CopyOnWriteArrayList<Intent>()
        val sheet = object : Instrumentation.ActivityMonitor() {
            override fun onStartActivity(intent: Intent): Instrumentation.ActivityResult {
                started += intent
                return Instrumentation.ActivityResult(Activity.RESULT_CANCELED, null)
            }
        }
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        app.homeServerCode.save("code-for-the-report")
        app.settings.change { it.homeServerAddress = "192.168.1.20:8765" }
        compose.runOnUiThread {
            app.captions.pipeline.systemInterruptionChanged(true)
            app.captions.pipeline.systemInterruptionChanged(false)
        }
        val clipboard = app.getSystemService(ClipboardManager::class.java)
        compose.runOnUiThread { clipboard.clearPrimaryClip() }
        instrumentation.addMonitor(sheet)
        try {
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Diagnostics").performScrollTo().performClick()
            compose.onNodeWithText("Stage").assertExists()
            compose.onNodeWithText(DiagnosticsReport.stage(app.captions.pipeline.phase)).assertExists()
            val events = hasAnyAncestor(hasTestTag(DIAGNOSTICS_EVENTS))
            val givenBack = compose.onAllNodes(hasText("audio given back", substring = true) and events).fetchSemanticsNodes().minOf { it.positionInRoot.y }
            val taken = compose.onAllNodes(hasText("audio taken by a call or another app", substring = true) and events).fetchSemanticsNodes().minOf { it.positionInRoot.y }
            assertTrue("the newest event is not at the top", givenBack < taken)
            val calls = { compose.onAllNodes(hasText("audio taken by a call or another app", substring = true) and events).fetchSemanticsNodes().size }
            val before = calls()
            compose.runOnUiThread { app.captions.pipeline.systemInterruptionChanged(true) }
            compose.waitUntil(5_000) { calls() == before + 1 }
            compose.runOnUiThread { app.captions.pipeline.systemInterruptionChanged(false) }

            compose.onNodeWithText("Copy report").performScrollTo().performClick()
            compose.onNodeWithText("Copied").assertExists()
            var copied = ""
            copied = copiedText().toString()
            assertTrue(copied, copied.startsWith("Ozen diagnostics\nphase: "))
            assertTrue(copied, copied.contains("home server: 192.168.1.20:8765 code saved: true"))
            val eventsInReport = copied.substringBefore("journal, previous runs included")
            assertTrue("events not oldest first", eventsInReport.lastIndexOf("audio taken by a call or another app") < eventsInReport.lastIndexOf("audio given back"))
            assertFalse("the pairing code went into the report", copied.contains("code-for-the-report"))

            compose.onNodeWithText("Send report").performScrollTo().performClick()
            compose.waitUntil(5_000) { started.isNotEmpty() }
            assertEquals(Intent.ACTION_CHOOSER, started.single().action)
            @Suppress("DEPRECATION")
            val send = started.single().getParcelableExtra<Intent>(Intent.EXTRA_INTENT)!!
            assertEquals(Intent.ACTION_SEND, send.action)
            assertEquals("Ozen diagnostics report", send.getStringExtra(Intent.EXTRA_SUBJECT))
            val sent = send.getStringExtra(Intent.EXTRA_TEXT).orEmpty()
            assertTrue(sent, sent.startsWith("Ozen diagnostics\nphase: ") && sent.contains("audio given back"))
            assertFalse("the pairing code went into the report", sent.contains("code-for-the-report"))

            compose.onNodeWithText("Back").performScrollTo().performClick()
            compose.onNodeWithText("Stage").assertDoesNotExist()
            compose.onNodeWithText("Diagnostics").assertExists()
        } finally {
            instrumentation.removeMonitor(sheet)
        }
    }

    @Test
    fun soundsAtHomeSwitchEachSoundTheFloorAndAllOfThemAndLetHerFeelEachBuzz() {
        val buzzed = CopyOnWriteArrayList<AlertVibration>()
        val before = Buzz.play
        Buzz.play = { _, vibration, _ -> buzzed += vibration }
        app.settings.change { it.soundAlerts = SoundAlertPreferences.default }
        try {
            compose.onNodeWithText("Settings").performClick()
            compose.onNode(hasText("Sounds at home") and hasText("Home sounds and above")).performScrollTo().assertExists()
            compose.onNodeWithText("Sounds at home").performScrollTo().performClick()
            val below = { floor: String -> compose.onAllNodesWithText("You won’t be alerted to these sounds now, because “$floor” is chosen above.").fetchSemanticsNodes().size }
            assertEquals("groups said to be silenced by the default level", 1, below("Home sounds and above"))

            compose.onNodeWithText("Doorbell").performScrollTo().performClick()
            compose.waitUntil(5_000) { app.settings.current.value.soundAlerts.isMuted("door_bell") }
            compose.onNodeWithText("Doorbell").performClick()
            compose.waitUntil(5_000) { !app.settings.current.value.soundAlerts.isMuted("door_bell") }

            compose.onNodeWithText("Emergency: alarm, smoke detector").performScrollTo().performClick()
            compose.waitUntil(5_000) { buzzed.isNotEmpty() }
            assertEquals(listOf(AlertVibration.pattern(SoundEvent.Importance.Critical)), buzzed)

            compose.onNodeWithText("Emergency only").performScrollTo().performClick()
            compose.waitUntil(5_000) { app.settings.current.value.soundAlerts.minimumImportance == SoundEvent.Importance.Critical }
            compose.onNodeWithText("Doorbell").performScrollTo().assertIsNotEnabled()
            compose.onNodeWithText("Smoke detector").performScrollTo().assertIsEnabled()
            compose.waitUntil(5_000) { below("Emergency only") == 3 }
            assertEquals(0, below("Home sounds and above"))

            compose.onNodeWithText("Sound alerts").performScrollTo().performClick()
            compose.waitUntil(5_000) { !app.settings.current.value.soundAlerts.isEnabled }
            compose.onNodeWithText("Smoke detector").performScrollTo().assertIsNotEnabled()
            compose.waitUntil(5_000) { compose.onAllNodesWithText("Sound alerts are off, so you won’t be alerted to these sounds.").fetchSemanticsNodes().size == 4 }
            assertEquals(0, below("Emergency only"))
            compose.onNodeWithText("Back").performScrollTo().performClick()
            compose.onNode(hasText("Sounds at home") and hasText("Off")).performScrollTo().assertExists()
        } finally {
            Buzz.play = before
        }
    }

    @Test
    fun theReportGoesToTheHomeComputerOnlyWithItsAddressAndCodeSavedAndSaysWhetherItGotThere() {
        val sendHome = "Send the report to the home computer"
        val notThere = "The home computer didn’t get it. Try again"
        val shown = { text: String -> compose.onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Diagnostics").performScrollTo().performClick()
        compose.onNodeWithText("Copy report").performScrollTo().assertExists()
        compose.onNodeWithText(sendHome).assertDoesNotExist()
        compose.onNodeWithText("Back").performScrollTo().performClick()

        app.homeServerCode.save("code-for-the-report")
        app.settings.change { it.homeServerAddress = "127.0.0.1:9" }
        val realSender = app.captions.reportSender
        try {
            compose.onNodeWithText("Diagnostics").performScrollTo().performClick()
            compose.onNodeWithText(sendHome).performScrollTo().performClick()
            compose.waitUntil(15_000) { shown(notThere) }

            val sent = CopyOnWriteArrayList<String>()
            val saved = CompletableDeferred<Boolean>()
            app.captions.reportSender = { text ->
                sent += text
                saved.await()
            }
            compose.onNodeWithText(notThere).performScrollTo().performClick()
            compose.waitUntil(5_000) { sent.isNotEmpty() }
            compose.onNodeWithText(notThere).assertIsNotEnabled()
            saved.complete(true)
            compose.waitUntil(5_000) { shown("Saved on the home computer") }
            val report = sent.single()
            assertTrue(report, report.startsWith("Ozen diagnostics\nphase: ") && report.contains("home server: 127.0.0.1:9 code saved: true"))
            assertFalse("the pairing code went into the report", report.contains("code-for-the-report"))
        } finally {
            app.captions.reportSender = realSender
        }
    }

    @Test
    fun theJournalKeepsWhatHappenedOnDiskAndAMarkedProblemGoesIntoTheReportWithItsCaptionLinesDeletableApart() {
        val kept = SessionJournal(File(app.filesDir, CaptionSession.JOURNAL_FILE))
        val clock = { System.currentTimeMillis() / 1_000.0 }
        val since = { from: Double -> kept.entries().filter { it.at >= from - 0.01 }.map { it.text } }
        val processStarted = clock() - (SystemClock.elapsedRealtime() - Process.getStartElapsedRealtime()) / 1_000.0
        kept.removeEntries(ProblemSnapshot::isCaptionLine)
        val clipboard = app.getSystemService(ClipboardManager::class.java)
        compose.runOnUiThread { clipboard.clearPrimaryClip() }
        assertTrue(since(processStarted - 1).any { it.startsWith("APP STARTED: ") && it.contains(" Android ") && it.contains(" engine ") })

        val away = clock()
        compose.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
        compose.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
        assertTrue(within(5_000) { since(away).filter { it.startsWith("app ") } == listOf("app left the screen (phase not listening)", "app back on screen") })
        val call = clock()
        compose.runOnUiThread {
            app.captions.pipeline.systemInterruptionChanged(true)
            app.captions.pipeline.systemInterruptionChanged(false)
        }
        assertTrue(within(5_000) { since(call).let { it.indexOf("audio taken by a call or another app") in 0 until it.indexOf("audio given back") } })
        val backOnScreen = compose.runOnUiThread { app.captions.diagnostics().journal.last { it.endsWith(" app back on screen") } }

        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Diagnostics").performScrollTo().performClick()
        val journal = hasAnyAncestor(hasTestTag(DIAGNOSTICS_JOURNAL))
        compose.onNodeWithText("Journal, previous runs included").performScrollTo()
        compose.onNodeWithText("Delete the caption lines kept here").assertDoesNotExist()
        val marked = clock()
        compose.onNodeWithText("Mark a problem now").performScrollTo().performClick()
        compose.onNode(hasText("OK") and hasAnyAncestor(isDialog())).performClick()
        assertTrue(since(marked).any { it.startsWith("PROBLEM MARKED: engine ") })
        val problem = compose.runOnUiThread { app.captions.diagnostics().journal.last { it.contains(" PROBLEM MARKED: engine ") } }
        val problemAt = compose.onAllNodes(hasText(problem) and journal).fetchSemanticsNodes().minOf { it.positionInRoot.y }
        val backAt = compose.onAllNodes(hasText(backOnScreen) and journal).fetchSemanticsNodes().minOf { it.positionInRoot.y }
        assertTrue("the journal is not newest first", problemAt < backAt)

        val said = "  line (final, sure 0.91, 12:00:00): The pharmacy closes early on Friday"
        kept.append(said, clock())
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Delete the caption lines kept here").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Delete the caption lines kept here").performScrollTo().performClick()
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Delete the caption lines kept here").fetchSemanticsNodes().isEmpty() }
        assertFalse(kept.entries().any { it.text == said })
        assertTrue("deleting the caption lines took the rest with them", since(marked).any { it.startsWith("PROBLEM MARKED: engine ") })

        compose.onNodeWithText("Copy report").performScrollTo().performClick()
        val copied = copiedText().toString()
        val inReport = copied.substringAfter("journal, previous runs included (oldest first):\n", missingDelimiterValue = "")
        assertTrue(copied, inReport.indexOf(backOnScreen) in 0 until inReport.indexOf(problem))
    }

    @Test
    fun soundKeptWithMarkedProblemsIsListedNewestFirstSentOnTapAndDeletedByHoldingOrTheScreenReader() {
        val store = ProblemAudioStore(File(app.filesDir, CaptionSession.PROBLEM_AUDIO_FOLDER))
        store.deleteAll()
        val older = store.save(floatArrayOf(0.1f, 0.2f), 16_000, Instant.parse("2026-03-04T05:06:07Z"))!!
        val newer = store.save(floatArrayOf(0.3f), 16_000, Instant.parse("2026-03-05T05:06:07Z"))!!
        val olderTitle = DiagnosticsReport.clipLabel(older.name)
        val newerTitle = DiagnosticsReport.clipLabel(newer.name)
        val started = CopyOnWriteArrayList<Intent>()
        val sheet = object : Instrumentation.ActivityMonitor() {
            override fun onStartActivity(intent: Intent): Instrumentation.ActivityResult {
                started += intent
                return Instrumentation.ActivityResult(Activity.RESULT_CANCELED, null)
            }
        }
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        instrumentation.addMonitor(sheet)
        try {
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Diagnostics").performScrollTo().performClick()
            compose.onNodeWithText("Sound from marked problems").performScrollTo()
            val newerAt = compose.onNodeWithText(newerTitle).fetchSemanticsNode().positionInRoot.y
            val olderAt = compose.onNodeWithText(olderTitle).fetchSemanticsNode().positionInRoot.y
            assertTrue("the newest sound is not at the top", newerAt < olderAt)

            compose.onNodeWithText(newerTitle).performScrollTo().performClick()
            compose.waitUntil(5_000) { started.isNotEmpty() }
            assertEquals(Intent.ACTION_CHOOSER, started.single().action)
            @Suppress("DEPRECATION")
            val send = started.single().getParcelableExtra<Intent>(Intent.EXTRA_INTENT)!!
            assertEquals(Intent.ACTION_SEND, send.action)
            assertEquals("audio/wav", send.type)
            assertTrue(send.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0)
            @Suppress("DEPRECATION")
            val uri = send.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)!!
            assertArrayEquals(newer.readBytes(), app.contentResolver.openInputStream(uri)!!.use { it.readBytes() })

            compose.onNodeWithText(olderTitle).performScrollTo().performTouchInput { longClick() }
            compose.onNodeWithText("Delete").performClick()
            compose.waitUntil(5_000) { compose.onAllNodesWithText(olderTitle).fetchSemanticsNodes().isEmpty() }
            assertFalse(older.exists())
            assertTrue(newer.exists())

            val delete = compose.onNodeWithText(newerTitle).fetchSemanticsNode().config[SemanticsActions.CustomActions].single { it.label == "Delete" }
            compose.runOnUiThread { delete.action() }
            compose.waitUntil(5_000) { compose.onAllNodesWithText("Sound from marked problems").fetchSemanticsNodes().isEmpty() }
            assertTrue(store.clips().isEmpty())
        } finally {
            instrumentation.removeMonitor(sheet)
            store.deleteAll()
        }
    }

    @Test
    fun diagnosticsSayWhetherAlertsCanReachHerWhatConnectionThereIsAndWhatTheEngineIsToldToExpect() {
        val allowedBefore = AlertNotifier.allowed
        AlertNotifier.allowed = { false }
        app.settings.change {
            it.vocabulary = listOf("Shira", "Ozen", "Netanya")
            it.keywordAlerts = listOf(KeywordAlert(phrase = "Grandma"), KeywordAlert(phrase = "Doctor", isEnabled = false))
        }
        val clipboard = app.getSystemService(ClipboardManager::class.java)
        compose.runOnUiThread { clipboard.clearPrimaryClip() }
        try {
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Diagnostics").performScrollTo().performClick()
            row("Phone notifications", "Turned off in Android settings")
            row("Alert vibration", if (phoneVibrator(app)?.hasVibrator() == true) "Working" else "Not supported on this device")
            val connection = DiagnosticsReport.network(app.captions.pipeline.networkConditions)
            assertNotEquals("—", connection)
            row("Internet connection", connection)
            row("Model state", if (File(app.filesDir, CaptionSession.MODEL_FILE).exists()) "Installed (unverified)" else "Not downloaded")
            row("Names and words", "3")
            row("Word alerts", "1")

            AlertNotifier.allowed = { true }
            compose.waitUntil(5_000) { compose.onAllNodes(hasText("Phone notifications") and hasText("Working")).fetchSemanticsNodes().isNotEmpty() }
            compose.onNodeWithText("Copy report").performScrollTo().performClick()
            val copied = copiedText().toString()
            assertTrue(copied, copied.contains(" notifications allowed: yes haptics: ") && copied.contains(" network: $connection cellular downloads: "))
            assertTrue(copied, copied.contains("\nmodel state: ") && copied.contains(" vocabulary: 3\n"))
        } finally {
            AlertNotifier.allowed = allowedBefore
        }
    }

    @Test
    fun theAppLanguageIsChosenByEachLanguagesOwnNameAndTheScreensFollowItAtOnce() {
        val before = app.settings.current.value.appLanguage
        val spokenBefore = app.settings.current.value.languageCode
        try {
            app.settings.change {
                it.languageCode = "en"
                it.appLanguage = AppLanguage.System
            }
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithContentDescription("App language, Same as the phone").performScrollTo().assertHasClickAction()
            compose.onNodeWithText("Same as the phone").performScrollTo().performClick()
            compose.onNodeWithText("العربية").assertExists()
            compose.onNodeWithText("עברית").performClick()
            compose.waitUntil(5_000) { app.settings.current.value.appLanguage == AppLanguage.Hebrew }
            compose.waitUntil(10_000) { compose.onAllNodesWithText("הגדרות").fetchSemanticsNodes().isNotEmpty() }
            compose.onNodeWithText("שפת האפליקציה").assertExists()

            compose.onNodeWithText("עברית").performScrollTo().performClick()
            compose.onNodeWithText("כמו בטלפון").performClick()
            compose.waitUntil(5_000) { app.settings.current.value.appLanguage == AppLanguage.System }
            compose.waitUntil(10_000) { compose.onAllNodesWithText("App language").fetchSemanticsNodes().isNotEmpty() }
        } finally {
            app.settings.change {
                it.appLanguage = before
                it.languageCode = spokenBefore
            }
        }
    }

    @Test
    fun theAppLanguagePickerKeepsTheChosenLanguageAtLargeText() {
        val languageBefore = app.settings.current.value.appLanguage
        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        fun shell(command: String): String =
            ParcelFileDescriptor.AutoCloseInputStream(automation.executeShellCommand(command)).bufferedReader().use { it.readText().trim() }

        val fontScaleBefore = shell("settings get system font_scale")
        try {
            app.settings.change { it.appLanguage = AppLanguage.English }
            shell("settings put system font_scale 2.0")
            compose.activityRule.scenario.recreate()
            compose.waitUntil(10_000) { compose.activity.resources.configuration.fontScale == 2f }

            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithContentDescription("App language, English").performScrollTo().assertIsDisplayed().performClick()
            compose.onNodeWithText("עברית").assertIsDisplayed().performClick()
            compose.waitUntil(5_000) { app.settings.current.value.appLanguage == AppLanguage.Hebrew }

            val settings = "הגדרות"
            val heading = compose.onNode(hasText(settings) and isHeading())
            heading.assertIsDisplayed()
            compose.onNodeWithText("סגירה").performClick()
            compose.onNodeWithText(settings).performClick()
            heading.assertIsDisplayed()
            compose.onNodeWithText("עברית").performScrollTo().assertIsDisplayed()
            assertEquals(AppLanguage.Hebrew, app.settings.current.value.appLanguage)
        } finally {
            app.settings.change { it.appLanguage = languageBefore }
            shell(if (fontScaleBefore == "null") "settings delete system font_scale" else "settings put system font_scale $fontScaleBefore")
        }
    }

    @Test
    fun backingOutOfTheLanguagePickerKeepsTheRowAndLanguageAtLargeText() {
        assertLanguagePickerBack(AppLanguage.English, "Settings", "Close", "Text size", "App language, English", "עברית")
    }

    @Test
    fun backingOutOfTheHebrewLanguagePickerKeepsTheRowAndLanguageAtLargeText() {
        assertLanguagePickerBack(AppLanguage.Hebrew, "הגדרות", "סגירה", "גודל טקסט", "שפת האפליקציה, עברית", "English")
    }

    @Test
    fun cancelingHebrewLanguagePickerPreservesRightToLeftLayout() {
        val languageBefore = app.settings.current.value.appLanguage
        try {
            app.settings.change { it.appLanguage = AppLanguage.Hebrew }
            compose.activityRule.scenario.recreate()
            withLargeTextWindow { resizeTo ->
                resizeTo(360)
                val settings = compose.onNodeWithText("הגדרות")
                val close = compose.onNodeWithText("סגירה")
                val heading = hasText("שפת האפליקציה") and isHeading()
                val row = compose.onNodeWithContentDescription("שפת האפליקציה, עברית")

                fun headingDirection(): LayoutDirection {
                    compose.onAllNodes(heading).assertCountEquals(1)
                    val layouts = mutableListOf<TextLayoutResult>()
                    compose.onNode(heading).assertIsDisplayed()
                        .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
                    return layouts.single().layoutInput.layoutDirection
                }

                settings.performClick()
                compose.onNode(heading).performScrollTo().assertIsDisplayed()
                val before = headingDirection()
                assertEquals(LayoutDirection.Rtl, before)

                row.performScrollTo().performClick()
                val englishChoice = hasText("English") and hasAnyAncestor(isPopup())
                compose.onNode(englishChoice).assertIsDisplayed()
                val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
                ParcelFileDescriptor.AutoCloseInputStream(automation.executeShellCommand("input keyevent KEYCODE_BACK"))
                    .bufferedReader().use { it.readText() }
                compose.waitUntil(5_000) { compose.onAllNodes(englishChoice).fetchSemanticsNodes().isEmpty() }
                compose.onNode(heading).performScrollTo().assertIsDisplayed()
                assertEquals(before, headingDirection())
                close.performScrollTo().assertIsDisplayed().performClick()

                settings.assertIsDisplayed().performClick()
                close.assertIsDisplayed()
                compose.onNode(heading).performScrollTo().assertIsDisplayed()
                assertEquals(before, headingDirection())
            }
        } finally {
            app.settings.change { it.appLanguage = languageBefore }
        }
    }

    private fun settingsHeadingDirection(label: String): LayoutDirection {
        val heading = hasText(label) and isHeading()
        val layouts = mutableListOf<TextLayoutResult>()
        compose.onNode(heading).performScrollTo().assertIsDisplayed()
            .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        return layouts.single().layoutInput.layoutDirection
    }

    private fun assertLanguagePickerBack(
        language: AppLanguage,
        settingsLabel: String,
        closeLabel: String,
        sizeLabel: String,
        languageLabel: String,
        otherLanguageLabel: String,
    ) {
        val languageBefore = app.settings.current.value.appLanguage
        val displayBefore = app.settings.current.value.display
        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        fun shell(command: String): String =
            ParcelFileDescriptor.AutoCloseInputStream(automation.executeShellCommand(command)).bufferedReader().use { it.readText().trim() }

        val fontScaleBefore = shell("settings get system font_scale")
        try {
            app.settings.change {
                it.appLanguage = language
                it.display = DisplayPreferences.default
            }
            shell("settings put system font_scale 2.0")
            compose.activityRule.scenario.recreate()
            compose.waitUntil(10_000) { compose.activity.resources.configuration.fontScale == 2f }

            compose.onNodeWithText(settingsLabel).performClick()
            compose.onNodeWithContentDescription(sizeLabel).performScrollTo()
                .performSemanticsAction(SemanticsActions.SetProgress) { it(40f) }
            val row = compose.onNodeWithContentDescription(languageLabel)
            row.performScrollTo().assertIsDisplayed()
            val languageChoices = compose.onAllNodesWithText(otherLanguageLabel)
            val choicesBefore = languageChoices.fetchSemanticsNodes().size
            row.performClick()
            compose.waitUntil(5_000) { languageChoices.fetchSemanticsNodes().size > choicesBefore }
            shell("input keyevent KEYCODE_BACK")
            compose.waitUntil(5_000) { languageChoices.fetchSemanticsNodes().size == choicesBefore }

            compose.onNode(hasText(settingsLabel) and isHeading()).assertExists()
            row.assertIsDisplayed()
            assertEquals(language, app.settings.current.value.appLanguage)
            compose.onNodeWithText(closeLabel).performScrollTo().performClick()
            assertTrue(app.settings.waitForWrites())
            val saved = SettingsStore(File(app.filesDir, "ozen-settings.json")).load()
            assertEquals(language, saved.appLanguage)
            assertEquals(40.0, saved.display.fontSize, 0.0)

            val caption = TranscriptSegment(
                id = UUID.randomUUID(), text = "Size check caption", isCommitted = true,
                startTimestamp = 0.0, lastUpdateTimestamp = 0.0,
            )
            compose.runOnUiThread {
                CaptionState.show(PipelinePhase.Paused, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = listOf(caption))
            }
            val layouts = mutableListOf<TextLayoutResult>()
            compose.onNodeWithText(caption.text).assertIsDisplayed()
                .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
            assertEquals(40.sp, layouts.single().layoutInput.style.fontSize)
        } finally {
            app.settings.change {
                it.appLanguage = languageBefore
                it.display = displayBefore
            }
            shell(if (fontScaleBefore == "null") "settings delete system font_scale" else "settings put system font_scale $fontScaleBefore")
        }
    }

    @Test
    fun theSpokenLanguageIsChosenByItsSpokenNameAndIsWhatTheEnginesAreGiven() {
        val before = app.settings.current.value.languageCode
        try {
            app.settings.change { it.languageCode = "he" }
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Spoken language").performScrollTo().assertExists()
            compose.onNodeWithText("The language people around you speak. The captions are written in it.").performScrollTo().assertExists()
            compose.onNodeWithContentDescription("Spoken language, ${UILanguage.Hebrew.spokenName}").performScrollTo().assertHasClickAction()
            compose.onNodeWithText(UILanguage.Hebrew.spokenName).performScrollTo().performClick()
            compose.onNodeWithText("中文").assertExists()
            compose.onNodeWithText("English").performClick()
            compose.waitUntil(5_000) { app.settings.current.value.languageCode == "en" }
            compose.onNodeWithText("English").performScrollTo().assertExists()
            compose.onNodeWithText("The language of the buttons and settings, not of the captions.").performScrollTo().assertExists()
        } finally {
            app.settings.change { it.languageCode = before }
        }
    }

    @Test
    fun diagnosticsReportTheModelForTheSpokenLanguageSoOzensHebrewModelDoesNotCountForEnglish() {
        val hebrewModel = File(app.filesDir, CaptionSession.MODEL_FILE)
        val englishModel = File(app.filesDir, WhisperModelCatalog.phoneModelFile(UILanguage.English))
        assumeTrue("needs Ozen's Hebrew model on the phone and not the general one", hebrewModel.exists() && !englishModel.exists())
        val before = app.settings.current.value.languageCode
        try {
            app.settings.change { it.languageCode = "en" }
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Diagnostics").performScrollTo().performClick()
            row("Model state", "Not downloaded")
        } finally {
            app.settings.change { it.languageCode = before }
        }
    }

    @Test
    fun settingsShowsTheWalkthroughAgainOnceSheConfirmsWithCaptionsStoppedUntilItEnds() {
        val speedBefore = app.settings.current.value.phoneSpeed
        try {
            app.settings.change { it.phoneSpeed = knownSpeed }
            compose.runOnUiThread { app.captions.listen() }
            compose.waitUntil(10_000) { app.captions.pipeline.phase != PipelinePhase.Idle }
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Show the initial walkthrough again").performScrollTo().performClick()
            compose.onNodeWithText("Captions stop until the walkthrough ends.").assertExists()
            compose.onNodeWithText("Cancel").performClick()
            assertTrue(app.settings.current.value.hasCompletedOnboarding)
            assertNotEquals(PipelinePhase.Idle, app.captions.pipeline.phase)

            compose.onNodeWithText("Show the initial walkthrough again").performScrollTo().performClick()
            compose.onNodeWithText("Show it").performClick()
            compose.waitUntil(5_000) { !app.settings.current.value.hasCompletedOnboarding }
            compose.waitUntil(10_000) { app.captions.pipeline.phase == PipelinePhase.Idle }
            compose.onNodeWithText("Live captions for conversation.").assertExists()
            skipTheWalkthrough()
            compose.waitUntil(5_000) { app.settings.current.value.hasCompletedOnboarding }
            compose.onNodeWithText("History").assertExists()
            compose.waitUntil(10_000) { app.captions.pipeline.phase != PipelinePhase.Idle }
        } finally {
            compose.runOnUiThread {
                if (app.captions.pipeline.phase != PipelinePhase.Idle) app.captions.pipeline.stop()
                app.captions.launchHandled = true
            }
            app.settings.change {
                it.hasCompletedOnboarding = true
                it.phoneSpeed = speedBefore
            }
        }
    }

    @Test
    fun showingTheWalkthroughAgainFromSettingsOpenedAtTheBackupDoesNotSendTheNextSettingsToTheBackup() {
        val english = File(app.filesDir, WhisperModelCatalog.phoneModelFile(UILanguage.English))
        assumeFalse("the English model is already on this phone", english.exists())
        val before = app.settings.current.value
        val speedBefore = before.phoneSpeed
        val offer = hasText("Download a backup to the phone", substring = true) and hasClickAction()
        val unreachable = PipelinePhase.Failed(
            PipelineFailure(PipelineFailure.Kind.EngineUnavailable, "", EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, "")),
        )
        val noModel = PipelinePhase.Failed(
            PipelineFailure(PipelineFailure.Kind.EngineUnavailable, "", EngineUnavailability(EngineUnavailability.Kind.ModelNotOnDevice, "")),
        )
        try {
            app.settings.change {
                it.engine = TranscriptionEngineKind.WhisperKit
                it.spokenLanguage = UILanguage.English
                it.allowCellularModelDownload = true
                it.phoneSpeed = knownSpeed
            }
            compose.runOnUiThread {
                CaptionState.show(unreachable, engine = TranscriptionEngineKind.HomeServer, interruptedBySystem = false, scheduledRetry = null, segments = emptyList(), offerBackup = true)
            }
            compose.waitForIdle()
            assertEquals(PhasePresentation.Action.OpenBackupSettings, CaptionState.screen.value.status.action)
            compose.onNodeWithTag(STATUS_BUTTON).performClick()
            compose.onNodeWithText("Show the initial walkthrough again").performScrollTo().performClick()
            compose.onNodeWithText("Show it").performClick()
            compose.waitUntil(5_000) { !app.settings.current.value.hasCompletedOnboarding }
            skipTheWalkthrough()
            compose.waitUntil(5_000) { app.settings.current.value.hasCompletedOnboarding }
            compose.waitUntil(10_000) { app.captions.pipeline.phase != PipelinePhase.Idle }
            compose.runOnUiThread { app.captions.pipeline.stop() }
            compose.waitUntil(10_000) { app.captions.pipeline.phase == PipelinePhase.Idle }

            app.settings.change { it.engine = TranscriptionEngineKind.HomeServer }
            compose.runOnUiThread {
                CaptionState.show(noModel, engine = TranscriptionEngineKind.WhisperKit, interruptedBySystem = false, scheduledRetry = null, segments = emptyList())
            }
            compose.waitForIdle()
            assertEquals(PhasePresentation.Action.OpenEngineSettings, CaptionState.screen.value.status.action)
            compose.onNodeWithTag(STATUS_BUTTON).performClick()
            compose.waitUntil(5_000) { compose.onAllNodes(offer).fetchSemanticsNodes().isNotEmpty() }
            compose.waitForIdle()
            compose.onNode(offer).assertIsNotDisplayed()
        } finally {
            compose.runOnUiThread {
                if (app.captions.pipeline.phase != PipelinePhase.Idle) app.captions.pipeline.stop()
                app.captions.launchHandled = true
                CaptionState.clear()
            }
            app.settings.change {
                it.hasCompletedOnboarding = true
                it.phoneSpeed = speedBefore
                it.engine = before.engine
                it.spokenLanguage = before.spokenLanguage
                it.allowCellularModelDownload = before.allowCellularModelDownload
            }
        }
    }

    @Test
    fun clearingTheCaptionsFromSettingsAsksFirstThenEmptiesTheScreen() {
        val line = TranscriptSegment(id = UUID.randomUUID(), text = "Dinner is ready", isCommitted = true, startTimestamp = 0.0, lastUpdateTimestamp = 0.0)
        compose.runOnUiThread {
            CaptionState.show(PipelinePhase.Paused, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = listOf(line))
        }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Clear captions from the screen").performScrollTo().performClick()
        compose.onNodeWithText("Delete all captions from the screen?").assertExists()
        compose.onNodeWithText("Cancel").performClick()
        assertEquals(1, CaptionState.screen.value.lines.size)
        compose.onNodeWithText("Clear captions from the screen").performScrollTo().performClick()
        compose.onNode(hasText("Delete") and hasAnyAncestor(isDialog())).performClick()
        compose.waitUntil(5_000) { CaptionState.screen.value.lines.isEmpty() }
    }

    @Test
    fun theHomeComputersBackupRowSaysHowTheDownloadIsGoingAndOffersItWhenItCanStart() {
        val status = mutableStateOf<BackupModelStatus>(BackupModelStatus.Missing(575))
        var downloads = 0
        compose.runOnUiThread { compose.activity.setContent { Column { PhoneBackupRow(status.value, onDownload = { downloads += 1 }) } } }
        compose.onNodeWithText("Download a backup to the phone (575\u00A0MB)").performClick()
        assertEquals(1, downloads)
        compose.onNodeWithText("Without the backup, captions stop when the computer can’t be reached.").assertExists()

        status.value = BackupModelStatus.Downloading(0.42)
        compose.onNodeWithText("Downloading the backup · 42%").assertExists()
        compose.onNodeWithText("Download a backup to the phone", substring = true).assertDoesNotExist()

        status.value = BackupModelStatus.WaitingForWiFi
        compose.onNodeWithText("The backup downloads only on Wi‑Fi. Connect to Wi‑Fi to download it.").assertExists()
        status.value = BackupModelStatus.Offline
        compose.onNodeWithText("There’s no internet, so the backup can’t be downloaded now.").assertExists()
        status.value = BackupModelStatus.NotEnoughRoom(1_250)
        compose.onNodeWithText("Not enough room on the phone for the backup. 1.3\u00A0GB more needs to be freed up.").assertExists()
        compose.onNodeWithText("Download a backup to the phone", substring = true).assertDoesNotExist()

        status.value = BackupModelStatus.Failed
        compose.onNodeWithText("The backup download stopped. Try again.").assertExists()
        compose.onNodeWithText("Download a backup to the phone").performClick()
        assertEquals(2, downloads)

        status.value = BackupModelStatus.Ready
        compose.onNodeWithText("Backup on the phone is ready: when the computer can’t be reached, the phone carries on by itself.").assertExists()
        compose.onNodeWithText("Download a backup to the phone", substring = true).assertDoesNotExist()

        status.value = BackupModelStatus.NotNeeded
        compose.onNodeWithText("Backup on the phone is ready: when the computer can’t be reached, the phone carries on by itself.").assertDoesNotExist()
    }

    @Test
    fun settingsExplainsTheDisplayTheAlertsAndTheHomeComputerAsTheIPhoneDoesLessWhatAndroidCannotDo() {
        val languageBefore = app.settings.current.value.spokenLanguage
        val backupSentence = "once the backup above has been downloaded"
        try {
            app.settings.change {
                it.engine = TranscriptionEngineKind.HomeServer
                it.spokenLanguage = UILanguage.Hebrew
            }
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("A question mark next to a line means it may not have been heard correctly.", substring = true).performScrollTo()
            compose.onNodeWithText("plus a notification if captions stopped and didn’t come back on their own.", substring = true).performScrollTo()
            compose.onNodeWithText("The code is saved only on the phone.", substring = true).performScrollTo()
            // Hebrew has a backup to download too, since Ozen's Hebrew model
            // was published for Android.
            compose.onNodeWithText(backupSentence, substring = true).performScrollTo().assertExists()
            for (iPhoneOnly in listOf("QR code", "VoiceOver", "LED Flash")) compose.onNodeWithText(iPhoneOnly, substring = true).assertDoesNotExist()
        } finally {
            app.settings.change { it.spokenLanguage = languageBefore }
        }
    }

    @Test
    fun theStatusOfferingTheBackupOpensSettingsAtTheBackupAndTheSettingsButtonAtTheTop() {
        val english = File(app.filesDir, WhisperModelCatalog.phoneModelFile(UILanguage.English))
        assumeFalse("the English model is already on this phone", english.exists())
        val languageBefore = app.settings.current.value.spokenLanguage
        val cellularBefore = app.settings.current.value.allowCellularModelDownload
        // The download button with its size, or without it under "Try
        // again" when an earlier test's download stopped: the app remembers
        // that for as long as it runs, as it should.
        val offer = hasText("Download a backup to the phone", substring = true) and hasClickAction()
        try {
            app.settings.change {
                it.engine = TranscriptionEngineKind.HomeServer
                it.spokenLanguage = UILanguage.English
                it.allowCellularModelDownload = true
            }
            val unreachable = PipelinePhase.Failed(
                PipelineFailure(PipelineFailure.Kind.EngineUnavailable, "", EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, "")),
            )
            compose.runOnUiThread {
                CaptionState.show(unreachable, engine = TranscriptionEngineKind.HomeServer, interruptedBySystem = false, scheduledRetry = null, segments = emptyList(), offerBackup = true)
            }
            compose.waitForIdle()
            assertEquals(PhasePresentation.Action.OpenBackupSettings, CaptionState.screen.value.status.action)
            compose.onNodeWithTag(STATUS_BUTTON).performClick()
            compose.waitUntil(5_000) { compose.onAllNodes(offer).fetchSemanticsNodes().isNotEmpty() }
            compose.waitUntil(5_000) { compose.onNode(offer).isDisplayed() }

            compose.onNodeWithText("Close").performScrollTo().performClick()
            // The status button reads "Settings" too, as it opens them at the
            // backup; this is the bar's own button.
            compose.onNode(hasText("Settings") and !hasTestTag(STATUS_BUTTON)).performClick()
            compose.waitUntil(5_000) { compose.onAllNodes(offer).fetchSemanticsNodes().isNotEmpty() }
            compose.onNode(offer).assertIsNotDisplayed()
        } finally {
            app.settings.change {
                it.spokenLanguage = languageBefore
                it.allowCellularModelDownload = cellularBefore
            }
            compose.runOnUiThread { CaptionState.clear() }
        }
    }

    @Test
    fun turningThePhoneJustAsSettingsOpensAtTheBackupStillEndsAtTheBackup() {
        val english = File(app.filesDir, WhisperModelCatalog.phoneModelFile(UILanguage.English))
        assumeFalse("the English model is already on this phone", english.exists())
        val languageBefore = app.settings.current.value.spokenLanguage
        val cellularBefore = app.settings.current.value.allowCellularModelDownload
        val offer = hasText("Download a backup to the phone", substring = true) and hasClickAction()
        try {
            app.settings.change {
                it.engine = TranscriptionEngineKind.HomeServer
                it.spokenLanguage = UILanguage.English
                it.allowCellularModelDownload = true
            }
            val unreachable = PipelinePhase.Failed(
                PipelineFailure(PipelineFailure.Kind.EngineUnavailable, "", EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, "")),
            )
            compose.runOnUiThread {
                CaptionState.show(unreachable, engine = TranscriptionEngineKind.HomeServer, interruptedBySystem = false, scheduledRetry = null, segments = emptyList(), offerBackup = true)
            }
            compose.waitForIdle()
            compose.onNodeWithTag(STATUS_BUTTON).performClick()
            val first = compose.activity
            compose.activityRule.scenario.recreate()
            compose.waitUntil(5_000) { first.isDestroyed }
            compose.waitForIdle()

            compose.waitUntil(5_000) { compose.onAllNodes(offer).fetchSemanticsNodes().isNotEmpty() }
            compose.waitUntil(5_000) { compose.onNode(offer).isDisplayed() }
        } finally {
            app.settings.change {
                it.spokenLanguage = languageBefore
                it.allowCellularModelDownload = cellularBefore
            }
            compose.runOnUiThread { CaptionState.clear() }
        }
    }

    @Test
    fun turningThePhoneAfterScrollingAwayFromTheBackupDoesNotPullTheScreenBackToIt() {
        val english = File(app.filesDir, WhisperModelCatalog.phoneModelFile(UILanguage.English))
        assumeFalse("the English model is already on this phone", english.exists())
        val languageBefore = app.settings.current.value.spokenLanguage
        val cellularBefore = app.settings.current.value.allowCellularModelDownload
        val offer = hasText("Download a backup to the phone", substring = true) and hasClickAction()
        try {
            app.settings.change {
                it.engine = TranscriptionEngineKind.HomeServer
                it.spokenLanguage = UILanguage.English
                it.allowCellularModelDownload = true
            }
            val unreachable = PipelinePhase.Failed(
                PipelineFailure(PipelineFailure.Kind.EngineUnavailable, "", EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, "")),
            )
            compose.runOnUiThread {
                CaptionState.show(unreachable, engine = TranscriptionEngineKind.HomeServer, interruptedBySystem = false, scheduledRetry = null, segments = emptyList(), offerBackup = true)
            }
            compose.waitForIdle()
            compose.onNodeWithTag(STATUS_BUTTON).performClick()
            compose.waitUntil(5_000) { compose.onAllNodes(offer).fetchSemanticsNodes().isNotEmpty() }
            compose.waitUntil(5_000) { compose.onNode(offer).isDisplayed() }

            compose.onNodeWithText("Settings").assertExists()
            compose.onNode(hasScrollAction()).performTouchInput { swipeDown(); swipeDown(); swipeDown() }
            compose.waitForIdle()
            val awayBefore = compose.onAllNodes(offer).fetchSemanticsNodes().isNotEmpty() && compose.onNode(offer).isDisplayed()
            val first = compose.activity
            compose.activityRule.scenario.recreate()
            compose.waitUntil(5_000) { first.isDestroyed }
            compose.waitForIdle()

            val awayAfter = compose.onAllNodes(offer).fetchSemanticsNodes().isNotEmpty() && compose.onNode(offer).isDisplayed()
            assertEquals(awayBefore, awayAfter)
            assertFalse("the test never scrolled away", awayBefore)
        } finally {
            app.settings.change {
                it.spokenLanguage = languageBefore
                it.allowCellularModelDownload = cellularBefore
            }
            compose.runOnUiThread { CaptionState.clear() }
        }
    }

    @Test
    fun withTheHomeComputerChosenSettingsOffersTheBackupForALanguageThePhoneCanDownloadAndTapsReachTheDownload() {
        val languageBefore = app.settings.current.value.spokenLanguage
        val english = File(app.filesDir, WhisperModelCatalog.phoneModelFile(UILanguage.English))
        assumeFalse("the English model is already on this phone", english.exists())
        try {
            app.settings.change {
                it.engine = TranscriptionEngineKind.HomeServer
                it.spokenLanguage = UILanguage.English
                it.allowCellularModelDownload = true
            }
            compose.onNodeWithText("Settings").performClick()
            val offer = compose.onNodeWithText("Download a backup to the phone (575\u00A0MB)")
            offer.performScrollTo().performClick()
            compose.waitUntil(5_000) { compose.onAllNodesWithText("The backup download stopped. Try again.").fetchSemanticsNodes().isNotEmpty() }

            app.settings.change { it.spokenLanguage = UILanguage.Hebrew }
            compose.waitForIdle()
            compose.onNodeWithText("The backup download stopped. Try again.").assertDoesNotExist()
            // Hebrew's backup is Ozen's own model, which downloads too now:
            // ready when it is on the phone, offered at its own size when it
            // is not (GitHub's emulator has no model files).
            if (File(app.filesDir, app.settings.current.value.phoneModel.file).exists()) {
                compose.onNodeWithText("Download a backup to the phone", substring = true).assertDoesNotExist()
                compose.onNodeWithText("Backup on the phone is ready", substring = true).assertExists()
            } else {
                compose.onNodeWithText("Download a backup to the phone (", substring = true).assertExists()
            }
        } finally {
            app.settings.change { it.spokenLanguage = languageBefore }
        }
    }

    @Test
    fun clearingTheCaptionsSaysTheyWillNotBeSavedWhileHistoryIsOffOrSavingFails() {
        val savingBefore = app.settings.current.value.saveHistory
        try {
            app.settings.change { it.saveHistory = false }
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Clear captions from the screen").performScrollTo().performClick()
            compose.onNodeWithText("History is off, so they won’t be saved.").assertExists()
            compose.onNodeWithText("Cancel").performClick()

            app.settings.change { it.saveHistory = true }
            compose.onNodeWithText("Clear captions from the screen").performScrollTo().performClick()
            compose.onNodeWithText("Delete all captions from the screen?").assertExists()
            compose.onNodeWithText("won’t be saved", substring = true).assertDoesNotExist()
            compose.onNodeWithText("They stay saved in History.").assertExists()
            compose.onNodeWithText("Cancel").performClick()
        } finally {
            app.settings.change { it.saveHistory = savingBefore }
        }

        compose.runOnUiThread { compose.activity.setContent { Column { ClearCaptionsRow(saving = true, saveFailing = { true }, onClear = { true }) } } }
        compose.onNodeWithText("Clear captions from the screen").performClick()
        compose.onNodeWithText("Saving to History isn’t working right now, so they won’t be saved.").assertExists()
    }

    // The question said the lines stay in History; a save failing just then
    // cleared them anyway, so what was said was gone after all.
    @Test
    fun aClearWhoseSaveFailsKeepsTheLinesAndAsksAgainSayingTheyWontBeSaved() {
        var failing = false
        val promised = mutableListOf<Boolean>()
        compose.runOnUiThread {
            compose.activity.setContent {
                Column {
                    ClearCaptionsRow(saving = true, saveFailing = { failing }, onClear = { keepingHistory ->
                        promised += keepingHistory
                        failing = true
                        promised.size > 1
                    })
                }
            }
        }
        compose.onNodeWithText("Clear captions from the screen").performClick()
        compose.onNodeWithText("They stay saved in History.").assertExists()
        compose.onNodeWithText("Delete").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("Saving to History isn’t working right now, so they won’t be saved.").assertExists()
        compose.onNodeWithText("They stay saved in History.").assertDoesNotExist()
        compose.onNodeWithText("Delete").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("Delete all captions from the screen?").assertDoesNotExist()
        assertEquals(listOf(true, false), promised)
    }

    // The save the question promised is no longer waited for on the main
    // thread, so the phone refuses it only after Delete closed the question:
    // the question comes back then, saying the lines won't be saved.
    @Test
    fun aClearWhoseSaveIsRefusedAfterTheQuestionClosedAsksAgainSayingTheyWontBeSaved() {
        var failing = false
        var asked: ClearAgain? = null
        compose.runOnUiThread {
            compose.activity.setContent {
                Column {
                    ClearCaptionsRow(saving = true, saveFailing = { failing }, onClear = { keepingHistory ->
                        if (keepingHistory) asked = this
                        true
                    })
                }
            }
        }
        compose.onNodeWithText("Clear captions from the screen").performClick()
        compose.onNodeWithText("They stay saved in History.").assertExists()
        compose.onNodeWithText("Delete").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("Delete all captions from the screen?").assertDoesNotExist()
        failing = true
        compose.runOnUiThread { checkNotNull(asked) { "Delete never answered the question" }.askAgain() }
        compose.waitForIdle()
        compose.onNodeWithText("Saving to History isn’t working right now, so they won’t be saved.").assertExists()
        compose.onNodeWithText("Delete").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("Delete all captions from the screen?").assertDoesNotExist()
    }

    @Test
    fun diagnosticsListASoundHeardTooFaintToAlertWithHowSureAndWhen() {
        // As if the phone had heard a faint doorbell; nothing resets the
        // list, and the sound alerts screen would show the same note.
        val heardAt = System.currentTimeMillis() / 1_000.0
        app.captions.pipeline.soundNearMisses.record(SoundObservation("door_bell", 0.44, heardAt), alertConfidence = 0.6)
        val doorbell = SoundEventCatalog.event("door_bell")!!
        assertTrue(app.captions.diagnostics().soundNearMisses.entry(doorbell)!!.bestConfidence >= 0.44)
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Diagnostics").performScrollTo().performClick()
        compose.onNodeWithText("Sounds heard too faint to alert").performScrollTo()
        val (name, heard) = DiagnosticsReport.nearMisses(app.captions.diagnostics().soundNearMisses).single { it.first == "Doorbell" }
        compose.onNode(hasText(name) and hasText(heard)).performScrollTo()
        compose.onNodeWithText("An alert needs ${(app.captions.pipeline.soundAlertConfidence * 100).roundToInt()}% confidence", substring = true).assertExists()
    }

    @Test
    fun eachSoundSampleBuzzesWithItsImportanceSoTheEmergencyOneBuzzesAsAnAlarm() {
        val before = Buzz.play
        val felt = CopyOnWriteArrayList<SoundEvent.Importance?>()
        Buzz.play = { _, _, importance -> felt += importance }
        try {
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Sounds at home").performScrollTo().performClick()
            compose.onNodeWithText("Emergency: alarm, smoke detector").performScrollTo().performClick()
            compose.onNodeWithText("Important: doorbell, knock at the door, baby crying").performScrollTo().performClick()
            compose.onNodeWithText("A word from the list, like your name").performScrollTo().performClick()
            compose.waitUntil(5_000) { felt.size == 3 }
            assertEquals(listOf(SoundEvent.Importance.Critical, SoundEvent.Importance.High, null), felt.toList())
            assertEquals(Buzz.Usage.Alarm, Buzz.usageFor(felt[0]))
        } finally {
            Buzz.play = before
        }
    }

    @Test
    fun theSoundsPageLeadsToLettingEmergencyAlertsThroughDoNotDisturbUntilTheyAreLetThrough() {
        val row = "Emergency alerts in Do Not Disturb"
        val overrideBefore = AlertNotifier.alarmsOverrideDoNotDisturb
        val openBefore = AlertNotifier.openAlarmSettings
        val overrides = AtomicBoolean(false)
        val opened = AtomicInteger(0)
        AlertNotifier.alarmsOverrideDoNotDisturb = { overrides.get() }
        AlertNotifier.openAlarmSettings = { opened.incrementAndGet() }
        try {
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Sounds at home").performScrollTo().performClick()
            compose.onNodeWithText("tap above and let Ozen’s Emergency alerts override Do Not Disturb", substring = true).performScrollTo().assertExists()
            compose.onNodeWithText(row).performScrollTo().performClick()
            compose.waitUntil(5_000) { opened.get() == 1 }

            overrides.set(true)
            compose.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
            compose.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
            compose.waitUntil(5_000) { compose.onAllNodesWithText(row).fetchSemanticsNodes().isEmpty() }
            compose.onNodeWithText("tap above and let Ozen’s Emergency alerts override Do Not Disturb", substring = true).assertDoesNotExist()
        } finally {
            AlertNotifier.alarmsOverrideDoNotDisturb = overrideBefore
            AlertNotifier.openAlarmSettings = openBefore
        }
    }

    @Test
    fun soundsAtHomeTurnedOffIsOneMoreToCheckForTheNightAndItsStepLeadsToTheSoundsPage() {
        NightAlerts.batteryExempt = { true }
        AlertNotifier.alarmsOverrideDoNotDisturb = { true }
        app.settings.change {
            it.notifyWhenInBackground = true
            it.soundAlerts = SoundAlertPreferences.default.copy(isEnabled = false)
        }
        compose.onNodeWithText("Settings").performClick()
        row("Alerts through the night", "1 to check")
        compose.onNodeWithText("Alerts through the night").performScrollTo().performClick()
        compose.onNodeWithText("Turn on Sounds at home, and leave Ozen listening when you go to sleep.").performScrollTo().assertExists()
        compose.onNodeWithText("Open Sounds at home").performScrollTo().performClick()
        compose.onNodeWithText("Sound alerts").performScrollTo().performClick()
        compose.waitUntil(5_000) { app.settings.current.value.soundAlerts.isEnabled }
        compose.onNodeWithText("Back").performClick()
        compose.onNodeWithText("Leave Ozen listening when you go to sleep, so it hears sounds like a smoke alarm.").performScrollTo().assertExists()
        compose.onNodeWithText("Open Sounds at home").assertDoesNotExist()
        compose.onNodeWithText("Back").performClick()
        row("Alerts through the night", "All set")
    }

    @Test
    fun theNightPageNamesEmergencyAlertsTurnedOffAndPutsNotificationsTurnedOffAboveTheSteps() {
        val allowedBefore = AlertNotifier.allowed
        val alarmsBefore = AlertNotifier.alarmsAllowed
        val postableBefore = AlertNotifier.alarmsPostable
        AlertNotifier.allowed = { false }
        AlertNotifier.alarmsAllowed = { false }
        AlertNotifier.alarmsPostable = { false }
        AlertNotifier.alarmsOverrideDoNotDisturb = { false }
        app.settings.change {
            it.notifyWhenInBackground = true
            it.soundAlerts = SoundAlertPreferences.default
        }
        try {
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Alerts through the night").performScrollTo().performClick()
            compose.onNodeWithText("Ozen’s Emergency alerts are turned off in the phone. Turn them on, then turn on Override Do Not Disturb on the same page.").performScrollTo().assertExists()
            val warning = compose.onNodeWithText("Ozen’s notifications are turned off in the phone’s settings", substring = true).performScrollTo().fetchSemanticsNode().positionInRoot.y
            val firstStep = compose.onNodeWithText("Leave Ozen listening when you go to sleep, so it hears sounds like a smoke alarm.").fetchSemanticsNode().positionInRoot.y
            assertTrue("warning $warning, first step $firstStep", warning < firstStep)
            compose.onNodeWithText("Test that an alert arrives when the phone is locked").assertDoesNotExist()

            AlertNotifier.alarmsAllowed = { true }
            compose.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
            compose.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
            compose.waitUntil(5_000) { compose.onAllNodesWithText("In Do Not Disturb, a smoke alarm may not wake you. Let Ozen’s Emergency alerts override it: on the page that opens, turn on Override Do Not Disturb.").fetchSemanticsNodes().isNotEmpty() }
        } finally {
            AlertNotifier.allowed = allowedBefore
            AlertNotifier.alarmsAllowed = alarmsBefore
            AlertNotifier.alarmsPostable = postableBefore
        }
    }

    private val batteryAdvice =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM) {
            "To save battery, Android may stop Ozen while the phone sleeps, and alerts stop with it. In the list that opens, tap Ozen, then Allow background usage, and choose Unrestricted."
        } else {
            "To save battery, Android may stop Ozen while the phone sleeps, and alerts stop with it. In the list that opens, choose All apps at the top, find Ozen and choose Don’t optimize."
        }

    @Test
    fun theAlertsThroughTheNightRowCountsWhatToCheckOpensItsPageAndSaysAllSetOnceBothAreDone() {
        val exempt = AtomicBoolean(false)
        val through = AtomicBoolean(false)
        val opened = AtomicInteger(0)
        NightAlerts.batteryExempt = { exempt.get() }
        NightAlerts.openBatteryList = { opened.incrementAndGet() }
        AlertNotifier.alarmsOverrideDoNotDisturb = { through.get() }
        app.settings.change {
            it.notifyWhenInBackground = true
            it.soundAlerts = SoundAlertPreferences.default
        }
        compose.onNodeWithText("Settings").performClick()
        row("Alerts through the night", "2 to check")
        compose.onNodeWithText("Alerts through the night").performScrollTo().performClick()
        compose.onNodeWithText(batteryAdvice).performScrollTo().assertExists()
        compose.onNodeWithText("Open the battery list").performScrollTo().performClick()
        compose.waitUntil(5_000) { opened.get() == 1 }
        compose.onNodeWithText("On silent, alerts don’t vibrate either", substring = true).performScrollTo().assertExists()
        compose.onNodeWithText("Test that an alert arrives when the phone is locked").performScrollTo().assertExists()

        exempt.set(true)
        through.set(true)
        compose.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
        compose.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
        compose.waitUntil(5_000) { compose.onAllNodesWithText("Open the battery list").fetchSemanticsNodes().isEmpty() }
        compose.onNodeWithText("Android lets Ozen keep running while the phone sleeps.").performScrollTo().assertExists()
        compose.onNodeWithText("Urgent sounds, like a smoke alarm, come through Do Not Disturb.").performScrollTo().assertExists()
        compose.onNodeWithText("Back").performClick()
        row("Alerts through the night", "All set")

        exempt.set(false)
        compose.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
        compose.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
        compose.waitUntil(5_000) { compose.onAllNodes(hasText("Alerts through the night") and hasText("1 to check")).fetchSemanticsNodes().isNotEmpty() }
    }

    @Test
    fun eachStepOfAlertsThroughTheNightIsOneScreenReaderStopThatSaysItsStatusWithItsButtonApart() {
        NightAlerts.batteryExempt = { false }
        AlertNotifier.alarmsOverrideDoNotDisturb = { true }
        app.settings.change { it.notifyWhenInBackground = true }
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Alerts through the night").performScrollTo().performClick()
        val battery = compose.onNode(
            hasText("Battery") and hasText(batteryAdvice) and hasStateDescription("Needs checking"),
        )
        battery.performScrollTo().assert(!hasClickAction())
        compose.onNode(hasText("Open the battery list") and hasClickAction()).performScrollTo().assertExists()
        compose.onNode(
            hasText("Urgent sounds in Do Not Disturb") and hasText("Urgent sounds, like a smoke alarm, come through Do Not Disturb.") and hasStateDescription("Completed"),
        ).performScrollTo().assertExists()
        compose.onNodeWithContentDescription("Needs checking").assertDoesNotExist()
        compose.onNodeWithContentDescription("Completed").assertDoesNotExist()
    }

    @Test
    fun aSoundHeardTooFaintWhileTheSoundsPageIsOpenShowsItsNoteThereAtOnce() {
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Sounds at home").performScrollTo().performClick()
        val note = "Heard at 47%, a bit too faint"
        compose.onNodeWithText(note).assertDoesNotExist()
        compose.runOnUiThread {
            app.captions.pipeline.soundNearMisses.record(SoundObservation("car_horn", 0.47, System.currentTimeMillis() / 1_000.0), alertConfidence = 0.6)
        }
        compose.waitUntil(5_000) { compose.onAllNodesWithText(note).fetchSemanticsNodes().isNotEmpty() }
    }

    @Test
    fun settingsAndEachOfItsSectionsAreHeadingsForTheScreenReaderWithMaintenanceAboveDiagnostics() {
        compose.onNodeWithText("Settings").performClick()
        compose.onNode(hasText("Settings") and isHeading()).assertExists()
        for (section in listOf("Display", "Alerts", "Say something (type to speak)", "Spoken language", "App language", "Transcription engine", "Maintenance", "About")) {
            compose.onNode(hasText(section) and isHeading()).performScrollTo()
        }
        compose.onNodeWithText("Clear captions from the screen").performScrollTo()
        val maintenance = compose.onNode(hasText("Maintenance") and isHeading()).fetchSemanticsNode().positionInRoot.y
        val diagnostics = compose.onNodeWithText("Diagnostics").fetchSemanticsNode().positionInRoot.y
        val walkthrough = compose.onNodeWithText("Show the initial walkthrough again").fetchSemanticsNode().positionInRoot.y
        val clear = compose.onNodeWithText("Clear captions from the screen").fetchSemanticsNode().positionInRoot.y
        assertTrue("Maintenance $maintenance, Diagnostics $diagnostics, walkthrough $walkthrough, clear $clear", maintenance < diagnostics && diagnostics < walkthrough && walkthrough < clear)
    }

    @Test
    fun settingsAndDiagnosticsStayOpenWhenThePhoneRebuildsTheScreen() {
        compose.onNodeWithText("Settings").performClick()
        compose.onNodeWithText("Diagnostics").performScrollTo().assertExists()
        compose.activityRule.scenario.recreate()
        compose.onNodeWithText("Diagnostics").performScrollTo().performClick()
        compose.onNodeWithText("Recent events").assertExists()
        compose.activityRule.scenario.recreate()
        compose.onNodeWithText("Recent events").assertExists()
        compose.onNodeWithText("Back").performScrollTo().performClick()
        compose.onNodeWithText("Recent events").assertDoesNotExist()
        compose.onNodeWithText("Diagnostics").performScrollTo().assertExists()
    }

    @Test
    fun diagnosticsShowThePhonesHeatBatteryAndBatterySaverAsTheyAre() {
        val shell = { command: String ->
            ParcelFileDescriptor.AutoCloseInputStream(InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(command)).use { it.readBytes() }
        }
        val shown = { label: String, value: String -> compose.onAllNodes(hasText(label) and hasText(value)).fetchSemanticsNodes().isNotEmpty() }
        try {
            shell("dumpsys battery unplug")
            shell("dumpsys battery set level 37")
            shell("cmd thermalservice override-status 3")
            // Asked right after the unplug, Android can still count the phone
            // as charging and refuse Battery Saver, so it is asked until on.
            val power = app.getSystemService(PowerManager::class.java)
            assertTrue("Android never turned Battery Saver on", within(10_000) { shell("cmd power set-mode 1"); power.isPowerSaveMode })
            compose.onNodeWithText("Settings").performClick()
            compose.onNodeWithText("Diagnostics").performScrollTo().performClick()
            compose.waitUntil(10_000) { shown("Battery", "37%") && shown("Battery Saver", "On") }
            row("Temperature", "Hot · captions are slowing down")
            row("Device model", "${Build.MANUFACTURER} ${Build.MODEL}")
            row("Android", Build.VERSION.RELEASE)
            // Read away from the main thread, so it comes a moment after the rest.
            compose.waitUntil(5_000) { compose.onAllNodes(hasText("Free space") and textMatching(Regex("^[0-9.]+\u00A0(KB|MB|GB)$"))).fetchSemanticsNodes().isNotEmpty() }
            compose.onNode(hasText("Free space") and textMatching(Regex("^[0-9.]+\u00A0(KB|MB|GB)$"))).performScrollTo().assertExists()
            compose.onNode(hasText("Memory") and textMatching(Regex("^[0-9.]+\u00A0(KB|MB|GB) in use · [0-9.]+\u00A0(KB|MB|GB) more$"))).performScrollTo().assertExists()

            shell("dumpsys battery set ac 1")
            shell("cmd power set-mode 0")
            shell("cmd thermalservice override-status 0")
            compose.waitUntil(10_000) { shown("Battery", "37% · charging") && shown("Battery Saver", "Off") && shown("Temperature", "Normal") }
        } finally {
            shell("cmd power set-mode 0")
            shell("cmd thermalservice reset")
            shell("dumpsys battery reset")
        }
    }

    private fun textMatching(pattern: Regex) = SemanticsMatcher("text matching $pattern") { node ->
        runCatching { node.config[SemanticsProperties.Text] }.getOrNull()?.any { pattern.matches(it.text) } == true
    }

    @Test
    fun diagnosticsReadTheJournalAwayFromTheMainThreadEveryTwoSecondsWhileTheScreenIsOpen() {
        val onMain = CopyOnWriteArrayList<Boolean>()
        val source = object : DiagnosticsSource by app.captions {
            override fun readJournal() = app.captions.readJournal().also { onMain += Looper.myLooper() == Looper.getMainLooper() }

            override fun diagnostics(journal: DiagnosticsJournal?) = app.captions.diagnostics(journal ?: readJournal())
        }
        compose.runOnUiThread { compose.activity.setContent { DiagnosticsScreen(source, onClose = {}) } }
        compose.onNodeWithText("Journal, previous runs included").assertExists()
        onMain.clear()
        compose.waitUntil(7_000) { onMain.size >= 2 }
        assertEquals("the journal was read on the main thread, which then drew nothing", listOf(false, false), onMain.take(2))
    }

    @Test
    fun diagnosticsShowTheFreeSpaceDownloadsGoByNeverReadOnTheMainThread() {
        val onMain = CopyOnWriteArrayList<Boolean>()
        val freeBefore = app.captions.freeSpace
        // No emulator has this much, so the row can only show it by asking
        // what downloads ask.
        val room = 987_600_000_000L
        val shown = { compose.onAllNodes(hasText("Free space") and hasText(ByteSize.text(room))).fetchSemanticsNodes().isNotEmpty() }
        try {
            app.captions.freeSpace = { room.also { onMain += Looper.myLooper() == Looper.getMainLooper() } }
            compose.runOnUiThread { compose.activity.setContent { DiagnosticsScreen(app.captions, onClose = {}) } }
            compose.waitUntil(5_000) { shown() }
            compose.waitUntil(7_000) { onMain.size >= 2 }
            assertEquals("free space was read on the main thread, which then drew nothing", listOf(false, false), onMain.take(2))
        } finally {
            app.captions.freeSpace = freeBefore
        }
    }

    @Test
    fun aLongFailureInDiagnosticsLeavesItsLabelReadableBesideIt() {
        val detail = "could not connect: java.net.ConnectException: failed to connect to /100.64.0.7 (port 8765) after 5000 ms: connection timed out"
        val failed = PipelinePhase.Failed(
            PipelineFailure(PipelineFailure.Kind.EngineUnavailable, detail, EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, detail)),
        )
        val source = object : DiagnosticsSource by app.captions {
            override fun diagnostics(journal: DiagnosticsJournal?) = app.captions.diagnostics(journal).copy(phase = failed)
        }
        compose.runOnUiThread { compose.activity.setContent { DiagnosticsScreen(source, onClose = {}) } }
        val layouts = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText("Failure details", useUnmergedTree = true).performScrollTo().performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        assertEquals("the label was squeezed beside its value", 1, layouts.single().lineCount)
        compose.onNodeWithText(detail, useUnmergedTree = true).assertExists()
    }

    @Test
    fun theLargeTextSettingsHeaderClosesInEnglishAndHebrew() {
        val before = app.settings.current.value.appLanguage
        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        fun shell(command: String): String =
            ParcelFileDescriptor.AutoCloseInputStream(automation.executeShellCommand(command)).bufferedReader().use { it.readText().trim() }

        val fontScale = shell("settings get system font_scale")
        try {
            shell("settings put system font_scale 2.0")
            for ((language, settings, close) in listOf(
                Triple(AppLanguage.English, "Settings", "Close"),
                Triple(AppLanguage.Hebrew, "הגדרות", "סגירה"),
            )) {
                app.settings.change { it.appLanguage = language }
                compose.activityRule.scenario.recreate()
                compose.waitUntil(10_000) { compose.activity.resources.configuration.fontScale == 2f }
                compose.onNodeWithText(settings).assertIsDisplayed().performClick()
                val heading = compose.onNode(hasText(settings) and isHeading()).assertIsDisplayed()
                val layout = mutableListOf<TextLayoutResult>()
                heading.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layout) }
                assertTrue("The Settings heading should fit in $language", !layout.single().hasVisualOverflow)

                compose.onNodeWithText(close).assertIsDisplayed().performClick()
                compose.waitUntil(5_000) { compose.onAllNodes(hasText(settings) and isHeading()).fetchSemanticsNodes().isEmpty() }
                compose.onNodeWithText(settings).assertIsDisplayed()
            }
        } finally {
            app.settings.change { it.appLanguage = before }
            shell(if (fontScale == "null") "settings delete system font_scale" else "settings put system font_scale $fontScale")
        }
    }

    @Test
    fun largeTextSettingsKeepsItsHeaderAndSectionThroughRotation() {
        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        fun shell(command: String): String =
            ParcelFileDescriptor.AutoCloseInputStream(automation.executeShellCommand(command)).bufferedReader().use { it.readText().trim() }

        val settingsBefore = listOf("font_scale", "user_rotation", "accelerometer_rotation")
            .associateWith { shell("settings get system $it") }
        try {
            shell("settings put system font_scale 2.0")
            compose.turnTheScreen(sideways = false)
            compose.waitForTheSystemRebuildAt(2f)
            compose.onNodeWithText("Settings").performClick()
            val section = compose.onNode(hasText("App language") and isHeading(), useUnmergedTree = true)
            section.performScrollTo().assertIsDisplayed()

            val heading = compose.onNode(hasText("Settings") and isHeading())
            for (sideways in listOf(true, false, true, false)) {
                compose.turnTheScreen(sideways = sideways)
                heading.assertExists()
                compose.onAllNodesWithText("Close").assertCountEquals(1)
                section.assertIsDisplayed()
            }
            val close = compose.onNodeWithText("Close").performScrollTo().assertIsDisplayed()
            heading.assertIsDisplayed()
            close.performClick()
            compose.onNodeWithText("Settings").assertIsDisplayed().performClick()
            heading.assertIsDisplayed()
            compose.onNodeWithText("Close").assertIsDisplayed().performClick()
        } finally {
            automation.setRotation(android.app.UiAutomation.ROTATION_UNFREEZE)
            settingsBefore.forEach { (setting, value) ->
                shell(if (value == "null") "settings delete system $setting" else "settings put system $setting $value")
            }
        }
    }

    @Test
    fun largeTextSettingsKeepsItsSectionWhenTheWindowWidthChanges() {
        withLargeTextWindow { resizeTo ->
            val settings = compose.onNodeWithText("Settings")
            settings.performClick()
            val section = compose.onNode(hasText("App language") and isHeading())
            section.performScrollTo().assertIsDisplayed()

            for (width in listOf(360, 600)) {
                resizeTo(width)
                section.assertIsDisplayed()
                compose.onAllNodesWithText("Close").assertCountEquals(1)
            }

            val close = compose.onNodeWithText("Close")
            close.performScrollTo().assertIsDisplayed().performClick()
            settings.assertIsDisplayed().performClick()
            compose.onNode(hasText("Settings") and isHeading()).assertIsDisplayed()
            close.assertIsDisplayed().performClick()
        }
    }

    @Test
    fun settingsCanFindItsTranslatedSectionAfterAWindowResize() {
        val languageBefore = app.settings.current.value.appLanguage
        try {
            app.settings.change { it.appLanguage = AppLanguage.English }
            compose.activityRule.scenario.recreate()
            withLargeTextWindow { resizeTo ->
                compose.onNodeWithText("Settings").performClick()
                compose.onNodeWithContentDescription("App language, English")
                    .performScrollTo().assertIsDisplayed().performClick()
                compose.onNode(hasText("עברית") and hasAnyAncestor(isPopup()))
                    .assertIsDisplayed().performClick()
                resizeTo(360)

                val translatedSection = compose.onNode(hasText("שפת האפליקציה") and isHeading())
                translatedSection.performScrollTo().assertIsDisplayed()
                compose.onNode(hasText("App language") and isHeading()).assertDoesNotExist()
                resizeTo(600)
                translatedSection.assertIsDisplayed()
            }
        } finally {
            app.settings.change { it.appLanguage = languageBefore }
        }
    }

    @Test
    fun restoredSettingsSectionExposesItsHeadingBeforeItsControl() {
        assertRestoredLanguageSectionOrder("Settings", "Close", "App language")
    }

    @Test
    fun restoredHebrewSettingsSectionExposesItsHeadingBeforeItsControl() {
        val languageBefore = app.settings.current.value.appLanguage
        try {
            app.settings.change { it.appLanguage = AppLanguage.Hebrew }
            compose.activityRule.scenario.recreate()
            assertRestoredLanguageSectionOrder("הגדרות", "סגירה", "שפת האפליקציה")
        } finally {
            app.settings.change { it.appLanguage = languageBefore }
        }
    }

    private fun assertRestoredLanguageSectionOrder(settingsLabel: String, closeLabel: String, sectionLabel: String) {
        withLargeTextWindow { resizeTo ->
            val settings = compose.onNodeWithText(settingsLabel)
            val heading = hasText(sectionLabel) and isHeading()
            val choice = hasContentDescription("$sectionLabel, ", substring = true)

            fun assertSectionOrder() {
                compose.onAllNodes(heading).assertCountEquals(1)
                val headingY = compose.onNode(heading).assertIsDisplayed().fetchSemanticsNode().positionInRoot.y
                val choiceY = compose.onNode(choice).assertExists().fetchSemanticsNode().positionInRoot.y
                assertTrue("App language heading at $headingY should precede its control at $choiceY", headingY < choiceY)
            }

            settings.performClick()
            compose.onNode(heading).performScrollTo().assertIsDisplayed()
            resizeTo(360)
            assertSectionOrder()
            resizeTo(600)
            assertSectionOrder()
            resizeTo(360)

            compose.onNodeWithText(closeLabel).performScrollTo().performClick()
            settings.performClick()
            compose.onNode(heading).performScrollTo().assertIsDisplayed()
            assertSectionOrder()
        }
    }

    @Test
    fun reopeningSettingsAfterBackFollowingAResizeStartsAtTheTop() {
        withLargeTextWindow { resizeTo ->
            val settings = compose.onNodeWithText("Settings")
            settings.performClick()
            compose.onNode(hasText("App language") and isHeading()).performScrollTo().assertIsDisplayed()

            resizeTo(360)
            compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
            compose.waitUntil(5_000) { compose.onAllNodesWithText("Close").fetchSemanticsNodes().isEmpty() }
            settings.assertIsDisplayed().performClick()
            compose.onNode(hasText("Settings") and isHeading()).assertIsDisplayed()
            compose.onNodeWithText("Close").assertIsDisplayed().performClick()
        }
    }

    @Test
    fun tracesBackDeliveryWhileSettingsWindowIsResizing() {
        val monitor = ActivityLifecycleMonitorRegistry.getInstance()
        val callbacks = mutableMapOf<Window, Window.Callback>()
        fun trace(message: String) {
            Log.i("SettingsResizeBack", message)
        }
        fun watchWindow(activity: MainActivity) {
            val window = activity.window
            if (window in callbacks) return
            val original = window.callback
            callbacks[window] = original
            val instance = System.identityHashCode(activity)
            window.callback = object : Window.Callback by original {
                override fun dispatchKeyEvent(event: KeyEvent): Boolean {
                    val handled = original.dispatchKeyEvent(event)
                    if (event.keyCode == KeyEvent.KEYCODE_BACK) {
                        trace("activity=$instance keyAction=${event.action} handled=$handled")
                    }
                    return handled
                }

                override fun onWindowFocusChanged(hasFocus: Boolean) {
                    trace("activity=$instance focus=$hasFocus")
                    original.onWindowFocusChanged(hasFocus)
                }
            }
        }
        val lifecycle = ActivityLifecycleCallback { activity, stage ->
            if (activity is MainActivity) {
                trace("activity=${System.identityHashCode(activity)} stage=$stage width=${activity.resources.configuration.screenWidthDp}")
                if (stage == Stage.STARTED) watchWindow(activity)
            }
        }

        withLargeTextWindow(afterSizeChange = { width, shell ->
            if (width == 360) {
                trace("narrow width requested; injecting Back")
                shell("input keyevent KEYCODE_BACK")
            }
        }) { resizeTo ->
            compose.onNodeWithText("Settings").performClick()
            compose.onNode(hasText("App language") and isHeading()).performScrollTo().assertIsDisplayed()
            compose.runOnUiThread {
                watchWindow(compose.activity)
                monitor.addLifecycleCallback(lifecycle)
            }
            try {
                resizeTo(360)
                val closeButtons = compose.onAllNodesWithText("Close")
                val stillOpen = closeButtons.fetchSemanticsNodes().isNotEmpty()
                trace("settings open after immediate Back=$stillOpen")
                if (stillOpen) {
                    compose.runOnUiThread {
                        trace("sending Back to ready activity=${System.identityHashCode(compose.activity)}")
                        compose.activity.onBackPressedDispatcher.onBackPressed()
                    }
                    compose.waitUntil(5_000) { closeButtons.fetchSemanticsNodes().isEmpty() }
                }
            } finally {
                compose.runOnUiThread {
                    monitor.removeLifecycleCallback(lifecycle)
                    callbacks.forEach { (window, original) -> window.callback = original }
                }
            }
        }
    }

    private fun withLargeTextWindow(
        afterSizeChange: (Int, (String) -> String) -> Unit = { _, _ -> },
        test: ((Int) -> Unit) -> Unit,
    ) {
        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        fun shell(command: String): String =
            ParcelFileDescriptor.AutoCloseInputStream(automation.executeShellCommand(command)).bufferedReader().use { it.readText().trim() }

        fun overrideOf(setting: String): String? =
            Regex("Override $setting: (\\S+)").find(shell("wm $setting"))?.groupValues?.get(1)

        fun resizeTo(width: Int) {
            shell("wm size ${width * 2}x1600")
            afterSizeChange(width, ::shell)
            compose.waitUntil(10_000) {
                val configuration = compose.activity.resources.configuration
                configuration.fontScale == 2f && configuration.screenWidthDp == width
            }
        }

        val sizeBefore = overrideOf("size")
        val densityBefore = overrideOf("density")
        val scaleBefore = shell("settings get system font_scale")
        try {
            shell("settings put system font_scale 2.0")
            shell("wm density 320")
            resizeTo(600)
            test(::resizeTo)
        } finally {
            shell("wm size ${sizeBefore ?: "reset"}")
            shell("wm density ${densityBefore ?: "reset"}")
            shell(if (scaleBefore == "null") "settings delete system font_scale" else "settings put system font_scale $scaleBefore")
        }
    }

    @Test
    fun settingsStaysScrollableWhenTheCloudSectionDisappearsDuringRotation() {
        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        fun shell(command: String): String =
            ParcelFileDescriptor.AutoCloseInputStream(automation.executeShellCommand(command)).bufferedReader().use { it.readText().trim() }

        val settingsBefore = listOf("font_scale", "user_rotation", "accelerometer_rotation")
            .associateWith { shell("settings get system $it") }
        val engineBefore = app.settings.current.value.engine
        try {
            app.settings.change { it.engine = TranscriptionEngineKind.Cloud }
            shell("settings put system font_scale 2.0")
            compose.turnTheScreen(sideways = false)
            compose.waitForTheSystemRebuildAt(2f)
            compose.onNodeWithText("Settings").performClick()
            val cloud = compose.onNode(hasText("Cloud transcription") and isHeading(), useUnmergedTree = true)
            cloud.performScrollTo().assertIsDisplayed()

            app.settings.change { it.engine = TranscriptionEngineKind.WhisperKit }
            compose.turnTheScreen(sideways = true)
            compose.waitUntil(5_000) {
                compose.onAllNodes(hasText("Cloud transcription") and isHeading(), useUnmergedTree = true)
                    .fetchSemanticsNodes().isEmpty()
            }
            compose.onNode(hasText("App language") and isHeading()).performScrollTo().assertIsDisplayed()
            compose.onNodeWithText("Close").performScrollTo().assertIsDisplayed().performClick()
            compose.onNodeWithText("Settings").assertIsDisplayed()
        } finally {
            app.settings.change { it.engine = engineBefore }
            automation.setRotation(android.app.UiAutomation.ROTATION_UNFREEZE)
            settingsBefore.forEach { (setting, value) ->
                shell(if (value == "null") "settings delete system $setting" else "settings put system $setting $value")
            }
        }
    }

    @Test
    fun backFromImportantWordsReturnsToTheSameSettingsGroupAtLargeHebrewText() {
        val languageBefore = app.settings.current.value.appLanguage
        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        fun shell(command: String): String =
            ParcelFileDescriptor.AutoCloseInputStream(automation.executeShellCommand(command)).bufferedReader().use { it.readText().trim() }

        val fontScaleBefore = shell("settings get system font_scale")
        try {
            app.settings.change { it.appLanguage = AppLanguage.Hebrew }
            shell("settings put system font_scale 2.0")
            compose.activityRule.scenario.recreate()
            compose.waitUntil(10_000) { compose.activity.resources.configuration.fontScale == 2f }

            val settings = "הגדרות"
            val words = "מילים חשובות"
            compose.onNodeWithText(settings).performClick()
            val wordsRow = compose.onNode(hasText(words) and hasClickAction())
            wordsRow.performScrollTo().assertIsDisplayed()

            val back = compose.onNodeWithText("חזרה")
            val backActions: List<() -> Unit> = listOf(
                { shell("input keyevent KEYCODE_BACK") },
                { back.performClick() },
            )
            for (goBack in backActions) {
                wordsRow.performClick()
                compose.onNode(hasText(words) and isHeading()).assertIsDisplayed()
                back.assertIsDisplayed()
                goBack()
                compose.waitUntil(5_000) { compose.onAllNodes(hasText(settings) and isHeading()).fetchSemanticsNodes().isNotEmpty() }
                compose.onNode(hasText(settings) and isHeading()).assertExists()
                wordsRow.assertIsDisplayed()
            }
        } finally {
            app.settings.change { it.appLanguage = languageBefore }
            shell(if (fontScaleBefore == "null") "settings delete system font_scale" else "settings put system font_scale $fontScaleBefore")
        }
    }

    // In German at the phone's largest text, "Haushaltsgeräusche und mehr"
    // beside "Geräusche zu Hause" left the label one letter to a line.
    @Test
    fun aLongValueInSettingsLeavesTheWordsOfItsLabelWholeAtThePhonesLargestTextInGerman() {
        val language = app.settings.current.value.appLanguage
        val shell = { command: String ->
            ParcelFileDescriptor.AutoCloseInputStream(InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(command)).use { it.readBytes() }
        }
        try {
            app.settings.change { it.appLanguage = AppLanguage.German }
            shell("settings put system font_scale 2.0")
            compose.waitForTheSystemRebuildAt(2f)
            compose.activityRule.scenario.recreate()
            compose.waitUntil(10_000) { compose.activity.resources.configuration.fontScale == 2f }
            compose.onAllNodesWithText("Einstellungen").onFirst().performClick()
            compose.onNodeWithText("Haushaltsgeräusche und mehr", useUnmergedTree = true).performScrollTo()
            val label = "Geräusche zu Hause"
            val layouts = mutableListOf<TextLayoutResult>()
            compose.onNodeWithText(label, useUnmergedTree = true).performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
            val layout = layouts.single()
            val broken = (0 until layout.lineCount - 1).map { layout.getLineEnd(it) }.filter { it in 1 until label.length && !label[it - 1].isWhitespace() && !label[it].isWhitespace() }
            assertTrue("$label broke inside a word at $broken", broken.isEmpty())
        } finally {
            shell("settings put system font_scale 1.0")
            app.settings.change { it.appLanguage = language }
        }
    }

    // In German at the phone's largest text, the alert test's label runs to
    // three lines, and the pill's round ends cut off the letters at its
    // corners: "Testen" lost the top of its T, "gesperrt" the side of its g.
    @Test
    fun aButtonLabelOnSeveralLinesKeepsTheLettersAtItsCornersAtThePhonesLargestTextInGerman() {
        val language = app.settings.current.value.appLanguage
        val shell = { command: String ->
            ParcelFileDescriptor.AutoCloseInputStream(InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(command)).use { it.readBytes() }
        }
        val label = "Testen, ob ein Hinweis ankommt, wenn das Telefon gesperrt ist"
        try {
            app.settings.change {
                it.appLanguage = AppLanguage.German
                it.notifyWhenInBackground = true
            }
            shell("settings put system font_scale 2.0")
            compose.waitForTheSystemRebuildAt(2f)
            compose.activityRule.scenario.recreate()
            compose.waitUntil(10_000) { compose.activity.resources.configuration.fontScale == 2f }
            compose.onAllNodesWithText("Einstellungen").onFirst().performClick()
            compose.onNodeWithText(label, useUnmergedTree = true).performScrollTo()
            // Where they are and how big, not boundsInRoot, which the list's
            // edge trims.
            val place = { node: SemanticsNode -> Rect(node.positionInRoot, node.size.toSize()) }
            val button = place(compose.onNode(hasClickAction() and hasText(label)).fetchSemanticsNode())
            val text = place(compose.onNodeWithText(label, useUnmergedTree = true).fetchSemanticsNode())
            val layouts = mutableListOf<TextLayoutResult>()
            compose.onNodeWithText(label, useUnmergedTree = true).performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
            val layout = layouts.single()
            assertTrue("the label fits on one line here, so this shows nothing", layout.lineCount > 1)
            val outline = TextButtonShape.createOutline(button.size, LayoutDirection.Ltr, Density(compose.activity)) as Outline.Rounded
            val cut = (0 until layout.lineCount).flatMap { line ->
                val top = text.top - button.top + layout.getLineTop(line)
                val bottom = text.top - button.top + layout.getLineBottom(line)
                val left = text.left - button.left + layout.getLineLeft(line)
                val right = text.left - button.left + layout.getLineRight(line)
                listOf(Offset(left, top), Offset(right, top), Offset(left, bottom), Offset(right, bottom))
                    .filterNot { outline.roundRect.contains(it) }
                    .map { "line ${line + 1} at $it" }
            }
            assertTrue("letters cut off at the button's corners: $cut (button ${button.size})", cut.isEmpty())
        } finally {
            shell("settings put system font_scale 1.0")
            app.settings.change { it.appLanguage = language }
        }
    }

    private fun row(label: String, value: String) {
        compose.onNode(hasText(label) and hasText(value)).performScrollTo().assertExists()
    }

    private fun sampleMillis(): Long {
        compose.onNodeWithText("Play a sample").performScrollTo().performClick()
        assertTrue("never spoke", within(10_000) { app.captions.isSpeaking })
        val start = System.currentTimeMillis()
        assertTrue("never finished", within(30_000) { !app.captions.isSpeaking })
        return System.currentTimeMillis() - start
    }

    @Test
    fun inHebrewWithNoHebrewVoiceSettingsSaysSoUnderTheSampleWithAWayToThePhonesVoiceSettings() {
        val before = app.settings.current.value.appLanguage
        assertTrue("the phone's speech engine never answered", within(15_000) { app.captions.voice.installed.value != null })
        try {
            compose.onNodeWithText("Settings").performClick()
            app.settings.change { it.appLanguage = AppLanguage.Hebrew }
            compose.activityRule.scenario.recreate()
            assertTrue("the phone's voices were never looked for again", within(15_000) { !app.captions.voice.isLooking })
            compose.runOnUiThread { app.captions.voice.installed.value = setOf(UILanguage.English) }
            val notice = VoiceNotice.forSettings(UILanguage.Hebrew, setOf(UILanguage.English))!!
            compose.onNodeWithText(notice).performScrollTo().assertIsDisplayed()
            compose.onNodeWithText(VoiceNotice.openSettings()).performScrollTo().assertIsDisplayed()

            compose.runOnUiThread { app.captions.voice.installed.value = setOf(UILanguage.English, UILanguage.Hebrew) }
            compose.waitForIdle()
            compose.onNodeWithText(notice).assertDoesNotExist()
        } finally {
            app.settings.change { it.appLanguage = before }
            compose.activityRule.scenario.recreate()
        }
    }

    @Test
    fun aboutSaysWhoMadeOzenAndItsVersionAndSupportShowsEachAddressAsACodeToScanAndToCopy() {
        val version = app.packageManager.getPackageInfo(app.packageName, 0).versionName!!
        compose.onNodeWithText("Settings").performClick()
        compose.onNode(hasText("Made by") and hasText("Arbel")).performScrollTo().assertIsDisplayed()
        compose.onNode(hasText("Version") and hasText(version)).assertExists()
        compose.onNodeWithText("Privacy policy").assertExists()
        compose.onNodeWithText("Source code on GitHub").assertExists()
        compose.onNodeWithText("Support Ozen (only if you want to)").performScrollTo().performClick()
        compose.onNodeWithText("How to donate").assertExists()
        val clipboard = app.getSystemService(ClipboardManager::class.java)
        for (donation in SupportOzen.addresses) {
            compose.onNodeWithText(donation.address).performScrollTo().assertIsDisplayed()
            val code = compose.onNodeWithTag("qr:${donation.id}").performScrollTo().captureToImage().asAndroidBitmap()
            val pixels = IntArray(code.width * code.height).also { code.getPixels(it, 0, code.width, 0, 0, code.width, code.height) }
            val read = QRCodeReader().decode(BinaryBitmap(HybridBinarizer(RGBLuminanceSource(code.width, code.height, pixels)))).text
            assertEquals(donation.paymentURI, read)
            compose.onNodeWithText("Copy the ${donation.coin} address").performScrollTo().performClick()
            compose.waitForIdle()
            var copied: String? = null
            copied = copiedText()
            assertEquals(donation.address, copied)
            compose.onNodeWithText("Copy the ${donation.coin} address").assertDoesNotExist()
        }
        compose.onNodeWithText("Back").performScrollTo().performClick()
        compose.onNodeWithText("Made by", substring = true).assertExists()
    }

    @Test
    fun aboutCreditsTheWhisperEngineAndSaysOzenIsFreeSoftwareThatKeepsEverythingOnThePhone() {
        compose.onNodeWithText("Settings").performClick()
        compose.onNode(hasText("whisper.cpp (MIT) — Whisper engine") and hasClickAction()).performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Ozen is free, open-source software (AGPL-3.0)", substring = true).performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("all processing happens on the phone and nothing is sent out", substring = true).assertExists()
    }

    @Test
    fun diagnosticsSayHowLoudTheMicrophoneIsNowWhetherSoundsAreListenedForAndHowManyVoicesWereToldApart() {
        var phase: PipelinePhase = PipelinePhase.Listening
        var detecting = true
        var level = 0.42f
        val source = object : DiagnosticsSource by app.captions {
            override fun inputLevelNow() = level

            override fun diagnostics(journal: DiagnosticsJournal?) = app.captions.diagnostics(journal).copy(
                phase = phase,
                inputLevel = 0.42f,
                speakersIdentified = 3,
                stats = PipelineStats().apply {
                    soundDetectionRunning = detecting
                    speakerClustersOpened = 4
                },
            )
        }
        compose.runOnUiThread { compose.activity.setContent { DiagnosticsScreen(source, onClose = {}) } }
        row("Level now", "42%")
        // As on the iPhone, many times a second, not with the rest every two seconds.
        compose.mainClock.autoAdvance = false
        try {
            for (now in listOf(0.77f, 0.05f)) {
                level = now
                compose.mainClock.advanceTimeBy(200)
                val shown = "${(now * 100).roundToInt()}%"
                assertTrue("Level now never showed $shown", compose.onAllNodes(hasText("Level now") and hasText(shown)).fetchSemanticsNodes().isNotEmpty())
            }
        } finally {
            compose.mainClock.autoAdvance = true
        }
        row("Sound detection", "Running")
        row("Speakers identified", "3")
        row("New speakers since the app opened", "4")
        detecting = false
        compose.waitUntil(5_000) { compose.onAllNodes(hasText("Sound detection") and hasText("Stopped")).fetchSemanticsNodes().isNotEmpty() }
        phase = PipelinePhase.Idle
        compose.waitUntil(5_000) { compose.onAllNodes(hasText("Sound detection") and hasText("—")).fetchSemanticsNodes().isNotEmpty() }
    }

    private fun within(millis: Long, condition: () -> Boolean): Boolean {
        val until = System.currentTimeMillis() + millis
        while (System.currentTimeMillis() < until) {
            if (condition()) return true
            Thread.sleep(50)
        }
        return condition()
    }

    private fun hour(title: String, shown: String) =
        compose.onNode(hasText(title) and SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, shown))

    // The app gives a computer HomeServerEngine.DEFAULT_HANDSHAKE_SECONDS
    // to answer and then says so. GitHub's emulator, drawing the progress
    // bar at about two frames a second, was seen still "Checking…" after 30
    // s, so the wait is twelve times the app's own limit, and a failure says
    // whether the app was still checking or had stopped without an answer.
    private fun waitForNoAnswerFromTheComputer() {
        val answer = { compose.onAllNodesWithText("No answer from the computer", substring = true).fetchSemanticsNodes().isNotEmpty() }
        val waitMillis = (HomeServerEngine.DEFAULT_HANDSHAKE_SECONDS * 12_000).toLong()
        try {
            compose.waitUntil(timeoutMillis = waitMillis) { answer() }
        } catch (error: ComposeTimeoutException) {
            val checking = compose.onAllNodes(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "Checking…")).fetchSemanticsNodes().isNotEmpty()
            // A tap that reaches the button saves the typed address first.
            val saved = app.settings.current.value.homeServerAddress
            throw AssertionError("no \"No answer from the computer\" in $waitMillis ms; the app was ${if (checking) "still checking" else "not checking"}, saved address \"$saved\"", error)
        }
    }

    /**
     * Typing raises the keyboard, and while it slides the screen above it
     * moves: a click on a button below the field lands where the button had
     * been and does nothing. The insets read zero as soon as hiding is asked
     * for, and a show asked for by the last field can still arrive after
     * that, so the keyboard has to stay away for a while.
     */
    private fun keyboardAway() {
        val window = compose.activity.window
        val hide = { WindowCompat.getInsetsController(window, window.decorView).hide(WindowInsetsCompat.Type.ime()) }
        compose.runOnUiThread { hide() }
        var awaySince: Long? = null
        compose.waitUntil(10_000) {
            val up = compose.runOnUiThread {
                val shown = (ViewCompat.getRootWindowInsets(window.decorView)?.getInsets(WindowInsetsCompat.Type.ime())?.bottom ?: 0) > 0
                if (shown) hide()
                shown
            }
            val now = SystemClock.uptimeMillis()
            if (up) awaySince = null else if (awaySince == null) awaySince = now
            awaySince?.let { now - it >= 1_000 } == true
        }
        compose.waitForIdle()
    }

    private fun assertReadableOnWhite(text: String) {
        val layouts = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText(text, substring = true).performScrollTo().performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        val colour = layouts.single().layoutInput.style.color
        val ratio = ContrastRatio.ratio(Triple(colour.red.toDouble(), colour.green.toDouble(), colour.blue.toDouble()), colour.alpha.toDouble(), Triple(1.0, 1.0, 1.0))
        assertTrue("$text: $ratio to 1", ratio >= 4.5)
    }

    private companion object {
        const val OLDER_PRINT = "Saved by an older version and not recognized. To fix: “Add speaker” with the same name."
        const val BLOCKED = "Ozen’s notifications are turned off in the phone’s settings, so no alert will arrive when the screen is off."
        const val LOCK_SCREEN_BLOCKED = "Ozen’s notifications are turned off in the phone’s settings, so captions won’t appear on the lock screen."
    }

    // Android lets only the app in focus read the clipboard. On a slow
    // emulator the focus comes a moment after the screen does, and a read
    // before it comes back empty: three of these reads did on GitHub's.
    private fun copiedText(): String? {
        val clipboard = app.getSystemService(ClipboardManager::class.java)
        var text: String? = null
        runCatching { compose.waitUntil(10_000) { compose.runOnUiThread { text = clipboard.primaryClip?.getItemAt(0)?.text?.toString() }; text != null } }
        return text
    }
}
