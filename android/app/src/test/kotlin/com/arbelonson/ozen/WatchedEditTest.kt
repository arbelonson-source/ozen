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
        val watched = WatchedEdit<String> { VocabularyHints.adding("late", it) }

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
        val watched = WatchedEdit<WordFix> { WordFixes.addingIfRoom(WordFix("late", "Tardy"), it) }

        watched.apply(full)
        assertFalse(assertNotNullAccepted(watched.accepted))
    }

    private fun assertNotNullAccepted(value: Boolean?): Boolean = value ?: error("the edit ran")
}
