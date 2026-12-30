package com.arbelonson.ozen

import androidx.compose.ui.platform.UriHandler
import androidx.compose.ui.text.LinkAnnotation
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class ExternalLinkTest {
    private class Handler(private val open: (String) -> Unit) : UriHandler {
        override fun openUri(uri: String) = open(uri)
    }

    @Test
    fun `a TalkBack call fails gracefully when a tablet has no dialer`() {
        val handler = Handler { throw IllegalArgumentException("No handler") }
        assertFalse(handler.tryOpenExternal("tel:5550123"))
    }

    @Test
    fun `tapping the underlined number goes through the same checked handler once`() {
        val attempts = mutableListOf<String>()
        val handler = Handler { attempts.add(it); throw IllegalArgumentException("No dialer") }
        val text = captionText("Call 050 123 4567", false, null, openPhone = handler::tryOpenExternal, languageCode = "en")
        val link = text.getLinkAnnotations(0, text.length).single().item as LinkAnnotation.Url
        checkNotNull(link.linkInteractionListener).onClick(link)
        assertEquals(listOf("tel:0501234567"), attempts)
    }

    @Test
    fun `a restricted browser leaves Settings open`() {
        val handler = Handler { throw SecurityException("Blocked") }
        assertFalse(handler.tryOpenExternal("https://example.org"))
    }

    @Test
    fun `the action reports success only after handing off the original link once`() {
        val opened = mutableListOf<String>()
        val handler = Handler { opened.add(it) }
        val phone = "tel:+15550123"
        assertTrue(handler.tryOpenExternal(phone))
        assertEquals(listOf(phone), opened)
    }
}
