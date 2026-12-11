package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class SharedFileNameMakeTest {
    private fun make(name: String) = SharedFileName.make(name)

    private fun points(text: String) = text.codePoints().toArray().toList()

    private fun clusters(text: String): List<String> {
        val it = java.text.BreakIterator.getCharacterInstance(java.util.Locale.ROOT)
        it.setText(text)
        val out = ArrayList<String>()
        var start = 0
        var end = it.next()
        while (end != java.text.BreakIterator.DONE) {
            out.add(text.substring(start, end))
            start = end
            end = it.next()
        }
        return out
    }

    @Test
    fun `a name that climbs out of its folder cannot`() {
        assertEquals("_x", make("../x"))
    }

    @Test
    fun `separators and the characters other systems refuse become underscores`() {
        assertEquals("a_b_c", make("a/b:c"))
        assertEquals("who_ _me_ _you___", make("who? \"me\" <you>|*"))
        assertEquals(points("line_break_"), points(make("line\nbreak\u0007")))
    }

    @Test
    fun `nothing usable falls back to a plain word`() {
        for (name in listOf("", "   ", ".", "..", "...", " . . ")) assertEquals("recording", make(name), "for \"$name\"")
    }

    @Test
    fun `a long name is cut to eighty characters`() {
        assertEquals("a".repeat(80), make("a".repeat(300)))
    }

    @Test
    fun `an emoji is never cut in half, and the name stays short in bytes too`() {
        val microphone = make("🎤" + "x".repeat(100))
        assertEquals(80, clusters(microphone).size)
        assertTrue(microphone.startsWith("🎤x"))
        val family = "👨‍👩‍👧"
        val made = make(family.repeat(100))
        assertTrue(made.toByteArray(Charsets.UTF_8).size <= 200)
        assertTrue(made.isNotEmpty())
        assertTrue(clusters(made).all { it == family })
    }

    @Test
    fun `a name cut at eighty never ends inside a surrogate pair or a combining sequence`() {
        val pictures = make("x".repeat(79) + "🎤🎤")
        assertEquals("x".repeat(79) + "🎤", pictures)
        val accents = make("x".repeat(79) + "é́")
        assertEquals("x".repeat(79) + "é́", accents)
        assertFalse(Character.isLowSurrogate(pictures.last()) && !Character.isHighSurrogate(pictures[pictures.length - 2]))
    }

    @Test
    fun `direction marks that could disguise the end of a name are left out`() {
        assertEquals(points("notetvs"), points(make("note‮tvs")))
        assertEquals(points("note‮txt.exe".replace("‮", "")), points(make("note‮txt.exe")))
        assertEquals(points("שיחה"), points(make("‏שיחה‎")))
        assertEquals("ab", make("⁦a⁧b⁩"))
    }

    @Test
    fun `a zero-width space is left out like the other invisible marks`() {
        assertEquals(points("ab"), points(make("a​b")))
        assertEquals("recording", make("​​"))
    }

    @Test
    fun `an ordinary name, Hebrew or not, stays as it is`() {
        assertEquals("Lecture 4", make("Lecture 4"))
        assertEquals("הרצאה 4", make("הרצאה 4"))
        assertEquals("PTT-2026.10.16-WA0003", make("PTT-2026.10.16-WA0003"))
    }

    @Test
    fun `emoji tag characters are dropped except inside a flag`() {
        val tags = "󠁧󠁢󠁥󠁮󠁧󠁿"
        val flag = "🏴$tags"
        assertEquals("a$flag", make("a$flag"))
        assertEquals("ab", make("a󠁁󠁿b"))
        assertEquals("🏴", make("🏴󠁧"))
    }

    @Test
    fun `a joiner stays between letters, marks or pictures, and goes elsewhere`() {
        assertEquals("a‍b", make("a‍b"))
        assertEquals("a  b", make("a ‍ b"))
        assertEquals("ab", make("‍ab‍"))
        assertEquals("a󰀀", make("a‍󰀀"))
        assertEquals("󰀀a", make("󰀀‍a"))
        assertEquals("a⃝‍b", make("a⃝‍b"))
        assertEquals("👨‍👩", make("👨‍👩"))
    }

    @Test
    fun `a non-joiner at the ends is trimmed with the dots`() {
        assertEquals("ab", make("‌.ab.‌"))
        assertEquals("a‌b", make("a‌b"))
    }
}
