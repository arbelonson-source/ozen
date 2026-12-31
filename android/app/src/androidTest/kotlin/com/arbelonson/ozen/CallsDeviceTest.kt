package com.arbelonson.ozen

import android.app.Notification
import android.app.NotificationManager
import android.os.SystemClock
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performTextInput
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.core.CallEndReason
import com.arbelonson.ozen.core.CallLineState
import com.arbelonson.ozen.core.CallPhase
import com.arbelonson.ozen.core.CallText
import com.arbelonson.ozen.core.SoundAlert
import com.arbelonson.ozen.core.SoundEventCatalog
import com.arbelonson.ozen.core.tr
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.Rule
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CallsDeviceTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private var session: CallTestSession? = null
    private val lockedBefore = CallActivity.locked

    @After
    fun putBack() {
        CallActivity.locked = lockedBefore
        session?.close()
    }

    private fun begin(simple: Boolean = false, deadMicrophone: Boolean = false) = CallTestSession(simple, deadMicrophone).also { session = it }

    private fun waitFor(what: String, done: () -> Boolean) {
        val gives = SystemClock.elapsedRealtime() + 30_000
        while (!done()) {
            assertTrue("no $what", SystemClock.elapsedRealtime() < gives)
            // Waits inside the screens pass only as the test moves their clock.
            compose.mainClock.advanceTimeBy(100)
            SystemClock.sleep(50)
        }
    }

    private fun CallTestSession.note(): Notification? =
        app.getSystemService(NotificationManager::class.java).activeNotifications.firstOrNull { it.tag == CallNotifications.TAG }?.notification

    private fun Notification.press(title: String) = actions.single { it.title.toString() == title }.actionIntent.send()

    private fun exists(tag: String) = compose.onAllNodesWithTag(tag).fetchSemanticsNodes(atLeastOneRootRequired = false).isNotEmpty()

    @Test
    fun aCallRingsOverTheScreenIsAnsweredThereAndHungUpInTheBar() {
        val s = begin()
        ActivityScenario.launch(MainActivity::class.java).use {
            compose.waitForIdle()
            assertFalse("a card with no call", exists(RINGING_CARD) || exists(CALL_BAR))
            s.ring()
            compose.onNodeWithTag(RINGING_CARD).assertIsDisplayed()
            assertNull("a notification under the card", s.note())
            compose.onNodeWithTag(ANSWER_CALL).performClick()
            waitFor("bar") { exists(CALL_BAR) }
            waitFor("sound that reaches the caller") { s.app.captions.callMicrophoneOn.value }
            assertFalse("the caller hears, and it says they don't", shown(CallText.callerUnheard))
            compose.onNodeWithTag(MUTE_CALL).performClick()
            compose.runOnIdle { assertTrue(s.line.isMuted.value) }
            compose.onNodeWithTag(HANG_UP).performClick()
            waitFor("note that it is over") { exists(CALL_OVER) }
            compose.runOnIdle { assertEquals(CallEndReason.HungUp, (s.line.phase.value as CallPhase.Ended).reason) }
        }
    }

    @Test
    fun decliningOffersANewLinkAndMakesItOnlyAfterTheWarning() {
        val s = begin()
        ActivityScenario.launch(MainActivity::class.java).use {
            s.ring()
            compose.onNodeWithTag(DECLINE_CALL).performClick()
            waitFor("offer") { exists(NEW_LINK_AFTER_DECLINE) }
            compose.onNodeWithTag(NEW_LINK_AFTER_DECLINE).performClick()
            compose.waitForIdle()
            assertEquals(0, s.line.linksMade)
        }
    }

    @Test
    fun awayFromTheAppACallIsANotificationWhoseDeclineEndsIt() {
        val s = begin()
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            scenario.moveToState(Lifecycle.State.CREATED)
            s.ring()
            waitFor("notification") { s.note() != null }
            val note = s.note()!!
            assertEquals(CallText.ringing, note.extras.getCharSequence(Notification.EXTRA_TITLE).toString())
            assertEquals(listOf(CallText.decline, CallText.answer), note.actions.map { it.title.toString() })
            assertFalse("the lock screen's copy names the caller", note.publicVersion.extras.keySet().any { "Dana" in note.publicVersion.extras.get(it).toString() })
            assertNull("asks for the whole screen", note.fullScreenIntent)
            note.press(CallText.decline)
            waitFor("decline") { s.line.phase.value is CallPhase.Ended }
            waitFor("ring to go") { s.note() == null }
        }
    }

    @Test
    fun theNotificationsAnswerOpensTheAppOnAnUnlockedPhone() {
        val s = begin()
        CallActivity.locked = { false }
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            scenario.moveToState(Lifecycle.State.CREATED)
            s.ring()
            waitFor("notification") { s.note() != null }
            s.note()!!.press(CallText.answer)
            waitFor("call") { s.line.phase.value.isConnected }
            waitFor("bar") { exists(CALL_BAR) }
            assertFalse(exists(SIMPLE_CALL))
        }
    }

    @Test
    fun theNotificationsAnswerOpensOnlyTheCallOnALockedPhone() {
        val s = begin()
        CallActivity.locked = { true }
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            scenario.moveToState(Lifecycle.State.CREATED)
            s.ring()
            waitFor("notification") { s.note() != null }
            s.note()!!.press(CallText.answer)
            waitFor("the call alone") { s.line.phase.value.isConnected && exists(SIMPLE_CALL) }
            assertFalse("the rest of the app over the lock", exists(CALL_BAR))
            s.onMain { s.line.end(CallEndReason.CallerLeft) }
            waitFor("the call's screen to close") { !exists(SIMPLE_CALL) }
        }
    }

    @Test
    fun aCallMissedWhileAwayLeavesANoteThatGoesOnceTheAppIsOpened() {
        val s = begin()
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            scenario.moveToState(Lifecycle.State.CREATED)
            s.ring()
            waitFor("notification") { s.note() != null }
            s.onMain { s.line.end(CallEndReason.NoAnswer) }
            waitFor("missed note") { s.note()?.extras?.getCharSequence(Notification.EXTRA_TITLE)?.toString() == CallText.missed }
            scenario.moveToState(Lifecycle.State.RESUMED)
            waitFor("missed note to go") { s.note() == null }
            waitFor("card") { exists(CALL_OVER) }
        }
    }

    @Test
    fun theSimpleScreensHangUpIsDeafAtFirstEndsAtOnceAndTheScreenGoesAwayByItself() {
        val s = begin(simple = true)
        ActivityScenario.launch(MainActivity::class.java).use {
            s.ring()
            waitFor("simple screen") { exists(SIMPLE_CALL) }
            assertFalse(exists(RINGING_CARD))
            compose.onNodeWithTag(ANSWER_CALL).performClick()
            waitFor("call") { s.line.phase.value.isConnected && exists(HANG_UP) }
            assertFalse("more than one button", exists(MUTE_CALL) || exists(CALL_ALOUD) || exists(DECLINE_CALL))
            compose.onNodeWithTag(HANG_UP).performClick()
            compose.waitForIdle()
            assertTrue("the second tap of a double tap on Answer ended the call", s.line.phase.value.isConnected)
            SystemClock.sleep(FirstTouches.UNHEARD_MILLIS)
            compose.onNodeWithTag(HANG_UP).performClick()
            waitFor("end") { s.line.phase.value is CallPhase.Ended }
            waitFor("the screen to go back by itself") { !exists(SIMPLE_CALL) }
        }
    }

    @Test
    fun turnedOffInSettingsTheLineClosesAndStaysClosedThroughLeavingAndComingBack() {
        val s = begin()
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            waitFor("line to open") { s.line.state.value == CallLineState.Ready }
            s.app.settings.change { it.calls = it.calls.copy(takesCalls = false) }
            waitFor("line to close") { s.line.state.value == CallLineState.Off }
            scenario.moveToState(Lifecycle.State.CREATED)
            scenario.moveToState(Lifecycle.State.RESUMED)
            compose.waitForIdle()
            assertEquals(CallLineState.Off, s.line.state.value)
            assertFalse(exists(RINGING_CARD) || exists(CALL_BAR) || exists(CALL_OVER))
        }
    }

    private val settingsButton = hasClickAction() and (hasContentDescription(tr("הגדרות", "Settings")) or hasText(tr("הגדרות", "Settings")))

    private fun captionsInFront() = compose.onAllNodes(settingsButton).fetchSemanticsNodes().isNotEmpty()

    private fun answerInTheCard(s: CallTestSession) {
        s.ring()
        compose.onNodeWithTag(ANSWER_CALL).performClick()
        waitFor("bar") { exists(CALL_BAR) && exists(MUTE_CALL) && exists(HANG_UP) }
    }

    @Test
    fun answeredOverSettingsTheCallComesToTheFrontAndWhatIsOpenedDuringItStaysOpen() {
        val s = begin()
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            waitFor("captions") { captionsInFront() }
            compose.onAllNodes(settingsButton).onFirst().performClick()
            waitFor("settings") { !captionsInFront() }
            answerInTheCard(s)
            waitFor("captions in front of the call") { captionsInFront() }
            compose.onAllNodes(settingsButton).onFirst().performClick()
            waitFor("settings again") { !captionsInFront() }
            scenario.recreate()
            compose.waitForIdle()
            assertFalse("the same call threw the settings away again", captionsInFront())
        }
    }

    @Test
    fun whatWasTypedInOneCallStaysThereWhenTheNextOneIsAnswered() {
        val s = begin()
        ActivityScenario.launch(MainActivity::class.java).use {
            waitFor("captions") { captionsInFront() }
            answerInTheCard(s)
            waitFor("the first call") { captionsInFront() && s.line.phase.value.isConnected }
            fun type() = compose.onAllNodes(hasClickAction() and hasContentDescription(CallText.sayTitle)).onFirst().performClick()
            type()
            compose.onNode(hasSetTextAction()).performTextInput("The door code is 4471")
            s.onMain { s.line.end(CallEndReason.CallerLeft) }
            s.ring(name = "Noa", id = "b")
            waitFor("the next ring") { exists(ANSWER_CALL) }
            compose.onNodeWithTag(ANSWER_CALL).performClick()
            waitFor("the next call") { captionsInFront() && s.line.phase.value.call?.id == "b" && s.line.phase.value.isConnected }
            type()
            compose.onNode(hasSetTextAction()).assert(hasText("The door code is 4471"))
            waitFor("word that it belongs to the call before") { shown(CallTexts.typedInEarlierCall) }
            compose.onNode(hasSetTextAction()).performImeAction()
            SystemClock.sleep(2_500)
            compose.onNode(hasSetTextAction()).performImeAction()
            compose.waitForIdle()
            assertTrue("it went out: ${s.line.said}", s.line.said.isEmpty() && s.line.cameTooLate.isEmpty())
            compose.onNode(hasSetTextAction()).performTextInput(" for Noa")
            compose.onNode(hasSetTextAction()).performImeAction()
            waitFor("the changed text to go to the caller") { s.line.said.isNotEmpty() }
        }
    }

    @Test
    fun answeredWhileTypingTheCallComesToTheFrontAndTheDraftIsKept() {
        val s = begin()
        ActivityScenario.launch(MainActivity::class.java).use {
            waitFor("captions") { captionsInFront() }
            compose.onAllNodes(hasClickAction() and hasContentDescription(tr("להגיד משהו בקול", "Say something out loud"))).onFirst().performClick()
            compose.onNode(hasSetTextAction()).performTextInput("Two sugars please")
            answerInTheCard(s)
            waitFor("captions in front of the call") { captionsInFront() }
            compose.onAllNodes(hasClickAction() and hasContentDescription(CallText.sayTitle)).onFirst().performClick()
            compose.onNode(hasSetTextAction()).assert(hasText("Two sugars please"))
            assertTrue("the draft went out by itself", s.line.said.isEmpty())
        }
    }

    private fun aSmokeAlarmStaysWhenAnswered(simple: Boolean) {
        val s = begin(simple)
        val alarm = SoundAlert(event = SoundEventCatalog.event("smoke_detector")!!, confidence = 1.0, timestamp = System.currentTimeMillis() / 1_000.0)
        ActivityScenario.launch(MainActivity::class.java).use {
            compose.waitForIdle()
            s.onMain { CaptionState.sound(alarm) }
            compose.onNodeWithText(alarm.event.name).assertIsDisplayed()
            s.ring()
            waitFor("ring") { exists(ANSWER_CALL) }
            compose.onNodeWithTag(ANSWER_CALL).performClick()
            waitFor("call") { exists(HANG_UP) && s.line.phase.value.isConnected }
            compose.onNodeWithText(alarm.event.name).assertIsDisplayed()
            compose.onNodeWithTag(HANG_UP).assertIsDisplayed()
        }
    }

    @Test
    fun aSmokeAlarmStaysOnScreenWhenACallIsAnswered() = aSmokeAlarmStaysWhenAnswered(simple = false)

    @Test
    fun aSmokeAlarmStaysOnTheSimpleScreenWhenACallIsAnswered() = aSmokeAlarmStaysWhenAnswered(simple = true)

    @Test
    fun aTapOnTheRingingNotificationShowsTheCallInTheApp() {
        val s = begin()
        CallActivity.locked = { false }
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            scenario.moveToState(Lifecycle.State.CREATED)
            s.ring()
            waitFor("notification") { s.note() != null }
            s.note()!!.contentIntent.send()
            waitFor("ringing card") { exists(RINGING_CARD) && exists(ANSWER_CALL) }
            assertTrue("the tap answered", s.line.phase.value is CallPhase.Ringing)
        }
    }

    @Test
    fun onALockedPhoneATapShowsWhoIsCallingWithoutUnlocking() {
        val s = begin()
        CallActivity.locked = { true }
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            scenario.moveToState(Lifecycle.State.CREATED)
            s.ring()
            waitFor("notification") { s.note() != null }
            s.note()!!.contentIntent.send()
            waitFor("the call alone") { exists(SIMPLE_CALL) && exists(ANSWER_CALL) }
            assertTrue("the tap answered", s.line.phase.value is CallPhase.Ringing)
        }
    }

    @Test
    fun aTapOnTheNotificationDuringACallBringsItInFrontOfWhatWasOpened() {
        val s = begin()
        CallActivity.locked = { false }
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            waitFor("captions") { captionsInFront() }
            answerInTheCard(s)
            compose.onAllNodes(settingsButton).onFirst().performClick()
            waitFor("settings") { !captionsInFront() }
            scenario.moveToState(Lifecycle.State.CREATED)
            CallNotifications.show(s.app, "a").send()
            waitFor("the call in front") { captionsInFront() && exists(CALL_BAR) }
        }
    }

    private fun shown(text: String) = compose.onAllNodesWithText(text, substring = true).fetchSemanticsNodes(atLeastOneRootRequired = false).isNotEmpty()

    private fun aDeadMicrophoneIsSaid(simple: Boolean) {
        val s = begin(simple, deadMicrophone = true)
        ActivityScenario.launch(MainActivity::class.java).use {
            s.ring()
            waitFor("ring") { exists(ANSWER_CALL) }
            compose.onNodeWithTag(ANSWER_CALL).performClick()
            waitFor("call") { exists(HANG_UP) && s.line.phase.value.isConnected }
            waitFor("word that the caller hears nothing") { shown(CallText.callerUnheard) }
            for (more in listOf(CallText.roomUnheard, CallText.roomUnheardAlerts)) assertEquals("only the full screen says: $more", !simple, shown(more))
            assertFalse(shown(CallText.nobodySpeaks))
            assertTrue("the call ended for it", s.line.phase.value.isConnected)
        }
    }

    @Test
    fun aMicrophoneThatGivesOnlySilenceIsSaidInTheBar() = aDeadMicrophoneIsSaid(simple = false)

    @Test
    fun aMicrophoneThatGivesOnlySilenceIsSaidOnTheSimpleScreen() = aDeadMicrophoneIsSaid(simple = true)

    @Test
    fun aCallDoesNotRingWhileAnotherAppsCallIsOn() {
        val s = begin()
        s.onMain { s.app.captions.otherCallHere = { true } }
        s.ring(id = "a")
        SystemClock.sleep(500)
        assertEquals(CallScreen.None, s.calls.screen.value)
        s.onMain { s.app.captions.otherCallHere = { false } }
        s.ring(id = "b")
        waitFor("ring once the other call is over") { s.calls.screen.value.callId == "b" }
    }
}
