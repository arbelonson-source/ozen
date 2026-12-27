package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertWidthIsAtLeast
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenTheme
import com.arbelonson.ozen.ui.OzenTopBar
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class TopBarActionsDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()
    private val originalLanguage = Localization.language

    @After
    fun restoreLanguage() {
        Localization.language = originalLanguage
    }

    @Test
    fun longShareActionGetsItsOwnLineAtDoubleTextSize() {
        checkBar(UILanguage.Ukrainian, 2f, stacked = true)
    }

    @Test
    fun hebrewKeepsBackOnTheRightAndShareOnTheLeftWhenTheyFit() {
        checkBar(UILanguage.Hebrew, 1f, stacked = false)
    }

    @Test
    fun longTextActionsKeepWrappedLinesCentred() {
        val label = "Open the phone’s settings"
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, 2f)) {
                    OzenTheme(dark = false) {
                        Box(Modifier.fillMaxSize()) {
                            TextButton(onClick = {}, modifier = Modifier.width(224.dp)) { Text(label) }
                        }
                    }
                }
            }
        }
        val layout = compose.onNodeWithText(label).assertIsDisplayed().labelLayout()
        assertTrue(layout.lineCount > 1)
        assertFalse(layout.hasVisualOverflow)
        for (line in 0 until layout.lineCount) {
            val center = (layout.getLineLeft(line) + layout.getLineRight(line)) / 2
            assertEquals(layout.size.width / 2f, center, 1.5f)
        }
    }

    private fun SemanticsNodeInteraction.labelLayout(): TextLayoutResult {
        val layouts = mutableListOf<TextLayoutResult>()
        performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        return layouts.single()
    }

    private fun checkBar(language: UILanguage, scale: Float, stacked: Boolean) {
        val direction = if (language.isRightToLeft) LayoutDirection.Rtl else LayoutDirection.Ltr
        val taps = mutableListOf<String>()
        compose.runOnUiThread {
            Localization.language = language
            compose.activity.setContent {
                CompositionLocalProvider(
                    LocalLayoutDirection provides direction,
                    LocalDensity provides Density(LocalDensity.current.density, scale),
                ) {
                    OzenTheme(dark = true) {
                        Box(Modifier.fillMaxSize()) {
                            OzenTopBar(
                                modifier = Modifier.width(264.dp),
                                title = tr("שורות מסומנות", "Starred lines"),
                                onClose = { taps.add("back") },
                                closeLabel = tr("חזרה", "Back"),
                                actions = {
                                    TextButton(onClick = { taps.add("share") }) {
                                        Icon(Icons.Rounded.Share, contentDescription = null, modifier = Modifier.size(18.dp))
                                        Spacer(Modifier.width(8.dp))
                                        Text(tr("שיתוף", "Share"))
                                    }
                                },
                            )
                        }
                    }
                }
            }
        }
        val back = compose.onNodeWithText(tr("חזרה", "Back"))
        val share = compose.onNodeWithText(tr("שיתוף", "Share"))
        for (button in listOf(back, share)) {
            button.assertIsDisplayed().assertHeightIsAtLeast(48.dp).assertWidthIsAtLeast(48.dp)
            val layout = button.labelLayout()
            val label = layout.layoutInput.text.text
            val visible = compose.onNodeWithText(label, useUnmergedTree = true)
                .assertIsDisplayed().fetchSemanticsNode().boundsInRoot
            assertEquals("$label wrapped", 1, layout.lineCount)
            assertEquals("$label was shortened", label.length, layout.getLineEnd(0))
            assertFalse("$label was ellipsized", layout.isLineEllipsized(0))
            assertFalse("$label overflowed vertically", layout.didOverflowHeight)
            // Semantics can reconstruct a paragraph at the available width.
            // Check the entire line against the visible text node inside the button.
            val width = layout.getLineRight(0) - layout.getLineLeft(0)
            assertTrue("$label needs $width px, visible $visible", width <= visible.width + 0.5f)
            assertTrue("$label needs ${layout.size.height} px, visible $visible", layout.size.height <= visible.height + 0.5f)
        }
        val start = back.fetchSemanticsNode().boundsInRoot
        val end = share.fetchSemanticsNode().boundsInRoot
        if (stacked) {
            assertTrue(start.bottom <= end.top)
            assertTrue(start.left < end.left)
        } else {
            assertTrue(start.center.y in end.top..end.bottom)
            assertTrue(end.right <= start.left)
        }
        val heading = compose.onNode(hasText(tr("שורות מסומנות", "Starred lines")) and isHeading())
        assertTrue(heading.fetchSemanticsNode().boundsInRoot.top >= end.bottom)
        share.performClick()
        back.performClick()
        compose.runOnIdle { assertEquals(listOf("share", "back"), taps) }
    }
}
