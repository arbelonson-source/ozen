package com.arbelonson.ozen

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class ReplyAttemptPollingTest {
    @Test
    fun silenceSampledBeforeADelayedStartDoesNotCountAgainstPlayback() {
        val attempt = ReplyAttempt()
        attempt.handedOver(listOf("first"))
        val generation = attempt.generation
        repeat(3) { assertFalse(attempt.cutOff(engineSpeaks = false)) }
        val beforeStart = attempt.progress
        attempt.started("first")
        assertEquals(generation, attempt.generation)
        assertFalse(attempt.cutOff(engineSpeaks = false, since = beforeStart))
        assertFalse(attempt.cutOff(engineSpeaks = false))
        assertTrue(attempt.cutOff(engineSpeaks = false))
    }
}
