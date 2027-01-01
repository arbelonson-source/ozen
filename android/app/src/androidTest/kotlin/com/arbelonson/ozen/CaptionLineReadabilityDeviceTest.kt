package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.hasScrollToIndexAction
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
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
class CaptionLineReadabilityDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private fun show(following: Boolean = false, usual: Boolean = false, line: () -> CaptionLine) {
        val display = DisplayPreferences(fontSize = if (usual) 30.0 else DisplayPreferences.maximumFontSize, markUncertainLines = true, showSpeakerNames = true)
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = if (usual) 1f else 2f)) {
                    Box(Modifier.width(300.dp).height(240.dp)) {
                        CaptionLines(
                            { listOf(line()) }, null, null, display, CaptionTheme.of(display.theme, systemDark = true), rememberLazyListState(),
                            following, FollowMarks(), Modifier, null, onStar = {}, onOpen = { _, _ -> }, onFix = {}, onName = {},
                            onAskToRepeat = null, onMarkProblem = {},
                        )
                    }
                }
            }
        }
        compose.waitForIdle()
    }

    private fun layoutOf(text: String, substring: Boolean = false): TextLayoutResult {
        val results = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText(text, substring = substring, useUnmergedTree = true)
            .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(results) }
        return results.single()
    }

    private fun checkMarks(words: String, rtl: Boolean) {
        val line = CaptionLine(UUID.randomUUID(), words, isFinal = true, unsure = true, starred = true, important = true, rightToLeft = rtl)
        show { line }
        val width = compose.onNode(hasScrollToIndexAction()).fetchSemanticsNode().size.width
        val room = layoutOf(words, substring = true).layoutInput.constraints.maxWidth
        assertTrue("only $room of $width px left for the words", room >= width * 0.66f)
        val caption = compose.onNodeWithText(words, substring = true).fetchSemanticsNode().boundsInRoot
        val marks = listOf(
            tr("מסומנת כחשובה. ", "Marked as important. ").trim(),
            tr("מכילה מילה חשובה", "Contains an important word"),
            tr("ייתכן שלא נשמעה נכון. ", "May not have been heard correctly. ").trim(),
        ).map { compose.onNodeWithContentDescription(it).fetchSemanticsNode().boundsInRoot }
        for (mark in marks) {
            assertTrue("mark $mark above $caption", mark.bottom < caption.top && mark.width > 0 && mark.height > 0)
        }
        for (one in marks) for (other in marks) if (one !== other) {
            assertTrue("overlapping marks $one and $other", !one.overlaps(other))
        }
    }

    @Test
    fun simultaneousMarksKeepRoomForLargeEnglishWords() = checkMarks("Meet here", rtl = false)

    @Test
    fun simultaneousMarksKeepRoomForLargeHebrewWords() = checkMarks("ניפגש כאן", rtl = true)

    @Test
    fun marksAddAtMostTwelveDpAtTheUsualSize() {
        val words = "Meet here"
        val line = mutableStateOf(CaptionLine(UUID.randomUUID(), words, true, speaker = "Sam", showsSpeaker = true, rightToLeft = false))
        show(usual = true) { line.value }
        fun bounds() = compose.onNodeWithText(words, substring = true).fetchSemanticsNode().boundsInRoot
        val plain = bounds()
        compose.runOnIdle { line.value = line.value.copy(important = true, starred = true, unsure = true) }
        val marked = bounds()
        assertEquals(plain.height, marked.height, 1f)
        assertTrue("$plain became $marked", marked.bottom - plain.bottom <= with(compose.density) { 12.dp.toPx() })
    }

    @Test
    fun unnamedMarksCostAtMostTwentyDpAtUsualSize() {
        val words = "Meet here after the evening lecture"
        val base = CaptionLine(UUID.randomUUID(), words, true, rightToLeft = false)
        val line = mutableStateOf(base)
        show(usual = true) { line.value }
        fun bottom() = compose.onNodeWithText(words, substring = true).fetchSemanticsNode().boundsInRoot.bottom
        val plain = bottom()
        for (marked in listOf(base.copy(important = true), base.copy(unsure = true))) {
            compose.runOnIdle { line.value = marked }
            assertTrue("Extra height ${bottom() - plain}", bottom() - plain <= with(compose.density) { 20.dp.toPx() } + 1)
        }
    }

    @Test
    fun addingAStarToAKeywordKeepsTheReadingEdgeStill() {
        val words = "ניפגש כאן"
        val line = mutableStateOf(CaptionLine(UUID.randomUUID(), words, isFinal = true, important = true, rightToLeft = true))
        show { line.value }
        val before = layoutOf(words, substring = true)
        compose.runOnIdle { line.value = line.value.copy(starred = true) }
        compose.onNodeWithContentDescription(tr("מסומנת כחשובה. ", "Marked as important. ").trim()).assertExists()
        val after = layoutOf(words, substring = true)
        assertEquals(before.layoutInput.constraints.maxWidth, after.layoutInput.constraints.maxWidth)
        assertEquals(before.lineCount, after.lineCount)
    }

    @Test
    fun wrappedSpeakerNamesKeepSpaceBetweenTheLinesAtLargeSizes() {
        val speaker = "Community centre reception"
        val line = CaptionLine(UUID.randomUUID(), "Hi", isFinal = true, speaker = speaker, showsSpeaker = true, rightToLeft = false)
        show { line }
        val name = layoutOf(speaker)
        assertTrue(name.lineCount >= 2)
        val size = with(name.layoutInput.density) { name.layoutInput.style.fontSize.toPx() }
        val step = name.getLineBaseline(1) - name.getLineBaseline(0)
        assertTrue("only $step px between baselines at $size px", step >= size * 1.2f)
    }

    @Test
    fun aSpeakerNameAddedAfterTheWordsKeepsTheLatestWordsInView() {
        val line = mutableStateOf(CaptionLine(UUID.randomUUID(), "Hi", isFinal = true, rightToLeft = false))
        show(following = true) { line.value }
        compose.runOnIdle {
            line.value = line.value.copy(speaker = "Community centre reception and booking desk", showsSpeaker = true)
        }
        val screen = compose.onNode(hasScrollToIndexAction()).fetchSemanticsNode().boundsInRoot
        val words = compose.onNodeWithText("Hi", substring = true).fetchSemanticsNode()
        assertEquals(screen.bottom, words.positionInRoot.y + words.size.height, 1f)
    }
}
