package com.arbelonson.ozen

import com.arbelonson.ozen.core.VocabularyHints
import com.arbelonson.ozen.core.WordFix
import com.arbelonson.ozen.core.WordFixes
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class WatchedEditTest {
    @Test
    fun `an edit that has not run is neither accepted nor refused`() {
        assertNull(WatchedEdit<String> { it }.accepted)
    }

    @Test
    fun `a word refused by a stored list that filled up meanwhile is reported as refused`() {
        val full = (1..VocabularyHints.maximumTerms).map { "word$it" }
        val watched = WatchedEdit<String>(refusedWhen = { it.size >= VocabularyHints.maximumTerms && VocabularyHints.listedEntry("late", it) == null }) { VocabularyHints.adding("late", it) }

        assertEquals(full, watched.apply(full))
        assertFalse(assertNotNullAccepted(watched.accepted))
    }

    @Test
    fun `a word that found room is reported as accepted`() {
        val watched = WatchedEdit<String> { VocabularyHints.adding("Noa", it) }

        assertEquals(listOf("Noa", "Dana"), watched.apply(listOf("Dana")))
        assertTrue(assertNotNullAccepted(watched.accepted))
    }

    @Test
    fun `a fix refused by a stored list that filled up meanwhile is reported as refused`() {
        val full = (1..WordFixes.MAXIMUM_FIXES).map { WordFix("heard$it", "Fixed$it") }
        val watched = WatchedEdit<WordFix>(refusedWhen = { WordFixes.refusal(WordFix("late", "Tardy"), it) == WordFixes.Refusal.Full }) { WordFixes.addingIfRoom(WordFix("late", "Tardy"), it) }

        watched.apply(full)
        assertFalse(assertNotNullAccepted(watched.accepted))
    }

    @Test
    fun `a word another edit already added is accepted as a repeat, not refused as a full list`() {
        val watched = WatchedEdit<String>(refusedWhen = { it.size >= VocabularyHints.maximumTerms && VocabularyHints.listedEntry("Noa", it) == null }) { VocabularyHints.adding("Noa", it) }

        assertEquals(listOf("Noa"), watched.apply(listOf("Noa")))
        assertTrue(assertNotNullAccepted(watched.accepted))
    }

    @Test
    fun `a fix already first in the list is accepted as a repeat, not refused as a full list`() {
        val fix = WordFix("heard", "Fixed")
        val watched = WatchedEdit<WordFix>(refusedWhen = { WordFixes.refusal(fix, it) == WordFixes.Refusal.Full }) { WordFixes.addingIfRoom(fix, it) }

        assertEquals(listOf(fix), watched.apply(listOf(fix)))
        assertTrue(assertNotNullAccepted(watched.accepted))
    }

    @Test
    fun `an identical fix on a full list is accepted as a repeat`() {
        val full = (1..WordFixes.MAXIMUM_FIXES).map { WordFix("heard$it", "Fixed$it") }
        val watched = WatchedEdit<WordFix>(refusedWhen = { WordFixes.refusal(full[0], it) == WordFixes.Refusal.Full }) { WordFixes.addingIfRoom(full[0], it) }

        watched.apply(full)
        assertTrue(assertNotNullAccepted(watched.accepted))
    }

    private fun assertNotNullAccepted(value: Boolean?): Boolean = value ?: error("the edit ran")
}
