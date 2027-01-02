package com.arbelonson.ozen

import android.media.AudioManager
import android.os.SystemClock
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.lifecycle.Lifecycle
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AppLanguage
import com.arbelonson.ozen.core.AwayAlertsNotice
import com.arbelonson.ozen.core.BackupModelStatus
import com.arbelonson.ozen.core.BatteryWarning
import com.arbelonson.ozen.core.DisplayPreferences.Theme
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.PhoneSound
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.PhoneModelSwitch
import com.arbelonson.ozen.core.SavingTroubleNotice
import com.arbelonson.ozen.core.SoundAlertPreferences
import com.arbelonson.ozen.core.StoppedCaptionsNotice
import com.arbelonson.ozen.core.TranscriptSessionSummary
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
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
    private val batteryBefore = NightAlerts.batteryExempt
    private val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OzenApplication
    private var languageBefore = AppLanguage.System
    private val look = CaptionTheme.of(Theme.Dark, systemDark = true)
    private val model = PhoneModelCatalog.all.first()

    @Before
    fun listen() {
        languageBefore = app.settings.current.value.appLanguage
        app.settings.change { it.appLanguage = AppLanguage.English }
        compose.activityRule.scenario.recreate()
        compose.waitUntil(10_000) { Localization.language == UILanguage.English }
        ScreenReader.isOn = { true }
        ScreenReader.announce = { _, text -> announced += SystemClock.elapsedRealtime() to text }
    }

    @After
    fun putBack() {
        ScreenReader.announce = announceBefore
        ScreenReader.isOn = isOnBefore
        ScreenReader.forgetSaid()
        AnnouncementHold.heldUntil = 0L
        NightAlerts.batteryExempt = batteryBefore
        NightStartCheck.history.nightStart(false)
        app.settings.change { it.appLanguage = languageBefore }
    }

    private fun waitsForTheHold(startsWith: String, timeoutMillis: Long = 8_000, content: @Composable () -> Unit) {
        compose.waitForIdle()
        ScreenReader.forgetSaid()
        announced.clear()
        AnnouncementHold.holdFor(3_000)
        val holdEnds = AnnouncementHold.heldUntil
        compose.runOnUiThread { compose.activity.setContent { content() } }
        compose.waitUntil(timeoutMillis) { announced.any { it.second.startsWith(startsWith) } }
        val said = announced.first { it.second.startsWith(startsWith) }.first
        assertTrue("said ${holdEnds - said} ms before the hold ended", said >= holdEnds)
    }

    @Test
    fun mutingDangersAfterStart() {
        val before = app.settings.current.value.soundAlerts
        val clear = before.copy(isEnabled = true, mutedIdentifiers = emptySet())
        val smoke = clear.withMuted("smoke_detector", true)
        val both = smoke.withMuted("carbon_monoxide_alarm", true)
        fun change(value: SoundAlertPreferences) {
            compose.runOnIdle { app.settings.change { it.soundAlerts = value } }
            compose.waitForIdle()
        }
        try {
            change(clear)
            NightStartCheck.history.nightStart(false)
            compose.runOnUiThread { compose.activity.setContent { NightStartCard(soundsOnly = true) } }
            compose.waitForIdle()
            change(smoke)
            compose.onNodeWithText(requireNotNull(NightAlerts.warning(smoke))).assertExists()
            compose.onNodeWithTag("night-start-dismiss").performClick()
            change(smoke.withMuted("door_bell", true))
            compose.onNodeWithTag("night-start-card").assertDoesNotExist()
            change(both)
            compose.onNodeWithText(requireNotNull(NightAlerts.warning(both))).assertExists()
            compose.onNodeWithTag("night-start-dismiss").performClick()
            change(smoke)
            compose.onNodeWithTag("night-start-card").assertDoesNotExist()
            change(smoke.copy(isEnabled = false))
            compose.onNodeWithText("Sound alerts are off.").assertExists()
            compose.onNodeWithTag("night-start-dismiss").performClick()
            change(smoke)
            compose.onNodeWithTag("night-start-card").assertDoesNotExist()
        } finally {
            change(before)
        }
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
    fun theModelSwitchStatusOnTheCrashCardWaits() = waitsForTheHold("There is no internet", timeoutMillis = 25_000) {
        ModelLoadCrashCard(model, PhoneModelCatalog.all.last(), inUseBytes = null, switching = PhoneModelSwitch.Offline(model.file), onSwitch = {}, onRetry = {})
    }

    @Test
    fun theModelSwitchStatusSaidAfterTheHoldIsTheOneShownThen() {
        compose.waitForIdle()
        announced.clear()
        var switching by mutableStateOf(PhoneModelSwitch.Downloading(model.file, 0.0))
        AnnouncementHold.holdFor(3_000)
        compose.runOnUiThread {
            compose.activity.setContent {
                ModelLoadCrashCard(model, PhoneModelCatalog.all.last(), inUseBytes = null, switching = switching, onSwitch = {}, onRetry = {})
            }
        }
        compose.waitForIdle()
        compose.runOnUiThread { switching = PhoneModelSwitch.Downloading(model.file, 1.0, checking = true) }
        compose.waitUntil(25_000) { announced.any { it.second.endsWith("…") || it.second.endsWith("%") } }
        assertEquals(listOf("Checking the file…"), announced.map { it.second }.filter { it.endsWith("…") || it.endsWith("%") })
    }

    @Test
    fun theListeningCutCardWaits() = waitsForTheHold("Listening stopped at noon") {
        ListeningCutCard("Listening stopped at noon", onDismiss = {})
    }

    @Test
    fun theBeforeYouSleepCardWaits() {
        NightAlerts.batteryExempt = { false }
        NightStartCheck.history.nightStart(false)
        waitsForTheHold("Before you sleep") { NightStartCard(soundsOnly = true) }
    }

    @Test
    fun turningOffAwayAlertsWhileListeningShowsTheSwitchAndTurningItOnRevealsThePhoneBlock() {
        val awayBefore = app.settings.current.value.notifyWhenInBackground
        val allowedBefore = AlertNotifier.allowed
        val alarmsBefore = AlertNotifier.alarmsAllowed
        val throughBefore = AlertNotifier.alarmsOverrideDoNotDisturb
        val warningBefore = AlertNotifier.emergencyWarning
        val previousMode = NightAlerts.ringerMode
        NightAlerts.ringerMode = { AudioManager.RINGER_MODE_NORMAL }
        val off = NightStartCheck.text(NightStartCheck.Problem.OffInOzen)
        val blocked = "Ozen’s regular notifications are turned off in the phone’s settings, so no regular alert will appear on the phone while the screen is off."
        val postableBefore = AlertNotifier.alarmsPostable
        AlertNotifier.alarmsPostable = { true }
        val activity = compose.activity
        try {
            NightAlerts.batteryExempt = { true }
            AlertNotifier.allowed = { true }
            AlertNotifier.alarmsAllowed = { true }
            AlertNotifier.alarmsOverrideDoNotDisturb = { true }
            AlertNotifier.emergencyWarning = { _, _, _ -> EmergencyChannelNotice.Warning.None }
            app.settings.change { it.notifyWhenInBackground = true }
            compose.runOnIdle {
                NightStartCheck.history.nightStart(false)
                activity.setContent { NightStartCard(soundsOnly = true) }
            }
            compose.waitForIdle()
            compose.onNodeWithTag("night-start-card").assertDoesNotExist()

            compose.runOnIdle { app.settings.change { it.notifyWhenInBackground = false } }
            compose.waitUntil(5_000) { compose.onAllNodesWithText(off).fetchSemanticsNodes().isNotEmpty() }
            compose.onNodeWithText(off).assertIsDisplayed()
            compose.runOnIdle { AlertNotifier.allowed = { false } }
            compose.onNode(hasContentDescription("Turn on: $off")).performClick()
            compose.waitUntil(5_000) {
                app.settings.current.value.notifyWhenInBackground &&
                    compose.onAllNodesWithText(blocked).fetchSemanticsNodes().isNotEmpty()
            }
            compose.onNodeWithText(blocked).assertIsDisplayed()
            compose.onNodeWithText(off).assertDoesNotExist()
            compose.onNodeWithTag("night-start-dismiss").performClick()
            fun resume(postable: Boolean) {
                compose.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
                AlertNotifier.alarmsPostable = { postable }
                AlertNotifier.alarmsAllowed = { postable }
                compose.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
                compose.waitForIdle()
            }
            resume(false)
            val all = "Ozen’s notifications are turned off in the phone’s settings, so no alert will appear on the phone while the screen is off, not even for danger."
            compose.onNodeWithText(all).assertIsDisplayed()
            compose.onNode(hasContentDescription("Open the phone’s settings: $all")).assertExists()
            compose.onNodeWithTag("night-start-dismiss").performClick()
            resume(false)
            compose.onNodeWithTag("night-start-card").assertDoesNotExist()
            resume(true)
            compose.onNodeWithTag("night-start-card").assertDoesNotExist()
            resume(false)
            compose.onNodeWithText(all).assertIsDisplayed()
            compose.onNodeWithTag("night-start-dismiss").performClick()
            NightAlerts.ringerMode = { AudioManager.RINGER_MODE_SILENT }
            resume(false)
            compose.onNodeWithTag("night-start-card").assertDoesNotExist()
            AlertNotifier.allowed = { true }
            resume(true)
            compose.onNodeWithText(NightStartCheck.text(NightStartCheck.Problem.PhoneSilent)).assertIsDisplayed()
        } finally {
            NightAlerts.ringerMode = previousMode
            AlertNotifier.alarmsPostable = postableBefore
            AlertNotifier.allowed = allowedBefore
            AlertNotifier.alarmsAllowed = alarmsBefore
            AlertNotifier.alarmsOverrideDoNotDisturb = throughBefore
            AlertNotifier.emergencyWarning = warningBefore
            app.settings.change { it.notifyWhenInBackground = awayBefore }
        }
    }

    @Test
    fun anOpenNightCardSaysOnlyTheNewRingerWarningAndWaitsForAlerts() {
        val awayBefore = app.settings.current.value.notifyWhenInBackground
        val allowedBefore = AlertNotifier.allowed
        val alarmsBefore = AlertNotifier.alarmsAllowed
        val throughBefore = AlertNotifier.alarmsOverrideDoNotDisturb
        val warningBefore = AlertNotifier.emergencyWarning
        val ringerBefore = NightAlerts.ringerMode
        val silent = NightStartCheck.text(NightStartCheck.Problem.PhoneSilent)
        val unknown = NightStartCheck.text(NightStartCheck.Problem.CheckRinger)
        fun resumeWith(mode: Int?) {
            compose.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
            NightAlerts.ringerMode = { mode }
            compose.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
            compose.waitForIdle()
        }
        try {
            NightAlerts.batteryExempt = { false }
            AlertNotifier.allowed = { true }
            AlertNotifier.alarmsAllowed = { true }
            AlertNotifier.alarmsOverrideDoNotDisturb = { true }
            AlertNotifier.emergencyWarning = { _, _, _ -> EmergencyChannelNotice.Warning.None }
            NightAlerts.ringerMode = { AudioManager.RINGER_MODE_NORMAL }
            app.settings.change { it.notifyWhenInBackground = true }
            NightStartCheck.history.nightStart(false)
            announced.clear()
            compose.runOnUiThread { compose.activity.setContent { NightStartCard(soundsOnly = true) } }
            compose.waitUntil(8_000) { announced.any { it.second.startsWith(NightStartCheck.title()) } }
            announced.clear()

            resumeWith(AudioManager.RINGER_MODE_SILENT)
            compose.onNodeWithText(silent).assertExists()
            compose.waitUntil(8_000) { announced.any { it.second == silent } }
            resumeWith(AudioManager.RINGER_MODE_SILENT)
            assertEquals(listOf(silent), announced.map { it.second })

            AnnouncementHold.holdFor(3_000)
            val holdEnds = AnnouncementHold.heldUntil
            resumeWith(null)
            compose.onNodeWithText(unknown).assertExists()
            compose.waitUntil(8_000) { announced.any { it.second == unknown } }
            assertTrue(announced.first { it.second == unknown }.first >= holdEnds)
            assertEquals(listOf(silent, unknown), announced.map { it.second })
        } finally {
            NightAlerts.ringerMode = ringerBefore
            AlertNotifier.allowed = allowedBefore
            AlertNotifier.alarmsAllowed = alarmsBefore
            AlertNotifier.alarmsOverrideDoNotDisturb = throughBefore
            AlertNotifier.emergencyWarning = warningBefore
            app.settings.change { it.notifyWhenInBackground = awayBefore }
        }
    }

    @Test
    fun whatIsSaidAfterTheHoldIsWhatTheCardShowsThen() {
        compose.waitForIdle()
        announced.clear()
        var shown by mutableStateOf(false)
        var text by mutableStateOf("Two problems")
        compose.runOnUiThread { compose.activity.setContent { AnnounceWhenShown(shown, text) } }
        compose.waitForIdle()
        AnnouncementHold.holdFor(3_000)
        compose.runOnUiThread { shown = true }
        compose.waitForIdle()
        compose.runOnUiThread { text = "One problem" }
        compose.waitUntil(8_000) { announced.isNotEmpty() }
        assertEquals(listOf("One problem"), announced.map { it.second })
    }

    private fun liveRegions() = compose.onAllNodes(SemanticsMatcher.keyIsDefined(SemanticsProperties.LiveRegion), useUnmergedTree = true).fetchSemanticsNodes().size

    private fun staysQuietThenSays(startsWith: String, content: @Composable () -> Unit) {
        compose.runOnUiThread { compose.activity.setContent {} }
        compose.waitForIdle()
        announced.clear()
        AnnouncementHold.heldUntil = 0L
        AnnouncementHold.holdFor(3_000)
        val holdEnds = AnnouncementHold.heldUntil
        compose.runOnUiThread { compose.activity.setContent { content() } }
        compose.waitForIdle()
        assertEquals("$startsWith: live region during the hold", 0, liveRegions())
        compose.waitUntil(8_000) { announced.any { it.second.startsWith(startsWith) } }
        val said = announced.first { it.second.startsWith(startsWith) }.first
        assertTrue("said ${holdEnds - said} ms before the hold ended", said >= holdEnds)
    }

    @Test
    fun theBatteryBannerWaits() = staysQuietThenSays("Battery at 19%") { BatteryBanner(BatteryWarning.Low(19), onDismiss = {}) }

    @Test
    fun aHeldBatteryWarningSpeaksTheLatestPercentageOnce() {
        compose.waitForIdle()
        announced.clear()
        var percent by mutableStateOf(10)
        AnnouncementHold.holdFor(3_000)
        val holdEnds = AnnouncementHold.heldUntil
        compose.runOnUiThread {
            compose.activity.setContent {
                BatteryBanner(BatteryWarning.Critical(percent), onDismiss = {}, announce = percent == 10)
            }
        }
        compose.waitForIdle()
        assertEquals(0, liveRegions())
        compose.runOnUiThread { percent = 9 }
        compose.waitForIdle()
        assertEquals(0, liveRegions())
        compose.waitUntil(8_000) { announced.any { it.second.startsWith("Battery at") } }
        val spoken = announced.filter { it.second.startsWith("Battery at") }
        assertTrue(spoken.single().first >= holdEnds)
        assertTrue(spoken.single().second.startsWith("Battery at 9%"))
        AnnouncementHold.heldUntil = 0L
        compose.runOnUiThread { percent = 8 }
        compose.waitForIdle()
        assertEquals(0, liveRegions())
        assertEquals(spoken, announced.filter { it.second.startsWith("Battery at") })
    }

    @Test
    fun closingAHeldBatteryWarningCancelsItEvenWhileTheBannerIsFading() {
        compose.runOnUiThread { compose.activity.setContent {} }
        compose.waitForIdle()
        announced.clear()
        var visible by mutableStateOf(true)
        val clock = compose.mainClock
        val before = AnnouncementHold.now
        clock.autoAdvance = false
        try {
            AnnouncementHold.now = { clock.currentTime }
            AnnouncementHold.heldUntil = 0L
            AnnouncementHold.holdFor(3_000)
            compose.runOnUiThread {
                compose.activity.setContent {
                    Column {
                        BatteryBanner(BatteryWarning.Critical(10), onDismiss = { visible = false }, announce = visible, visible = visible)
                        if (!visible) NotSpokenNotice(look.text, onTryAgain = {})
                    }
                }
            }
            clock.advanceTimeBy(100)
            assertEquals(0, liveRegions())
            compose.onNode(hasContentDescription("Close")).performClick()
            clock.advanceTimeBy(100)
            compose.onNodeWithText("Not spoken.").assertExists()
            assertTrue(announced.isEmpty())
            clock.advanceTimeBy(20_000)
            compose.waitForIdle()
            assertEquals(listOf("Not spoken."), announced.map { it.second })
        } finally {
            AnnouncementHold.now = before
            AnnouncementHold.heldUntil = 0L
            clock.autoAdvance = true
        }
    }

    @Test
    fun aBatteryWarningWaitingBehindAnAlertStaysQuietAfterLeavingTheScreen() {
        compose.waitForIdle()
        announced.clear()
        val clock = compose.mainClock
        val before = AnnouncementHold.now
        clock.autoAdvance = false
        try {
            AnnouncementHold.now = { clock.currentTime }
            AnnouncementHold.heldUntil = 0L
            AnnouncementHold.holdFor(3_000)
            compose.runOnUiThread {
                compose.activity.setContent { BatteryBanner(BatteryWarning.Critical(10), onDismiss = {}) }
            }
            clock.advanceTimeBy(100)
            compose.onNodeWithText("Battery at 10%").assertExists()
            compose.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
            clock.advanceTimeBy(5_000)
            assertTrue(announced.none { it.second.startsWith("Battery at") })
        } finally {
            AnnouncementHold.now = before
            AnnouncementHold.heldUntil = 0L
            clock.autoAdvance = true
            compose.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
        }
    }

    @Test
    fun theSavingTroubleBannerWaits() = staysQuietThenSays(SavingTroubleNotice.titleFor(false)) { SavingTroubleBanner(settingsUnreadable = false, onlyUnreadable = false, onDismiss = {}) }

    @Test
    fun theSettingsResetBannerWaits() = staysQuietThenSays(SavingTroubleNotice.resetTitle) {
        SavingTroubleBanner(settingsUnreadable = false, onlyUnreadable = false, onDismiss = {}, wasReset = true)
    }

    @Test
    fun theMicrophoneDropBannerWaits() = staysQuietThenSays("The microphone disconnected") {
        MicrophoneDropBanner("The microphone disconnected", "Captions use the phone's microphone.", onChooseMicrophone = {}, onDismiss = {})
    }

    @Test
    fun aFailedReplyWaitsForTheUrgentAnnouncement() {
        staysQuietThenSays("Not spoken.") { NotSpokenNotice(look.text, onTryAgain = {}) }
        assertEquals(1, announced.count { it.second == "Not spoken." })
    }

    @Test
    fun aFailedReplyWithoutAnAlertRemainsAPoliteLiveRegion() {
        compose.waitForIdle()
        announced.clear()
        AnnouncementHold.heldUntil = 0L
        compose.runOnUiThread { compose.activity.setContent { NotSpokenNotice(look.text, onTryAgain = {}) } }
        compose.waitForIdle()
        assertEquals(1, liveRegions())
        assertTrue(announced.none { it.second == "Not spoken." })
    }

    @Test
    fun theOtherBannersWait() {
        staysQuietThenSays("Sharing stopped") { SilentRepeatBanner("Sharing stopped", onDismiss = {}) }
        staysQuietThenSays(PhoneSound.stoppedNotice) { PhoneSoundStoppedBanner(onDismiss = {}) }
        staysQuietThenSays(StoppedCaptionsNotice.soundAlertsNotWorkingTitle()) { SoundAlertsNotWorkingBanner() }
        staysQuietThenSays("Captions stopped") { StartRefusedBanner() }
        staysQuietThenSays(AwayAlertsNotice.title()) { AwayAlertsBlockedBanner(onOpenSettings = {}) }
        staysQuietThenSays(EmergencyChannelNotice.title(EmergencyChannelNotice.Warning.NoBuzz)) { EmergencyChannelBanner(EmergencyChannelNotice.Warning.NoBuzz, onOpenSettings = {}) }
    }

    @Test
    fun aBannerWithNoAlertHeldIsAPoliteLiveRegionAsBefore() {
        compose.waitForIdle()
        announced.clear()
        compose.runOnUiThread { compose.activity.setContent { BatteryBanner(BatteryWarning.Low(19), onDismiss = {}) } }
        compose.waitForIdle()
        assertEquals(1, liveRegions())
        assertEquals(emptyList<String>(), announced.map { it.second })
    }

    @Test
    fun aSettingsWarningWaits() = staysQuietThenSays("The key was not saved") { Warning("The key was not saved") }

    @Test
    fun aSettingsNoteShownDuringAHoldWaits() {
        compose.waitForIdle()
        var shown by mutableStateOf(false)
        compose.runOnUiThread { compose.activity.setContent { AnnounceWhenShown(shown, "Notifications are off") } }
        compose.waitForIdle()
        announced.clear()
        AnnouncementHold.holdFor(3_000)
        val holdEnds = AnnouncementHold.heldUntil
        compose.runOnUiThread { shown = true }
        compose.waitUntil(8_000) { announced.isNotEmpty() }
        assertTrue("said ${holdEnds - announced.first().first} ms before the hold ended", announced.first().first >= holdEnds)
    }

    @Test
    fun aSettingsNoteRewordedDuringAHoldWaits() {
        compose.waitForIdle()
        var note by mutableStateOf("Quiet from ten")
        compose.runOnUiThread { compose.activity.setContent { AnnounceWhenTextChanges(true, note) } }
        compose.waitForIdle()
        announced.clear()
        AnnouncementHold.holdFor(3_000)
        val holdEnds = AnnouncementHold.heldUntil
        compose.runOnUiThread { note = "Quiet from eleven" }
        compose.waitUntil(8_000) { announced.isNotEmpty() }
        assertTrue("said ${holdEnds - announced.first().first} ms before the hold ended", announced.first().first >= holdEnds)
    }

    @Test
    fun theBackupRowWaits() {
        compose.waitForIdle()
        var status by mutableStateOf<BackupModelStatus>(BackupModelStatus.Downloading(0.1))
        compose.runOnUiThread { compose.activity.setContent { PhoneBackupRow(status, onDownload = {}) } }
        compose.waitForIdle()
        announced.clear()
        AnnouncementHold.holdFor(3_000)
        val holdEnds = AnnouncementHold.heldUntil
        compose.runOnUiThread { status = BackupModelStatus.Failed }
        compose.waitUntil(8_000) { announced.isNotEmpty() }
        assertTrue("said ${holdEnds - announced.first().first} ms before the hold ended", announced.first().first >= holdEnds)
    }

    @Test
    fun twoCardsThatWaitedAreSaidOneAfterAnother() {
        compose.waitForIdle()
        announced.clear()
        AnnouncementHold.holdFor(2_000)
        compose.runOnUiThread {
            compose.activity.setContent {
                Column {
                    ListeningCutCard("Listening stopped at noon", onDismiss = {})
                    ListeningCutCard("Listening stopped at midnight", onDismiss = {})
                }
            }
        }
        compose.waitUntil(15_000) { announced.size >= 2 }
        val apart = announced[1].first - announced[0].first
        assertTrue("said $apart ms apart", apart >= 1_500)
    }
}
