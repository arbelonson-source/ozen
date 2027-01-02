package com.arbelonson.ozen

import com.arbelonson.ozen.NightStartCheck.Problem
import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class NightCheckLatchTest {
    @Test
    fun restoringEmergencyAlertsDoesNotReopenForAnUncoveredRingerWarning() {
        val latch = NightCheckLatch()
        val regular = listOf(Problem.RegularNotificationsOff, Problem.PhoneSilent)
        val all = listOf(Problem.NotificationsOff)
        assertTrue(latch.claim(found = regular, ringer = Problem.PhoneSilent))
        assertTrue(latch.claim(found = all))
        assertFalse(latch.claim(found = all))
        assertFalse(latch.claim(found = regular, ringer = Problem.PhoneSilent))
        assertFalse(latch.claim(found = regular, ringer = Problem.PhoneSilent))
        assertTrue(latch.claim(found = all))
    }

    @Test
    fun `turning away alerts off during the night warns once per change`() {
        val latch = NightCheckLatch()
        assertTrue(latch.claim(ozenAlerts = true))
        assertTrue(latch.claim(ozenAlerts = false))
        assertFalse(latch.claim(ozenAlerts = false))
        assertFalse(latch.claim(ozenAlerts = true))
        assertTrue(latch.claim(ozenAlerts = false))
        latch.nightStart(false)
        assertTrue(latch.claim(ozenAlerts = false))
        assertFalse(latch.claim(ozenAlerts = false))
    }

    @Test
    fun `sounds only handed over for a recording is not a night start`() {
        assertFalse(NightStartCheck.isNightStart(soundsOnly = true, pausedForRecording = true))
        assertTrue(NightStartCheck.isNightStart(soundsOnly = true, pausedForRecording = false))
        assertFalse(NightStartCheck.isNightStart(soundsOnly = false, pausedForRecording = false))
    }

    @Test
    fun `a night start is checked once until sounds only has been off`() {
        val latch = NightCheckLatch()
        latch.nightStart(true)
        assertTrue(latch.claim())
        assertFalse(latch.claim())
        latch.nightStart(true)
        assertFalse(latch.claim())
    }

    @Test
    fun `sounds only that went off and on while the screen was away is checked again`() {
        val latch = NightCheckLatch()
        assertTrue(latch.claim())
        latch.nightStart(false)
        latch.nightStart(true)
        assertTrue(latch.claim())
    }
}
