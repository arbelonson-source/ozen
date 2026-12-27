package com.arbelonson.ozen

import android.speech.SpeechRecognizer
import com.arbelonson.ozen.core.CaptionStabilizer
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertTrue

class BuiltInRecognitionTest {
    @Test
    fun `a restart without a final result keeps the unfinished caption`() {
        val lines = BuiltInLines()
        val captions = CaptionStabilizer()
        lines.startSession()
        captions.ingest(lines.token("Meet at", false, 1.0))
        lines.startSession()
        assertFalse(lines.heardInSession)
        captions.ingest(lines.token("Bring", false, 1.1))
        assertEquals(listOf("Meet at", "Bring"), captions.segments.map { it.text })
        captions.ingest(lines.token("Bring a coat", true, 1.3, 0.8f))
        captions.commitAll()
        val saved = captions.segments.filter { it.isCommitted }
        assertEquals(2, saved.size)
        assertTrue(saved.first().text.startsWith("Meet at"))
        assertEquals("Bring a coat", saved.last().text)
        assertEquals(0.8f, saved.last().confidence)
    }

    @Test
    fun `partial updates share a line until the recognizer finishes a segment`() {
        val lines = BuiltInLines()
        lines.startSession()
        val first = lines.token("Meet", false, 1.0)
        assertTrue(lines.heardInSession)
        assertEquals(first.utteranceID, lines.token("Meet at six", true, 1.1).utteranceID)
        assertTrue(lines.heardInSession)
        assertNotEquals(first.utteranceID, lines.token("See you", true, 1.2).utteranceID)
    }

    private val languages = OnDeviceLanguages(
        installed = listOf("en-US"),
        downloading = listOf("fr-FR"),
        canDownload = listOf("iw-IL", "de-DE"),
        online = listOf("ar-SA"),
    )

    @Test
    fun `Hebrew is found under either of its codes, and only Hebrew is`() {
        assertTrue(BuiltInRecognition.matches("iw-IL", "he"))
        assertTrue(BuiltInRecognition.matches("he-IL", "he"))
        assertTrue(BuiltInRecognition.matches("he_IL", "iw"))
        assertFalse(BuiltInRecognition.matches("hi-IN", "he"))
        assertFalse(BuiltInRecognition.matches("en-US", "he"))
    }

    @Test
    fun `captions listen in the language they start in, not one a later check asked about`() {
        assertEquals("de-DE", BuiltInRecognition.streamTag("de", listOf("de-DE", "fr-FR")))
        assertEquals("iw-IL", BuiltInRecognition.streamTag("he", listOf("iw-IL")))
        assertEquals("de", BuiltInRecognition.streamTag("de", listOf("fr-FR")))
        assertEquals("de", BuiltInRecognition.streamTag("de", emptyList()))
    }

    @Test
    fun `each language says how far the phone has it, best first`() {
        assertEquals("on device he can download, en installed", BuiltInRecognition.describe(listOf("he", "en"), true, languages))
        assertEquals("on device fr downloading, ar online only, ru no", BuiltInRecognition.describe(listOf("fr", "ar", "ru"), true, languages))
        val both = languages.copy(installed = listOf("he-IL"))
        assertEquals("on device he installed", BuiltInRecognition.describe(listOf("he", "iw"), true, both))
    }

    @Test
    fun `without on-device recognition, or before Android 13 lists languages, it says so`() {
        assertEquals("on device none", BuiltInRecognition.describe(listOf("he"), false, languages))
        assertEquals("on device yes, languages unknown before Android 13", BuiltInRecognition.describe(listOf("he"), true, null))
    }

    @Test
    fun `a recognizer still shutting down from the last question is a race to ask again, not a refusal`() {
        assertEquals(BuiltInRecognition.SessionError.Race, BuiltInRecognition.sessionError(SpeechRecognizer.ERROR_SERVER_DISCONNECTED))
        assertEquals(BuiltInRecognition.SessionError.Race, BuiltInRecognition.sessionError(SpeechRecognizer.ERROR_RECOGNIZER_BUSY))
    }

    @Test
    fun `a session that heard nothing ends, and any other error refuses Ozen's audio`() {
        assertEquals(BuiltInRecognition.SessionError.HeardNothing, BuiltInRecognition.sessionError(SpeechRecognizer.ERROR_NO_MATCH))
        assertEquals(BuiltInRecognition.SessionError.HeardNothing, BuiltInRecognition.sessionError(SpeechRecognizer.ERROR_SPEECH_TIMEOUT))
        assertEquals(BuiltInRecognition.SessionError.Refusal, BuiltInRecognition.sessionError(SpeechRecognizer.ERROR_AUDIO))
        assertEquals(BuiltInRecognition.SessionError.Refusal, BuiltInRecognition.sessionError(SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE))
        assertEquals(BuiltInRecognition.SessionError.Refusal, BuiltInRecognition.sessionError(SpeechRecognizer.ERROR_CLIENT))
    }
}
