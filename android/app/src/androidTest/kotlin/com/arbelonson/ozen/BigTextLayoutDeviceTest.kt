package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.arbelonson.ozen.core.DisplayPreferences.Theme
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class BigTextLayoutDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val previousLanguage = Localization.language
    private val message = "שלום\nHi"

    @After
    fun restoreLanguage() {
        Localization.language = previousLanguage
    }

    private fun show(language: UILanguage, scale: Float, canSpeak: Boolean) {
        val draft = mutableStateOf(message)
        compose.runOnUiThread {
            Localization.language = language
            compose.activity.setContent {
                val direction = if (language.isRightToLeft) LayoutDirection.Rtl else LayoutDirection.Ltr
                val density = Density(LocalDensity.current.density, scale)
                CompositionLocalProvider(LocalDensity provides density, LocalLayoutDirection provides direction) {
                    OzenTheme(dark = true) {
                        Box(Modifier.width(320.dp)) {
                            BigTextScreen(draft.value, { draft.value = it }, CaptionTheme.of(Theme.HighContrast, true), 64.0, canSpeak, {}, {})
                        }
                    }
                }
            }
        }
        compose.waitForIdle()
    }

    private fun layoutOf(text: String): TextLayoutResult {
        val results = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText(text, useUnmergedTree = true).assertIsDisplayed()
            .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(results) }
        return results.single()
    }

    @Test
    fun largeGermanControlsLeaveRestoreReadableAndReachable() {
        show(UILanguage.German, 2f, canSpeak = true)
        val clear = compose.onNodeWithText("Löschen").getUnclippedBoundsInRoot()
        compose.onNodeWithText("Löschen").performClick()
        val restore = compose.onNodeWithText("Wiederherstellen").getUnclippedBoundsInRoot()
        assertEquals(clear.left, restore.left)
        assertEquals(clear.right, restore.right)
        for (title in listOf("Wiederherstellen", "Drehen", "Sprechen", "Schließen")) {
            val tap = compose.onNodeWithText(title).getUnclippedBoundsInRoot()
            assertTrue("$title too small to tap: $tap", tap.right - tap.left >= 47.5.dp && tap.bottom - tap.top >= 47.5.dp)
            val layout = layoutOf(title)
            assertTrue("$title shrank to ${layout.layoutInput.style.fontSize}", layout.layoutInput.style.fontSize.value >= 12f)
            assertTrue("$title was cut off", !layout.hasVisualOverflow && (0 until layout.lineCount).none { layout.isLineEllipsized(it) })
        }
        compose.onNodeWithText("Wiederherstellen").performClick()
        compose.onNode(hasSetTextAction()).assertIsDisplayed()
        compose.onNodeWithText(message).assertIsDisplayed()
    }

    @Test
    fun bothLinesOfAFlippedMessageAreCentredAtTheChosenSize() {
        show(UILanguage.Hebrew, 1f, canSpeak = false)
        compose.onNodeWithText("היפוך").performClick()
        val layout = layoutOf(message)
        assertEquals(64.sp, layout.layoutInput.style.fontSize)
        assertEquals(2, layout.lineCount)
        for (line in 0..1) {
            val centre = (layout.getLineLeft(line) + layout.getLineRight(line)) / 2
            assertEquals(layout.size.width / 2f, centre, 1f)
        }
    }
}
