package com.arbelonson.ozen.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import com.arbelonson.ozen.CaptionTheme
import com.arbelonson.ozen.core.ContrastRatio
import com.arbelonson.ozen.core.DisplayPreferences.Theme
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class OceanAccentTest {
    @Test
    fun oceanArtworkHasTwoCoolEndpointsAndAWarmAccentInBothModes() {
        for (dark in listOf(false, true)) {
            val palette = OzenColors.scheme(dark)
            with(palette.primary) {
                assertTrue(green > blue && blue > red + 0.25f, "Expected teal, got $this")
            }
            with(palette.tertiary) {
                assertTrue(blue > green + 0.15f && green > red + 0.15f, "Expected sky blue, got $this")
            }
            with(palette.secondary) {
                assertTrue(red > green + 0.12f && green > blue + 0.14f, "Expected amber, got $this")
            }
            val info = palette.secondaryContainer
            val warning = OzenColors.warningContainer(dark)
            assertTrue(info.blue > info.red && warning.red > warning.blue)
        }
    }

    @Test
    fun accentTransitionsStayLegibleAcrossTheToolbarAndPage() {
        for (dark in listOf(false, true)) {
            val palette = OzenColors.scheme(dark)
            for (step in 0..10) {
                val accent = lerp(palette.primary, palette.tertiary, step / 10f)
                readable(lerp(palette.onSurface, palette.primary, step / 10f), palette.surfaceContainer)
                readable(palette.onPrimary, accent)
                readable(accent, palette.surface)
                readable(accent, palette.surfaceContainer)
            }
            for (background in listOf(palette.surfaceContainerLowest, palette.surfaceContainerHighest)) {
                readable(palette.secondary, background)
                readable(palette.tertiary, background)
                readable(palette.outline, background, 3.0)
            }
            readable(palette.onSecondary, palette.secondary)
            readable(palette.onTertiary, palette.tertiary)
            readable(palette.onTertiaryContainer, palette.tertiaryContainer)
        }
    }

    @Test
    fun signalColorsKeepTheirContrastOnEveryCaptionBackground() {
        for (choice in Theme.entries) {
            val look = CaptionTheme.of(choice, systemDark = false)
            val palette = OzenColors.scheme(dark = !look.isLight, highContrast = choice == Theme.HighContrast)
            for (step in 0..10) {
                val position = step / 10f
                readable(lerp(palette.primary, palette.tertiary, position), look.background)
                readable(lerp(OzenColors.statusGood(!look.isLight), palette.primary, position), look.background)
                readable(lerp(OzenColors.statusWarn(!look.isLight), palette.secondary, position), look.background)
            }
        }
    }

    @Test
    fun extraContrastRetainsTheOriginalBlueAccentsOnBlackAndWhite() {
        val light = OzenColors.scheme(dark = false, highContrast = true)
        val dark = OzenColors.scheme(dark = true, highContrast = true)
        assertEquals(Color.White, light.surface)
        assertEquals(Color.Black, dark.surface)
        assertEquals(Color(0xFF08327A), light.primary)
        assertEquals(Color(0xFFD3E2FF), dark.primary)
        assertEquals(Color(0xFF1A5BC4), light.tertiary)
        assertEquals(Color(0xFFA9C7FF), dark.tertiary)
    }

    private fun readable(foreground: Color, background: Color, minimum: Double = 4.5) {
        val ratio = ContrastRatio.ratio(foreground.rgb(), foreground.alpha.toDouble(), background.rgb())
        assertTrue(ratio >= minimum, "$foreground on $background gives $ratio, below $minimum")
    }

    private fun Color.rgb() = Triple(red.toDouble(), green.toDouble(), blue.toDouble())
}
