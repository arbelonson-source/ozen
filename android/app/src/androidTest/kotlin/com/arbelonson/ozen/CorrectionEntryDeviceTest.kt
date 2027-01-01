package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasImeAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performTextClearance
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.core.WordFix
import com.arbelonson.ozen.core.WordFixes
import com.arbelonson.ozen.core.tr
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CorrectionEntryDeviceTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    private fun field(label: String) = compose.onNode(hasSetTextAction() and hasText(label))

    private fun word(label: String) = compose.onNode(
        SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Checkbox) and
            (hasContentDescription(label) or hasText(label)),
    )

    @Test
    fun aTappedPhraseIsEditableAndClearingItDropsTheSelection() {
        compose.runOnUiThread {
            compose.activity.setContent { FixWordDialog("by the see", "en", emptyList(), onSave = { _, _, _ -> }, onDismiss = {}) }
        }
        word("the").performClick()
        word("see").performClick()
        val heard = field(tr("או הקלידו את המילה השגויה", "Or type the wrong word"))
        assertEquals("the see", heard.fetchSemanticsNode().config[SemanticsProperties.EditableText].text)
        heard.performTextClearance()
        word("see").assertIsNotSelected()
        heard.performTextInput("see")
        heard.assert(hasImeAction(ImeAction.Next)).performImeAction()
        val written = field(tr("איך זה צריך להיכתב", "How it should be written"))
        written.assertIsFocused().performTextInput("a".repeat(WordFixes.MAXIMUM_LENGTH + 1))
        compose.onNodeWithText(tr("שמירה", "Save")).assertIsNotEnabled()
        val limit = tr("עד %1 אותיות ורווחים בכל שדה.", "Up to %1 letters and spaces in each box.", listOf("40"))
        compose.onNodeWithText(limit).assertExists()
        written.performTextClearance()
        compose.onNodeWithText(limit).assertDoesNotExist()
    }

    @Test
    fun largeRtlCorrectionFieldsHaveTheirOwnRowsAndTalkBackNamesBothParts() {
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(
                    LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f),
                    LocalLayoutDirection provides LayoutDirection.Rtl,
                ) {
                    Column(Modifier.width(288.dp).verticalScroll(rememberScrollState())) {
                        WordFixesSection(listOf(WordFix("שלום", "שלם"))) {}
                    }
                }
            }
        }
        val heard = field(tr("מה שנשמע", "Heard")).assert(hasImeAction(ImeAction.Next)).fetchSemanticsNode()
        val written = field(tr("מה שייכתב", "Written")).fetchSemanticsNode()
        assertTrue(written.positionInRoot.y >= heard.positionInRoot.y + heard.size.height - 1)
        val spoken = tr("נשמע %1, ייכתב %2", "Heard %1, written %2", listOf("שלום", "שלם"))
        compose.onNodeWithContentDescription(spoken).assertExists()
        val delete = tr("מחיקה", "Delete")
        val full = tr("מחיקת התיקון %1", "Delete the fix %1", listOf(spoken))
        compose.onNodeWithContentDescription(if (full.contains(delete, ignoreCase = true)) full else "$delete. $full").assertExists()
    }
}
