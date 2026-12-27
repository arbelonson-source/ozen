package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.DisplayPreferences.Theme
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class BigTextShortWindowDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val previousLanguage = Localization.language
    private var spoke = false
    private var closed = false

    @After
    fun restoreLanguage() {
        Localization.language = previousLanguage
    }

    private fun button(label: String) =
        compose.onNode(hasClickAction() and (hasText(label) or hasContentDescription(label))).assertIsDisplayed()

    private fun show(language: UILanguage, scale: Float, height: Dp, canSpeak: Boolean) {
        val draft = mutableStateOf("OK")
        compose.runOnUiThread {
            Localization.language = language
            compose.activity.setContent {
                val direction = if (language.isRightToLeft) LayoutDirection.Rtl else LayoutDirection.Ltr
                val density = Density(LocalDensity.current.density, scale)
                CompositionLocalProvider(LocalDensity provides density, LocalLayoutDirection provides direction) {
                    OzenTheme(dark = true, highContrast = true) {
                        Box(Modifier.size(248.dp, height).consumeWindowInsets(WindowInsets.safeDrawing)) {
                            BigTextScreen(
                                text = draft.value, onText = { draft.value = it },
                                look = CaptionTheme.of(Theme.HighContrast, true), captionSize = 64.0,
                                canSpeak = canSpeak, onSpeak = { spoke = true }, onClose = { closed = true }, notSpoken = true,
                            )
                        }
                    }
                }
            }
        }
        val editor = compose.onNode(hasSetTextAction()).assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        assertTrue("Draft squeezed into $editor", editor.height >= with(compose.density) { 80.dp.toPx() })
    }

    @Test
    fun shortHebrewWindowKeepsTheLabelsInReadingOrder() {
        show(UILanguage.Hebrew, 1f, 234.dp, canSpeak = false)
        val labels = listOf("ניקוי", "היפוך", "סגירה").map {
            compose.onNodeWithText(it).assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        }
        assertTrue("Expected one RTL row: $labels", labels.zipWithNext().all { (a, b) -> a.left >= b.right && a.top == b.top })
    }

    @Test
    fun aWarningAndLongLabelsLeaveTheDraftVisibleAndEveryActionReachable() {
        show(UILanguage.German, 2f, 260.dp, canSpeak = true)
        val minTarget = with(compose.density) { 47.5.dp.toPx() }
        for (name in listOf("Löschen", "Drehen", "Sprechen", "Schließen")) {
            val bounds = button(name).fetchSemanticsNode().boundsInRoot
            assertTrue("$name too small: $bounds", bounds.width >= minTarget && bounds.height >= minTarget)
        }
        button("Löschen").performClick()
        button("Wiederherstellen").performClick()
        compose.onNode(hasSetTextAction()).assert(hasText("OK"))
        button("Drehen").performClick()
        compose.onNode(hasSetTextAction()).assertDoesNotExist()
        compose.onNodeWithText("OK").assertIsDisplayed()
        button("Zurück").performClick()
        button("Sprechen").performClick()
        button("Schließen").performClick()
        compose.runOnIdle { assertTrue(spoke && closed) }
    }
}
