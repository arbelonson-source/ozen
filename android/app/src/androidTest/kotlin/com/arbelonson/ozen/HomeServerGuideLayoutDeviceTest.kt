package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertWidthIsAtLeast
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.style.ResolvedTextDirection
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.HomeServer
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class HomeServerGuideLayoutDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val previousLanguage = Localization.language

    @After
    fun restoreLanguage() {
        Localization.language = previousLanguage
    }

    private fun show(language: UILanguage, scale: Float) {
        val direction = if (language.isRightToLeft) LayoutDirection.Rtl else LayoutDirection.Ltr
        compose.runOnUiThread {
            Localization.language = language
            compose.activity.setContent {
                CompositionLocalProvider(
                    LocalDensity provides Density(LocalDensity.current.density, fontScale = scale),
                    LocalLayoutDirection provides direction,
                ) {
                    OzenTheme(dark = true, highContrast = true) {
                        Box(Modifier.size(320.dp, 540.dp)) { HomeServerGuideScreen(language, onClose = {}) }
                    }
                }
            }
        }
    }

    @Test
    fun downloadStaysWithItsInstructionsAndBeforeInstallationAtDoubleTextInHebrew() {
        show(UILanguage.Hebrew, 2f)
        val send = compose.onNode(hasText("שליחת קישור ההורדה") and hasClickAction())
        send.performScrollTo().assertIsDisplayed().assertHeightIsAtLeast(48.dp).assertWidthIsAtLeast(260.dp)
        val steps = HomeServerGuide.steps
        val instructions = compose.onNodeWithText(steps[1].second).fetchSemanticsNode()
        val button = send.fetchSemanticsNode()
        val link = compose.onNodeWithText(HomeServer.setupDownload.toString())
        val url = link.fetchSemanticsNode()
        val install = compose.onNodeWithText("3. ${steps[2].first}").fetchSemanticsNode()
        assertTrue("The send action follows the instructions", instructions.positionInRoot.y + instructions.size.height <= button.positionInRoot.y)
        assertTrue("The link follows the send action", button.positionInRoot.y + button.size.height <= url.positionInRoot.y)
        assertTrue("The link precedes installation", url.positionInRoot.y + url.size.height <= install.positionInRoot.y)

        val layouts = mutableListOf<TextLayoutResult>()
        link.performScrollTo().performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        val layout = layouts.single()
        assertTrue(layout.lineCount > 1 && !layout.hasVisualOverflow)
        assertEquals(ResolvedTextDirection.Ltr, layout.getParagraphDirection(0))
    }

    @Test
    fun eachStepHasAHeadingSeparateFromItsInstructions() {
        show(UILanguage.English, 1f)
        HomeServerGuide.steps.forEachIndexed { index, (title, body) ->
            compose.onNodeWithText("${index + 1}. $title").assert(isHeading() and !hasText(body))
            compose.onNodeWithText(body).assertExists()
        }
    }
}
