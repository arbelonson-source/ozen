package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusManager
import androidx.compose.ui.input.InputMode
import androidx.compose.ui.input.InputModeManager
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalInputModeManager
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assertWidthIsAtLeast
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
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
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ToolbarButtonDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val before = Localization.language

    @After
    fun restoreLanguage() {
        Localization.language = before
    }

    private fun checkBar(language: UILanguage, width: Int, scale: Float, rows: Int?, strong: Boolean = false) {
        lateinit var focus: FocusManager
        lateinit var input: InputModeManager
        compose.runOnUiThread {
            Localization.language = language
            compose.activity.setContent {
                val density = Density(LocalDensity.current.density, scale)
                val direction = if (language.isRightToLeft) LayoutDirection.Rtl else LayoutDirection.Ltr
                CompositionLocalProvider(LocalDensity provides density, LocalLayoutDirection provides direction) {
                    focus = LocalFocusManager.current
                    input = LocalInputModeManager.current
                    OzenTheme(dark = true, strongButtons = strong) {
                        Box(Modifier.width(width.dp)) {
                            CaptionToolbar(
                                speaking = false, hasLines = true,
                                onHistory = {}, onSay = {}, onClear = {}, onSettings = {},
                            )
                        }
                    }
                }
            }
        }
        compose.waitForIdle()
        val labels = listOf(
            tr("הגדרות", "Settings"), tr("להגיד", "Say"),
            tr("היסטוריה", "History"), tr("ניקוי", "Clear"),
        )
        val buttons = labels.map { label ->
            val button = compose.onNodeWithText(label).assertIsDisplayed()
            button.assertWidthIsAtLeast(60.dp).assertHeightIsAtLeast(60.dp)
            val layouts = mutableListOf<TextLayoutResult>()
            button.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
            val text = layouts.single()
            assertTrue("$label shrank to ${text.layoutInput.style.fontSize}", text.layoutInput.style.fontSize.value >= (if (rows == null) 13f else 14f))
            assertEquals("$label broke over lines", 1, text.lineCount)
            assertFalse("$label was cut off", text.isLineEllipsized(0))
            button.fetchSemanticsNode()
        }
        assertEquals(buttons.map { it.id }, compose.onAllNodes(hasClickAction()).fetchSemanticsNodes().map { it.id })
        val bounds = buttons.map { it.boundsInRoot }
        val lines = bounds.groupBy { it.top }
        if (rows != null) assertEquals(rows, lines.size)
        else assertTrue("$language $strong $lines", lines.size == 1 || lines.size == 2 && lines.values.all { it.size == 2 })
        bounds.zipWithNext { a, b ->
            val inOrder = if (language.isRightToLeft) b.right <= a.left else a.right <= b.left
            assertTrue("$language buttons out of order: $a then $b", a.bottom <= b.top || a.top == b.top && inOrder)
        }
        val previousMode = compose.runOnIdle { input.inputMode }
        try {
            compose.runOnIdle { input.requestInputMode(InputMode.Keyboard) }
            compose.onNodeWithText(labels.first()).performSemanticsAction(SemanticsActions.RequestFocus)
            compose.onNodeWithText(labels.first()).assertIsFocused()
            for (label in labels.drop(1)) {
                compose.runOnIdle { focus.moveFocus(FocusDirection.Next) }
                compose.onNodeWithText(label).assertIsFocused()
            }
        } finally {
            compose.runOnIdle { input.requestInputMode(previousMode) }
        }
    }

    @Test
    fun ordinaryEnglishKeepsOneRowAtTheThemeSize() {
        checkBar(UILanguage.English, width = 358, scale = 1f, rows = 1)
    }

    @Test
    fun ordinaryHebrewKeepsOneRowAtTheThemeSize() {
        checkBar(UILanguage.Hebrew, width = 358, scale = 1f, rows = 1)
    }

    @Test
    fun smallScreensKeepLongGermanLabelsWholeAtTheLargestToolbarScale() {
        checkBar(UILanguage.German, width = 288, scale = 1.3f, rows = 2)
    }

    @Test
    fun aNarrowHebrewToolbarReadsFromTheRightOnBothRows() {
        checkBar(UILanguage.Hebrew, width = 248, scale = 1.3f, rows = 2)
    }

    @Test
    fun visibleButtonWordsAreInTheSpokenNamesInEveryLanguage() {
        val properties = androidx.compose.ui.semantics.SemanticsProperties
        for (language in UILanguage.entries) {
            compose.runOnUiThread {
                Localization.language = language
                compose.activity.setContent {
                    OzenTheme(dark = true) {
                        androidx.compose.foundation.layout.Column {
                            for (speaking in listOf(false, true)) {
                                CaptionToolbar(speaking, true, {}, {}, {}, {})
                            }
                        }
                    }
                }
            }
            val buttons = compose.onAllNodes(hasClickAction()).fetchSemanticsNodes()
            assertEquals(8, buttons.size)
            for (button in buttons) {
                val visible = button.config[properties.Text].single().text
                val name = if (button.config.contains(properties.ContentDescription)) {
                    button.config[properties.ContentDescription].joinToString()
                } else visible
                assertTrue("$language $visible missing in $name", visible.isNotBlank() && name.contains(visible, ignoreCase = true))
            }
            val pairs = listOf(
                tr("הוספה", "Add") to tr("הוספה למשפטים המוכנים", "Add to quick phrases"),
                tr("מחיקה", "Delete") to tr("מחיקת התיקון %1", "Delete the fix %1", listOf("A")),
                tr("לא ברור", "Unclear") to tr("ייתכן שלא נשמעה נכון. ", "May not have been heard correctly. ").trim(),
            ) + PhasePresentation.Action.entries.mapNotNull { action ->
                val spoken = statusAction(action) ?: return@mapNotNull null
                statusLabel(action, spoken) to spoken
            }
            for ((word, description) in pairs) {
                val spoken = spokenWithLabel(word, description)
                assertTrue("$language $word missing in $spoken", word.isNotBlank() && spoken.contains(word, ignoreCase = true))
                assertTrue(spoken.contains(description))
            }
        }
    }

    @Test
    fun allLanguagesFitAt360InBothButtonModes() {
        for (language in UILanguage.entries) for (strong in listOf(false, true)) {
            checkBar(language, width = 360, scale = 1f, rows = null, strong = strong)
        }
    }
}
