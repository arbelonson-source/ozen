package com.arbelonson.ozen.core

import java.util.Locale
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class OneDigitKindTest {
    private val arabicIndic = "٠١٢٣٤٥٦٧٨٩"
    private val plain = "0123456789"

    private fun kinds(text: String) = text.any { it in arabicIndic } to text.any { it in plain }

    private fun <T> arabicIn(region: String, block: () -> T): T =
        Localization.withLanguage(UILanguage.Arabic) { Localization.withRegionOf(Locale.forLanguageTag("en-$region"), block) }

    @Test
    fun egyptianArabicCountsUseArabicIndicDigits() {
        arabicIn("EG") {
            assertEquals(true to false, kinds(ConversationStats.wordsText(840)))
            assertEquals(true to false, kinds(ConversationStats.speakersText(3)))
            assertEquals(true to false, kinds(ConversationStats.minutesText(25 * 60.0)))
            assertEquals(true to false, kinds(ConversationStats.aboutMinutesLeftText(12)))
            assertEquals(true to false, kinds(ConversationStats.oldConversationsDeletedText(12)))
            assertEquals(true to false, kinds(ConversationStats.secondsText(7)))
        }
    }

    @Test
    fun egyptianArabicClockTimeUsesArabicIndicDigits() {
        val text = arabicIn("EG") {
            ClockFormat.formatter(null, java.time.format.FormatStyle.SHORT, Localization.locale, null)
                .format(java.time.LocalTime.of(13, 20))
        }
        assertEquals(true to false, kinds(text), text)
    }

    @Test
    fun moroccanArabicKeepsPlainDigitsEverywhere() {
        arabicIn("MA") {
            assertEquals(false to true, kinds(ConversationStats.minutesText(25 * 60.0)))
            val clock = ClockFormat.formatter(null, java.time.format.FormatStyle.SHORT, Localization.locale, null)
                .format(java.time.LocalTime.of(13, 20))
            assertEquals(false to true, kinds(clock), clock)
        }
    }

    @Test
    fun englishIsUnchanged() {
        Localization.withLanguage(UILanguage.English) {
            Localization.withRegionOf(Locale.forLanguageTag("en-EG")) {
                assertEquals("25 minutes", ConversationStats.minutesText(25 * 60.0))
                assertFalse(kinds(ConversationStats.wordsText(840)).first)
                assertTrue(kinds(ConversationStats.wordsText(840)).second)
            }
        }
    }

    @Test
    fun singularFormsUseTheRegionsDigitsToo() {
        arabicIn("EG") {
            assertEquals(true to false, kinds(ConversationStats.linesText(1, englishAdjective = "unheardof")))
        }
    }

    @Test
    fun egyptianArabicTimeLeftUsesArabicIndicDigitsOnly() {
        arabicIn("EG") {
            for (seconds in listOf(7 * 60.0, 3_900.0, 7_200.0)) {
                val text = TranscriptionProgress.timeLeftText(seconds)
                assertEquals(true to false, kinds(text), text)
            }
        }
    }
}
