package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.math.sqrt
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
    fun revealingOneReaderPreservesEarlierSpeechAndTheOtherReadersChoice() {
        val second = SpeakerProfile(name = "Second", embedding = guest, hidden = true)
        val visible = profile.copy(hidden = false)
        gate.setSpeakerProfiles(listOf(visible, second), hiddenUntil = mapOf(visible.id to 48_000L))
        val after = UUID.randomUUID()
        for (offset in listOf(0L, 24_000L)) {
            gate.heard(line, reader, start = offset)
            gate.heard(reply, reader, start = 48_000L + offset)
            gate.heard(after, second.embedding, start = 96_000L + offset)
        }
        assertEquals(HiddenVoice.Line.HIDE, gate.decision(line, true, 4.0))
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(reply, true, 4.0))
        assertEquals(HiddenVoice.Line.HIDE, gate.decision(after, true, 4.0))
        gate.setSpeakerProfiles(listOf(visible))
        assertFalse(gate.enabled)
    }

    @Test
    fun unhidingWhileTheSecondWindowIsQueuedKeepsTheReaderPreviewPrivate() {
        editWithQueuedSecondWindow(delete = false, isReader = true)
    }

    @Test
    fun deletingWhileTheSecondWindowIsQueuedKeepsTheReaderPreviewPrivate() {
        editWithQueuedSecondWindow(delete = true, isReader = true)
    }

    @Test
    fun editingTheReaderWhileTheSecondWindowIsQueuedReleasesTheGuestPreview() {
        editWithQueuedSecondWindow(delete = false, isReader = false)
        editWithQueuedSecondWindow(delete = true, isReader = false)
    }

    private fun editWithQueuedSecondWindow(delete: Boolean, isReader: Boolean) {
        val visibility = CaptionPipelineVisibility()
        val shown = mutableListOf<TranscriptSegment>()
        fun release(now: Double) = visibility.release(now, false, { shown }) { shown.add(it) }
        val first = AudioSpan(0, 24_000)
        val partial = TranscriptSegment(line, "Come", false, startTimestamp = 0.0, lastUpdateTimestamp = 1.5)
        visibility.setSpeakerProfiles(listOf(profile))
        visibility.received(first.end)
        visibility.offer(partial, first, first.end, 1.5)
        visibility.beginWindow(line, first)
        assertTrue(visibility.endWindow(line, first, if (isReader) reader else guest, first.end, 1.5))
        release(1.5)

        // The preview has reached 48,000 samples. The voice worker has only read the first 24,000.
        val preview = partial.copy(text = "Come in", lastUpdateTimestamp = 3.0)
        visibility.offer(preview, AudioSpan(0, 48_000), 48_000, 3.0)
        release(3.0)
        assertTrue(shown.isEmpty())
        assertEquals(setOf(line), visibility.pendingLineIDs())

        visibility.setSpeakerProfiles(if (delete) emptyList() else listOf(profile.copy(hidden = false)))
        release(3.0)
        assertEquals(if (isReader) emptyList() else listOf(preview), shown)
        assertEquals(isReader, visibility.withheld(line))
        assertFalse(visibility.pending)
    }

    @Test
    fun disablingTheLastHiddenSpeakerRetiresATimedReaderMatchPrivately() {
        val visibility = CaptionPipelineVisibility()
        val shown = mutableListOf<TranscriptSegment>()
        val partial = TranscriptSegment(line, "Tomorrow", false, startTimestamp = 0.0, lastUpdateTimestamp = 0.0)
        visibility.setSpeakerProfiles(listOf(profile))
        visibility.offer(partial, AudioSpan(0L, 48_000L), 0L, 0.0)
        for (end in listOf(24_000L, 48_000L)) {
            val span = AudioSpan(end - 24_000, end)
            visibility.received(end)
            visibility.beginWindow(line, span)
            assertTrue(visibility.endWindow(line, span, reader, end, end / 16_000.0))
        }
        visibility.release(4.0, false, { shown }) { shown.add(it) }
        assertTrue(visibility.pending)
        assertFalse(visibility.withheld(line))
        visibility.setSpeakerProfiles(listOf(profile.copy(hidden = false)))
        visibility.release(4.5, false, { shown }) { shown.add(it) }
        assertFalse(visibility.enabled)
        assertTrue(visibility.withheld(line))
        assertFalse(visibility.pending)
        assertTrue(shown.isEmpty())
    }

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
    fun aMarginalWindowCannotExposeAReaderWhileTheDecidingWindowIsStillRunning() {
        for (finishFirst in listOf(true, false)) for (guest in listOf(true, false)) {
            val visibility = CaptionPipelineVisibility()
            visibility.setSpeakerProfiles(listOf(savedReader))
            val shown = mutableListOf<TranscriptSegment>()
            val partial = TranscriptSegment(line, "Tomorrow", false, startTimestamp = 0.0, lastUpdateTimestamp = 0.0)
            fun release(now: Double) = visibility.release(now, false, { shown }) { shown.add(it) }
            fun begin(end: Long): AudioSpan {
                val span = AudioSpan(end - 24_000, end)
                visibility.received(end)
                visibility.beginWindow(line, span)
                return span
            }
            visibility.offer(partial, AudioSpan(0, 24_000), 24_000, 0.0)
            assertTrue(visibility.endWindow(line, begin(24_000), first, 24_000, 0.1))
            visibility.offer(partial, AudioSpan(0, 48_000), 48_000, 1.5)
            val middle = if (guest) visitor else dip
            assertTrue(visibility.endWindow(line, begin(48_000), middle, 48_000, 1.6))
            val pending = begin(72_000)
            val final = partial.copy(isCommitted = true, lastUpdateTimestamp = 3.5)
            visibility.offer(final, AudioSpan(0, 72_000), 72_000, 3.5)
            release(4.0)
            assertEquals(8.0, visibility.deadline)
            assertTrue(shown.isEmpty())
            val finished = if (finishFirst) 7.99 else 8.01
            if (!finishFirst) release(8.0)
            assertTrue(visibility.endWindow(line, pending, second, 72_000, finished))
            release(finished)
            assertEquals(if (guest) listOf(final) else emptyList(), shown, "guest=$guest finishFirst=$finishFirst")
            assertEquals(!guest, visibility.withheld(line))
            assertFalse(visibility.pending)
        }
    }

    @Test
    fun aGuestRepeatingTheEarlierLineKeepsTheWindowTrimmedFromALateReaderFinal() {
        lateWindowAfterPreview(finalEnd = 48_000, voice = visitor, expectGuest = true)
    }

    @Test
    fun theNextReaderKeepsBothVotesForDifferentWordsAfterATrim() {
        lateWindowAfterPreview(finalEnd = 48_000, voice = first, nextVoice = second)
    }

    @Test
    fun aChangeToAGuestAfterTheTrimStillShowsTheReply() {
        lateWindowAfterPreview(finalEnd = 48_000, voice = first, nextVoice = visitor, expectGuest = true)
    }

    @Test
    fun anOverlappingOrUntimedFinalNeverLendsItsLateMeasurementToAnEcho() {
        lateWindowAfterPreview(finalEnd = 60_000, voice = visitor)
        lateWindowAfterPreview(finalEnd = null, voice = visitor)
    }

    private fun lateWindowAfterPreview(
        finalEnd: Long?, voice: FloatArray, nextVoice: FloatArray? = null, expectGuest: Boolean = false,
    ) {
        val visibility = CaptionPipelineVisibility()
        visibility.setSpeakerProfiles(listOf(savedReader))
        val partial = TranscriptSegment(line, "Meet me at the station", false, startTimestamp = 0.0, lastUpdateTimestamp = 0.0)
        val earlier = partial.copy(id = UUID.randomUUID(), isCommitted = true)
        val shown = mutableListOf<TranscriptSegment>()
        fun release(now: Double) = visibility.release(now, false, { listOf(earlier) + shown }) { shown.add(it) }
        fun begin(id: UUID?, end: Long): AudioSpan {
            val span = AudioSpan(end - 24_000, end)
            visibility.received(end)
            visibility.beginWindow(id, span)
            return span
        }
        visibility.offer(partial, AudioSpan(0, 24_000), 24_000, 0.0)
        assertTrue(visibility.endWindow(line, begin(line, 24_000), first, 24_000, 0.1))
        visibility.offer(partial, AudioSpan(0, 48_000), 48_000, 1.5)
        assertTrue(visibility.endWindow(line, begin(line, 48_000), dip, 48_000, 1.6))
        // The preview includes exactly half of the window still being measured.
        visibility.offer(partial, AudioSpan(0, 60_000), 60_000, 2.5)
        val pending = begin(line, 72_000)
        val final = partial.copy(isCommitted = true, lastUpdateTimestamp = 3.5)
        visibility.offer(final, finalEnd?.let { AudioSpan(0, it) }, 72_000, 3.5)
        release(4.0)
        assertEquals(8.0, visibility.deadline)
        assertTrue(shown.isEmpty())
        release(8.0)
        assertTrue(visibility.withheld(line))
        assertFalse(visibility.pending)
        assertTrue(shown.isEmpty())
        assertTrue(visibility.endWindow(line, pending, voice, 72_000, 8.01))
        val end = if (nextVoice == null) 72_000L else 96_000L
        if (nextVoice != null) assertTrue(visibility.endWindow(null, begin(null, end), nextVoice, end, 9.5))
        val text = if (nextVoice == null) earlier.text else "Please use the other entrance"
        val next = final.copy(id = reply, text = text, startTimestamp = 9.6, lastUpdateTimestamp = 9.6)
        visibility.offer(next, AudioSpan(48_000, end), end, 9.6)
        release(9.6)
        assertFalse(visibility.pending)
        assertEquals(!expectGuest, visibility.withheld(reply))
        assertEquals(if (expectGuest) listOf(next) else emptyList(), shown)
    }

    @Test
    fun twoClearWindowsConfirmAMarginalSyllableAndAWeakerEnding() {
        gate.setSpeakerProfiles(listOf(savedReader))
        hear(line, first, dip)
        assertEquals(HiddenVoice.Line.UNSURE, gate.decision(line, false, 4.0))
        hear(line, second, ending)
        assertEquals(HiddenVoice.Line.UNSURE, gate.decision(line, false, 6.0))
        hear(reply, first, dip, second)
        assertEquals(HiddenVoice.Line.HIDE, gate.decision(line, true, 6.0))
        assertEquals(HiddenVoice.Line.HIDE, gate.decision(reply, true, 4.5))
    }

    @Test
    fun aShortDifferentVoiceIsNotOverruledByTwoClearReaderWindows() {
        gate.setSpeakerProfiles(listOf(savedReader))
        hear(line, first, voice(0.25f, 0.45f, 3))
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(line, false, 4.0))
        hear(line, second)
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(line, true, 4.5))
    }

    @Test
    fun aGuestBetweenReaderWindowsOrAChangeAtTheEdgeStillShows() {
        gate.setSpeakerProfiles(listOf(savedReader))
        hear(line, first, visitor, second)
        hear(reply, first, second, dip)
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(line, true, 4.5))
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(reply, true, 4.5))
    }

    @Test
    fun aWeakWindowMustFitTheClearWindowsAndTheWholeTurnMustMatch() {
        gate.setSpeakerProfiles(listOf(savedReader))
        // The first turn scores 0.711 overall but its dip disagrees with both clear windows.
        // The second has a consistent ending but scores only 0.647 overall.
        hear(line, first, voice(0.345f, 0f, 3), second, ending)
        hear(reply, first, dip, second, voice(0.386f, 0.64f, 4))
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(line, true, 6.0))
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(reply, true, 6.0))
    }

    @Test
    fun savedAndUnnamedCompetitorsKeepTheLineVisible() {
        val visible = SpeakerProfile(name = "Visitor", embedding = voice(0f, 0f, 3))
        gate.setSpeakerProfiles(listOf(savedReader, visible))
        hear(line, first, dip, second, ending)
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(line, true, 6.0))

        gate.setSpeakerProfiles(listOf(savedReader))
        gate.heard(line, first, unnamed = 0.35f)
        hear(line, dip, second, ending)
        gate.heard(reply, first)
        gate.heard(reply, dip, unnamed = 0.20f)
        hear(reply, second, ending)
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(line, true, 6.0))
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(reply, true, 6.0))
    }

    @Test
    fun matchesToDifferentHiddenPrintsCannotOverrideAGuestWindow() {
        val other = SpeakerProfile(name = "Other", embedding = voice(0f, 0f, 5), hidden = true)
        gate.setSpeakerProfiles(listOf(savedReader, other))
        val firstReader = voice(0.85f, 0.45f, 2)
        val otherReader = voice(0.49f, 0.50f, 5)
        hear(line, firstReader, dip, otherReader)
        hear(reply, firstReader, otherReader)
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(line, true, 4.5))
        assertEquals(HiddenVoice.Line.HIDE, gate.decision(reply, true, 3.0))
    }

    @Test
    fun aProfileChangeBreaksTheSequenceUsedToCheckAMarginalWindow() {
        gate.setSpeakerProfiles(listOf(savedReader))
        gate.heard(line, first)
        gate.setSpeakerProfiles(listOf(savedReader, SpeakerProfile(name = "Visitor", embedding = visitor)))
        hear(line, dip, second, ending)
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(line, true, 6.0))
    }

    @Test
    fun neitherHalfOfASplitUsesTheEarlierWholeTurn() {
        gate.setSpeakerProfiles(listOf(savedReader))
        hear(line, first, dip, second, ending)
        hear(reply, first, dip, second)
        gate.split(line, reply, 1)
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(line, true, 4.5))
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(reply, true, 6.0))
    }

    // Unit vectors with a known cosine to the saved reader and a shared second component.
    private fun voice(score: Float, shared: Float, axis: Int) = FloatArray(512).apply {
        this[0] = score
        this[1] = shared
        this[axis] = sqrt(1f - score * score - shared * shared)
    }

    private val savedReader = profile.copy(embedding = reader.copyOf(512))
    private val first = voice(0.68f, 0.50f, 2)
    private val dip = voice(0.345f, 0.45f, 3)
    private val second = voice(0.68f, 0.50f, 5)
    private val ending = voice(0.386f, 0.48f, 4)
    private val visitor = voice(0f, 0f, 6)

    private fun hear(id: UUID, vararg voices: FloatArray) {
        for (voice in voices) gate.heard(id, voice)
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
    fun anEditMustPreserveEveryMatchBeforeAGuestCanTakeOver() {
        val other = SpeakerProfile(name = "Other", embedding = guest, hidden = true)
        gate.setSpeakerProfiles(listOf(profile, other))
        hear(line, reader, reader)
        hear(reply, reader, guest)
        gate.setSpeakerProfiles(listOf(profile, other.copy(hidden = false)))
        assertEquals(HiddenVoice.Line.HIDE, gate.decision(line, false, 0.0))
        assertEquals(HiddenVoice.Line.WAIT, gate.decision(reply, false, 0.0))
        gate.heard(line, guest)
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(line, true, 4.5))
    }

    @Test
    fun anUnrelatedEditPreservesBothHalvesOfAClearSplit() {
        val other = SpeakerProfile(name = "Other", embedding = guest, hidden = true)
        gate.setSpeakerProfiles(listOf(profile, other))
        hear(line, reader, reader)
        gate.split(line, reply, 1)
        gate.setSpeakerProfiles(listOf(profile, other.copy(hidden = false)))
        for (id in listOf(line, reply)) {
            gate.heard(id, reader)
            assertEquals(HiddenVoice.Line.HIDE, gate.decision(id, true, 3.0))
        }
    }

    @Test
    fun aSplitKeepsOnlyTheMatchingVoiceAfterAnEdit() {
        val other = SpeakerProfile(name = "Other", embedding = floatArrayOf(-1f, 0f), hidden = true)
        gate.setSpeakerProfiles(listOf(profile, other))
        hear(line, guest, reader)
        gate.split(line, reply, 1)
        gate.setSpeakerProfiles(listOf(profile, other.copy(hidden = false)))
        gate.heard(line, reader)
        gate.heard(reply, reader)
        assertEquals(HiddenVoice.Line.UNSURE, gate.decision(line, true, 3.0))
        assertEquals(HiddenVoice.Line.HIDE, gate.decision(reply, true, 3.0))
        gate.heard(reply, guest)
        assertEquals(HiddenVoice.Line.SHOW, gate.decision(reply, true, 4.5))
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
