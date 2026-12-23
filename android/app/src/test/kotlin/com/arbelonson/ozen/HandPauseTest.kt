package com.arbelonson.ozen

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

private class PhoneStore(var saved: Long? = null) : HandPauseStore {
    var refuses = false

    override var pausedAt: Long?
        get() = saved
        set(value) {
            save(value)
        }

    override fun save(pausedAt: Long?): Boolean {
        if (refuses) return false
        saved = pausedAt
        return true
    }
}

class HandPauseTest {
    private val hour = 60 * 60 * 1_000L
    private val now = 1_800_000_000_000L

    private fun decide(asked: Boolean = false, pausedAt: Long? = null, chosen: Boolean = false, listening: Boolean = false) =
        FirstAppearanceStart.decide(askedForCaptions = asked, pausedAt = pausedAt, now = now, soundsOnlyChosen = chosen, soundsOnlyListening = listening)

    @Test
    fun `the pause is on disk as soon as it is made, so a process killed right after still knows it`() {
        val preferences = DiskPreferences()
        PreferencesHandPauseStore(preferences).pausedAt = now

        val afterKill = PreferencesHandPauseStore(DiskPreferences(preferences.disk))
        assertEquals(now, afterKill.pausedAt)

        afterKill.pausedAt = null
        assertNull(PreferencesHandPauseStore(DiskPreferences(preferences.disk)).pausedAt)
    }

    @Test
    fun `a phone that never paused by hand has no pause on disk`() {
        assertNull(PreferencesHandPauseStore(DiskPreferences()).pausedAt)
    }

    @Test
    fun `an ordinary first opening starts captions`() {
        assertEquals(FirstAppearanceStart.Captions, decide())
    }

    @Test
    fun `captions paused by hand in the last twelve hours stay stopped`() {
        assertEquals(FirstAppearanceStart.StayStopped, decide(pausedAt = now - 1_000))
        assertEquals(FirstAppearanceStart.StayStopped, decide(pausedAt = now - 12 * hour + 1))
    }

    @Test
    fun `a pause older than twelve hours no longer holds, and the opening starts captions as usual`() {
        assertEquals(FirstAppearanceStart.Captions, decide(pausedAt = now - 12 * hour))
        assertEquals(FirstAppearanceStart.Captions, decide(pausedAt = now - 48 * hour))
    }

    @Test
    fun `a pause stamped after now, from a clock set back, keeps the microphone off`() {
        assertEquals(FirstAppearanceStart.StayStopped, decide(pausedAt = now + hour))
    }

    @Test
    fun `a night of sounds only comes back as sounds only, not captions`() {
        assertEquals(FirstAppearanceStart.SoundsOnly, decide(chosen = true))
    }

    @Test
    fun `sounds only the phone already restarted is left as it is`() {
        assertEquals(FirstAppearanceStart.StayStopped, decide(chosen = true, listening = true))
    }

    @Test
    fun `the start captions shortcut or tile starts captions whatever was left`() {
        assertEquals(FirstAppearanceStart.Captions, decide(asked = true, pausedAt = now - 1_000))
        assertEquals(FirstAppearanceStart.Captions, decide(asked = true, chosen = true))
        assertEquals(FirstAppearanceStart.Captions, decide(asked = true, chosen = true, listening = true))
    }

    @Test
    fun `the store says whether the pause reached the phone`() {
        val preferences = DiskPreferences()
        assertTrue(PreferencesHandPauseStore(preferences).save(now))

        preferences.commitFails = true
        assertFalse(PreferencesHandPauseStore(preferences).save(now + 1))
        assertFalse(PreferencesHandPauseStore(preferences).save(null))
        assertEquals(now, PreferencesHandPauseStore(DiskPreferences(preferences.disk)).pausedAt)
    }

    @Test
    fun `a pause the phone could not save still holds while Ozen stays open, is reported, and is saved at the next chance`() {
        val phone = PhoneStore().apply { refuses = true }
        val reports = ArrayList<String>()
        val pause = HandPause(phone) { reports += it }

        pause.pause(now)

        assertTrue(pause.holds(now + 1_000))
        assertTrue(pause.isUnsaved)
        assertEquals(1, reports.size)
        assertNull(phone.saved)

        phone.refuses = false
        pause.saveAgain()

        assertEquals(now, phone.saved)
        assertFalse(pause.isUnsaved)
        assertTrue(pause.holds(now + 1_000))
    }

    @Test
    fun `a pause the phone could not remove no longer holds while Ozen stays open, is reported, and is removed at the next chance`() {
        val phone = PhoneStore(saved = now)
        val reports = ArrayList<String>()
        val pause = HandPause(phone) { reports += it }
        phone.refuses = true

        pause.forget()

        assertFalse(pause.holds(now + 1_000))
        assertNull(pause.pausedAt(now + 1_000))
        assertTrue(pause.isUnsaved)
        assertEquals(1, reports.size)

        phone.refuses = false
        assertNull(pause.pausedAt(now + 2_000))

        assertNull(phone.saved)
        assertFalse(pause.isUnsaved)
    }

    @Test
    fun `a pause made after one the phone could not remove is the one that holds`() {
        val phone = PhoneStore(saved = now - hour)
        val pause = HandPause(phone)
        phone.refuses = true
        pause.forget()

        pause.pause(now)

        assertEquals(now, pause.pausedAt(now + 1_000))
        phone.refuses = false
        pause.saveAgain()
        assertEquals(now, phone.saved)
    }

    @Test
    fun `a pause stamped after now, from a clock set back, is counted from now on, so it ends within twelve hours`() {
        val phone = PhoneStore(saved = now + 5 * hour)
        val pause = HandPause(phone)

        assertTrue(pause.holds(now))

        assertEquals(now, phone.saved)
        assertTrue(pause.holds(now + 12 * hour - 1))
        assertFalse(pause.holds(now + 12 * hour))
    }

    @Test
    fun `a pause with no stamp from the future is left as it was written`() {
        val phone = PhoneStore(saved = now - hour)
        val pause = HandPause(phone)

        assertTrue(pause.holds(now))

        assertEquals(now - hour, phone.saved)
        assertFalse(pause.isUnsaved)
    }
}
