package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextInput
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

    private fun showWithOnlyVoice(installed: UILanguage) {
        val draft = mutableStateOf(message)
        compose.runOnUiThread {
            Localization.language = UILanguage.English
            compose.activity.setContent {
                val voice = UILanguage.forSpeaking(draft.value, otherwise = UILanguage.English)
                CompositionLocalProvider(
                    LocalDensity provides Density(LocalDensity.current.density, 1f),
                    LocalLayoutDirection provides LayoutDirection.Ltr,
                ) {
                    OzenTheme(dark = true) {
                        Box(Modifier.size(320.dp, 260.dp).consumeWindowInsets(WindowInsets.safeDrawing)) {
                            BigTextScreen(
                                draft.value, { draft.value = it }, CaptionTheme.of(Theme.Dark, true), 52.0,
                                canSpeak = voice == installed, onSpeak = {}, onClose = {},
                            )
                        }
                    }
                }
            }
        }
        compose.waitForIdle()
    }

    @Test
    fun restoreStaysInPlaceWhenOnlyTheEmptyDraftHasAVoice() {
        showWithOnlyVoice(UILanguage.English)
        compose.onNodeWithText("Speak").assertDoesNotExist()
        val clear = compose.onNodeWithText("Clear")
        val bounds = clear.getUnclippedBoundsInRoot()
        clear.performClick()
        assertEquals(bounds, compose.onNodeWithText("Restore").getUnclippedBoundsInRoot())
        compose.onNodeWithText("Speak").assertDoesNotExist()
        compose.onNode(hasSetTextAction()).performTextInput("Hi")
        compose.onNodeWithText("Restore").assertDoesNotExist()
        compose.onNodeWithText("Speak").assertIsEnabled()
    }

    @Test
    fun restoreKeepsTheDisabledSpeakButtonWhenTheEmptyDraftHasNoVoice() {
        showWithOnlyVoice(UILanguage.Hebrew)
        compose.onNodeWithText("Speak").assertIsEnabled()
        val clear = compose.onNodeWithText("Clear")
        val bounds = clear.getUnclippedBoundsInRoot()
        clear.performClick()
        val restore = compose.onNodeWithText("Restore")
        assertEquals(bounds, restore.getUnclippedBoundsInRoot())
        compose.onNodeWithText("Speak").assertIsNotEnabled()
        restore.performClick()
        compose.onNodeWithText(message).assertIsDisplayed()
        compose.onNodeWithText("Speak").assertIsEnabled()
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
        // The keyboard can move Flip during a tap. Check that the read-only
        // message has replaced the editor before measuring the same words.
        compose.onNodeWithText("היפוך").assertIsDisplayed().performSemanticsAction(SemanticsActions.OnClick)
        compose.onNode(hasSetTextAction()).assertDoesNotExist()
        val layout = layoutOf(message)
        assertEquals(64.sp, layout.layoutInput.style.fontSize)
        assertEquals(2, layout.lineCount)
        for (line in 0..1) {
            val centre = (layout.getLineLeft(line) + layout.getLineRight(line)) / 2
            assertEquals(layout.size.width / 2f, centre, 1f)
        }
    }
}
