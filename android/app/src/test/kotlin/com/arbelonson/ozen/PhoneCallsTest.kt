package com.arbelonson.ozen

import com.arbelonson.ozen.core.AlertVibration
import com.arbelonson.ozen.core.CallEndReason
import com.arbelonson.ozen.core.CallLineState
import com.arbelonson.ozen.core.CallPhase
import com.arbelonson.ozen.core.CallSource
import com.arbelonson.ozen.core.CallText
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
        var beginsAloud = false
        override fun playVoice(on: Boolean): Boolean { did += "voice $on"; return on && beginsAloud }
        override fun playAloud(on: Boolean) { did += "aloud $on" }
        override fun lineWanted() = wanted()
        var microphoneReaches = true
        override fun callerHears() = microphoneReaches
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
        talk("d"); host.phoneCallHere = true; line.hangUp(); assertEquals(CallOver.PhoneCall, how())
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
        assertFalse(calls.say("Hello", "a"))
        line.ring("Dana", id = "a")
        assertFalse(calls.say("Hello", "a"))
        calls.answer("a")
        assertTrue(calls.say("  Hello ", "a"))
        assertFalse(calls.say("   ", "a"))
        assertFalse(calls.say("x".repeat(501), "a"))
        assertEquals(listOf("Hello"), line.said)
        line.end(CallEndReason.CallerLeft)
        assertFalse(calls.say("Are you there", "a"))
    }

    @Test
    fun `a call that begins on the loudspeaker shows it, until something else than a choice ends that`() = calls { calls ->
        host.beginsAloud = true
        line.ring(name = "Dana", id = "a")
        calls.answer("a")
        assertTrue(calls.aloud.value)
        calls.noLongerAloud()
        assertFalse(calls.aloud.value)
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
    fun `a call has no words on the simple screen until captions are done with the call before it`() = calls { calls ->
        fun said(text: String, call: Int?) = CaptionLine(UUID.randomUUID(), text, isFinal = true, call = call)
        val lines = mutableListOf(said("in the room", null), said("an earlier call", 1))
        fun shown() = wordsOf(calls.screen.value, lines, calls.captioned, calls.callsBefore).map { it.text }
        val (dana, noa) = listOf(IncomingCall("a", "Dana"), IncomingCall("b", "Noa"))
        line.ring("Dana", id = "a"); calls.answer("a")
        assertEquals(emptyList(), shown())
        calls.captionsBegin(dana, callsBefore = 1)
        lines += said("Dana here", 2)
        assertEquals(listOf("Dana here"), shown())
        line.end(CallEndReason.CallerLeft)
        line.ring("Noa", id = "b"); calls.answer("b")
        assertEquals(emptyList(), shown(), "Dana's words stood under Noa's name")
        lines += said("and goodbye", 2)
        assertEquals(emptyList(), shown(), "Dana's last words came to Noa's screen")
        calls.captionsBegin(noa, callsBefore = 2)
        assertEquals(emptyList(), shown())
        lines += said("Noa here", 3)
        assertEquals(listOf("Noa here"), shown())
        line.end(CallEndReason.CallerLeft)
        lines += said("bye", 3)
        lines += said("in the room again", null)
        assertEquals(listOf("Noa here", "bye"), shown())
    }

    @Test
    fun `typed words go only to the call they were typed in`() = calls { calls ->
        line.ring("Dana", id = "a"); calls.answer("a")
        line.end(CallEndReason.CallerLeft)
        line.ring("Noa", id = "b"); calls.answer("b")
        assertFalse(calls.say("The door code is 4471", "a"))
        assertTrue(line.said.isEmpty() && line.cameTooLate.isEmpty())
        assertTrue(calls.say("Hello Noa", "b"))
        assertEquals(listOf("Hello Noa"), line.said)
    }

    @Test
    fun `History gets the times of each call, also when captions turn to it a moment late`() = calls { calls ->
        line.ring("Dana", id = "a"); calls.answer("a")
        val began = (calls.screen.value as CallScreen.Talking).since
        advanceTimeBy(60_000)
        line.end(CallEndReason.CallerLeft)
        val ended = (calls.screen.value as CallScreen.Over).at
        line.ring("Noa", id = "b"); calls.answer("b")
        assertEquals(began to ended, calls.began("a") to calls.ended("a"))
        assertEquals((calls.screen.value as CallScreen.Talking).since, calls.began("b"))
        assertNull(calls.ended("b"))
    }

    @Test
    fun `in an ordinary phone call the phone itself says what is typed`() = calls { calls ->
        line.ring(from = "050-1234567", source = CallSource.Line, id = "a")
        calls.answer("a")
        assertFalse(calls.typedGoesToCaller || calls.say("Hello", "a"))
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
    fun `the simple screen shows only the call's own words, its last ones too, and not the room's after it`() {
        val call = IncomingCall("a", "Dana")
        val (room, said, bye, after) = listOf(null, 1, 1, null).map { CaptionLine(UUID.randomUUID(), "$it", isFinal = true, call = it) }
        val over = CallScreen.Over(call, CallOver.CallerLeft, 0.0)
        fun words(screen: CallScreen, vararg lines: CaptionLine, captioned: String? = "a") = wordsOf(screen, lines.toList(), captioned, callsBefore = 0)
        assertTrue(words(CallScreen.Ringing(call), room).isEmpty())
        assertTrue(words(CallScreen.Connecting(call), room).isEmpty())
        assertEquals(listOf(said), words(CallScreen.Talking(call, 0.0), room, said))
        assertEquals(listOf(said, bye), words(over, room, said, bye), "a sentence still on its way when the caller hung up")
        assertEquals(listOf(said, bye), words(over, room, said, bye, after))
        assertTrue(words(over.copy(how = CallOver.Declined), room, said, captioned = "an earlier call").isEmpty())
    }

    @Test
    fun `the service is kept from Answer until captions are back from the call, and not for a ring alone`() = calls { calls ->
        line.connectsAtOnce = false
        line.ring("Dana", id = "a")
        line.end(CallEndReason.CallerLeft)
        assertFalse(calls.keepsService.value)
        line.ring("Dana", id = "b"); calls.answer("b")
        assertTrue(calls.keepsService.value)
        line.connect()
        advanceTimeBy(60_000)
        assertTrue(calls.keepsService.value)
        calls.hangUp("b")
        advanceTimeBy(PhoneCalls.WAY_BACK_MILLIS - 1)
        assertTrue(calls.keepsService.value)
        line.ring("Noa", id = "c"); calls.answer("c")
        advanceTimeBy(PhoneCalls.WAY_BACK_MILLIS * 2)
        assertTrue(calls.keepsService.value, "the last call's way back must not end the next call's service")
        calls.hangUp("c")
        advanceTimeBy(PhoneCalls.WAY_BACK_MILLIS + 1)
        assertFalse(calls.keepsService.value)
    }

    @Test
    fun `words written for one caller never go to the next`() = calls { calls ->
        line.ring("Dana", id = "a"); calls.answer("a"); calls.hangUp("a")
        line.ring("Noa", id = "b"); calls.answer("b")
        assertFalse(calls.say("For Dana", "a"))
        assertTrue(calls.say("For Noa", "b"))
        assertEquals(listOf("For Noa"), line.said)
    }

    @Test
    fun `that the caller hears is announced only once the microphone reaches them`() = calls { calls ->
        host.microphoneReaches = false
        line.ring("Dana", id = "a"); calls.answer("a")
        assertFalse("say ${CallText.callerHears}" in host.did)
        advanceTimeBy(1_000)
        host.microphoneReaches = true
        advanceTimeBy(PhoneCalls.MICROPHONE_CHECK_MILLIS + 1)
        assertEquals(1, host.did.count { it == "say ${CallText.callerHears}" })
        calls.hangUp("a")
        host.did.clear()
        host.microphoneReaches = false
        line.ring("Dana", id = "b"); calls.answer("b")
        advanceTimeBy(60_000)
        assertFalse("say ${CallText.callerHears}" in host.did)
        assertEquals(1, host.did.count { it == "say ${CallText.connected}" })
    }

    @Test
    fun `a call never rings while another one is on, also one from before Ozen opened`() = calls { calls ->
        host.phoneCallHere = true
        line.ring("Dana", id = "a")
        assertEquals(CallScreen.None, calls.screen.value)
        assertEquals(0, host.buzzes)
        host.phoneCallHere = false
        line.ring("Dana", id = "b")
        assertEquals("b", calls.screen.value.callId)
    }

    @Test
    fun `what the captions say about ringing still counts`() = runTest(UnconfinedTestDispatcher()) {
        line.mayRing = { it.id != "a" }
        val calls = PhoneCalls(line, backgroundScope, host)
        line.ring("Dana", id = "a")
        assertEquals(CallScreen.None, calls.screen.value)
        line.ring("Dana", id = "b")
        assertEquals("b", calls.screen.value.callId)
    }

    @Test
    fun `another call answered during a ring ends the ring, and nobody is told that they declined`() = calls { calls ->
        for (front in listOf(true, false)) {
            host.inFront = front
            host.phoneCallHere = false
            line.ring("Dana", id = "ring in front $front")
            advanceTimeBy(1_000)
            assertTrue(calls.screen.value is CallScreen.Ringing)
            host.phoneCallHere = true
            advanceTimeBy(PhoneCalls.RING_MILLIS)
            assertEquals(CallOver.PhoneCall, (calls.screen.value as CallScreen.Over).how)
            calls.putAway()
        }
        host.phoneCallHere = false
        line.ring("Dana", id = "c")
        host.phoneCallHere = true
        calls.decline("c")
        assertEquals(CallOver.Declined, (calls.screen.value as CallScreen.Over).how)
    }

    @Test
    fun `a microphone that reaches nobody is said after two seconds, and no longer once it does`() = calls { calls ->
        line.ring("Dana", id = "a"); calls.answer("a")
        advanceTimeBy(10_000)
        assertFalse(calls.callerUnheard.value)
        host.microphoneReaches = false
        advanceTimeBy(1_500)
        assertFalse(calls.callerUnheard.value, "a short gap is not worth a word")
        advanceTimeBy(1_500)
        assertTrue(calls.callerUnheard.value)
        host.microphoneReaches = true
        advanceTimeBy(1_000)
        assertFalse(calls.callerUnheard.value)
        host.microphoneReaches = false
        advanceTimeBy(5_000)
        line.end(CallEndReason.CallerLeft)
        assertFalse(calls.callerUnheard.value)
    }
}
