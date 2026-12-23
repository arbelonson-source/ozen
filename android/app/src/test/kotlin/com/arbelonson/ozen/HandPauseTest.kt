package com.arbelonson.ozen

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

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
}
