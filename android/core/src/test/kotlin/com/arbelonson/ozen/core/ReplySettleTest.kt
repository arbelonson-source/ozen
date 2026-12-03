package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class ReplySettleTest {
    private val kinds = SpeakingOutput.Kind.entries

    @Test
    fun `a Bluetooth route waits longer than the phone speaker or a wire`() {
        val speaker = ReplySettle.seconds(true, SpeakingOutput.Kind.PhoneSpeaker)
        val wired = ReplySettle.seconds(true, SpeakingOutput.Kind.Wired)
        val bluetooth = ReplySettle.seconds(true, SpeakingOutput.Kind.Bluetooth)
        assertTrue(bluetooth > speaker)
        assertTrue(bluetooth > wired)
        assertEquals(SpeechPauseCoordinator.SETTLE_SECONDS, speaker)
    }

    @Test
    fun `a reported route latency is added on top of the base settle`() {
        val base = ReplySettle.seconds(true, SpeakingOutput.Kind.Bluetooth, latencyMillis = 0)
        val laggy = ReplySettle.seconds(true, SpeakingOutput.Kind.Bluetooth, latencyMillis = 400)
        assertEquals(0.4, laggy - base, 1e-9)
    }

    @Test
    fun `the wait is capped so captions never stay muted long`() {
        kinds.forEach { kind ->
            assertTrue(ReplySettle.seconds(true, kind, latencyMillis = 60_000) <= ReplySettle.MAX_SECONDS)
        }
        assertEquals(ReplySettle.MAX_SECONDS, ReplySettle.seconds(true, SpeakingOutput.Kind.Bluetooth, latencyMillis = 60_000))
    }

    @Test
    fun `nothing is waited for when no reply was spoken`() {
        kinds.forEach { kind -> assertEquals(0.0, ReplySettle.seconds(false, kind, latencyMillis = 500)) }
    }

    @Test
    fun `a negative latency never shortens the settle`() {
        assertEquals(
            ReplySettle.seconds(true, SpeakingOutput.Kind.Wired, latencyMillis = 0),
            ReplySettle.seconds(true, SpeakingOutput.Kind.Wired, latencyMillis = -300),
        )
    }
}
