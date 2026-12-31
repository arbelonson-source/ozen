package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.SpokenLanguageNote
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class OnboardingLayoutDeviceTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    private val next get() = compose.onNodeWithText(tr("הבא", "Next"))

    private fun show(scale: Float) {
        val settings = mutableStateOf(AppSettings.default)
        compose.runOnUiThread {
            val models = FakePhoneModels((compose.activity.application as OzenApplication).settings)
            compose.activity.setContent {
                CompositionLocalProvider(
                    LocalDensity provides Density(LocalDensity.current.density, fontScale = scale),
                    LocalLayoutDirection provides LayoutDirection.Rtl,
                ) {
                    OzenTheme(dark = true) {
                        Box(Modifier.size(320.dp, 640.dp)) {
                            OnboardingScreen(
                                settings.value, true, true, true, {}, {}, {}, {},
                                onSpokenLanguage = { settings.value = settings.value.copy().apply { spokenLanguage = it } },
                                phoneModels = models, onAddName = {}, onAddAlert = {}, onFinish = {}, onFontSize = {},
                            )
                        }
                    }
                }
            }
        }
    }

    @Test
    fun theSizeSliderIsVisibleBeforeScrollingAtDoubleTextSize() {
        show(2f)
        next.performClick()
        val slider = compose.onNodeWithContentDescription(tr("גודל טקסט", "Text size")).assertIsDisplayed()
        val progress = compose.onNodeWithContentDescription(tr("%1 מתוך %2", "%1 of %2", listOf("2", "7")))
        assertTrue(progress.getUnclippedBoundsInRoot().bottom <= slider.getUnclippedBoundsInRoot().top)
        assertTrue(slider.getUnclippedBoundsInRoot().bottom + 56.dp <= next.getUnclippedBoundsInRoot().bottom)
        next.assertIsDisplayed().assertHeightIsAtLeast(48.dp).performClick()
        compose.onNodeWithContentDescription(tr("%1 מתוך %2", "%1 of %2", listOf("3", "7"))).assertIsDisplayed()
    }

    @Test
    fun aLanguageWarningIsShownWithTheChoiceWithoutAnotherScroll() {
        show(1f)
        repeat(2) { next.performClick() }
        val language = UILanguage.Amharic
        val row = compose.onNodeWithText(language.spokenName).performScrollTo().performClick().assertIsSelected()
        val note = compose.onNodeWithText(requireNotNull(SpokenLanguageNote.text(language))).assertIsDisplayed()
        val following = compose.onNodeWithText(UILanguage.French.spokenName).getUnclippedBoundsInRoot()
        val warning = note.getUnclippedBoundsInRoot()
        assertTrue(warning.top >= row.getUnclippedBoundsInRoot().bottom && warning.bottom <= following.top)
    }

    @Test
    fun aNarrowNameFieldKeepsItsWidthAtIntermediateTextSizes() {
        show(1.4f)
        repeat(5) { next.performClick() }
        val field = compose.onNode(hasSetTextAction()).performScrollTo().getUnclippedBoundsInRoot()
        val add = compose.onNodeWithText(tr("הוספה", "Add")).getUnclippedBoundsInRoot()
        assertTrue(field.right - field.left >= 260.dp && add.top >= field.bottom)
    }
}
