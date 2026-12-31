package com.arbelonson.ozen

import android.os.ParcelFileDescriptor
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AppLanguage
import com.arbelonson.ozen.core.BackupModelStatus
import com.arbelonson.ozen.core.BatteryWarning
import com.arbelonson.ozen.core.CloudSpeechError
import com.arbelonson.ozen.core.EngineUnavailability
import com.arbelonson.ozen.core.HomeServerUpdateNotice
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.PhoneModelLanguage
import com.arbelonson.ozen.core.PhoneModelSwitch
import com.arbelonson.ozen.core.PipelineFailure
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.SpeakingVolume
import com.arbelonson.ozen.core.TranscriptSessionSummary
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.DisplayPreferences.Theme
import com.arbelonson.ozen.core.tr
import java.util.UUID
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class LargestTextNewNoticesDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as OzenApplication
    private val checks = LargestTextChecks(compose) { compose.activity.resources.displayMetrics.density }
    private val look = CaptionTheme.of(Theme.Dark, systemDark = true)
    private val settingsBefore = app.settings.current.value.copy()
    private var scale = "1.0"

    @Before
    fun rememberTheScreen() {
        scale = shell("settings get system font_scale").trim().takeIf { it.toFloatOrNull() != null } ?: "1.0"
    }

    @After
    fun putTheScreenBack() {
        compose.runOnUiThread {
            CaptionState.clear()
            app.pairing.paired.value = false
        }
        app.settings.change {
            it.appLanguage = settingsBefore.appLanguage
            it.languageCode = settingsBefore.languageCode
            it.engine = settingsBefore.engine
            it.homeServerAddress = settingsBefore.homeServerAddress
            it.phoneModelFile = settingsBefore.phoneModelFile
        }
        shell("wm size reset")
        shell("wm density reset")
        shell("settings put system font_scale $scale")
        shell("sync")
    }

    private fun shell(command: String): String =
        ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).use { it.readBytes().decodeToString() }

    private fun onASmallPhoneAtTheLargestText(content: @Composable () -> Unit) {
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f)) {
                    Box(Modifier.requiredSize(360.dp, 640.dp)) { Column(Modifier.verticalScroll(rememberScrollState())) { content() } }
                }
            }
        }
        compose.waitForIdle()
    }

    private fun onTheRealScreenAtTheLargestText() {
        shell("settings put system font_scale 2.0")
        shell("wm size 720x1280")
        shell("wm density 320")
        compose.waitUntil(10_000) {
            val configuration = compose.activity.resources.configuration
            configuration.fontScale == 2f && configuration.screenWidthDp == 360
        }
    }

    private fun reach(text: String, inDialog: Boolean = false) {
        val node = compose.onNode(if (inDialog) hasText(text) and hasAnyAncestor(isDialog()) else hasText(text))
        if (!checks.wholly(node.fetchSemanticsNode())) node.performScrollTo()
        node.assertIsDisplayed()
        assertTrue("$text is only partly on screen", checks.wholly(node.fetchSemanticsNode()))
    }

    private fun inEveryLanguage(show: (UILanguage) -> Unit) {
        for (language in AppLanguage.entries.filter { it != AppLanguage.System }) {
            val shown = UILanguage.entries.first { it.rawValue == language.rawValue }
            app.settings.change { it.appLanguage = language }
            compose.activityRule.scenario.recreate()
            compose.waitUntil(10_000) { Localization.language == shown }
            show(shown)
        }
    }

    @Test
    fun everyBannerAndCardAddedSinceTheLastReleaseFitsAtTheLargestTextInEveryLanguage() {
        val ended = secondsNow() - 1_830.0
        val recent = TranscriptSessionSummary(id = UUID.randomUUID(), startedAt = ended - 60.0, endedAt = ended, segmentCount = 3, preview = "See you on Tuesday", engine = TranscriptionEngineKind.WhisperKit)
        inEveryLanguage { language ->
            onASmallPhoneAtTheLargestText {
                HomeComputerOutOfDateBanner("ws://192.168.1.20:8765", onHelp = {}, onDismiss = {}, talkBack = false)
                EmergencyChannelBanner(EmergencyChannelNotice.Warning.Off, onOpenSettings = {})
                EmergencyChannelBanner(EmergencyChannelNotice.Warning.Silent, onOpenSettings = {})
                EmergencyChannelBanner(EmergencyChannelNotice.Warning.NoBuzz, onOpenSettings = {})
                AwayAlertsBlockedBanner(onOpenSettings = {})
                StartRefusedBanner()
                SilentRepeatBanner(SpeakingVolume.notice(0, 15)!!, onDismiss = {})
                SilentRepeatBanner(SpeakingVolume.notice(1, 15)!!, onDismiss = {})
                PhoneSoundStoppedBanner(onDismiss = {})
                SavingTroubleBanner(settingsUnreadable = true, onlyUnreadable = true, onDismiss = {})
                SavingTroubleBanner(settingsUnreadable = false, onlyUnreadable = false, onDismiss = {}, wasReset = true)
                SavingTroubleBanner(settingsUnreadable = false, onlyUnreadable = false, onDismiss = {})
                BatteryBanner(BatteryWarning.Critical(9), onDismiss = {})
                MicrophoneDropBanner(tr("המיקרופון ⁨%1⁩ התנתק", "%1 disconnected", listOf("Headset microphone")), "Captions carry on with the phone’s own microphone.", onChooseMicrophone = {}, onDismiss = {})
                SoundAlertsNotWorkingBanner(microphoneSilent = true)
                RecentConversationCard(recent, look, "en", onOpen = {}, onDismiss = {})
                ListeningCutCard("Listening stopped at 3:12 PM after about 3 hours, while the phone was closed.", onDismiss = {})
                LighterModelOffer(PhoneModelCatalog.all.first(), waiting = false, inUseBytes = 600_000_000L, onSwitch = {}, onDismiss = {})
                ModelLoadCrashCard(PhoneModelCatalog.all.first(), PhoneModelCatalog.all.last(), inUseBytes = null, switching = PhoneModelSwitch.Idle, onSwitch = {}, onRetry = {})
            }
            checks.assertNothingCutOrOverlapping("banners in $language")
            checks.assertEveryControlIsAFingerBig("banners in $language")
            reach(HomeServerUpdateNotice.title())
            reach(HomeServerUpdateNotice.detail())
        }
    }

    private class BackupOffer(status: BackupModelStatus) : PhoneBackup {
        override val backupStatus: StateFlow<BackupModelStatus> = MutableStateFlow(status)
        override fun refreshBackup() {}
        override fun backupSizeMegabytes() = 575
        override fun downloadBackup() = true
    }

    @Test
    fun theBackupRowTheHomeComputerNoteAndTheAmharicAndHindiNotesFitAtTheLargestTextInEveryLanguage() {
        inEveryLanguage { language ->
            onASmallPhoneAtTheLargestText {
                HomeComputerOutOfDateNote()
                val statuses = listOf(
                    BackupModelStatus.Missing(575), BackupModelStatus.Failed, BackupModelStatus.WaitingForWiFi, BackupModelStatus.Offline,
                    BackupModelStatus.NotEnoughRoom(321), BackupModelStatus.TooLittleMemory, BackupModelStatus.Ready, BackupModelStatus.Downloading(0.4),
                )
                for (status in statuses) PhoneBackupRow(status, onDownload = {}, languageNote = PhoneModelLanguage.note("tiny", UILanguage.Hindi))
                PhoneBackupRow(BackupModelStatus.Missing(575), onDownload = {}, languageNote = PhoneModelLanguage.note("small", UILanguage.Amharic))
            }
            checks.assertNothingCutOrOverlapping("backup row in $language")
            checks.assertEveryControlIsAFingerBig("backup row in $language")
            reach(HomeServerUpdateNotice.helpButton())
        }
    }

    @Test
    fun thePhoneModelListAndItsAmharicAndHindiNotesFitAtTheLargestTextInEveryLanguage() {
        for (spoken in listOf("am", "hi")) {
            app.settings.change {
                it.languageCode = spoken
                it.phoneModelFile = null
            }
            inEveryLanguage { language ->
                val models = FakePhoneModels(app.settings)
                onASmallPhoneAtTheLargestText {
                    val settings by app.settings.current.collectAsState()
                    PhoneModelPicker(settings, models, chooseBestAfterTest = false)
                }
                checks.assertNothingCutOrOverlapping("phone models spoken $spoken, shown in $language")
            }
        }
    }

    @Test
    fun theConnectedQuestionWithItsBackupOfferFitsAtTheLargestTextInEveryLanguage() {
        onTheRealScreenAtTheLargestText()
        inEveryLanguage { language ->
            compose.runOnUiThread {
                compose.activity.setContent {
                    PairingDialogs(app.pairing, BackupOffer(BackupModelStatus.Missing(575)), UILanguage.English, PhoneModelCatalog.all.first().variant)
                }
                app.pairing.paired.value = true
            }
            val download = tr("להוריד גיבוי", "Download the backup")
            compose.waitUntil(10_000) { compose.onAllNodes(hasText(download) and hasAnyAncestor(isDialog())).fetchSemanticsNodes().isNotEmpty() }
            checks.assertNothingCutOrOverlapping("the connected question in $language", inDialog = true)
            checks.assertEveryControlIsAFingerBig("the connected question in $language", inDialog = true)
            reach(download, inDialog = true)
            reach(tr("לא עכשיו", "Not now"), inDialog = true)
            compose.runOnUiThread { app.pairing.paired.value = false }
            compose.waitForIdle()
        }
    }

    @Test
    fun theSecureConnectionStatusAndTheHomeComputerBannerFitOnTheCaptionScreenAtTheLargestTextInEveryLanguage() {
        val address = "ws://192.168.1.20:8765"
        app.settings.change {
            it.engine = TranscriptionEngineKind.HomeServer
            it.homeServerAddress = address
        }
        onTheRealScreenAtTheLargestText()
        val failure = PipelineFailure(
            PipelineFailure.Kind.EngineUnavailable,
            "test",
            EngineUnavailability(EngineUnavailability.Kind.NoInternet, CloudSpeechError.SECURE_LINK_FAILED_DETAIL),
        )
        inEveryLanguage { language ->
            compose.runOnUiThread {
                CaptionState.clear()
                CaptionState.homeComputerAnswered(address, null)
                CaptionState.show(PipelinePhase.Failed(failure), engine = TranscriptionEngineKind.Cloud, interruptedBySystem = false, scheduledRetry = null, segments = emptyList())
            }
            val title = tr("אי אפשר ליצור חיבור מאובטח", "Can’t make a secure connection")
            compose.waitUntil(10_000) { compose.onAllNodes(hasText(title), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
            compose.waitForIdle()
            checks.assertNothingCutOrOverlapping("the secure connection status in $language")
            for (text in listOf(title, tr("ייתכן שהרשת דורשת התחברות או חוסמת את השירות · הקישו כדי לנסות שוב", "The network may need a sign-in or be blocking the service · Tap to try again"))) {
                val node = compose.onAllNodes(hasText(text), useUnmergedTree = true)[0]
                if (!checks.wholly(node.fetchSemanticsNode())) node.performScrollTo()
                val shown = node.fetchSemanticsNode()
                val window = generateSequence(shown.parent) { it.parent }.firstOrNull { it.config.contains(SemanticsProperties.VerticalScrollAxisRange) }
                assertTrue("$language: \"$text\" is only partly on screen: size ${shown.size}, shown ${shown.boundsInRoot}, scrolling window ${window?.size}", checks.wholly(shown))
            }
            val banner = compose.onAllNodes(hasText(HomeServerUpdateNotice.title()), useUnmergedTree = true).fetchSemanticsNodes().firstOrNull()
            assertTrue("$language: the home computer banner is not on screen", banner != null)
        }
    }
}
