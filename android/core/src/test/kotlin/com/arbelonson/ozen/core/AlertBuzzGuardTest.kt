package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class AlertBuzzGuardTest {
    private val critical = SoundEvent.Importance.Critical
    private val high = SoundEvent.Importance.High
    private val low = SoundEvent.Importance.Low

    @Test
    fun `with nothing buzzing every alert buzzes`() {
        val guard = AlertBuzzGuard()
        assertTrue(guard.mayBuzz(low, 100.0))
        assertTrue(guard.mayBuzz(critical, 100.0))
    }

    @Test
    fun `a doorbell heard during a smoke alarm does not cut its buzz short`() {
        val guard = AlertBuzzGuard()
        guard.started(critical, AlertVibration.pattern(critical), 100.0)
        assertFalse(guard.mayBuzz(low, 101.0))
        assertFalse(guard.mayBuzz(high, 102.0))
    }

    @Test
    fun `an alert as important as the running buzz does not replace it`() {
        val guard = AlertBuzzGuard()
        guard.started(high, AlertVibration.pattern(high), 100.0)
        assertFalse(guard.mayBuzz(high, 100.5))
    }

    @Test
    fun `a more important alert replaces a running buzz`() {
        val guard = AlertBuzzGuard()
        guard.started(low, AlertVibration.pattern(low), 100.0)
        assertTrue(guard.mayBuzz(critical, 100.1))
    }

    @Test
    fun `once the pattern has finished the next alert buzzes`() {
        val guard = AlertBuzzGuard()
        val pattern = AlertVibration.pattern(critical)
        guard.started(critical, pattern, 100.0)
        assertFalse(guard.mayBuzz(low, 100.0 + pattern.totalSeconds - 0.01))
        assertTrue(guard.mayBuzz(low, 100.0 + pattern.totalSeconds))
    }

    @Test
    fun `a clock set back does not keep a buzz running`() {
        val guard = AlertBuzzGuard()
        guard.started(critical, AlertVibration.pattern(critical), 100.0)
        assertTrue(guard.mayBuzz(low, 100.0 - 3_600.0))
    }

    @Test
    fun `the replacing buzz is the one that now runs`() {
        val guard = AlertBuzzGuard()
        guard.started(low, AlertVibration.pattern(low), 100.0)
        guard.started(critical, AlertVibration.pattern(critical), 100.1)
        assertEquals(false, guard.mayBuzz(high, 101.0))
    }

    @Test
    fun `a wall clock that jumps back during a buzz does not let a quieter alert cut it`() {
        var monotonic = 500.0
        val guard = AlertBuzzGuard { monotonic }
        guard.started(critical, AlertVibration.pattern(critical))
        monotonic += 1.0
        assertFalse(guard.mayBuzz(low))
        assertFalse(guard.mayBuzz(high))
    }

    @Test
    fun `a keyword arriving during a critical buzz plays nothing`() {
        var monotonic = 10.0
        val guard = AlertBuzzGuard { monotonic }
        val played = mutableListOf<AlertVibration>()
        assertTrue(guard.play(critical, AlertVibration.pattern(critical)) { played += it })
        monotonic += 0.5
        assertFalse(guard.play(low, AlertVibration.pattern(low)) { played += it })
        assertEquals(1, played.size)
    }

    @Test
    fun `a critical buzz replaces a running low one`() {
        var monotonic = 10.0
        val guard = AlertBuzzGuard { monotonic }
        val played = mutableListOf<AlertVibration>()
        assertTrue(guard.play(low, AlertVibration.pattern(low)) { played += it })
        monotonic += 0.1
        assertTrue(guard.play(critical, AlertVibration.pattern(critical)) { played += it })
        assertEquals(2, played.size)
    }
}
