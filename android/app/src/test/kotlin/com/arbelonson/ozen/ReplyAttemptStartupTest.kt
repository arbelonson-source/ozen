package com.arbelonson.ozen

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class ReplyAttemptStartupTest {
    @Test
    fun aDelayedStartGetsAFullPlaybackCheckAfterTheEngineFinallyStarts() {
        val attempt = ReplyAttempt()
        attempt.handedOver(listOf("first"))
        repeat(4) { poll ->
            assertFalse(attempt.cutOff(engineSpeaks = false), "cut off before startup at poll ${poll + 1}")
        }
        attempt.started("first")
        assertFalse(attempt.cutOff(engineSpeaks = false))
        assertTrue(attempt.cutOff(engineSpeaks = false))
    }

    @Test
    fun anEngineThatNeverStartsCannotHoldCaptionsForever() {
        val attempt = ReplyAttempt()
        attempt.handedOver(listOf("first"))
        repeat(4) { assertFalse(attempt.cutOff(engineSpeaks = false)) }
        assertTrue(attempt.cutOff(engineSpeaks = false))
    }

    @Test
    fun aPositivePollEndsTheStartupWaitEvenWithoutAStartCallback() {
        val attempt = ReplyAttempt()
        attempt.handedOver(listOf("first"))
        repeat(3) { assertFalse(attempt.cutOff(engineSpeaks = false)) }
        assertFalse(attempt.cutOff(engineSpeaks = true))
        assertFalse(attempt.cutOff(engineSpeaks = false))
        assertTrue(attempt.cutOff(engineSpeaks = false))
    }

    @Test
    fun theNextPieceStartingBetweenSilentPollsBreaksTheStreak() {
        val attempt = ReplyAttempt()
        attempt.handedOver(listOf("first", "second"))
        attempt.started("first")
        assertFalse(attempt.cutOff(engineSpeaks = false))
        attempt.started("second")
        assertFalse(attempt.cutOff(engineSpeaks = false))
        assertTrue(attempt.cutOff(engineSpeaks = false))
    }

    @Test
    fun aLateStartFromTheFailedAttemptCannotShortenOrExtendTheRetry() {
        val attempt = ReplyAttempt()
        attempt.handedOver(listOf("old"))
        assertFalse(attempt.cutOff(engineSpeaks = false))
        assertEquals(ReplyAttempt.Failure.Retry, attempt.failed("old"))
        attempt.handedOver(listOf("retry"))
        repeat(2) { assertFalse(attempt.cutOff(engineSpeaks = false)) }
        attempt.started("old")
        repeat(2) { assertFalse(attempt.cutOff(engineSpeaks = false)) }
        assertTrue(attempt.cutOff(engineSpeaks = false))
    }
}
