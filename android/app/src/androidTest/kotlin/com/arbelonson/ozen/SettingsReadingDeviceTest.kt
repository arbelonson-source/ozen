package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.assertWidthIsAtLeast
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.core.DisplayPreferences
import com.arbelonson.ozen.core.QuietHours
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenTheme
import com.arbelonson.ozen.ui.SettingsGroup
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SettingsReadingDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    @Test
    fun sectionMenuMarksTheCurrentGroupAndCanJumpDirectlyToListeningOptions() {
        val menu = tr("חלקי ההגדרות", "Settings sections")
        val whileListening = tr("בזמן ההאזנה", "While listening")
        compose.onNodeWithText(tr("הגדרות", "Settings")).performClick()
        compose.onNodeWithText(menu).performClick()
        val display = compose.onNode(hasText(tr("תצוגה", "Display")) and hasClickAction())
        val listening = compose.onNode(hasText(whileListening) and hasClickAction())
        display.assertIsSelected()
        listening.performScrollTo().performClick()
        compose.onNode(hasText(whileListening) and isHeading()).assertIsDisplayed()
        compose.onNodeWithText(tr("הצגת שמות הדוברים", "Show speaker names")).assertIsDisplayed()
        compose.onNodeWithText(menu).performClick()
        listening.assertIsSelected()
        display.assertIsNotSelected()
        val maintenance = compose.onNode(hasText(tr("תחזוקה", "Maintenance")) and hasClickAction())
        maintenance.performScrollTo().performClick()
        compose.onNodeWithText(tr("אבחון", "Diagnostics")).assertIsDisplayed()
        compose.onNodeWithText(menu).performClick()
        maintenance.assertIsSelected().assertIsDisplayed()
    }

    @Test
    fun plainThemeRowsSelectBothPalettesAndUpdateThePreview() {
        val app = compose.activity.application as OzenApplication
        val before = app.settings.current.value.display.theme
        try {
            compose.onNodeWithText(tr("הגדרות", "Settings")).performClick()
            compose.onNodeWithTag("colorsRow").performScrollTo().performClick()
            for (theme in DisplayPreferences.Theme.entries) {
                val tile = compose.onNode(hasText(CaptionTheme.name(theme)) and hasClickAction(), useUnmergedTree = true)
                if (theme == before) tile.assertIsSelected() else tile.assertIsNotSelected()
            }
            val matchPhone = DisplayPreferences.Theme.MatchPhone
            val phone = compose.onNode(hasText(CaptionTheme.name(matchPhone)) and hasClickAction(), useUnmergedTree = true)
            for (dark in listOf(false, true)) {
                val fixed = if (dark) DisplayPreferences.Theme.Dark else DisplayPreferences.Theme.Light
                compose.onNode(hasText(CaptionTheme.name(fixed)) and hasClickAction(), useUnmergedTree = true).performScrollTo().performClick().assertIsSelected()
                compose.onNodeWithTag("closeColors").performClick()
                val sample = tr("שלום סבתא, נגיע בשש עם שלושה ילדים.", "Hello, Grandma, we’ll arrive at six with three kids.")
                val pixels = compose.onNodeWithText(sample).performScrollTo().captureToImage().toPixelMap()
                val color = CaptionTheme.of(matchPhone, systemDark = dark).background
                var matching = 0
                for (y in 0 until pixels.height step 4) {
                    for (x in 0 until pixels.width step 4) {
                        if (pixels[x, y].toArgb() == color.toArgb()) matching++
                    }
                }
                assertTrue("Missing $color in the preview", matching * 16 > pixels.width * pixels.height / 2)
                compose.onNodeWithTag("colorsRow").performScrollTo().performClick()
            }
            phone.performScrollTo()
            phone.performClick().assertIsSelected()
            assertEquals(DisplayPreferences.Theme.MatchPhone, app.settings.current.value.display.theme)
            compose.onNode(hasText(CaptionTheme.name(DisplayPreferences.Theme.HighContrast)) and hasClickAction(), useUnmergedTree = true).performScrollTo().performClick().assertIsSelected()
            phone.assertIsNotSelected()
        } finally {
            app.settings.change { it.display = it.display.copy(theme = before) }
        }
    }

    @Test
    fun cautionTextStaysReadableOnSettingsCardsInEveryTheme() {
        fun contrast(dark: Boolean, highContrast: Boolean): Float {
            val warning = "Check the address"
            compose.runOnUiThread {
                compose.activity.setContent {
                    OzenTheme(dark, highContrast) {
                        SettingsGroup(modifier = Modifier.windowInsetsPadding(WindowInsets.safeDrawing)) {
                            item { Box(Modifier.padding(16.dp)) { Caution(warning) } }
                        }
                    }
                }
            }
            val pixels = compose.onNodeWithText(warning).captureToImage().toPixelMap()
            var darkest = 1f
            var lightest = 0f
            for (y in 0 until pixels.height) for (x in 0 until pixels.width) {
                val brightness = pixels[x, y].luminance()
                darkest = minOf(darkest, brightness)
                lightest = maxOf(lightest, brightness)
            }
            return (lightest + 0.05f) / (darkest + 0.05f)
        }
        for (dark in listOf(false, true)) {
            val normal = contrast(dark, highContrast = false)
            val stronger = contrast(dark, highContrast = true)
            assertTrue("Settings caution dark=$dark has contrast $normal", normal >= 4.5f)
            assertTrue("Increased contrast dark=$dark gives $stronger after $normal", stronger >= maxOf(7f, normal))
        }
    }

    @Test
    fun narrowRtlSettingsGiveTheSampleRoomAndKeepQuietHourButtonsOffTheLabelAtDoubleText() {
        val app = compose.activity.application as OzenApplication
        val original = app.settings.current.value
        try {
            app.settings.change {
                it.notifyWhenInBackground = true
                it.quietHours = QuietHours(true, 21, 7)
            }
            compose.runOnUiThread {
                compose.activity.setContent {
                    CompositionLocalProvider(
                        LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f),
                        LocalLayoutDirection provides LayoutDirection.Rtl,
                    ) {
                        OzenTheme(dark = true) {
                            Box(Modifier.windowInsetsPadding(WindowInsets.safeDrawing).width(228.dp)) {
                                SettingsScreen(
                                    app.engineSettings, app.settings, onClose = {}, onWords = {}, onWordFixes = {},
                                    onImportantWords = {}, canSay = { false }, onSpeak = {}, diagnostics = app.captions,
                                    speakers = app.captions, onCellularDownloads = {},
                                )
                            }
                        }
                    }
                }
            }
            val sample = tr("שלום סבתא, נגיע בשש עם שלושה ילדים.", "Hello, Grandma, we’ll arrive at six with three kids.")
            compose.onNodeWithText(sample).assertWidthIsAtLeast(160.dp)
            val later = compose.onNodeWithContentDescription(HourStepperText.button(later = true, row = HourStepperText.start()))
            later.performScrollTo().assertWidthIsAtLeast(48.dp).assertHeightIsAtLeast(48.dp)
            val label = compose.onNodeWithText(tr("מתחילות", "Starts")).assertIsDisplayed().fetchSemanticsNode().boundsInRoot
            val button = later.fetchSemanticsNode().boundsInRoot
            assertTrue("Label $label should sit above the button $button", label.bottom <= button.top)
            later.performClick()
            compose.runOnIdle { assertEquals(22, app.settings.current.value.quietHours.startHour) }
        } finally {
            app.settings.change {
                it.notifyWhenInBackground = original.notifyWhenInBackground
                it.quietHours = original.quietHours
            }
        }
    }
}
