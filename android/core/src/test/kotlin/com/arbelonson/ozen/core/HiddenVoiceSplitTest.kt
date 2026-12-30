package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals

class HiddenVoiceSplitTest {
    private val reader = floatArrayOf(1f, 0f)
    private val guest = floatArrayOf(0f, 1f)
    private val gate = HiddenVoiceGate().apply {
        setSpeakerProfiles(listOf(SpeakerProfile(name = "Reader", embedding = reader, hidden = true)))
    }
    private val line = UUID.randomUUID()
    private val reply = UUID.randomUUID()

    @Test
    fun guestEvidenceMovesWithTheReplyAndDoesNotExposeTheReader() {
        repeat(2) { gate.heard(line, reader) }
        gate.heard(line, guest)
        gate.split(line, reply, 1)
        assertEquals(HiddenVoice.Line.HIDE, gate.decision(line, true, 0.0))
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(reply, true, 0.0))
    }

    @Test
    fun splittingOffTheReaderStopsTheGuestsScoreFromFollowing() {
        gate.heard(line, guest)
        repeat(2) { gate.heard(line, reader) }
        gate.split(line, reply, 2)
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(line, true, 0.0))
        assertEquals(HiddenVoice.Line.HIDE, gate.decision(reply, true, 0.0))
    }

    @Test
    fun anUncertainWindowRemainsUncertainWhenMoreReaderWindowsArrive() {
        repeat(2) { gate.heard(line, reader) }
        gate.heard(line, floatArrayOf(0.4f, 0.9165f))
        repeat(2) { gate.heard(line, reader) }
        assertEquals(HiddenVoice.Line.WAIT, gate.decision(line, false, 2.0))
        assertEquals(HiddenVoice.Line.UNSURE, gate.decision(line, false, HiddenVoice.LONGEST_WAIT))
    }

    @Test
    fun aMixedNameStaysVisibleEvenWhenItsVisiblePrintHasADifferentLength() {
        gate.setSpeakerProfiles(
            listOf(
                SpeakerProfile(name = "Reader", embedding = reader, hidden = true),
                SpeakerProfile(name = "Guest", embedding = guest, hidden = true),
                SpeakerProfile(name = "Guest", embedding = floatArrayOf(1f)),
            ),
        )
        repeat(2) { gate.heard(line, guest) }
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(line, true, 0.0))
        gate.heard(reply, floatArrayOf(1f))
        assertEquals(HiddenVoice.Line.UNSURE, gate.decision(reply, true, 0.0))
    }
}
