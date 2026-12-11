package com.arbelonson.ozen

import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class ShortcutChangeTest {
    @Test
    fun `the first shortcut is published`() {
        assertTrue(ShortcutChange().needsPublishing("Start captions"))
    }

    @Test
    fun `the same shortcut again is skipped`() {
        val change = ShortcutChange()
        change.needsPublishing("Start captions")
        assertFalse(change.needsPublishing("Start captions"))
    }

    @Test
    fun `a changed label is published again once`() {
        val change = ShortcutChange()
        change.needsPublishing("Start captions")
        assertTrue(change.needsPublishing("Start the captions"))
        assertFalse(change.needsPublishing("Start the captions"))
    }

    @Test
    fun `a failed publish is tried again`() {
        val change = ShortcutChange()
        change.needsPublishing("Start captions")
        change.failed()
        assertTrue(change.needsPublishing("Start captions"))
    }

    @Test
    fun `a publish that returns false is tried again`() {
        val change = ShortcutChange()
        change.needsPublishing("Start captions")
        change.publishResult(accepted = false)
        assertTrue(change.needsPublishing("Start captions"))
    }

    @Test
    fun `a publish that is accepted is not repeated`() {
        val change = ShortcutChange()
        change.needsPublishing("Start captions")
        change.publishResult(accepted = true)
        assertFalse(change.needsPublishing("Start captions"))
    }
}
