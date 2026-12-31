package com.arbelonson.ozen

import android.graphics.Bitmap
import android.os.ParcelFileDescriptor
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertHasNoClickAction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.CallLineProblem
import com.arbelonson.ozen.core.CallLineState
import com.arbelonson.ozen.core.CallSettings
import com.arbelonson.ozen.core.CallSource
import com.arbelonson.ozen.core.CallText
import com.arbelonson.ozen.core.DisplayPreferences
import com.arbelonson.ozen.core.EngineUnavailability
import com.arbelonson.ozen.core.FakeCallLine
import com.arbelonson.ozen.core.IncomingCall
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.PipelineFailure
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.ui.OzenTheme
import java.io.File
import java.util.UUID
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CallLayoutDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val checks = LargestTextChecks(compose) { compose.activity.resources.displayMetrics.density }
    private val languageBefore = Localization.language
    private val pictures = instrumentation.targetContext.getExternalFilesDir(null)!!.resolve("largest-text").apply { mkdirs() }

    private val dana = IncomingCall("a", "Dana")
    private val aunt = IncomingCall("a", "Savta Rivka from Kiryat Ono")
    private val number = IncomingCall("a", source = CallSource.Line, from = "050-123-4567")
    private val unknown = IncomingCall("a", source = CallSource.Line)

    @After
    fun putBack() {
        Localization.language = languageBefore
        shell("wm size reset")
        shell("wm density reset")
        shell("settings put system user_rotation 0")
    }

    private fun shell(command: String) =
        ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).use { it.readBytes() }

    private fun screen(size: String, density: Int) {
        shell("wm size $size")
        shell("wm density $density")
        Thread.sleep(1_500)
        compose.waitForIdle()
    }

    private fun shown(language: UILanguage, dark: Boolean, font: Float, name: String, simple: Boolean = false, content: @Composable (CaptionTheme) -> Unit) {
        Localization.language = language
        compose.runOnUiThread {
            compose.activity.setContent {
                val look = CaptionTheme.of(if (dark) DisplayPreferences.Theme.Dark else DisplayPreferences.Theme.Light, dark, false)
                OzenTheme(dark = dark) {
                    CompositionLocalProvider(
                        LocalLayoutDirection provides if (language.isRightToLeft) LayoutDirection.Rtl else LayoutDirection.Ltr,
                        LocalDensity provides Density(LocalDensity.current.density, font),
                    ) {
                        Box(Modifier.fillMaxSize().background(look.background)) {
                            if (simple) content(look) else Column(Modifier.safeDrawingPadding().verticalScroll(rememberScrollState())) { content(look) }
                        }
                    }
                }
            }
        }
        compose.waitForIdle()
        checks.assertNothingCutOrOverlapping("$name in $language at $font")
        checks.assertEveryControlIsAFingerBig("$name in $language at $font")
        everyControlSaysWhatItDoes("$name in $language")
        if (language == UILanguage.English || language == UILanguage.Hebrew) picture("$name-${language.rawValue}-${if (dark) "dark" else "light"}-${(font * 100).toInt()}")
    }

    private fun everyControlSaysWhatItDoes(where: String) {
        val silent = checks.everyNode(false).filter { node ->
            node.config.getOrNull(androidx.compose.ui.semantics.SemanticsActions.OnClick) != null &&
                node.config.getOrNull(SemanticsProperties.ContentDescription).isNullOrEmpty() &&
                node.config.getOrNull(SemanticsProperties.Text).isNullOrEmpty() &&
                node.config.getOrNull(SemanticsProperties.Role) != null
        }
        assertTrue("$where: a control says nothing to a screen reader", silent.isEmpty())
    }

    private fun picture(name: String) {
        Thread.sleep(700)
        val bitmap = instrumentation.uiAutomation.takeScreenshot() ?: error("no screenshot for $name")
        File(pictures, "call-$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        bitmap.recycle()
    }

    private fun everyWay(name: String, simple: Boolean = false, content: @Composable (CaptionTheme) -> Unit) {
        for (language in listOf(UILanguage.English, UILanguage.Hebrew)) for (dark in listOf(false, true)) for (font in listOf(1f, 2f)) shown(language, dark, font, name, simple, content)
        for (language in listOf(UILanguage.German, UILanguage.Russian, UILanguage.Arabic)) shown(language, true, 2f, name, simple, content)
    }

    @Test
    fun theRingingCardFitsWholeInEveryLanguageAndSize() {
        screen("1080x2400", 420)
        everyWay("ringing") { RingingCard(aunt, onAnswer = {}, onDecline = {}) }
        screen("720x1280", 320)
        everyWay("ringing-small") { RingingCard(number, onAnswer = {}, onDecline = {}) }
    }

    @Test
    fun theBarInACallFitsWholeInEveryLanguageAndSize() {
        screen("1080x2400", 420)
        everyWay("talking") { CallBar(dana, since = 0.0, muted = false, microphoneOn = true, roomIsSilent = false, nobodySpeaks = false, endsSoon = false, aloud = false, onMute = {}, onAloud = {}, onHangUp = {}, now = { 151.0 }) }
        everyWay("talking-quiet-muted") { CallBar(aunt, since = 0.0, muted = true, microphoneOn = false, roomIsSilent = false, nobodySpeaks = true, endsSoon = true, aloud = true, onMute = {}, onAloud = {}, onHangUp = {}, now = { 14_350.0 }) }
        everyWay("talking-room-not-heard") { CallBar(dana, since = 0.0, muted = false, microphoneOn = false, roomIsSilent = true, nobodySpeaks = true, endsSoon = false, aloud = false, onMute = {}, onAloud = {}, onHangUp = {}, now = { 151.0 }) }
        everyWay("connecting") { CallBar(unknown, since = null, muted = false, microphoneOn = false, roomIsSilent = false, nobodySpeaks = false, endsSoon = false, aloud = false, onMute = {}, onAloud = {}, onHangUp = {}) }
    }

    @Test
    fun everyEndSaysWhyAndFits() {
        screen("1080x2400", 420)
        for (how in CallOver.entries) {
            everyWay("over-${how.name}") { CallOverCard(CallScreen.Over(if (how == CallOver.Missed) unknown else dana, how, 1_798_700_000.0), onNewLink = if (how == CallOver.Declined) ({}) else null, onClose = {}) }
        }
    }

    private fun lines(vararg text: String) = text.map { CaptionLine(UUID.randomUUID(), it, isFinal = true) }

    @Test
    fun theSimpleScreenShowsTheCallerTheirWordsAndOneButtonWhole() {
        val hebrew = lines("שלום אמא, מה שלומך?", "אני מגיעה מחר בצהריים, בסביבות שתיים וחצי")
        val english = lines("Hi Mum, how are you?", "I am coming tomorrow at noon, around half past two")
        fun simple(name: String, call: CallScreen, words: Boolean = false, failure: PipelineFailure? = null, nobodySpeaks: Boolean = false, roomIsSilent: Boolean = false) = everyWay(name, simple = true) { look ->
            SimpleCallScreen(call, if (!words) emptyList() else if (Localization.language == UILanguage.Hebrew) hebrew else english, captionsRun = true, failure = failure, roomIsSilent = roomIsSilent, nobodySpeaks = nobodySpeaks, look = look, chosenSize = 34.0, onAnswer = {}, onDecline = {}, onHangUp = {}, onDone = {})
        }
        screen("1080x2400", 420)
        simple("simple-ringing", CallScreen.Ringing(dana))
        simple("simple-connecting", CallScreen.Connecting(dana))
        simple("simple-waiting", CallScreen.Talking(number, 0.0))
        simple("simple-words", CallScreen.Talking(dana, 0.0), words = true)
        val away = EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, "")
        simple("simple-no-words", CallScreen.Talking(number, 0.0), words = true, failure = PipelineFailure(PipelineFailure.Kind.EngineUnavailable, "", away))
        simple("simple-nobody-speaks", CallScreen.Talking(dana, 0.0), words = true, nobodySpeaks = true)
        simple("simple-room-not-heard", CallScreen.Talking(dana, 0.0), words = true, nobodySpeaks = true, roomIsSilent = true)
        simple("simple-room-not-heard-no-words", CallScreen.Talking(dana, 0.0), roomIsSilent = true)
        simple("simple-lost", CallScreen.Over(dana, CallOver.LineLost, 1_798_700_000.0), words = true)
        simple("simple-over", CallScreen.Over(dana, CallOver.CallerLeft, 1_798_700_000.0))
        screen("1600x2560", 320)
        simple("simple-tablet", CallScreen.Talking(dana, 0.0), words = true)
    }

    @Test
    fun theSimpleScreenAndTheCardFitSideways() {
        screen("2400x1080", 420)
        val words = lines("Hi Mum, how are you?", "I am coming tomorrow at noon")
        everyWay("sideways-simple", simple = true) { look ->
            SimpleCallScreen(CallScreen.Talking(dana, 0.0), words, captionsRun = true, failure = null, roomIsSilent = false, nobodySpeaks = false, look = look, chosenSize = 34.0, onAnswer = {}, onDecline = {}, onHangUp = {}, onDone = {})
        }
        everyWay("sideways-simple-ringing", simple = true) { look ->
            SimpleCallScreen(CallScreen.Ringing(number), emptyList(), captionsRun = false, failure = null, roomIsSilent = false, nobodySpeaks = false, look = look, chosenSize = 34.0, onAnswer = {}, onDecline = {}, onHangUp = {}, onDone = {})
        }
        everyWay("sideways-ringing") { RingingCard(dana, onAnswer = {}, onDecline = {}) }
    }

    @Test
    fun theSettingsAndTheLinkPageFitInEveryLanguageAndSize() {
        screen("1080x2400", 420)
        val on = CallSettings(takesCalls = true, nameShownToCallers = "Rivka")
        fun access(state: CallLineState = CallLineState.Ready) = FakeCallLine(state).let { CallsAccess(it, LinkChange(it, kotlinx.coroutines.MainScope())) {} }
        everyWay("settings") { CallsSection(on, access(), quietHours = true, onLink = {}) }
        everyWay("settings-off") { CallsSection(CallSettings(), access(), quietHours = false, onLink = {}) }
        everyWay("link", simple = true) { CallLinkPage(on, access(), soundsOnly = false, onClose = {}) }
        everyWay("link-not-set-up", simple = true) { CallLinkPage(on, access(CallLineState.NeedsAttention(CallLineProblem.NotSetUp)), soundsOnly = false, onClose = {}) }
    }

    @Test
    fun aRoomThatIsNotHeardIsSaidFirstAnnouncedAndLeavesTheWordsAndHangUpWhole() {
        screen("720x1280", 320)
        val words = lines("I am coming tomorrow at noon")
        shown(UILanguage.English, dark = true, font = 2f, "room-not-heard-first", simple = true) { look ->
            SimpleCallScreen(CallScreen.Talking(dana, 0.0), words, captionsRun = true, failure = null, roomIsSilent = true, nobodySpeaks = true, look = look, chosenSize = 34.0, onAnswer = {}, onDecline = {}, onHangUp = {}, onDone = {})
        }
        val note = compose.onNodeWithText(CallText.roomUnheard).assertIsDisplayed()
        note.assert(SemanticsMatcher.expectValue(SemanticsProperties.LiveRegion, LiveRegionMode.Polite))
        note.assertHasNoClickAction()
        compose.onNodeWithTag(HANG_UP).assertIsDisplayed()
        assertTrue(compose.onAllNodesWithText(CallText.nobodySpeaks, useUnmergedTree = true).fetchSemanticsNodes().isEmpty())
        shown(UILanguage.English, dark = true, font = 2f, "room-not-heard-bar") {
            CallBar(dana, since = 0.0, muted = false, microphoneOn = false, roomIsSilent = true, nobodySpeaks = true, endsSoon = false, aloud = false, onMute = {}, onAloud = {}, onHangUp = {}, now = { 151.0 })
        }
        compose.onNodeWithTag(ROOM_NOT_HEARD).assertIsDisplayed().assertHasNoClickAction()
        assertTrue(compose.onAllNodesWithTag(NOBODY_SPEAKS).fetchSemanticsNodes().isEmpty())
    }
}
