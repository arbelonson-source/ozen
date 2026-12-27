package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class HiddenVoiceGateTest {
    private val reader = floatArrayOf(1f, 0f)
    private val guest = floatArrayOf(0f, 1f)
    private val profile = SpeakerProfile(name = "Reader", embedding = reader.copyOf(), hidden = true)
    private val gate = HiddenVoiceGate()
    private val line = UUID.randomUUID()
    private val reply = UUID.randomUUID()

    @Test
    fun disabledAndJoinedVisiblePeopleNeverDelayWords() {
        assertFalse(gate.enabled)
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(line, false, 0.0))
        gate.setSpeakerProfiles(listOf(profile, SpeakerProfile(name = profile.name, embedding = guest)))
        assertFalse(gate.enabled)
        repeat(2) { gate.heard(line, reader) }
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(line, true, 0.0))
        gate.setSpeakerProfiles(listOf(profile))
        assertTrue(gate.enabled)
        assertEquals(HiddenVoice.Line.WAIT, gate.decision(line, false, 0.0))
    }

    @Test
    fun windowsBelongToOneLineAndAGuestOverridesEarlierMatches() {
        gate.setSpeakerProfiles(listOf(profile))
        gate.heard(line, reader)
        gate.heard(reply, guest)
        assertTrue(gate.hasReaderEvidence(line))
        assertFalse(gate.hasReaderEvidence(reply))
        assertEquals(HiddenVoice.Line.WAIT, gate.decision(line, false, 1.0))
        assertEquals(HiddenVoice.Line.UNSURE, gate.decision(line, true, 1.0))
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(reply, true, 1.0))
        gate.heard(line, reader)
        assertEquals(HiddenVoice.Line.HIDE, gate.decision(line, true, 1.0))
        gate.heard(line, guest)
        repeat(3) { gate.heard(line, reader) }
        assertFalse(gate.hasReaderEvidence(line))
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(line, true, 1.0))
    }

    @Test
    fun anUnnamedCompetitorCanMakeAWindowUncertainOrIdentifyAGuest() {
        gate.setSpeakerProfiles(listOf(profile))
        assertTrue(gate.isGuest(guest))
        assertFalse(gate.isGuest(reader))
        assertFalse(gate.isGuest(floatArrayOf(0.4f, 0.9165f)))
        assertFalse(gate.isGuest(FloatArray(2)))
        val close = floatArrayOf(0.75f, 0.66f)
        gate.heard(line, close, unnamed = cosineSimilarity(close, guest))
        assertFalse(gate.hasReaderEvidence(line))
        gate.heard(line, reader)
        assertTrue(gate.hasReaderEvidence(line))
        assertEquals(HiddenVoice.Line.UNSURE, gate.decision(line, true, 1.0))
        val closerToGuest = floatArrayOf(0.6f, 0.8f)
        gate.heard(line, closerToGuest, unnamed = cosineSimilarity(closerToGuest, guest))
        assertFalse(gate.hasReaderEvidence(line))
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(line, true, 1.0))
    }

    @Test
    fun aModelCanRequireAStrongerMatchButCannotLowerTheSharedMinimum() {
        val possible = floatArrayOf(0.6f, 0.8f)
        gate.setSpeakerProfiles(listOf(profile), threshold = 0.3f)
        gate.heard(line, floatArrayOf(0.4f, 0.9165f))
        assertFalse(gate.hasReaderEvidence(line))
        gate.heard(line, possible)
        assertTrue(gate.hasReaderEvidence(line))
        gate.setSpeakerProfiles(listOf(profile), threshold = 0.75f)
        repeat(2) { gate.heard(line, possible) }
        assertFalse(gate.hasReaderEvidence(line))
        assertEquals(HiddenVoice.Line.UNSURE, gate.decision(line, true, 1.0))
    }

    @Test
    fun invalidAudioCannotBeMistakenForAnotherSpeaker() {
        gate.setSpeakerProfiles(listOf(profile))
        for (invalid in listOf(floatArrayOf(), FloatArray(2), floatArrayOf(1f), floatArrayOf(Float.NaN, 0f), floatArrayOf(Float.MAX_VALUE, 0f))) {
            gate.heard(line, invalid)
        }
        assertEquals(HiddenVoice.Line.UNSURE, gate.decision(line, true, 1.0))
        repeat(2) { gate.heard(line, reader) }
        assertEquals(HiddenVoice.Line.HIDE, gate.decision(line, true, 1.0))
    }

    @Test
    fun filteringRequiresAUsableHiddenPersonForTheCurrentVoiceModel() {
        val old = profile.copy(name = "Old", id = UUID.randomUUID(), embedding = floatArrayOf(1f))
        val visible = SpeakerProfile(name = "Guest", embedding = guest)
        val merged = profile.copy(name = visible.name)
        val profiles = listOf(old, merged, visible, profile.copy(id = UUID.randomUUID(), embedding = FloatArray(2)))
        gate.setSpeakerProfiles(profiles, size = 1)
        assertTrue(gate.enabled)
        gate.setSpeakerProfiles(profiles, size = 2)
        assertFalse(gate.enabled)
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(line, false, 0.0))
        gate.setSpeakerProfiles(profiles, size = 1)
        assertTrue(gate.enabled)
    }

    @Test
    fun forgettingOneLineAndResettingTheSessionLeaveProfilesInPlace() {
        gate.setSpeakerProfiles(listOf(profile))
        gate.heard(line, guest)
        gate.heard(reply, guest)
        gate.forget(line)
        assertEquals(HiddenVoice.Line.WAIT, gate.decision(line, false, 0.0))
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(reply, true, 1.0))
        gate.clear()
        assertEquals(HiddenVoice.Line.WAIT, gate.decision(reply, false, 0.0))
    }

    @Test
    fun renamingTheReaderBetweenWindowsNeverPublishesTheirFinal() {
        val visibility = CaptionPipelineVisibility()
        val published = mutableListOf<TranscriptSegment>()
        val partial = TranscriptSegment(line, "Come", false, startTimestamp = 0.0, lastUpdateTimestamp = 0.0)
        visibility.setSpeakerProfiles(listOf(profile), size = reader.size)
        visibility.offer(partial, null, 0, 0.0)
        for (end in listOf(24_000L, 48_000L)) {
            val speech = AudioSpan(end - 24_000, end)
            visibility.received(end)
            visibility.beginWindow(line, speech)
            assertTrue(visibility.endWindow(line, speech, reader, end, end / 16_000.0))
            if (end == 24_000L) {
                visibility.setSpeakerProfiles(listOf(profile.copy(name = "Dana")), size = reader.size)
                visibility.release(1.5, false, { published }) { published.add(it) }
            }
        }
        visibility.offer(partial.copy(text = "Come in", isCommitted = true, lastUpdateTimestamp = 3.0), null, 48_000, 3.0)
        visibility.release(3.0, false, { published }) { published.add(it) }
        assertTrue(published.isEmpty())
        assertTrue(visibility.withheld(line))
    }

    @Test
    fun changingAnotherSpeakerWhileAShortReadbackIsParkedKeepsTheLateFinalHidden() {
        val visibility = CaptionPipelineVisibility()
        val other = SpeakerProfile(name = "Other", embedding = floatArrayOf(-1f, 0f), hidden = true)
        val original = TranscriptSegment(reply, "Yes!", true, startTimestamp = 0.0, lastUpdateTimestamp = 0.0)
        val partial = TranscriptSegment(line, "Ye", false, startTimestamp = 1.0, lastUpdateTimestamp = 1.0)
        val shown = mutableListOf(original)
        fun release(now: Double) = visibility.release(now, false, { shown }) { shown.add(it) }
        visibility.setSpeakerProfiles(listOf(profile, other))
        visibility.offer(partial, null, 0, 1.0)
        for ((index, voice) in listOf(reader, floatArrayOf(0.4f, 0.9165f)).withIndex()) {
            val speech = AudioSpan(index * 24_000L, (index + 1) * 24_000L)
            visibility.received(speech.end)
            visibility.beginWindow(line, speech)
            assertTrue(visibility.endWindow(line, speech, voice, speech.end, 1.0 + speech.end / 16_000.0))
        }
        visibility.offer(partial.copy(isCommitted = true, isProvisionalCommit = true), null, 48_000, 7.0)
        release(7.0)
        assertTrue(visibility.pending && visibility.deadline == null)
        visibility.setSpeakerProfiles(listOf(profile, other.copy(hidden = false)))
        release(8.0)
        assertEquals(listOf(original), shown)
        visibility.offer(original.copy(id = line, startTimestamp = 1.0, lastUpdateTimestamp = 9.0), null, 48_000, 9.0)
        release(9.0)
        assertEquals(listOf(original), shown)
        assertTrue(visibility.withheld(line))
    }

    @Test
    fun changingAnotherPersonBetweenTwoMatchesDoesNotExposeTheReader() {
        val other = SpeakerProfile(name = "Other", embedding = guest, hidden = true)
        gate.setSpeakerProfiles(listOf(profile, other))
        gate.heard(line, reader)
        gate.setSpeakerProfiles(listOf(profile, other.copy(hidden = false)))
        gate.heard(line, reader)
        assertEquals(HiddenVoice.Line.HIDE, gate.decision(line, true, 3.0))
    }

    @Test
    fun aMergeThatShowsTheReaderClearsEarlierMatchesEvenWithAnotherReaderHidden() {
        val shown = SpeakerProfile(name = "Guest", embedding = guest)
        val another = SpeakerProfile(name = "Other", embedding = floatArrayOf(-1f, 0f), hidden = true)
        gate.setSpeakerProfiles(listOf(profile, shown, another))
        repeat(2) { gate.heard(line, reader) }
        assertEquals(HiddenVoice.Line.HIDE, gate.decision(line, false, 0.0))
        gate.setSpeakerProfiles(listOf(profile.copy(name = shown.name), shown, another))
        assertEquals(HiddenVoice.Line.WAIT, gate.decision(line, false, 0.0))
    }

    @Test
    fun reapplyingTheSameProfilesKeepsEvidenceButEditingAnExistingPrintClearsIt() {
        gate.setSpeakerProfiles(listOf(profile))
        gate.heard(line, reader)
        gate.setSpeakerProfiles(listOf(profile.copy()))
        profile.embedding = guest
        gate.heard(line, reader)
        assertEquals(HiddenVoice.Line.HIDE, gate.decision(line, true, 1.0))
        gate.setSpeakerProfiles(listOf(profile))
        assertEquals(HiddenVoice.Line.WAIT, gate.decision(line, false, 0.0))
        profile.hidden = false
        gate.setSpeakerProfiles(listOf(profile))
        assertFalse(gate.enabled)
    }
}
