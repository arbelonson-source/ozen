package com.arbelonson.ozen

import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class ForegroundStopGateTest {
    private val gate = ForegroundStopGate()

    @Test
    fun aStopBeforeTheServiceReachedTheForegroundWaitsForIt() {
        gate.started()
        assertFalse(gate.stopNow())
        assertTrue(gate.reachedForeground())
    }

    @Test
    fun aStopAfterTheServiceReachedTheForegroundGoesAtOnce() {
        gate.started()
        assertFalse(gate.reachedForeground())
        assertTrue(gate.stopNow())
    }

    @Test
    fun aStopWithNothingStartedGoesAtOnce() {
        assertTrue(gate.stopNow())
    }

    @Test
    fun aNewStartForgetsAStopThatWasWaiting() {
        gate.started()
        gate.stopNow()
        gate.started()
        assertFalse(gate.reachedForeground())
    }
}
