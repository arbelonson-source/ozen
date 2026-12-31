package com.arbelonson.ozen

import android.os.ParcelFileDescriptor
import android.view.WindowManager
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performKeyInput
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.pressKey
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.test.platform.app.InstrumentationRegistry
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
    private val typedIn = mutableStateOf<String?>(null)

    private fun show(call: IncomingCall?, callerHears: Boolean = true) {
        going.value = call
        compose.runOnUiThread {
            compose.activity.setContent {
                OzenTheme(dark = true) {
                    SayScreen(
                        draft.value, { typedIn.value = TypedDraft.call(draft.value, it, typedIn.value, now = going.value?.id); draft.value = it }, speaking = false, phrases = listOf("One moment"),
                        canSay = { it.isNotBlank() && it.length <= CallTexts.LONGEST_MESSAGE }, onSpeak = { given += it; true }, onStop = {},
                        onAddPhrase = {}, onRemovePhrase = {}, onRestorePhrase = { _, _ -> }, onMovePhrase = { _, _ -> }, onRestorePhrases = {}, phrasesAreDefault = true,
                        look = CaptionTheme.of(DisplayPreferences.Theme.Dark, true, false), captionSize = 30.0, onClose = {}, call = going.value, callerHears = callerHears, typedIn = typedIn.value,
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
    fun whatWasTypedInOneCallIsNotSentToTheNextCaller() {
        show(IncomingCall("a", "Dana"))
        compose.onNode(hasSetTextAction()).performTextInput("The code is 4471")
        compose.waitUntil { typedIn.value == "a" }
        compose.runOnUiThread { going.value = IncomingCall("b", "Noa") }
        compose.waitUntil(6_000) { shown(CallText.writtenInEndedCall) }
        compose.mainClock.advanceTimeBy(3_000)
        compose.onNodeWithText(CallText.send).performScrollTo().assertIsNotEnabled()
        compose.onNode(hasSetTextAction()).performImeAction()
        compose.waitForIdle()
        assertTrue("it went to Noa: $given", given.isEmpty())
        assertEquals("The code is 4471", draft.value)
        compose.onNode(hasSetTextAction()).performTextInput(", Noa")
        compose.waitUntil { !shown(CallText.writtenInEndedCall) }
        compose.onNodeWithText(CallText.send).performScrollTo().performClick()
        compose.waitUntil { given.isNotEmpty() }
        assertTrue("4471" in given.single() && "Noa" in given.single())
    }

    @Test
    fun whatWasTypedInAnOrdinaryPhoneCallIsNotSaidToTheNextCaller() {
        show(IncomingCall("a", source = CallSource.Line, from = "050-1234567"))
        compose.onNode(hasSetTextAction()).performTextInput("The code is 4471")
        compose.onNodeWithText("Play").performScrollTo().performClick()
        compose.waitUntil { described("Play again: The code is 4471") }
        compose.runOnUiThread { going.value = IncomingCall("b", source = CallSource.Line, from = "050-7654321") }
        compose.waitUntil(6_000) { shown(CallText.writtenInEndedCall) }
        compose.onNodeWithText("Play").performScrollTo().assertIsNotEnabled()
        assertFalse("one tap would say it to the next caller", described("Play again: The code is 4471"))
        compose.runOnUiThread { going.value = null }
        compose.waitUntil(6_000) { !shown(CallText.writtenInEndedCall) }
        compose.onNodeWithText("Play").performScrollTo().assertIsEnabled()
        assertEquals(1, given.size)
    }

    /** The key as most keyboards send it, as a few do, and a real keyboard's. */
    private val keys = mapOf<String, () -> Unit>(
        "the keyboard's Send" to { compose.onNode(hasSetTextAction()).performImeAction() },
        "a new line for it" to { compose.onNode(hasSetTextAction()).performTextInput("\n") },
        "Enter on a real keyboard" to { compose.onNode(hasSetTextAction()).performKeyInput { pressKey(Key.Enter) } },
    )

    @Test
    fun theKeyboardsKeyDoesWhatTheButtonDoesAndNeverMakesANewLine() {
        val dana = IncomingCall("a", "Dana")
        for ((what, press) in keys) for (call in listOf(null, dana, IncomingCall("l", source = CallSource.Line, from = "050-1234567"))) {
            val where = "$what, ${call?.source ?: "no call"}"
            given.clear()
            draft.value = ""
            typedIn.value = null
            show(call)
            compose.mainClock.advanceTimeBy(3_000)
            compose.onNode(hasSetTextAction()).performClick()
            compose.onNode(hasSetTextAction()).performTextInput("On my way")
            press()
            compose.waitForIdle()
            assertEquals(where, listOf("On my way"), given)
            assertEquals(where, if (call == dana) "" else "On my way", draft.value)
        }
    }

    @Test
    fun whereTheButtonIsBlockedTheKeyboardsKeyIsBlockedToo() {
        for ((what, press) in keys) for (source in listOf(CallSource.Link, CallSource.Line)) {
            val where = "$what, $source"
            given.clear()
            draft.value = ""
            show(IncomingCall("a", source = source, from = "050-1234567"))
            compose.mainClock.advanceTimeBy(3_000)
            compose.onNode(hasSetTextAction()).performClick()
            compose.onNode(hasSetTextAction()).performTextInput("The code is 4471")
            compose.runOnUiThread { going.value = IncomingCall("b", source = source, from = "050-7654321") }
            compose.waitUntil(6_000) { shown(CallText.writtenInEndedCall) }
            compose.mainClock.advanceTimeBy(3_000)
            repeat(2) { press() }
            compose.onNode(hasSetTextAction()).performTextInput(" ")
            press()
            compose.waitForIdle()
            assertTrue("$where: the next caller got $given", given.isEmpty())
            assertEquals(where, "The code is 4471", draft.value.trim())
            assertFalse("$where: a new line", '\n' in draft.value)
            assertTrue("$where: no word about why", shown(CallText.writtenInEndedCall))
        }
    }

    @Test
    fun aTapMeantForSendDoesNothingRightAfterTheCallerHangsUp() {
        draft.value = "The code is 4471"
        show(IncomingCall("a", "Dana"))
        compose.mainClock.autoAdvance = false
        compose.runOnUiThread { going.value = null }
        compose.mainClock.advanceTimeBy(500)
        compose.onNodeWithText("Play").performScrollTo().assertIsNotEnabled()
        compose.onNode(hasSetTextAction()).performImeAction()
        assertTrue("the key said it in the room: $given", given.isEmpty())
        compose.mainClock.advanceTimeBy(2_500)
        compose.onNodeWithText("Play").assertIsEnabled()
        compose.mainClock.autoAdvance = true
        assertTrue(given.isEmpty())
    }

    @Test
    fun theHintSaysTheCallerHearsOnlyWhileTheMicrophoneReachesThem() {
        show(IncomingCall("a", source = CallSource.Line, from = "050-1234567"), callerHears = false)
        assertFalse(shown(CallText.sayNoteLine))
        compose.onNodeWithText(CallText.sayNoteLineMuted).assertIsDisplayed()
    }

    private fun shell(command: String) = ParcelFileDescriptor.AutoCloseInputStream(InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(command)).use { it.readBytes() }

    private fun onScreen(size: String, body: () -> Unit) {
        try {
            shell("wm size $size")
            shell("wm density 320")
            Thread.sleep(1_500)
            body()
        } finally {
            shell("wm size reset")
            shell("wm density reset")
        }
    }

    private val shownCall = mutableStateOf<CallScreen>(CallScreen.None)

    /** The typing screen under the call's card as the app shows them, with the lowest [keyboard] of the window taken by one. */
    private fun showUnderTheCall(font: Float, keyboard: Dp) {
        compose.runOnUiThread {
            // The phone's own keyboard would take room on top of the pretended one.
            compose.activity.window.addFlags(WindowManager.LayoutParams.FLAG_ALT_FOCUSABLE_IM)
            compose.activity.setContent {}
        }
        compose.waitForIdle()
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, font)) {
                    OzenTheme(dark = true) {
                        val low = callRoomIsLow(with(LocalDensity.current) { LocalWindowInfo.current.containerSize.height.toDp() } - keyboard)
                        Box(Modifier.padding(bottom = keyboard).consumeWindowInsets(PaddingValues(bottom = keyboard))) {
                            CallLayout(shownCall.value, Color.Black, 0, card = { shown ->
                                CallCardText(low) {
                                    when (shown) {
                                        is CallScreen.Talking -> CallBar(shown.call, 0.0, muted = false, microphoneOn = true, callerUnheard = false, roomIsSilent = false, nobodySpeaks = true, endsSoon = true, aloud = false, onMute = {}, onAloud = {}, onHangUp = {}, low = low, now = { 151.0 })
                                        is CallScreen.Over -> CallOverCard(shown, onNewLink = null, onClose = {})
                                        else -> Unit
                                    }
                                }
                            }) {
                                SayScreen(
                                    draft.value, { draft.value = it }, speaking = false, phrases = listOf("One moment"), canSay = { it.isNotBlank() }, onSpeak = { given += it; true }, onStop = {},
                                    onAddPhrase = {}, onRemovePhrase = {}, onRestorePhrase = { _, _ -> }, onMovePhrase = { _, _ -> }, onRestorePhrases = {}, phrasesAreDefault = true,
                                    look = CaptionTheme.of(DisplayPreferences.Theme.Dark, true, false), captionSize = 30.0, onClose = { closed += 1 }, call = (shownCall.value as? CallScreen.Talking)?.call,
                                )
                            }
                        }
                    }
                }
            }
        }
        compose.waitForIdle()
    }

    private var closed = 0

    private fun assertUsable(node: SemanticsNodeInteraction, what: String, where: String) {
        val found = node.fetchSemanticsNode()
        val bar = compose.onNodeWithTag(CALL_BAR).fetchSemanticsNode().boundsInRoot
        val finger = 48 * compose.activity.resources.displayMetrics.density - 1
        assertTrue("$what is cut $where: ${found.boundsInRoot} of ${found.size}", found.size.height - found.boundsInRoot.height < 1f)
        assertTrue("$what is ${found.size.height} px high $where", found.size.height >= finger)
        assertTrue("$what lies under the call $where", found.boundsInRoot.top >= bar.bottom - 1f)
    }

    @Test
    fun underTheCallTheTypingScreenCanBeClosedTypedInAndSentFromAtTheLargestTextAndOverAKeyboard() {
        for ((size, keyboard) in listOf("720x1280" to 270.dp, "1280x720" to 190.dp)) onScreen(size) {
            for (font in listOf(1f, 2f)) for (keys in listOf(0.dp, keyboard)) {
                val where = "at $size, text $font, keyboard $keys"
                draft.value = "I am on my way"
                shownCall.value = CallScreen.Talking(IncomingCall("a", "Dana"), 0.0)
                showUnderTheCall(font, keys)
                compose.onNodeWithTag(HANG_UP).assertIsDisplayed()
                assertUsable(compose.onNode((hasText("Close") or hasContentDescription("Close")) and hasClickAction()).performScrollTo(), "Close", where)
                assertUsable(compose.onNode(hasSetTextAction()).performScrollTo(), "the field", where)
                val send = compose.onNode((hasText(CallText.send) or hasContentDescription(CallText.send)) and hasClickAction())
                // Sideways over a keyboard nobody should have to look for it under the field.
                if (size == "1280x720" && keys > 0.dp) send.assertIsDisplayed() else send.performScrollTo()
                assertUsable(send, "Send", where)
                send.performClick()
                compose.runOnIdle { assertEquals(where, "I am on my way", given.last()) }
            }
        }
    }

    @Test
    fun inTheBigLettersTheEndOfTheCallIsSaidTheTextStaysAndNothingIsReadOutAtOnce() {
        for (size in listOf("720x1280", "1280x720")) onScreen(size) {
            draft.value = "The code is 4471"
            shownCall.value = CallScreen.None
            showUnderTheCall(font = 1f, keyboard = 0.dp)
            compose.onNodeWithText("Full screen, big letters").performScrollTo().performClick()
            compose.runOnUiThread { shownCall.value = CallScreen.Talking(IncomingCall("a", "Dana"), 0.0) }
            compose.mainClock.advanceTimeBy(3_000)
            compose.waitForIdle()
            val send = compose.onNode(hasText(CallText.send) or hasContentDescription(CallText.send), useUnmergedTree = false).fetchSemanticsNode().boundsInRoot
            compose.mainClock.autoAdvance = false
            compose.runOnUiThread { shownCall.value = CallScreen.Over(IncomingCall("a", "Dana"), CallOver.CallerLeft, 1_798_700_000.0) }
            compose.mainClock.advanceTimeBy(700)
            compose.onNodeWithText(CallTexts.over(CallOver.CallerLeft)).assertIsDisplayed()
            val speak = compose.onNode(hasText("Speak") or hasContentDescription("Speak"))
            speak.assertIsNotEnabled()
            assertEquals("another button slid under the finger", send.center.x, speak.fetchSemanticsNode().boundsInRoot.center.x, 2f)
            speak.performClick()
            assertTrue("it was read out in the room: $given", given.isEmpty())
            assertEquals("The code is 4471", draft.value)
            compose.mainClock.advanceTimeBy(2_500)
            speak.assertIsEnabled()
            compose.mainClock.autoAdvance = true
            // Left open, the next turn of the phone would bring them back.
            compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
            compose.waitUntil { shown("Full screen, big letters") }
        }
    }
}
