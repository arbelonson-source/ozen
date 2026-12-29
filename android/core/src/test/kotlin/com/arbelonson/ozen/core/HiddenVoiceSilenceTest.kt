package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.test.runTest

@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class HiddenVoiceSilenceTest {
    private enum class Ending {
        Reader, ProfileChanged, UntimedReader, TrimmedReader, StalePreview, UntimedPreview, Stop, SamePreview, Guest, Replacement
    }

    @Test
    fun disablingTheLastHiddenSpeakerKeepsTheTimedPreviewPrivateThroughStaleAndRealFinals() = runTest {
        val audio = FakeAudioCapturer()
        val engine = FakeEngine()
        val voice = floatArrayOf(1f, 0f)
        val embedder = object : SpeakerEmbedding {
            override val embeddingLength = 2
            override fun embed(samples: FloatArray, sampleRate: Double) = voice.copyOf()
        }
        val pipeline = captionPipeline(audio, { engine }, embedder, audioWatchdog = AudioStallWatchdog.disabled)
        val alerts = mutableListOf<UUID>()
        pipeline.onKeywordHits = { _, line -> alerts.add(line.id) }
        val reader = SpeakerProfile(name = "Reader", embedding = voice, hidden = true)
        pipeline.start(AppSettings.default.apply {
            speakerProfiles = listOf(reader)
            keywordAlerts = listOf(KeywordAlert(phrase = "Tomorrow"))
        })
        testScheduler.runCurrent()
        val id = UUID.randomUUID()
        engine.emit(TranscriptToken(id, "Tomorrow", false, virtualNow(), speechStartSample = 0, speechEndSample = 48_000))
        testScheduler.runCurrent()
        repeat(30) { audio.push(FloatArray(1_600) { 0.5f }) }
        testScheduler.runCurrent()
        testScheduler.advanceTimeBy(4_000)
        testScheduler.runCurrent()
        assertEquals(setOf(id), pipeline.pendingLineIDs())
        assertTrue(pipeline.segments.isEmpty())
        pipeline.setSpeakerProfiles(listOf(reader.copy(hidden = false)))
        testScheduler.advanceTimeBy(2_100)
        testScheduler.runCurrent()
        pipeline.commitStaleSegments()
        assertTrue(pipeline.segments.isEmpty())
        engine.emit(TranscriptToken(id, "Tomorrow at noon", true, virtualNow()))
        testScheduler.runCurrent()
        assertTrue(pipeline.segments.isEmpty())
        assertTrue(alerts.isEmpty())
        assertTrue(pipeline.pendingLineIDs().isEmpty())
        val next = UUID.randomUUID()
        engine.emit(TranscriptToken(next, "Tomorrow", true, virtualNow()))
        testScheduler.runCurrent()
        assertEquals(listOf(next), pipeline.segments.map { it.id })
        assertEquals(listOf(next), alerts)
        pipeline.stop()
    }

    @Test
    fun guestAfterQuietReaderTail() {
        for (ending in Ending.entries) checkFinal(ending)
    }

    private fun checkFinal(ending: Ending) = runTest {
        val audio = FakeAudioCapturer()
        val engine = FakeEngine()
        val voices = object : SpeakerEmbedding {
            override val embeddingLength = 512
            override fun embed(samples: FloatArray, sampleRate: Double) = FloatArray(512).apply {
                if (samples.any { it == 0.0004f }) {
                    this[0] = 0.48f
                    this[1] = 0.88f
                } else {
                    this[if (samples.first() == 0.25f) 0 else 2] = 1f
                }
            }
        }
        val pipeline = captionPipeline(audio, { engine }, voices, audioWatchdog = AudioStallWatchdog.disabled)
        val alerts = mutableListOf<UUID>()
        pipeline.onKeywordHits = { _, line -> alerts.add(line.id) }
        val reader = SpeakerProfile(name = "Reader", embedding = FloatArray(512).apply { this[0] = 1f }, hidden = true)
        val other = SpeakerProfile(name = "Other", embedding = FloatArray(512).apply { this[3] = 1f }, hidden = true)
        pipeline.start(AppSettings.default.apply {
            speakerProfiles = listOf(reader, other)
            keywordAlerts = listOf(KeywordAlert(phrase = "Tomorrow"), KeywordAlert(phrase = "train"))
        })
        testScheduler.runCurrent()
        val id = UUID.randomUUID()
        val trimmed = ending in listOf(
            Ending.TrimmedReader, Ending.StalePreview, Ending.UntimedPreview, Ending.Stop, Ending.SamePreview,
        )
        val previewEnd = if (trimmed) 52_800 else 35_200
        engine.emit(TranscriptToken(id, "Tomorrow", false, virtualNow(), speechStartSample = 0, speechEndSample = previewEnd))
        testScheduler.runCurrent()
        val readerAudio = FloatArray(35_200) { 0.25f } + FloatArray(12_800) { 0.0004f }
        val input = if (trimmed) readerAudio + FloatArray(4_800) { -0.5f } else readerAudio
        for (start in input.indices step 1_600) audio.push(input.copyOfRange(start, start + 1_600))
        testScheduler.runCurrent()
        assertContentEquals(input, engine.samplesSeen)
        assertEquals(listOf(2), pipeline.speakerClusters.map { it.sampleCount })
        testScheduler.advanceTimeBy(4_000)
        testScheduler.runCurrent()
        pipeline.commitStaleSegments()
        assertTrue(pipeline.segments.isEmpty())
        assertTrue(alerts.isEmpty())

        testScheduler.advanceTimeBy(500)
        if (ending == Ending.ProfileChanged) {
            pipeline.setSpeakerProfiles(listOf(reader.copy(hidden = false), other))
            assertTrue(pipeline.segments.isEmpty())
        }
        val guest = ending == Ending.Guest || ending == Ending.Replacement
        val text = when (ending) {
            Ending.Guest -> "Tomorrow morning at nine"
            Ending.Replacement -> "The train leaves at six"
            else -> "Tomorrow"
        }
        if (trimmed) {
            // Half the guest window lies inside the preview. None of it belongs to the reader's final.
            repeat(3) { audio.push(FloatArray(1_600) { -0.5f }) }
            repeat(9) { audio.push(FloatArray(1_600) { 0.0004f }) }
        } else {
            audio.push(FloatArray(24_000) { if (guest || ending == Ending.UntimedReader) -0.5f else 0.25f })
        }
        testScheduler.runCurrent()
        assertEquals(3, pipeline.speakerClusters.sumOf { it.sampleCount })
        if (trimmed) {
            assertEquals(2, pipeline.speakerClusters.size)
            assertTrue(pipeline.segments.isEmpty())
            assertTrue(alerts.isEmpty())
        }
        if (ending == Ending.StalePreview) {
            testScheduler.advanceTimeBy(1_600)
            testScheduler.runCurrent()
            pipeline.commitStaleSegments()
            assertTrue(pipeline.segments.isEmpty(), "The provisional commit used the old preview bounds")
            assertTrue(alerts.isEmpty())
        }
        if (ending == Ending.Stop) {
            pipeline.stop()
        } else {
            val start = if (ending == Ending.Replacement) 48_000 else 0
            val timed = ending != Ending.UntimedReader && ending != Ending.UntimedPreview
            val finalEnd = when {
                ending == Ending.SamePreview -> previewEnd
                trimmed -> 35_200
                else -> 72_000
            }
            engine.emit(TranscriptToken(
                id, text, true, virtualNow(),
                speechStartSample = if (timed) start else null, speechEndSample = if (timed) finalEnd else null,
            ))
        }
        testScheduler.runCurrent()
        assertEquals(if (guest) listOf(text) else emptyList(), pipeline.segments.map { it.text }, ending.name)
        assertEquals(if (guest) 1 else 0, pipeline.committedLineCount)
        assertEquals(if (guest) listOf(id) else emptyList(), alerts)
        if (trimmed) assertTrue(pipeline.pendingLineIDs().isEmpty())
        pipeline.stop()
    }

    private enum class LastWord { Reader, SavedGuest, Stranger, ShortGuest, SimilarGuest, CloserGuest, AmbiguousGuest }

    @Test
    fun shortLastWordStaysHiddenWhenTheTimedFinalFollowsEveryMeasurement() {
        checkShortLastWord(LastWord.Reader, previewFirst = false)
    }

    @Test
    fun shortLastWordStaysHiddenWhenTheTimedFinalFollowsAnUnsettledPrefix() {
        checkShortLastWord(LastWord.Reader, previewFirst = true)
    }

    @Test
    fun savedGuestOnTheShortLastWordStaysVisible() {
        for (previewFirst in listOf(false, true)) checkShortLastWord(LastWord.SavedGuest, previewFirst)
    }

    @Test
    fun differentVoiceOnTheShortLastWordStaysVisible() {
        for (previewFirst in listOf(false, true)) checkShortLastWord(LastWord.Stranger, previewFirst)
    }

    @Test
    fun aShortGuestReplyIsNotHiddenByTheReadersPrecedingWords() {
        checkShortLastWord(LastWord.ShortGuest, previewFirst = false)
        checkShortLastWord(LastWord.SimilarGuest, previewFirst = false)
        checkShortLastWord(LastWord.CloserGuest, previewFirst = false)
        checkShortLastWord(LastWord.AmbiguousGuest, previewFirst = false)
    }

    @Test
    fun separateGuestLineAfterTheHiddenReaderStaysVisible() {
        checkShortLastWord(LastWord.Reader, previewFirst = false, separateGuest = true)
    }

    @Test
    fun turningCaptionsBackOnBeforeTheLastWordArrivesKeepsOnlyTheReaderPrivate() {
        checkShortLastWord(LastWord.Reader, previewFirst = false, unhide = true)
        checkShortLastWord(LastWord.ShortGuest, previewFirst = false, unhide = true)
        checkShortLastWord(LastWord.Reader, previewFirst = false, separateGuest = true, unhide = true)
    }

    private fun checkShortLastWord(
        lastWord: LastWord, previewFirst: Boolean, separateGuest: Boolean = false, unhide: Boolean = false
    ) = runTest {
        val firstReading = 0.25f
        val secondReading = 0.26f
        val lastSound = if (lastWord == LastWord.Reader) 0.2f else -0.5f
        fun voice(score: Float, axis: Int, shared: Float = 0f) = FloatArray(512).apply {
            this[0] = score
            if (shared > 0) this[2] = shared
            this[axis] = kotlin.math.sqrt(1f - score * score - shared * shared)
        }
        var heardLastWordAlone = false
        // The answer depends only on what a window holds, never on when or how often it is asked.
        val voices = object : SpeakerEmbedding {
            override val embeddingLength = 512
            override fun embed(samples: FloatArray, sampleRate: Double): FloatArray {
                val hasLast = samples.any { it == lastSound }
                val hasSecond = samples.any { it == secondReading }
                val hasFirst = samples.any { it == firstReading }
                if (hasLast && !hasFirst && !hasSecond) heardLastWordAlone = true
                return when {
                    hasLast && (hasFirst || hasSecond) ->
                        if (lastWord == LastWord.Stranger) voice(0.30f, 4) else voice(0.70f, 1, 0.30f)
                    hasLast && lastWord == LastWord.ShortGuest && samples.size < 24_000 -> voice(0.07f, 4)
                    hasLast && lastWord == LastWord.AmbiguousGuest ->
                        if (samples.size < 24_000) voice(0.45f, 4).apply {
                            this[1] = 0.40f
                            this[4] = kotlin.math.sqrt(1f - 0.45f * 0.45f - 0.40f * 0.40f)
                        } else voice(0.42f, 4)
                    hasLast && lastWord == LastWord.SimilarGuest -> voice(0.23f, 4, 0.50f)
                    // Padding slightly favors the enrolled guest over the reader.
                    hasLast && lastWord == LastWord.CloserGuest && samples.size == 24_000 -> voice(0.23f, 3, 0.94f)
                    hasLast -> voice(0.23f, if (lastWord == LastWord.SavedGuest) 3 else 2)
                    hasSecond -> voice(0.69f, 1, if (samples.size < 24_000) 0.50f else 0f)
                    hasFirst -> voice(0.79f, 1)
                    else -> voice(0f, 5)
                }
            }
        }
        val audio = FakeAudioCapturer()
        val engine = FakeEngine()
        val pipeline = captionPipeline(audio, { engine }, voices, audioWatchdog = AudioStallWatchdog.disabled)
        val alerts = mutableListOf<UUID>()
        pipeline.onKeywordHits = { _, line -> alerts.add(line.id) }
        val reader = SpeakerProfile(name = "Reader", embedding = voice(1f, 1), hidden = true)
        val guest = SpeakerProfile(name = "Guest", embedding = FloatArray(512).apply { this[3] = 1f })
        pipeline.start(AppSettings.default.apply {
            speakerProfiles = listOf(reader, guest)
            keywordAlerts = listOf(KeywordAlert(phrase = "Tomorrow"))
        })
        testScheduler.runCurrent()

        val input = FloatArray(24_000) { firstReading } + FloatArray(24_000) { secondReading } +
            FloatArray(11_200) { lastSound } + FloatArray(12_800) { 0.0004f }
        fun feed(from: Int, to: Int) {
            for (start in from until to step 1_600) audio.push(input.copyOfRange(start, start + 1_600))
            testScheduler.runCurrent()
        }
        val id = UUID.randomUUID()
        feed(0, 48_000)
        if (previewFirst) {
            engine.emit(TranscriptToken(id, "Tomorrow", false, virtualNow(), speechStartSample = 0, speechEndSample = 48_000))
            testScheduler.runCurrent()
            assertTrue(pipeline.segments.isEmpty())
            assertTrue(alerts.isEmpty())
        }
        if (separateGuest) {
            engine.emit(TranscriptToken(id, "Tomorrow", true, virtualNow(), speechStartSample = 0, speechEndSample = 48_000))
            testScheduler.runCurrent()
            assertTrue(pipeline.segments.isEmpty())
            assertTrue(alerts.isEmpty())
        }
        feed(48_000, input.size)
        assertContentEquals(input, engine.samplesSeen)
        assertTrue(heardLastWordAlone)
        if (unhide) pipeline.setSpeakerProfiles(listOf(reader.copy(hidden = false), guest))

        val text = "Tomorrow at noon"
        val line = if (separateGuest) UUID.randomUUID() else id
        val start = if (separateGuest) 48_000 else 0
        engine.emit(TranscriptToken(line, text, true, virtualNow(), speechStartSample = start, speechEndSample = 59_200))
        testScheduler.runCurrent()
        val visible = lastWord != LastWord.Reader || separateGuest
        val expectedText = if (visible) listOf(text) else emptyList()
        val expectedAlerts = if (visible) listOf(line) else emptyList()
        val case = "$lastWord, preview first: $previewFirst, separate guest: $separateGuest"
        assertEquals(expectedText, pipeline.segments.map { it.text }, case)
        assertEquals(expectedAlerts, alerts, case)
        assertTrue(pipeline.pendingLineIDs().isEmpty(), case)

        pipeline.stop()
        testScheduler.runCurrent()
        assertEquals(expectedText, pipeline.segments.map { it.text }, case)
        assertEquals(expectedAlerts, alerts, case)
        assertEquals(expectedText.size, pipeline.committedLineCount, case)
    }

    @Test
    fun `a guest followed by a mostly quiet window still counts as one voice sample`() = runTest {
        val audio = FakeAudioCapturer()
        val engine = FakeEngine()
        val windows = mutableListOf<FloatArray>()
        val guest = object : SpeakerEmbedding {
            override val embeddingLength = 512
            override fun embed(samples: FloatArray, sampleRate: Double): FloatArray {
                windows.add(samples.copyOf())
                return FloatArray(512).apply { this[1] = 1f }
            }
        }
        val pipeline = captionPipeline(audio, { engine }, guest, audioWatchdog = AudioStallWatchdog.disabled)
        val reader = SpeakerProfile(name = "Dana", embedding = FloatArray(512).apply { this[0] = 1f }, hidden = true)
        pipeline.start(AppSettings.default.apply { speakerProfiles = listOf(reader) })
        testScheduler.runCurrent()
        val text = "I can help"
        engine.emit(TranscriptToken(UUID.randomUUID(), text, true, virtualNow(),
            speechStartSample = 0, speechEndSample = 11_200))
        testScheduler.runCurrent()
        repeat(7) { audio.push(FloatArray(1_600) { 0.25f }) }
        repeat(8) { audio.push(FloatArray(1_600) { 0.0004f }) }
        testScheduler.runCurrent()
        pipeline.stop()
        assertContentEquals(FloatArray(24_000) { 0.25f }, windows.single())
        assertEquals(text, pipeline.segments.single().text)
    }

    @Test
    fun `a short reply after a long pause keeps its words at stop`() = runTest {
        val audio = FakeAudioCapturer()
        val engine = FakeEngine()
        val pipeline = captionPipeline(audio, { engine }, audioWatchdog = AudioStallWatchdog.disabled)
        val reader = SpeakerProfile(name = "Dana", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
        pipeline.start(AppSettings.default.apply { speakerProfiles = listOf(reader) })
        testScheduler.runCurrent()
        audio.push(FloatArray(16_000))
        audio.push(FloatArray(6_400) { 0.5f })
        testScheduler.runCurrent()
        val words = "I can help"
        engine.emit(TranscriptToken(UUID.randomUUID(), words, false, virtualNow()))
        testScheduler.runCurrent()
        assertTrue(pipeline.segments.isEmpty())
        pipeline.stop()
        assertEquals(CaptionStabilizer.markingCutOff(words), pipeline.segments.single().text)
    }

    @Test
    fun `a small rise or a changing voice before a loud word cannot be trimmed as room noise`() {
        val detector = EnergyVoiceDetector()
        repeat(6) { detector.isSpeech(FloatArray(1_600) { 0.0035f }) }
        val soft = FloatArray(1_600) { 0.016f }
        val loud = FloatArray(1_600) { 0.25f }
        detector.isSpeech(soft)
        assertEquals(null, detector.roomBeforeRise(9_600, soft, 160))
        detector.isSpeech(loud)
        assertEquals(null, detector.roomBeforeRise(11_200, loud, 160))
    }

    @Test
    fun `a single loud frame or a voice already underway does not erase quiet speech`() {
        val click = FloatArray(1_440) { 0.0035f } + FloatArray(160) { 0.045f }
        val voice = FloatArray(1_280) { 0.010f } + FloatArray(320) { 0.030f }
        for (chunk in listOf(click, voice)) {
            val detector = EnergyVoiceDetector()
            repeat(6) { detector.isSpeech(FloatArray(1_600) { 0.0035f }) }
            assertTrue(detector.isSpeech(chunk))
            val rise = detector.roomBeforeRise(9_600, chunk, 160)
            assertTrue(rise == null || rise.pending)
            val quiet = FloatArray(1_600) { 0.0035f }
            detector.isSpeech(quiet)
            assertEquals(null, detector.roomBeforeRise(11_200, quiet, 160, rise))
        }
    }

    @Test
    fun `a late rise keeps the first syllable and leaves the room out of the reader window`() = runTest {
        for (quiet in listOf(10_880, 10_720, 23_520, 23_680)) {
            val audio = FakeAudioCapturer()
            val windows = mutableListOf<FloatArray>()
            val voices = FakeEmbedder()
            val embedder = object : SpeakerEmbedding by voices {
                override val embeddingLength = 3
                override fun embed(samples: FloatArray, sampleRate: Double): FloatArray? {
                    windows.add(samples.copyOf())
                    return voices.embed(samples, sampleRate)
                }
            }
            val pipeline = captionPipeline(audio, { FakeEngine() }, embedder, audioWatchdog = AudioStallWatchdog.disabled)
            val reader = SpeakerProfile(name = "Reader", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
            pipeline.enroll(reader)
            pipeline.start(AppSettings.default.apply { speakerProfiles = listOf(reader) })
            testScheduler.runCurrent()
            val speech = FloatArray(160) { 0.0158f } + FloatArray(160) { 0.0308f } +
                FloatArray(160) { 0.0443f } + FloatArray(23_520) { 0.25f }
            val input = FloatArray(quiet) { 0.0032f } + speech
            for (at in input.indices step 1_600) {
                audio.push(input.copyOfRange(at, minOf(input.size, at + 1_600)))
                testScheduler.runCurrent()
            }
            assertContentEquals(speech, windows.single())
            pipeline.stop()
        }
    }

    @Test
    fun `quiet between readings keeps the same voice windows and only the guest appears`() = runTest {
        val audio = FakeAudioCapturer()
        val engine = FakeEngine()
        val windows = mutableListOf<FloatArray>()
        // FakeEmbedder hears a different voice if a window starts with silence.
        val voices = FakeEmbedder()
        val embedder = object : SpeakerEmbedding by voices {
            // Do not count a model-size probe on silence as live speech.
            override val embeddingLength = 3
            override fun embed(samples: FloatArray, sampleRate: Double): FloatArray? {
                windows.add(samples.copyOf())
                return voices.embed(samples, sampleRate)
            }
        }
        val pipeline = captionPipeline(audio, { engine }, embedder, audioWatchdog = AudioStallWatchdog.disabled)
        val reader = SpeakerProfile(name = "Dana", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
        val shown = mutableListOf<String>()
        pipeline.onCaptionsChanged = { shown.addAll(pipeline.segments.map { it.text }) }
        pipeline.enroll(reader)
        pipeline.start(AppSettings.default.apply { speakerProfiles = listOf(reader) })
        testScheduler.runCurrent()

        var sent = 0
        fun feed(chunk: FloatArray) {
            audio.push(chunk)
            sent += chunk.size
            testScheduler.advanceTimeBy(chunk.size / 16L)
            testScheduler.runCurrent()
        }

        fun turn(text: String, level: Float, quiet: Int = 0) {
            val id = UUID.randomUUID()
            val start = sent + quiet
            fun words(value: String, final: Boolean) {
                engine.emit(
                    TranscriptToken(id, value, final, virtualNow(), speechStartSample = start, speechEndSample = sent),
                )
                testScheduler.runCurrent()
            }
            val signal = FloatArray(quiet) { 0.0005f } + FloatArray(24_000) { level } + FloatArray(24_000) { level * 1.5f }
            for (at in signal.indices step 1_600) {
                feed(signal.copyOfRange(at, minOf(signal.size, at + 1_600)))
                if (sent - start in 16_000 until 17_600) words(text.substringBefore(' '), false)
            }
            words(text, true)
        }

        repeat(6) { feed(FloatArray(1_600) { 0.0035f }) }
        turn("Meet at noon", 0.5f)
        repeat(22) { feed(FloatArray(1_600)) }
        // Speech begins 50 ms into the next capture buffer.
        turn("Meet at noon", 0.5f, quiet = 800)
        assertTrue(shown.isEmpty(), "Reader appeared during a callback: $shown")
        assertEquals(4, windows.size)
        assertContentEquals(windows[0], windows[2])
        assertContentEquals(windows[1], windows[3])

        val guest = "I will be there"
        turn(guest, -0.5f)
        testScheduler.advanceTimeBy(5_000)
        testScheduler.runCurrent()
        assertEquals(6, pipeline.stats.tokensReceived)
        assertTrue(shown.all { guest.startsWith(it) }, "Unexpected caption: $shown")
        assertEquals(guest, pipeline.segments.single().text)
        assertEquals(1, pipeline.committedLineCount)

        // Only replies too short for a full window use the early check.
        repeat(9) { feed(FloatArray(1_600) { 0.5f }) }
        repeat(3) { feed(FloatArray(1_600) { 0.0005f }) }
        assertEquals(6, windows.size)
        repeat(3) { feed(FloatArray(1_600) { 0.0005f }) }
        assertEquals(7, windows.size)
        assertEquals(24_000, windows.last().size)
        repeat(4) { feed(FloatArray(1_600) { 0.5f }) }
        repeat(3) { feed(FloatArray(1_600) { 0.0005f }) }
        assertEquals(8, windows.size)
        assertEquals(11_200, windows.last().size)
    }
}
