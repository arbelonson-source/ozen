package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertTrue

class HomeServerUpdateTest {
    private val computer = "10.0.0.5"

    @Test
    fun `no release at all is a server from before it said one, so out of date`() {
        for (missing in listOf(null, "", "  ")) assertTrue(HomeServerRelease.isOutOfDate(missing), "$missing")
    }

    @Test
    fun `only a release older than the one this app needs is out of date`() {
        for (old in listOf("v0.3.128", "v0.4.128", "0.4.1", "v0.4.128-40-g1a2b3c4")) {
            assertTrue(HomeServerRelease.isOutOfDate(old), old)
        }
        for (current in listOf(HomeServerRelease.OLDEST_CURRENT, "v0.4.129-3-g1a2b3c4", "v0.4.130", "v0.5.0", "v1.0.0", "v0.10.0")) {
            assertFalse(HomeServerRelease.isOutOfDate(current), current)
        }
    }

    @Test
    fun `a build with no release number to compare is left alone`() {
        for (unknown in listOf("dev", "1a2b3c4", "v0.4", "v0.x.1", "v99999999999999999999.0.0")) {
            assertFalse(HomeServerRelease.isOutOfDate(unknown), unknown)
        }
    }

    @Test
    fun `the notice shows for the computer that answered, while it is the one captions come from`() {
        assertFalse(HomeServerUpdateNotice().isOutOfDate(computer))
        val notice = HomeServerUpdateNotice().heard(computer, null)
        assertTrue(notice.isOutOfDate(computer))
        assertTrue(notice.showsBanner(TranscriptionEngineKind.HomeServer, computer))
        assertFalse(notice.showsBanner(TranscriptionEngineKind.WhisperKit, computer))
        assertFalse(notice.showsBanner(TranscriptionEngineKind.HomeServer, "10.0.0.9"))
    }

    @Test
    fun `running the setup again takes the notice down at the next answer`() {
        val notice = HomeServerUpdateNotice().heard(computer, null).heard(computer, HomeServerRelease.OLDEST_CURRENT)
        assertFalse(notice.isOutOfDate(computer))
        assertFalse(notice.showsBanner(TranscriptionEngineKind.HomeServer, computer))
    }

    @Test
    fun `a reconnect changes nothing, so nothing is read out again`() {
        val notice = HomeServerUpdateNotice().heard(computer, null)
        assertEquals(notice, notice.heard(computer, null))
    }

    @Test
    fun `closing the banner keeps it closed through reconnects, and Settings still says it`() {
        val closed = HomeServerUpdateNotice().heard(computer, "v0.1.0").dismiss(computer).heard(computer, "v0.1.0")
        assertFalse(closed.showsBanner(TranscriptionEngineKind.HomeServer, computer))
        assertTrue(closed.isOutOfDate(computer))
        val again = closed.heard(computer, "v9.0.0").heard(computer, "v0.1.0")
        assertTrue(again.showsBanner(TranscriptionEngineKind.HomeServer, computer))
    }

    @Test
    fun `the words say what to do and who to ask, in every language, and Help opens the updating steps`() {
        fun words(language: UILanguage) = Localization.withLanguage(language) {
            listOf(HomeServerUpdateNotice.title(), HomeServerUpdateNotice.detail(), HomeServerUpdateNotice.helpButton())
        }
        val english = words(UILanguage.English)
        assertEquals("Your home computer’s Ozen is out of date. Download the setup again and run it.", english[0])
        assertEquals("If someone else set it up, ask them. On Linux, get the newer files first.", english[1])
        assertEquals("https://github.com/arbelonson-source/ozen/blob/master/docs/home-computer.md#keeping-it-updated", HomeServerUpdateNotice.HELP_URL)
        for (language in UILanguage.entries.filter { it != UILanguage.English }) {
            words(language).zip(english).forEach { (said, original) -> assertNotEquals(original, said, "$language") }
        }
    }
}
