package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.core.WordFixResult
import com.arbelonson.ozen.core.tr
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class FixWordDialogDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private fun heard() = compose.onNode(hasSetTextAction() and hasText(tr("או הקלידו את המילה השגויה", "Or type the wrong word")))
    private fun written() = compose.onNode(hasSetTextAction() and hasText(tr("איך זה צריך להיכתב", "How it should be written")))

    @Test
    fun previewShowsEveryReplacementWithPunctuationAndDisappearsForANoOp() {
        compose.runOnUiThread {
            compose.activity.setContent {
                FixWordDialog("see, see!", "en", emptyList(), onSave = { _, _, _ -> }, onDismiss = {})
            }
        }
        heard().performTextInput("see")
        written().performTextInput("  sea  ")
        val save = compose.onNodeWithText(tr("שמירה", "Save"))
        save.assertIsEnabled()
        val preview = compose.onNodeWithText("sea, sea!").assert(SemanticsMatcher.keyNotDefined(SemanticsProperties.LiveRegion))
        preview.assertIsDisplayed()
        written().assertIsFocused()
        written().performTextReplacement("lake")
        preview.assertDoesNotExist()
        compose.onNodeWithText("lake, lake!").assertExists()
        written().performTextReplacement("see")
        compose.onNodeWithText("lake, lake!").assertDoesNotExist()
        compose.onNodeWithText("see, see!").assertDoesNotExist()
        save.assertIsNotEnabled()
    }

    @Test
    fun aHebrewPreviewReadsFromTheRightWithMotionOff() {
        val before = ReducedMotion.isOn
        try {
            ReducedMotion.isOn = { true }
            compose.runOnUiThread {
                compose.activity.setContent {
                    FixWordDialog("דינה כאן", "he", emptyList(), onSave = { _, _, _ -> }, onDismiss = {})
                }
            }
            heard().performTextInput("דינה")
            written().performTextInput("רינה")
            val layouts = mutableListOf<TextLayoutResult>()
            compose.onNodeWithText("רינה כאן").assertIsDisplayed()
                .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
            assertEquals(LayoutDirection.Rtl, layouts.single().layoutInput.layoutDirection)
        } finally {
            ReducedMotion.isOn = before
        }
    }

    @Test
    fun missingWordReasonStaysAboveSaveWithTheKeyboardOpenAtDoubleText() {
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f)) {
                    FixWordDialog("along the river ".repeat(20), "en", emptyList(), onSave = { _, _, _ -> }, onDismiss = {})
                }
            }
        }
        heard().performScrollTo().performClick().performTextInput("missing")
        heard().performImeAction()
        written().assertIsFocused().performTextInput("riverbank")
        val view = (written().fetchSemanticsNode().root as ViewRootForTest).view
        compose.waitUntil(5_000) {
            compose.runOnUiThread {
                listOf(view, compose.activity.window.decorView).any {
                    ViewCompat.getRootWindowInsets(it)?.isVisible(WindowInsetsCompat.Type.ime()) == true
                }
            }
        }
        val reason = compose.onNodeWithText(tr("המילה הזו לא מופיעה בשורה", "This word is not in the line"))
        val save = compose.onNodeWithText(tr("שמירה", "Save")).assertIsNotEnabled()
        fun checkReason() {
            val node = reason.assertIsDisplayed().fetchSemanticsNode()
            assertEquals("The explanation was clipped", node.size.height.toFloat(), node.boundsInRoot.height, 1f)
            assertTrue(node.boundsInRoot.bottom <= save.assertIsDisplayed().fetchSemanticsNode().boundsInRoot.top)
        }
        checkReason()
        compose.onNodeWithText(tr("הקישו על המילים שנכתבו לא נכון", "Tap the words that came out wrong")).performScrollTo()
        checkReason()
        heard().performTextReplacement("river")
        reason.assertDoesNotExist()
        save.assertIsEnabled()
    }

    @Test
    fun aRefusalGivesWayToThePreviewOnAnEditAndReturnsOnTheNextSave() {
        var refusal by mutableStateOf<WordFixResult?>(null)
        compose.runOnUiThread {
            compose.activity.setContent {
                FixWordDialog("by the see", "en", emptyList(), refusal, onSave = { _, _, _ -> refusal = WordFixResult.LineChanged }, onDismiss = {})
            }
        }
        heard().performTextInput("see")
        written().performTextInput("sea")
        val reason = compose.onNodeWithText(WordFixResult.LineChanged.note!!)
        val save = compose.onNodeWithText(tr("שמירה", "Save"))
        fun refused(preview: String) {
            save.performClick()
            reason.assertExists()
            compose.onNodeWithText(preview).assertDoesNotExist()
        }
        fun edited(preview: String) {
            reason.assertDoesNotExist()
            compose.onNodeWithText(preview).assertExists()
            save.assertIsEnabled()
        }
        refused("by the sea")
        written().performTextReplacement("seat")
        edited("by the seat")
        written().performTextReplacement("sea")
        reason.assertExists()
        compose.onNodeWithText("by the sea").assertDoesNotExist()
        save.assertIsEnabled()
        written().performTextReplacement("seat")
        edited("by the seat")
        refused("by the seat")
        heard().performTextReplacement("the")
        edited("by seat see")
        refused("by seat see")
        compose.onNodeWithContentDescription("by").performScrollTo().performClick()
        edited("seat the see")
    }

    @Test
    fun aPreviewTallerThanTheFormLeavesTheWrittenFieldInViewAtDoubleText() {
        val start = "along the river ".repeat(145)
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f)) {
                    FixWordDialog(start + "bridge", "en", emptyList(), onSave = { _, _, _ -> }, onDismiss = {})
                }
            }
        }
        heard().performScrollTo().performClick().performTextInput("bridge")
        heard().performImeAction()
        written().assertIsFocused()
        val view = (written().fetchSemanticsNode().root as ViewRootForTest).view
        compose.waitUntil(5_000) {
            compose.runOnUiThread {
                listOf(view, compose.activity.window.decorView).any {
                    ViewCompat.getRootWindowInsets(it)?.isVisible(WindowInsetsCompat.Type.ime()) == true
                }
            }
        }
        written().performTextInput("pier")
        compose.waitForIdle()
        val preview = compose.onNodeWithText(start + "pier").fetchSemanticsNode()
        val saveTop = compose.onNodeWithText(tr("שמירה", "Save")).assertIsDisplayed().fetchSemanticsNode().boundsInRoot.top
        assertTrue("Preview height ${preview.size.height} should exceed the space above Save ($saveTop)", preview.size.height > saveTop)
        val field = written().assertIsFocused().assertIsDisplayed().fetchSemanticsNode()
        assertTrue("The written field moved behind Save", field.boundsInRoot.bottom <= saveTop)
        assertEquals("The written field was clipped", field.size.height.toFloat(), field.boundsInRoot.height, 1f)
    }

    @Test
    fun aLineThatGetsShorterWhileItsLastWordIsPickedKeepsTheDialogOpen() {
        var shown by mutableStateOf("we will meet at the station at nine and then go home")
        compose.runOnUiThread {
            compose.activity.setContent { FixWordDialog(shown, languageCode = "en", fixes = emptyList(), onSave = { _, _, _ -> }, onDismiss = {}) }
        }
        compose.onNodeWithContentDescription("home").performClick()
        compose.onNodeWithText("Now type how it should be written").assertExists()
        compose.runOnUiThread { shown = "we will meet at the station" }
        compose.waitForIdle()
        compose.onNodeWithText("Fix a word").assertExists()
        compose.onNodeWithContentDescription("home").assertDoesNotExist()
        compose.onNodeWithText("Now type how it should be written").assertDoesNotExist()
        compose.onNodeWithContentDescription("station").assertIsNotSelected().performClick()
        compose.onNodeWithContentDescription("station").assertIsSelected()
        compose.onNodeWithText("Now type how it should be written").assertExists()
    }

    @Test
    fun aWordOfAHebrewLineIsHandedToTheScreenReaderInHebrew() {
        assumeTrue(Locale.getDefault().language == "en")
        compose.runOnUiThread {
            compose.activity.setContent { FixWordDialog("שלום לכולם", languageCode = "he", fixes = emptyList(), onSave = { _, _, _ -> }, onDismiss = {}) }
        }
        val spoken = compose.onNodeWithText("שלום").fetchSemanticsNode().config[SemanticsProperties.Text].single()
        assertEquals(listOf("he"), spoken.spanStyles.mapNotNull { it.item.localeList?.firstOrNull()?.language })
    }
}
