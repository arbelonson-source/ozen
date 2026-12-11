package com.arbelonson.ozen

import androidx.compose.ui.text.AnnotatedString
import com.arbelonson.ozen.core.CaptionAnnouncer
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.TranscriptSegment
import com.arbelonson.ozen.core.UILanguage
import java.util.Locale
import java.util.UUID
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals

class CaptionAnnouncementLanguageTest {
    private val localeBefore = Locale.getDefault()

    @BeforeTest
    fun english() = Locale.setDefault(Locale.US)

    @AfterTest
    fun restore() = Locale.setDefault(localeBefore)

    private fun line(text: String, languageCode: String?) =
        TranscriptSegment(id = UUID.randomUUID(), text = text, isCommitted = true, startTimestamp = 0.0, lastUpdateTimestamp = 0.0, languageCode = languageCode)

    private fun announced(vararg lines: TranscriptSegment, current: String, speaker: String? = null): AnnotatedString {
        val pieces = checkNotNull(CaptionAnnouncer().announcementPieces(lines.toList(), speakerName = { speaker }))
        return CaptionSpeechText.announcement(pieces, current)
    }

    private fun voices(said: AnnotatedString) = said.spanStyles.map {
        said.text.substring(it.start, it.end) to it.item.localeList?.firstOrNull()?.toLanguageTag()
    }

    @Test
    fun `a Hebrew line in an English session is announced in Hebrew, the name before it is not`() = Localization.withLanguage(UILanguage.English) {
        val said = announced(line("שלום לכולם", "he"), current = "en", speaker = "Dana")
        assertEquals("Dana: שלום לכולם", said.text)
        assertEquals(listOf("שלום לכולם" to "he"), voices(said))
    }

    @Test
    fun `a line in another language than the phone's keeps it after the session moved on`() = Localization.withLanguage(UILanguage.English) {
        Locale.setDefault(Locale.forLanguageTag("he-IL"))
        val said = announced(line("Good evening", "en"), current = "he")
        assertEquals(listOf("Good evening" to "en"), voices(said))
    }

    @Test
    fun `lines finished together are each announced in their own language`() = Localization.withLanguage(UILanguage.English) {
        val said = announced(line("שלום לכולם", "he"), line("Bonsoir à tous", "fr"), line("Good evening", "en"), current = "en")
        assertEquals("שלום לכולם\nBonsoir à tous\nGood evening", said.text)
        assertEquals(listOf("שלום לכולם" to "he", "Bonsoir à tous" to "fr"), voices(said))
    }

    @Test
    fun `a line saved without a language takes the session's`() = Localization.withLanguage(UILanguage.English) {
        assertEquals(listOf("Bonsoir à tous" to "fr"), voices(announced(line("Bonsoir à tous", null), current = "fr")))
    }
}
