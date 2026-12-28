package com.arbelonson.ozen

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.font.FontWeight
import com.arbelonson.ozen.core.CaptionLayout
import com.arbelonson.ozen.core.UILanguage
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class CaptionTextTest {
    private val shown = CaptionLayout.displayText("\u05E0\u05D9\u05E4\u05D2\u05E9 \u05D1-10:30 \u05D0\u05E6\u05DC \u05D4\u05E8\u05D5\u05E4\u05D0", "he")

    private fun emphasized(text: androidx.compose.ui.text.AnnotatedString) =
        text.spanStyles.map { shown.substring(it.start, it.end).filter { char -> char.isDigit() || char == ':' } }

    @Test
    fun `numbers in a finished line are drawn heavier and in the number colour`() {
        val text = captionText(shown, languageCode = "he", emphasizeNumbers = true, numberColor = NUMBER_YELLOW)
        assertEquals(shown, text.text)
        assertEquals(listOf("10:30"), emphasized(text))
        assertEquals(FontWeight.ExtraBold, text.spanStyles.single().item.fontWeight)
        assertEquals(NUMBER_YELLOW, text.spanStyles.single().item.color)
    }

    @Test
    fun `a line still being written keeps its own colour for its numbers`() {
        val text = captionText(shown, languageCode = "he", emphasizeNumbers = true, numberColor = null)
        assertEquals(FontWeight.ExtraBold, text.spanStyles.single().item.fontWeight)
        assertEquals(Color.Unspecified, text.spanStyles.single().item.color)
    }

    private fun boxed(text: androidx.compose.ui.text.AnnotatedString) =
        text.getStringAnnotations(BOXED_NUMBER, 0, text.length).map { shown.substring(it.start, it.end).filter { char -> char.isDigit() || char == ':' } }

    @Test
    fun `where the theme asks, a finished line's numbers are marked for a box`() {
        val text = captionText(shown, languageCode = "he", emphasizeNumbers = true, numberColor = Color.White, boxNumbers = true)
        assertEquals(listOf("10:30"), boxed(text))
        assertTrue(boxed(captionText(shown, languageCode = "he", emphasizeNumbers = true, numberColor = Color.White)).isEmpty())
    }

    @Test
    fun `a phone number written in groups gets one box, numbers apart keep their own`() {
        fun boxes(line: String) = captionText(line, languageCode = "en", emphasizeNumbers = true, numberColor = Color.White, boxNumbers = true)
            .getStringAnnotations(BOXED_NUMBER, 0, line.length).map { line.substring(it.start, it.end) }
        val phone = CaptionLayout.displayText("Call 050 123 4567 now", "en")
        assertEquals(listOf("050${Char(0xA0)}123${Char(0xA0)}4567"), boxes(phone))
        assertEquals(listOf("3", "4", "5"), boxes("Rooms 3, 4 and 5"))
    }

    @Test
    fun `numbers found over each other get one box around all of them`() {
        val line = "\u4E00\u5C0F\u65F63\u6B21"
        val text = captionText(line, languageCode = "zh", emphasizeNumbers = true, numberColor = Color.White, boxNumbers = true)
        assertEquals(listOf(line), text.getStringAnnotations(BOXED_NUMBER, 0, line.length).map { line.substring(it.start, it.end) })
    }

    @Test
    fun `no box on a line still being written, or with bold numbers switched off`() {
        assertTrue(boxed(captionText(shown, languageCode = "he", emphasizeNumbers = true, numberColor = null, boxNumbers = true)).isEmpty())
        assertTrue(boxed(captionText(shown, languageCode = "he", emphasizeNumbers = false, numberColor = Color.White, boxNumbers = true)).isEmpty())
    }

    @Test
    fun `with bold numbers switched off nothing stands out`() {
        assertTrue(captionText(shown, languageCode = "he", emphasizeNumbers = false, numberColor = NUMBER_YELLOW).spanStyles.isEmpty())
    }

    @Test
    fun `the words the engine doubted are marked for their dots, the rest of the line is not`() {
        val text = captionText(shown, languageCode = "he", emphasizeNumbers = false, numberColor = null, doubtfulWords = listOf("\u05D4\u05E8\u05D5\u05E4\u05D0"))
        assertEquals(shown, text.text)
        val marked = text.getStringAnnotations(DOUBTFUL_WORD, 0, text.length).map { shown.substring(it.start, it.end) }
        assertEquals(listOf("\u05D4\u05E8\u05D5\u05E4\u05D0"), marked)
    }

    @Test
    fun `a line without doubted words carries no marks`() {
        val text = captionText(shown, languageCode = "he", emphasizeNumbers = true, numberColor = NUMBER_YELLOW)
        assertTrue(text.getStringAnnotations(DOUBTFUL_WORD, 0, text.length).isEmpty())
    }

    @Test
    fun `a phone number in a finished line links to the dialer, and only when asked`() {
        val line = CaptionLayout.displayText("Call the clinic on 050 123 4567 tomorrow", "he")
        val text = captionText(line, languageCode = "he", emphasizeNumbers = false, numberColor = null, openPhone = { true })
        assertEquals(line, text.text)
        val link = text.getLinkAnnotations(0, text.length).single()
        assertEquals("tel:0501234567", (link.item as LinkAnnotation.Url).url)
        assertEquals("0501234567", line.substring(link.start, link.end).filter { it.isDigit() })
        assertTrue(captionText(line, languageCode = "he", emphasizeNumbers = false, numberColor = null).getLinkAnnotations(0, line.length).isEmpty())
    }

    @Test
    fun `with a decimal comma a dose is one span, without it the comma splits it`() {
        val line = "nimm 2,5 mg"
        assertEquals(1, captionText(line, languageCode = "he", emphasizeNumbers = true, numberColor = null, decimalComma = true).spanStyles.size)
        assertEquals(2, captionText(line, languageCode = "he", emphasizeNumbers = true, numberColor = null).spanStyles.size)
    }

    @Test
    fun `recording captions use their spoken language when no decimal setting was supplied`() {
        val line = "2,5 mg"
        fun spans(code: String) = captionText(line, emphasizeNumbers = true, numberColor = null, languageCode = code)
            .spanStyles.map { line.substring(it.start, it.end) }
        assertEquals(listOf(line), spans("de"))
        assertEquals(listOf(line), spans("pt-BR"))
        assertEquals(listOf("2", "5 mg"), spans("en"))
        assertEquals(2, captionText(line, true, null, decimalComma = false, languageCode = "de").spanStyles.size)
    }

    @Test
    fun `only the languages that write a decimal comma ask for it`() {
        val commaLanguages = setOf(
            UILanguage.French, UILanguage.Spanish, UILanguage.German,
            UILanguage.Portuguese, UILanguage.Russian, UILanguage.Ukrainian,
        )
        for (language in UILanguage.entries) {
            assertEquals(language in commaLanguages, usesDecimalComma(language), language.name)
        }
        assertTrue(usesDecimalComma("fr"))
        assertEquals(false, usesDecimalComma("he"))
        assertEquals(false, usesDecimalComma("en"))
    }

    @Test
    fun `a tap-to-dial link over a no-break number covers the whole number`() {
        val line = CaptionLayout.displayText("Call 050 123 4567 now", "en")
        val links = captionText(line, languageCode = "he", emphasizeNumbers = false, numberColor = null, openPhone = { true }).getLinkAnnotations(0, line.length)
        val link = links.single()
        assertEquals("tel:0501234567", (link.item as LinkAnnotation.Url).url)
        assertEquals("050${Char(0xA0)}123${Char(0xA0)}4567", line.substring(link.start, link.end))
    }

    @Test
    fun `bold numbers cover the same words once their spaces are no-break`() {
        val plain = "\u05E7\u05D7 3 \u05DB\u05D3\u05D5\u05E8\u05D9\u05DD \u05D1\u05E9\u05E2\u05D4 10:30"
        val joined = CaptionLayout.displayText(plain, "en")
        val before = captionText(plain, languageCode = "he", emphasizeNumbers = true, numberColor = null).spanStyles.map { it.start to it.end }
        val after = captionText(joined, languageCode = "he", emphasizeNumbers = true, numberColor = null).spanStyles.map { it.start to it.end }
        assertEquals(before, after)
        assertTrue(before.isNotEmpty())
    }
}
