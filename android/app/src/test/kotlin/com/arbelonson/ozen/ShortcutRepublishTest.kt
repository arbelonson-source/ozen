package com.arbelonson.ozen

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class ShortcutRepublishTest {
    private class FakeSystemShortcuts {
        var shown = false
        var publishCalls = 0
        var accept = true

        fun present() = shown

        fun publish(): Boolean {
            publishCalls++
            if (accept) shown = true
            return accept
        }

        fun systemDrops() {
            shown = false
        }
    }

    private fun ShortcutChange.open(system: FakeSystemShortcuts, label: String = "Start captions") =
        publishIfNeeded(label, system::present, system::publish)

    @Test
    fun `the shortcut is published the first time the app opens`() {
        val system = FakeSystemShortcuts()
        ShortcutChange().open(system)
        assertTrue(system.shown)
        assertEquals(1, system.publishCalls)
    }

    @Test
    fun `a shortcut the system still has is not sent again`() {
        val system = FakeSystemShortcuts()
        val change = ShortcutChange()
        change.open(system)
        change.open(system)
        assertEquals(1, system.publishCalls)
    }

    @Test
    fun `a shortcut the system dropped while the app kept running is sent again`() {
        val system = FakeSystemShortcuts()
        val change = ShortcutChange()
        change.open(system)
        system.systemDrops()
        change.open(system)
        assertTrue(system.shown)
        assertEquals(2, system.publishCalls)
    }

    @Test
    fun `a shortcut the system keeps dropping is sent every time the app opens`() {
        val system = FakeSystemShortcuts()
        val change = ShortcutChange()
        repeat(3) {
            change.open(system)
            system.systemDrops()
        }
        assertEquals(3, system.publishCalls)
    }

    @Test
    fun `a refused publish is tried again on the next open`() {
        val system = FakeSystemShortcuts().apply { accept = false }
        val change = ShortcutChange()
        change.open(system)
        system.accept = true
        change.open(system)
        assertTrue(system.shown)
        assertEquals(2, system.publishCalls)
    }

    @Test
    fun `a new label is sent even though the old shortcut is still there`() {
        val system = FakeSystemShortcuts()
        val change = ShortcutChange()
        change.open(system, "Start captions")
        change.open(system, "התחלת כתוביות")
        assertEquals(2, system.publishCalls)
    }
}
