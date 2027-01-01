package com.arbelonson.ozen.ui

import androidx.compose.material3.ColorScheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.ui.graphics.Color
import com.arbelonson.ozen.colour
import com.arbelonson.ozen.core.CaptionColours

object OzenColors {
    fun scheme(dark: Boolean, highContrast: Boolean = false): ColorScheme = when {
        dark && highContrast -> DarkHighContrast
        dark -> Dark
        highContrast -> LightHighContrast
        else -> Light
    }

    fun statusGood(dark: Boolean): Color = scheme(dark).onSurfaceVariant
    fun statusWarn(dark: Boolean): Color = if (dark) Color(0xFFFFC56B) else Color(0xFF713D00)
    fun warningContainer(dark: Boolean): Color = CaptionColours.warningContainer(dark).colour()
    fun onWarningContainer(dark: Boolean): Color = CaptionColours.onWarningContainer(dark).colour()

    internal val Light = plain(false, false)
    internal val Dark = plain(true, false)
    internal val LightHighContrast = plain(false, true)
    internal val DarkHighContrast = plain(true, true)

    private fun plain(dark: Boolean, strong: Boolean): ColorScheme {
        val ink = if (dark) Color.White else Color.Black
        val paper = if (dark) Color.Black else Color.White
        fun grey(level: Int): Color {
            val value = if (dark) level else 255 - level
            return Color(value, value, value)
        }
        val base = if (dark) darkColorScheme() else lightColorScheme()
        val group = if (dark) grey(40) else grey(13)
        return base.copy(
            primary = ink, onPrimary = paper, primaryContainer = group, onPrimaryContainer = ink,
            secondary = ink, onSecondary = paper, secondaryContainer = group, onSecondaryContainer = ink,
            tertiary = ink, onTertiary = paper, tertiaryContainer = group, onTertiaryContainer = ink,
            surface = paper, onSurface = ink, background = paper, onBackground = ink,
            surfaceVariant = group, onSurfaceVariant = if (strong) ink else grey(172),
            surfaceTint = Color.Transparent, inversePrimary = paper, inverseSurface = ink, inverseOnSurface = paper,
            outline = grey(139), outlineVariant = grey(80), scrim = Color.Black,
            surfaceBright = if (dark) grey(40) else paper, surfaceDim = if (dark) paper else grey(40),
            surfaceContainerLowest = paper, surfaceContainerLow = grey(14), surfaceContainer = if (dark) group else grey(23),
            surfaceContainerHigh = grey(if (dark) 42 else 25), surfaceContainerHighest = grey(if (dark) 44 else 27),
            error = if (dark) Color(0xFFFFBEBE) else Color(0xFF700008), onError = paper,
            errorContainer = group, onErrorContainer = ink,
        )
    }
}
