package com.arbelonson.ozen

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class TypedDraftTest {
    @Test
    fun `typed words belong to the call they were typed in, and spaces or line breaks change nothing about that`() {
        assertEquals("a", TypedDraft.call("", "The code", typedIn = null, now = "a"))
        for (after in listOf("The code ", "The code\n", " The  code", "Thecode")) assertEquals("a", TypedDraft.call("The code", after, typedIn = "a", now = "b"), "[$after]")
        assertEquals("b", TypedDraft.call("The code", "The codes", typedIn = "a", now = "b"))
        assertEquals("b", TypedDraft.call("The code", "The cod", typedIn = "a", now = "b"))
        assertNull(TypedDraft.call("The code", "", typedIn = "a", now = "b"))
        assertNull(TypedDraft.call("The code", " \n", typedIn = "a", now = "b"))
        assertNull(TypedDraft.call("The code", "The codes", typedIn = "a", now = null), "changed in the room, after the call")
        assertEquals("a", TypedDraft.call("The code", "The code ", typedIn = "a", now = null))
    }

    @Test
    fun `one new line alone is the keyboard's key, and a pasted text with lines is not`() {
        for (after in listOf("I am here\n", "I am\n here", "\nI am here")) assertTrue(TypedDraft.isReturn("I am here", after), "[$after]")
        assertTrue(TypedDraft.isReturn("one\ntwo", "one\n\ntwo"))
        for (after in listOf("I am here", "I am here!", "I am here\n\n", "I am her\n", "one\ntwo")) assertFalse(TypedDraft.isReturn("I am here", after), "[$after]")
    }
}
