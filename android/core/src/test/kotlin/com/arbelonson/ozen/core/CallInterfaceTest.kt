package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking

class CallInterfaceTest {
    @Test
    fun `answering is the only way into a call and opens the microphone only once connected`() {
        val line = FakeCallLine()
        line.connectsAtOnce = false
        val phases = mutableListOf<CallPhase>()
        line.onPhaseChange = phases::add
        line.ring("Dana", id = "1")
        line.connect()
        val dana = IncomingCall("1", "Dana")
        assertEquals(CallPhase.Ringing(dana), line.phase.value)
        line.answer()
        assertEquals(CallPhase.Connecting(dana), line.phase.value)
        assertFalse(line.sendsMicrophone)
        assertNull(line.sound)
        line.connect(at = 100.0)
        assertTrue(line.sendsMicrophone)
        val sound = line.sound!!
        sound.sendRoom(floatArrayOf(0.5f))
        line.setMuted(true)
        sound.sendRoom(floatArrayOf(0.25f))
        line.setMuted(false)
        line.hangUp()
        sound.sendRoom(floatArrayOf(0.125f))
        assertEquals(listOf(0.5f), line.toCaller)
        assertEquals(
            listOf(CallPhase.Ringing(dana), CallPhase.Connecting(dana), CallPhase.Connected(dana, 100.0), CallPhase.Ended(dana, CallEndReason.HungUp)),
            phases,
        )
        line.clearEnded()
        assertEquals(CallPhase.Idle, line.phase.value)
    }

    @Test
    fun `a line can be ready with no link to hand out`() {
        val line = FakeCallLine()
        assertEquals(FakeCallLine.EXAMPLE_LINK, line.link.value)
        line.makeNewLink()
        assertTrue(line.link.value != null && line.link.value != FakeCallLine.EXAMPLE_LINK)
        line.change(to = CallLineState.Ready, needsAwayAddress = true)
        assertEquals(CallLineState.Ready, line.state.value)
        assertNull(line.link.value)
        assertTrue(line.needsAwayAddress.value)
    }

    @Test
    fun `nothing rings when it may not`() {
        val line = FakeCallLine()
        line.mayRing = { it.source == CallSource.Line }
        line.ring("Dana")
        assertEquals(CallPhase.Idle, line.phase.value)
        line.ring(from = "+972501234567", source = CallSource.Line, id = "2")
        assertEquals(CallPhase.Ringing(IncomingCall("2", source = CallSource.Line, from = "+972501234567")), line.phase.value)
    }

    @Test
    fun `a call a push announced rings at once and only once`() {
        val line = FakeCallLine(CallLineState.Off)
        val call = IncomingCall("7", source = CallSource.Line, from = "0501234567")
        line.open(call)
        assertEquals(CallLineState.Ready, line.state.value)
        assertEquals(CallPhase.Ringing(call), line.phase.value)
        line.decline()
        line.open(call)
        assertEquals(CallPhase.Ended(call, CallEndReason.Declined), line.phase.value)
        line.registerDevice("abc", sandbox = true)
        assertEquals("abc" to true, line.device)
    }

    @Test
    fun `what the caller says before anyone listens is kept`() = runBlocking {
        val sound = CallSound()
        sound.hear(floatArrayOf(0.1f))
        val first = sound.listen()
        sound.hear(floatArrayOf(0.2f))
        val second = sound.listen()
        sound.hear(floatArrayOf(0.3f))
        sound.stopListening()
        sound.hear(floatArrayOf(0.35f))
        val third = sound.listen()
        sound.finish()
        sound.hear(floatArrayOf(0.4f))
        assertEquals(listOf(0.1f, 0.2f), first.toList().flatMap { it.toList() })
        assertEquals(listOf(0.3f), second.toList().flatMap { it.toList() })
        assertEquals(listOf(0.35f), third.toList().flatMap { it.toList() })
    }

    @Test
    fun `calls are off in settings until turned on and are saved`() {
        assertEquals(CallSettings(takesCalls = false, nameShownToCallers = "", showsCallerWhatWasHeard = true, usesSimpleScreen = false, callerVoice = CallerVoice.Ear), AppSettings.default.calls)
        val settings = AppSettings.default
        settings.calls = CallSettings(takesCalls = true, nameShownToCallers = "Noa", showsCallerWhatWasHeard = false, usesSimpleScreen = true, callerVoice = CallerVoice.Off)
        assertEquals(settings.calls, AppSettings.fromJson(settings.toJson()).calls)
        assertTrue(""""usesSimpleScreen":true,"callerVoice":"off"""" in settings.toJson())
        assertEquals(CallerVoice.Aloud, AppSettings.fromJson("""{"calls":{"callerVoice":"aloud"}}""").calls.callerVoice)
        assertEquals(settings, settings.copy())
        val damaged = AppSettings.fromJson("""{"calls":{"takesCalls":"yes","usesSimpleScreen":7,"callerVoice":"louder","nameShownToCallers":"Noa"}}""")
        assertEquals(CallSettings(nameShownToCallers = "Noa"), damaged.calls)
    }
}
