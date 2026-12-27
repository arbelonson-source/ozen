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
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotSelected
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
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CorrectionEntryDeviceTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    private fun field(label: String) = compose.onNode(hasSetTextAction() and hasText(label))

    @Test
    fun aTappedPhraseIsEditableAndClearingItDropsTheSelection() {
        compose.runOnUiThread {
            compose.activity.setContent { FixWordDialog("by the see", "en", emptyList(), onSave = { _, _, _ -> }, onDismiss = {}) }
        }
        compose.onNodeWithContentDescription("the").performClick()
        compose.onNodeWithContentDescription("see").performClick()
        val heard = field("Or type the wrong word")
        assertEquals("the see", heard.fetchSemanticsNode().config[SemanticsProperties.EditableText].text)
        heard.performTextClearance()
        compose.onNodeWithContentDescription("see").assertIsNotSelected()
        heard.performTextInput("see")
        heard.assert(hasImeAction(ImeAction.Next)).performImeAction()
        val written = field("How it should be written")
        written.assertIsFocused().performTextInput("a".repeat(WordFixes.MAXIMUM_LENGTH + 1))
        compose.onNodeWithText("Save").assertIsNotEnabled()
        compose.onNodeWithText("Up to 40 letters and spaces in each box.").assertExists()
        written.performTextClearance()
        compose.onNodeWithText("Up to 40 letters and spaces in each box.").assertDoesNotExist()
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
        val heard = field("Heard").assert(hasImeAction(ImeAction.Next)).fetchSemanticsNode()
        val written = field("Written").fetchSemanticsNode()
        assertTrue(written.positionInRoot.y >= heard.positionInRoot.y + heard.size.height - 1)
        compose.onNodeWithContentDescription("Heard שלום, written שלם").assertExists()
        compose.onNodeWithContentDescription("Delete the fix Heard שלום, written שלם").assertExists()
    }
}
