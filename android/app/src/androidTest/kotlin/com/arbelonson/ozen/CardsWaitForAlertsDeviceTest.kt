package com.arbelonson.ozen

import android.os.SystemClock
import androidx.activity.compose.setContent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.core.DisplayPreferences.Theme
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.PhoneModelSwitch
import com.arbelonson.ozen.core.TranscriptSessionSummary
import com.arbelonson.ozen.core.TranscriptionEngineKind
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CardsWaitForAlertsDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val announced = CopyOnWriteArrayList<Pair<Long, String>>()
    private val announceBefore = ScreenReader.announce
    private val isOnBefore = ScreenReader.isOn
    private val look = CaptionTheme.of(Theme.Dark, systemDark = true)
    private val model = PhoneModelCatalog.all.first()

    @Before
    fun listen() {
        ScreenReader.isOn = { true }
        ScreenReader.announce = { _, text -> announced += SystemClock.elapsedRealtime() to text }
    }

    @After
    fun putBack() {
        ScreenReader.announce = announceBefore
        ScreenReader.isOn = isOnBefore
        ScreenReader.forgetSaid()
        AnnouncementHold.heldUntil = 0L
    }

    private fun waitsForTheHold(startsWith: String, content: @Composable () -> Unit) {
        compose.waitForIdle()
        ScreenReader.forgetSaid()
        announced.clear()
        AnnouncementHold.holdFor(3_000)
        val holdEnds = AnnouncementHold.heldUntil
        compose.runOnUiThread { compose.activity.setContent { content() } }
        compose.waitUntil(8_000) { announced.any { it.second.startsWith(startsWith) } }
        val said = announced.first { it.second.startsWith(startsWith) }.first
        assertTrue("said ${holdEnds - said} ms before the hold ended", said >= holdEnds)
    }

    @Test
    fun theNameOfferWaits() = waitsForTheHold("Have the phone buzz") { NameAlertOffer(look, onOpen = {}, onDismiss = {}) }

    @Test
    fun theLighterModelOfferWaits() = waitsForTheHold("Captions ran late") {
        LighterModelOffer(model, waiting = false, inUseBytes = null, onSwitch = {}, onDismiss = {})
    }

    @Test
    fun theRecentConversationCardWaits() {
        val end = secondsNow() - 1_830.0
        val recent = TranscriptSessionSummary(
            id = UUID.randomUUID(), startedAt = end - 60.0, endedAt = end, segmentCount = 3,
            preview = "See you on Tuesday", engine = TranscriptionEngineKind.WhisperKit,
        )
        waitsForTheHold("The conversation from ") { RecentConversationCard(recent, look, "en", onOpen = {}, onDismiss = {}) }
    }

    @Test
    fun theModelLoadCrashCardWaits() = waitsForTheHold("Ozen closed while") {
        ModelLoadCrashCard(model, PhoneModelCatalog.all.last(), inUseBytes = null, switching = null, onSwitch = {}, onRetry = {})
    }

    @Test
    fun theModelSwitchStatusOnTheCrashCardWaits() = waitsForTheHold("There is no internet") {
        ModelLoadCrashCard(model, PhoneModelCatalog.all.last(), inUseBytes = null, switching = PhoneModelSwitch.Offline(model.file), onSwitch = {}, onRetry = {})
    }

    @Test
    fun theListeningCutCardWaits() = waitsForTheHold("Listening stopped at noon") {
        ListeningCutCard("Listening stopped at noon", onDismiss = {})
    }

    @Test
    fun theBeforeYouSleepCardWaits() {
        NightStartCheck.latch.nightStart(false)
        waitsForTheHold("Before you sleep") { NightStartCard(soundsOnly = true) }
    }

    @Test
    fun whatIsSaidAfterTheHoldIsWhatTheCardShowsThen() {
        compose.waitForIdle()
        announced.clear()
        var shown by mutableStateOf(false)
        var text by mutableStateOf("Two problems")
        compose.runOnUiThread { compose.activity.setContent { AnnounceWhenShown(shown, text, afterAlerts = true) } }
        compose.waitForIdle()
        AnnouncementHold.holdFor(3_000)
        compose.runOnUiThread { shown = true }
        compose.waitForIdle()
        compose.runOnUiThread { text = "One problem" }
        compose.waitUntil(8_000) { announced.isNotEmpty() }
        assertEquals(listOf("One problem"), announced.map { it.second })
    }
}
