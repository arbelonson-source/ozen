package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import com.arbelonson.ozen.core.CallSource
import com.arbelonson.ozen.core.CallText
import com.arbelonson.ozen.core.DisplayPreferences
import com.arbelonson.ozen.core.IncomingCall
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test

class SayInCallDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val languageBefore = Localization.language
    private val given = mutableListOf<String>()
    private val draft = mutableStateOf("")

    @Before
    fun english() { Localization.language = UILanguage.English }

    @After
    fun putBack() { Localization.language = languageBefore }

    private val going = mutableStateOf<IncomingCall?>(null)

    private fun show(call: IncomingCall?, callerHears: Boolean = true) {
        going.value = call
        compose.runOnUiThread {
            compose.activity.setContent {
                OzenTheme(dark = true) {
                    SayScreen(
                        draft.value, { draft.value = it }, speaking = false, phrases = listOf("One moment"),
                        canSay = { it.isNotBlank() && it.length <= CallTexts.LONGEST_MESSAGE }, onSpeak = { given += it; true }, onStop = {},
                        onAddPhrase = {}, onRemovePhrase = {}, onRestorePhrase = { _, _ -> }, onMovePhrase = { _, _ -> }, onRestorePhrases = {}, phrasesAreDefault = true,
                        look = CaptionTheme.of(DisplayPreferences.Theme.Dark, true, false), captionSize = 30.0, onClose = {}, call = going.value, callerHears = callerHears,
                    )
                }
            }
        }
        compose.waitForIdle()
    }

    @Test
    fun inACallByLinkWhatIsTypedIsSentAndTheFieldWaitsForTheNext() {
        show(IncomingCall("a", "Dana"))
        compose.onNodeWithText(CallText.sayTitle).assertIsDisplayed()
        compose.onNodeWithText(CallText.sayNote).assertIsDisplayed()
        compose.onNode(hasSetTextAction()).performTextInput("I am on my way")
        compose.onNodeWithText(CallText.send).performScrollTo().performClick()
        compose.runOnIdle {
            assertEquals(listOf("I am on my way"), given)
            assertEquals("", draft.value)
        }
    }

    @Test
    fun aMessageLongerThanTheCallerCanGetSaysSoAndCannotBeSent() {
        draft.value = "x".repeat(501)
        show(IncomingCall("a", "Dana"))
        compose.onNodeWithText(CallText.tooLong("500")).assertExists()
        compose.onNode(hasText(CallText.send)).assertIsNotEnabled()
    }

    @Test
    fun inAnOrdinaryPhoneCallThePhoneSpeaksAndSaysTheCallerHearsIt() {
        show(IncomingCall("a", source = CallSource.Line, from = "050-1234567"))
        compose.onNodeWithText(CallText.sayNoteLine).assertIsDisplayed()
        assertTrue(compose.onAllNodesWithText(CallText.send).fetchSemanticsNodes().isEmpty())
    }

    private fun shown(text: String) = compose.onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty()

    private fun described(text: String) = compose.onAllNodesWithContentDescription(text).fetchSemanticsNodes().isNotEmpty()

    @Test
    fun theLargeTextButtonSaysSendWhenTheWordsGoToTheCaller() {
        draft.value = "I am on my way"
        show(null)
        compose.onNodeWithText("Full screen, big letters").performScrollTo().performClick()
        compose.waitUntil { shown("Speak") || described("Speak") }
        compose.runOnUiThread { going.value = IncomingCall("a", "Dana") }
        compose.waitUntil(6_000) { shown(CallText.send) || described(CallText.send) }
        assertFalse("still says Speak", shown("Speak") || described("Speak"))
    }

    @Test
    fun aMessageSentToTheCallerCannotBeSaidOutLoudOnceTheyHangUp() {
        draft.value = "The code is 4471"
        show(IncomingCall("a", "Dana"))
        compose.onNodeWithText(CallText.send).performScrollTo().performClick()
        compose.waitUntil { described(CallText.sendAgain("The code is 4471")) }
        compose.runOnUiThread { going.value = null }
        compose.waitForIdle()
        assertFalse(described("Play again: The code is 4471"))
        assertFalse(described(CallText.sendAgain("The code is 4471")))
        assertEquals(listOf("The code is 4471"), given)
    }

    @Test
    fun aTapMeantForSendDoesNothingRightAfterTheCallerHangsUp() {
        draft.value = "The code is 4471"
        show(IncomingCall("a", "Dana"))
        compose.mainClock.autoAdvance = false
        compose.runOnUiThread { going.value = null }
        compose.mainClock.advanceTimeBy(500)
        compose.onNodeWithText("Play").performScrollTo().assertIsNotEnabled()
        compose.mainClock.advanceTimeBy(2_500)
        compose.onNodeWithText("Play").assertIsEnabled()
        compose.mainClock.autoAdvance = true
        assertTrue(given.isEmpty())
    }

    @Test
    fun theHintSaysTheCallerHearsOnlyWhileTheMicrophoneReachesThem() {
        show(IncomingCall("a", source = CallSource.Line, from = "050-1234567"), callerHears = false)
        assertFalse(shown(CallText.sayNoteLine))
        compose.onNodeWithText(CallTexts.callerDoesNotHear).assertIsDisplayed()
    }
}
