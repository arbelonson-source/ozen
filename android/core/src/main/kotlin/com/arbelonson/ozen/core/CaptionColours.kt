package com.arbelonson.ozen.core

typealias Rgb = Triple<Double, Double, Double>

object CaptionColours {
    data class Keyword(val field: Rgb, val edge: Rgb)

    class Look(
        val background: Rgb,
        val text: Rgb,
        val pendingText: Rgb,
        val pendingAlpha: Double,
        val numberText: Rgb,
        val chrome: Rgb,
        val isLight: Boolean = false,
        val keyword: Keyword? = null,
    )

    fun hex(value: Int): Rgb = Rgb(((value shr 16) and 0xFF) / 255.0, ((value shr 8) and 0xFF) / 255.0, (value and 0xFF) / 255.0)

    val white = Rgb(1.0, 1.0, 1.0)
    val black = Rgb(0.0, 0.0, 0.0)
    val yellow = Rgb(1.0, 0.88, 0.2)
    val deepBlue = Rgb(0.0, 0.25, 0.7)
    private val mist = hex(0xECFAFF)
    private val ink = hex(0x30271E)

    val darkLook = Look(black, white, white, 0.78, yellow, white)
    val highContrastLook = Look(black, yellow, yellow, 0.85, white, yellow)
    val lightLook = Look(white, black, black, 0.7, deepBlue, black, isLight = true)
    val oceanLook = Look(
        hex(0x071C2C), mist, mist, 0.78, hex(0x5EEAD4), mist,
        keyword = Keyword(hex(0x093C4A), hex(0xFFCB66)),
    )
    val paperLook = Look(
        hex(0xFFF8EB), ink, ink, 0.80, hex(0x893909), ink, isLight = true,
        keyword = Keyword(hex(0xFFF5AB), hex(0x995416)),
    )

    fun look(theme: DisplayPreferences.Theme): Look = when (theme) {
        DisplayPreferences.Theme.HighContrast -> highContrastLook
        DisplayPreferences.Theme.Light -> lightLook
        DisplayPreferences.Theme.Ocean -> oceanLook
        DisplayPreferences.Theme.Paper -> paperLook
        DisplayPreferences.Theme.Dark, DisplayPreferences.Theme.MatchPhone -> darkLook
    }

    val speakerOnDark = listOf(
        Rgb(0.98, 0.75, 0.18),
        Rgb(0.45, 0.78, 0.98),
        Rgb(0.95, 0.55, 0.60),
        Rgb(0.55, 0.85, 0.55),
        Rgb(0.80, 0.65, 0.98),
    )

    val speakerOnLight = listOf(
        Rgb(0.55, 0.36, 0.0),
        Rgb(0.0, 0.36, 0.62),
        Rgb(0.70, 0.15, 0.25),
        Rgb(0.10, 0.45, 0.15),
        Rgb(0.42, 0.25, 0.70),
    )

    val unnamedSpeakerOnDark = Rgb(0.64, 0.64, 0.64)
    val unnamedSpeakerOnLight = Rgb(0.4, 0.4, 0.4)

    val keywordHighlight = Rgb(1.0, 1.0, 0.0)
    const val KEYWORD_HIGHLIGHT_ALPHA_ON_DARK = 0.22
    const val KEYWORD_HIGHLIGHT_ALPHA_ON_LIGHT = 0.35

    fun highlightField(dark: Boolean): Rgb {
        val alpha = if (dark) KEYWORD_HIGHLIGHT_ALPHA_ON_DARK else KEYWORD_HIGHLIGHT_ALPHA_ON_LIGHT
        val screen = if (dark) black else white
        return Rgb(
            keywordHighlight.first * alpha + screen.first * (1 - alpha),
            keywordHighlight.second * alpha + screen.second * (1 - alpha),
            keywordHighlight.third * alpha + screen.third * (1 - alpha),
        )
    }

    fun flashTint(importance: SoundEvent.Importance): Rgb = hex(
        when (importance) {
            SoundEvent.Importance.Critical -> 0xBF0000
            SoundEvent.Importance.High -> 0xB34D00
            SoundEvent.Importance.Medium -> 0x0056C8
            SoundEvent.Importance.Low -> 0x5C5C5C
        },
    )

    fun warningContainer(dark: Boolean): Rgb = hex(if (dark) 0x5A3600 else 0xFFE2C2)

    fun onWarningContainer(dark: Boolean): Rgb = hex(if (dark) 0xFFE2C2 else 0x3B1F00)
}
