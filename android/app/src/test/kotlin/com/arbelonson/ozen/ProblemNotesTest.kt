package com.arbelonson.ozen

import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.TranscriptSegment
import com.arbelonson.ozen.core.UILanguage
import java.time.LocalDateTime
import java.time.ZoneOffset
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class ProblemNotesTest {
    private fun english(block: () -> Unit) = Localization.withLanguage(UILanguage.English, block)

    @Test
    fun `with saving conversations off the marked problem says no caption lines were kept`() = english {
        val note = ProblemNotes.marked(keptSound = false, keptCaptions = false)
        assertFalse(note.contains("last few lines"))
        assertTrue(note.contains("no caption lines"))
    }

    @Test
    fun `with saving on the marked problem still names the lines and the sound`() = english {
        assertTrue(ProblemNotes.marked(keptSound = true, keptCaptions = true).contains("last few lines and the last 30 seconds"))
        assertTrue(ProblemNotes.marked(keptSound = false, keptCaptions = true).contains("details and the last few lines"))
    }

    @Test
    fun `no marked problem note sends her through Settings to Diagnostics to Send report, since the button sends it`() {
        for (keptSound in listOf(true, false)) {
            for (keptCaptions in listOf(true, false)) {
                english { assertFalse(ProblemNotes.marked(keptSound, keptCaptions).contains("Settings → Diagnostics → Send report")) }
                Localization.withLanguage(UILanguage.Hebrew) { assertFalse(ProblemNotes.marked(keptSound, keptCaptions).contains("הגדרות ← אבחון ← שליחת הדוח")) }
            }
        }
    }

    @Test
    fun `with the sound kept the note says the button sends the details and lines and the sound is sent from Diagnostics`() = english {
        assertTrue(ProblemNotes.marked(keptSound = true, keptCaptions = true).endsWith(" The button sends the details and lines; the sound is sent from Settings → Diagnostics."))
    }

    @Test
    fun `the report's first line says when the problem was marked, in the app's language`() {
        val at = LocalDateTime.of(2026, 11, 9, 14, 2).toEpochSecond(ZoneOffset.UTC).toDouble()
        english { assertEquals("Ozen on this phone: a captions problem was marked at ${clockTime(at, ZoneOffset.UTC)}.", ProblemNotes.reportLine(at, ZoneOffset.UTC)) }
        Localization.withLanguage(UILanguage.Hebrew) { assertEquals("אוזן בטלפון הזה: סומנה בעיה בכתוביות בשעה 14:02.", ProblemNotes.reportLine(at, ZoneOffset.UTC)) }
    }

    @Test
    fun `in Spanish and Portuguese a problem marked at one o'clock takes the singular article`() {
        val oneOClock = 3_900.0
        val tenOClock = 36_300.0
        Localization.withLanguage(UILanguage.Spanish) {
            assertTrue(ProblemNotes.reportLine(oneOClock, ZoneOffset.UTC).endsWith(" a la ${clockTime(oneOClock, ZoneOffset.UTC)}."))
            assertTrue(ProblemNotes.reportLine(tenOClock, ZoneOffset.UTC).endsWith(" a las ${clockTime(tenOClock, ZoneOffset.UTC)}."))
        }
        Localization.withLanguage(UILanguage.Portuguese) {
            assertTrue(ProblemNotes.reportLine(oneOClock, ZoneOffset.UTC).endsWith(" à ${clockTime(oneOClock, ZoneOffset.UTC)}."))
        }
    }

    @Test
    fun `the diagnostics note claims the caption lines only when they are kept`() = english {
        assertTrue(ProblemNotes.diagnostics(keptCaptions = true).contains("last few caption lines"))
        assertFalse(ProblemNotes.diagnostics(keptCaptions = false).contains("caption lines"))
    }

    @Test
    fun `when every line was from a call the note doesn't say that lines were kept`() = english {
        assertEquals(
            "The problem’s details were saved, on the phone only. Nothing from the call was added to the details.",
            ProblemNotes.marked(keptSound = false, keptCaptions = true, leftOut = CallLinesLeftOut.All),
        )
        val withSound = ProblemNotes.marked(keptSound = true, keptCaptions = true, leftOut = CallLinesLeftOut.All)
        assertFalse("lines" in withSound, withSound)
        assertTrue("the last 30 seconds of sound" in withSound && withSound.endsWith("Nothing from the call was added to the details."), withSound)
    }

    @Test
    fun `lines from the room beside a call's are named, and the call's are said to be left out`() = english {
        val note = ProblemNotes.marked(keptSound = false, keptCaptions = true, leftOut = CallLinesLeftOut.Some)
        assertTrue("the last few lines were saved" in note && note.endsWith("Nothing from the call was added to the details."), note)
        assertEquals(ProblemNotes.marked(keptSound = false, keptCaptions = false), ProblemNotes.marked(keptSound = false, keptCaptions = false, leftOut = CallLinesLeftOut.All), "saving is off: the reason stays that")
    }

    @Test
    fun `which lines are left out follows the newest few and the one that was held`() {
        val lines = List(8) { TranscriptSegment(id = UUID.randomUUID(), text = "$it", isCommitted = true, startTimestamp = it.toDouble(), lastUpdateTimestamp = it.toDouble()) }
        fun of(call: IntRange, held: Int? = null) = CallLinesLeftOut.of(lines, held?.let { lines[it].id }) { lines.indexOf(it) in call }
        assertEquals(CallLinesLeftOut.All, of(0..7))
        assertEquals(CallLinesLeftOut.Some, of(5..7))
        assertEquals(CallLinesLeftOut.None, of(0..2), "a call from before the lines the problem is about")
        assertEquals(CallLinesLeftOut.Some, of(0..2, held = 1))
        assertEquals(CallLinesLeftOut.None, of(0..2, held = 5))
        assertEquals(CallLinesLeftOut.None, CallLinesLeftOut.of(emptyList(), null) { true })
    }
}
