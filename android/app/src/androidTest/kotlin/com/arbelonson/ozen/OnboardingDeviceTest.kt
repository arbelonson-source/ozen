package com.arbelonson.ozen

import java.util.Locale
import android.os.LocaleList
import android.Manifest
import android.os.Build
import android.os.ParcelFileDescriptor
import android.view.View
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.text.TextLayoutResult
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AppLanguage
import com.arbelonson.ozen.core.ByteSize
import com.arbelonson.ozen.core.PhoneCheckState
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.PhoneSpeed
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import androidx.activity.compose.setContent

@RunWith(AndroidJUnit4::class)
class OnboardingDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as OzenApplication
    private val before = app.settings.current.value.copy()
    private val notificationsAllowed = AlertNotifier.allowed
    private val modelFiles = ModelFilesAside(app.filesDir)

    private fun alerts() = app.settings.current.value.keywordAlerts.map { it.phrase }

    private fun shown(text: String) = compose.onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty()

    private fun screenKeptOn(): Boolean {
        val dump = instrumentation.uiAutomation.executeShellCommand("dumpsys window windows")
            .let { ParcelFileDescriptor.AutoCloseInputStream(it).bufferedReader().readText() }
        val window = dump.substringAfter("com.arbelonson.ozen/com.arbelonson.ozen.MainActivity}:", "").substringBefore("Window #")
        return window.lineSequence().any { it.trim().startsWith("fl=") && "KEEP_SCREEN_ON" in it }
    }

    @Before
    fun firstLaunch() {
        modelFiles.hold()
        // The app listed the models on the phone when it started; since
        // the Ready page's download note follows that list, it has to
        // see them gone, as on a new phone.
        app.captions.phoneModels.refreshInstalled()
        instrumentation.uiAutomation.grantRuntimePermission(app.packageName, Manifest.permission.RECORD_AUDIO)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            instrumentation.uiAutomation.grantRuntimePermission(app.packageName, Manifest.permission.POST_NOTIFICATIONS)
        }
        AlertNotifier.allowed = { false }
        compose.runOnUiThread {
            app.captions.launchHandled = false
            app.settings.change {
                it.keywordAlerts = emptyList()
                it.vocabulary = emptyList()
                it.engine = TranscriptionEngineKind.WhisperKit
                it.languageCode = "he"
                it.hasCompletedOnboarding = false
                it.phoneModelFile = null
                it.phoneSpeed = PhoneSpeed(1000.0, 4, 1.0)
                it.phoneLiveMeasurement = null
            }
        }
    }

    @After
    fun putBack() {
        modelFiles.putBack()
        app.captions.phoneModels.refreshInstalled()
        AlertNotifier.allowed = notificationsAllowed
        compose.runOnUiThread {
            if (app.captions.pipeline.phase != PipelinePhase.Idle) app.captions.pipeline.stop()
            app.captions.launchHandled = true
        }
        app.settings.change {
            it.keywordAlerts = before.keywordAlerts
            it.vocabulary = before.vocabulary
            it.engine = before.engine
            it.languageCode = before.languageCode
            it.hasCompletedOnboarding = true
            it.phoneModelFile = before.phoneModelFile
            it.takeMeasuredSpeedFrom(before)
            it.whisperModelVariant = before.whisperModelVariant
            it.display = before.display
        }
    }

    @Test
    fun theFirstPageCanSetCaptionSizeWithoutStartingTheMicrophone() {
        val size = compose.onNodeWithContentDescription("Text size")
        val target = if (before.display.fontSize == 46.0) 40f else 46f
        size.performScrollTo().performSemanticsAction(SemanticsActions.SetProgress) { it(target) }
        compose.waitUntil(5_000) { app.settings.current.value.display.fontSize == target.toDouble() }
        compose.onNodeWithText("Next").performClick()
        compose.onNodeWithText("How it works").assertExists()
        compose.runOnIdle {
            assertEquals(target.toDouble(), app.settings.current.value.display.fontSize, 0.0)
            assertEquals(PipelinePhase.Idle, app.captions.pipeline.phase)
        }
    }

    // Older people often set the phone's largest text, and German words are
    // long: "Weiter" broke in the middle beside "Überspringen", and
    // "Hinzufügen" left the name field a few letters wide. The iPhone puts
    // the field above Add at its largest sizes.
    @Test
    fun atTheLargestTextInGermanEachButtonKeepsItsWordWholeAndTheNameFieldItsWidth() {
        val language = app.settings.current.value.appLanguage
        val shell = { command: String -> ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).use { it.readBytes() } }
        try {
            app.settings.change { it.appLanguage = AppLanguage.German }
            shell("settings put system font_scale 2.0")
            compose.waitForTheSystemRebuildAt(2f)
            compose.activityRule.scenario.recreate()
            compose.waitUntil(10_000) { compose.activity.resources.configuration.fontScale == 2f && shown("Weiter") }
            repeat(5) {
                compose.onNodeWithText("Weiter").performClick()
                compose.waitForIdle()
            }
            compose.onNodeWithText("Wenn Sie gerufen werden").assertExists()
            for (label in listOf("Weiter", "Überspringen", "Hinzufügen")) {
                val layouts = mutableListOf<TextLayoutResult>()
                compose.onNodeWithText(label).performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
                assertEquals("$label broke over lines", 1, layouts.single().lineCount)
            }
            val page = compose.onRoot().fetchSemanticsNode().size.width
            val field = compose.onNode(hasSetTextAction()).fetchSemanticsNode().size.width
            assertTrue("the name field was $field of $page wide", field >= page * 0.6f)
        } finally {
            shell("settings put system font_scale 1.0")
            app.settings.change { it.appLanguage = language }
        }
    }

    // The page already makes room for the keyboard; Android also slid the
    // whole window up to the name field, which put the top of the page
    // under the clock and left a band of empty screen over the keyboard.
    @Test
    fun theKeyboardForHerNameMakesRoomWithoutSlidingTheWholeScreenUp() {
        val language = app.settings.current.value.appLanguage
        val shell = { command: String -> ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).use { it.readBytes() } }
        try {
            app.settings.change { it.appLanguage = AppLanguage.German }
            shell("settings put system font_scale 2.0")
            compose.waitForTheSystemRebuildAt(2f)
            compose.activityRule.scenario.recreate()
            compose.waitUntil(10_000) { compose.activity.resources.configuration.fontScale == 2f && shown("Weiter") }
            repeat(5) {
                compose.onNodeWithText("Weiter").performClick()
                compose.waitForIdle()
            }
            val window = compose.activity.window
            val top = {
                compose.runOnUiThread {
                    IntArray(2).also { window.decorView.findViewById<View>(android.R.id.content).getLocationOnScreen(it) }[1]
                }
            }
            // Measured before the keyboard, not taken to be 0: on GitHub's
            // emulator, a phone with a camera cutout, the screen starts 128
            // pixels down, below the status bar, keyboard or not.
            val before = top()
            compose.onNode(hasSetTextAction()).performClick()
            compose.waitUntil(5_000) {
                compose.runOnUiThread { (ViewCompat.getRootWindowInsets(window.decorView)?.getInsets(WindowInsetsCompat.Type.ime())?.bottom ?: 0) > 0 }
            }
            Thread.sleep(1_000)
            assertEquals("the whole screen slid up", before, top())
        } finally {
            shell("settings put system font_scale 1.0")
            app.settings.change { it.appLanguage = language }
        }
    }

    @Test
    fun backInTheWalkthroughGoesToThePageBeforeAndTheScreenReaderHearsWhichPageItIs() {
        val back = { InstrumentationRegistry.getInstrumentation().runOnMainSync { compose.activity.onBackPressedDispatcher.onBackPressed() } }
        compose.onNode(hasContentDescription("1 of 7")).assertExists()
        compose.onNodeWithText("Next").performClick()
        compose.onNodeWithText("Next").performClick()
        compose.onNodeWithText("Which language do people around you speak?").assertExists()
        compose.onNode(hasContentDescription("3 of 7")).assertExists()

        back()
        compose.waitForIdle()
        compose.onNodeWithText("How it works").assertExists()
        compose.onNode(hasContentDescription("2 of 7")).assertExists()
        back()
        compose.waitForIdle()
        compose.onNodeWithText("Live captions for conversation.").assertExists()
        assertFalse("Back left the walkthrough", compose.activity.isFinishing)
    }

    // At the largest text the answers to the phone's questions landed below
    // the screen's edge, and with TalkBack they came in silence: the reason
    // for the notification question was never heard. As on the iPhone.
    @Test
    fun theMicrophonePageSaysWhichAnswerToPickBeforeTheSystemAsksEvenAtTheLargestText() {
        val shell = { command: String -> ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).use { it.readBytes() } }
        val line = "When Android asks, choose “While using the app”. “Only this time” stops sound alerts during the night."
        try {
            shell("settings put system font_scale 2.0")
            compose.waitForTheSystemRebuildAt(2f)
            compose.activityRule.scenario.recreate()
            compose.waitUntil(10_000) { compose.activity.resources.configuration.fontScale == 2f && shown("Next") }
            repeat(4) {
                compose.onNodeWithText("Next").performClick()
                compose.waitForIdle()
            }
            compose.runOnUiThread { compose.activity.microphoneAnswer.value = null }
            compose.waitUntil(5_000) { shown("Approve the microphone") }
            compose.onNodeWithText(line).assertIsDisplayed()
            compose.onNodeWithText("Approve the microphone").assertIsDisplayed()
        } finally {
            shell("settings put system font_scale 1.0")
        }
    }

    @Test
    fun atTheLargestTextEachPermissionAnswerIsBroughtIntoViewAndSaid() {
        val announced = CopyOnWriteArrayList<String>()
        val readerBefore = ScreenReader.isOn
        val announceBefore = ScreenReader.announce
        val shell = { command: String -> ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).use { it.readBytes() } }
        try {
            shell("settings put system font_scale 2.0")
            compose.waitForTheSystemRebuildAt(2f)
            compose.activityRule.scenario.recreate()
            compose.waitUntil(10_000) { compose.activity.resources.configuration.fontScale == 2f && shown("Next") }
            repeat(4) {
                compose.onNodeWithText("Next").performClick()
                compose.waitForIdle()
            }
            compose.runOnUiThread {
                compose.activity.microphoneAnswer.value = null
                compose.activity.notificationsAnswer.value = null
            }
            compose.waitUntil(5_000) { shown("Approve the microphone") }
            ScreenReader.isOn = { true }
            ScreenReader.announce = { _, text -> announced += text }
            compose.runOnUiThread { compose.activity.microphoneAnswer.value = true }
            compose.waitUntil(5_000) { announced.isNotEmpty() }
            compose.onNodeWithText("Approve notifications").assertIsDisplayed()
            compose.runOnUiThread { compose.activity.notificationsAnswer.value = true }
            compose.waitUntil(5_000) { announced.size >= 2 }
            compose.onNodeWithText("✓ Notifications approved").assertIsDisplayed()
            assertEquals(
                listOf(
                    "Microphone approved. One more thing: when the phone is in a pocket or locked, Ozen can notify you about a doorbell, an alarm, or your name.",
                    "Notifications approved",
                ),
                announced.toList(),
            )
        } finally {
            ScreenReader.isOn = readerBefore
            ScreenReader.announce = announceBefore
            shell("settings put system font_scale 1.0")
        }
    }

    @Test
    fun turningAWalkthroughPageTellsTheScreenReaderWhichPageItLandedOnAsOnTheIPhone() {
        val announced = CopyOnWriteArrayList<String>()
        val readerBefore = ScreenReader.isOn
        val announceBefore = ScreenReader.announce
        try {
            ScreenReader.isOn = { true }
            ScreenReader.announce = { _, text -> announced += text }
            compose.onNodeWithText("Next").performClick()
            compose.waitUntil(5_000) { announced.isNotEmpty() }
            compose.onNodeWithText("Next").performClick()
            compose.waitUntil(5_000) { announced.size >= 2 }
            InstrumentationRegistry.getInstrumentation().runOnMainSync { compose.activity.onBackPressedDispatcher.onBackPressed() }
            compose.waitUntil(5_000) { announced.size >= 3 }
            assertEquals(
                listOf("Page 2 of 7: How it works", "Page 3 of 7: Which language do people around you speak?", "Page 2 of 7: How it works"),
                announced.toList(),
            )
        } finally {
            ScreenReader.isOn = readerBefore
            ScreenReader.announce = announceBefore
        }
    }

    @Test
    fun activatingNextInKeyboardModeReachesEveryPageAndKeepsTheDraftName() {
        fun inTouchMode() = compose.runOnUiThread { compose.activity.window.decorView.isInTouchMode }
        val before = inTouchMode()
        try {
            instrumentation.setInTouchMode(false)
            compose.waitUntil(5_000) { !inTouchMode() }
            compose.onNodeWithContentDescription("1 of 7").assertIsDisplayed()
            for (page in 2..7) {
                if (page == 7) {
                    compose.onNodeWithText("Your name").performTextInput("Dana")
                    assertTrue(alerts().isEmpty())
                }
                assertFalse(inTouchMode())
                compose.onNodeWithText("Next").assertIsDisplayed().performSemanticsAction(SemanticsActions.OnClick)
                compose.onNodeWithContentDescription("$page of 7").assertIsDisplayed()
            }
            assertEquals(listOf("Dana"), alerts())
            assertEquals("Dana", app.settings.current.value.vocabulary.first())
            compose.onNodeWithText("Start").assertIsDisplayed().performSemanticsAction(SemanticsActions.OnClick)
            compose.waitUntil(5_000) { app.settings.current.value.hasCompletedOnboarding }
        } finally {
            instrumentation.setInTouchMode(before)
        }
    }

    @Test
    fun aFirstLaunchWalksThroughTheIPhonesPagesKeepsHerNameAndStartBeginsTheCaptions() {
        compose.onNodeWithText("Live captions for conversation.").assertExists()
        compose.onNodeWithText("By default it all happens on the phone.").assertExists()
        compose.onNodeWithText("Next").performClick()
        compose.onNodeWithText("How it works").assertExists()
        compose.onNodeWithText("Next").performClick()

        compose.onNodeWithText("Which language do people around you speak?").assertExists()
        compose.onNodeWithText(UILanguage.Hebrew.spokenName).assertIsSelected()
        compose.onNodeWithText("Next").performClick()

        compose.onNodeWithText("The speech model").assertExists()
        compose.onNodeWithText("Next").performClick()

        compose.onNodeWithText("✓ Microphone approved").assertExists()
        // On a new phone the system's yes is what turns Ozen's notifications on.
        AlertNotifier.allowed = { true }
        compose.onNodeWithText("Approve notifications").performScrollTo().performClick()
        compose.waitUntil(5_000) { shown("✓ Notifications approved") }
        compose.onNodeWithText("Next").performClick()

        compose.onNodeWithText("When you’re called").assertExists()
        compose.onNode(hasText("Grandma") and hasClickAction()).performScrollTo().performClick()
        compose.waitUntil(5_000) { alerts() == listOf("סבתא") }
        compose.onNode(hasText("Grandma") and hasClickAction()).assertIsNotEnabled()
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "Already on the list"))
        compose.onNodeWithText("✓ The phone will vibrate for: Grandma").performScrollTo().assertExists()
        compose.onNodeWithText("Your name").performScrollTo().performTextInput("Dana")
        compose.onNode(hasSetTextAction() and hasText("Dana")).assertExists()
        // The keyboard moves Next as it opens. Tap it above the keyboard, with the draft still in the field.
        val view = compose.activity.window.decorView
        fun keyboardHeight() = compose.runOnUiThread {
            ViewCompat.getRootWindowInsets(view)?.getInsets(WindowInsetsCompat.Type.ime())?.bottom ?: -1
        }
        val next = compose.onNodeWithText("Next")
        compose.waitUntil(5_000) {
            val keyboard = keyboardHeight()
            keyboard > 0 && next.fetchSemanticsNode().boundsInWindow.bottom <= view.height - keyboard
        }
        assertEquals(listOf("סבתא"), alerts())
        next.assertIsDisplayed().performClick()
        compose.onNodeWithContentDescription("7 of 7").assertIsDisplayed()
        compose.waitUntil(5_000) { keyboardHeight() == 0 }
        compose.waitUntil(5_000) { alerts() == listOf("סבתא", "Dana") }
        assertEquals("Dana", app.settings.current.value.vocabulary.first())
        assertFalse("סבתא" in app.settings.current.value.vocabulary)

        compose.onNode(hasText("Spoken language") and hasText(UILanguage.Hebrew.spokenName)).assertExists()
        assertDownloadSummary("Ozen Turbo Hebrew")
        compose.onNodeWithText("Skip").assertDoesNotExist()
        compose.onNodeWithText("Start").performClick()
        compose.waitUntil(5_000) { app.settings.current.value.hasCompletedOnboarding }
        compose.onNodeWithText("History").assertExists()
        compose.waitUntil(10_000) { app.captions.pipeline.phase != PipelinePhase.Idle }
    }

    // Android 13 shows no second dialog after a refusal, so the only way to
    // allow notifications later is the phone's own settings, as on the iPhone.
    @Test
    fun refusedNotificationsOfferAButtonToThePhonesSettingsAndApprovedOnesDoNot() {
        repeat(4) { compose.onNodeWithText("Next").performClick() }
        compose.runOnUiThread {
            compose.activity.microphoneAnswer.value = true
            compose.activity.notificationsAnswer.value = null
        }
        compose.waitUntil(5_000) { shown("Approve notifications") }
        compose.onNodeWithTag("onboarding-open-notification-settings").assertDoesNotExist()
        compose.runOnUiThread { compose.activity.notificationsAnswer.value = false }
        compose.waitUntil(5_000) { shown("No notifications. This can be changed in Settings.") }
        compose.onNodeWithTag("onboarding-open-notification-settings").assertExists()
        compose.onNodeWithText("Open phone settings").assertExists()
        compose.runOnUiThread { compose.activity.notificationsAnswer.value = true }
        compose.waitUntil(5_000) { shown("✓ Notifications approved") }
        compose.onNodeWithTag("onboarding-open-notification-settings").assertDoesNotExist()
    }

    private fun microphonePageAfterARefusal(systemWouldAskAgain: Boolean) {
        repeat(4) { compose.onNodeWithText("Next").performClick() }
        compose.onNodeWithText("✓ Microphone approved").assertExists()
        compose.activity.canAskMicrophoneAgain = { systemWouldAskAgain }
        compose.runOnUiThread { compose.activity.microphoneAnswer.value = false }
        compose.waitUntil(5_000) { !shown("✓ Microphone approved") }
    }

    // Android shows its question once more after a first "Don't allow".
    @Test
    fun aFirstRefusalTheSystemWillAskAboutAgainShowsTheApproveButtonAgainNotBlocked() {
        microphonePageAfterARefusal(systemWouldAskAgain = true)
        compose.onNodeWithText("Approve the microphone").assertExists()
        compose.onNodeWithText("Without a microphone there are no captions.").assertExists()
        compose.onNodeWithText("Open phone settings").assertDoesNotExist()
        compose.onNodeWithText("✕ Microphone blocked").assertDoesNotExist()
    }

    // The second "no" is the same answer as the first; the page must still
    // move on to Settings, or its button would ask a system that no longer asks.
    @Test
    fun aSecondRefusalAfterAskingAgainShowsBlockedAndOpenPhoneSettings() {
        microphonePageAfterARefusal(systemWouldAskAgain = true)
        compose.onNodeWithText("Approve the microphone").assertExists()
        compose.activity.canAskMicrophoneAgain = { false }
        compose.runOnUiThread { compose.activity.microphoneAnswer.value = false }
        compose.waitForIdle()
        compose.onNodeWithText("✕ Microphone blocked").assertExists()
        compose.onNodeWithText("Open phone settings").assertExists()
        compose.onNodeWithText("Approve the microphone").assertDoesNotExist()
    }

    // The same "no" again, but the page turns to blocked with a Settings
    // button: at the largest text it is brought into view and said too.
    @Test
    fun atTheLargestTextASecondRefusalBringsBlockedIntoViewAndSaysIt() {
        val announced = CopyOnWriteArrayList<String>()
        val readerBefore = ScreenReader.isOn
        val announceBefore = ScreenReader.announce
        val shell = { command: String -> ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).use { it.readBytes() } }
        try {
            shell("settings put system font_scale 2.0")
            compose.waitForTheSystemRebuildAt(2f)
            compose.activityRule.scenario.recreate()
            compose.waitUntil(10_000) { compose.activity.resources.configuration.fontScale == 2f && shown("Next") }
            repeat(4) {
                compose.onNodeWithText("Next").performClick()
                compose.waitForIdle()
            }
            compose.activity.canAskMicrophoneAgain = { true }
            compose.runOnUiThread { compose.activity.microphoneAnswer.value = false }
            compose.waitUntil(5_000) { shown("Approve the microphone") }
            ScreenReader.isOn = { true }
            ScreenReader.announce = { _, text -> announced += text }
            compose.activity.canAskMicrophoneAgain = { false }
            compose.runOnUiThread { compose.activity.microphoneAnswer.value = false }
            compose.waitUntil(5_000) { announced.isNotEmpty() }
            compose.onNodeWithText("Open phone settings").assertIsDisplayed()
            assertEquals(
                listOf("Microphone blocked. Without a microphone there are no captions. You can allow microphone access in the phone’s Settings."),
                announced.toList(),
            )
        } finally {
            ScreenReader.isOn = readerBefore
            ScreenReader.announce = announceBefore
            shell("settings put system font_scale 1.0")
        }
    }

    @Test
    fun aRefusalTheSystemWillNotAskAboutAgainShowsBlockedAndOpenPhoneSettings() {
        microphonePageAfterARefusal(systemWouldAskAgain = false)
        compose.onNodeWithText("✕ Microphone blocked").assertExists()
        compose.onNodeWithText("Open phone settings").assertExists()
        compose.onNodeWithText("Approve the microphone").assertDoesNotExist()
    }

    @Test
    fun theWalkthroughAsksWhichLanguagePeopleAroundHerSpeakHebrewUntilSheChoosesAndSkipKeepsTheChoice() {
        compose.onNodeWithText("Next").performClick()
        compose.onNodeWithText("Next").performClick()
        compose.onNodeWithText("Which language do people around you speak?").assertExists()
        compose.onNodeWithText("The captions are written in this language. You can change it anytime in Settings.").performScrollTo().assertExists()
        compose.onNodeWithText("English").performScrollTo().performClick()
        compose.waitUntil(5_000) { app.settings.current.value.languageCode == "en" }
        compose.onNodeWithText("English").assertIsSelected()
        compose.onNodeWithText(UILanguage.Hebrew.spokenName).performScrollTo().assertIsNotSelected()
        compose.onNodeWithText("中文").performScrollTo().performClick()
        compose.waitUntil(5_000) { app.settings.current.value.languageCode == "zh" }
        compose.onNodeWithText("Skip").performClick()
        compose.waitUntil(5_000) { app.settings.current.value.hasCompletedOnboarding }
        assertEquals("zh", app.settings.current.value.languageCode)
    }

    // Whisper barely knows Amharic: picked here, it looked as good as Hebrew
    // until the captions came out mostly wrong.
    @Test
    fun pickingAmharicSaysItsCaptionsAreOftenWrongAndAnotherLanguageTakesThatAway() {
        val note = "Captions in Amharic are often wrong for now. Check anything important with the person speaking."
        compose.onNodeWithText("Next").performClick()
        compose.onNodeWithText("Next").performClick()
        compose.onNodeWithText("Which language do people around you speak?").assertExists()
        assertFalse(shown(note))
        compose.onNodeWithText(UILanguage.Amharic.spokenName).performScrollTo().performClick()
        compose.waitUntil(5_000) { app.settings.current.value.languageCode == "am" }
        compose.onNodeWithText(note).performScrollTo().assertIsDisplayed()
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.LiveRegion, LiveRegionMode.Polite))
        compose.onNodeWithText("English").performScrollTo().performClick()
        compose.waitUntil(5_000) { app.settings.current.value.languageCode == "en" }
        compose.waitUntil(5_000) { !shown(note) }
    }

    @Test
    fun theModelPageForAmharicSaysPhoneModelsCantWriteItInsteadOfPromisingAChosenModel() {
        val note = "Phone models can’t write Amharic well yet. A cloud service that takes Amharic may do better."
        val promise = "It tests how fast this phone is and chooses a model that suits it. You can pick another."
        compose.onNodeWithText("Next").performClick()
        compose.onNodeWithText("Next").performClick()
        compose.onNodeWithText(UILanguage.Amharic.spokenName).performScrollTo().performClick()
        compose.waitUntil(5_000) { app.settings.current.value.languageCode == "am" }
        compose.onNodeWithText("Next").performClick()
        compose.onNodeWithText("The speech model").assertExists()
        assertEquals(1, compose.onAllNodesWithText(note, substring = true).fetchSemanticsNodes().size)
        assertFalse(compose.onAllNodesWithText(promise, substring = true).fetchSemanticsNodes().isNotEmpty())
        compose.onNodeWithText("Keep the recommended model").assertDoesNotExist()
    }

    // The spoken language starts as Hebrew. On an English phone, Skip on the
    // first page ended the walkthrough before the language question, and
    // English speech came out as Hebrew-letter nonsense.
    @Test
    fun onAPhoneInAnotherLanguageSkipBeforeTheLanguageQuestionGoesToIt() {
        assertEquals(UILanguage.English, Localization.language)
        compose.onNodeWithText("Skip").performClick()
        compose.onNodeWithText("Which language do people around you speak?").assertExists()
        assertEquals(false, app.settings.current.value.hasCompletedOnboarding)
        compose.onNodeWithText("Skip").performClick()
        compose.waitUntil(5_000) { app.settings.current.value.hasCompletedOnboarding }
    }

    @Test
    fun onAPhoneInNoneOfTheAppsLanguagesTheFirstSkipShowsHebrewStillSelected() {
        val phone = LocaleList.getDefault()
        try {
            compose.runOnUiThread {
                LocaleList.setDefault(LocaleList(Locale.ITALY))
                app.settings.change { it.phoneSpeed = null }
            }
            compose.waitForIdle()
            compose.onNodeWithText("Skip").performClick()
            compose.onNodeWithText("Which language do people around you speak?").assertExists()
            compose.onNodeWithText(UILanguage.Hebrew.spokenName).performScrollTo().assertIsSelected()
            compose.onNodeWithText("English").performScrollTo().assertIsNotSelected()
            assertEquals("he", app.settings.current.value.languageCode)
            assertEquals(false, app.settings.current.value.hasCompletedOnboarding)
        } finally {
            compose.runOnUiThread { LocaleList.setDefault(phone) }
        }
    }

    @Test
    fun withTheSpokenLanguageMatchingThePhoneSkipEndsTheWalkthroughAtOnce() {
        compose.runOnUiThread { app.settings.change { it.languageCode = "en" } }
        compose.waitForIdle()
        compose.onNodeWithText("Skip").performClick()
        compose.waitUntil(5_000) { app.settings.current.value.hasCompletedOnboarding }
    }

    @Test
    fun theScreenStaysOnThroughTheWalkthroughAndSkipEndsItIntoTheCaptionsAsOnTheIPhone() {
        compose.waitUntil(5_000) { screenKeptOn() }
        compose.onNodeWithText("Next").performClick()
        assertEquals(PipelinePhase.Idle, app.captions.pipeline.phase)
        compose.onNodeWithText("Skip").performClick()
        compose.onNodeWithText("Which language do people around you speak?").assertExists()
        compose.onNodeWithText("Skip").performClick()
        compose.waitUntil(5_000) { app.settings.current.value.hasCompletedOnboarding }
        compose.onNodeWithText("History").assertExists()
        compose.waitUntil(10_000) { app.captions.pipeline.phase != PipelinePhase.Idle }
    }

    // As on the iPhone: with the microphone allowed and nobody having said
    // yes or no to notifications in the walkthrough, captions starting ask
    // for them, or alerts while she is away from the app never arrive.
    // Android kills the app when a permission is taken back, so the phone's
    // answer is played by NotificationAsking here (the test grants the
    // permission itself, which the phone reports as allowed).
    @Test
    fun captionsStartingAskForNotificationsWhenNobodyAnsweredInTheWalkthrough() {
        assertEquals(true, NotificationAsking.answered(compose.activity))
        assertEquals(1, notificationRequestsAfterSkip(answered = null))
    }

    // A refusal Android would still ask about again is her answer.
    @Test
    fun captionsStartingDoNotAskForNotificationsAgainAfterSheRefusedThem() {
        assertEquals(0, notificationRequestsAfterSkip(answered = false))
    }

    private fun notificationRequestsAfterSkip(answered: Boolean?): Int {
        assumeTrue("notifications need no asking before Android 13", Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU)
        val answeredBefore = NotificationAsking.answered
        val askBefore = NotificationAsking.ask
        val awayBefore = app.settings.current.value.notifyWhenInBackground
        val asked = AtomicInteger()
        try {
            NotificationAsking.answered = { answered }
            NotificationAsking.ask = { asked.incrementAndGet() }
            app.settings.change { it.notifyWhenInBackground = true }
            compose.onNodeWithText("Next").performClick()
            compose.onNodeWithText("Skip").performClick()
            compose.onNodeWithText("Which language do people around you speak?").assertExists()
            compose.onNodeWithText("Skip").performClick()
            compose.waitUntil(10_000) { app.captions.pipeline.phase != PipelinePhase.Idle }
            compose.waitForIdle()
            return asked.get()
        } finally {
            NotificationAsking.answered = answeredBefore
            NotificationAsking.ask = askBefore
            app.settings.change { it.notifyWhenInBackground = awayBefore }
        }
    }

    @Test
    fun theReadyPageSaysTheFirstStartDownloadsTheModelForALanguageWhoseModelTheAppDownloads() {
        compose.onNodeWithText("Next").performClick()
        compose.onNodeWithText("Next").performClick()
        compose.onNodeWithText("English").performScrollTo().performClick()
        compose.waitUntil(5_000) { app.settings.current.value.languageCode == "en" }
        repeat(4) { compose.onNodeWithText("Next").performClick() }
        compose.onNode(hasText("Spoken language") and hasText("English")).assertExists()
        assertDownloadSummary("Turbo")
    }

    // The pager may retain the same permission button on the earlier microphone page.
    private fun summaryMicrophoneAction(label: String) =
        compose.onNode(hasTestTag("onboarding-summary-microphone") and hasText(label) and hasClickAction())

    @Test
    fun doneAfterRefusingTheMicrophoneWaitsForAnExplicitStart() {
        microphonePageAfterARefusal(systemWouldAskAgain = true)
        repeat(2) { compose.onNodeWithText("Next").performClick() }
        summaryMicrophoneAction("Approve the microphone").assertExists()
        compose.runOnIdle { assertTrue(app.captions.firstAppearancePending()) }
        compose.onNodeWithText("Done").performClick()
        compose.waitUntil(5_000) { app.settings.current.value.hasCompletedOnboarding && shown("History") }
        compose.runOnIdle {
            assertFalse(app.captions.firstAppearancePending())
            assertEquals(PipelinePhase.Idle, app.captions.pipeline.phase)
        }
        compose.onNodeWithTag(STATUS_BUTTON).assert(hasText("Start")).assert(androidx.compose.ui.test.hasContentDescription("Start captions")).performClick()
        compose.waitUntil(10_000) { app.captions.pipeline.phase != PipelinePhase.Idle }
    }

    @Test
    fun theLastPageAnnouncesASecondMicrophoneRefusalAndApprovalInSettings() {
        val announced = CopyOnWriteArrayList<String>()
        val readerBefore = ScreenReader.isOn
        val announceBefore = ScreenReader.announce
        val askBefore = compose.activity.canAskMicrophoneAgain
        try {
            microphonePageAfterARefusal(systemWouldAskAgain = true)
            repeat(2) { compose.onNodeWithText("Next").performClick() }
            summaryMicrophoneAction("Approve the microphone").assertExists()
            compose.runOnIdle {
                ScreenReader.isOn = { true }
                ScreenReader.announce = { _, text -> announced += text }
                compose.activity.canAskMicrophoneAgain = { false }
                compose.activity.microphoneAnswer.value = false
            }
            summaryMicrophoneAction("Open phone settings").performScrollTo().assertIsDisplayed()
            val blocked = "Microphone blocked. Without a microphone there are no captions. You can allow microphone access in the phone’s Settings."
            compose.runOnIdle {
                assertEquals(listOf(blocked), announced.toList())
                compose.activity.microphoneAnswer.value = true
            }
            compose.onNodeWithText("Start").assertIsDisplayed()
            compose.runOnIdle { assertEquals(listOf(blocked, "Microphone approved"), announced.toList()) }
        } finally {
            ScreenReader.isOn = readerBefore
            ScreenReader.announce = announceBefore
            compose.activity.canAskMicrophoneAgain = askBefore
        }
    }

    @Test
    fun deniedMicrophoneOnTheLastPageOffersSettingsAndShowsTheDownloadAfterApproval() {
        microphonePageAfterARefusal(systemWouldAskAgain = false)
        repeat(2) { compose.onNodeWithText("Next").performClick() }
        compose.onNodeWithText("No microphone access").assertExists()
        summaryMicrophoneAction("Open phone settings").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Ready").assertDoesNotExist()
        compose.onNodeWithText("Start").assertDoesNotExist()
        compose.onNodeWithText("Done").assertIsDisplayed()
        compose.runOnUiThread { compose.activity.microphoneAnswer.value = true }
        compose.waitUntil(5_000) { shown("Almost ready") }
        summaryMicrophoneAction("Open phone settings").assertDoesNotExist()
        compose.onNodeWithTag("onboarding-summary-microphone").assertDoesNotExist()
        compose.onNodeWithText("Start").assertIsDisplayed()
        assertDownloadSummary("Ozen Turbo Hebrew")
    }

    @Test
    fun anInstalledModelIsNotOfferedForDownloadOnTheLastPage() {
        val models = FakePhoneModels(app.settings)
        models.installed.value = setOf(PhoneModelCatalog.OZEN_HEBREW_FILE)
        showTheWalkthroughWith(models, microphone = true)
        repeat(6) { compose.onNodeWithText("Next").performClick() }
        compose.onNodeWithText("Ready").assertExists()
        compose.onNode(hasText("The speech model") and hasText("Ozen Turbo Hebrew") and hasText("Already on the phone")).assertExists()
        compose.onNodeWithText("Selected · downloads when captions start").assertDoesNotExist()
        compose.onNodeWithText("Download of", substring = true).assertDoesNotExist()
    }

    private fun toTheModelPage() {
        repeat(3) { compose.onNodeWithText("Next").performClick() }
        compose.onNodeWithText("The speech model").assertExists()
    }

    @Test
    fun theModelPageListsTheModelsOfTheSpokenLanguageAndAChoiceIsKept() {
        toTheModelPage()
        compose.onNodeWithText("Test this phone again").assertExists()
        for (model in PhoneModelCatalog.offered(UILanguage.Hebrew)) {
            compose.onNodeWithTag("phone-model-" + model.file).performScrollTo().assertExists()
        }
        compose.onNodeWithTag("phone-model-ggml-ozen-a3-q5_0.bin").assertIsSelected()
        compose.onNodeWithTag("phone-model-ggml-small-q5_1.bin").performScrollTo().performClick()
        compose.waitUntil(5_000) { app.settings.current.value.phoneModelFile == "ggml-small-q5_1.bin" }
        compose.onNodeWithTag("phone-model-ggml-small-q5_1.bin").assertIsSelected()
        compose.onNodeWithText("Next").performClick()
        compose.onNodeWithText("Next").performClick()
        compose.onNodeWithText("Next").performClick()
        assertDownloadSummary("Small", 190_085_487)
        assertEquals("small", app.settings.current.value.whisperModelVariant)
    }

    @Test
    fun skippingFromTheModelPageKeepsTheRecommendedModel() {
        toTheModelPage()
        compose.onNodeWithText("Skip").performClick()
        compose.waitUntil(5_000) { app.settings.current.value.hasCompletedOnboarding }
        assertEquals(null, app.settings.current.value.phoneModelFile)
        assertEquals("ggml-ozen-a3-q5_0.bin", app.settings.current.value.phoneModel.file)
    }

    @Test
    fun withoutAMeasurementThePageTestsThePhoneByItselfAndDoesNotLeaveTurboOnASlowOne() {
        compose.runOnUiThread { app.settings.change { it.phoneSpeed = null } }
        toTheModelPage()
        compose.waitUntil(40_000) { app.settings.current.value.phoneSpeed != null }
        val speed = app.settings.current.value.phoneSpeed!!.gflops
        val expected = com.arbelonson.ozen.core.PhoneModelEstimate.recommend(UILanguage.Hebrew, speed)
        compose.waitUntil(10_000) { app.settings.current.value.phoneModel.file == expected.file }
        compose.onNodeWithText("Test this phone again").assertExists()
        compose.onNodeWithTag("phone-model-" + expected.file).performScrollTo().assertIsSelected()
    }

    private fun showTheWalkthroughWith(models: FakePhoneModels, microphone: Boolean? = null, visible: () -> Boolean = { true }, onFinish: () -> Unit = {}) {
        compose.runOnUiThread {
            compose.activity.setContent {
                val holder = androidx.compose.runtime.saveable.rememberSaveableStateHolder()
                if (visible()) holder.SaveableStateProvider("setup") {
                    val settings by app.settings.current.collectAsState()
                    OnboardingScreen(
                        settings = settings,
                        microphone = microphone,
                        notifications = null,
                        microphoneCanAskAgain = false,
                        onApproveMicrophone = {},
                        onApproveNotifications = {},
                        onOpenPhoneSettings = {},
                        onOpenNotificationSettings = {},
                        onSpokenLanguage = {},
                        phoneModels = models,
                        onAddName = {},
                        onAddAlert = {},
                        onFinish = onFinish,
                        onFontSize = {},
                    )
                }
            }
        }
    }

    @Test
    fun skippingSurvivesRestoringTheScreenDuringThePhoneCheck() {
        app.settings.change {
            it.phoneSpeed = null
            it.languageCode = "en"
        }
        val models = FakePhoneModels(app.settings)
        models.checkRuns = true
        val finished = AtomicInteger()
        val visible = androidx.compose.runtime.mutableStateOf(true)
        showTheWalkthroughWith(models, visible = { visible.value }) { finished.incrementAndGet() }
        compose.onNodeWithText("Skip").performClick()
        compose.waitUntil(5_000) { models.check.value is PhoneCheckState.Running }
        compose.runOnIdle { visible.value = false }
        compose.onNodeWithText("Skip").assertDoesNotExist()
        compose.runOnIdle { visible.value = true }
        compose.onNodeWithText("Skip").assertIsNotEnabled()
        assertEquals(0, finished.get())
        compose.runOnIdle { models.check.value = PhoneCheckState.Idle }
        compose.waitUntil(5_000) { finished.get() > 0 }
        compose.waitForIdle()
        assertEquals(1, finished.get())
        assertEquals(listOf(true), models.checks.toList())
    }

    // Only the model page ran the phone check, so Skip before it left a
    // phone too weak for the default model with that model, as the iPhone
    // did before it checked on every way out of the walkthrough.
    @Test
    fun skippingTheWalkthroughChecksANeverCheckedPhoneBeforeFinishingAsOnTheIPhone() {
        // Spoken as the phone's own language, Skip finishes from the first
        // page. A turn to the language page builds the model page beside
        // it, and that page asks for the check by itself.
        app.settings.change {
            it.phoneSpeed = null
            it.languageCode = "en"
        }
        val models = FakePhoneModels(app.settings)
        models.checkRuns = true
        val finished = AtomicInteger()
        showTheWalkthroughWith(models) { finished.incrementAndGet() }
        compose.onNodeWithText("Skip").performClick()
        compose.waitUntil(5_000) { models.checks.isNotEmpty() }
        compose.waitForIdle()
        assertEquals(listOf(true), models.checks.toList())
        assertEquals("finished before the phone check", 0, finished.get())
        compose.onNodeWithText("Testing this phone… 0%").assertExists()
        compose.onNodeWithText("Next").assertIsNotEnabled()
        compose.onNodeWithText("Skip").assertIsNotEnabled()
        compose.onNodeWithText("Skip").performClick()
        compose.waitForIdle()
        assertEquals("a second tap asked again", listOf(true), models.checks.toList())

        compose.runOnUiThread { models.check.value = PhoneCheckState.Idle }
        compose.waitUntil(5_000) { finished.get() > 0 }
        compose.waitForIdle()
        assertEquals(1, finished.get())
    }

    @Test
    fun skippingTheWalkthroughOnAPhoneCheckedOnlyOnAnotherPhoneChecksThisOne() {
        app.settings.change {
            it.phoneSpeed = PhoneSpeed(gflops = 50.0, threads = 4, measuredAt = 1_000.0, device = "another phone")
            it.languageCode = "en"
        }
        val models = FakePhoneModels(app.settings)
        models.checkRuns = true
        val finished = AtomicInteger()
        showTheWalkthroughWith(models) { finished.incrementAndGet() }
        compose.onNodeWithText("Skip").performClick()
        compose.waitUntil(5_000) { models.checks.isNotEmpty() }
        compose.waitForIdle()
        assertEquals("the other phone's check counted for this one", listOf(true), models.checks.toList())
        assertEquals("finished before the phone check", 0, finished.get())

        compose.runOnUiThread { models.check.value = PhoneCheckState.Idle }
        compose.waitUntil(5_000) { finished.get() > 0 }
        assertEquals(1, finished.get())
    }

    @Test
    fun withCaptionsFromTheHomeComputerThereIsNoModelPageAndSkipDoesNotTestThePhone() {
        app.settings.change {
            it.phoneSpeed = null
            it.languageCode = "en"
            it.engine = TranscriptionEngineKind.HomeServer
        }
        val models = FakePhoneModels(app.settings)
        models.checkRuns = true
        val finished = AtomicInteger()
        showTheWalkthroughWith(models) { finished.incrementAndGet() }
        compose.onNodeWithContentDescription("1 of 6").assertExists()
        repeat(3) { compose.onNodeWithText("Next").performClick() }
        compose.onNodeWithText("The microphone").assertExists()
        compose.onNodeWithText("The speech model").assertDoesNotExist()
        compose.onNodeWithText("Skip").performClick()
        compose.waitUntil(5_000) { finished.get() > 0 }
        assertTrue("tested the phone for the home computer", models.checks.isEmpty())
    }

    @Test
    fun skippingTheWalkthroughOnAPhoneAlreadyCheckedFinishesAtOnce() {
        app.settings.change { it.phoneSpeed = PhoneSpeed(gflops = 50.0, threads = 4, measuredAt = 1_000.0) }
        val models = FakePhoneModels(app.settings)
        models.checkRuns = true
        val finished = AtomicInteger()
        showTheWalkthroughWith(models) { finished.incrementAndGet() }
        compose.onNodeWithText("Skip").performClick()
        compose.waitForIdle()
        if (finished.get() == 0) compose.onNodeWithText("Skip").performClick()
        compose.waitUntil(5_000) { finished.get() > 0 }
        assertTrue("checked a phone already checked", models.checks.isEmpty())
    }

    @Test
    fun theModelPageSaysThereIsNotEnoughRoomForTheChosenModelWithTheSizeAndStopsOnceItFits() {
        val models = FakePhoneModels(app.settings)
        models.missing["ggml-small-q5_1.bin"] = 1_234
        showTheWalkthroughWith(models)
        toTheModelPage()
        val line = "Not enough room on the phone for this model. ${ByteSize.text(1_234_000_000L)} more needs to be freed up."
        compose.onNodeWithTag("model-page-room").assertDoesNotExist()
        compose.onNodeWithTag("phone-model-ggml-small-q5_1.bin").performScrollTo().performClick()
        compose.waitUntil(5_000) { shown(line) }
        compose.onNodeWithTag("phone-model-ggml-base-q5_1.bin").performScrollTo().performClick()
        compose.waitUntil(5_000) { !shown(line) }
        compose.onNodeWithTag("model-page-room").assertDoesNotExist()
    }

    @Test
    fun keepTheRecommendedModelStaysOnThePageWhenThereIsNoRoomToDownloadIt() {
        val models = FakePhoneModels(app.settings)
        showTheWalkthroughWith(models)
        toTheModelPage()
        val recommended = recommendedPhoneModel(UILanguage.Hebrew, app.settings.current.value.effectiveGflops, models.totalMemoryBytes).file
        models.noRoomFor[recommended] = 321
        compose.onNodeWithTag("model-page-keep").performScrollTo().performClick()
        compose.waitUntil(5_000) { shown("There is no room to download it. Free up 321 MB more.") }
        compose.waitForIdle()
        compose.onNodeWithContentDescription("4 of 7").assertExists()
        compose.onNodeWithContentDescription("5 of 7").assertDoesNotExist()
    }

    // Before the test lands there is no speed figure, and the tap used to
    // choose by memory alone and count as the person's own pick: a slow
    // 2 GB phone then kept a 574 MB model the test would have ruled out.
    @Test
    fun keepTheRecommendedModelDuringThePhoneTestLeavesTheChoiceToTheTestAndMovesOn() {
        compose.runOnUiThread { app.settings.change { it.phoneSpeed = null } }
        val models = FakePhoneModels(app.settings)
        models.checkRuns = true
        showTheWalkthroughWith(models)
        toTheModelPage()
        compose.waitUntil(5_000) { models.check.value is PhoneCheckState.Running }
        compose.onNodeWithTag("model-page-keep").performScrollTo().performClick()
        compose.waitUntil(5_000) { compose.onAllNodesWithContentDescription("5 of 7").fetchSemanticsNodes().isNotEmpty() }
        assertEquals("Keep chose a model before the phone test said which", emptyList<Pair<String, Boolean>>(), models.chosen.toList())
    }

    // With settings moved from a slower phone and no test taken here yet,
    // Keep chose the model that suited the old phone.
    @Test
    fun keepTheRecommendedModelIgnoresASpeedMeasuredOnAnotherPhone() {
        app.settings.change { it.phoneSpeed = PhoneSpeed(gflops = 20.0, threads = 4, measuredAt = 1_000.0, device = "another phone") }
        val models = FakePhoneModels(app.settings)
        showTheWalkthroughWith(models)
        toTheModelPage()
        val untested = recommendedPhoneModel(UILanguage.Hebrew, null, models.totalMemoryBytes).file
        assertNotEquals(untested, recommendedPhoneModel(UILanguage.Hebrew, 20.0, models.totalMemoryBytes).file)
        compose.onNodeWithTag("model-page-keep").performScrollTo().performClick()
        compose.waitUntil(5_000) { models.chosen.isNotEmpty() }
        assertEquals("Keep chose by the other phone's speed", untested to false, models.chosen.last())
    }

    @Test
    fun keepTheRecommendedModelChoosesItAgainAndMovesToTheNextPage() {
        val models = FakePhoneModels(app.settings)
        showTheWalkthroughWith(models)
        toTheModelPage()
        val recommended = recommendedPhoneModel(UILanguage.Hebrew, app.settings.current.value.effectiveGflops, models.totalMemoryBytes).file
        val other = PhoneModelCatalog.offered(UILanguage.Hebrew).first { it.file != recommended }.file
        compose.onNodeWithTag("phone-model-$other").performScrollTo().performClick()
        compose.waitUntil(5_000) { models.chosen.contains(other to true) }
        compose.onNodeWithContentDescription("4 of 7").assertExists()
        compose.onNodeWithTag("model-page-keep").performScrollTo().performClick()
        compose.waitUntil(5_000) { models.chosen.last() == recommended to false }
        compose.waitUntil(5_000) { compose.onAllNodesWithContentDescription("5 of 7").fetchSemanticsNodes().isNotEmpty() }
    }

    private fun assertDownloadSummary(model: String, bytes: Long = 574_041_195) {
        compose.onNodeWithText("Almost ready").assertExists()
        compose.onNodeWithText("Ready").assertDoesNotExist()
        // The pager can retain the picker, whose selected button also has the model and size.
        compose.onNode(hasText("The speech model") and hasText(model) and hasText("Download of ${ByteSize.text(bytes)}"))
            .assert(hasText("Selected · downloads when captions start"))
        compose.onNodeWithText("Selected · downloads when captions start").assertExists()
        compose.onNodeWithText("It can take a few minutes", substring = true).assertExists()
        compose.onNodeWithText("starts instantly", substring = true).assertDoesNotExist()
    }
}
