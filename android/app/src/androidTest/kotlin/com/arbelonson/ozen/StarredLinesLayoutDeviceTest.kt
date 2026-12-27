package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.SavedSegment
import com.arbelonson.ozen.core.StarredLine
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenTheme
import java.util.UUID
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class StarredLinesLayoutDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private fun show(lines: List<StarredLine>, height: Dp) {
        val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OzenApplication
        val saved = object : SavedConversations by app.captions.savedConversations {
            override fun starredLines() = lines
        }
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(
                    LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f),
                    LocalLayoutDirection provides LayoutDirection.Ltr,
                ) {
                    OzenTheme(dark = true) {
                        Box(Modifier.size(320.dp, height)) {
                            StarredLinesScreen(saved, marksUncertain = true, emphasizeNumbers = true, captionSize = 24.0, onClose = {}, languageCode = "en")
                        }
                    }
                }
            }
        }
    }

    @Test
    fun aLongSpeakerUsesTheNextLineAndTheWholeCaptionRemainsOneButton() {
        val time = 1_700_000_000.0
        val speaker = "מזכירות המחלקה לקביעת תורים"
        val text = "יש תור ביום רביעי"
        val segment = SavedSegment(UUID.randomUUID(), text, speaker, 1, time, true, isStarred = true)
        val line = StarredLine(UUID.randomUUID(), time, segment, sessionTitle = "Appointment", languageCode = "he")
        show(listOf(line), 640.dp)
        compose.waitUntil(5_000) { compose.onAllNodesWithText(speaker, useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
        val clock = compose.onNodeWithText(clockTime(time), useUnmergedTree = true).getUnclippedBoundsInRoot()
        val name = compose.onNodeWithText(speaker, useUnmergedTree = true).getUnclippedBoundsInRoot()
        assertTrue("The name was squeezed beside the time", name.top >= clock.bottom)
        assertEquals("The Hebrew name and time should start at the right", clock.right.value, name.right.value, 1f)
        compose.onNodeWithText("Appointment").assert(SemanticsMatcher.keyIsDefined(SemanticsProperties.Heading))
        val row = compose.onNode(hasClickAction() and (hasText(text, substring = true) or hasContentDescription(text, substring = true)))
        val actions = row.fetchSemanticsNode().config
        assertEquals(tr("מעבר לשורה בשיחה", "Jump to this line in the conversation"), actions[SemanticsActions.OnClick].label)
        assertEquals(setOf(tr("העתקה", "Copy"), tr("הסרת הסימון", "Remove the star")), actions[SemanticsActions.CustomActions].map { it.label }.toSet())
    }

    @Test
    fun theEmptyListInstructionsScrollOnAShortScreen() {
        show(emptyList(), 340.dp)
        val title = tr("אין שורות מסומנות", "No starred lines")
        compose.waitUntil(5_000) { compose.onAllNodesWithText(title).fetchSemanticsNodes().isNotEmpty() }
        val page = compose.onNode(SemanticsMatcher.keyIsDefined(SemanticsProperties.VerticalScrollAxisRange))
        val range = page.fetchSemanticsNode().config[SemanticsProperties.VerticalScrollAxisRange]
        assertTrue("The instructions must need scrolling", range.maxValue() > 0f)
        page.performSemanticsAction(SemanticsActions.ScrollBy) { it(0f, range.maxValue()) }
        compose.waitForIdle()
        assertTrue("The bottom of the instructions should be reachable", range.value() >= range.maxValue())
    }
}
