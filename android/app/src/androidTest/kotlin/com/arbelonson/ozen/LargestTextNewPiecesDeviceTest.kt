package com.arbelonson.ozen

import android.app.NotificationManager
import android.graphics.Bitmap
import android.os.ParcelFileDescriptor
import android.view.accessibility.AccessibilityNodeInfo
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performScrollTo
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AppLanguage
import com.arbelonson.ozen.core.EngineUnavailability
import com.arbelonson.ozen.core.HomeServer
import com.arbelonson.ozen.core.HomeServerCheck
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.PhoneModelSwitch
import com.arbelonson.ozen.core.PipelineFailure
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.SavedSegment
import com.arbelonson.ozen.core.SoundAlert
import com.arbelonson.ozen.core.SoundEventCatalog
import com.arbelonson.ozen.core.TranscriptHistoryStore
import com.arbelonson.ozen.core.TranscriptSessionRecord
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenTheme
import java.io.File
import java.util.UUID
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class LargestTextNewPiecesDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as OzenApplication
    private val checks = LargestTextChecks(compose) { compose.activity.resources.displayMetrics.density }
    private val folder = File(app.getExternalFilesDir(null), "largest-text").apply { mkdirs() }
    private val settingsBefore = app.settings.current.value.copy()
    private val notificationIds = listOf(9101, 9102)
    private var scale = "1.0"
    private var prefix = ""
    @Volatile private var directionShown: LayoutDirection? = null

    @Before
    fun rememberTheScreen() {
        scale = shell("settings get system font_scale").trim().takeIf { it.toFloatOrNull() != null } ?: "1.0"
    }

    @After
    fun putTheScreenBack() {
        app.getSystemService(NotificationManager::class.java).let { manager -> notificationIds.forEach(manager::cancel) }
        shell("cmd statusbar collapse")
        compose.runOnUiThread { CaptionState.clear() }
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

    private fun onTheRealScreenAtTheLargestText() {
        shell("settings put system font_scale 2.0")
        shell("wm size 720x1280")
        shell("wm density 320")
        compose.waitUntil(10_000) {
            val configuration = compose.activity.resources.configuration
            configuration.fontScale == 2f && configuration.screenWidthDp == 360
        }
        compose.waitForIdle()
    }

    private fun inEnglishAndHebrew(show: (UILanguage) -> Unit) {
        for (language in listOf(AppLanguage.English, AppLanguage.Hebrew)) {
            val shown = UILanguage.entries.first { it.rawValue == language.rawValue }
            app.settings.change { it.appLanguage = language }
            compose.activityRule.scenario.recreate()
            compose.waitUntil(10_000) { Localization.language == shown }
            compose.waitForIdle()
            prefix = shown.rawValue
            backToCaptions()
            show(shown)
        }
    }

    private fun picture(name: String) {
        compose.waitForIdle()
        Thread.sleep(700)
        val bitmap = instrumentation.uiAutomation.takeScreenshot() ?: error("no screenshot for $prefix-$name")
        File(folder, "$prefix-$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        bitmap.recycle()
    }

    private fun reach(text: String, inContentDescription: Boolean = false) {
        val matcher = if (inContentDescription) hasContentDescription(text, substring = true) else hasText(text, substring = true)
        try {
            compose.waitUntil(10_000) { compose.onAllNodes(matcher).fetchSemanticsNodes(atLeastOneRootRequired = false).isNotEmpty() }
        } catch (stuck: Throwable) {
            picture("stuck-looking-for-" + text.take(12).filter { it.code < 128 && it.isLetter() })
            throw stuck
        }
        val node = compose.onAllNodes(matcher).onFirst()
        if (!checks.wholly(node.fetchSemanticsNode())) node.performScrollTo()
        node.assertIsDisplayed()
        assertTrue("$prefix: \"$text\" is only partly on screen", checks.wholly(node.fetchSemanticsNode()))
    }

    private fun click(label: String, substring: Boolean = false) {
        val matcher = (hasText(label, substring = substring) or hasContentDescription(label, substring = substring)) and hasClickAction()
        try {
            var swipes = 0
            compose.waitUntil(10_000) {
                val found = compose.onAllNodes(matcher).fetchSemanticsNodes(atLeastOneRootRequired = false).isNotEmpty()
                if (!found && swipes < 8) {
                    swipes += 1
                    shell("input swipe 360 1000 360 400 200")
                }
                found
            }
        } catch (stuck: Throwable) {
            picture("stuck-looking-for-" + label.take(12).filter { it.code < 128 && it.isLetter() })
            throw stuck
        }
        val node = compose.onAllNodes(matcher).onFirst()
        runCatching { node.performScrollTo() }
        node.performSemanticsAction(SemanticsActions.OnClick)
        compose.waitForIdle()
    }

    private fun onCaptionScreen() =
        compose.onAllNodes(hasContentDescription(tr("בחירת מיקרופון", "Choose microphone"))).fetchSemanticsNodes(atLeastOneRootRequired = false).isNotEmpty()

    private fun backToCaptions() {
        repeat(6) {
            if (onCaptionScreen()) return
            if (compose.onAllNodes(isRoot()).fetchSemanticsNodes(atLeastOneRootRequired = false).size > 1) {
                shell("input keyevent 4")
            } else {
                instrumentation.runOnMainSync { compose.activity.onBackPressedDispatcher.onBackPressed() }
            }
            compose.waitForIdle()
        }
    }

    private fun showContent(content: @Composable () -> Unit) {
        directionShown = null
        compose.runOnUiThread {
            compose.activity.setContent {
                OzenTheme(dark = true) {
                    val direction = if (Localization.language.isRightToLeft) LayoutDirection.Rtl else LayoutDirection.Ltr
                    CompositionLocalProvider(LocalLayoutDirection provides direction) {
                        Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).safeDrawingPadding()) {
                            Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 16.dp)) {
                                val seen = LocalLayoutDirection.current
                                SideEffect { directionShown = seen }
                                content()
                            }
                        }
                    }
                }
            }
        }
        compose.waitForIdle()
        val expected = if (Localization.language.isRightToLeft) LayoutDirection.Rtl else LayoutDirection.Ltr
        assertEquals("$prefix: the shown pieces are laid out in the wrong direction", expected, directionShown)
    }

    @Test
    fun theCarbonMonoxideAlertAndItsRowFitAtTheLargestTextInEnglishAndHebrew() {
        onTheRealScreenAtTheLargestText()
        inEnglishAndHebrew {
            val event = SoundEventCatalog.event("carbon_monoxide_alarm")!!
            compose.runOnUiThread {
                CaptionState.clear()
                CaptionState.sound(SoundAlert(event = event, confidence = 0.9, timestamp = System.currentTimeMillis() / 1_000.0))
            }
            compose.waitUntil(10_000) { compose.onAllNodes(hasText(event.name, substring = true), useUnmergedTree = true).fetchSemanticsNodes(atLeastOneRootRequired = false).isNotEmpty() }
            picture("carbon-monoxide-banner")
            checks.assertNothingCutOrOverlapping("the carbon monoxide banner in $prefix")
            val attention = compose.onAllNodes(hasText(tr("שימו לב!", "Attention!")), useUnmergedTree = true).fetchSemanticsNodes()
            assertTrue("$prefix: the carbon monoxide banner has no \"Attention!\" line", attention.isNotEmpty())
            assertTrue("$prefix: the carbon monoxide banner's \"Attention!\" line is cut off without scrolling: size ${attention[0].size}, shown ${attention[0].boundsInRoot}", checks.wholly(attention[0]))
            val title = compose.onNode(hasText(event.name), useUnmergedTree = true).fetchSemanticsNode()
            assertTrue("$prefix: the alert prompt is below the title in the scroll fade", attention[0].boundsInRoot.bottom <= title.boundsInRoot.top)
            compose.runOnUiThread { CaptionState.sound(null) }
            click(tr("הגדרות", "Settings"))
            click(tr("התראות", "Alerts"))
            click(tr("צלילים בבית", "Sounds at home"))
            compose.waitUntil(10_000) { compose.onAllNodes(hasText(event.name, substring = true)).fetchSemanticsNodes(atLeastOneRootRequired = false).isNotEmpty() }
            runCatching { compose.onAllNodes(hasText(event.name, substring = true)).onFirst().performScrollTo() }
            picture("carbon-monoxide-row")
            reach(event.name)
            checks.assertNothingCutOrOverlapping("the carbon monoxide row in $prefix")
            backToCaptions()
        }
    }

    @Test
    fun theCameraLightRowAndTheSampleButtonsFitAtTheLargestTextInEnglishAndHebrew() {
        onTheRealScreenAtTheLargestText()
        inEnglishAndHebrew {
            click(tr("הגדרות", "Settings"))
            click(tr("התראות", "Alerts"))
            click(tr("צלילים בבית", "Sounds at home"))
            val light = if (compose.onAllNodes(hasText(tr("בטלפון הזה אין פנס מצלמה", "This phone has no camera light"))).fetchSemanticsNodes(atLeastOneRootRequired = false).isEmpty()) tr("הבהוב בפנס המצלמה", "Flash the camera light") else tr("בטלפון הזה אין פנס מצלמה", "This phone has no camera light")
            reach(light)
            checks.assertNothingCutOrOverlapping("the camera light row in $prefix")
            picture("camera-light")
            reach(tr("חירום: אזעקה, גלאי עשן", "Emergency: alarm, smoke detector"))
            checks.assertNothingCutOrOverlapping("the vibration samples in $prefix")
            picture("vibration-samples")
            reach(tr("מישהו מתחיל לדבר אחרי שקט", "Someone starts speaking after silence"))
            checks.assertNothingCutOrOverlapping("the end of the vibration samples in $prefix")
            picture("vibration-samples-end")
            backToCaptions()
        }
    }

    @Test
    fun theTryAgainAfterAFailedModelSwitchFitsAtTheLargestTextInEnglishAndHebrew() {
        onTheRealScreenAtTheLargestText()
        inEnglishAndHebrew { language ->
            val model = PhoneModelCatalog.all.first()
            val lighter = PhoneModelCatalog.all.last()
            showContent { ModelLoadCrashCard(model, lighter, inUseBytes = null, switching = PhoneModelSwitch.Failed(lighter.file), onSwitch = {}, onRetry = {}) }
            reach(tr("נסו שוב", "Try again"))
            checks.assertNothingCutOrOverlapping("the crash card after a failed switch in $prefix")
            picture("try-again-crash-card")
            val spoken = if (language == UILanguage.Hebrew) "he" else "en"
            app.settings.change {
                it.languageCode = spoken
                it.phoneModelFile = null
            }
            val models = FakePhoneModels(app.settings)
            showContent {
                val settings by app.settings.current.collectAsState()
                PhoneModelPicker(settings, models, chooseBestAfterTest = false)
            }
            compose.runOnUiThread { models.switching.value = PhoneModelSwitch.Failed(PhoneModelCatalog.offered(language)[1].file) }
            compose.waitUntil(10_000) { compose.onAllNodes(hasText(tr("נסו שוב", "Try again"))).fetchSemanticsNodes(atLeastOneRootRequired = false).isNotEmpty() }
            reach(tr("נסו שוב", "Try again"))
            checks.assertNothingCutOrOverlapping("the model list after a failed switch in $prefix")
            picture("try-again-model-list")
        }
    }

    @Test
    fun theSubtitlesShareEntryFitsAtTheLargestTextInEnglishAndHebrew() {
        val store = TranscriptHistoryStore(File(app.filesDir, CaptionSession.HISTORY_FOLDER))
        val startedAt = System.currentTimeMillis() / 1_000.0 - 3_600
        val title = "Visit to the doctor about the new pills and the follow-up appointment"
        val record = TranscriptSessionRecord(
            startedAt = startedAt,
            endedAt = startedAt + 600,
            engine = TranscriptionEngineKind.WhisperKit,
            modelVariant = "ivrit-ai turbo",
            inputName = "Phone microphone",
            segments = (1..12).map { SavedSegment(UUID.randomUUID(), "Line $it of the visit to the doctor", if (it % 2 == 0) "Dana" else null, null, startedAt + it * 30, true) },
            title = title,
        )
        store.save(record)
        try {
            onTheRealScreenAtTheLargestText()
            inEnglishAndHebrew {
                click(tr("היסטוריה", "History"))
                click(title, substring = true)
                val more = tr("עוד", "More")
                reach(more)
                click(more)
                reach(tr("שיתוף ככתוביות (SRT)", "Share as subtitles (.srt)"))
                checks.assertNothingCutOrOverlapping("the conversation actions in $prefix")
                checks.assertEveryControlIsAFingerBig("the conversation actions in $prefix")
                picture("share-as-subtitles")
                val naming = compose.onAllNodes(hasText(tr("מתן שם לשיחה", "Name this conversation")), useUnmergedTree = true).fetchSemanticsNodes()
                assertTrue("$prefix: the Name this conversation button is missing", naming.isNotEmpty())
                assertTrue("$prefix: the Name this conversation button is cut off beside the new subtitles one: size ${naming[0].size}, shown ${naming[0].boundsInRoot}", checks.wholly(naming[0]))
                backToCaptions()
            }
        } finally {
            store.delete(record.id)
        }
    }

    @Test
    fun theHomeComputerBusyAndWrongAnswerNoticesFitAtTheLargestTextInEnglishAndHebrew() {
        val address = "ws://192.168.1.20:8765"
        app.settings.change {
            it.engine = TranscriptionEngineKind.HomeServer
            it.homeServerAddress = address
        }
        onTheRealScreenAtTheLargestText()
        val notices = listOf(
            Triple("busy", HomeServer.BUSY_PREFIX + " ", HomeServerCheck.Busy),
            Triple("wrong", HomeServer.ANSWERED_WRONGLY_PREFIX + "server said bad_request hello expected", HomeServerCheck.AnsweredWrongly),
        )
        inEnglishAndHebrew { language ->
            for ((name, detail, check) in notices) {
                val failure = PipelineFailure(PipelineFailure.Kind.EngineUnavailable, "test", EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, detail))
                compose.runOnUiThread {
                    CaptionState.clear()
                    CaptionState.show(PipelinePhase.Failed(failure), engine = TranscriptionEngineKind.HomeServer, interruptedBySystem = false, scheduledRetry = null, segments = emptyList())
                }
                val said = HomeServer.answeredWronglyText(detail)
                reach(said.take(30))
                checks.assertNothingCutOrOverlapping("the $name notice on the caption screen in $prefix")
                picture("home-computer-$name-captions")
                compose.runOnUiThread { CaptionState.clear() }
                showContent { HomeComputerCheckLabel(check, address, language) }
                reach(said.take(30))
                checks.assertNothingCutOrOverlapping("the $name result in Settings in $prefix")
                picture("home-computer-$name-check")
                compose.activityRule.scenario.recreate()
                compose.waitForIdle()
            }
        }
    }

    @Test
    fun theDownloadNotificationButtonsAndThePerAppLanguageListShowAtTheLargestText() {
        onTheRealScreenAtTheLargestText()
        shell("pm grant ${app.packageName} android.permission.POST_NOTIFICATIONS")
        File(folder, "device.txt").writeText("sdk ${shell("getprop ro.build.version.sdk").trim()}\n")
        val manager = app.getSystemService(NotificationManager::class.java)
        inEnglishAndHebrew { language ->
            val file = PhoneModelCatalog.offered(language)[1].file
            manager.notify(notificationIds[0], ModelDownloadService.notification(app, PhoneModelSwitch.Downloading(file, 0.42)))
            manager.notify(notificationIds[1], ModelDownloadService.endedNotice(app, PhoneModelSwitch.Failed(file))!!)
            shell("cmd statusbar expand-notifications")
            Thread.sleep(2_500)
            picture("download-notifications")
            expandOzenNotifications()
            picture("download-notifications-expanded")
            shell("input swipe 360 900 360 300 300")
            Thread.sleep(1_000)
            picture("download-notifications-expanded-scrolled")
            shell("cmd statusbar collapse")
            notificationIds.forEach(manager::cancel)
        }
        shell("am start -a android.settings.APP_LOCALE_SETTINGS -d package:${app.packageName}")
        Thread.sleep(3_000)
        prefix = "system"
        picture("per-app-language")
        shell("input keyevent 4")
        shell("am start -n ${app.packageName}/.MainActivity")
    }

    private fun shadeRoot(): AccessibilityNodeInfo {
        val deadline = System.currentTimeMillis() + 5_000
        while (true) {
            instrumentation.uiAutomation.rootInActiveWindow?.let { return it }
            if (System.currentTimeMillis() > deadline) error("$prefix: no notification shade window to read")
            Thread.sleep(300)
        }
    }

    private fun shadeShows(text: String): Boolean {
        fun walk(node: AccessibilityNodeInfo): Boolean =
            (node.isVisibleToUser && node.text?.toString()?.contains(text) == true) || (0 until node.childCount).any { index -> node.getChild(index)?.let(::walk) == true }
        return walk(shadeRoot())
    }

    private fun expandOzenNotifications() {
        repeat(3) {
            val root = shadeRoot()
            val buttons = ArrayList<AccessibilityNodeInfo>()
            fun walk(node: AccessibilityNodeInfo) {
                if (node.contentDescription?.toString()?.startsWith("Expand", ignoreCase = true) == true) buttons += node
                for (index in 0 until node.childCount) node.getChild(index)?.let(::walk)
            }
            walk(root)
            buttons.minByOrNull { it.boundsOnScreen().top }?.performAction(AccessibilityNodeInfo.ACTION_CLICK)
            Thread.sleep(1_200)
        }
        val body = tr("ההורדה נכשלה. כדי לנסות שוב, בחרו את המודל מחדש בהגדרות.", "The download failed. To try again, choose the model again in Settings.")
        val deadline = System.currentTimeMillis() + 15_000
        // Another notification can fill this small screen: Android's own "Set a screen lock" stands above Ozen's on a fresh emulator.
        while (!shadeShows(body) && System.currentTimeMillis() < deadline) {
            shell("input swipe 360 1000 360 700 300")
            Thread.sleep(1_000)
        }
        if (!shadeShows(body)) {
            picture("stuck-no-ozen-notification")
            error("$prefix: no Ozen notification is visible in the notification shade")
        }
    }

    private fun AccessibilityNodeInfo.boundsOnScreen() = android.graphics.Rect().also(::getBoundsInScreen)
}
