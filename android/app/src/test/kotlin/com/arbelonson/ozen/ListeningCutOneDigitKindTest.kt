package com.arbelonson.ozen

import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import java.time.ZoneOffset
import java.util.Locale
import kotlin.test.Test
import kotlin.test.assertEquals

class ListeningCutOneDigitKindTest {
    private val arabicIndic = "٠١٢٣٤٥٦٧٨٩"
    private val plain = "0123456789"

    private fun sentence(region: String): String =
        Localization.withLanguage(UILanguage.Arabic) {
            Localization.withRegionOf(Locale.forLanguageTag("en-$region")) {
                ListeningCut.Notice(stoppedAt = 80 * 60.0, offSeconds = 25 * 60.0).text(ZoneOffset.UTC)
            }
        }

    @Test
    fun egyptianArabicSentenceUsesOneDigitKind() {
        val text = sentence("EG")
        assertEquals(true to false, text.any { it in arabicIndic } to text.any { it in plain }, text)
    }

    @Test
    fun moroccanArabicSentenceUsesOneDigitKind() {
        val text = sentence("MA")
        assertEquals(false to true, text.any { it in arabicIndic } to text.any { it in plain }, text)
    }
}
