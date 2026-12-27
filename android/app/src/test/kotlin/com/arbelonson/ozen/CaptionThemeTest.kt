package com.arbelonson.ozen

import androidx.compose.ui.graphics.Color
import com.arbelonson.ozen.core.CaptionColours
import com.arbelonson.ozen.core.ContrastRatio
import com.arbelonson.ozen.core.DisplayPreferences.Theme
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class CaptionThemeTest {
    @Test
    fun `white on black has yellow numbers`() {
        val theme = CaptionTheme.of(Theme.Dark, systemDark = false)
        assertEquals(Color.Black, theme.background)
        assertEquals(Color.White, theme.text)
        assertEquals(NUMBER_YELLOW, theme.numberText)
        assertFalse(theme.isLight)
    }

    @Test
    fun `yellow on black has white numbers, the one colour brighter than the yellow`() {
        val theme = CaptionTheme.of(Theme.HighContrast, systemDark = false)
        assertEquals(Color.Black, theme.background)
        assertEquals(NUMBER_YELLOW, theme.text)
        assertEquals(Color.White, theme.numberText)
    }

    @Test
    fun `only yellow on black boxes its numbers, its white being too close to the yellow to show them`() {
        for (systemDark in listOf(true, false)) {
            Theme.entries.forEach { choice ->
                assertEquals(choice == Theme.HighContrast, CaptionTheme.of(choice, systemDark).boxesNumbers, "$choice")
            }
        }
    }

    @Test
    fun `black on white has deep blue numbers and a light screen`() {
        val theme = CaptionTheme.of(Theme.Light, systemDark = true)
        assertEquals(Color.White, theme.background)
        assertEquals(Color.Black, theme.text)
        assertEquals(Color(red = 0f, green = 0.25f, blue = 0.7f), theme.numberText)
        assertTrue(theme.isLight)
    }

    @Test
    fun `ocean stays dark and paper stays light when the phone changes appearance`() {
        val ocean = CaptionTheme.of(Theme.Ocean, systemDark = false)
        val paper = CaptionTheme.of(Theme.Paper, systemDark = true)
        assertEquals(Color(0xFF071C2C), ocean.background)
        assertEquals(Color(0xFFECFAFF), ocean.text)
        assertEquals(Color(0xFF5EEAD4), ocean.numberText)
        assertFalse(ocean.isLight)
        assertEquals(Color(0xFFFFF8EB), paper.background)
        assertEquals(Color(0xFF30271E), paper.text)
        assertEquals(Color(0xFF893909), paper.numberText)
        assertTrue(paper.isLight)
        assertEquals(ocean, CaptionTheme.of(Theme.Ocean, systemDark = true))
        assertEquals(paper, CaptionTheme.of(Theme.Paper, systemDark = false))
    }

    @Test
    fun `every speaker label stays legible against each caption background`() {
        for (choice in Theme.entries) {
            val theme = CaptionTheme.of(choice, systemDark = true)
            val palette = if (theme.isLight) CaptionColours.speakerOnLight else CaptionColours.speakerOnDark
            val labels = palette.indices.map { SpeakerColour.of(it, null, theme.isLight, slot = it) }
            for (colour in labels + SpeakerColour.of(null, null, theme.isLight)) {
                val ratio = ContrastRatio.between(colour.rgb(), theme.background.rgb())
                assertTrue(ratio >= 4.5, "$colour on ${theme.background}: $ratio")
            }
        }
    }

    @Test
    fun `matching the phone follows its light or dark setting`() {
        assertEquals(CaptionTheme.of(Theme.Dark, systemDark = true), CaptionTheme.of(Theme.MatchPhone, systemDark = true))
        assertEquals(CaptionTheme.of(Theme.Light, systemDark = false), CaptionTheme.of(Theme.MatchPhone, systemDark = false))
    }

    @Test
    fun `words still being heard are dimmer than finished ones`() {
        Theme.entries.forEach { choice ->
            val theme = CaptionTheme.of(choice, systemDark = true)
            assertTrue(theme.pendingText.alpha < theme.text.alpha, "$choice")
        }
    }

    @Test
    fun `with the phone asking for more contrast, words still being heard are as strong as finished ones, as on the iPhone`() {
        for (systemDark in listOf(true, false)) {
            Theme.entries.forEach { choice ->
                val theme = CaptionTheme.of(choice, systemDark, moreContrast = true)
                assertEquals(theme.text, theme.pendingText, "$choice")
                assertEquals(CaptionTheme.of(choice, systemDark).copy(pendingText = theme.text), theme, "$choice")
            }
        }
    }

    @Test
    fun `every colour keeps 7 to 1 against its background, the dimmer words still being heard too`() {
        for (systemDark in listOf(true, false)) {
            Theme.entries.forEach { choice ->
                val theme = CaptionTheme.of(choice, systemDark)
                listOf(theme.text, theme.pendingText, theme.numberText, theme.chrome).forEach { colour ->
                    val ratio = ContrastRatio.ratio(colour.rgb(), colour.alpha.toDouble(), theme.background.rgb())
                    assertTrue(ratio >= 7.0, "$choice $colour: $ratio")
                }
            }
        }
    }

    @Test
    fun `each choice has the iPhone's name`() = Localization.withLanguage(UILanguage.English) {
        assertEquals(
            listOf("White on black", "Yellow on black", "Black on white", "Match the phone (light or dark)", "Ocean", "Paper"),
            Theme.entries.map(CaptionTheme::name),
        )
    }

    private fun Color.rgb() = Triple(red.toDouble(), green.toDouble(), blue.toDouble())
}
