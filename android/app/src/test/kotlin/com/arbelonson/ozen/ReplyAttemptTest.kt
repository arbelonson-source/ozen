package com.arbelonson.ozen

import com.arbelonson.ozen.ReplyAttempt.Failure
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class ReplyAttemptTest {
    @Test
    fun theFirstErrorInAReplyIsRetriedOnce() {
        val attempt = ReplyAttempt()
        attempt.handedOver(listOf("a", "b"))
        assertEquals(Failure.Retry, attempt.failed("b"))
    }

    @Test
    fun anErrorOnTheRetryGivesUp() {
        val attempt = ReplyAttempt()
        attempt.handedOver(listOf("a"))
        attempt.failed("a")
        attempt.handedOver(listOf("c"))
        assertEquals(Failure.GiveUp, attempt.failed("c"))
    }

    @Test
    fun theOtherPiecesOfAFailedAttemptAreNotCountedAgain() {
        val attempt = ReplyAttempt()
        attempt.handedOver(listOf("a", "b"))
        attempt.failed("a")
        assertEquals(Failure.Ignore, attempt.failed("b"))
    }

    @Test
    fun anErrorFromAnotherReplyIsIgnored() {
        val attempt = ReplyAttempt()
        attempt.handedOver(listOf("a"))
        assertEquals(Failure.Ignore, attempt.failed("old"))
        assertEquals(Failure.Retry, attempt.failed("a"))
    }

    @Test
    fun aFailureMakesAnEarlierHandOverStale() {
        val attempt = ReplyAttempt()
        attempt.handedOver(listOf("a"))
        val first = attempt.generation
        attempt.failed("a")
        assertTrue(attempt.generation != first)
    }

    @Test
    fun aRetryThatSaysEverythingNeverGivesUp() {
        val attempt = ReplyAttempt()
        attempt.handedOver(listOf("a"))
        attempt.failed("a")
        attempt.handedOver(listOf("c"))
        assertEquals(Failure.Ignore, attempt.failed("a"))
    }

    @Test
    fun aReplyThatAlreadyPlayedSomeOfItIsNotSaidAgain() {
        val attempt = ReplyAttempt()
        attempt.handedOver(listOf("a", "b"))
        attempt.started("a")
        assertEquals(Failure.GiveUp, attempt.failed("b"))
    }

    @Test
    fun aPieceOfAnotherReplyStartingIsNotCounted() {
        val attempt = ReplyAttempt()
        attempt.handedOver(listOf("a", "b"))
        attempt.started("old")
        assertEquals(Failure.Retry, attempt.failed("a"))
    }
}
