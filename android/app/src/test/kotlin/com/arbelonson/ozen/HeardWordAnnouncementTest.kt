package com.arbelonson.ozen

import com.arbelonson.ozen.core.TranscriptSegment
import com.arbelonson.ozen.core.UILanguage
import java.util.Locale
import java.util.UUID
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals

class HeardWordAnnouncementTest {
    private val line = TranscriptSegment(UUID.randomUUID(), "Doctor", true, speakerClusterID = 1, startTimestamp = 0.0, lastUpdateTimestamp = 0.0)
    private val unnamed = line.copy(id = UUID.randomUUID(), speakerClusterID = null)
    private val word = HeardWord(UUID.randomUUID(), "Doctor", 0.0, line = line.id)

    private fun said(on: Boolean, word: HeardWord = this.word, language: UILanguage = UILanguage.English) =
        HeardWordAnnouncement.text(word, listOf(unnamed, line), on, { "Dana" }, language)

    @Test
    fun `the announcement is the pill's own text, with who said it when the names are shown`() {
        assertEquals("Dana said: Doctor", said(on = true))
        assertEquals("דנה — נאמר: Doctor", HeardWordAnnouncement.text(word, listOf(line), true, { "דנה" }, UILanguage.Hebrew))
    }

    @Test
    fun `with no known speaker, or the names hidden, it is only the word`() {
        assertEquals("Said: Doctor", said(on = false))
        assertEquals("Said: Doctor", said(on = true, word = word.copy(line = unnamed.id)))
        assertEquals("Said: Doctor", said(on = true, word = word.copy(line = null)))
        assertEquals("Said: Doctor", said(on = true, word = word.copy(line = UUID.randomUUID())))
    }

    private val localeBefore = Locale.getDefault()

    @BeforeTest
    fun english() = Locale.setDefault(Locale.US)

    @AfterTest
    fun restore() = Locale.setDefault(localeBefore)

    private fun voices(heard: String, said: String, languageCode: String?, current: String = "en", language: UILanguage = UILanguage.English): Pair<String, List<Pair<String, String?>>> {
        val captioned = line.copy(text = heard, languageCode = languageCode)
        val spoken = HeardWordAnnouncement.spoken(HeardWord(UUID.randomUUID(), said, 0.0, line = captioned.id), listOf(captioned), true, { "Dana" }, current, language)
        return spoken.text to spoken.spanStyles.map { spoken.text.substring(it.start, it.end) to it.item.localeList?.firstOrNull()?.toLanguageTag() }
    }

    @Test
    fun `a Hebrew word quoted from the line is announced in Hebrew, the words around it are not`() {
        assertEquals("Dana said: אחות" to listOf("אחות" to "he"), voices("קראו לאחות", "אחות", "he"))
        assertEquals("Dana said: אחות" to listOf("אחות" to "he"), voices("קראו לאחות", "אחות", null, current = "he"))
    }

    @Test
    fun `an English word in a Hebrew phone is announced in English`() {
        Locale.setDefault(Locale.forLanguageTag("he-IL"))
        assertEquals("\u200FDana — נאמר: Doctor" to listOf("Doctor" to "en"), voices("Call the Doctor now", "Doctor", "en", current = "he", language = UILanguage.Hebrew))
    }

    @Test
    fun `a quote heard with a comma or hyphen between its words still takes the line's voice`() {
        assertEquals("Dana said: רחל לאה" to listOf("רחל לאה" to "he"), voices("רחל, לאה, בואו", "רחל לאה", "he"))
        assertEquals("Dana said: Jean Pierre" to listOf("Jean Pierre" to "fr"), voices("Jean-Pierre arrive", "Jean Pierre", "fr"))
    }

    @Test
    fun `a translated word stays the app's own even when the line also has the translation`() {
        val captioned = line.copy(text = "קראו לרופא, Doctor", languageCode = "he")
        val spoken = HeardWordAnnouncement.spoken(HeardWord(UUID.randomUUID(), "Doctor", 0.0, line = captioned.id, quoted = false), listOf(captioned), true, { "Dana" }, "en", UILanguage.English)
        assertEquals("Dana said: Doctor", spoken.text)
        assertEquals(0, spoken.spanStyles.size)
    }

    @Test
    fun `a word shown translated is the app's own, not a quote, and takes no other voice`() {
        assertEquals("Dana said: Doctor" to emptyList<Pair<String, String?>>(), voices("קראו לרופא", "Doctor", "he"))
    }
}
