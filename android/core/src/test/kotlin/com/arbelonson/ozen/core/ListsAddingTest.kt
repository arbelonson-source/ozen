package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals

class ListsAddingTest {
    @Test
    fun `a word added to a stored list that filled up meanwhile is refused and nothing is evicted`() {
        val full = (1..VocabularyHints.maximumTerms).map { "word$it" }

        assertEquals(full, VocabularyHints.adding("late", full))
    }

    @Test
    fun `a word added to a stored list that already has it changes nothing`() {
        val stored = listOf("Dana", "Noa")

        assertEquals(stored, VocabularyHints.adding("dana", stored))
    }

    @Test
    fun `a word added to a stored list with room goes first`() {
        assertEquals(listOf("Noa", "Dana"), VocabularyHints.adding("Noa", listOf("Dana")))
    }

    @Test
    fun `a fix added to a stored list that filled up meanwhile is refused and nothing is evicted`() {
        val full = (1..WordFixes.MAXIMUM_FIXES).map { WordFix("heard$it", "Fixed$it") }

        assertEquals(full, WordFixes.addingIfRoom(WordFix("late", "Tardy"), full))
    }

    @Test
    fun `a fix for a word already fixed replaces it even when the stored list is full`() {
        val full = (1..WordFixes.MAXIMUM_FIXES).map { WordFix("heard$it", "Fixed$it") }
        val kept = WordFixes.addingIfRoom(WordFix("heard1", "Other"), full)

        assertEquals(WordFixes.MAXIMUM_FIXES, kept.size)
        assertEquals("Other", kept.first { it.heard == "heard1" }.written)
    }
}
