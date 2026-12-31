package com.arbelonson.ozen

import com.arbelonson.ozen.core.AlertVibration
import com.arbelonson.ozen.core.CallEndReason
import com.arbelonson.ozen.core.CallLineState
import com.arbelonson.ozen.core.CallPhase
import com.arbelonson.ozen.core.CallSource
import com.arbelonson.ozen.core.FakeCallLine
import com.arbelonson.ozen.core.IncomingCall
import com.arbelonson.ozen.core.SoundEvent
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runTest

@OptIn(ExperimentalCoroutinesApi::class)
class PhoneCallsTest {
    private class Host : PhoneCalls.Host {
        override var inFront = true
        override var quietHours = false
        override var phoneCallHere = false
        override var simple = false
        var alarmBuzzing = false
        var serviceStarts = true
        var line: UUID? = null
        val did = mutableListOf<String>()
        var buzzes = 0
        var wanted: () -> Unit = {}

        override fun buzz(vibration: AlertVibration, rank: SoundEvent.Importance): Boolean {
            if (alarmBuzzing) return false
            if (rank == SoundEvent.Importance.Medium) { did += "over"; return true }
            assertEquals(SoundEvent.Importance.High, rank)
            buzzes++
            return true
        }

        override fun announce(text: String) { did += "say $text" }
        override fun postRing(call: IncomingCall) { did += "ring ${call.id}" }
        override fun postMissed(call: IncomingCall, at: Double) { did += "missed ${call.id}" }
        override fun withdraw() { did += "withdraw" }
        override fun blinkLight() { did += "light" }
        override fun stopLight() { did += "dark" }
        override fun keepAlive(): Boolean { did += "service"; return serviceStarts }
        override fun playVoice(on: Boolean) { did += "voice $on" }
        override fun playAloud(on: Boolean) { did += "aloud $on" }
        override fun lineWanted() = wanted()
        override fun newestLine() = line
        var heardNobody = false
        override fun nobodySpoke(seconds: Double, since: Double): Boolean {
            assertEquals(5.0, seconds)
            return heardNobody
        }
    }

    private val host = Host()
    private val line = FakeCallLine()

    private fun calls(test: suspend TestScope.(PhoneCalls) -> Unit) = runTest(UnconfinedTestDispatcher()) {
        test(PhoneCalls(line, backgroundScope, host, now = { 1_000.0 + testScheduler.currentTime / 1_000.0 }))
    }

    @Test
    fun `a ring in front buzzes and flashes again and again until it is answered`() = calls { calls ->
        line.ring("Dana", id = "a")
        assertEquals(1, host.buzzes)
        advanceTimeBy(PhoneCalls.RING_MILLIS * 3 + 1)
        assertEquals(4, host.buzzes)
        assertEquals(4, calls.pulses.value)
        assertTrue(calls.answer("a"))
        advanceTimeBy(60_000)
        assertEquals(4, host.buzzes)
        assertIs<CallScreen.Talking>(calls.screen.value)
        assertFalse(host.did.any { it.startsWith("ring") }, "no notification while the card is on screen")
    }

    @Test
    fun `a ring never cuts a safety alert short`() = calls { calls ->
        host.alarmBuzzing = true
        line.ring("Dana")
        advanceTimeBy(PhoneCalls.RING_MILLIS + 1)
        assertEquals(0, calls.pulses.value)
        host.alarmBuzzing = false
        advanceTimeBy(PhoneCalls.RING_MILLIS)
        assertEquals(1, calls.pulses.value)
    }

    @Test
    fun `away from the app a ring is a notification and the light, and moves to the card on return`() = calls { calls ->
        host.inFront = false
        line.ring("Dana", id = "a")
        assertEquals(0, host.buzzes)
        assertTrue("ring a" in host.did && "light" in host.did)
        host.inFront = true
        host.did.clear()
        calls.frontChanged()
        assertEquals("withdraw", host.did.first())
        assertEquals(1, host.buzzes)
        host.inFront = false
        host.did.clear()
        calls.frontChanged()
        assertEquals(listOf("ring a"), host.did.filter { it.startsWith("ring") || it == "light" }, "the light blinks once a call")
        advanceTimeBy(PhoneCalls.RING_MILLIS * 2)
        assertEquals(1, host.buzzes)
    }

    @Test
    fun `quiet hours keep a call off a phone that is put away, and never off the app in front`() = calls { calls ->
        host.quietHours = true
        host.inFront = false
        line.ring("Dana")
        assertFalse(host.did.any { it.startsWith("ring") || it == "light" })
        host.inFront = true
        calls.frontChanged()
        assertEquals(1, host.buzzes)
    }

    @Test
    fun `nothing answers by itself however long it rings`() = calls { calls ->
        line.ring("Dana")
        advanceTimeBy(45_000)
        assertIs<CallPhase.Ringing>(line.phase.value)
        assertFalse("service" in host.did || "voice true" in host.did)
        line.end(CallEndReason.NoAnswer)
        assertEquals(CallOver.Missed, (calls.screen.value as CallScreen.Over).how)
    }

    @Test
    fun `the microphone's service starts when the call connects and not at the tap of Answer`() = calls { calls ->
        line.connectsAtOnce = false
        line.ring("Dana", id = "a")
        calls.answer("a")
        assertIs<CallScreen.Connecting>(calls.screen.value)
        assertFalse("service" in host.did)
        line.end(CallEndReason.AnsweredElsewhere)
        assertFalse("service" in host.did || "voice true" in host.did)
        assertEquals(CallOver.AnsweredElsewhere, (calls.screen.value as CallScreen.Over).how)
    }

    @Test
    fun `an old notification can't answer, decline or hang up the next call`() = calls { calls ->
        line.ring("Dana", id = "a")
        line.end(CallEndReason.CallerLeft)
        line.ring("Noa", id = "b")
        assertFalse(calls.answer("a"))
        calls.decline("a")
        assertIs<CallPhase.Ringing>(line.phase.value)
        calls.answer("b")
        calls.hangUp("a")
        assertTrue(line.phase.value.isConnected)
        calls.hangUp("b")
        assertEquals(CallOver.HungUp, (calls.screen.value as CallScreen.Over).how)
    }

    @Test
    fun `a refused service leaves the call going and is asked for again when Ozen comes to the front`() = calls { calls ->
        host.serviceStarts = false
        line.ring("Dana", id = "a")
        calls.answer("a")
        assertIs<CallScreen.Talking>(calls.screen.value)
        assertTrue("voice true" in host.did)
        host.serviceStarts = true
        calls.frontChanged()
        calls.frontChanged()
        assertEquals(2, host.did.count { it == "service" }, "asked again once, and not after it is up")
    }

    @Test
    fun `the end says what ended it`() = calls { calls ->
        fun talk(id: String) { line.ring("Dana", id = id); calls.answer(id) }
        fun how() = (calls.screen.value as CallScreen.Over).how
        talk("a"); line.end(CallEndReason.CallerLeft); assertEquals(CallOver.CallerLeft, how())
        assertEquals(1, host.did.count { it == "over" }, "a buzz says that nobody is there any more")
        talk("b"); line.end(CallEndReason.LineLost); assertEquals(CallOver.LineLost, how())
        talk("c"); line.hangUp(); assertEquals(CallOver.CaptionsStopped, how())
        host.phoneCallHere = true
        talk("d"); line.hangUp(); assertEquals(CallOver.PhoneCall, how())
        host.phoneCallHere = false
        host.did.clear()
        talk("e"); calls.hangUp("e"); assertEquals(CallOver.HungUp, how())
        assertFalse("over" in host.did)
        line.ring("Dana", id = "f"); line.end(CallEndReason.LineLost); assertEquals(CallOver.Missed, how())
        line.ring("Dana", id = "g"); calls.decline("g"); assertEquals(CallOver.Declined, how())
        calls.putAway()
        assertEquals(CallScreen.None, calls.screen.value)
    }

    @Test
    fun `a call missed while away leaves a note, one missed in front only its card`() = calls { calls ->
        line.ring("Dana", id = "a"); line.end(CallEndReason.CallerLeft)
        assertFalse(host.did.any { it.startsWith("missed") })
        host.inFront = false
        line.ring("Dana", id = "b"); line.end(CallEndReason.NoAnswer)
        assertTrue(host.did.indexOf("missed b") > host.did.lastIndexOf("ring b"))
        assertEquals("missed b", host.did.last { it != "dark" && !it.startsWith("voice") }, "the ring is taken away before the note, not after")
        host.inFront = true
        host.did.clear()
        calls.frontChanged()
        assertTrue("withdraw" in host.did)
    }

    @Test
    fun `typed words go to the caller only in a call and only within the limit`() = calls { calls ->
        assertFalse(calls.say("Hello"))
        line.ring("Dana", id = "a")
        assertFalse(calls.say("Hello"))
        calls.answer("a")
        assertTrue(calls.say("  Hello "))
        assertFalse(calls.say("   "))
        assertFalse(calls.say("x".repeat(501)))
        assertEquals(listOf("Hello"), line.said)
        line.end(CallEndReason.CallerLeft)
        assertFalse(calls.say("Are you there"))
    }

    @Test
    fun `the loudspeaker is off again for the next call`() = calls { calls ->
        calls.setAloud(true)
        assertFalse(calls.aloud.value)
        line.ring("Dana", id = "a"); calls.answer("a")
        calls.setAloud(true)
        assertTrue(calls.aloud.value)
        line.end(CallEndReason.CallerLeft)
        line.ring("Noa", id = "b"); calls.answer("b")
        assertFalse(calls.aloud.value)
    }

    @Test
    fun `the lines open only while Ozen can ring, and never close under a call`() = calls { calls ->
        host.wanted = { if (calls.wanted) line.open() else line.close() }
        line.close()
        calls.update(takesCalls = false, canRing = true)
        assertEquals(CallLineState.Off, line.state.value)
        calls.update(takesCalls = true, canRing = true)
        assertEquals(CallLineState.Ready, line.state.value)
        calls.update(takesCalls = true, canRing = false)
        advanceTimeBy(PhoneCalls.AWAY_MILLIS - 1)
        assertTrue(calls.wanted, "a short look at another app")
        calls.update(takesCalls = true, canRing = true)
        advanceTimeBy(PhoneCalls.AWAY_MILLIS * 2)
        assertTrue(calls.wanted)
        calls.update(takesCalls = true, canRing = false)
        line.ring("Dana", id = "a"); calls.answer("a")
        advanceTimeBy(PhoneCalls.AWAY_MILLIS * 4)
        assertTrue(line.phase.value.isConnected)
        calls.hangUp("a")
        advanceTimeBy(2_000)
        assertFalse(calls.wanted)
        assertEquals(CallLineState.Off, line.state.value)
    }

    @Test
    fun `turned off in the middle of a call it ends at once as the person's own doing`() = calls { calls ->
        host.wanted = { if (calls.wanted) line.open() else line.close() }
        calls.update(takesCalls = true, canRing = true)
        line.ring("Dana", id = "a"); calls.answer("a")
        calls.update(takesCalls = false, canRing = true)
        assertEquals(CallOver.HungUp, (calls.screen.value as CallScreen.Over).how)
    }

    @Test
    fun `the simple screen begins after the last line from before the call`() = calls { calls ->
        val before = UUID.randomUUID()
        host.line = before
        line.ring("Dana", id = "a"); calls.answer("a")
        assertEquals(before, calls.lineBefore)
        host.line = null
        line.end(CallEndReason.CallerLeft)
        line.ring("Dana", id = "b"); calls.answer("b")
        assertNull(calls.lineBefore)
        val lines = List(3) { CaptionLine(UUID.randomUUID(), "$it", isFinal = true) }
        assertEquals(lines.drop(2), callLines(lines, lines[1].id))
        assertEquals(lines, callLines(lines, null))
        assertEquals(lines, callLines(lines, UUID.randomUUID()))
    }

    @Test
    fun `in an ordinary phone call the phone itself says what is typed`() = calls { calls ->
        line.ring(from = "050-1234567", source = CallSource.Line, id = "a")
        calls.answer("a")
        assertFalse(calls.typedGoesToCaller || calls.say("Hello"))
        assertTrue(line.said.isEmpty())
    }

    @Test
    fun `silence is said for a caller who says nothing and for a line without sound, and goes with the next words`() = calls { calls ->
        host.heardNobody = true
        line.ring("Dana", id = "a")
        assertFalse(calls.nobodySpeaks.value)
        calls.answer("a")
        assertTrue(calls.nobodySpeaks.value)
        host.heardNobody = false
        advanceTimeBy(PhoneCalls.SILENCE_CHECK_MILLIS + 1)
        assertFalse(calls.nobodySpeaks.value)
        line.goQuiet()
        advanceTimeBy(PhoneCalls.SILENCE_CHECK_MILLIS + 1)
        assertTrue(calls.nobodySpeaks.value)
        line.end(CallEndReason.CallerLeft)
        assertFalse(calls.nobodySpeaks.value)
    }

    @Test
    fun `hang up on the simple screen hears nothing for two seconds and then a single tap`() {
        var millis = 5_000L
        val touches = FirstTouches { millis }
        millis += 1_999
        assertFalse(touches.counts())
        millis += 1
        assertTrue(touches.counts())
    }

    @Test
    fun `the simple screen shows only the call's own words, also after the room is heard again`() {
        val call = IncomingCall("a", "Dana")
        val (room, said, after) = List(3) { CaptionLine(UUID.randomUUID(), "$it", isFinal = true) }
        val over = CallScreen.Over(call, CallOver.CallerLeft, 0.0)
        assertTrue(wordsOf(CallScreen.Ringing(call), listOf(room), null, last = emptyList()).isEmpty())
        assertTrue(wordsOf(CallScreen.Connecting(call), listOf(room), null, last = emptyList()).isEmpty())
        assertEquals(listOf(said), wordsOf(CallScreen.Talking(call, 0.0), listOf(room, said), room.id, last = emptyList()))
        assertEquals(listOf(said), wordsOf(over, listOf(room, said, after), room.id, last = listOf(said)))
        assertTrue(wordsOf(over.copy(how = CallOver.Declined), listOf(room), null, last = emptyList()).isEmpty())
    }
}
