package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class NetworkReturnResetTest {
    private class FakeClock(var seconds: Double = 1_000.0)

    @Test
    fun `the first return of the connection restarts the backoff`() {
        val gate = NetworkReturnReset()
        assertTrue(gate.allows(1_000.0))
    }

    @Test
    fun `repeated network flaps do not restart or shorten the wait`() {
        val clock = FakeClock()
        val gate = NetworkReturnReset()
        assertTrue(gate.allows(clock.seconds))
        repeat(20) {
            clock.seconds += 20.0
            assertFalse(gate.allows(clock.seconds), "flap ${it + 1} at ${clock.seconds}")
        }
    }

    @Test
    fun `a return after the longest backoff has passed restarts it`() {
        val clock = FakeClock()
        val gate = NetworkReturnReset()
        assertTrue(gate.allows(clock.seconds))
        clock.seconds += 599.0
        assertFalse(gate.allows(clock.seconds))
        clock.seconds += 1.0
        assertTrue(gate.allows(clock.seconds))
    }

    @Test
    fun `a download that moved forward lets the next return restart the backoff once`() {
        val clock = FakeClock()
        val gate = NetworkReturnReset()
        assertTrue(gate.allows(clock.seconds))
        clock.seconds += 30.0
        gate.noteDownload(0.3)
        assertTrue(gate.allows(clock.seconds))
        clock.seconds += 30.0
        assertFalse(gate.allows(clock.seconds))
    }

    @Test
    fun `once the captions listen again the next failure starts fresh`() {
        val clock = FakeClock()
        val gate = NetworkReturnReset()
        assertTrue(gate.allows(clock.seconds))
        gate.clear()
        clock.seconds += 10.0
        assertTrue(gate.allows(clock.seconds))
    }

    @Test
    fun `a download report that has not advanced is not progress`() {
        val clock = FakeClock()
        val gate = NetworkReturnReset()
        assertTrue(gate.allows(clock.seconds))
        gate.noteDownload(0.0)
        clock.seconds += 30.0
        assertFalse(gate.allows(clock.seconds))
        gate.noteDownload(0.2)
        gate.noteDownload(0.2)
        clock.seconds += 30.0
        assertTrue(gate.allows(clock.seconds))
        gate.noteDownload(0.2)
        clock.seconds += 30.0
        assertFalse(gate.allows(clock.seconds))
    }

    @Test
    fun `a blocked return says how long is left of the wait and asking does not use it up`() {
        val gate = NetworkReturnReset()
        assertTrue(gate.allows(1_000.0))
        assertEquals(0.0, gate.waitLeft(1_000.0 + 600.0))
        assertEquals(580.0, gate.waitLeft(1_020.0))
        assertEquals(580.0, gate.waitLeft(1_020.0))
        gate.noteDownload(0.5)
        assertEquals(0.0, gate.waitLeft(1_020.0))
    }
}
