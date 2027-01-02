package com.arbelonson.ozen.core

import java.io.File
import java.util.UUID
import kotlin.math.abs
import kotlin.math.log10
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertSame
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

private fun token(id: UUID, text: String, final: Boolean = false, at: Double = 1_000.0) =
    TranscriptToken(utteranceID = id, text = text, isFinal = final, timestamp = at)

private val whisper = TranscriptionEngineKind.WhisperKit

class CaptionPipelineTokenTest {
    @Test
    fun `the invisible direction mark the Hebrew model starts some lines with never reaches the saved line`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)
        engine.emit(token(UUID.randomUUID(), "‫שלום סבתא‬", final = true))
        assertTrue(eventually { pipeline.segments.firstOrNull()?.isCommitted == true })
        assertEquals("שלום סבתא", pipeline.segments.firstOrNull()?.text)
    }

    @Test
    fun `a word fixed by hand changes the shown line itself, so saves and redraws carry it`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()
        engine.emit(token(id, "I saw aval today", final = true))
        assertTrue(eventually { pipeline.segments.firstOrNull()?.isCommitted == true })
        var redraws = 0
        pipeline.onCaptionsChanged = { redraws += 1 }
        assertTrue(pipeline.replaceText(id, "I saw Avi today"))
        assertEquals("I saw Avi today", pipeline.segments.single().text)
        assertEquals(1, redraws)
        pipeline.replaceText(UUID.randomUUID(), "other")
        assertEquals("I saw Avi today", pipeline.segments.single().text)
        assertEquals(1, redraws)
    }

    @Test
    fun `a pass that reads the same words again leaves the shown lines as they are, a new word and the finished line don't`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)
        val line = UUID.randomUUID()
        fun pass(text: String, at: Double, confidence: Float, final: Boolean = false) =
            engine.emit(TranscriptToken(utteranceID = line, text = text, isFinal = final, timestamp = at, confidence = confidence))
        pass("two pills", 1_000.0, 0.8f)
        assertTrue(eventually { pipeline.segments.size == 1 })

        val shown = pipeline.segments
        var passes = 0
        pipeline.onCaptionsChanged = { passes += 1 }
        pass("two pills", 1_000.6, 0.7f)
        assertTrue(eventually { passes == 1 })
        assertSame(shown, pipeline.segments)

        pass("two pills now", 1_001.2, 0.7f)
        assertTrue(eventually { pipeline.segments.single().text == "two pills now" })

        pass("two pills now", 1_001.4, 0.6f, final = true)
        assertTrue(eventually { pipeline.segments.single().isCommitted })
        assertEquals(0.6f, pipeline.segments.single().confidence)
        assertEquals(1_001.4, pipeline.segments.single().lastUpdateTimestamp)
    }

    @Test
    fun `a line that keeps reading the same still moves its time, so listening isn't taken for a quiet room`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)
        val line = UUID.randomUUID()
        for (half in 0..10) engine.emit(token(line, "two pills", at = 1_000.0 + half * 0.5))
        assertTrue(eventually { (pipeline.segments.firstOrNull()?.lastUpdateTimestamp ?: 0.0) >= 1_004.0 })
    }

    @Test
    fun `a line still being heard is not rewritten by hand, the engine would write its old words back`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()
        engine.emit(token(id, "I saw aval", final = false))
        assertTrue(eventually { pipeline.segments.isNotEmpty() })
        assertFalse(pipeline.replaceText(id, "I saw Avi"))
        assertEquals("I saw aval", pipeline.segments.single().text)
    }

    @Test
    fun `a fix kept for every time rewrites each caption before it is shown`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        val settings = AppSettings.default
        settings.wordFixes = listOf(WordFix("aval", "Avi"))
        pipeline.start(settings)
        engine.emit(token(UUID.randomUUID(), "I saw aval today", final = true))
        assertTrue(eventually { pipeline.segments.firstOrNull()?.isCommitted == true })
        assertEquals("I saw Avi today", pipeline.segments.single().text)
    }

    @Test
    fun `a saved fix cannot turn a repeated invented thanks into text the quiet-room guard lets through`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        val settings = AppSettings.default
        settings.wordFixes = listOf(WordFix("תודה", "Thanks"))
        pipeline.start(settings)
        repeat(4) {
            engine.emit(TranscriptToken(utteranceID = UUID.randomUUID(), text = "תודה.", isFinal = true, timestamp = 1.0))
        }
        engine.emit(TranscriptToken(utteranceID = UUID.randomUUID(), text = "מה שלומך היום?", isFinal = true, timestamp = 3.0))
        assertTrue(eventually { pipeline.segments.map { it.text } == listOf("Thanks.", "מה שלומך היום?") })
    }

    @Test
    fun `a listed name that is also the word for singing shows each time it is called once it is listed mid-conversation`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        val settings = AppSettings.default
        settings.keywordAlerts = emptyList()
        pipeline.start(settings)
        val call = { text: String ->
            engine.emit(TranscriptToken(utteranceID = UUID.randomUUID(), text = text, isFinal = true, timestamp = 1.0, voicedChunks = 6))
        }
        call("שירה, שירה!")
        call("מישהו בבית?")
        assertTrue(eventually { pipeline.segments.map { it.text } == listOf("מישהו בבית?") })
        pipeline.setVocabulary(listOf("שירה"))
        call("שירה, שירה!")
        call("שירה!")
        assertTrue(eventually { pipeline.segments.map { it.text } == listOf("מישהו בבית?", "שירה, שירה!", "שירה!") })
    }

    @Test
    fun `a listed name that is also the word for singing sets off its alert when it is called twice`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        val settings = AppSettings.default
        settings.keywordAlerts = listOf(KeywordAlert(phrase = "שירה"))
        pipeline.start(settings)
        val id = UUID.randomUUID()
        engine.emit(TranscriptToken(utteranceID = id, text = "שירה, שירה!", isFinal = true, timestamp = 1.0, voicedChunks = 6))
        assertTrue(eventually { pipeline.keywordHits.isNotEmpty() })
        assertEquals(id, pipeline.keywordHits.first().segmentID)
    }

    @Test
    fun `a saved fix that rewrites a clearly voiced repeated thanks keeps its voice count, so the line still shows`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        val settings = AppSettings.default
        settings.wordFixes = listOf(WordFix("תודה", "Thanks"))
        pipeline.start(settings)
        engine.emit(TranscriptToken(utteranceID = UUID.randomUUID(), text = "תודה, תודה!", isFinal = true, timestamp = 1.0, voicedChunks = 5))
        engine.emit(TranscriptToken(utteranceID = UUID.randomUUID(), text = "מה שלומך היום?", isFinal = true, timestamp = 2.0))
        assertTrue(eventually { pipeline.segments.map { it.text } == listOf("Thanks, Thanks!", "מה שלומך היום?") })
    }

    @Test
    fun `a hand correction reads the line as it is now, survives the engine's later text, and moves the keyword highlight`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine), now = { 1_001.0 })
        val settings = AppSettings.default
        settings.keywordAlerts = listOf(KeywordAlert(phrase = "Avi"))
        pipeline.start(settings)
        val id = UUID.randomUUID()
        val open = UUID.randomUUID()
        engine.emit(token(id, "I saw aval", at = 1_000.0))
        engine.emit(token(open, "and aval again", at = 1_001.0))
        assertTrue(eventually { pipeline.segments.size == 2 })
        assertNull(pipeline.correctWord(open, WordFix("aval", "Avi")))
        pipeline.commitStaleSegments(now = 1_000_000.0)
        assertTrue(pipeline.segments[0].isCommitted)
        assertFalse(id in pipeline.keywordHitSegmentIDs)
        assertEquals("I saw Avi", pipeline.correctWord(id, WordFix("aval", "Avi")))
        assertEquals("I saw Avi", pipeline.segments[0].text)
        assertTrue(id in pipeline.keywordHitSegmentIDs)
        engine.emit(token(id, "I saw aval today", final = true, at = 1_002.0))
        assertTrue(eventually { pipeline.segments[0].text == "I saw Avi today" })
    }

    @Test
    fun `lines seeded for screenshots take a hand fix as heard ones do, and only those lines`() = runTest {
        val (pipeline, _, _) = makePipeline()
        val id = UUID.randomUUID()
        val line = TranscriptSegment(id = id, text = "I spoke with Shera yesterday", isCommitted = true, speakerClusterID = 0, startTimestamp = 0.0, lastUpdateTimestamp = 0.0)
        pipeline.seedLinesForScreenshots(listOf(line))
        assertEquals(1, pipeline.committedLineCount)
        assertEquals("I spoke with Shira yesterday", pipeline.correctWord(id, WordFix("Shera", "Shira")))
        assertEquals("I spoke with Shira yesterday", pipeline.segments.single().text)
        assertNull(pipeline.correctWord(UUID.randomUUID(), WordFix("Shira", "Shera")))
    }

    @Test fun tappedDosesSurviveRereading() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine), now = { 1_001.0 })
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()
        engine.emit(token(id, "Take 2 then 2", at = 1_000.0))
        assertTrue(eventually { pipeline.segments.size == 1 })
        pipeline.commitStaleSegments(now = 1_000_000.0)
        assertEquals("Take 2 then 1", pipeline.correctWord(id, WordFix("2", "1", 3..3)))
        assertEquals("Take 4 then 1", pipeline.correctWord(id, WordFix("2", "4", 1..1)))
        engine.emit(token(id, "Take 2 then 2 today", final = true, at = 1_002.0))
        assertTrue(eventually { pipeline.segments[0].text == "Take 4 then 1 today" })
    }

    @Test fun newestWordsAfterPause() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine), now = { 1_001.0 })
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()
        engine.emit(token(id, "take 2 now", at = 1_000.0))
        assertTrue(eventually { pipeline.segments.size == 1 })
        pipeline.commitStaleSegments(now = 1_000_000.0)
        val fix = WordFix("2", "5", 1..1)
        assertEquals("take 5 now", pipeline.correctWord(id, fix))
        val final = "do not take any now"
        engine.emit(token(id, final, final = true, at = 1_002.0))
        val updated = eventually { pipeline.segments.firstOrNull()?.text == "do not take any now" }
        val lines = pipeline.segments
        val dir = File(System.getProperty("java.io.tmpdir"), "split-$id")
        try {
            val store = TranscriptHistoryStore(dir)
            val record = TranscriptSessionRecord(
                id = id, startedAt = 100.0, endedAt = 200.0, engine = whisper, modelVariant = null,
                inputName = "Mic", segments = lines.map {
                    SavedSegment(it.id, it.text, null, it.speakerClusterID, it.startTimestamp, it.isCommitted)
                },
            )
            assertTrue(store.save(record))
            val saved = assertNotNull(store.load(id)).segments
            assertEquals(listOf("do not take any now"), saved.map { it.text })
            assertTrue(updated)
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test fun nestedDoseLeavesTimeAlone() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine), now = { 1_001.0 })
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()
        engine.emit(token(id, "take 2 now", at = 1_000.0))
        assertTrue(eventually { pipeline.segments.size == 1 })
        pipeline.commitStaleSegments(now = 1_000_000.0)
        assertEquals("take 5 mg now", pipeline.correctWord(id, WordFix("2", "5 mg", 1..1)))
        assertEquals("take 7 mg now", pipeline.correctWord(id, WordFix("5", "7", 1..1)))
        engine.emit(token(id, "take 2 at 5 now", final = true, at = 1_002.0))
        assertTrue(eventually { pipeline.segments[0].text == "take 2 at 5 now" })
    }

    @Test fun tappedDosesMoveWithTheWords() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine), now = { 1_001.0 })
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()
        engine.emit(token(id, "Take 2 then 2", at = 1_000.0))
        assertTrue(eventually { pipeline.segments.size == 1 })
        pipeline.commitStaleSegments(now = 1_000_000.0)
        assertEquals("Take 2 then 1", pipeline.correctWord(id, WordFix("2", "1", 3..3)))
        assertEquals("Take 4 then 1", pipeline.correctWord(id, WordFix("2", "4", 1..1)))
        engine.emit(token(id, "Please Take 2 then 2 today", final = true, at = 1_002.0))
        assertTrue(eventually { pipeline.segments[0].text == "Please Take 4 then 1 today" })
    }

    @Test
    fun `a second hand correction on a line keeps the first one working when the engine rewrites the line`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine), now = { 1_001.0 })
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()
        engine.emit(token(id, "I saw aval", at = 1_000.0))
        assertTrue(eventually { pipeline.segments.size == 1 })
        pipeline.commitStaleSegments(now = 1_000_000.0)
        assertEquals("I saw Avi", pipeline.correctWord(id, WordFix("aval", "Avi")))
        assertEquals("I saw Avy", pipeline.correctWord(id, WordFix("Avi", "Avy")))
        engine.emit(token(id, "I saw aval today", final = true, at = 1_002.0))
        assertTrue(eventually { pipeline.segments[0].text == "I saw Avy today" })
    }

    // History's Fix a word keeps the words the line had when it opened, and
    // the engine can rewrite the line before the fix reaches it. A fix that
    // then found nothing to change came back as the line's text, which
    // History took as a line the screen had fixed: the dialog closed as done
    // and the fix was kept for next time.
    @Test
    fun `a hand correction of a word the engine already took out of the line changes nothing and says so`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine), now = { 1_001.0 })
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()
        engine.emit(token(id, "I saw aval", at = 1_000.0))
        assertTrue(eventually { pipeline.segments.size == 1 })
        pipeline.commitStaleSegments(now = 1_000_000.0)
        engine.emit(token(id, "I saw Avi today", final = true, at = 1_002.0))
        assertTrue(eventually { pipeline.segments[0].text == "I saw Avi today" })
        assertTrue(pipeline.segments[0].isCommitted)

        assertNull(pipeline.correctWord(id, WordFix("aval", "Avi")))
        assertEquals("I saw Avi today", pipeline.segments[0].text)
    }

    @Test
    fun `a line rewritten by hand in History moves its keyword highlight`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        val settings = AppSettings.default
        settings.keywordAlerts = listOf(KeywordAlert(phrase = "Avi"))
        pipeline.start(settings)
        val id = UUID.randomUUID()
        engine.emit(token(id, "I saw aval", final = true))
        assertTrue(eventually { pipeline.segments.firstOrNull()?.isCommitted == true })
        assertFalse(id in pipeline.keywordHitSegmentIDs)
        assertTrue(pipeline.replaceText(id, "I saw Avi"))
        assertTrue(id in pipeline.keywordHitSegmentIDs)
        assertTrue(pipeline.replaceText(id, "I saw nobody"))
        assertFalse(id in pipeline.keywordHitSegmentIDs)
    }

    @Test
    fun `a phrase fix keeps the doubt mark on the words written in place of the doubtful one`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        val settings = AppSettings.default
        settings.wordFixes = listOf(WordFix("New York", "NYC"))
        pipeline.start(settings)
        engine.emit(TranscriptToken(utteranceID = UUID.randomUUID(), text = "I love New York and York", isFinal = true, timestamp = 1.0, uncertainWords = listOf("York")))
        assertTrue(eventually { pipeline.segments.firstOrNull()?.isCommitted == true })
        assertEquals("I love NYC and York", pipeline.segments.single().text)
        val line = pipeline.segments.single()
        assertEquals(listOf("NYC"), UncertainWords.ranges(line.text, line.uncertainWords).map { line.text.substring(it.start, it.endExclusive) })
    }

    @Test
    fun `the last sound heard is kept in memory for a marked problem, and forgotten when captions stop`() = runTest {
        val audio = FakeAudioCapturer()
        val (pipeline, _, _) = makePipeline(audio = audio, engines = mapOf(whisper to FakeEngine()))
        pipeline.start(AppSettings.default)
        assertTrue(eventually { pipeline.phase == PipelinePhase.Listening })
        audio.push(floatArrayOf(0.25f, -0.5f, 0.75f))
        assertTrue(eventually { pipeline.recentAudioSamples.contentEquals(floatArrayOf(0.25f, -0.5f, 0.75f)) })
        pipeline.stop()
        assertTrue(pipeline.recentAudioSamples.isEmpty())
    }

    @Test
    fun `sound heard before the next conversation began stays out of a problem marked in it, which gets what is heard after`() = runTest {
        val audio = FakeAudioCapturer()
        val (pipeline, _, _) = makePipeline(audio = audio, engines = mapOf(whisper to FakeEngine()))
        pipeline.start(AppSettings.default)
        assertTrue(eventually { pipeline.phase == PipelinePhase.Listening })
        audio.push(floatArrayOf(0.25f, -0.5f, 0.75f))
        assertTrue(eventually { pipeline.recentAudioSamples.contentEquals(floatArrayOf(0.25f, -0.5f, 0.75f)) })
        pipeline.forgetRecentSound()
        assertTrue(pipeline.recentAudioSamples.isEmpty())
        audio.push(floatArrayOf(0.125f, 0.5f))
        assertTrue(eventually { pipeline.recentAudioSamples.contentEquals(floatArrayOf(0.125f, 0.5f)) })
        pipeline.stop()
    }

    @Test
    fun `sound heard while the voice reader works on a voice is kept at once, for a marked problem and the home computer's replay`() = runTest {
        val audio = FakeAudioCapturer()
        val embedder = GatedEmbedder()
        val pipeline = captionPipeline(
            audio = audio,
            engineFactory = { FakeEngine() },
            embedder = embedder,
            recovery = AutoRecoveryPolicy.disabled(),
            now = { 1_000.0 },
            embedderContext = Dispatchers.Default,
        )
        pipeline.start(AppSettings.default)
        assertTrue(eventually { pipeline.phase == PipelinePhase.Listening })
        audio.push(FloatArray(24_000) { 0.5f })
        assertTrue(eventuallyInRealTime { embedder.callsStarted == 1 })
        try {
            audio.push(floatArrayOf(0.25f, -0.5f, 0.75f))
            assertTrue(eventually(2.seconds) { pipeline.recentAudioSamples.size == 24_003 })
            assertEquals(listOf(0.25f, -0.5f, 0.75f), pipeline.recentAudioSamples.takeLast(3))
        } finally {
            embedder.release()
            pipeline.stop()
        }
    }

    @Test
    fun `only the last 30 seconds of sound are kept, as the troubleshooting guide tells her`() = runTest {
        val audio = FakeAudioCapturer()
        val (pipeline, _, _) = makePipeline(audio = audio, engines = mapOf(whisper to FakeEngine()))
        pipeline.start(AppSettings.default)
        assertTrue(eventually { pipeline.phase == PipelinePhase.Listening })
        for (second in 0 until 31) {
            audio.push(FloatArray(16_000) { second.toFloat() / 1_000 })
        }
        assertTrue(eventually { pipeline.recentAudioSamples.lastOrNull() == 30f / 1_000 })
        val kept = pipeline.recentAudioSamples
        assertEquals(30 * 16_000, kept.size)
        assertEquals(1f / 1_000, kept.firstOrNull())
        pipeline.stop()
        val root = File(System.getProperty("ozen.fixtures")).parentFile.parentFile
        val guide = File(root, "docs/troubleshooting.md").readText()
        assertTrue(guide.contains("keeps the last ${kept.size / 16_000} seconds of sound"))
    }

    @Test
    fun `the report's noise floor and margin are the voice detector's own, in decibels`() = runTest {
        val audio = FakeAudioCapturer()
        val (pipeline, _, _) = makePipeline(audio = audio, engines = mapOf(whisper to FakeEngine()))
        pipeline.start(AppSettings.default)
        assertTrue(eventually { pipeline.phase == PipelinePhase.Listening })
        val chunk = FloatArray(688) { 0.003f }
        val detector = EnergyVoiceDetector()
        detector.isSpeech(chunk)
        audio.push(chunk)
        assertTrue(eventually { pipeline.stats.noiseFloorDecibels != null })
        val floor = assertNotNull(pipeline.stats.noiseFloorDecibels)
        val margin = assertNotNull(pipeline.stats.noiseMarginDecibels)
        assertTrue(abs(floor - (20f * log10(detector.noiseFloor)).toDouble()) < 0.01)
        assertTrue(abs(margin - (20f * log10(detector.currentNoiseFloorRatio)).toDouble()) < 0.01)
        // A new session starts at the cautious margin, about 8 dB.
        assertTrue(abs(margin - 8) < 0.1)
        pipeline.stop()
    }

    @Test
    fun `tokens become segments - the same utterance updates in place, final commits it`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.emit(token(id, "שלום"))
        assertTrue(eventually { pipeline.segments.size == 1 })
        engine.emit(token(id, "שלום סבתא"))
        assertTrue(eventually { pipeline.segments.firstOrNull()?.text == "שלום סבתא" })
        assertEquals(false, pipeline.segments.firstOrNull()?.isCommitted)

        engine.emit(token(id, "שלום סבתא", final = true))
        assertTrue(eventually { pipeline.segments.firstOrNull()?.isCommitted == true })
        assertEquals(1, pipeline.segments.size)
        assertEquals(3, pipeline.stats.tokensReceived)
        assertEquals(1, pipeline.stats.segmentsCommitted)
        assertEquals(1, pipeline.committedLineCount)
    }

    @Test
    fun `a segment the engine never finalizes is committed by the stale timer`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine), now = { 1_000.0 })
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()
        engine.emit(token(id, "מילה", at = 1_000.0))
        assertTrue(eventually { pipeline.segments.size == 1 })

        // Longer than the old 1.2 s threshold and longer than a Whisper
        // final pass takes: the line must still be open.
        pipeline.commitStaleSegments(now = 1_004.5)
        assertEquals(false, pipeline.segments.firstOrNull()?.isCommitted)
        assertTrue(pipeline.stats.hasOpenLine)

        pipeline.commitStaleSegments(now = 1_000 + CaptionStabilizer.DEFAULT_SILENCE_COMMIT_THRESHOLD + 0.5)
        assertEquals(true, pipeline.segments.firstOrNull()?.isCommitted)
        assertEquals(1, pipeline.stats.segmentsCommitted)
        assertFalse(pipeline.stats.hasOpenLine)
    }

    @Test
    fun `a busy decoder does not move a pending voice check past its usual deadline`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        val settings = AppSettings.default
        settings.speakerProfiles = listOf(SpeakerProfile(name = "Reader", embedding = floatArrayOf(1f, 0f, 0f), hidden = true))
        pipeline.start(settings)
        engine.undecodedSpeech = true
        engine.emit(token(UUID.randomUUID(), "Tomorrow at ten"))
        assertTrue(eventually { pipeline.stats.tokensReceived == 1 })
        assertTrue(pipeline.segments.isEmpty())
        pipeline.commitStaleSegments(now = 1_000 + CaptionStabilizer.DEFAULT_SILENCE_COMMIT_THRESHOLD)
        assertTrue(pipeline.segments.single().isProvisionalCommit)
    }

    @Test
    fun `while listening, the stale timer commits such a line by itself`() = runTest {
        val engine = FakeEngine()
        val clock = TestClock()
        val (pipeline, _, _) = makePipeline(
            engines = mapOf(whisper to engine),
            audioWatchdog = AudioStallWatchdog.disabled,
            now = { clock.now },
        )
        pipeline.start(AppSettings.default)
        engine.emit(token(UUID.randomUUID(), "מילה", at = clock.now))
        assertTrue(eventually { pipeline.segments.size == 1 })
        clock.advance(CaptionStabilizer.DEFAULT_SILENCE_COMMIT_THRESHOLD + 0.5)
        assertTrue(eventually { pipeline.segments.firstOrNull()?.isCommitted == true })
        assertTrue(pipeline.phase.isListening)
    }

    private suspend fun TestScope.busyPreviewAtEightSeconds(engine: FakeEngine, makeBusy: FakeEngine.() -> Unit): CaptionPipeline {
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)
        engine.emit(token(UUID.randomUUID(), "מילה"))
        assertTrue(eventually { pipeline.segments.size == 1 })
        engine.makeBusy()
        pipeline.commitStaleSegments(now = 1_008.0)
        assertFalse(pipeline.segments.single().isCommitted)
        return pipeline
    }

    @Test
    fun `a preview waiting on undecoded speech can be committed as soon as the speech is decoded`() = runTest {
        val engine = FakeEngine()
        val pipeline = busyPreviewAtEightSeconds(engine) { undecodedSpeech = true }
        engine.undecodedSpeech = false
        pipeline.commitStaleSegments(now = 1_008.0)
        assertTrue(pipeline.segments.single().isCommitted)
    }

    @Test
    fun `a preview waiting on an unhandled final can be committed as soon as the final is handled`() = runTest {
        val engine = FakeEngine()
        val pipeline = busyPreviewAtEightSeconds(engine) { countFinalWithoutDelivering() }
        // Already counted; an empty final handles it without finishing or adding a line.
        engine.emit(token(UUID.randomUUID(), "", final = true), counted = false)
        assertTrue(eventually { pipeline.stats.tokensReceived == 2 })
        assertFalse(pipeline.segments.single().isCommitted)
        pipeline.commitStaleSegments(now = 1_008.0)
        assertTrue(pipeline.segments.single().isCommitted)
    }

    @Test
    fun `undecoded speech that stays stuck does not keep a preview open past two silence thresholds`() = runTest {
        val pipeline = busyPreviewAtEightSeconds(FakeEngine()) { undecodedSpeech = true }
        pipeline.commitStaleSegments(now = 1_000 + 2 * CaptionStabilizer.DEFAULT_SILENCE_COMMIT_THRESHOLD)
        assertTrue(pipeline.segments.single().isProvisionalCommit)
    }

    @Test
    fun `a final that is never handled does not keep a preview open past two silence thresholds`() = runTest {
        val pipeline = busyPreviewAtEightSeconds(FakeEngine()) { countFinalWithoutDelivering() }
        pipeline.commitStaleSegments(now = 1_000 + 2 * CaptionStabilizer.DEFAULT_SILENCE_COMMIT_THRESHOLD)
        assertTrue(pipeline.segments.single().isProvisionalCommit)
    }

    @Test
    fun `a live update, a pause, then the engine's final - the line stays open until the final arrives`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine), now = { 1_000.0 })
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()
        engine.emit(token(id, "מה שלו", at = 1_000.0))
        assertTrue(eventually { pipeline.segments.size == 1 })

        // A 1 s pause ends the utterance and the careful final pass takes
        // ~1 s more on a phone; the stale timer ticks in between.
        pipeline.commitStaleSegments(now = 1_002.2)
        assertEquals(false, pipeline.segments.firstOrNull()?.isCommitted)

        engine.emit(token(id, "מה שלומך?", final = true, at = 1_002.3))
        assertTrue(eventually { pipeline.segments.firstOrNull()?.isCommitted == true })
        assertEquals("מה שלומך?", pipeline.segments.firstOrNull()?.text)
        assertEquals(1, pipeline.stats.segmentsCommitted)
    }

    @Test
    fun `a slow engine's final after the safety net closed its line wakes the screen reader again, yet the line is counted once`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine), now = { 1_000.0 })
        pipeline.start(AppSettings.default)
        val wait = CaptionStabilizer.DEFAULT_SILENCE_COMMIT_THRESHOLD + 0.5

        // The final comes straight after the guess, with a word changed:
        // VoiceOver read the guess, so it has to hear of the correction
        // now, not with whatever line finishes next.
        val corrected = UUID.randomUUID()
        engine.emit(token(corrected, "מה שלו", at = 1_000.0))
        assertTrue(eventually { pipeline.segments.size == 1 })
        pipeline.commitStaleSegments(now = 1_000 + wait)
        assertEquals(1, pipeline.committedLineCount)
        engine.emit(token(corrected, "מה שלומך?", final = true, at = 1_008.0))
        assertTrue(eventually { pipeline.segments.firstOrNull()?.isSettled == true })
        assertEquals(2, pipeline.committedLineCount)
        assertEquals(1, pipeline.stats.segmentsCommitted)

        // Reopened by a live pass, closed by the safety net again, then
        // finished: still one line.
        val reopened = UUID.randomUUID()
        engine.emit(token(reopened, "ביום", at = 1_010.0))
        assertTrue(eventually { pipeline.segments.size == 2 })
        pipeline.commitStaleSegments(now = 1_010 + wait)
        engine.emit(token(reopened, "ביום שלישי", at = 1_018.0))
        assertTrue(eventually { pipeline.segments.lastOrNull()?.text == "ביום שלישי" })
        assertEquals(false, pipeline.segments.lastOrNull()?.isCommitted)
        pipeline.commitStaleSegments(now = 1_018 + wait)
        assertEquals(4, pipeline.committedLineCount)
        engine.emit(token(reopened, "ביום שלישי בבוקר", final = true, at = 1_026.0))
        assertTrue(eventually { pipeline.segments.lastOrNull()?.isSettled == true })
        assertEquals(5, pipeline.committedLineCount)
        assertEquals(2, pipeline.stats.segmentsCommitted)
    }

    @Test
    fun `a slow embedding names the line that was being said, not one that started meanwhile`() = runTest {
        val engine = FakeEngine()
        val audio = FakeAudioCapturer()
        val embedder = GatedEmbedder()
        val pipeline = captionPipeline(
            audio = audio,
            engineFactory = { engine },
            embedder = embedder,
            recovery = AutoRecoveryPolicy.disabled(),
            now = { 1_000.0 },
            embedderContext = Dispatchers.Default,
        )
        pipeline.start(AppSettings.default)

        val first = UUID.randomUUID()
        engine.emit(token(first, "שלום"))
        assertTrue(eventually { pipeline.segments.size == 1 })
        audio.push(FloatArray(24_000) { 0.5f })
        assertTrue(eventuallyInRealTime { embedder.callsStarted == 1 })

        val second = UUID.randomUUID()
        engine.emit(token(first, "שלום", final = true))
        engine.emit(token(second, "מה נשמע"))
        assertTrue(eventually { pipeline.segments.size == 2 })
        embedder.release()

        assertTrue(eventuallyInRealTime { pipeline.segments.firstOrNull()?.speakerClusterID != null })
        assertNull(pipeline.segments.lastOrNull()?.speakerClusterID)
    }

    @Test
    fun `deleting one of two saved prints under a name stops only that print naming anyone`() = runTest {
        val (pipeline, _, _) = makePipeline()
        val good = SpeakerProfile(name = "Savta", embedding = floatArrayOf(1f, 0f, 0f))
        val wrong = SpeakerProfile(name = "Savta", embedding = floatArrayOf(0f, 1f, 0f))
        pipeline.enroll(good)
        pipeline.enroll(wrong)
        pipeline.forgetProfile(wrong.id)
        assertEquals(1, pipeline.speakerClusters.count { it.name == "Savta" })
        assertContentEquals(floatArrayOf(1f, 0f, 0f), pipeline.speakerClusters.firstOrNull { it.name == "Savta" }?.centroid)
    }

    @Test
    fun `audio windows are embedded and the pending utterance gets a speaker cluster`() = runTest {
        val engine = FakeEngine()
        val (pipeline, audio, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)

        val id = UUID.randomUUID()
        engine.emit(token(id, "מי מדבר"))
        assertTrue(eventually { pipeline.segments.size == 1 })

        // 1.5 s at 16 kHz is the embedding window; one positive-led window
        // is "speaker A".
        audio.push(FloatArray(24_000) { 0.5f })
        assertTrue(eventually { pipeline.segments.firstOrNull()?.speakerClusterID != null })
        assertEquals(1, pipeline.speakerClusters.size)
        assertEquals(1, pipeline.stats.speakerClustersOpened)
        assertEquals(1.5, pipeline.stats.audioSecondsReceived)

        // A different voice on the next utterance opens a second cluster.
        val id2 = UUID.randomUUID()
        engine.emit(token(id, "מי מדבר", final = true))
        engine.emit(token(id2, "אני"))
        assertTrue(eventually { pipeline.segments.size == 2 })
        audio.push(FloatArray(24_000) { -0.5f })
        assertTrue(eventually { pipeline.segments.lastOrNull()?.speakerClusterID == 1 })
        assertEquals(2, pipeline.speakerClusters.size)
        assertTrue(pipeline.displayName(pipeline.segments[0]) != pipeline.displayName(pipeline.segments[1]))
    }

    @Test
    fun `clearing the captions starts the voices over - an unnamed voice is new again, named people stay`() = runTest {
        val engine = FakeEngine()
        val (pipeline, audio, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.enroll(SpeakerProfile(name = "דנה", embedding = floatArrayOf(0f, 1f, 0f)))
        pipeline.start(AppSettings.default)
        engine.emit(token(UUID.randomUUID(), "מי מדבר"))
        assertTrue(eventually { pipeline.segments.size == 1 })
        audio.push(FloatArray(24_000) { 0.5f })
        assertTrue(eventually { pipeline.speakerClusters.size == 2 })

        pipeline.clearTranscript()
        assertEquals(listOf<String?>("דנה"), pipeline.speakerClusters.map { it.name })
    }

    @Test
    fun `a speaker found while a line is being written stays on it when the line is closed after a pause`() = runTest {
        val engine = FakeEngine()
        val (pipeline, audio, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)

        engine.emit(token(UUID.randomUUID(), "מי מדבר"))
        assertTrue(eventually { pipeline.segments.size == 1 })
        audio.push(FloatArray(24_000) { 0.5f })
        assertTrue(eventually { pipeline.segments.firstOrNull()?.speakerClusterID != null })

        pipeline.commitStaleSegments(now = System.currentTimeMillis() / 1000.0 + 3_600)
        assertEquals(true, pipeline.segments.firstOrNull()?.isCommitted)
        assertNotNull(pipeline.segments.firstOrNull()?.speakerClusterID)
    }

    @Test
    fun `a custom embedder's own recommended threshold is used at the untouched app default, not CAM++'s`() = runTest {
        class ThresholdTestEmbedder : SpeakerEmbedding {
            override val recommendedSimilarityThreshold: Float = 0.75f

            override fun embed(samples: FloatArray, sampleRate: Double): FloatArray? {
                if (samples.isEmpty()) return null
                // Cosine similarity of exactly 0.6 to each other: below this
                // embedder's own 0.75, but above CAM++'s 0.45 default.
                return if (samples[0] > 0) floatArrayOf(1f, 0f) else floatArrayOf(0.6f, 0.8f)
            }
        }
        val engine = FakeEngine()
        val audio = FakeAudioCapturer()
        // The lines' clock, as in makePipeline: on the real clock a line
        // stamped 1,000 is long stale, and the next tick closed it before
        // the voice windows could name it.
        val pipeline = captionPipeline(
            audio = audio,
            engineFactory = { engine },
            embedder = ThresholdTestEmbedder(),
            recovery = AutoRecoveryPolicy.disabled(),
            now = { 1_000.0 },
        )
        pipeline.start(AppSettings.default)

        val id = UUID.randomUUID()
        engine.emit(token(id, "מי מדבר"))
        assertTrue(eventually { pipeline.segments.size == 1 })
        audio.push(FloatArray(24_000) { 0.5f })
        assertTrue(eventually { pipeline.segments.firstOrNull()?.speakerClusterID != null })
        assertEquals(1, pipeline.speakerClusters.size)

        val id2 = UUID.randomUUID()
        engine.emit(token(id, "מי מדבר", final = true))
        engine.emit(token(id2, "אני"))
        assertTrue(eventually { pipeline.segments.size == 2 })
        // Below its own threshold but not by much: two windows of the new
        // voice make a speaker (a single one is held as a doubtful window).
        audio.push(FloatArray(24_000) { -0.5f })
        audio.push(FloatArray(24_000) { -0.5f })
        assertTrue(eventually { pipeline.segments.lastOrNull()?.speakerClusterID == 1 })
        assertEquals(2, pipeline.speakerClusters.size)
    }

    @Test
    fun `naming a speaker returns the centroid for persistence and renames the cluster`() = runTest {
        val engine = FakeEngine()
        val (pipeline, audio, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()
        engine.emit(token(id, "היי"))
        assertTrue(eventually { pipeline.segments.size == 1 })
        audio.push(FloatArray(24_000) { 0.5f })
        assertTrue(eventually { pipeline.segments.firstOrNull()?.speakerClusterID != null })

        val centroid = pipeline.nameSpeaker(pipeline.segments[0], "סבתא")
        assertContentEquals(floatArrayOf(1f, 0f, 0f), centroid)
        assertEquals("סבתא", pipeline.displayName(pipeline.segments[0]))
    }

    @Test
    fun `a line whose voice the phone has let go is known to have none, and one it still has is not`() = runTest {
        val engine = FakeEngine()
        val (pipeline, audio, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)
        engine.emit(token(UUID.randomUUID(), "hello"))
        assertTrue(eventually { pipeline.segments.size == 1 })
        audio.push(FloatArray(24_000) { 0.5f })
        assertTrue(eventually { pipeline.segments.firstOrNull()?.speakerClusterID != null })

        assertTrue(pipeline.hasVoice(pipeline.segments[0]))
        assertFalse(pipeline.hasVoice(pipeline.segments[0].copy(speakerClusterID = 9_999)))
        assertFalse(pipeline.hasVoice(pipeline.segments[0].copy(speakerClusterID = null)))
    }

    @Test
    fun `a line corrected to another known person leaves the first person's voice alone`() = runTest {
        val engine = FakeEngine()
        val (pipeline, audio, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.enroll(SpeakerProfile(name = "Dana", embedding = floatArrayOf(1f, 0f, 0f)))
        pipeline.enroll(SpeakerProfile(name = "Yossi", embedding = floatArrayOf(0f, 1f, 0f)))
        pipeline.start(AppSettings.default)
        val first = UUID.randomUUID()
        engine.emit(token(first, "hello"))
        assertTrue(eventually { pipeline.segments.size == 1 })
        audio.push(FloatArray(24_000) { 0.5f })
        assertTrue(eventually { pipeline.segments.firstOrNull()?.speakerClusterID != null })
        assertEquals("Dana", pipeline.displayName(pipeline.segments[0]))

        val print = pipeline.nameSpeaker(pipeline.segments[0], "Yossi")

        assertEquals("Yossi", pipeline.displayName(pipeline.segments[0]))
        assertContentEquals(floatArrayOf(1f, 0f, 0f), print)
        engine.emit(token(UUID.randomUUID(), "again"))
        assertTrue(eventually { pipeline.segments.size == 2 })
        audio.push(FloatArray(24_000) { 0.5f })
        assertTrue(eventually { pipeline.segments.lastOrNull()?.speakerClusterID != null })
        assertEquals("Dana", pipeline.displayName(pipeline.segments[1]))
        assertEquals(listOf("Dana", "Yossi"), pipeline.speakerClusters.mapNotNull { it.name }.sorted())
    }

    @Test
    fun `a short line that opened and finished while its voice was still being read gets that voice and can be named`() = runTest {
        val engine = FakeEngine()
        val audio = FakeAudioCapturer()
        val embedder = GatedEmbedder()
        val pipeline = captionPipeline(
            audio = audio,
            engineFactory = { engine },
            embedder = embedder,
            recovery = AutoRecoveryPolicy.disabled(),
            now = { 1_000.0 },
            embedderContext = Dispatchers.Default,
        )
        pipeline.start(AppSettings.default)
        audio.push(FloatArray(24_000) { 0.5f })
        assertTrue(eventuallyInRealTime { embedder.callsStarted == 1 })
        try {
            engine.emit(token(UUID.randomUUID(), "hello", final = true))
            assertTrue(eventually { pipeline.segments.size == 1 && pipeline.segments[0].isCommitted })
            assertNull(pipeline.segments[0].speakerClusterID)
        } finally {
            embedder.release()
        }
        assertTrue(eventuallyInRealTime { pipeline.segments[0].speakerClusterID != null })
        val print = pipeline.nameSpeaker(pipeline.segments[0], "Moshe")

        assertContentEquals(floatArrayOf(1f, 0f, 0f), print)
        assertEquals("Moshe", pipeline.displayName(pipeline.segments[0]))
        pipeline.stop()
    }

    @Test
    fun `a short interjection that never opened a line does not name the next speaker's line`() = runTest {
        val engine = FakeEngine()
        val audio = FakeAudioCapturer()
        val embedder = GatedEmbedder()
        val pipeline = captionPipeline(
            audio = audio,
            engineFactory = { engine },
            embedder = embedder,
            recovery = AutoRecoveryPolicy.disabled(),
            now = { 1_000.0 },
            embedderContext = Dispatchers.Default,
        )
        pipeline.start(AppSettings.default)
        try {
            audio.push(FloatArray(24_000) { 0.5f })
            assertTrue(eventuallyInRealTime { embedder.callsStarted == 1 })
            engine.emit(token(UUID.randomUUID(), "hello there"))
            assertTrue(eventually { pipeline.segments.size == 1 })
            audio.push(FloatArray(24_000) { -0.5f })
            embedder.release()
            assertTrue(eventuallyInRealTime { embedder.callsStarted == 2 })
            embedder.release()
            assertTrue(eventuallyInRealTime { pipeline.speakerClusters.size == 2 })
            audio.push(FloatArray(24_000) { -0.5f })
            assertTrue(eventuallyInRealTime { embedder.callsStarted == 3 })
            embedder.release()
            assertTrue(eventuallyInRealTime { pipeline.segments[0].speakerClusterID != null })

            val print = pipeline.nameSpeaker(pipeline.segments[0], "Dana")

            assertContentEquals(floatArrayOf(0f, 1f, 0f), print)
        } finally {
            embedder.release()
            pipeline.stop()
        }
    }

    @Test
    fun `a voice given to a line that opened while it was being read is not also kept for the next line`() = runTest {
        val engine = FakeEngine()
        val audio = FakeAudioCapturer()
        val embedder = GatedEmbedder()
        val pipeline = captionPipeline(
            audio = audio,
            engineFactory = { engine },
            embedder = embedder,
            recovery = AutoRecoveryPolicy.disabled(),
            now = { 1_000.0 },
            embedderContext = Dispatchers.Default,
        )
        pipeline.start(AppSettings.default)
        try {
            audio.push(FloatArray(24_000) { 0.5f })
            assertTrue(eventuallyInRealTime { embedder.callsStarted == 1 })
            embedder.release()
            assertTrue(eventuallyInRealTime { pipeline.speakerClusters.size == 1 })

            audio.push(FloatArray(24_000) { -0.5f })
            assertTrue(eventuallyInRealTime { embedder.callsStarted == 2 })
            engine.emit(TranscriptToken(utteranceID = UUID.randomUUID(), text = "hello", isFinal = true, timestamp = 1_000.0, startsNewSpeakerTurn = true))
            assertTrue(eventually { pipeline.segments.size == 1 && pipeline.segments[0].isCommitted })
            embedder.release()
            assertTrue(eventuallyInRealTime { pipeline.segments[0].speakerClusterID != null })
            assertEquals(2, pipeline.speakerClusters.size)

            engine.emit(token(UUID.randomUUID(), "again"))
            assertTrue(eventually { pipeline.segments.size == 2 })
            assertNull(pipeline.segments[1].speakerClusterID)
        } finally {
            embedder.release()
            pipeline.stop()
        }
    }

    @Test
    fun `a speaker corrected on a line still being spoken stays corrected as it grows`() = runTest {
        val engine = FakeEngine()
        val (pipeline, audio, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.enroll(SpeakerProfile(name = "Dana", embedding = floatArrayOf(1f, 0f, 0f)))
        pipeline.enroll(SpeakerProfile(name = "Yossi", embedding = floatArrayOf(0f, 1f, 0f)))
        pipeline.start(AppSettings.default)
        val line = UUID.randomUUID()
        engine.emit(token(line, "hello"))
        assertTrue(eventually { pipeline.segments.size == 1 })
        audio.push(FloatArray(24_000) { 0.5f })
        assertTrue(eventually { pipeline.segments.firstOrNull()?.speakerClusterID != null })
        assertEquals("Dana", pipeline.displayName(pipeline.segments[0]))

        pipeline.nameSpeaker(pipeline.segments[0], "Yossi")
        engine.emit(token(line, "hello there"))
        assertTrue(eventually { pipeline.segments[0].text.contains("there") })
        audio.push(FloatArray(24_000) { 0.5f })
        engine.emit(token(line, "hello there friend"))
        assertTrue(eventually { pipeline.segments[0].text.contains("friend") })

        assertEquals("Yossi", pipeline.displayName(pipeline.segments[0]))
    }

    @Test
    fun `fixing the spelling of a name renames that voice in place`() = runTest {
        val engine = FakeEngine()
        val (pipeline, audio, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.enroll(SpeakerProfile(name = "Dana", embedding = floatArrayOf(1f, 0f, 0f)))
        pipeline.start(AppSettings.default)
        engine.emit(token(UUID.randomUUID(), "hello"))
        assertTrue(eventually { pipeline.segments.size == 1 })
        audio.push(FloatArray(24_000) { 0.5f })
        assertTrue(eventually { pipeline.segments.firstOrNull()?.speakerClusterID != null })

        val print = pipeline.nameSpeaker(pipeline.segments[0], "Dahna")

        assertEquals("Dahna", pipeline.displayName(pipeline.segments[0]))
        assertEquals(listOf("Dahna"), pipeline.speakerClusters.mapNotNull { it.name })
        assertEquals(1f, print?.get(0))
    }

    private suspend fun TestScope.namingTwoKnownVoices(): Triple<CaptionPipeline, FakeEngine, FakeAudioCapturer> {
        val engine = FakeEngine()
        val (pipeline, audio, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.enroll(SpeakerProfile(name = "Dana", embedding = floatArrayOf(1f, 0f, 0f)))
        pipeline.enroll(SpeakerProfile(name = "Yossi", embedding = floatArrayOf(0f, 1f, 0f)))
        pipeline.start(AppSettings.default)
        return Triple(pipeline, engine, audio)
    }

    private suspend fun TestScope.heardLine(text: String, engine: FakeEngine, audio: FakeAudioCapturer, pipeline: CaptionPipeline, count: Int) {
        engine.emit(token(UUID.randomUUID(), text))
        assertTrue(eventually { pipeline.segments.size == count })
        audio.push(FloatArray(24_000) { 0.5f })
        assertTrue(eventually { pipeline.segments[count - 1].speakerClusterID != null })
    }

    @Test
    fun `a new name typed on a named voice's line opens a cluster from that line's own voice, as on the iPhone`() = runTest {
        val (pipeline, engine, audio) = namingTwoKnownVoices()
        heardLine("hello", engine, audio, pipeline, 1)

        val print = pipeline.nameSpeaker(pipeline.segments[0], "Moshe")
        heardLine("again", engine, audio, pipeline, 2)

        assertContentEquals(floatArrayOf(1f, 0f, 0f), print)
        assertEquals("Moshe", pipeline.displayName(pipeline.segments[0]))
        assertEquals("Dana", pipeline.displayName(pipeline.segments[1]))
        assertEquals(1, pipeline.speakerClusters.count { it.name == "Dana" })
    }

    @Test
    fun `a name one letter away, given to this line only, moves the line and leaves the voice its name, as on the iPhone`() = runTest {
        val (pipeline, engine, audio) = namingTwoKnownVoices()
        heardLine("hello", engine, audio, pipeline, 1)
        assertTrue(pipeline.isRespelling("Dane", pipeline.segments[0]))

        val print = pipeline.nameSpeaker(pipeline.segments[0], "Dane", onlyThisLine = true)
        heardLine("again", engine, audio, pipeline, 2)

        assertContentEquals(floatArrayOf(1f, 0f, 0f), print)
        assertEquals("Dane", pipeline.displayName(pipeline.segments[0]))
        assertEquals("Dana", pipeline.displayName(pipeline.segments[1]))
        assertEquals(1, pipeline.speakerClusters.count { it.name == "Dana" })
    }

    @Test
    fun `fixing a spelling on a named voice's line still renames that voice everywhere, as on the iPhone`() = runTest {
        val (pipeline, engine, audio) = namingTwoKnownVoices()
        heardLine("hello", engine, audio, pipeline, 1)

        pipeline.nameSpeaker(pipeline.segments[0], "Dane")
        heardLine("again", engine, audio, pipeline, 2)

        assertEquals("Dane", pipeline.displayName(pipeline.segments[0]))
        assertEquals("Dane", pipeline.displayName(pipeline.segments[1]))
        assertFalse(pipeline.speakerClusters.any { it.name == "Dana" })
    }

    @Test
    fun `a name is a spelling fix only when it is close to the voice's own name and nobody else has it`() = runTest {
        val (pipeline, engine, audio) = namingTwoKnownVoices()
        heardLine("hello", engine, audio, pipeline, 1)
        val line = pipeline.segments[0]

        assertTrue(pipeline.isRespelling("Dana", line))
        assertTrue(pipeline.isRespelling("dane", line))
        assertFalse(pipeline.isRespelling("Moshe", line))
        assertFalse(pipeline.isRespelling("Yossi", line))
        assertFalse(pipeline.isRespelling("Dana", line.copy(speakerClusterID = null)))
    }

    @Test
    fun `an enrolled profile names the matching voice from its first window`() = runTest {
        val engine = FakeEngine()
        val (pipeline, audio, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.enroll(SpeakerProfile(name = "דנה", embedding = floatArrayOf(1f, 0f, 0f)))
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()
        engine.emit(token(id, "היי"))
        assertTrue(eventually { pipeline.segments.size == 1 })
        audio.push(FloatArray(24_000) { 0.5f })
        assertTrue(eventually { pipeline.segments.firstOrNull()?.speakerClusterID != null })

        assertEquals("דנה", pipeline.displayName(pipeline.segments[0]))
        assertEquals(0, pipeline.stats.speakerClustersOpened)
    }

    @Test
    fun `with no voice model to compare against, no saved voice print is called out of date`() = runTest {
        class NoModel : SpeakerEmbedding {
            override fun embed(samples: FloatArray, sampleRate: Double): FloatArray? = null
        }
        val pipeline = captionPipeline(
            audio = FakeAudioCapturer(),
            engineFactory = { FakeEngine() },
            embedder = NoModel(),
            recovery = AutoRecoveryPolicy.disabled(),
        )
        assertTrue(pipeline.canRecognize(SpeakerProfile(name = "דנה", embedding = floatArrayOf(1f, 0f))))
    }

    @Test
    fun `a profile saved by a different, since-replaced embedder is not seeded as a phantom speaker`() = runTest {
        val engine = FakeEngine()
        val (pipeline, audio, _) = makePipeline(engines = mapOf(whisper to engine))
        // FakeEmbedder always returns length-3 vectors; this profile is
        // from a shorter, older embedder and can never match live speech.
        val old = SpeakerProfile(name = "דנה", embedding = floatArrayOf(1f, 0f))
        assertFalse(pipeline.canRecognize(old))
        assertTrue(pipeline.canRecognize(SpeakerProfile(name = "דנה", embedding = floatArrayOf(1f, 0f, 0f))))
        pipeline.enroll(old)
        assertTrue(pipeline.speakerClusters.isEmpty())

        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()
        engine.emit(token(id, "היי"))
        assertTrue(eventually { pipeline.segments.size == 1 })
        audio.push(FloatArray(24_000) { 0.5f })
        assertTrue(eventually { pipeline.segments.firstOrNull()?.speakerClusterID != null })

        assertTrue(pipeline.displayName(pipeline.segments[0]) != "דנה")
        assertEquals(1, pipeline.stats.speakerClustersOpened)
    }

    @Test
    fun `clearTranscript empties segments but keeps listening`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)
        engine.emit(token(UUID.randomUUID(), "x"))
        assertTrue(eventually { pipeline.segments.size == 1 })

        pipeline.clearTranscript()

        assertTrue(pipeline.segments.isEmpty())
        assertEquals(PipelinePhase.Listening, pipeline.phase)
    }

    @Test
    fun `a sentence still being said when the screen is cleared keeps the words said after the tap, without the cleared ones`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)
        val open = UUID.randomUUID()
        engine.emit(token(open, "את המספר של"))
        assertTrue(eventually { pipeline.segments.size == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "את המספר של הרופא"))
        engine.emit(token(open, "את המספר של הרופא שלך", final = true))
        engine.emit(token(UUID.randomUUID(), "שלום", final = true))
        assertTrue(eventually { pipeline.segments.size == 2 })
        assertEquals(listOf("הרופא שלך", "שלום"), pipeline.segments.map { it.text })
    }

    @Test
    fun `clearing twice in one sentence keeps neither cleared part and still shows what came after`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)
        val open = UUID.randomUUID()
        engine.emit(token(open, "את המספר של"))
        assertTrue(eventually { pipeline.segments.size == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "את המספר של הרופא"))
        assertTrue(eventually { pipeline.segments.map { it.text } == listOf("הרופא") })
        pipeline.clearTranscript()
        engine.emit(token(open, "את המספר של הרופא שלך", final = true))
        assertTrue(eventually { pipeline.segments.size == 1 })
        assertEquals(listOf("שלך"), pipeline.segments.map { it.text })
    }

    @Test
    fun `a second clear after the engine briefly sent a shorter version still keeps every cleared word away`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)
        val open = UUID.randomUUID()
        engine.emit(token(open, "את המספר של הרופא שלך"))
        assertTrue(eventually { pipeline.segments.size == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "את המספר של הרופא שלך מחר"))
        assertTrue(eventually { pipeline.segments.map { it.text } == listOf("מחר") })
        engine.emit(token(open, "את המספר של הרופא"))
        assertTrue(eventually { pipeline.stats.tokensReceived == 3 })
        assertEquals(listOf("מחר"), pipeline.segments.map { it.text })
        pipeline.clearTranscript()
        engine.emit(token(open, "את המספר של הרופא שלך מחר בבוקר", final = true))
        assertTrue(eventually { pipeline.segments.size == 1 })
        assertEquals(listOf("בבוקר"), pipeline.segments.map { it.text })
    }

    @Test
    fun `a cleared sentence the engine rewrites heavily comes back whole rather than losing what followed`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)
        val open = UUID.randomUUID()
        engine.emit(token(open, "את המספר של"))
        assertTrue(eventually { pipeline.segments.size == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "עם מספר שלו הרופא", final = true))
        assertTrue(eventually { pipeline.segments.size == 1 })
        assertEquals(listOf("עם מספר שלו הרופא"), pipeline.segments.map { it.text })
    }

    @Test
    fun `a finished line that turns out to be only cleared words still finishes what was shown after the tap, at once`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)
        val open = UUID.randomUUID()
        engine.emit(token(open, "את המספר של"))
        assertTrue(eventually { pipeline.segments.size == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "את המספר של הרופא שלך"))
        assertTrue(eventually { pipeline.segments.map { it.text } == listOf("הרופא שלך") })
        assertEquals(false, pipeline.segments.firstOrNull()?.isCommitted)
        engine.emit(token(open, "עם המספר של", final = true))
        assertTrue(eventually(within = 2.seconds) { pipeline.segments.firstOrNull()?.isCommitted == true })
        assertEquals(listOf("הרופא שלך"), pipeline.segments.map { it.text })
    }

    @Test
    fun `clearing again after a rewrite came back whole keeps it away, instead of counting the first cleared words twice`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)
        val open = UUID.randomUUID()
        engine.emit(token(open, "את המספר של"))
        assertTrue(eventually { pipeline.segments.size == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "עם מספר שלו הרופא"))
        assertTrue(eventually { pipeline.segments.map { it.text } == listOf("עם מספר שלו הרופא") })
        pipeline.clearTranscript()
        engine.emit(token(open, "עם מספר שלו הרופא שלך", final = true))
        assertTrue(eventually { pipeline.segments.size == 1 })
        assertEquals(listOf("שלך"), pipeline.segments.map { it.text })
    }

    @Test
    fun `a cleared sentence finished with a word written differently still keeps the cleared words away, and shows only what came after`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)
        val open = UUID.randomUUID()
        engine.emit(token(open, "אני צריך לקבוע תור לרופא עיניים"))
        assertTrue(eventually { pipeline.segments.size == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "אני צריכה לקבוע תור לרופא עיניים ביום שלישי", final = true))
        assertTrue(eventually { pipeline.segments.size == 1 })
        assertEquals(listOf("ביום שלישי"), pipeline.segments.map { it.text })

        val other = UUID.randomUUID()
        engine.emit(token(other, "את המספר של"))
        assertTrue(eventually { pipeline.segments.size == 2 })
        pipeline.clearTranscript()
        engine.emit(token(other, "עם המספר של", final = true))
        engine.emit(token(UUID.randomUUID(), "שלום", final = true))
        assertTrue(eventually { pipeline.segments.map { it.text } == listOf("שלום") })
    }

    @Test
    fun `a cleared sentence finished with one cleared word left out still keeps the cleared words away`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)
        val open = UUID.randomUUID()
        engine.emit(token(open, "קבענו תור מחר"))
        assertTrue(eventually { pipeline.segments.size == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "קבענו מחר בבוקר מוקדם", final = true))
        assertTrue(eventually { pipeline.segments.size == 1 })
        assertEquals(listOf("בבוקר מוקדם"), pipeline.segments.map { it.text })
    }

    @Test
    fun `a cleared sentence the cloud finishes as one line per speaker keeps the cleared words away from the second speaker's line too`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)
        val open = UUID.randomUUID()
        engine.emit(token(open, "שלום מה שלומך אני בסדר"))
        assertTrue(eventually { pipeline.segments.size == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "שלום מה שלומך", final = true))
        engine.emit(TranscriptToken(UUID.randomUUID(), "אני בסדר גמור", isFinal = true, timestamp = 1_000.0, startsNewSpeakerTurn = true))
        engine.emit(TranscriptToken(UUID.randomUUID(), "איפה היית", isFinal = true, timestamp = 1_000.0, startsNewSpeakerTurn = true))
        assertTrue(eventually { pipeline.segments.size == 2 })
        assertEquals(listOf("גמור", "איפה היית"), pipeline.segments.map { it.text })
    }

    @Test
    fun `words shown after a clear are not shown twice when the cloud finishes the sentence with a second speaker`() = runTest {
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(whisper to engine))
        pipeline.start(AppSettings.default)
        val open = UUID.randomUUID()
        engine.emit(token(open, "שלום מה שלומך אני"))
        assertTrue(eventually { pipeline.segments.size == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "שלום מה שלומך אני בסדר גמור"))
        assertTrue(eventually { pipeline.segments.map { it.text } == listOf("בסדר גמור") })
        engine.emit(token(open, "שלום מה", final = true))
        engine.emit(TranscriptToken(UUID.randomUUID(), "שלומך אני בסדר גמור ואתה", isFinal = true, timestamp = 1_000.0, startsNewSpeakerTurn = true))
        engine.emit(token(UUID.randomUUID(), "איפה היית", final = true))
        assertTrue(eventually { pipeline.segments.lastOrNull()?.text == "איפה היית" })
        assertEquals(listOf("בסדר גמור", "ואתה", "איפה היית"), pipeline.segments.map { it.text })
    }
}
