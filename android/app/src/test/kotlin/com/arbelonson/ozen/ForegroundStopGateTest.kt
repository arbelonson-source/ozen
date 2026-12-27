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

    @Test
    fun aStopHeldForAnEarlierStartSurvivesALaterStartThatAndroidRefuses() {
        gate.started()
        assertFalse(gate.stopNow())
        val before = gate.started()
        gate.rejected(before)
        assertTrue(gate.reachedForeground())
    }

    @Test
    fun aStopHeldForAnEarlierStartIsForgottenOnceALaterStartIsAccepted() {
        gate.started()
        gate.stopNow()
        gate.started()
        assertFalse(gate.reachedForeground())
        assertFalse(gate.reachedForeground())
    }

    @Test
    fun aRefusedStartWithNothingEarlierLeavesTheGateOpen() {
        gate.rejected(gate.started())
        assertTrue(gate.stopNow())
    }

    @Test
    fun aStopDuringARefusedStartWithNothingEarlierIsNotKept() {
        val before = gate.started()
        assertFalse(gate.stopNow())
        gate.rejected(before)
        assertFalse(gate.reachedForeground())
    }

    @Test
    fun aStartAndroidAnswersWithNoServiceLeavesTheGateOpen() {
        assertFalse(TranscribeKeepAliveService.begin(gate) { null })
        assertTrue(gate.stopNow())
    }

    @Test
    fun aStartAndroidAcceptsHoldsAStopUntilTheServiceIsInTheForeground() {
        assertTrue(TranscribeKeepAliveService.begin(gate) { Any() })
        assertFalse(gate.stopNow())
        assertTrue(gate.reachedForeground())
    }
}
