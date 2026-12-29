package com.arbelonson.ozen

import com.arbelonson.ozen.core.UILanguage
import java.util.Locale
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class ReplyVoiceTest {
    private val local = ReplyVoice("local", Locale.US, 300, network = false, needsDownload = false)
    private val online = local.copy(name = "online", network = true, quality = 500)
    private val missing = local.copy(name = "missing", needsDownload = true)

    @Test
    fun `a local voice that worked before the engine stopped can take twenty seconds to return`() {
        val english = UILanguage.English
        val before = setOf(english)
        fun waiting(at: Long) = ReplyVoice.keepLooking(listOf(missing), emptySet(), english, before, at)
        assertTrue(waiting(20_000))
        assertFalse(waiting(30_000))
        assertFalse(ReplyVoice.keepLooking(listOf(local), before, english, before, 20_000))
        assertFalse(ReplyVoice.keepLooking(listOf(missing), emptySet(), null, before, 20_000))
    }

    @Test
    fun `a different installed language does not cut short a reply waiting for its voice`() {
        val french = local.copy(locale = Locale.FRENCH)
        assertTrue(ReplyVoice.keepLooking(listOf(french, missing), setOf(UILanguage.French),
            UILanguage.English, setOf(UILanguage.English), 20_000))
    }

    @Test
    fun `a new voice or a network voice never gets the extra recovery time`() {
        val english = UILanguage.English
        fun waiting(voice: ReplyVoice) = ReplyVoice.keepLooking(listOf(voice), emptySet(), english, setOf(english), 20_000)
        assertFalse(waiting(missing.copy(locale = Locale.FRENCH)))
        assertFalse(waiting(online.copy(needsDownload = true)))
        assertFalse(ReplyVoice.keepLooking(listOf(missing), emptySet(), english, null, 15_000))
        assertTrue(ReplyVoice.keepLooking(listOf(missing), emptySet(), english, null, 14_999))
        assertFalse(ReplyVoice.keepLooking(listOf(missing), emptySet(), null, null, 7_000))
    }

    @Test
    fun `a network default cannot displace the installed voice`() {
        val found = ReplyVoice.choose(listOf(online, missing, local), UILanguage.English, online.name)
        assertEquals(local, found)
        assertTrue(local.canRead(UILanguage.English))
        assertFalse(online.canRead(UILanguage.English))
        assertFalse(missing.canRead(UILanguage.English))
    }

    @Test
    fun `a missing voice must not send the reply to an online voice or use the previous language`() {
        val wrong = local.copy(locale = Locale.FRENCH)
        assertNull(ReplyVoice.choose(listOf(online, missing, wrong), UILanguage.English, wrong.name))
        assertNull(ReplyVoice.choose(emptyList(), UILanguage.English, null))
    }

    @Test
    fun `keep a chosen offline voice or prefer the exact locale before another region`() {
        val other = local.copy(name = "other", locale = Locale.UK, quality = 500)
        val voices = listOf(other, local)
        assertEquals(other, ReplyVoice.choose(voices, UILanguage.English, other.name))
        assertEquals(local, ReplyVoice.choose(voices, UILanguage.English, null))
        assertEquals(other, ReplyVoice.choose(listOf(other), UILanguage.English, null))
        assertTrue(local.copy(locale = Locale.forLanguageTag("iw-IL")).canRead(UILanguage.Hebrew))
    }
}
