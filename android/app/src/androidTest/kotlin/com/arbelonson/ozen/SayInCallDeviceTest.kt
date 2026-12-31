package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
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

    private fun show(call: IncomingCall?) {
        compose.runOnUiThread {
            compose.activity.setContent {
                OzenTheme(dark = true) {
                    SayScreen(
                        draft.value, { draft.value = it }, speaking = false, phrases = listOf("One moment"),
                        canSay = { it.isNotBlank() && it.length <= CallTexts.LONGEST_MESSAGE }, onSpeak = { given += it; true }, onStop = {},
                        onAddPhrase = {}, onRemovePhrase = {}, onRestorePhrase = { _, _ -> }, onMovePhrase = { _, _ -> }, onRestorePhrases = {}, phrasesAreDefault = true,
                        look = CaptionTheme.of(DisplayPreferences.Theme.Dark, true, false), captionSize = 30.0, onClose = {}, call = call,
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
}
