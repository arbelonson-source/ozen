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
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertHasNoClickAction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeDown
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.CallLineProblem
import com.arbelonson.ozen.core.CallLineState
import com.arbelonson.ozen.core.CallSettings
import com.arbelonson.ozen.core.CallSource
import com.arbelonson.ozen.core.CallText
import com.arbelonson.ozen.core.CallerVoice
import com.arbelonson.ozen.core.CaptionLayout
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
import org.junit.Assert.assertEquals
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

    private fun shown(language: UILanguage, dark: Boolean, font: Float, name: String, whole: Boolean = false, card: Boolean = false, buttons: Boolean = true, content: @Composable (CaptionTheme) -> Unit) {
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
                            when {
                                whole -> content(look)
                                // A card has the window's height at most, as in the app.
                                card -> Column(Modifier.safeDrawingPadding()) { content(look) }
                                else -> Column(Modifier.safeDrawingPadding().verticalScroll(rememberScrollState())) { content(look) }
                            }
                        }
                    }
                }
            }
        }
        compose.waitForIdle()
        checks.assertNothingCutOrOverlapping("$name in $language at $font")
        // The simple screen has no button left once the call is over: it goes away by itself.
        if (buttons) checks.assertEveryControlIsAFingerBig("$name in $language at $font")
        else assertTrue("a button in $name", compose.onAllNodes(hasClickAction()).fetchSemanticsNodes().isEmpty())
        everyControlSaysWhatItDoes("$name in $language")
        if (language == UILanguage.English || language == UILanguage.Hebrew) picture("$name-${language.rawValue}-${if (dark) "dark" else "light"}-${(font * 100).toInt()}")
    }

    // Merged, as a screen reader meets them: a button and its words are one.
    private fun everyControlSaysWhatItDoes(where: String) {
        val controls = compose.onAllNodes(hasClickAction()).fetchSemanticsNodes()
        val silent = controls.filter { it.config.getOrNull(SemanticsProperties.ContentDescription).isNullOrEmpty() && it.config.getOrNull(SemanticsProperties.Text).isNullOrEmpty() && it.config.getOrNull(SemanticsProperties.EditableText) == null }
        assertTrue("$where: ${silent.size} of ${controls.size} controls say nothing to a screen reader", silent.isEmpty())
    }

    private fun picture(name: String) {
        Thread.sleep(700)
        val bitmap = instrumentation.uiAutomation.takeScreenshot() ?: error("no screenshot for $name")
        File(pictures, "call-$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        bitmap.recycle()
    }

    private fun everyWay(name: String, whole: Boolean = false, card: Boolean = false, buttons: Boolean = true, content: @Composable (CaptionTheme) -> Unit) {
        for (language in listOf(UILanguage.English, UILanguage.Hebrew)) for (dark in listOf(false, true)) for (font in listOf(1f, 2f)) shown(language, dark, font, name, whole, card, buttons, content)
        for (language in listOf(UILanguage.German, UILanguage.Russian, UILanguage.Arabic)) shown(language, true, 2f, name, whole, card, buttons, content)
    }

    @Test
    fun theRingingCardFitsWholeInEveryLanguageAndSize() {
        screen("1080x2400", 420)
        everyWay("ringing", card = true) { RingingCard(aunt, onAnswer = {}, onDecline = {}) }
        screen("720x1280", 320)
        everyWay("ringing-small", card = true) { RingingCard(number, onAnswer = {}, onDecline = {}) }
    }

    @Test
    fun theBarInACallFitsWholeInEveryLanguageAndSize() {
        screen("1080x2400", 420)
        everyWay("talking") { CallBar(dana, since = 0.0, muted = false, microphoneOn = true, callerUnheard = false, roomIsSilent = false, nobodySpeaks = false, endsSoon = false, aloud = false, onMute = {}, onAloud = {}, onHangUp = {}, now = { 151.0 }) }
        everyWay("talking-quiet-muted") { CallBar(aunt, since = 0.0, muted = true, microphoneOn = false, callerUnheard = false, roomIsSilent = false, nobodySpeaks = true, endsSoon = true, aloud = true, onMute = {}, onAloud = {}, onHangUp = {}, now = { 14_350.0 }) }
        everyWay("talking-room-not-heard") { CallBar(dana, since = 0.0, muted = false, microphoneOn = false, callerUnheard = false, roomIsSilent = true, nobodySpeaks = true, endsSoon = false, aloud = false, onMute = {}, onAloud = {}, onHangUp = {}, now = { 151.0 }) }
        everyWay("connecting") { CallBar(unknown, since = null, muted = false, microphoneOn = false, callerUnheard = false, roomIsSilent = false, nobodySpeaks = false, endsSoon = false, aloud = false, onMute = {}, onAloud = {}, onHangUp = {}) }
    }

    @Test
    fun everyEndSaysWhyAndFits() {
        screen("1080x2400", 420)
        for (how in CallOver.entries) {
            everyWay("over-${how.name}", card = true) { CallOverCard(CallScreen.Over(if (how == CallOver.Missed) unknown else dana, how, 1_798_700_000.0), onNewLink = if (how == CallOver.Declined) ({}) else null, onClose = {}) }
        }
    }

    private val times = HashMap<UUID, Pair<Double, Double>>()

    private fun said(text: String, id: UUID = UUID.randomUUID(), isFinal: Boolean = true, at: Double = 0.0, until: Double = at + 1): CaptionLine {
        times[id] = at to until
        val rightToLeft = text.first() in '\u05D0'..'\u05EA'
        // Everywhere else a long line gets a break after a sentence.
        return CaptionLine(id, CaptionLayout.displayText(text, if (rightToLeft) "he" else "en"), isFinal, spoken = text, rightToLeft = rightToLeft)
    }

    private fun lines(vararg text: String) = text.mapIndexed { at, words -> said(words, at = at * 10.0) }

    @Test
    fun theSimpleScreenShowsTheCallerTheirWordsAndOneButtonWhole() {
        val hebrew = lines("שלום אמא, מה שלומך?", "אני מגיעה מחר בצהריים, בסביבות שתיים וחצי")
        val english = lines("Hi Mum, how are you?", "I am coming tomorrow at noon, around half past two")
        fun simple(name: String, call: CallScreen, words: Boolean = false, failure: PipelineFailure? = null, nobodySpeaks: Boolean = false, roomIsSilent: Boolean = false, endsSoon: Boolean = false) = everyWay(name, whole = true, buttons = call !is CallScreen.Over) { look ->
            val said = if (!words) emptyList() else if (Localization.language == UILanguage.Hebrew) hebrew else english
            SimpleCallScreen(call, said, captionsRun = true, failure = failure, callerUnheard = roomIsSilent, nobodySpeaks = nobodySpeaks, endsSoon = endsSoon, look = look, chosenSize = 34.0, onAnswer = {}, onDecline = {}, onHangUp = {}, onDone = {}, times = times)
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
        simple("simple-ends-soon", CallScreen.Talking(dana, 0.0), words = true, endsSoon = true)
        simple("simple-lost", CallScreen.Over(dana, CallOver.LineLost, 1_798_700_000.0), words = true)
        simple("simple-over", CallScreen.Over(dana, CallOver.CallerLeft, 1_798_700_000.0))
        screen("1600x2560", 320)
        simple("simple-tablet", CallScreen.Talking(dana, 0.0), words = true)
    }

    @Test
    fun theSimpleScreenAndTheCardFitSideways() {
        screen("2400x1080", 420)
        val words = lines("Hi Mum, how are you?", "I am coming tomorrow at noon")
        everyWay("sideways-simple", whole = true) { look ->
            SimpleCallScreen(CallScreen.Talking(dana, 0.0), words, captionsRun = true, failure = null, callerUnheard = false, nobodySpeaks = false, endsSoon = false, look = look, chosenSize = 34.0, onAnswer = {}, onDecline = {}, onHangUp = {}, onDone = {}, times = times)
        }
        everyWay("sideways-simple-ringing", whole = true) { look ->
            SimpleCallScreen(CallScreen.Ringing(number), emptyList(), captionsRun = false, failure = null, callerUnheard = false, nobodySpeaks = false, endsSoon = false, look = look, chosenSize = 34.0, onAnswer = {}, onDecline = {}, onHangUp = {}, onDone = {})
        }
        everyWay("sideways-ringing", card = true) { RingingCard(dana, onAnswer = {}, onDecline = {}) }
    }

    @Test
    fun theSettingsAndTheLinkPageFitInEveryLanguageAndSize() {
        screen("1080x2400", 420)
        val on = CallSettings(takesCalls = true, nameShownToCallers = "Rivka")
        fun access(state: CallLineState = CallLineState.Ready) = FakeCallLine(state).let { CallsAccess(it, LinkChange(it, kotlinx.coroutines.MainScope())) {} }
        everyWay("settings") { CallsSection(on, access(), quietHours = true, onLink = {}) }
        everyWay("settings-no-microphone") { CallsSection(on, CallsAccess(FakeCallLine(CallLineState.Ready), LinkChange(FakeCallLine(), kotlinx.coroutines.MainScope()), microphoneGranted = { false }) {}, quietHours = false, onLink = {}) }
        everyWay("talking-not-allowed") { CallBar(dana, since = 0.0, muted = false, microphoneOn = false, callerUnheard = true, roomIsSilent = true, nobodySpeaks = false, endsSoon = false, aloud = false, onMute = {}, onAloud = {}, onHangUp = {}, onAllowMicrophone = {}, now = { 151.0 }) }
        everyWay("settings-off") { CallsSection(CallSettings(), access(), quietHours = false, onLink = {}) }
        everyWay("link", whole = true) { CallLinkPage(on, access(), soundsOnly = false, onClose = {}) }
        everyWay("link-not-set-up", whole = true) { CallLinkPage(on, access(CallLineState.NeedsAttention(CallLineProblem.NotSetUp)), soundsOnly = false, onClose = {}) }
    }

    @Test
    fun aRoomThatIsNotHeardIsSaidFirstAnnouncedAndLeavesTheWordsAndHangUpWhole() {
        screen("720x1280", 320)
        val words = lines("I am coming tomorrow at noon")
        shown(UILanguage.English, dark = true, font = 2f, "room-not-heard-first", whole = true) { look ->
            SimpleCallScreen(CallScreen.Talking(dana, 0.0), words, captionsRun = true, failure = null, callerUnheard = true, nobodySpeaks = true, endsSoon = false, look = look, chosenSize = 34.0, onAnswer = {}, onDecline = {}, onHangUp = {}, onDone = {})
        }
        val note = compose.onNodeWithText(CallText.callerUnheard).assertIsDisplayed()
        note.assert(SemanticsMatcher.expectValue(SemanticsProperties.LiveRegion, LiveRegionMode.Polite))
        note.assertHasNoClickAction()
        compose.onNodeWithTag(HANG_UP).assertIsDisplayed()
        assertTrue(compose.onAllNodesWithText(CallText.nobodySpeaks, useUnmergedTree = true).fetchSemanticsNodes().isEmpty())
        shown(UILanguage.English, dark = true, font = 2f, "room-not-heard-bar") {
            CallBar(dana, since = 0.0, muted = false, microphoneOn = false, callerUnheard = false, roomIsSilent = true, nobodySpeaks = true, endsSoon = false, aloud = false, onMute = {}, onAloud = {}, onHangUp = {}, now = { 151.0 })
        }
        compose.onNodeWithTag(ROOM_NOT_HEARD).assertIsDisplayed().assertHasNoClickAction()
        for (part in listOf(CallText.callerUnheard, CallText.roomUnheard, CallText.roomUnheardAlerts)) compose.onNodeWithText(part, substring = true).assertIsDisplayed()
        compose.onNodeWithTag(MUTE_CALL).assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, CallText.microphoneOff)).assertIsOff()
        assertTrue("nobody pressed that button", compose.onAllNodesWithText(CallText.microphoneOff, substring = true, useUnmergedTree = true).fetchSemanticsNodes().isEmpty())
        assertTrue(compose.onAllNodesWithTag(NOBODY_SPEAKS).fetchSemanticsNodes().isEmpty())
    }

    @Test
    fun hangingUpAndDecliningAreTheRedOfEveryTelephoneInLightAndDark() {
        fun assertRed(tag: String, where: String) {
            val pixels = compose.onNodeWithTag(tag).captureToImage().toPixelMap()
            // Between the rounded edge and the picture of the receiver.
            assertEquals(where, Color(0xFFC80000), pixels[pixels.width / 7, pixels.height / 2])
            val drawn = buildSet { for (x in 0 until pixels.width step 2) for (y in 0 until pixels.height step 2) add(pixels[x, y]) }
            assertTrue("$where: no white on it", Color.White in drawn)
        }
        for (dark in listOf(true, false)) {
            val where = if (dark) "in the dark" else "in the light"
            shown(UILanguage.English, dark, 1f, "red-ringing", card = true) { RingingCard(dana, onAnswer = {}, onDecline = {}) }
            assertRed(DECLINE_CALL, "the card $where")
            for (low in listOf(false, true)) {
                shown(UILanguage.English, dark, 1f, "red-bar") { CallBar(dana, 0.0, muted = false, microphoneOn = true, callerUnheard = false, roomIsSilent = false, nobodySpeaks = false, endsSoon = false, aloud = false, onMute = {}, onAloud = {}, onHangUp = {}, low = low, now = { 151.0 }) }
                assertRed(HANG_UP, "the bar $where, low $low")
            }
            for (screen in listOf(CallScreen.Ringing(dana), CallScreen.Talking(dana, 0.0))) {
                shown(UILanguage.English, dark, 1f, "red-simple", whole = true) { look ->
                    SimpleCallScreen(screen, emptyList(), captionsRun = true, failure = null, callerUnheard = false, nobodySpeaks = false, endsSoon = false, look = look, chosenSize = 30.0, onAnswer = {}, onDecline = {}, onHangUp = {}, onDone = {})
                }
                assertRed(if (screen is CallScreen.Ringing) DECLINE_CALL else HANG_UP, "the simple screen $where")
            }
        }
    }

    @Test
    fun theSimpleScreenSaysWhoTheCallIsWithAndBeforeItThatTheNameWasTyped() {
        for ((screen, title) in listOf(CallScreen.Ringing(dana) to CallTexts::who, CallScreen.Connecting(dana) to CallTexts::title, CallScreen.Talking(dana, 0.0) to CallTexts::title)) {
            shown(UILanguage.Hebrew, dark = true, 1f, "simple-title", whole = true) { look ->
                SimpleCallScreen(screen, emptyList(), captionsRun = true, failure = null, callerUnheard = false, nobodySpeaks = false, endsSoon = false, look = look, chosenSize = 30.0, onAnswer = {}, onDecline = {}, onHangUp = {}, onDone = {})
            }
            compose.onNodeWithText(title(dana), substring = true).assertIsDisplayed()
        }
    }

    private val heard = mutableStateOf(emptyList<CaptionLine>())
    private val call = mutableStateOf<CallScreen>(CallScreen.None)
    private var putAway = 0
    private val quiet = mutableStateOf(false)

    private fun reading(lines: List<CaptionLine>, captionSize: Double = 34.0, font: Float = 1f) {
        compose.runOnUiThread { compose.activity.setContent {} }
        compose.waitForIdle()
        heard.value = lines
        call.value = CallScreen.Talking(dana, 0.0)
        compose.runOnUiThread {
            compose.activity.setContent {
                val look = CaptionTheme.of(DisplayPreferences.Theme.Dark, true, false)
                CompositionLocalProvider(
                    LocalDensity provides Density(LocalDensity.current.density, font),
                    LocalLayoutDirection provides if (Localization.language.isRightToLeft) LayoutDirection.Rtl else LayoutDirection.Ltr,
                ) {
                    OzenTheme(dark = true) {
                        SimpleCallScreen(call.value, heard.value, captionsRun = true, failure = null, callerUnheard = false, nobodySpeaks = quiet.value, endsSoon = false, look = look, chosenSize = captionSize, onAnswer = {}, onDecline = {}, onHangUp = {}, onDone = { putAway++ }, times = times)
                    }
                }
            }
        }
        compose.waitForIdle()
    }

    private fun hear(lines: List<CaptionLine>) {
        compose.runOnUiThread { heard.value = lines }
        compose.waitForIdle()
    }

    /** How high one line is: the size of the words is the same for the whole call. */
    private fun oneLine(): Float {
        reading(listOf(said("Hello")))
        return compose.onNodeWithContentDescription("Hello").fetchSemanticsNode().size.height.toFloat()
    }

    private data class Shown(val words: List<String>, val lines: Int)

    /** What stands on the screen, after checking that every line of it is whole. */
    private fun shown(line: Float): Shown {
        val room = compose.onNodeWithTag(SIMPLE_CAPTIONS).fetchSemanticsNode().boundsInRoot
        val parts = compose.onNodeWithTag(SIMPLE_CAPTIONS).fetchSemanticsNode().let { box -> checks.everyNode(inDialog = false).filter { node -> generateSequence(node.parent) { it.parent }.any { it.id == box.id } && node.config.getOrNull(SemanticsProperties.Text) != null } }
        assertTrue("no words", parts.isNotEmpty())
        for (part in parts) {
            assertTrue("cut: ${part.size.height} of ${part.boundsInRoot.height}", checks.wholly(part))
            val lines = part.size.height / line
            assertEquals("${part.size.height} px is not whole lines of $line", Math.round(lines).toFloat(), lines, 0.05f)
        }
        val above = parts.minOf { it.boundsInRoot.top } - room.top
        val words = parts.flatMap { it.config[SemanticsProperties.Text].single().text.split(" ", "\u00A0").map { word -> word.trim { it in "\u200E\u200F\u2068\u2069" } }.filter(String::isNotBlank) }
        val said = heard.value.sumOf { it.spoken.split(" ").size }
        assertTrue("$above px stand empty over the words, with more above", words.size >= said || above < line * (1 + CallWords.PARAGRAPH_GAP))
        return Shown(words, parts.sumOf { Math.round(it.size.height / line) })
    }

    private val numbered = List(90) { "word$it" }

    @Test
    fun theWordsKeepOneSizeAndMoveUpByWholeLines() {
        screen("720x1280", 320)
        val id = UUID.randomUUID()
        val line = oneLine()
        var before = emptyList<String>()
        var most = 0
        for (count in 1..numbered.size) {
            hear(listOf(said(numbered.take(count).joinToString(" "), id, isFinal = count == numbered.size)))
            val now = shown(line)
            assertEquals("the newest word is not there", numbered[count - 1], now.words.last())
            assertEquals("a word is missing in the middle", numbered.subList(numbered.indexOf(now.words.first()), count), now.words)
            if (before.isNotEmpty()) assertTrue("it moved back down", numbered.indexOf(now.words.first()) >= numbered.indexOf(before.first()))
            before = now.words
            most = maxOf(most, now.lines)
        }
        assertTrue("only $most lines fit", most >= 7)
        assertTrue("it never became full, so this shows nothing", before.first() != numbered.first())
        val full = shown(line)
        hear(listOf(said(numbered.dropLast(1).joinToString(" "), id)))
        assertEquals("a correction moved the words", full.words.first(), shown(line).words.first())
        picture("simple-flowing")
    }

    @Test
    fun halfAMinuteWithoutAPauseStaysOneSizeAndOnlyMovesUp() {
        screen("1080x2400", 420)
        Localization.language = UILanguage.Hebrew
        val speech = ("היי אמא מה שלומך אני רק רוצה לספר לך על היום כי היה פה בלגן שלם מהבוקר קודם כול האוטובוס לא הגיע אז הלכתי ברגל עד " +
            "התחנה הבאה ושם פגשתי את רותי מהבניין הישן והיא מוסרת לך דרישת שלום ואומרת שהיא תבוא לבקר אותך ביום שלישי בערב אחרי העבודה " +
            "אחר כך הייתי בבית המרקחת ולקחתי את התרופות שביקשת וגם את המשחה לידיים והרוקחת אמרה לקחת כדור אחד בבוקר ואחד בערב תמיד אחרי האוכל " +
            "אז אני מגיעה אלייך מחר בסביבות שתיים וחצי ונשב לאכול ביחד").split(" ")
        for ((name, captions, font) in listOf(Triple("usual", DisplayPreferences().fontSize, 1f), Triple("largest", DisplayPreferences.maximumFontSize.toDouble(), 2f))) {
            reading(listOf(said("היי")), captions, font)
            val line = compose.onNodeWithContentDescription("היי").fetchSemanticsNode().size.height.toFloat()
            val ids = List(20) { UUID.randomUUID() }
            var first = 0
            var most = 0
            for (count in 1..75) {
                // The engine cuts long speech into rows about every four seconds.
                // A full stop comes into the first line long after it was read.
                hear(speech.take(count).mapIndexed { at, word -> if (at == 1 && count > 40) "$word." else word }.chunked(10).mapIndexed { row, words -> said(words.joinToString(" "), ids[row], isFinal = count > (row + 1) * 10, at = row * 4.0, until = row * 4.0 + (words.size - 1) * 0.4) })
                val now = shown(line)
                assertEquals("$name: the newest word is not there after $count", speech[count - 1], now.words.last())
                val top = count - now.words.size
                assertEquals("$name: a word is missing in the middle after $count", speech.subList(top, count), now.words)
                assertTrue("$name: it moved back down after $count", top >= first)
                first = top
                most = maxOf(most, now.lines)
                if (count == 1 || count % 15 == 0) picture("half-minute-$name-${count * 2 / 5}s")
            }
            assertTrue("$name: it never became full", first > 0)
            assertTrue("$name: only $most lines", most >= if (name == "usual") 9 else 7)
        }
    }

    /** Where every line stands, and how large it is. */
    private fun places() = compose.onNodeWithTag(SIMPLE_CAPTIONS).fetchSemanticsNode().let { box ->
        checks.everyNode(inDialog = false).filter { node -> generateSequence(node.parent) { it.parent }.any { it.id == box.id } && node.config.getOrNull(SemanticsProperties.Text) != null }
    }.map { it.config[SemanticsProperties.Text].single().text to it.boundsInRoot }

    @Test
    fun theEndOfTheCallStandsInThePlaceOfTheButtonAndNoWordMoves() {
        for ((size, name) in listOf("1080x2400" to "ended", "720x1280" to "small-ended", "2400x1080" to "sideways-ended")) {
            screen(size, if (size == "720x1280") 320 else 420)
            for (language in listOf(UILanguage.English, UILanguage.Hebrew)) for (many in listOf(1, 40)) {
                Localization.language = language
                quiet.value = false
                reading(listOf(said(if (language == UILanguage.Hebrew) List(many) { "מילה" }.joinToString(" ") else numbered.take(many).joinToString(" "))))
                val before = places()
                val button = compose.onNodeWithTag(HANG_UP).fetchSemanticsNode().boundsInRoot
                compose.runOnUiThread { quiet.value = true }
                compose.waitForIdle()
                compose.onNodeWithText(CallText.nobodySpeaks).assertIsDisplayed()
                assertEquals("$name: a note moved the words", before, places())
                assertEquals("$name: a note moved the button", button, compose.onNodeWithTag(HANG_UP).fetchSemanticsNode().boundsInRoot)
                for (how in listOf(CallOver.LineLost, CallOver.HungUp)) {
                    compose.runOnUiThread { call.value = CallScreen.Over(dana, how, 1_798_700_000.0) }
                    compose.waitForIdle()
                    assertEquals("$name: the end moved the words", before, places())
                    val said = compose.onNodeWithTag(SIMPLE_SAYING).assertIsDisplayed().fetchSemanticsNode()
                    assertTrue("$name: cut", checks.wholly(said))
                    assertTrue("$name: not where the button was", said.boundsInRoot.overlaps(button))
                    assertTrue(compose.onAllNodesWithTag(HANG_UP).fetchSemanticsNodes().isEmpty())
                }
                if (many == 40) picture("simple-$name-${language.name.lowercase()}")
                compose.runOnUiThread { quiet.value = false }
            }
        }
    }

    @Test
    fun aCallRightAfterAnotherBeginsAtTheBottomAgain() {
        screen("720x1280", 320)
        reading(listOf(said("Hello")))
        val first = places().single().second
        hear(listOf(said(numbered.joinToString(" "))))
        compose.runOnUiThread {
            heard.value = listOf(said("Hello"))
            call.value = CallScreen.Talking(IncomingCall("b", "Noa"), 60.0)
        }
        compose.waitForIdle()
        assertEquals(first, places().single().second)
    }

    @Test
    fun aPauseBeginsAParagraphAndWordsWithoutOneRunOn() {
        screen("720x1280", 320)
        val line = oneLine()
        hear(listOf(said("I am coming tomorrow", at = 10.0), said("at half past two", at = 11.2), said("Do you need anything?", at = 16.0)))
        val parts = checks.everyNode(inDialog = false).mapNotNull { it.config.getOrNull(SemanticsProperties.ContentDescription)?.singleOrNull() }
        assertTrue("$parts", "I am coming tomorrow at half past two" in parts && "Do you need anything?" in parts)
        val hebrew = listOf(said("אני מגיעה מחר בשתיים וחצי", at = 10.0), said("ומביאה איתי את התרופות שביקשת מבית המרקחת", at = 11.2), said("צריך עוד משהו?", at = 20.0))
        hear(hebrew)
        shown(line)
        picture("simple-flowing-hebrew")
    }

    @Test
    fun fiveLinesFitSidewaysAndEveryLineIsWhole() {
        screen("1280x720", 320)
        val line = oneLine()
        hear(listOf(said(numbered.joinToString(" "))))
        val now = shown(line)
        assertTrue("only ${now.lines} lines", now.lines >= 5)
        assertEquals("word89", now.words.last())
        picture("sideways-flowing")
    }

    @Test
    fun aFingerBringsEarlierWordsBackAndTheNewestReturnByThemselves() {
        screen("720x1280", 320)
        val line = oneLine()
        hear(listOf(said(numbered.joinToString(" "))))
        val newest = shown(line)
        compose.mainClock.autoAdvance = false
        compose.onNodeWithTag(SIMPLE_CAPTIONS).performTouchInput { swipeDown(durationMillis = 400) }
        compose.mainClock.advanceTimeBy(1_500)
        val earlier = shown(line)
        assertTrue("nothing came back: ${earlier.words}", numbered.indexOf(earlier.words.first()) < numbered.indexOf(newest.words.first()))
        compose.runOnUiThread { heard.value = listOf(said((numbered + "newer").joinToString(" "), heard.value.single().id)) }
        compose.mainClock.advanceTimeBy(500)
        assertEquals("new words pulled the earlier ones away", earlier.words.first(), shown(line).words.first())
        compose.mainClock.advanceTimeBy(6_000)
        assertEquals("newer", shown(line).words.last())
        compose.mainClock.autoAdvance = true
    }

    @Test
    fun aFingerThatRestsOnTheWordsHoldsThemInTheirPlace() {
        screen("720x1280", 320)
        val line = oneLine()
        hear(listOf(said(numbered.joinToString(" "))))
        val before = shown(line).words
        compose.mainClock.autoAdvance = false
        compose.onNodeWithTag(SIMPLE_CAPTIONS).performTouchInput { down(center) }
        compose.mainClock.advanceTimeBy(100)
        val more = List(12) { "newer$it" }
        compose.runOnUiThread { heard.value = listOf(said((numbered + more).joinToString(" "), heard.value.single().id)) }
        compose.mainClock.advanceTimeBy(8_000)
        assertEquals("the words moved under the finger", before.first(), shown(line).words.first())
        compose.onNodeWithTag(SIMPLE_CAPTIONS).performTouchInput { up() }
        compose.mainClock.advanceTimeBy(6_000)
        assertEquals(more.last(), shown(line).words.last())
        compose.mainClock.autoAdvance = true
    }

    @Test
    fun theLastWordsStayFiveSecondsAfterTheCallAlsoWhenTheyCameLate() {
        screen("720x1280", 320)
        reading(listOf(said("See you")))
        compose.mainClock.autoAdvance = false
        compose.runOnUiThread { call.value = CallScreen.Over(dana, CallOver.CallerLeft, 1_798_700_000.0) }
        compose.mainClock.advanceTimeBy(4_000)
        compose.runOnUiThread { heard.value = listOf(said("See you tomorrow", heard.value.single().id)) }
        compose.mainClock.advanceTimeBy(4_000)
        assertEquals("it closed over words that had just come", 0, putAway)
        compose.mainClock.advanceTimeBy(2_000)
        assertEquals(1, putAway)
        compose.mainClock.autoAdvance = true
    }

    @Test
    fun theFamilyChoosesHowTheCallersVoicePlays() {
        val calls = mutableStateOf(CallSettings(takesCalls = true))
        val line = FakeCallLine(CallLineState.Ready)
        shown(UILanguage.English, dark = false, font = 1f, "settings-voice") {
            CallsSection(calls.value, CallsAccess(line, LinkChange(line, kotlinx.coroutines.MainScope())) { change -> calls.value = change(calls.value) }, quietHours = false, onLink = {})
        }
        for ((name, way) in listOf(CallText.callerVoiceLoud to CallerVoice.Aloud, CallText.callerVoiceNone to CallerVoice.Off, CallText.callerVoiceEar to CallerVoice.Ear)) {
            compose.onNodeWithText(name).performScrollTo().performClick()
            compose.waitForIdle()
            assertEquals(way, calls.value.callerVoice)
        }
    }

    @Test
    fun turningCallsOnSaysWhyTheMicrophoneIsNeededAndWhatHappensWithoutIt() {
        val calls = mutableStateOf(CallSettings())
        val line = FakeCallLine(CallLineState.Ready)
        shown(UILanguage.English, dark = false, font = 1f, "settings-before-microphone") {
            CallsSection(calls.value, CallsAccess(line, LinkChange(line, kotlinx.coroutines.MainScope()), microphoneGranted = { false }) { change -> calls.value = change(calls.value) }, quietHours = false, onLink = {})
        }
        compose.onNodeWithTag(TAKE_CALLS).performClick()
        compose.onNodeWithText(CallTexts.whyMicrophone).assertIsDisplayed()
        compose.onNodeWithText("Not now").performClick()
        compose.onNodeWithText(CallTexts.callersHearNothing).assertIsDisplayed()
        compose.onNodeWithTag(ALLOW_MICROPHONE).assertIsDisplayed()
        assertTrue("calls stay on: the captions work", calls.value.takesCalls)
    }
}
