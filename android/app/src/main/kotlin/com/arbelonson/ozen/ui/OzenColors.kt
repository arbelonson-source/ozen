package com.arbelonson.ozen.ui

import androidx.compose.material3.ColorScheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.ui.graphics.Color
import com.arbelonson.ozen.colour
import com.arbelonson.ozen.core.CaptionColours

/**
 * Teal actions meet sky blue in the app artwork. The secondary accent is
 * amber, but its container stays cool so informational notices remain
 * distinct from warm warnings. Caption text follows the reader's own theme.
 */
object OzenColors {
    fun scheme(dark: Boolean, highContrast: Boolean = false): ColorScheme = when {
        dark && highContrast -> DarkHighContrast
        dark -> Dark
        highContrast -> LightHighContrast
        else -> Light
    }

    /**
     * To hang up or decline: the red with white letters of every telephone, the
     * same in light and dark. The scheme's own error colour is pale pink in the
     * dark, and nobody looks for that to end a call.
     */
    fun hangUp(highContrast: Boolean): Color = if (highContrast) Color(0xFFB00000) else Color(0xFFC80000)

    val onHangUp: Color = Color(0xFFFFFFFF)

    /** Green for "listening / ready" dots in StatusPill. Passes 3:1 on every surface. */
    fun statusGood(dark: Boolean): Color = if (dark) Color(0xFF6DD58C) else Color(0xFF1B7F3C)

    /** Amber for a paused or waiting status line, its icon and title: 5.3:1 on the light status bar, above the 4.5:1 text needs. */
    fun statusWarn(dark: Boolean): Color = if (dark) Color(0xFFFFB74D) else Color(0xFF8A5000)

    /** Amber notice card for trouble that is not an emergency: text on it passes AA. */
    fun warningContainer(dark: Boolean): Color = CaptionColours.warningContainer(dark).colour()

    fun onWarningContainer(dark: Boolean): Color = CaptionColours.onWarningContainer(dark).colour()

    internal val Light = lightColorScheme(
        primary = Color(0xFF006D69),
        onPrimary = Color(0xFFFFFFFF),
        primaryContainer = Color(0xFFB5F1E9),
        onPrimaryContainer = Color(0xFF003A40),
        secondary = Color(0xFF90540B),
        onSecondary = Color(0xFFFFFFFF),
        secondaryContainer = Color(0xFFD4E6FA),
        onSecondaryContainer = Color(0xFF16334D),
        tertiary = Color(0xFF135FA8),
        onTertiary = Color(0xFFFFFFFF),
        tertiaryContainer = Color(0xFFD9E5FF),
        onTertiaryContainer = Color(0xFF142E69),
        background = Color(0xFFF8FCFD),
        onBackground = Color(0xFF10252E),
        surface = Color(0xFFF8FCFD),
        onSurface = Color(0xFF10252E),
        surfaceVariant = Color(0xFFDBE7EB),
        onSurfaceVariant = Color(0xFF3E535D),
        surfaceTint = Color(0xFF006D69),
        inverseSurface = Color(0xFF283F4A),
        inverseOnSurface = Color(0xFFEAF6F9),
        inversePrimary = Color(0xFF5EEAD4),
        outline = Color(0xFF607985),
        outlineVariant = Color(0xFFB5CBD2),
        scrim = Color(0xFF000000),
        error = Color(0xFFB3261E),
        onError = Color(0xFFFFFFFF),
        errorContainer = Color(0xFFF9DEDC),
        onErrorContainer = Color(0xFF410E0B),
        surfaceBright = Color(0xFFF8FCFD),
        surfaceDim = Color(0xFFD3E3E8),
        surfaceContainerLowest = Color(0xFFFFFFFF),
        surfaceContainerLow = Color(0xFFEEF5F7),
        surfaceContainer = Color(0xFFDDEAEF),
        surfaceContainerHigh = Color(0xFFD7E6EB),
        surfaceContainerHighest = Color(0xFFD3E3E8),
    )

    internal val Dark = darkColorScheme(
        primary = Color(0xFF5EEAD4),
        onPrimary = Color(0xFF00373A),
        primaryContainer = Color(0xFF075558),
        onPrimaryContainer = Color(0xFFB2F8ED),
        secondary = Color(0xFFFFC369),
        onSecondary = Color(0xFF452B04),
        secondaryContainer = Color(0xFF2F4762),
        onSecondaryContainer = Color(0xFFD3E6FB),
        tertiary = Color(0xFF73C7FF),
        onTertiary = Color(0xFF092D6A),
        tertiaryContainer = Color(0xFF21478F),
        onTertiaryContainer = Color(0xFFDCE7FF),
        background = Color(0xFF08151E),
        onBackground = Color(0xFFE2F0F4),
        surface = Color(0xFF08151E),
        onSurface = Color(0xFFE2F0F4),
        surfaceVariant = Color(0xFF334852),
        onSurfaceVariant = Color(0xFFB7CDD5),
        surfaceTint = Color(0xFF5EEAD4),
        inverseSurface = Color(0xFFE2F0F4),
        inverseOnSurface = Color(0xFF283F4A),
        inversePrimary = Color(0xFF006D69),
        outline = Color(0xFF89A7B1),
        outlineVariant = Color(0xFF34505D),
        scrim = Color(0xFF000000),
        error = Color(0xFFF2B8B5),
        onError = Color(0xFF601410),
        errorContainer = Color(0xFF8C1D18),
        onErrorContainer = Color(0xFFF9DEDC),
        surfaceBright = Color(0xFF304550),
        surfaceDim = Color(0xFF08151E),
        surfaceContainerLowest = Color(0xFF040E16),
        surfaceContainerLow = Color(0xFF0E202B),
        surfaceContainer = Color(0xFF152B37),
        surfaceContainerHigh = Color(0xFF203845),
        surfaceContainerHighest = Color(0xFF2B414F),
    )

    // Keep the original high-contrast schemes independent of the standard palette.
    internal val LightHighContrast = lightColorScheme(
        primary = Color(0xFF08327A),
        onPrimary = Color(0xFFFFFFFF),
        primaryContainer = Color(0xFFC3D7FF),
        onPrimaryContainer = Color(0xFF000000),
        secondary = Color(0xFF2B3850),
        onSecondary = Color(0xFFFFFFFF),
        secondaryContainer = Color(0xFFC9D4EA),
        onSecondaryContainer = Color(0xFF000000),
        tertiary = Color(0xFF1A5BC4),
        onTertiary = Color(0xFFFFFFFF),
        tertiaryContainer = Color(0xFFD9E6FF),
        onTertiaryContainer = Color(0xFF0A2A63),
        background = Color(0xFFFFFFFF),
        onBackground = Color(0xFF000000),
        surface = Color(0xFFFFFFFF),
        onSurface = Color(0xFF000000),
        surfaceVariant = Color(0xFFE0E4EC),
        onSurfaceVariant = Color(0xFF1F2530),
        surfaceTint = Color(0xFF1A5BC4),
        inverseSurface = Color(0xFF2E3136),
        inverseOnSurface = Color(0xFFEFF1F6),
        inversePrimary = Color(0xFFA9C7FF),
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
        surfaceContainerLow = Color(0xFFF5F6F9),
        surfaceContainer = Color(0xFFEDEFF3),
        surfaceContainerHigh = Color(0xFFE5E8ED),
        surfaceContainerHighest = Color(0xFFDDE1E7),
    )

    internal val DarkHighContrast = darkColorScheme(
        primary = Color(0xFFD3E2FF),
        onPrimary = Color(0xFF000000),
        primaryContainer = Color(0xFF234F9F),
        onPrimaryContainer = Color(0xFFFFFFFF),
        secondary = Color(0xFFDCE4F3),
        onSecondary = Color(0xFF283245),
        secondaryContainer = Color(0xFF414F68),
        onSecondaryContainer = Color(0xFFFFFFFF),
        tertiary = Color(0xFFA9C7FF),
        onTertiary = Color(0xFF07306F),
        tertiaryContainer = Color(0xFF2A4A85),
        onTertiaryContainer = Color(0xFFD9E6FF),
        background = Color(0xFF000000),
        onBackground = Color(0xFFFFFFFF),
        surface = Color(0xFF000000),
        onSurface = Color(0xFFFFFFFF),
        surfaceVariant = Color(0xFF41474F),
        onSurfaceVariant = Color(0xFFE6EAF2),
        surfaceTint = Color(0xFFA9C7FF),
        inverseSurface = Color(0xFFE2E5EB),
        inverseOnSurface = Color(0xFF2E3136),
        inversePrimary = Color(0xFF1A5BC4),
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
        surfaceContainerLow = Color(0xFF12151A),
        surfaceContainer = Color(0xFF191C21),
        surfaceContainerHigh = Color(0xFF22252B),
        surfaceContainerHighest = Color(0xFF2C3037),
    )
}
