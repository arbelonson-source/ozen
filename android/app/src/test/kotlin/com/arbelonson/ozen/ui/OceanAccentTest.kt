package com.arbelonson.ozen.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import com.arbelonson.ozen.CaptionTheme
import com.arbelonson.ozen.core.ContrastRatio
import com.arbelonson.ozen.core.DisplayPreferences.Theme
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertSame
import kotlin.test.assertTrue

class OceanAccentTest {
    @Test
    fun monochromeActionsAndDistinctWarningsInBothModes() {
        for (dark in listOf(false, true)) for (strong in listOf(false, true)) {
            val palette = OzenColors.scheme(dark, strong)
            val ink = if (dark) Color.White else Color.Black
            for (color in listOf(palette.primary, palette.secondary, palette.tertiary)) {
                assertEquals(ink, color)
                readable(color, palette.surface, 7.0)
            }
            val info = palette.secondaryContainer
            assertEquals(info.red, info.blue)
            assertEquals(info.red, info.green)
            val warning = OzenColors.warningContainer(dark)
            assertTrue(warning.red > warning.blue)
            for (ground in listOf(palette.surface, palette.surfaceContainer, palette.surfaceContainerHighest)) {
                readable(palette.outline, ground, 3.0)
                readable(palette.primary, ground, 7.0)
            }
            readable(palette.primary, palette.outline, 3.0)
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
    fun captionControlsKeepTheStandardAndHighContrastSchemesIntact() {
        for (choice in Theme.entries) for (dark in listOf(false, true)) for (extra in listOf(false, true)) {
            if (!extra && (choice == Theme.Paper || choice == Theme.Ocean)) continue
            val look = CaptionTheme.of(choice, dark, extra)
            val base = OzenColors.scheme(!look.isLight, extra || choice == Theme.HighContrast)
            assertSame(base, look.controlColors(choice, base, extra), "$choice dark=$dark extra=$extra")
        }
    }

    @Test
    fun paperAndOceanUsePlainInkAndReadableAccentsThroughoutPauseAndContinue() {
        for (choice in listOf(Theme.Paper, Theme.Ocean)) {
            val look = CaptionTheme.of(choice, systemDark = false)
            val base = OzenColors.scheme(!look.isLight)
            val colors = look.controlColors(choice, base, highContrast = false)
            val tray = colors.surfaceContainer
            assertSame(base, colors)
            assertEquals(base.onPrimary, colors.onPrimary)
            assertEquals(base.onTertiary, colors.onTertiary)
            assertEquals(base.primary, colors.onSurface)
            assertEquals(base.primary, colors.primary)
            assertEquals(base.primary, colors.tertiary)
            assertTrue(tray.red == tray.green && tray.green == tray.blue)
            readable(tray, look.background, 1.15)
            readable(colors.onSurface.copy(alpha = 0.68f), tray)
            readable(colors.onSurface.copy(alpha = 0.52f), tray, 3.0)
            readable(colors.onSurfaceVariant, tray)
            readable(colors.onSurfaceVariant, colors.surfaceContainerHigh)
            readable(colors.primary, colors.outlineVariant, 3.0)
            readable(colors.error, tray)
            readable(OzenColors.statusWarn(!look.isLight), tray)
            readable(OzenColors.statusGood(!look.isLight), tray, 3.0)
            for (step in 0..10) {
                val position = step / 10f
                val fill = lerp(colors.primary, colors.tertiary, position)
                readable(fill, tray)
                readable(lerp(colors.onPrimary, colors.onTertiary, position), fill, 7.0)
                readable(lerp(colors.onSurface, colors.primary, position), tray)
            }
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
    fun extraContrastUsesOppositeInkOnBlackAndWhite() {
        val light = OzenColors.scheme(dark = false, highContrast = true)
        val dark = OzenColors.scheme(dark = true, highContrast = true)
        assertEquals(Color.White, light.surface)
        assertEquals(Color.Black, dark.surface)
        assertEquals(Color.Black, light.primary)
        assertEquals(Color.White, dark.primary)
        assertEquals(Color.Black, light.tertiary)
        assertEquals(Color.White, dark.tertiary)
    }

    private fun readable(foreground: Color, background: Color, minimum: Double = 4.5) {
        val ratio = ContrastRatio.ratio(foreground.rgb(), foreground.alpha.toDouble(), background.rgb())
        assertTrue(ratio >= minimum, "$foreground on $background gives $ratio, below $minimum")
    }

    private fun Color.rgb() = Triple(red.toDouble(), green.toDouble(), blue.toDouble())
}
