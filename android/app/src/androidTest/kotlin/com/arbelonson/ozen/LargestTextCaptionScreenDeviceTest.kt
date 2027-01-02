package com.arbelonson.ozen

import android.os.ParcelFileDescriptor
import android.util.Log
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotDisplayed
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasAnyDescendant
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.hasScrollToIndexAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performScrollToIndex
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.pinch
import androidx.compose.ui.text.TextLayoutResult
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AppLanguage
import com.arbelonson.ozen.core.BatteryWarning
import com.arbelonson.ozen.core.DisplayPreferences
import com.arbelonson.ozen.core.PhoneSound
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.SoundAlert
import com.arbelonson.ozen.core.SoundEventCatalog
import com.arbelonson.ozen.core.TranscriptSegment
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.tr
import java.util.UUID
import java.util.concurrent.atomic.AtomicInteger
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The caption screen at the phone's largest text (font size 2.0) and largest
 * display size on a small phone (720 x 1280 at 360 dpi, 320 dp wide): turned
 * sideways or in half a split screen, a line of captions still shows beside
 * the buttons, and no word of a warning or of the pause button breaks in two.
 * Chinese, which wraps between any two characters, keeps its normal size.
 */
@RunWith(AndroidJUnit4::class)
class LargestTextCaptionScreenDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as OzenApplication
    private val before = app.settings.current.value.copy()
    private var scale = "1.0"
    private var autoRotate = "1"
    private var startDensity = 0
    private var startFontScale = 1f

    @Before
    fun keepTheButtonsUp() {
        scale = shell("settings get system font_scale").trim().takeIf { it.toFloatOrNull() != null } ?: "1.0"
        app.settings.change { it.display = it.display.copy(autoHideControls = false) }
        autoRotate = shell("settings get system accelerometer_rotation").trim().takeIf { it == "0" || it == "1" } ?: "1"
        startDensity = compose.activity.resources.configuration.densityDpi
        startFontScale = compose.activity.resources.configuration.fontScale
    }

    @After
    fun putTheScreenBack() {
        compose.runOnUiThread { CaptionState.clear() }
        app.settings.change {
            it.display = before.display
            it.appLanguage = before.appLanguage
        }
        shell("settings put system user_rotation 0")
        shell("settings put system accelerometer_rotation $autoRotate")
        shell("wm size reset")
        shell("wm density reset")
        shell("settings put system font_scale $scale")
        shell("sync")
        compose.waitUntil(15_000) { !shell("wm size").contains("Override") && !shell("wm density").contains("Override") }
        compose.waitUntil(15_000) {
            runCatching { compose.activity.resources.configuration.let { it.densityDpi == startDensity && it.fontScale == startFontScale } }.getOrDefault(false)
        }
    }

    private fun shell(command: String): String =
        ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).use { it.readBytes().decodeToString() }

    private fun atTheLargestText(size: String, sideways: Boolean = false, language: AppLanguage = AppLanguage.English) =
        resizeWindow(size, sideways, language, 2f)

    private fun resizeWindow(size: String, sideways: Boolean, language: AppLanguage, fontScale: Float) {
        app.settings.change { it.appLanguage = language }
        shell("settings put system font_scale $fontScale")
        shell("wm size $size")
        shell("wm density 360")
        shell("settings put system accelerometer_rotation 0")
        if (!sideways) shell("settings put system user_rotation 0")
        compose.activityRule.scenario.recreate()
        if (sideways) compose.turnTheScreen(sideways = true)
        val (width, height) = size.split("x").map { it.toInt() }
        val expected = if (sideways) height to width else width to height
        compose.waitUntil(15_000) {
            runCatching {
                val configuration = compose.activity.resources.configuration
                val window = compose.activity.windowManager.currentWindowMetrics.bounds
                configuration.fontScale == fontScale && configuration.densityDpi == 360 && window.width() == expected.first && window.height() == expected.second
            }.getOrDefault(false)
        }
        compose.waitForIdle()
    }

    private val said = listOf(
        "Good morning, the doctor will see you in a few minutes",
        "Please bring the letter from the pharmacy",
        "Yes",
    )

    private fun showCaptions(interrupted: Boolean = false) {
        val start = System.currentTimeMillis() / 1_000.0 - 60
        val lines = said.mapIndexed { index, text ->
            TranscriptSegment(UUID.randomUUID(), text, isCommitted = true, startTimestamp = start + index * 8, lastUpdateTimestamp = start + index * 8 + 6)
        }
        compose.runOnUiThread {
            CaptionState.clear()
            CaptionState.show(PipelinePhase.Listening, engine = TranscriptionEngineKind.WhisperKit, interruptedBySystem = interrupted, scheduledRetry = null, segments = lines, listeningStartedAt = start, languageCode = "en")
        }
        compose.waitUntil(5_000) { compose.onAllNodes(hasText(said.last())).fetchSemanticsNodes().isNotEmpty() }
        compose.waitForIdle()
    }

    private fun wholly(node: SemanticsNode) = node.boundsInRoot.height > 0f && node.size.height - node.boundsInRoot.height < 1f && node.size.width - node.boundsInRoot.width < 1f

    private fun assertTheNewestLineShowsAndEveryButtonCanBeReached(where: String) {
        val newest = compose.onAllNodes(hasText(said.last())).fetchSemanticsNodes().first()
        assertTrue("$where: the newest caption line is not wholly on screen beside the buttons: size ${newest.size}, shown ${newest.boundsInRoot}", wholly(newest))
        val pause = compose.onNode(hasTestTag(STATUS_BUTTON))
        for (button in listOf(hasText("Say"), hasText("Clear"), hasText("Settings"), hasText("History"))) {
            val node = compose.onNode(button)
            if (!wholly(node.fetchSemanticsNode())) node.performScrollTo()
            assertTrue("$where: a toolbar button is only partly on screen", wholly(node.fetchSemanticsNode()))
        }
        if (!wholly(pause.fetchSemanticsNode())) pause.performScrollTo()
        assertTrue("$where: the pause button is only partly on screen", wholly(pause.fetchSemanticsNode()))
    }

    @Test
    fun continueAppearsAtTheTopOfAScrolledToolbar() {
        atTheLargestText("720x1280", sideways = true, language = AppLanguage.German)
        showCaptions()
        val past = SoundEventCatalog.event("smoke_detector")!!
        compose.runOnUiThread {
            CaptionState.missedSound(MissedSound(SoundAlert(event = past, confidence = 1.0, timestamp = 0.0), "14:05"))
        }
        val button = compose.onNode(hasTestTag(STATUS_BUTTON))
        compose.onNode(hasScrollAction() and hasAnyDescendant(hasTestTag(STATUS_BUTTON)))
            .performSemanticsAction(SemanticsActions.ScrollBy) { it(0f, 2_000f) }
        compose.waitForIdle()
        assertTrue("Toolbar did not scroll", !wholly(button.fetchSemanticsNode()))
        showCaptions(interrupted = true)
        assertTrue("Continue stayed above the viewport", wholly(button.fetchSemanticsNode()))
    }

    @Test
    fun batteryAndContinueAtDoubleSize() {
        app.settings.change { it.display = it.display.copy(fontSize = DisplayPreferences.maximumFontSize) }
        atTheLargestText("720x1280", sideways = true, language = AppLanguage.German)
        showCaptions(interrupted = true)
        compose.runOnUiThread { CaptionState.battery(BatteryWarning.Low(19)) }
        compose.waitForIdle()
        val warning = tr("הסוללה ב־%1%", "Battery at %1%", listOf("19"))
        val title = compose.onNode(hasText(warning), useUnmergedTree = true).fetchSemanticsNode()
        assertTrue("Battery percentage clipped: ${title.boundsInRoot} of ${title.size}", wholly(title))
        assertTrue(wholly(compose.onNode(hasTestTag(STATUS_BUTTON)).fetchSemanticsNode()))
        assertTrue(wholly(compose.onAllNodes(hasText(said.last())).fetchSemanticsNodes().first()))
    }

    @Test
    fun continueWithAlarms() {
        app.settings.change { it.display = it.display.copy(fontSize = DisplayPreferences.maximumFontSize) }
        resizeWindow("810x1440", true, AppLanguage.German, 2f)
        showCaptions(interrupted = true)
        val past = SoundEventCatalog.event("smoke_detector")!!
        compose.runOnUiThread {
            CaptionState.missedSound(MissedSound(SoundAlert(event = past, confidence = 1.0, timestamp = 0.0), "14:05"))
        }
        compose.waitForIdle()
        fun checkButton() {
            val button = compose.onNode(hasTestTag(STATUS_BUTTON)).fetchSemanticsNode()
            assertTrue("Continue clipped: ${button.size}, shown ${button.boundsInRoot}", wholly(button))
        }
        checkButton()
        val live = SoundEventCatalog.event("carbon_monoxide_alarm")!!
        compose.runOnUiThread {
            CaptionState.battery(BatteryWarning.Low(19))
            CaptionState.sound(SoundAlert(event = live, confidence = 0.9, timestamp = System.currentTimeMillis() / 1_000.0))
        }
        compose.waitForIdle()
        checkButton()
        assertTrue(wholly(compose.onNode(hasText(live.name), useUnmergedTree = true).fetchSemanticsNode()))
        assertTrue(wholly(compose.onAllNodes(hasText(tr("סגירה", "Close")), useUnmergedTree = true).fetchSemanticsNodes().first()))
        assertTrue(wholly(compose.onAllNodes(hasText(said.last())).fetchSemanticsNodes().first()))
    }

    @Test
    fun turnedSidewaysAtTheLargestTextACaptionLineStillShowsBesideTheButtons() {
        atTheLargestText("720x1280", sideways = true)
        showCaptions()
        assertTheNewestLineShowsAndEveryButtonCanBeReached("sideways")
    }

    @Test
    fun sidewaysFaultWordsAreWholeAtDoubleSize() {
        for (language in listOf(AppLanguage.German, AppLanguage.Hebrew, AppLanguage.English)) {
            atTheLargestText("720x1280", sideways = true, language = language)
            val fault = com.arbelonson.ozen.core.PipelineFailure
                .Kind.MicrophonePermissionDenied
            val phase = PipelinePhase.Failed(com.arbelonson.ozen.core.PipelineFailure(fault, "test"))
            compose.runOnUiThread {
                CaptionState.clear()
                CaptionState.show(phase, TranscriptionEngineKind.WhisperKit, false, null, emptyList())
            }
            compose.waitForIdle()
            val status = PhasePresentation(phase, TranscriptionEngineKind.WhisperKit, false, null)
            for (word in listOfNotNull(status.title, status.detail)) {
                val node = compose.onNode(hasText(word), useUnmergedTree = true).fetchSemanticsNode()
                assertTrue("$language $word clipped: ${node.boundsInRoot}", wholly(node))
            }
        }
    }

    @Test
    fun longCallExplanationsKeepContinueVisibleAtDoubleTextSize() {
        for (language in listOf(AppLanguage.Russian, AppLanguage.English, AppLanguage.German, AppLanguage.French)) {
            atTheLargestText("720x1080", language = language)
            showCaptions(interrupted = true)
            fun checkButton(where: String) {
                val button = compose.onNode(hasTestTag(STATUS_BUTTON)).fetchSemanticsNode()
                val font = app.settings.current.value.display.fontSize
                assertTrue("Continue clipped in $language $where: ${button.size}, shown ${button.boundsInRoot}, font $font", wholly(button))
            }
            checkButton("after a call")
            compose.runOnUiThread { CaptionState.battery(BatteryWarning.Low(19)) }
            val warning = tr("הסוללה ב־%1%", "Battery at %1%", listOf("19"))
            compose.waitUntil(5_000) { compose.onAllNodes(hasText(warning), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
            val percentage = compose.onNode(hasText(warning), useUnmergedTree = true).fetchSemanticsNode()
            assertTrue("Battery percentage clipped in $language", wholly(percentage))
            checkButton("with a battery warning")
            app.settings.change { it.display = it.display.copy(fontSize = DisplayPreferences.maximumFontSize) }
            compose.waitForIdle()
            checkButton("with a battery warning and maximum pinch")
            app.settings.change { it.display = before.display.copy(autoHideControls = false) }
        }
    }

    @Test
    fun aTallSourceNoticeKeepsItsFullHeightFromTheFirstFrameSideways() {
        atTheLargestText("720x1280", sideways = true)
        showCaptions()
        val heights = mutableListOf<Int>()
        var quiet = 0
        var frames = 0
        var previousVisible = 0f
        val changes = AtomicInteger()
        var compositions = 0
        val scrollable = hasAnyAncestor(hasScrollAction())
        compose.mainClock.autoAdvance = false
        try {
            onScreenPartComposed = { if (it == "banners") changes.incrementAndGet() }
            compose.runOnUiThread { CaptionState.inputs(emptyList(), null, needsCaptionSource = true) }
            while (frames < 60 && quiet < 3) {
                compose.mainClock.advanceTimeByFrame()
                frames++
                val notice = compose.onAllNodes(hasText(PhoneSound.chooseAgain)).fetchSemanticsNodes().singleOrNull()
                val height = notice?.size?.height ?: 0
                val visible = notice?.boundsInRoot?.height ?: 0f
                val composed = changes.getAndSet(0)
                compositions += composed
                val stable = visible > 0 && visible == previousVisible && height == heights.lastOrNull() && composed == 0
                quiet = if (stable && notice != null && scrollable.matches(notice)) quiet + 1 else 0
                previousVisible = visible
                if (height > 0) heights += height
            }
        } finally {
            onScreenPartComposed = null
            compose.mainClock.autoAdvance = true
        }
        Log.i("OzenLayout", "Source notice: $frames frames, $compositions banner compositions, heights $heights")
        assertEquals("Notice still changing after $frames frames: $heights", 3, quiet)
        assertEquals("Notice resized while opening over $frames frames: $heights", 1, heights.distinct().size)
    }

    @Test
    fun continueAfterACallIsVisibleWithoutScrollingAtDoubleTextSize() {
        atTheLargestText("720x1080", language = AppLanguage.Hebrew)
        showCaptions(interrupted = true)
        val button = compose.onNode(hasTestTag(STATUS_BUTTON)).fetchSemanticsNode()
        assertTrue("Continue clipped after a call: ${button.size}, shown ${button.boundsInRoot}", wholly(button))
    }

    @Test
    fun inHalfASplitScreenAtTheLargestTextACaptionLineStillShowsBesideTheButtons() {
        atTheLargestText("720x640")
        showCaptions()
        assertTheNewestLineShowsAndEveryButtonCanBeReached("half a split screen")
    }

    // A taller status bar can take the same room from a 640 px window.
    @Test
    fun theNewestLineStillFitsWhenSystemBarsTakeMoreOfTheShortWindow() {
        atTheLargestText("720x528")
        showCaptions()
        assertTheNewestLineShowsAndEveryButtonCanBeReached("short window with system bars")
    }

    @Test
    fun atMaximumPinchTheNewestLineAndThePauseButtonFitInAShortWindow() {
        app.settings.change { it.display = it.display.copy(fontSize = 30.0) }
        resizeWindow("720x520", sideways = false, language = AppLanguage.English, fontScale = 1f)
        showCaptions()
        compose.onNode(hasScrollToIndexAction()).performTouchInput {
            pinch(center - Offset(30f, 0f), center - Offset(240f, 0f), center + Offset(30f, 0f), center + Offset(240f, 0f), 400)
        }
        compose.waitUntil(5_000) { app.settings.current.value.display.fontSize == DisplayPreferences.maximumFontSize }
        compose.waitForIdle()
        assertTheNewestLineShowsAndEveryButtonCanBeReached("maximum pinch in a short window")
    }

    private val speaker = "Community centre reception and booking desk"

    private fun showTalk(lines: List<TranscriptSegment>) {
        compose.runOnUiThread {
            CaptionState.show(
                PipelinePhase.Listening, engine = TranscriptionEngineKind.WhisperKit, interruptedBySystem = false,
                scheduledRetry = null, segments = lines, listeningStartedAt = lines.first().startTimestamp,
                languageCode = "en", speakerName = { if (it.speakerClusterID == 1) speaker else null },
            )
        }
        compose.waitForIdle()
    }

    private fun talkBeforeVoiceMatch(): List<TranscriptSegment> {
        app.settings.change { it.display = it.display.copy(fontSize = 30.0, showSpeakerNames = true) }
        atTheLargestText("720x1600")
        val start = System.currentTimeMillis() / 1_000.0 - 48
        val lines = ('A'..'X').mapIndexed { index, letter ->
            val at = start + index * 2
            TranscriptSegment(UUID.randomUUID(), "Line $letter", isCommitted = true, startTimestamp = at, lastUpdateTimestamp = at)
        }
        compose.runOnUiThread { CaptionState.clear() }
        showTalk(lines)
        assertAtBottom(lines.last())
        return lines
    }

    private fun assertAtBottom(last: TranscriptSegment) {
        val list = compose.onNode(hasScrollToIndexAction()).fetchSemanticsNode()
        val words = compose.onNode(hasText(last.text), useUnmergedTree = true).fetchSemanticsNode()
        // The resized window can lay out again between node lookups. Measure both in one frame.
        compose.runOnIdle {
            val viewport = list.boundsInRoot
            assertTrue("newest words clipped: ${words.boundsInRoot} in $viewport", wholly(words))
            assertEquals(viewport.bottom, words.positionInRoot.y + words.size.height, 1f)
        }
    }

    @Test
    fun aLateNameOnThePreviousLineKeepsTheNewestWordsAtTheBottom() {
        val lines = talkBeforeVoiceMatch()
        val previous = lines.lastIndex - 1
        compose.onNode(hasText(lines[previous].text)).assertIsDisplayed()
        val latestHeight = compose.onNode(hasText(lines.last().text)).fetchSemanticsNode().size.height
        showTalk(lines.toMutableList().apply { this[previous] = lines[previous].copy(speakerClusterID = 1) })
        val label = compose.onNode(hasText(speaker), useUnmergedTree = true).fetchSemanticsNode()
        assertTrue("the label must displace a whole line", label.size.height > latestHeight)
        assertAtBottom(lines.last())
        compose.onNode(hasText(jumpToLatestTitle(0))).assertDoesNotExist()
    }

    @Test
    fun readingBackLeavesRoomForWordsAndScrollingToTheEndResumesFollowing() {
        val lines = talkBeforeVoiceMatch()
        for (scale in listOf(1f, 2f)) for (sideways in listOf(false, true)) {
            resizeWindow("720x1600", sideways, AppLanguage.English, scale)
            compose.runOnUiThread { CaptionState.clear() }
            showTalk(lines)
            val list = compose.onNode(hasScrollToIndexAction())
            list.performScrollToIndex(2)
            compose.waitForIdle()
            val viewport = list.fetchSemanticsNode().boundsInRoot
            val buttons = compose.onAllNodes(hasText(jumpToLatestTitle(0))).fetchSemanticsNodes()
            if (!sideways) assertTrue(buttons.isNotEmpty())
            for (button in buttons) {
                assertTrue("overlap at $scale sideways=$sideways", viewport.bottom <= button.boundsInRoot.top)
            }
            list.performScrollToIndex(lines.lastIndex)
            // At double text sideways, even the last line can be taller than the viewport.
            list.performSemanticsAction(SemanticsActions.ScrollBy) { it(0f, 2_000f) }
            compose.waitForIdle()
            val at = lines.last().lastUpdateTimestamp + 2.0
            val next = TranscriptSegment(UUID.randomUUID(), "Next", isCommitted = false, startTimestamp = at, lastUpdateTimestamp = at)
            showTalk(lines + next)
            val words = compose.onNode(hasText(next.text), useUnmergedTree = true).fetchSemanticsNode()
            assertEquals("following at $scale sideways=$sideways", list.fetchSemanticsNode().boundsInRoot.bottom,
                words.positionInRoot.y + words.size.height, 1f)
        }
    }

    @Test
    fun aLateNameWhileRereadingKeepsTheReadingPositionUntilJumpingBack() {
        val lines = talkBeforeVoiceMatch()
        compose.onNode(hasScrollToIndexAction()).performScrollToIndex(2)
        compose.waitForIdle()
        val anchor = compose.onNode(hasText(lines[2].text))
        val top = anchor.fetchSemanticsNode().positionInRoot.y
        val jump = compose.onNode(hasText(jumpToLatestTitle(0)))
        val viewport = compose.onNode(hasScrollToIndexAction()).fetchSemanticsNode().boundsInRoot
        assertTrue("the button covers caption words", viewport.bottom <= jump.fetchSemanticsNode().boundsInRoot.top)
        jump.assertIsDisplayed()
        showTalk(lines.toMutableList().apply { this[3] = lines[3].copy(speakerClusterID = 1) })
        compose.onNode(hasText(speaker), useUnmergedTree = true).assertIsDisplayed()
        assertEquals(top, anchor.fetchSemanticsNode().positionInRoot.y, 1f)
        compose.onNode(hasText(lines.last().text)).assertIsNotDisplayed()
        jump.assertIsDisplayed().performClick()
        compose.waitForIdle()
        assertAtBottom(lines.last())
        jump.assertDoesNotExist()
    }

    @Test
    fun returningToTheBottomByAccessibilityFollowsAWrappingPartial() {
        val lines = talkBeforeVoiceMatch()
        val at = lines.last().lastUpdateTimestamp + 1.0
        val partial = TranscriptSegment(UUID.randomUUID(), "Meet", isCommitted = false, startTimestamp = at, lastUpdateTimestamp = at)
        showTalk(lines + partial)
        assertAtBottom(partial)
        val height = compose.onNode(hasText(partial.text)).fetchSemanticsNode().size.height

        val list = compose.onNode(hasScrollToIndexAction())
        list.performScrollToIndex(2)
        compose.waitForIdle()
        val jump = compose.onNode(hasText(jumpToLatestTitle(0)))
        jump.assertIsDisplayed()
        compose.onNode(hasText(partial.text)).assertIsNotDisplayed()
        list.performScrollToIndex(lines.size)
        compose.waitForIdle()
        assertAtBottom(partial)

        val wrapped = partial.copy(text = "Meet at the park gate", lastUpdateTimestamp = at + 0.5)
        showTalk(lines + wrapped)
        val words = compose.onNode(hasText(wrapped.text)).fetchSemanticsNode()
        assertTrue("the partial must wrap", words.size.height > height)
        assertAtBottom(wrapped)
        jump.assertDoesNotExist()
    }

    private fun wordsBrokenIn(node: SemanticsNode): List<String> {
        val layout = layoutOf(node) ?: return emptyList()
        val text = layout.layoutInput.text.text
        return (0 until layout.lineCount - 1).mapNotNull { line ->
            val end = layout.getLineEnd(line)
            val whole = end <= 0 || end >= text.length || text[end - 1].isWhitespace() || text[end].isWhitespace() || text[end - 1] in "-‐־/"
            if (whole) null else text.substring(0, end).takeLastWhile { !it.isWhitespace() } + " | " + text.substring(end).takeWhile { !it.isWhitespace() }
        }
    }

    private fun assertNoWordBreaksIn(language: AppLanguage, texts: List<String>) {
        val unmeasured = ArrayList<String>()
        val broken = texts.flatMap { text ->
            val nodes = compose.onAllNodes(hasText(text), useUnmergedTree = true).fetchSemanticsNodes()
            if (nodes.none { layoutOf(it) != null }) unmeasured += text
            nodes.flatMap(::wordsBrokenIn)
        }
        assertTrue("$language: no text layout to measure for $unmeasured", unmeasured.isEmpty())
        assertTrue("$language: words broken in two at the largest text: $broken", broken.isEmpty())
    }

    @Test
    fun aCriticalAlarmLeavesPauseAndTheNewestCaptionVisibleInAShortWindow() =
        checkShortAlarm(AppLanguage.English)

    @Test
    fun aHebrewCriticalAlarmFitsWithPauseAndTheNewestCaptionInAShortWindow() =
        checkShortAlarm(AppLanguage.Hebrew)

    private fun checkShortAlarm(language: AppLanguage) {
        app.settings.change { it.display = it.display.copy(fontSize = DisplayPreferences.maximumFontSize) }
        resizeWindow("720x640", sideways = false, language = language, fontScale = 1f)
        showCaptions()
        val alarm = SoundEventCatalog.event("carbon_monoxide_alarm")!!
        compose.runOnUiThread {
            CaptionState.sound(SoundAlert(event = alarm, confidence = 0.9, timestamp = System.currentTimeMillis() / 1_000.0))
        }
        compose.waitUntil(5_000) { compose.onAllNodes(hasText(alarm.name), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
        compose.waitForIdle()
        val pause = compose.onNode(hasTestTag(STATUS_BUTTON) and hasText(tr("השהיה", "Pause")))
        if (!wholly(pause.fetchSemanticsNode())) pause.performScrollTo()
        val button = pause.fetchSemanticsNode()
        val newest = compose.onAllNodes(hasText(said.last())).fetchSemanticsNodes().first()
        val title = compose.onNode(hasText(alarm.name), useUnmergedTree = true).fetchSemanticsNode()
        assertTrue("Alarm name clipped: size ${title.size}, shown ${title.boundsInRoot}", wholly(title))
        assertTrue("Pause clipped during alarm: size ${button.size}, shown ${button.boundsInRoot}", wholly(button))
        assertTrue("Newest caption clipped during alarm: size ${newest.size}, shown ${newest.boundsInRoot}", wholly(newest))
    }

    @Test
    fun aPastAlarmShowsItsTimeAndNameTogetherWithoutScrolling() {
        for (language in listOf(AppLanguage.English, AppLanguage.Hebrew)) {
            atTheLargestText("720x1280", language = language)
            showCaptions()
            val alarm = SoundEventCatalog.event("carbon_monoxide_alarm")!!
            compose.runOnUiThread {
                CaptionState.missedSound(MissedSound(SoundAlert(event = alarm, confidence = 1.0, timestamp = 0.0), "14:05"))
            }
            compose.waitForIdle()
            val title = compose.onNode(hasText(alarm.name), useUnmergedTree = true).fetchSemanticsNode()
            assertTrue("$language clipped ${alarm.name}: ${title.boundsInRoot}", wholly(title))
            val note = missedSoundNote("14:05")
            val node = compose.onNode(hasText(note), useUnmergedTree = true).fetchSemanticsNode()
            val layout = requireNotNull(layoutOf(node))
            val start = note.indexOf("14:05")
            assertTrue(start >= 0 && !layout.hasVisualOverflow)
            for (offset in start until start + 5) {
                val glyph = layout.getBoundingBox(offset).translate(node.positionInRoot)
                val visible = node.boundsInRoot
                assertTrue("$language clipped time $glyph in $visible",
                    glyph.top >= visible.top && glyph.bottom <= visible.bottom &&
                        glyph.left >= visible.left && glyph.right <= visible.right)
            }
        }
    }

    @Test
    fun aCriticalAlarmLeavesTheNewestCaptionVisibleAtTheLargestText() {
        app.settings.change { it.display = it.display.copy(fontSize = DisplayPreferences.maximumFontSize) }
        atTheLargestText("720x1280")
        showCaptions()
        val alarm = SoundEventCatalog.event("carbon_monoxide_alarm")!!
        compose.runOnUiThread {
            CaptionState.sound(SoundAlert(event = alarm, confidence = 0.9, timestamp = System.currentTimeMillis() / 1_000.0))
        }
        compose.waitUntil(5_000) { compose.onAllNodes(hasText(alarm.name), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
        compose.waitForIdle()
        val title = compose.onNode(hasText(alarm.name), useUnmergedTree = true).fetchSemanticsNode()
        assertTrue("alarm name cut off: size ${title.size}, shown ${title.boundsInRoot}", wholly(title))
        assertTheNewestLineShowsAndEveryButtonCanBeReached("during a carbon monoxide alert")
    }

    @Test
    fun warningTitlesAndThePauseButtonKeepWholeWordsAtTheLargestText() {
        for (language in listOf(AppLanguage.German, AppLanguage.Russian, AppLanguage.Hebrew, AppLanguage.Arabic)) {
            atTheLargestText("720x1280", language = language)
            showCaptions()
            compose.runOnUiThread {
                CaptionState.sound(SoundAlert(event = SoundEventCatalog.event("smoke_detector")!!, confidence = 0.9, timestamp = System.currentTimeMillis() / 1_000.0))
                CaptionState.battery(BatteryWarning.Low(19))
            }
            compose.waitForIdle()
            val smoke = SoundEventCatalog.event("smoke_detector")!!.name
            val pause = tr("השהיה", "Pause")
            val battery = tr("הסוללה ב־%1%", "Battery at %1%", listOf("19"))
            compose.waitUntil(5_000) { compose.onAllNodes(hasText(smoke), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
            assertNoWordBreaksIn(language, listOf(smoke, pause, battery))
            compose.runOnUiThread { CaptionState.clear() }
        }
    }

    private fun layoutOf(node: SemanticsNode): TextLayoutResult? {
        val layouts = ArrayList<TextLayoutResult>()
        node.config.getOrNull(SemanticsActions.GetTextLayoutResult)?.action?.invoke(layouts)
        return layouts.firstOrNull()
    }

    @Test
    fun longChineseWarningsAndThePauseButtonKeepTheirSizeAtTheLargestText() {
        atTheLargestText("720x1280", language = AppLanguage.ChineseSimplified)
        showCaptions()
        compose.runOnUiThread {
            CaptionState.sound(SoundAlert(event = SoundEventCatalog.event("smoke_detector")!!, confidence = 0.9, timestamp = System.currentTimeMillis() / 1_000.0))
            CaptionState.battery(BatteryWarning.Critical(9))
        }
        compose.waitForIdle()
        val title = tr("הסוללה ב־%1%", "Battery at %1%", listOf("9"))
        val detail = tr("הטלפון עלול להיכבות באמצע השיחה. חברו אותו למטען.", "The phone might shut down mid-conversation. Plug in a charger.")
        val pause = tr("השהיה", "Pause")
        compose.waitUntil(5_000) { compose.onAllNodes(hasText(detail), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
        val expected = mapOf(title to 16f, detail to 17f, pause to 16f)
        var wrapped = false
        for ((text, size) in expected) {
            val layout = compose.onAllNodes(hasText(text), useUnmergedTree = true).fetchSemanticsNodes().firstNotNullOfOrNull(::layoutOf)
            assertTrue("no text layout for \"$text\"", layout != null)
            wrapped = wrapped || layout!!.lineCount > 1
            assertTrue("\"$text\" shrank to ${layout!!.layoutInput.style.fontSize} for no reason", layout.layoutInput.style.fontSize.value == size)
        }
        assertTrue("no Chinese text wrapped, so the test proves nothing", wrapped)
    }
}
