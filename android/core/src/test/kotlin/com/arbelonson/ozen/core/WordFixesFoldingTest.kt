package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals

class WordFixesFoldingTest {
    private fun fix(heard: String, written: String) = WordFix(heard, written)

    @Test fun aHamzaOnWawOrYaMakesNoSecondFix() {
        assertEquals(listOf(fix("مؤمن", "A")), WordFixes.normalized(listOf(fix("مؤمن", "A"), fix("مومن", "B"))))
        assertEquals(2, WordFixes.normalized(listOf(fix("سائل", "A"), fix("سءيل", "B"), fix("سايل", "C"))).size)
        assertEquals(listOf(fix("سائل", "A")), WordFixes.normalized(listOf(fix("سائل", "A"), fix("سايل", "B"))))
        assertEquals("قال Momen اليوم", WordFixes.apply(listOf(fix("مؤمن", "Momen")), "قال مومن اليوم"))
        assertEquals("قال Sail اليوم", WordFixes.apply(listOf(fix("سايل", "Sail")), "قال سائل اليوم"))
    }

    @Test fun aFixThatOnlyAddsAHamzaOnWawIsKeptAndAppliedOnce() {
        val hamza = fix("مومن", "مؤمن")
        assertEquals(listOf(hamza), WordFixes.normalized(listOf(hamza)))
        val once = WordFixes.apply(listOf(hamza), "قال مومن اليوم")
        assertEquals("قال مؤمن اليوم", once)
        assertEquals(once, WordFixes.apply(listOf(hamza), once))
    }

    @Test fun aDotlessIAndADottedIAreOneWord() {
        assertEquals(listOf(fix("ısık", "A")), WordFixes.normalized(listOf(fix("ısık", "A"), fix("isik", "B"))))
        assertEquals("the Light lamp", WordFixes.apply(listOf(fix("isik", "Light")), "the ısık lamp"))
        assertEquals("the Light lamp", WordFixes.apply(listOf(fix("ısık", "Light")), "the isik lamp"))
        assertEquals(HebrewText.normalize("isik"), HebrewText.normalize("ışık"))
    }

    @Test fun theAlefMaqsuraAndTaMarbutaStayApartInAFixButFoldForAnAlert() {
        assertEquals(2, WordFixes.normalized(listOf(fix("علي", "A"), fix("على", "B"))).size)
        assertEquals(HebrewText.normalize("علي"), HebrewText.normalize("على"))
        assertEquals(2, WordFixes.normalized(listOf(fix("مدرسة", "A"), fix("مدرسه", "B"))).size)
        assertEquals(HebrewText.normalize("مدرسة"), HebrewText.normalize("مدرسه"))
    }

    @Test fun aFixAndAnAlertWordFoldHamzaAndDotlessITheSameWay() {
        for (word in listOf("مؤمن", "سائل", "أحمد", "ısık")) {
            assertEquals(HebrewText.foldingLetters(word, mergingEndings = false), WordFixes.keyOf(word))
        }
    }
}
