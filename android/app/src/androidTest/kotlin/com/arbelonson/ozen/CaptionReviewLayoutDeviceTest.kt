package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.unit.Density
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
class CaptionReviewLayoutDeviceTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    @Test
    fun theStarredCaptionComesBeforeTheLongSpeakerAndTime() {
        val time = 1_700_000_000.0
        val speaker = "Appointment center for the northern district"
        val text = "The appointment is on Thursday"
        val segment = SavedSegment(UUID.randomUUID(), text, speaker, 1, time, true, isStarred = true)
        val line = StarredLine(UUID.randomUUID(), time, segment, sessionTitle = "Visit", languageCode = "en")
        val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OzenApplication
        val saved = object : SavedConversations by app.captions.savedConversations {
            override fun starredLines() = listOf(line)
        }
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(
                    LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f),
                    LocalLayoutDirection provides LayoutDirection.Rtl,
                ) {
                    OzenTheme(dark = true) {
                        Box(Modifier.size(320.dp, 640.dp)) {
                            StarredLinesScreen(saved, marksUncertain = true, emphasizeNumbers = true, captionSize = 24.0, onClose = {}, languageCode = "en")
                        }
                    }
                }
            }
        }
        compose.waitUntil(5_000) { compose.onAllNodesWithText(speaker, useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
        val caption = compose.onNode(hasText(text) and !hasClickAction(), useUnmergedTree = true).getUnclippedBoundsInRoot()
        val clock = compose.onNodeWithText(clockTime(time), useUnmergedTree = true).getUnclippedBoundsInRoot()
        val name = compose.onNodeWithText(speaker, useUnmergedTree = true).getUnclippedBoundsInRoot()
        assertTrue("The caption should lead the row", caption.bottom + 4.dp <= clock.top)
        assertTrue("The name should have its own line", clock.bottom <= name.top)
    }

    @Test
    fun aLongLineKeepsTheFieldsNearTheWordsAndTypingDoesNotMoveThemApart() {
        val line = "station " + "along the river ".repeat(30) + "bridge"
        compose.runOnUiThread {
            compose.activity.setContent { FixWordDialog(line, "en", emptyList(), onSave = { _, _, _ -> }, onDismiss = {}) }
        }
        val first = compose.onNode(hasText("station") or hasContentDescription("station"))
        val last = compose.onNode(hasText("bridge") or hasContentDescription("bridge"))
        val heard = compose.onNode(hasSetTextAction() and hasText(tr("או הקלידו את המילה השגויה", "Or type the wrong word")))
        val written = compose.onNode(hasSetTextAction() and hasText(tr("איך זה צריך להיכתב", "How it should be written")))
        val gap = heard.getUnclippedBoundsInRoot().top - first.getUnclippedBoundsInRoot().top
        assertTrue("Selecting an early word should leave the first field nearby", gap >= 48.dp && gap <= 300.dp)
        last.performScrollTo().assertIsDisplayed().performClick()
        assertEquals("bridge", heard.fetchSemanticsNode().config[SemanticsProperties.EditableText].text)
        fun fieldGap() = written.getUnclippedBoundsInRoot().top - heard.getUnclippedBoundsInRoot().bottom
        written.performScrollTo().performClick()
        val before = fieldGap()
        written.performTextInput("pier")
        assertEquals("The first keystroke moved the field", before.value, fieldGap().value, 1f)
    }
}
