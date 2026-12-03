package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class NumberEmphasisEveryLanguageTest {
    private val sentences = listOf(
        "he" to "קח שלושה כדורים בעשר וחצי",
        "en" to "Take three pills at ten thirty",
        "es" to "Tome tres pastillas a las diez y media",
        "ru" to "Принимайте три таблетки в десять тридцать",
        "fr" to "Prenez trois comprimés à dix heures trente",
        "de" to "Nehmen Sie drei Tabletten um zehn Uhr dreißig",
        "pt" to "Tome três comprimidos às dez e meia",
        "uk" to "Приймайте три таблетки о десятій тридцять",
        "ar" to "خذ ثلاثة أقراص الساعة العاشرة والنصف",
        "hi" to "दस बजे तीन गोलियाँ लीजिए",
        "zh" to "十点半吃三片药",
        "am" to "ሦስት ኪኒን በአሥር ሰዓት ተኩል ውሰድ",
    )

    @Test
    fun `a sentence with three pills and a time has number words highlighted in each language`() {
        val missing = sentences.filter { (code, text) -> NumberEmphasis.ranges(text, languageCode = code).isEmpty() }
        assertTrue(missing.isEmpty(), "no number highlighted: $missing")
    }

    @Test
    fun `every language the app has is in the table`() {
        val inTable = sentences.map { it.first }.toSet()
        val inApp = UILanguage.entries.map { it.languageCode }.toSet()
        assertEquals(inApp, inTable, "only in the app: ${inApp - inTable}, only in the table: ${inTable - inApp}")
    }
}
