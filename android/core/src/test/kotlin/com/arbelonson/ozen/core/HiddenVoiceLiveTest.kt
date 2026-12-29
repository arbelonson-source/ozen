package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.math.sqrt
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

class HiddenVoiceLiveTest {
    private val reader = SpeakerProfile(name = "Dana", embedding = floatArrayOf(1f, 0f, 0f))
    private val hidden = reader.copy(hidden = true)

    private class Live(private val scope: TestScope, embedder: SpeakerEmbedding = FakeEmbedder()) {
        private val engine = FakeEngine()
        private val audio = FakeAudioCapturer()
        val pipeline = scope.captionPipeline(
            audio, { engine }, embedder = embedder, audioWatchdog = AudioStallWatchdog.disabled,
        )
        val shown = mutableListOf<TranscriptSegment>()
        val alerts = mutableListOf<TranscriptSegment>()
        private var id = UUID.randomUUID()
        private var sent = 0
        private var windows = 0

        suspend fun start(profile: SpeakerProfile) {
            val settings = AppSettings.default
            settings.speakerProfiles = listOf(profile)
            settings.keywordAlerts = listOf(KeywordAlert(phrase = "Avi"))
            pipeline.onCaptionsChanged = { shown.addAll(pipeline.segments) }
            pipeline.onKeywordHits = { _, segment -> alerts.add(segment) }
            pipeline.enroll(profile)
            pipeline.start(settings)
        }

        fun words(text: String, final: Boolean = false, utteranceID: UUID = id, end: Int? = null, start: Int = 0) {
            engine.emit(TranscriptToken(utteranceID, text, final, scope.virtualNow(),
                speechStartSample = end?.let { start }, speechEndSample = end))
            scope.testScheduler.runCurrent()
            assertEquals(++sent, pipeline.stats.tokensReceived)
            if (final && utteranceID == id) id = UUID.randomUUID()
        }

        fun window(sample: Float) {
            audio.push(FloatArray(24_000) { sample })
            scope.testScheduler.runCurrent()
            assertEquals(++windows, pipeline.stats.speechChunks)
        }

        fun waitMillis(millis: Long) {
            scope.testScheduler.advanceTimeBy(millis)
            scope.testScheduler.runCurrent()
        }

        fun guestThenStalePartial(partial: String): TranscriptSegment {
            words("Avi is coming tomorrow at 10:30", final = true)
            waitMillis(4_000)
            val guest = pipeline.segments.single()
            assertTrue(guest.isSettled)
            words(partial)
            waitMillis(6_000)
            pipeline.commitStaleSegments()
            return guest
        }

        fun assertNothingPublished() {
            assertTrue(shown.isEmpty(), "Visible during a caption callback: $shown")
            assertTrue(alerts.isEmpty(), "Visible during a keyword callback: $alerts")
            assertTrue(pipeline.segments.isEmpty())
            assertTrue(pipeline.keywordHits.isEmpty())
            assertTrue(pipeline.keywordHitSegmentIDs.isEmpty())
            assertEquals(0, pipeline.committedLineCount)
        }
    }

    @Test
    fun `a hidden reader never appears even during a partial or a keyword callback`() = runTest {
        val live = Live(this)
        live.start(hidden)
        live.words("Avi is")
        live.assertNothingPublished()
        live.window(0.5f)
        live.words("Avi is coming")
        live.assertNothingPublished()
        live.window(0.5f)
        live.words("Avi is coming tomorrow", final = true)
        live.waitMillis(5_000)
        live.assertNothingPublished()
    }

    private fun voice(score: Float, shared: Float, axis: Int) = FloatArray(512).apply {
        this[0] = score
        this[1] = shared
        this[axis] = sqrt(1f - score * score - shared * shared)
    }

    private fun marginalTurn(vararg following: FloatArray, test: (Live) -> Unit) = runTest {
        val voices = listOf(voice(0.676f, 0.50f, 2), voice(0.345f, 0.45f, 3), *following).iterator()
        val live = Live(this, object : SpeakerEmbedding {
            override val embeddingLength = 512
            override fun embed(samples: FloatArray, sampleRate: Double) = voices.next()
        })
        live.start(hidden.copy(embedding = reader.embedding.copyOf(512)))
        test(live)
        assertTrue(!voices.hasNext())
    }

    @Test
    fun `a stale prefix waits for the last voice window in a delayed final`() {
        for (guest in listOf(false, true)) for (lateWindow in listOf(false, true)) {
            val last = if (guest) voice(0.25f, 0.45f, 6) else voice(0.627f, 0.50f, 5)
            marginalTurn(last) { live ->
                repeat(2) { live.window(0.5f) }
                live.words("Avi is", end = 48_000)
                if (!lateWindow) live.window(0.5f)
                live.waitMillis(6_100)
                live.assertNothingPublished()
                if (lateWindow) live.window(0.5f)
                live.words("Avi is coming tomorrow", final = true, end = 72_000)
                if (guest) {
                    assertEquals("Avi is coming tomorrow", live.pipeline.segments.single().text)
                    assertEquals(1, live.alerts.size)
                } else live.assertNothingPublished()
                assertTrue(live.pipeline.pendingLineIDs().isEmpty())
            }
        }
    }

    @Test
    fun `an expired reader partial with a marginal middle window stays hidden through its final`() =
        marginalTurn(voice(0.627f, 0.50f, 5), voice(0f, 0f, 6)) { live ->
            // The first words arrive as the first 1.5 s window closes.
            live.waitMillis(1_500)
            live.words("Avi is coming")
            live.window(0.5f)
            repeat(2) {
                live.waitMillis(1_500)
                live.window(0.5f)
            }
            live.waitMillis(1_000)
            live.assertNothingPublished()
            live.words("Avi is coming tomorrow", final = true)
            live.assertNothingPublished()
            assertTrue(live.pipeline.pendingLineIDs().isEmpty())

            live.words("Ask Avi")
            live.waitMillis(1_500)
            live.window(-0.5f)
            live.words("Ask Avi about the train", final = true)
            val guest = live.pipeline.segments.single()
            assertEquals("Ask Avi about the train", guest.text)
            assertTrue(guest.isSettled)
            assertEquals(listOf(guest.id), live.shown.map { it.id }.distinct())
            assertEquals(guest.id, live.alerts.single().id)
        }

    @Test
    fun `editing another person preserves the marginal reader until a guest takes over`() {
        for (guest in listOf(false, true)) {
            val voices = mutableListOf(voice(0.627f, 0.50f, 5))
            if (guest) voices.add(voice(0f, 0f, 6))
            marginalTurn(*voices.toTypedArray()) { live ->
                val saved = hidden.copy(embedding = reader.embedding.copyOf(512))
                val other = SpeakerProfile(name = "Pat", embedding = voice(0f, 0f, 7), hidden = true)
                live.pipeline.setSpeakerProfiles(listOf(saved, other))
                live.words("Avi is coming")
                repeat(3) { live.window(0.5f) }
                live.waitMillis(4_000)
                live.assertNothingPublished()

                live.pipeline.setSpeakerProfiles(listOf(saved, other.copy(hidden = false)))
                live.assertNothingPublished()
                if (guest) live.window(-0.5f)
                val text = "Avi is coming tomorrow"
                live.words(text, final = true)
                if (guest) {
                    live.waitMillis(4_000)
                    val line = live.pipeline.segments.single()
                    assertEquals(text, line.text)
                    assertTrue(line.isSettled)
                    assertEquals(line.id, live.alerts.single().id)
                } else live.assertNothingPublished()
                assertTrue(live.pipeline.pendingLineIDs().isEmpty())
            }
        }
    }

    @Test
    fun `a guest finishing the same marginal turn after four seconds gets one caption and one alert`() =
        marginalTurn(voice(0.25f, 0.45f, 6)) { live ->
            val id = UUID.randomUUID()
            live.words("Avi is coming", utteranceID = id)
            repeat(2) {
                live.waitMillis(1_500)
                live.window(0.5f)
            }
            live.waitMillis(1_000)
            live.assertNothingPublished()
            assertEquals(setOf(id), live.pipeline.pendingLineIDs())

            live.waitMillis(500)
            live.window(-0.5f)
            live.words("Avi is coming tomorrow", final = true, utteranceID = id)
            live.waitMillis(4_000)
            val line = live.pipeline.segments.single()
            assertEquals(id, line.id)
            assertEquals("Avi is coming tomorrow", line.text)
            assertTrue(line.isSettled)
            assertEquals(listOf(id), live.shown.map { it.id }.distinct())
            assertEquals(1, live.pipeline.committedLineCount)
            assertEquals(id, live.alerts.single().id)
            assertEquals(id, live.pipeline.keywordHits.single().segmentID)
        }

    @Test
    fun `a guest still gets a finished caption and a single alert with a reader hidden`() = runTest {
        val live = Live(this)
        live.start(hidden)
        live.words("Avi is")
        live.assertNothingPublished()
        live.window(-0.5f)
        live.words("Avi is coming tomorrow", final = true)
        val line = live.pipeline.segments.single()
        assertEquals("Avi is coming tomorrow", line.text)
        assertTrue(line.isCommitted)
        assertTrue(live.shown.any { it.id == line.id && it.isCommitted })
        assertEquals(1, live.pipeline.committedLineCount)
        assertEquals(line.id, live.alerts.single().id)
        assertEquals(line.id, live.pipeline.keywordHits.single().segmentID)
        assertEquals(setOf(line.id), live.pipeline.keywordHitSegmentIDs)
    }

    @Test
    fun `a saved voice is visible by default before the first voice window`() = runTest {
        val live = Live(this)
        live.start(reader)
        live.words("Avi is")
        assertTrue(live.pipeline.pendingLineIDs().isEmpty())
        assertEquals("Avi is", live.pipeline.segments.single().text)
        assertTrue(live.shown.any { !it.isCommitted && it.text == "Avi is" })
        assertEquals("Avi is", live.alerts.single().text)
        live.window(0.5f)
        live.window(0.5f)
        live.words("Avi is coming tomorrow", final = true)
        assertTrue(live.pipeline.segments.single().isCommitted)
        assertEquals(1, live.alerts.size)
    }

    @Test
    fun `history learns the split ID before the guest reply leaves the pending queue`() = historySplit(hidden)

    @Test
    fun `history learns the split before either half is published with hiding off`() = historySplit(reader)

    private fun historySplit(profile: SpeakerProfile) = runTest {
        val live = Live(this)
        live.start(profile)
        val original = UUID.randomUUID()
        val splits = mutableListOf<Pair<UUID, UUID>>()
        live.pipeline.onLineSplit = { head, tail ->
            assertTrue(live.shown.none { it.isSettled || it.id == tail })
            splits.add(head to tail)
        }
        val question = "are you coming tonight"
        live.words(question, utteranceID = original)
        repeat(2) { live.window(0.5f) }
        val before = live.pipeline.pendingLineIDs()
        live.words("$question yes I will", utteranceID = original)
        live.window(-0.5f)
        live.words("$question yes I will be there", utteranceID = original)
        live.window(-0.5f)

        val (head, tail) = splits.single()
        assertEquals(original, head)
        assertTrue(head != tail)
        assertEquals(if (profile.hidden) setOf(head) else emptySet(), before)
        assertEquals(if (profile.hidden) setOf(tail) else emptySet(), live.pipeline.pendingLineIDs())
        val reply = "yes I will be there at eight"
        live.words("$question $reply", final = true, utteranceID = original)
        live.waitMillis(4_000)
        assertEquals(listOf(original to tail), splits)
        if (profile.hidden) assertTrue(live.shown.all { it.id == tail })
        assertEquals(if (profile.hidden) listOf(tail) else listOf(head, tail), live.pipeline.segments.map { it.id })
        assertEquals(reply, live.pipeline.segments.last().text)
        assertTrue(live.pipeline.segments.all { it.isSettled })
        assertTrue(live.pipeline.pendingLineIDs().isEmpty())
    }

    @Test
    fun `a late update to a guest cannot alert on a hidden reply after hiding is turned off`() = runTest {
        val live = Live(this)
        live.start(hidden)
        val original = UUID.randomUUID()
        val splits = mutableListOf<Pair<UUID, UUID>>()
        live.pipeline.onLineSplit = { head, tail -> splits.add(head to tail) }
        val question = "are you coming tonight"
        live.words(question, utteranceID = original)
        repeat(2) { live.window(-0.5f) }
        live.words("$question yes I will", utteranceID = original)
        live.window(0.5f)
        live.words("$question yes I will be there", utteranceID = original)
        live.window(0.5f)
        val (head, tail) = splits.single()
        assertEquals(original, head)
        assertEquals(setOf(tail), live.pipeline.pendingLineIDs())

        live.words("$question yes I will be there with Avi", final = true, utteranceID = original)
        live.waitMillis(4_000)
        assertTrue(live.pipeline.pendingLineIDs().isEmpty())
        assertEquals(question, live.pipeline.segments.single().text)
        assertTrue(live.alerts.isEmpty())

        live.pipeline.setSpeakerProfiles(listOf(reader))
        live.words(question, utteranceID = original)
        assertTrue(live.shown.all { it.id == head && it.text == question })
        assertTrue(live.alerts.isEmpty(), "A hidden reply reached the keyword callback: ${live.alerts}")
        assertTrue(live.pipeline.keywordHits.isEmpty())
        assertTrue(live.pipeline.keywordHitSegmentIDs.isEmpty())

        val fresh = "Avi is coming tomorrow"
        live.words(fresh, final = true)
        assertEquals(fresh, live.alerts.single().text)
    }

    @Test
    fun `hiding a saved voice while listening takes effect on the next utterance`() = runTest {
        val live = Live(this)
        live.start(reader)
        live.pipeline.setSpeakerProfiles(listOf(hidden))
        live.words("Avi is")
        live.window(0.5f)
        live.window(0.5f)
        live.waitMillis(5_000)
        live.assertNothingPublished()
        live.words("Avi is coming tomorrow", final = true)
        live.assertNothingPublished()
    }

    @Test
    fun `editing another profile keeps a guest finishing the same utterance visible`() = runTest {
        val live = Live(this)
        live.start(hidden)
        val other = SpeakerProfile(name = "Pat", embedding = floatArrayOf(0f, 0f, 1f), hidden = true)
        live.pipeline.setSpeakerProfiles(listOf(hidden, other))
        val id = UUID.randomUUID()
        live.words("Ask", utteranceID = id)
        repeat(2) { live.window(0.5f) }
        live.pipeline.setSpeakerProfiles(listOf(hidden, other.copy(hidden = false)))
        live.assertNothingPublished()
        assertEquals(setOf(id), live.pipeline.pendingLineIDs())

        live.window(-0.5f)
        val reply = "Ask Avi about tomorrow"
        live.words(reply, final = true, utteranceID = id)
        live.waitMillis(4_000)
        val line = live.pipeline.segments.single()
        assertEquals(id, line.id)
        assertEquals(reply, line.text)
        assertTrue(line.isSettled)
        assertEquals(listOf(reply), live.shown.map { it.text }.distinct())
        assertEquals(id, live.alerts.single().id)
    }

    @Test
    fun `a guest's latest words appear four seconds after the first partial`() = runTest {
        val live = Live(this)
        live.start(hidden)
        live.words("Avi is")
        live.window(-0.5f)
        live.waitMillis(3_000)
        live.words("Avi is coming")
        live.waitMillis(999)
        live.assertNothingPublished()
        live.waitMillis(1)
        val partial = live.pipeline.segments.single()
        assertEquals("Avi is coming", partial.text)
        assertTrue(!partial.isCommitted)
        assertEquals(partial.id, live.alerts.single().id)
        live.words("Avi is coming tomorrow", final = true)
        assertEquals(partial.id, live.pipeline.segments.single().id)
        assertTrue(live.pipeline.segments.single().isSettled)
        assertEquals(1, live.alerts.size)
    }

    @Test
    fun `a reader cannot extend a visible guest partial on the same utterance`() = extendGuestLine(readerTakesOver = true)

    @Test
    fun `the same guest can extend a visible partial on the same utterance`() = extendGuestLine(readerTakesOver = false)

    private fun extendGuestLine(readerTakesOver: Boolean) = runTest {
        val live = Live(this)
        live.start(hidden)
        val prefix = "The last bus leaves at six"
        val extended = "$prefix and the train at seven"
        live.words(prefix)
        live.window(-0.5f)
        live.waitMillis(4_000)
        val guest = live.pipeline.segments.single()
        assertEquals(prefix, guest.text)
        assertTrue(!guest.isCommitted)
        live.words(extended)
        assertEquals(prefix, live.pipeline.segments.single().text)
        repeat(2) {
            live.waitMillis(1_500)
            live.window(if (readerTakesOver) 0.5f else -0.5f)
        }
        live.words(extended, final = true)
        live.waitMillis(4_000)
        val expected = if (readerTakesOver) prefix else extended
        assertTrue(live.shown.all { it.id == guest.id && (it.text == prefix || it.text == expected) })
        assertEquals(expected, live.shown.last().text)
        val line = live.pipeline.segments.single()
        assertEquals(guest.id, line.id)
        assertEquals(expected, line.text)
        assertTrue(line.isSettled)
        assertEquals(1, live.pipeline.committedLineCount)
    }

    @Test
    fun `a partial without voice evidence waits for the six second provisional commit`() = runTest {
        val live = Live(this)
        live.start(hidden)
        live.words("Avi is coming tomorrow")
        live.waitMillis(5_999)
        live.assertNothingPublished()
        live.waitMillis(1)
        val line = live.pipeline.segments.single()
        assertTrue(line.isCommitted && line.isProvisionalCommit)
        assertEquals("Avi is coming tomorrow", line.text)
        assertTrue(live.shown.all { it.isProvisionalCommit })
        assertEquals(line.id, live.alerts.single().id)
        assertEquals(1, live.pipeline.committedLineCount)
    }

    @Test
    fun `a stale readback prefix never flashes before the late final`() = runTest {
        val live = Live(this)
        live.start(hidden)
        val guest = live.guestThenStalePartial("Avi is coming")
        assertEquals(listOf(guest), live.pipeline.segments)
        live.words(guest.text, final = true)
        live.waitMillis(4_000)
        assertEquals(listOf(guest), live.pipeline.segments)
        assertTrue(live.shown.all { it.id == guest.id })
        assertEquals(guest.id, live.alerts.single().id)
        assertEquals(1, live.pipeline.committedLineCount)
    }

    @Test
    fun `one reader window keeps a short stale prefix hidden through the late final`() = shortReadback(correction = null)

    @Test
    fun `a held short prefix releases Yesterday when the final extends Yes`() = shortReadback(correction = "Yesterday")

    @Test
    fun theSameNumberWithReaderEvidenceNeverFlashes() = shortReadback(null, "42", "42")

    @Test
    fun aChangedNumberIsReleasedEvenWithReaderEvidence() = shortReadback("43", "42", "42")

    private fun shortReadback(correction: String?, shown: String = "Yes!", partial: String = "Ye") = runTest {
        val live = Live(this)
        live.start(hidden)
        live.words(shown, final = true)
        live.waitMillis(4_000)
        val guest = live.pipeline.segments.single()
        assertEquals(shown, guest.text)
        assertTrue(guest.isSettled)
        assertTrue(live.shown.any { it.id == guest.id && it.isSettled })

        val updates = mutableListOf<List<TranscriptSegment>>()
        live.pipeline.onCaptionsChanged = { updates.add(live.pipeline.segments.toList()) }
        val id = UUID.randomUUID()
        live.words(partial, utteranceID = id)
        assertEquals(setOf(id), live.pipeline.pendingLineIDs())
        live.window(0.5f)
        live.waitMillis(6_000)
        live.pipeline.commitStaleSegments()
        assertEquals(setOf(id), live.pipeline.pendingLineIDs())
        assertEquals(listOf(guest), live.pipeline.segments)
        updates.forEach { assertEquals(listOf(guest), it) }
        live.words(correction ?: guest.text, final = true, utteranceID = id)
        live.waitMillis(4_000)
        assertTrue(live.pipeline.pendingLineIDs().isEmpty())
        val expected = if (correction == null) listOf(guest) else {
            val released = live.pipeline.segments.last()
            assertEquals(id, released.id)
            assertEquals(correction, released.text)
            assertTrue(released.isSettled)
            listOf(guest, released)
        }
        updates.forEach { assertTrue(it == listOf(guest) || it == expected) }
        if (correction != null) assertEquals(expected, updates.last())
        assertEquals(expected, live.pipeline.segments)
        assertEquals(expected.size, live.pipeline.committedLineCount)
    }

    @Test
    fun `an overdue readback final still compares against the caption visible when its prefix was held`() = runTest {
        val live = Live(this)
        live.start(hidden)
        val guest = live.guestThenStalePartial("Avi is coming")
        val newer = (1..5).map { "Please use the entrance at gate $it" }
        for (line in newer) live.words(line, final = true, utteranceID = UUID.randomUUID())
        live.waitMillis(4_000)
        val expected = listOf(guest.text) + newer
        assertEquals(expected, live.pipeline.segments.map { it.text })
        live.waitMillis(17_000)
        live.words(guest.text, final = true)
        live.waitMillis(4_000)
        assertEquals(expected, live.pipeline.segments.map { it.text })
        assertTrue(live.shown.all { it.id == guest.id || it.text in newer })
        assertEquals(guest.id, live.alerts.single().id)
        assertEquals(expected.size, live.pipeline.committedLineCount)
    }

    @Test
    fun `a stale exact repeat can still become a guest correction`() = runTest {
        val live = Live(this)
        live.start(hidden)
        val guest = live.guestThenStalePartial("Avi is coming tomorrow at 10:30")
        assertEquals(listOf(guest), live.pipeline.segments)
        val correction = "Avi is coming tomorrow at 10:35"
        live.words(correction, final = true)
        live.waitMillis(4_000)
        assertEquals(listOf(guest.text, correction), live.pipeline.segments.map { it.text })
        assertTrue(live.shown.all { it.id == guest.id || (it.isSettled && it.text == correction) })
        assertEquals(listOf(guest.text, correction), live.alerts.map { it.text })
        assertEquals(2, live.pipeline.committedLineCount)
    }

    @Test
    fun `a different provisional time stays visible even when its digits start the same`() = runTest {
        val live = Live(this)
        live.start(hidden)
        val reply = "Avi is coming tomorrow at 10"
        val guest = live.guestThenStalePartial(reply)
        assertEquals(listOf(guest.text, reply), live.pipeline.segments.map { it.text })
        assertTrue(live.pipeline.segments.last().isProvisionalCommit)
    }

    @Test
    fun `a guest can correct the time on a new line less than a second later`() = runTest {
        val live = Live(this)
        live.start(hidden)
        val first = "Avi is coming tomorrow at 10:30"
        val correction = "Avi is coming tomorrow at 10:35"
        live.words(first, final = true)
        live.waitMillis(4_000)
        assertEquals(first, live.pipeline.segments.single().text)
        live.waitMillis(800)
        live.words(correction, final = true)
        live.waitMillis(4_000)
        assertEquals(listOf(first, correction), live.pipeline.segments.map { it.text })
        assertEquals(live.pipeline.segments.map { it.id }, live.alerts.map { it.id })
    }

    @Test
    fun `ten hidden readbacks leave both identical guest turns visible and alerted`() = runTest {
        val live = Live(this)
        live.start(hidden)
        val phrase = "Avi is coming tomorrow"
        fun say(sample: Float): UUID {
            val id = UUID.randomUUID()
            live.words("Avi is", utteranceID = id)
            repeat(2) {
                live.waitMillis(1_500)
                live.window(sample)
            }
            live.words(phrase, final = true, utteranceID = id)
            return id
        }

        val first = say(-0.5f)
        assertEquals(first, live.pipeline.segments.single().id)
        repeat(10) { say(0.5f) }
        val guests = listOf(first, say(-0.5f))
        live.waitMillis(4_000)

        assertEquals(guests, live.shown.map { it.id }.distinct())
        assertEquals(guests, live.pipeline.segments.map { it.id })
        assertTrue(live.pipeline.segments.all { it.isSettled && it.text == phrase })
        assertEquals(guests, live.alerts.map { it.id })
        assertEquals(guests, live.pipeline.keywordHits.map { it.segmentID })
        assertEquals(guests.toSet(), live.pipeline.keywordHitSegmentIDs)
    }

    private val repeated = "Avi is coming tomorrow at 10:30"

    private fun weakEnding(
        final: String, similarity: Float = 0.70f, previewAgeMillis: Long = 4_000, finalDelayMillis: Long = 0,
        lastSample: Float = 0.4f, moveFinal: Boolean = false,
        hiddenRepeats: Int = 0, firstSample: Float = 0.5f,
        test: (Live, TranscriptSegment, UUID) -> Unit,
    ) = runTest {
        val live = Live(this, object : SpeakerEmbedding {
            override val embeddingLength = 512
            override fun embed(samples: FloatArray, sampleRate: Double) = when (samples.first()) {
                0.5f -> voice(similarity, 0.50f, 2)
                0.4f -> voice(0.22f, 0.45f, 3)
                0.3f -> voice(0.42f, 0f, 3)
                else -> voice(0f, 0f, 4)
            }
        })
        live.start(hidden.copy(embedding = reader.embedding.copyOf(512)))
        live.words(repeated, final = true)
        live.waitMillis(4_000)
        val guest = live.pipeline.segments.single()
        assertTrue(guest.isSettled)
        var readerSamples = 0
        repeat(hiddenRepeats) { index ->
            live.waitMillis(if (index == 0) 4_000 else 8_000)
            val read = UUID.randomUUID()
            live.words(repeated, utteranceID = read)
            repeat(2) { live.window(0.5f) }
            live.words(repeated, final = true, utteranceID = read, start = readerSamples, end = readerSamples + 48_000)
            readerSamples += 48_000
            assertEquals(listOf(guest), live.pipeline.segments)
        }
        live.waitMillis(previewAgeMillis - maxOf(4_000L, hiddenRepeats * 8_000L))
        assertEquals(previewAgeMillis / 1_000.0, virtualNow() - guest.lastUpdateTimestamp, 0.001)

        val id = UUID.randomUUID()
        val start = readerSamples + if (moveFinal) 24_000 else 0
        live.words(repeated, utteranceID = id, end = if (moveFinal) start else null)
        if (moveFinal) live.window(0.5f)
        live.window(firstSample)
        live.window(firstSample)
        live.window(lastSample)
        live.waitMillis(finalDelayMillis)
        live.words(final, final = true, utteranceID = id, end = start + 72_000, start = start)
        live.waitMillis(4_000)
        test(live, guest, id)
    }

    @Test
    fun `an exact readback with a weak last window never appears or alerts`() =
        weakEnding(repeated) { live, guest, _ ->
            assertTrue(live.shown.all { it.id == guest.id }, "Visible during a caption callback: ${live.shown}")
            assertEquals(listOf(guest.id), live.alerts.map { it.id })
            assertEquals(listOf(guest.id), live.pipeline.keywordHits.map { it.segmentID })
            assertEquals(setOf(guest.id), live.pipeline.keywordHitSegmentIDs)
            assertEquals(listOf(guest), live.pipeline.segments)
            assertEquals(1, live.pipeline.committedLineCount)
        }

    @Test
    fun `a readback that starts within 20 seconds stays hidden when its final lands later`() =
        weakEnding(repeated, previewAgeMillis = 19_000, finalDelayMillis = 2_000) { live, guest, _ ->
            assertTrue(live.shown.all { it.id == guest.id }, "Visible during a caption callback: ${live.shown}")
            assertEquals(listOf(guest.id), live.alerts.map { it.id })
            assertEquals(listOf(guest.id), live.pipeline.keywordHits.map { it.segmentID })
            assertEquals(listOf(guest), live.pipeline.segments)
            assertEquals(1, live.pipeline.committedLineCount)
        }

    @Test
    fun `an uncertain ending after two strong matches keeps a recent readback hidden`() =
        weakEnding(repeated, previewAgeMillis = 19_000, finalDelayMillis = 2_000, lastSample = 0.3f) { live, guest, _ ->
            assertTrue(live.shown.all { it.id == guest.id })
            assertEquals(listOf(guest.id), live.alerts.map { it.id })
            assertEquals(listOf(guest), live.pipeline.segments)
        }

    @Test
    fun `a late final on different audio cannot use the preview's time`() =
        weakEnding(repeated, previewAgeMillis = 19_000, finalDelayMillis = 2_000, moveFinal = true) { live, guest, id ->
            val ids = listOf(guest.id, id)
            assertEquals(ids, live.pipeline.segments.map { it.id })
            assertEquals(ids, live.alerts.map { it.id })
        }

    @Test
    fun `a marginal match cannot extend the readback window`() =
        weakEnding(repeated, 0.51f, 19_000, 2_000, lastSample = 0.3f) { live, guest, id ->
            val ids = listOf(guest.id, id)
            assertEquals(ids, live.pipeline.segments.map { it.id })
            assertEquals(ids, live.alerts.map { it.id })
        }

    @Test
    fun `a repeat that starts more than 20 seconds later is kept`() =
        weakEnding(repeated, previewAgeMillis = 21_000, finalDelayMillis = 2_000) { live, guest, id ->
            val ids = listOf(guest.id, id)
            assertEquals(ids, live.pipeline.segments.map { it.id })
            assertEquals(listOf(repeated, repeated), live.pipeline.segments.map { it.text })
            assertEquals(ids, live.alerts.map { it.id })
            assertEquals(2, live.pipeline.committedLineCount)
        }

    @Test
    fun `a guest who only just matches the reader can repeat the same words`() =
        weakEnding(repeated, similarity = 0.51f) { live, guest, id ->
            val ids = listOf(guest.id, id)
            assertEquals(ids, live.pipeline.segments.map { it.id })
            assertEquals(ids, live.alerts.map { it.id })
        }

    @Test
    fun `a late final can still correct the time`() =
        weakEnding("Avi is coming tomorrow at 10:35", previewAgeMillis = 19_000, finalDelayMillis = 2_000) { live, guest, id ->
            val ids = listOf(guest.id, id)
            assertEquals(ids, live.alerts.map { it.id })
            assertEquals(ids, live.pipeline.segments.map { it.id })
            assertEquals("Avi is coming tomorrow at 10:35", live.pipeline.segments.last().text)
        }

    @Test
    fun `a provisional repeat with a weak ending can still change the time`() {
        val changed = "Avi is coming tomorrow at 10:35"
        weakEnding(changed) { live, guest, id ->
            val ids = listOf(guest.id, id)
            assertEquals(ids, live.shown.map { it.id }.distinct())
            assertEquals(ids, live.alerts.map { it.id })
            assertEquals(ids, live.pipeline.keywordHits.map { it.segmentID })
            assertEquals(ids, live.pipeline.segments.map { it.id })
            assertEquals(listOf(repeated, changed), live.pipeline.segments.map { it.text })
            assertTrue(live.pipeline.segments.all { it.isSettled })
            assertEquals(2, live.pipeline.committedLineCount)
        }
    }

    @Test
    fun `a guest can correct the time after a weak-ended readback`() =
        weakEnding(repeated) { live, guest, _ ->
            val id = UUID.randomUUID()
            val correction = "Avi is coming tomorrow at 10:45"
            live.words("Avi is coming", utteranceID = id)
            live.window(-0.5f)
            live.words(correction, final = true, utteranceID = id)
            live.waitMillis(4_000)
            assertEquals(guest.id, live.pipeline.segments.first().id)
            val line = live.pipeline.segments.last()
            assertEquals(id, line.id)
            assertEquals(correction, line.text)
            assertTrue(line.isSettled)
            assertEquals(id, live.alerts.last().id)
        }

    @Test
    fun `a reader who keeps repeating a caption stays hidden when the last words are faint`() =
        weakEnding(repeated, previewAgeMillis = 32_000, hiddenRepeats = 3) { live, guest, _ ->
            assertTrue(live.shown.all { it.id == guest.id }, "Visible during a caption callback: ${live.shown}")
            assertEquals(listOf(guest.id), live.alerts.map { it.id })
            assertEquals(listOf(guest.id), live.pipeline.keywordHits.map { it.segmentID })
            assertEquals(setOf(guest.id), live.pipeline.keywordHitSegmentIDs)
            assertEquals(listOf(guest), live.pipeline.segments)
            assertEquals(guest.lastUpdateTimestamp, live.pipeline.segments.single().lastUpdateTimestamp)
            assertEquals(1, live.pipeline.committedLineCount)
        }

    @Test
    fun `a late final can still belong to a continuous readback`() =
        weakEnding(repeated, previewAgeMillis = 43_000, finalDelayMillis = 2_000, hiddenRepeats = 3) { live, guest, _ ->
            assertTrue(live.shown.all { it.id == guest.id })
            assertEquals(listOf(guest.id), live.alerts.map { it.id })
            assertEquals(listOf(guest), live.pipeline.segments)
        }

    @Test
    fun `a correction after three readbacks stays visible`() {
        val changed = "Avi is coming tomorrow at 10:35"
        weakEnding(changed, previewAgeMillis = 32_000, hiddenRepeats = 3) { live, guest, id ->
            assertEquals(listOf(repeated, changed), live.pipeline.segments.map { it.text })
            assertEquals(listOf(guest.id, id), live.alerts.map { it.id })
        }
    }

    @Test
    fun `a repeat after more than 20 seconds of silence stays visible`() =
        weakEnding(repeated, previewAgeMillis = 45_000, hiddenRepeats = 3) { live, guest, id ->
            val ids = listOf(guest.id, id)
            assertEquals(ids, live.pipeline.segments.map { it.id })
            assertEquals(ids, live.alerts.map { it.id })
            assertEquals(2, live.pipeline.committedLineCount)
        }

    @Test
    fun `a guest can repeat the words after several hidden readbacks`() =
        weakEnding(
            repeated, previewAgeMillis = 32_000, lastSample = -0.5f, hiddenRepeats = 3, firstSample = -0.5f,
        ) { live, guest, id ->
            val ids = listOf(guest.id, id)
            assertEquals(ids, live.pipeline.segments.map { it.id })
            assertEquals(listOf(repeated, repeated), live.pipeline.segments.map { it.text })
            assertEquals(ids, live.alerts.map { it.id })
            assertEquals(2, live.pipeline.committedLineCount)
        }

    @Test
    fun `one reader window and a repeat of the guest's words never create a second caption or alert`() = runTest {
        val live = Live(this)
        live.start(hidden)
        live.words("Avi is")
        live.window(-0.5f)
        live.words("Avi is coming tomorrow.", final = true)
        val guest = live.pipeline.segments.single()
        assertTrue(guest.isSettled)
        live.words("Avi is coming")
        live.window(0.5f)
        live.waitMillis(4_100)
        live.words("Avi is coming tomorrow", final = true)
        live.waitMillis(5_000)
        assertEquals(listOf(guest), live.pipeline.segments)
        assertTrue(live.shown.all { it.id == guest.id })
        assertEquals(guest.id, live.alerts.single().id)
        assertEquals(guest.id, live.pipeline.keywordHits.single().segmentID)
        assertEquals(1, live.pipeline.committedLineCount)
    }
}
