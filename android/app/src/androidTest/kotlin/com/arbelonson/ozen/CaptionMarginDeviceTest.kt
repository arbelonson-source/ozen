package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.core.DisplayPreferences
import com.arbelonson.ozen.core.tr
import java.util.UUID
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CaptionMarginDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private fun show(
        display: DisplayPreferences,
        direction: LayoutDirection,
        scale: Float = 1f,
        moreContrast: Boolean = true,
        onAskToRepeat: (() -> Unit)? = null,
        density: Density? = null,
        line: () -> CaptionLine,
    ) {
        val look = CaptionTheme.of(display.theme, systemDark = true, moreContrast = moreContrast)
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(
                    LocalLayoutDirection provides direction,
                    LocalDensity provides (density ?: Density(LocalDensity.current.density, fontScale = scale)),
                ) {
                    Box(Modifier.size(300.dp).background(look.background).testTag("page").padding(horizontal = 24.dp)) {
                        CaptionLines(
                            { listOf(line()) }, null, null, display, look, rememberLazyListState(),
                            false, FollowMarks(), Modifier, null, onStar = {}, onOpen = { _, _ -> }, onFix = {}, onName = {},
                            onAskToRepeat = onAskToRepeat, onMarkProblem = {},
                        )
                    }
                }
            }
        }
        compose.waitForIdle()
    }

    private fun checkMargin(words: String, rtl: Boolean, theme: DisplayPreferences.Theme, scale: Float = 1f, moreContrast: Boolean = true) {
        val speaker = "Reception"
        val line = mutableStateOf(
            CaptionLine(UUID.randomUUID(), words, false, speaker = speaker, showsSpeaker = true, rightToLeft = rtl, languageCode = if (rtl) "he" else "en"),
        )
        show(DisplayPreferences(theme = theme), if (rtl) LayoutDirection.Ltr else LayoutDirection.Rtl, scale, moreContrast) { line.value }
        val page = compose.onNodeWithTag("page")
        val frame = page.fetchSemanticsNode().boundsInRoot
        val caption = compose.onNodeWithText(words, substring = true, useUnmergedTree = true)
        val node = caption.fetchSemanticsNode()
        val before = node.boundsInRoot
        assertEquals("caption clipped vertically", node.size.height.toFloat(), before.height, 1f)
        assertEquals("caption clipped horizontally", node.size.width.toFloat(), before.width, 1f)
        val name = compose.onNodeWithText(speaker, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        fun markedRows(right: Boolean): Int {
            val pixels = page.captureToImage().toPixelMap()
            val margin = with(compose.density) { 20.dp.roundToPx() }
            val xs = if (right) pixels.width - margin until pixels.width else 0 until margin
            return ((before.top - frame.top).toInt() until (before.bottom - frame.top).toInt()).count { y ->
                val background = pixels[0, y].luminance() + 0.05f
                xs.any { x ->
                    val ink = pixels[x, y].luminance() + 0.05f
                    maxOf(ink, background) / minOf(ink, background) >= 3f
                }
            }
        }
        assertTrue("no cue beside the unfinished words", markedRows(rtl) > before.height * 0.6f)
        assertEquals(0, markedRows(!rtl))
        assertEquals(if (rtl) name.right else name.left, if (rtl) before.right else before.left, 1f)
        val settled = line.value.copy(isFinal = true)
        compose.runOnIdle { line.value = settled.copy(isProvisionalCommit = true) }
        assertEquals(before, caption.fetchSemanticsNode().boundsInRoot)
        assertTrue("cue disappeared before the words settled", markedRows(rtl) > before.height * 0.6f)
        compose.runOnIdle { line.value = settled }
        assertEquals(before, caption.fetchSemanticsNode().boundsInRoot)
        assertEquals(0, markedRows(rtl))
    }

    @Test
    fun unfinishedEnglishHasALeftMarkerWithoutMovingTheWords() =
        checkMargin("Meet me by the entrance", rtl = false, theme = DisplayPreferences.Theme.Dark)

    @Test
    fun unfinishedHebrewHasARightMarkerAtFullContrast() =
        checkMargin("ניפגש ליד הכניסה", rtl = true, theme = DisplayPreferences.Theme.HighContrast)

    private fun checkLargeMargin(theme: DisplayPreferences.Theme, rtl: Boolean) {
        val words = if (rtl) "מפגש 12:30" else "Meet 12:30"
        checkMargin(words, rtl, theme, scale = 2f, moreContrast = false)
        val layouts = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText(words, substring = true, useUnmergedTree = true)
            .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        val text = layouts.single().layoutInput.text
        val accent = CaptionTheme.of(theme, systemDark = true).text
        for (digit in words.indices.filter { words[it].isDigit() }) {
            assertTrue("missing time accent in $theme", text.spanStyles.any { digit in it.start until it.end && it.item.color == accent && it.item.fontWeight == androidx.compose.ui.text.font.FontWeight.ExtraBold })
        }
    }

    @Test fun oceanKeepsTheLargeEnglishMarkerOnTheLeft() = checkLargeMargin(DisplayPreferences.Theme.Ocean, rtl = false)

    @Test fun oceanKeepsTheLargeHebrewMarkerOnTheRight() = checkLargeMargin(DisplayPreferences.Theme.Ocean, rtl = true)

    @Test fun paperKeepsTheLargeEnglishMarkerOnTheLeft() = checkLargeMargin(DisplayPreferences.Theme.Paper, rtl = false)

    @Test fun paperKeepsTheLargeHebrewMarkerOnTheRight() = checkLargeMargin(DisplayPreferences.Theme.Paper, rtl = true)

    @Test
    fun addingMarksToANamedSpeakerKeepsTheFullWidthForLargeWords() {
        val words = "The train is here"
        val line = mutableStateOf(CaptionLine(UUID.randomUUID(), words, true, speaker = "Sam", showsSpeaker = true, rightToLeft = false))
        show(DisplayPreferences(fontSize = 48.0), LayoutDirection.Ltr) { line.value }
        val caption = compose.onNodeWithText(words, substring = true, useUnmergedTree = true)
        val before = caption.fetchSemanticsNode().boundsInRoot
        compose.runOnIdle { line.value = line.value.copy(starred = true, important = true, unsure = true) }
        val after = caption.fetchSemanticsNode().boundsInRoot
        assertEquals(before.left, after.left, 1f)
        assertEquals(before.width, after.width, 1f)
        assertEquals(before.height, after.height, 1f)
        val name = compose.onNodeWithText("Sam", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        listOf(
            tr("מסומנת כחשובה. ", "Marked as important. ").trim(),
            tr("מכילה מילה חשובה", "Contains an important word"),
            tr("ייתכן שלא נשמעה נכון. ", "May not have been heard correctly. ").trim(),
        ).forEach {
            val mark = compose.onNodeWithContentDescription(it, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
            assertTrue("mark $mark should sit beside $name, above $after", (mark.left > name.right || mark.top > name.bottom) && mark.bottom < after.top)
        }
    }

    @Test
    fun aTapOnTheQuestionMarkAsksThemToRepeatAndTheMarkTakesNoMoreRoomForIt() {
        for (speaker in listOf(null, "Sam")) for (size in listOf(20.0, 48.0)) {
            var asked = 0
            val line = CaptionLine(UUID.randomUUID(), "Take two pills", true, speaker = speaker, showsSpeaker = speaker != null, unsure = true, rightToLeft = false)
            val display = DisplayPreferences(fontSize = size)
            show(display, LayoutDirection.Ltr) { line }
            val words = compose.onNodeWithText("Take two pills", substring = true, useUnmergedTree = true)
            val before = words.fetchSemanticsNode().boundsInRoot
            compose.onNodeWithTag("ask-to-repeat-mark", useUnmergedTree = true).assertDoesNotExist()

            show(display, LayoutDirection.Ltr, onAskToRepeat = { asked += 1 }) { line }
            assertEquals(before, words.fetchSemanticsNode().boundsInRoot)
            compose.onNodeWithTag("ask-to-repeat-mark", useUnmergedTree = true).performClick()
            compose.runOnIdle { assertEquals(1, asked) }
        }
    }

    @Test
    fun oceanLabelsEveryLineOfAnEnglishKeywordCaption() =
        checkKeyword(DisplayPreferences.Theme.Ocean, false, Color(0xFF093C4A), Color(0xFFFFCB66))

    @Test
    fun paperLabelsEveryLineOfAHebrewKeywordCaption() =
        checkKeyword(DisplayPreferences.Theme.Paper, true, Color(0xFFFFF5AB), Color(0xFF995416))

    private fun checkKeyword(theme: DisplayPreferences.Theme, rtl: Boolean, fill: Color, edge: Color) {
        val words = if (rtl) "ניפגש ליד הכניסה אחרי שהרכבת האחרונה תגיע" else "Meet me by the entrance after the last train arrives"
        val line = mutableStateOf(
            CaptionLine(
                UUID.randomUUID(), words, isFinal = true, speaker = if (rtl) "טל" else "Sam", showsSpeaker = true,
                rightToLeft = rtl, languageCode = if (rtl) "he" else "en",
            ),
        )
        val display = DisplayPreferences(theme = theme, fontSize = 24.0, showSpeakerNames = true)
        val direction = if (rtl) LayoutDirection.Rtl else LayoutDirection.Ltr
        // A speaker heading holds the label, leaving the same space for the words before and after marking.
        show(display, direction, moreContrast = false, density = Density(2f)) { line.value }
        val caption = compose.onNodeWithText(words, substring = true, useUnmergedTree = true)
        fun layout(): TextLayoutResult {
            val results = mutableListOf<TextLayoutResult>()
            caption.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(results) }
            return results.single()
        }
        val before = layout()
        val original = caption.fetchSemanticsNode().boundsInRoot
        assertTrue(before.lineCount > 1)
        compose.runOnIdle { line.value = line.value.copy(important = true) }
        val after = layout()
        assertEquals(before.lineCount, after.lineCount)
        val page = compose.onNodeWithTag("page")
        val frame = page.fetchSemanticsNode().boundsInRoot
        val bounds = caption.fetchSemanticsNode().boundsInRoot
        assertTrue("mark displaced caption from $original to $bounds", bounds.bottom - original.bottom <= 12 * 2f)
        val left = (bounds.left - frame.left).toInt()
        val right = (bounds.right - frame.left).toInt()
        val pixels = page.captureToImage().toPixelMap()
        val look = CaptionTheme.of(theme, systemDark = true)
        val expected = List(11) { offset -> if (offset + 2 >= 6) look.text else look.background }
        val mark = compose.onNodeWithContentDescription(tr("מכילה מילה חשובה", "Contains an important word"), useUnmergedTree = true)
        val markBounds = mark.fetchSemanticsNode().boundsInRoot
        assertTrue(markBounds.bottom < bounds.top && markBounds.width > 0f)
        val markerX = if (rtl) right + 9 else left - 10
        for (y in (markBounds.top - frame.top).toInt() until (bounds.bottom - frame.top).toInt()) {
            assertEquals("missing alert edge at $y", look.text, pixels[markerX, y])
        }
        val ink = mark.captureToImage().toPixelMap()
        assertTrue((0 until ink.width).any { x -> (0 until ink.height).any { y -> ink[x, y] != expected.first() } })
        for (row in 0 until after.lineCount) {
            assertEquals(before.getLineStart(row), after.getLineStart(row))
            val y = (bounds.top - frame.top + (after.getLineTop(row) + after.getLineBottom(row)) / 2).toInt()
            val inside = (left until right step 4).map { pixels[it, y] }
            assertTrue("$theme tinted row $row", inside.none { it == fill || it == edge } && inside.count { it == expected.first() } > inside.size / 4)
            val strip = (2..12).map { offset -> pixels[if (rtl) right + offset else left - 1 - offset, y] }
            assertEquals("$theme reading edge on row $row", expected, strip)
        }
    }

    private fun checkStarChange(reduced: Boolean) {
        val previous = ReducedMotion.isOn
        val caption = mutableStateOf(CaptionLine(UUID.randomUUID(), "Hello", true, starred = true, rightToLeft = false))
        try {
            ReducedMotion.isOn = { reduced }
            show(DisplayPreferences(fontSize = 48.0), LayoutDirection.Ltr) { caption.value }
            val star = compose.onNodeWithContentDescription(tr("מסומנת כחשובה. ", "Marked as important. ").trim(), useUnmergedTree = true)
            val width = star.fetchSemanticsNode().boundsInRoot.width
            compose.mainClock.autoAdvance = false
            compose.runOnUiThread { caption.value = caption.value.copy(starred = false) }
            compose.mainClock.advanceTimeBy(80)
            if (reduced) {
                star.assertDoesNotExist()
            } else {
                val leaving = star.fetchSemanticsNode().boundsInRoot.width
                assertTrue("star should shrink before leaving, $width to $leaving", leaving > 0f && leaving < width * 0.95f)
            }
            compose.mainClock.advanceTimeBy(240)
            star.assertDoesNotExist()
            compose.runOnUiThread { caption.value = caption.value.copy(starred = true) }
            compose.mainClock.advanceTimeBy(144)
            val entering = star.fetchSemanticsNode().boundsInRoot.width
            if (reduced) assertEquals(width, entering, 1f) else assertTrue("star should briefly grow, $width to $entering", entering > width * 1.06f)
            compose.mainClock.advanceTimeBy(240)
            assertEquals(width, star.fetchSemanticsNode().boundsInRoot.width, 1f)
        } finally {
            compose.mainClock.autoAdvance = true
            ReducedMotion.isOn = previous
        }
    }

    @Test fun aStarShrinksOnRemovalAndSettlesAfterBeingAdded() = checkStarChange(reduced = false)

    @Test fun reducedMotionSkipsBothStarEffects() = checkStarChange(reduced = true)

    @Test
    fun acrossMidnightTheWrappedDateAndTimeHaveSeparateCenteredLines() {
        val gap = QuietGap(0.0, 200_000.0)
        val caption = CaptionLine(UUID.randomUUID(), "Hi", isFinal = true, afterQuiet = gap)
        show(DisplayPreferences(fontSize = DisplayPreferences.maximumFontSize), LayoutDirection.Rtl, scale = 2f) { caption }
        val results = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText(resumedTime(gap), useUnmergedTree = true)
            .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(results) }
        val text = results.single()
        val em = with(text.layoutInput.density) { text.layoutInput.style.fontSize.toPx() }
        assertTrue(text.lineCount >= 2)
        for (row in 0 until text.lineCount) {
            assertEquals(text.getLineLeft(row), text.size.width - text.getLineRight(row), em * 0.12f)
            if (row > 0) assertTrue(text.getLineBaseline(row) - text.getLineBaseline(row - 1) >= em * 1.2f)
        }
    }
}
