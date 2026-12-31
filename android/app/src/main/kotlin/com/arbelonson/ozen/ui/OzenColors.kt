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

    fun statusGood(dark: Boolean): Color = scheme(dark).primary

    /** Amber for a paused or waiting status line, its icon and title: 5.3:1 on the light status bar, above the 4.5:1 text needs. */
    fun statusWarn(dark: Boolean): Color = if (dark) Color(0xFFFFB74D) else Color(0xFF8A5000)

    /** Amber notice card for trouble that is not an emergency: text on it passes AA. */
    fun warningContainer(dark: Boolean): Color = CaptionColours.warningContainer(dark).colour()

    fun onWarningContainer(dark: Boolean): Color = CaptionColours.onWarningContainer(dark).colour()

    internal val Light = lightColorScheme(
        primary = Color(0xFF00746C),
        onPrimary = Color(0xFFFFFFFF),
        primaryContainer = Color(0xFFD7EFEC),
        onPrimaryContainer = Color(0xFF003A40),
        secondary = Color(0xFF00746C),
        onSecondary = Color(0xFFFFFFFF),
        secondaryContainer = Color(0xFFD7EFEC),
        onSecondaryContainer = Color(0xFF003A40),
        tertiary = Color(0xFF00746C),
        onTertiary = Color(0xFFFFFFFF),
        tertiaryContainer = Color(0xFFD7EFEC),
        onTertiaryContainer = Color(0xFF003A40),
        background = Color(0xFFECEEF0),
        onBackground = Color(0xFF0D1117),
        surface = Color(0xFFECEEF0),
        onSurface = Color(0xFF0D1117),
        surfaceVariant = Color(0xFFE6E8EB),
        onSurfaceVariant = Color(0xFF5A6472),
        surfaceTint = Color(0xFF00746C),
        inverseSurface = Color(0xFF0D1117),
        inverseOnSurface = Color(0xFFECEEF0),
        inversePrimary = Color(0xFF55D6C6),
        outline = Color(0xFF5A6472),
        outlineVariant = Color(0xFFE6E8EB),
        scrim = Color(0xFF000000),
        error = Color(0xFFB3261E),
        onError = Color(0xFFFFFFFF),
        errorContainer = Color(0xFFF9DEDC),
        onErrorContainer = Color(0xFF410E0B),
        surfaceBright = Color(0xFFFFFFFF),
        surfaceDim = Color(0xFFECEEF0),
        surfaceContainerLowest = Color(0xFFFAFAFB),
        surfaceContainerLow = Color(0xFFF1F2F4),
        surfaceContainer = Color(0xFFFFFFFF),
        surfaceContainerHigh = Color(0xFFEDEFF1),
        surfaceContainerHighest = Color(0xFFE6E8EB),
    )

    internal val Dark = darkColorScheme(
        primary = Color(0xFF55D6C6),
        onPrimary = Color(0xFF06201D),
        primaryContainer = Color(0xFF123D39),
        onPrimaryContainer = Color(0xFFB2F8ED),
        secondary = Color(0xFF55D6C6),
        onSecondary = Color(0xFF06201D),
        secondaryContainer = Color(0xFF123D39),
        onSecondaryContainer = Color(0xFFB2F8ED),
        tertiary = Color(0xFF55D6C6),
        onTertiary = Color(0xFF06201D),
        tertiaryContainer = Color(0xFF123D39),
        onTertiaryContainer = Color(0xFFB2F8ED),
        background = Color(0xFF0C0E11),
        onBackground = Color(0xFFF4F6F8),
        surface = Color(0xFF0C0E11),
        onSurface = Color(0xFFF4F6F8),
        surfaceVariant = Color(0xFF262A31),
        onSurfaceVariant = Color(0xFF9BA5B1),
        surfaceTint = Color(0xFF55D6C6),
        inverseSurface = Color(0xFFF4F6F8),
        inverseOnSurface = Color(0xFF0C0E11),
        inversePrimary = Color(0xFF00746C),
        outline = Color(0xFF9BA5B1),
        outlineVariant = Color(0xFF262A31),
        scrim = Color(0xFF000000),
        error = Color(0xFFF2B8B5),
        onError = Color(0xFF601410),
        errorContainer = Color(0xFF8C1D18),
        onErrorContainer = Color(0xFFF9DEDC),
        surfaceBright = Color(0xFF202328),
        surfaceDim = Color(0xFF0C0E11),
        surfaceContainerLowest = Color(0xFF0A0C0F),
        surfaceContainerLow = Color(0xFF111419),
        surfaceContainer = Color(0xFF202328),
        surfaceContainerHigh = Color(0xFF1D2026),
        surfaceContainerHighest = Color(0xFF262A31),
    )

    internal val LightHighContrast = lightColorScheme(
        primary = Color(0xFF003D39),
        onPrimary = Color(0xFFFFFFFF),
        primaryContainer = Color(0xFFC3EFEA),
        onPrimaryContainer = Color(0xFF000000),
        secondary = Color(0xFF003D39),
        onSecondary = Color(0xFFFFFFFF),
        secondaryContainer = Color(0xFFC3EFEA),
        onSecondaryContainer = Color(0xFF000000),
        tertiary = Color(0xFF003D39),
        onTertiary = Color(0xFFFFFFFF),
        tertiaryContainer = Color(0xFFFFFFFF),
        onTertiaryContainer = Color(0xFF000000),
        background = Color(0xFFFFFFFF),
        onBackground = Color(0xFF000000),
        surface = Color(0xFFFFFFFF),
        onSurface = Color(0xFF000000),
        surfaceVariant = Color(0xFFE0E4EC),
        onSurfaceVariant = Color(0xFF1F2530),
        surfaceTint = Color(0xFF003D39),
        inverseSurface = Color(0xFF2E3136),
        inverseOnSurface = Color(0xFFEFF1F6),
        inversePrimary = Color(0xFFA6FFF1),
        outline = Color(0xFF3A414D),
        outlineVariant = Color(0xFF6B7380),
        scrim = Color(0xFF000000),
        error = Color(0xFF8C0009),
        onError = Color(0xFFFFFFFF),
        errorContainer = Color(0xFFF9DEDC),
        onErrorContainer = Color(0xFF410E0B),
        surfaceBright = Color(0xFFF8F9FC),
        surfaceDim = Color(0xFFD8DBE2),
        surfaceContainerLowest = Color(0xFFFFFFFF),
        surfaceContainerLow = Color(0xFFF8F9FC),
        surfaceContainer = Color(0xFFFFFFFF),
        surfaceContainerHigh = Color(0xFFF5F6F9),
        surfaceContainerHighest = Color(0xFFEDEFF3),
    )

    internal val DarkHighContrast = darkColorScheme(
        primary = Color(0xFFA6FFF1),
        onPrimary = Color(0xFF000000),
        primaryContainer = Color(0xFF103531),
        onPrimaryContainer = Color(0xFFFFFFFF),
        secondary = Color(0xFFA6FFF1),
        onSecondary = Color(0xFF000000),
        secondaryContainer = Color(0xFF103531),
        onSecondaryContainer = Color(0xFFFFFFFF),
        tertiary = Color(0xFFA6FFF1),
        onTertiary = Color(0xFF000000),
        tertiaryContainer = Color(0xFF103531),
        onTertiaryContainer = Color(0xFFFFFFFF),
        background = Color(0xFF000000),
        onBackground = Color(0xFFFFFFFF),
        surface = Color(0xFF000000),
        onSurface = Color(0xFFFFFFFF),
        surfaceVariant = Color(0xFF41474F),
        onSurfaceVariant = Color(0xFFE6EAF2),
        surfaceTint = Color(0xFFA6FFF1),
        inverseSurface = Color(0xFFE2E5EB),
        inverseOnSurface = Color(0xFF2E3136),
        inversePrimary = Color(0xFF003D39),
        outline = Color(0xFFC2C8D2),
        outlineVariant = Color(0xFF8B929E),
        scrim = Color(0xFF000000),
        error = Color(0xFFFFD2CF),
        onError = Color(0xFF601410),
        errorContainer = Color(0xFF8C1D18),
        onErrorContainer = Color(0xFFF9DEDC),
        surfaceBright = Color(0xFF363A41),
        surfaceDim = Color(0xFF101318),
        surfaceContainerLowest = Color(0xFF000000),
        surfaceContainerLow = Color(0xFF080B10),
        surfaceContainer = Color(0xFF101318),
        surfaceContainerHigh = Color(0xFF171A1F),
        surfaceContainerHighest = Color(0xFF202328),
    )
}
