package com.arbelonson.ozen.core

import java.io.File
import java.util.UUID
import kotlinx.serialization.json.Json
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotEquals
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

private val whisper = TranscriptionEngineKind.WhisperKit

private fun token(id: UUID, text: String, final: Boolean = false) =
    TranscriptToken(utteranceID = id, text = text, isFinal = final, timestamp = 1_000.0)

private suspend fun FakeAudioCapturer.window(voice: Float) {
    push(FloatArray(24_000) { voice })
    delay(200.milliseconds)
}

private suspend fun FakeEngine.say(id: UUID, text: String, final: Boolean = false) {
    emit(token(id, text, final))
    delay(50.milliseconds)
}

class CaptionPipelineSpeakerSplitTest {
    private val voiceA = 0.5f
    private val voiceB = -0.5f

    private fun TestScope.start(): Triple<CaptionPipeline, FakeAudioCapturer, FakeEngine> {
        val engine = FakeEngine()
        val (pipeline, audio, _) = makePipeline(engines = mapOf(whisper to engine))
        return Triple(pipeline, audio, engine)
    }

    @Test
    fun handEditBeforeSplit() = runTest {
        val file = File(System.getProperty("ozen.fixtures"), "logic/split-hand.json")
        for (row in Json.decodeFromString<List<List<String>>>(file.readText())) {
            val (pipeline, audio, engine) = start()
            pipeline.start(AppSettings.default)
            val id = UUID.randomUUID()
            engine.say(id, row[0])
            audio.window(voiceA)
            val full = row[0] + " " + row[1]
            engine.say(id, full)
            pipeline.commitStaleSegments(1000.0 + CaptionStabilizer.DEFAULT_SILENCE_COMMIT_THRESHOLD)
            assertEquals(row[4] + " " + row[5], pipeline.correctWord(id, WordFix(row[2], row[3], 4..4)))
            audio.window(voiceB)
            audio.window(voiceB)
            assertEquals(row.takeLast(2), pipeline.segments.map { it.text })
            engine.say(id, full, final = true)
            assertEquals(row.takeLast(2), pipeline.segments.map { it.text })
            pipeline.stop()
        }
    }

    @Test
    fun revisedReply() = runTest {
        for (reply in listOf("yes please", "yes", "of course", "")) {
            val (pipeline, audio, engine) = start()
            pipeline.start(AppSettings.default)
            val id = UUID.randomUUID()
            engine.say(id, "the price is 15 dollars")
            audio.window(voiceA)
            engine.say(id, "the price is 15 dollars")
            engine.say(id, "the price is 50 dollars yes")
            audio.window(voiceB)
            audio.window(voiceB)
            val speakers = pipeline.segments.map { it.speakerClusterID }
            val texts = listOf("the price is 50 dollars", reply).filter { it.isNotEmpty() }
            engine.say(id, texts.joinToString(" "), final = true)
            assertEquals(texts, pipeline.segments.map { it.text })
            assertEquals(speakers.take(texts.size), pipeline.segments.map { it.speakerClusterID })
            pipeline.stop()
        }
    }

    @Test
    fun twoCutsWithLongerReply() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()
        engine.say(id, "the price is 15")
        audio.window(voiceA)
        engine.say(id, "the price is 15 yes")
        audio.window(voiceB)
        audio.window(voiceB)
        engine.say(id, "the price is 15 yes call me")
        audio.window(voiceA)
        audio.window(voiceA)
        val speakers = pipeline.segments.map { it.speakerClusterID }
        assertEquals(3, speakers.size)
        val texts = listOf("The price is 50.", "Yes please.", "Call me later.")
        engine.say(id, texts.joinToString(" "), final = true)
        assertEquals(texts, pipeline.segments.map { it.text })
        assertEquals(speakers, pipeline.segments.map { it.speakerClusterID })
        pipeline.stop()
    }

    @Test
    fun insertedAnswers() = runTest {
        val file = File(System.getProperty("ozen.fixtures"), "logic/split-answers.json")
        for (row in Json.decodeFromString<List<List<String>>>(file.readText())) for (three in listOf(false, true)) {
            val engine = FakeEngine()
            val audio = FakeAudioCapturer()
            val pipeline = captionPipeline(
                audio = audio,
                engineFactory = { engine },
                now = { 1_000.0 },
                embedder = object : SpeakerEmbedding {
                    override val recommendedSimilarityThreshold = 0.75f
                    override fun embed(samples: FloatArray, sampleRate: Double): FloatArray? = when {
                        samples[0] > 0.4f -> floatArrayOf(1f, 0f, 0f)
                        samples[0] < -0.4f -> floatArrayOf(0f, 1f, 0f)
                        else -> floatArrayOf(0f, 0f, 1f)
                    }
                },
            )
            pipeline.start(AppSettings.default)
            val id = UUID.randomUUID()
            engine.say(id, if (three) "Hello" else row[0])
            audio.window(voiceA)
            val first = (if (three) "Hello " else "") + row[0]
            if (three) {
                engine.say(id, first)
                repeat(2) { audio.window(voiceB) }
            }
            engine.say(id, first + " " + row[1])
            repeat(2) { audio.window(if (three) 0.25f else voiceB) }
            val expected = (if (three) listOf("Hello.") else emptyList()) + row.drop(2)
            val speakers = pipeline.segments.map { it.speakerClusterID }
            assertEquals(expected.size, speakers.filterNotNull().distinct().size)
            engine.say(id, expected.joinToString(" "), final = true)
            assertEquals(expected, pipeline.segments.map { it.text })
            assertEquals(speakers, pipeline.segments.map { it.speakerClusterID })
            pipeline.stop()
        }
    }

    @Test
    fun addedReplyWords() = runTest {
        repeat(64) { seed ->
            val (pipeline, audio, engine) = start()
            pipeline.start(AppSettings.default)
            val id = UUID.randomUUID()
            val question = listOf(
                "Can you come", "Ready", "Need help", "Is the train here", "Can you come on Friday",
                "Will it rain", "Did Jo call", "Is it 50",
            )[seed / 8]
            engine.say(id, question)
            audio.window(voiceA)
            engine.say(id, "$question sorry")
            audio.window(voiceB)
            audio.window(voiceB)
            assertEquals(2, pipeline.segments.size)
            val speakers = pipeline.segments.map { it.speakerClusterID }
            assertNotEquals(speakers[0], speakers[1])
            val head = question + if (seed % 2 == 0) "?" else ""
            val reply = listOf("No,", "No thanks,", "Not today,", "Well,")[seed / 2 % 4] + " sorry."
            engine.say(id, "$head $reply", final = true)
            assertEquals(listOf(head, reply), pipeline.segments.map { it.text })
            assertEquals(speakers, pipeline.segments.map { it.speakerClusterID })
            pipeline.stop()
        }
    }

    @Test
    fun removedBeforeForcedCut() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default.apply { keywordAlerts = listOf(KeywordAlert(phrase = "boarding pass")) })
        val id = UUID.randomUUID()
        engine.say(id, "show your boarding")
        audio.window(voiceA)
        val words = "show your boarding yes"
        engine.say(id, words)
        audio.window(voiceB)
        audio.window(voiceB)
        engine.say(id, "show your boarding", final = true)
        val next = UUID.randomUUID()
        engine.emit(token(next, "pass please", true).copy(speakerClusterID = pipeline.segments.last().speakerClusterID, continuesAfterCut = id))
        testScheduler.runCurrent()
        assertEquals(listOf(next), pipeline.keywordHits.map { it.segmentID })
    }

    @Test
    fun splitThenForcedCut() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default.apply { keywordAlerts = listOf(KeywordAlert(phrase = "boarding pass")) })
        val id = UUID.randomUUID()
        engine.say(id, "at the gate")
        audio.window(voiceA)
        val words = "at the gate show your boarding"
        engine.say(id, words)
        audio.window(voiceB)
        audio.window(voiceB)
        engine.say(id, words, final = true)
        val next = UUID.randomUUID()
        engine.emit(token(next, "pass please", true).copy(speakerClusterID = pipeline.segments.last().speakerClusterID, continuesAfterCut = id))
        testScheduler.runCurrent()
        assertEquals(listOf(next), pipeline.keywordHits.map { it.segmentID })
    }

    @Test
    fun correctedPriceWithKnownReply() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        for ((voice, text) in listOf(voiceA to "hello", voiceB to "hi")) {
            val id = UUID.randomUUID()
            engine.say(id, text)
            audio.window(voice)
            engine.say(id, text, final = true)
        }
        val speakers = pipeline.segments.map { assertNotNull(it.speakerClusterID) }
        val id = UUID.randomUUID()
        engine.say(id, "the price is 15")
        audio.window(voiceA)
        engine.say(id, "the price is 15")
        audio.window(voiceB)
        engine.say(id, "the price is 50 yes", final = true)
        assertEquals(listOf("hello", "hi", "the price is 50", "yes"), pipeline.segments.map { it.text })
        assertEquals(speakers + speakers, pipeline.segments.map { it.speakerClusterID })
    }

    @Test
    fun correctionBeforeReply() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        for ((voice, text) in listOf(voiceA to "hello", voiceB to "hi")) {
            val id = UUID.randomUUID()
            engine.say(id, text)
            audio.window(voice)
            engine.say(id, text, final = true)
        }
        val speakers = pipeline.segments.map { assertNotNull(it.speakerClusterID) }
        val id = UUID.randomUUID()
        engine.say(id, "the price is 15")
        audio.window(voiceA)
        engine.say(id, "the price is 15")
        engine.say(id, "the price is 50")
        audio.window(voiceB)
        audio.window(voiceB)
        assertEquals(3, pipeline.segments.size)
        engine.say(id, "the price is 50 yes", final = true)
        assertEquals(listOf("hello", "hi", "the price is 50", "yes"), pipeline.segments.map { it.text })
        assertEquals(speakers + speakers, pipeline.segments.map { it.speakerClusterID })
    }

    @Test
    fun confirmedSplitUsesTheFinalPrice() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()
        engine.say(id, "the price is 15 dollars")
        audio.window(voiceA)
        engine.say(id, "the price is 15 dollars")
        audio.window(voiceB)
        audio.window(voiceB)
        engine.say(id, "the price is 50 dollars yes", final = true)
        assertEquals(listOf("the price is 50 dollars", "yes"), pipeline.segments.map { it.text })
        assertNotEquals(pipeline.segments.first().speakerClusterID, pipeline.segments.last().speakerClusterID)
    }

    @Test
    fun heldPriceAtSplit() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()
        engine.say(id, "the price is 15 dollars")
        audio.window(voiceA)
        engine.say(id, "the price is 15 dollars")
        engine.say(id, "the price is 50 dollars yes")
        audio.window(voiceB)
        audio.window(voiceB)
        assertEquals(2, pipeline.segments.size)
        engine.say(id, "the price is 50 dollars yes", final = true)
        assertEquals(listOf("the price is 50 dollars", "yes"), pipeline.segments.map { it.text })
        assertNotEquals(pipeline.segments.first().speakerClusterID, pipeline.segments.last().speakerClusterID)
    }

    @Test
    fun markedPrice() = runTest {
        val (pipeline, _, engine) = start()
        pipeline.start(AppSettings.default)
        val price = "the ticket costs 50 dollars"
        val result = WhisperSegmentSummary(text = "$price the ticket costs \u200F50 dollars",
            noSpeechProb = 0f, avgLogprob = -0.1f, compressionRatio = 3f)
        engine.say(UUID.randomUUID(), WhisperResultFilter().acceptedText(listOf(result)), final = true)
        assertEquals(listOf(price), pipeline.segments.map { it.text })
    }

    @Test
    fun `a corrected word stays with the first speaker after a split`() = runTest {
        val file = File(System.getProperty("ozen.fixtures"), "logic/split-replies.json")
        val failures = mutableListOf<String>()
        for ((preview, corrected, answer) in Json.decodeFromString<List<List<String>>>(file.readText())) {
            for ((finalHead, edit) in listOf(preview to false, corrected to false, corrected to true)) {
                for (reply in listOf(answer, "$answer thanks")) {
                    val (pipeline, audio, engine) = start()
                    pipeline.start(AppSettings.default)
                    val id = UUID.randomUUID()
                    engine.say(id, preview)
                    audio.window(voiceA)
                    engine.say(id, "$preview $reply")
                    audio.window(voiceB)
                    audio.window(voiceB)
                    val speakers = pipeline.segments.map { assertNotNull(it.speakerClusterID) }
                    assertNotEquals(speakers[0], speakers[1])
                    if (edit) assertEquals("my wording", pipeline.correctWord(id, WordFix(preview, "my wording")))
                    engine.say(id, "$finalHead $reply", final = true)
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
                        val expected = listOf(if (edit) "my wording" else finalHead, reply)
                        if (lines.map { it.text } != expected || saved.map { it.text } != expected) {
                            failures += "Expected $expected, saw ${lines.map { it.text }}, saved ${saved.map { it.text }}"
                        }
                        assertEquals(speakers, lines.map { it.speakerClusterID })
                        assertEquals(speakers, saved.map { it.speakerClusterID })
                    } finally {
                        dir.deleteRecursively()
                        pipeline.stop()
                    }
                }
            }
        }
        assertTrue(failures.isEmpty(), failures.joinToString())
    }

    @Test
    fun `an answer straight after a question with no pause becomes its own line for the other person`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "are you coming tonight")
        audio.window(voiceA)
        engine.say(id, "are you coming tonight yes I will")
        audio.window(voiceB)
        engine.say(id, "are you coming tonight yes I will be there")
        audio.window(voiceB)
        engine.say(id, "are you coming tonight yes I will be there at eight", final = true)

        val lines = pipeline.segments
        assertEquals(listOf("are you coming tonight", "yes I will be there at eight"), lines.map { it.text })
        assertTrue(lines.all { it.isCommitted })
        assertNotEquals(lines[0].speakerClusterID, lines[1].speakerClusterID)
        assertNotEquals(pipeline.displayName(lines[0]), pipeline.displayName(lines[1]))
    }

    @Test
    fun `someone cutting in mid sentence ends that line and starts theirs`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "I was going to tell you that")
        audio.window(voiceA)
        engine.say(id, "I was going to tell you that the")
        audio.window(voiceA)
        engine.say(id, "I was going to tell you that the wait stop")
        audio.window(voiceB)
        engine.say(id, "I was going to tell you that the wait stop that is wrong")
        audio.window(voiceB)
        engine.say(id, "I was going to tell you that the wait stop that is wrong", final = true)

        val lines = pipeline.segments
        assertEquals(2, lines.size)
        assertEquals("I was going to tell you that the", lines[0].text)
        assertEquals("wait stop that is wrong", lines[1].text)
        assertNotEquals(pipeline.displayName(lines[0]), pipeline.displayName(lines[1]))
    }

    @Test
    fun `one stray window of another voice neither splits the line nor renames it`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "this is one long sentence")
        audio.window(voiceA)
        engine.say(id, "this is one long sentence from one person")
        audio.window(voiceB)
        engine.say(id, "this is one long sentence from one person only")
        audio.window(voiceA)
        engine.say(id, "this is one long sentence from one person only really", final = true)

        val lines = pipeline.segments
        assertEquals(1, lines.size)
        assertEquals("this is one long sentence from one person only really", lines[0].text)
        assertEquals(pipeline.speakerClusters.minOf { it.id }, lines[0].speakerClusterID)
    }

    private suspend fun FakeAudioCapturer.speak(voice: Float, seconds: Double) {
        repeat((seconds * 10).toInt()) {
            push(FloatArray(1_600) { voice })
            delay(10.milliseconds)
        }
    }

    private suspend fun FakeAudioCapturer.quiet(seconds: Double) {
        repeat((seconds * 10).toInt()) {
            push(FloatArray(1_600))
            delay(10.milliseconds)
        }
    }

    @Test
    fun `a line whose words stop growing takes the voice heard over most of it`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "are you coming")
        audio.window(voiceB)
        audio.window(voiceA)
        audio.window(voiceA)
        audio.window(voiceA)
        engine.say(id, "are you coming", final = true)

        val lines = pipeline.segments
        assertEquals(1, lines.size)
        assertEquals(pipeline.speakerClusters.maxOf { it.id }, lines[0].speakerClusterID)
    }

    @Test
    fun `a doubtful window counts as the start of the other person`() = runTest {
        val engine = FakeEngine()
        val audio = FakeAudioCapturer()
        val pipeline = captionPipeline(
            audio = audio,
            engineFactory = { engine },
            now = { 1_000.0 },
            embedder = object : SpeakerEmbedding {
                override val recommendedSimilarityThreshold = 0.75f
                override fun embed(samples: FloatArray, sampleRate: Double): FloatArray? = when {
                    samples[0] > 0.4f -> floatArrayOf(1f, 0f, 0f)
                    samples[0] > 0f -> floatArrayOf(0.5f, 0.866f, 0f)
                    else -> floatArrayOf(0f, 0f, 1f)
                }
            },
        )
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "are you coming")
        audio.window(0.5f)
        engine.say(id, "are you coming yes I will")
        audio.push(FloatArray(24_000) { 0.5f }.also { it[0] = 0.25f })
        delay(200.milliseconds)
        engine.say(id, "are you coming yes I will be there")
        audio.window(-0.5f)
        engine.say(id, "are you coming yes I will be there at eight")
        audio.window(-0.5f)
        engine.say(id, "are you coming yes I will be there at eight", final = true)

        assertEquals(listOf("are you coming", "yes I will be there at eight"), pipeline.segments.map { it.text })
    }

    @Test
    fun `a one word second voice window with one speaker leaves ids and lines as they were`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val first = UUID.randomUUID()
        val second = UUID.randomUUID()

        engine.say(first, "good morning everyone")
        audio.window(voiceA)
        engine.say(first, "good morning everyone welcome", final = true)
        engine.say(second, "today we start")
        audio.window(voiceA)
        engine.say(second, "today we start early", final = true)

        val lines = pipeline.segments
        assertEquals(listOf(first, second), lines.map { it.id })
        assertEquals(1, lines.map { it.speakerClusterID }.toSet().size)
    }

    private suspend fun FakeAudioCapturer.questionAndShortReply(
        engine: FakeEngine,
        question: UUID,
        reply: UUID,
    ) {
        engine.say(question, "are you coming tonight")
        speak(voiceA, 1.1)
        quiet(0.1)
        speak(voiceB, 0.3)
        engine.say(question, "are you coming tonight", final = true)
        speak(voiceB, 0.5)
        engine.say(reply, "yes sure")
        quiet(0.3)
        engine.say(reply, "yes sure", final = true)
    }

    @Test
    fun `a short reply under one window right after a question gets its own speaker when the room goes quiet`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val question = UUID.randomUUID()
        val reply = UUID.randomUUID()

        audio.questionAndShortReply(engine, question, reply)
        audio.quiet(2.0)

        val lines = pipeline.segments
        assertEquals(listOf("are you coming tonight", "yes sure"), lines.map { it.text })
        assertNotNull(lines[0].speakerClusterID)
        assertNotNull(lines[1].speakerClusterID)
        assertNotEquals(lines[0].speakerClusterID, lines[1].speakerClusterID)
    }

    @Test
    fun `a short reply under one window followed by the first person carrying on keeps three lines`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val question = UUID.randomUUID()
        val reply = UUID.randomUUID()
        val again = UUID.randomUUID()

        audio.questionAndShortReply(engine, question, reply)
        engine.say(again, "great see you")
        audio.speak(voiceA, 1.6)
        engine.say(again, "great see you at eight", final = true)
        audio.quiet(2.0)

        val lines = pipeline.segments
        assertEquals(3, lines.size)
        assertNotNull(lines[1].speakerClusterID)
        assertNotEquals(lines[0].speakerClusterID, lines[1].speakerClusterID)
        assertEquals(lines[0].speakerClusterID, lines[2].speakerClusterID)
    }

    @Test
    fun `the engine rewriting the words before the cut loses and repeats nothing`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "I was going to tell you that")
        audio.window(voiceA)
        engine.say(id, "I was going to tell you that the")
        audio.window(voiceA)
        engine.say(id, "I was going to tell you that the wait stop")
        audio.window(voiceB)
        engine.say(id, "I was going to tell you that the wait stop that is")
        audio.window(voiceB)
        engine.say(id, "I was going to tell you the wait stop that is wrong", final = true)

        val lines = pipeline.segments
        assertEquals(listOf("I was going to tell you the", "wait stop that is wrong"), lines.map { it.text })
    }

    @Test
    fun `words cleared from the screen after a split do not come back with the next update`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "I was going to tell you that")
        audio.window(voiceA)
        engine.say(id, "I was going to tell you that the")
        audio.window(voiceA)
        engine.say(id, "I was going to tell you that the wait stop")
        audio.window(voiceB)
        engine.say(id, "I was going to tell you that the wait stop that is")
        audio.window(voiceB)
        pipeline.clearTranscript()
        engine.say(id, "I was going to tell you that the wait stop that is wrong", final = true)

        assertEquals(listOf("wrong"), pipeline.segments.map { it.text })
    }

    @Test
    fun `many lines split without a final each still send their later words to the right line`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val first = UUID.randomUUID()

        engine.say(first, "I was going to tell you that")
        audio.window(voiceA)
        engine.say(first, "I was going to tell you that the")
        audio.window(voiceA)
        engine.say(first, "I was going to tell you that the wait stop")
        audio.window(voiceB)
        engine.say(first, "I was going to tell you that the wait stop that is")
        audio.window(voiceB)
        repeat(40) { n ->
            val other = UUID.randomUUID()
            engine.say(other, "number $n is here")
            audio.window(if (n % 2 == 0) voiceA else voiceB)
            engine.say(other, "number $n is here and then")
            audio.window(if (n % 2 == 0) voiceB else voiceA)
            engine.say(other, "number $n is here and then more")
            audio.window(if (n % 2 == 0) voiceB else voiceA)
            engine.say(other, "number $n is here and then more words", final = true)
        }
        engine.say(first, "I was going to tell you that the wait stop that is wrong", final = true)

        val texts = pipeline.segments.map { it.text }
        assertEquals(1, texts.count { it.contains("I was going to tell you") })
        assertEquals(1, texts.count { it.endsWith("wrong") })
    }

    @Test
    fun `a confirmed change waits for the engine's words and still splits when they come`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "are you coming tonight")
        audio.window(voiceA)
        audio.window(voiceB)
        audio.window(voiceB)
        engine.say(id, "are you coming tonight yes I will")
        audio.window(voiceB)
        engine.say(id, "are you coming tonight yes I will", final = true)

        val lines = pipeline.segments
        assertEquals(listOf("are you coming tonight", "yes I will"), lines.map { it.text })
        assertNotEquals(lines[0].speakerClusterID, lines[1].speakerClusterID)
        assertEquals(pipeline.speakerClusters.minOf { it.id }, lines[0].speakerClusterID)
    }

    @Test
    fun `a fix that adds a word to the first line does not eat a word of the second`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default.apply { wordFixes = listOf(WordFix("cannot", "can not")) })
        val id = UUID.randomUUID()

        engine.say(id, "cannot go")
        audio.window(voiceA)
        engine.say(id, "cannot go yes sure")
        audio.window(voiceB)
        engine.say(id, "cannot go yes sure please")
        audio.window(voiceB)
        engine.say(id, "cannot go yes sure please", final = true)

        assertEquals(listOf("can not go", "yes sure please"), pipeline.segments.map { it.text })
    }

    @Test
    fun `a cleared second line is not split again with its cleared words`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "I was going to tell you that")
        audio.window(voiceA)
        engine.say(id, "I was going to tell you that the")
        audio.window(voiceA)
        engine.say(id, "I was going to tell you that the wait stop")
        audio.window(voiceB)
        engine.say(id, "I was going to tell you that the wait stop that is")
        audio.window(voiceB)
        pipeline.clearTranscript()
        engine.say(id, "I was going to tell you that the wait stop that is wrong and then some more")
        audio.window(voiceA)
        engine.say(id, "I was going to tell you that the wait stop that is wrong and then some more words")
        audio.window(voiceA)
        engine.say(id, "I was going to tell you that the wait stop that is wrong and then some more words here", final = true)

        val shown = pipeline.segments.joinToString(" ") { it.text }
        assertTrue("wait" !in shown && "stop" !in shown, shown)
        assertEquals(1, Regex("wrong").findAll(shown).count(), shown)
    }

    @Test
    fun `the first voice returning before the engine's words came starts the change again`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "are you coming tonight")
        audio.window(voiceA)
        audio.window(voiceA)
        audio.window(voiceB)
        audio.window(voiceB)
        audio.window(voiceA)
        engine.say(id, "are you coming tonight yes I will")
        audio.window(voiceB)
        audio.window(voiceB)
        engine.say(id, "are you coming tonight yes I will", final = true)

        val lines = pipeline.segments
        assertEquals(listOf("are you coming tonight", "yes I will"), lines.map { it.text })
        assertEquals(pipeline.speakerClusters.minOf { it.id }, lines[0].speakerClusterID)
        assertNotEquals(lines[0].speakerClusterID, lines[1].speakerClusterID)
    }

    @Test
    fun `a final without a reply removes the draft reply`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "are you coming tonight")
        audio.window(voiceA)
        engine.say(id, "are you coming tonight yes I will")
        audio.window(voiceB)
        audio.window(voiceB)
        engine.say(id, "are you still coming tonight", final = true)

        assertEquals(listOf("are you still coming tonight"), pipeline.segments.map { it.text })
    }

    @Test
    fun `a final that is the first to carry words past the change still splits the line`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "are you coming tonight")
        audio.window(voiceA)
        audio.window(voiceB)
        audio.window(voiceB)
        engine.say(id, "are you coming tonight yes I will", final = true)

        val lines = pipeline.segments
        assertEquals(listOf("are you coming tonight", "yes I will"), lines.map { it.text })
        assertNotEquals(lines[0].speakerClusterID, lines[1].speakerClusterID)
    }

    @Test
    fun `new words from the engine alone cut a line whose change was already confirmed`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "are you coming tonight")
        audio.window(voiceA)
        audio.window(voiceB)
        audio.window(voiceB)
        engine.say(id, "are you coming tonight yes I will")

        assertEquals(listOf("are you coming tonight", "yes I will"), pipeline.segments.map { it.text })
    }

    @Test
    fun `a known second voice heard once splits when the engine ends the line`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val earlier = UUID.randomUUID()
        val id = UUID.randomUUID()

        val earlierReply = UUID.randomUUID()
        engine.say(earlier, "hello there")
        audio.window(voiceA)
        engine.say(earlier, "hello there", final = true)
        engine.say(earlierReply, "hi")
        audio.window(voiceB)
        engine.say(earlierReply, "hi", final = true)
        engine.say(id, "are you coming tonight")
        audio.window(voiceA)
        engine.say(id, "are you coming tonight yes sure")
        audio.window(voiceB)
        engine.say(id, "are you coming tonight yes sure", final = true)

        assertEquals(listOf("hello there", "hi", "are you coming tonight", "yes sure"), pipeline.segments.map { it.text })
    }

    @Test
    fun `another voice, a doubtful window, another voice is not two windows in a row`() = runTest {
        val engine = FakeEngine()
        val audio = FakeAudioCapturer()
        val pipeline = captionPipeline(
            audio = audio,
            engineFactory = { engine },
            now = { 1_000.0 },
            embedder = object : SpeakerEmbedding {
                override val recommendedSimilarityThreshold = 0.75f
                override fun embed(samples: FloatArray, sampleRate: Double): FloatArray? = when {
                    samples[0] > 0.4f -> floatArrayOf(1f, 0f, 0f)
                    samples[0] > 0f -> floatArrayOf(0.6f, 0.6f, 0.53f)
                    else -> floatArrayOf(0f, 1f, 0f)
                }
            },
        )
        pipeline.start(AppSettings.default)
        val earlier = UUID.randomUUID()
        val id = UUID.randomUUID()

        engine.say(earlier, "hello there")
        audio.window(-0.5f)
        engine.say(earlier, "hello there", final = true)
        engine.say(id, "are you coming tonight")
        audio.window(0.5f)
        engine.say(id, "are you coming tonight yes")
        audio.window(-0.5f)
        engine.say(id, "are you coming tonight yes sure")
        audio.push(FloatArray(24_000) { 0.5f }.also { it[0] = 0.25f })
        delay(200.milliseconds)
        engine.say(id, "are you coming tonight yes sure please")
        audio.window(-0.5f)

        assertEquals(listOf("hello there", "are you coming tonight yes sure please"), pipeline.segments.map { it.text })
        engine.say(id, "are you coming tonight yes sure please", final = true)
        assertEquals("hello there", pipeline.segments.first().text)
    }

    @Test
    fun `a rewrite too different to line up cuts at the fewest edits near the number said`() {
        assertEquals("go yes", CaptionPipeline.wordsAfterUnmatched("Cannot go yes", listOf("can", "not")))
        assertEquals("five", CaptionPipeline.wordsAfterUnmatched("uno dos tres four five", listOf("one", "two", "three", "four")))
        assertEquals("yes yes", CaptionPipeline.wordsAfterUnmatched("y1 x3 x4 yes yes", listOf("x1", "x2", "x3", "x4")))
        assertEquals("water", CaptionPipeline.wordsAfterUnmatched("we go get get water", listOf("we", "should", "go", "and", "get", "food")))
        assertEquals(null, CaptionPipeline.wordsAfterUnmatched("yes", listOf("a", "b", "c", "d", "e")))
    }

    @Test
    fun `a line the engine only guessed was over can still be split`() {
        val stabilizer = CaptionStabilizer()
        val id = UUID.randomUUID()
        stabilizer.ingest(TranscriptToken(utteranceID = id, text = "are you coming tonight yes", isFinal = false, timestamp = 1_000.0))
        stabilizer.commitStale(5_000.0)
        val guessed = stabilizer.line(id)!!
        assertTrue(guessed.isCommitted && !guessed.isSettled)

        assertNotNull(stabilizer.split(id, "are you coming tonight", UUID.randomUUID(), "yes"))
    }

    @Test
    fun `more than sixty four routes after a clear do not drop the route of a line still being written`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val first = UUID.randomUUID()

        engine.say(first, "I was going to tell you that")
        audio.window(voiceA)
        engine.say(first, "I was going to tell you that the")
        audio.window(voiceA)
        engine.say(first, "I was going to tell you that the wait stop")
        audio.window(voiceB)
        engine.say(first, "I was going to tell you that the wait stop that is")
        audio.window(voiceB)
        assertEquals(listOf("I was going to tell you that the", "wait stop that is"), pipeline.segments.map { it.text })
        pipeline.clearTranscript()
        repeat(70) { n ->
            val other = UUID.randomUUID()
            engine.say(other, "number $n is here")
            audio.window(if (n % 2 == 0) voiceA else voiceB)
            engine.say(other, "number $n is here and then")
            audio.window(if (n % 2 == 0) voiceB else voiceA)
            engine.say(other, "number $n is here and then more")
            audio.window(if (n % 2 == 0) voiceB else voiceA)
        }
        assertTrue(pipeline.segments.size >= 140, pipeline.segments.size.toString())
        assertTrue(pipeline.segments.any { !it.isCommitted })
        engine.say(first, "I was going to tell you that the wait stop that is wrong", final = true)

        val shown = pipeline.segments.joinToString(" ") { it.text }
        assertTrue("going" !in shown && "stop" !in shown, shown)
        assertEquals(1, Regex("wrong").findAll(shown).count(), shown)
    }

    @Test
    fun `the cut follows the words the first person said when the engine rewrote them`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "I can not")
        audio.window(voiceA)
        engine.say(id, "I cannot go")
        audio.window(voiceB)
        engine.say(id, "I cannot go tomorrow")
        audio.window(voiceB)
        engine.say(id, "I cannot go tomorrow", final = true)

        assertEquals(listOf("I cannot", "go tomorrow"), pipeline.segments.map { it.text })
    }

    @Test
    fun `a keyword said in the second half moves its highlight and alerts once`() = runTest {
        val engine = FakeEngine()
        val audio = FakeAudioCapturer()
        val pipeline = captionPipeline(audio = audio, engineFactory = { engine }, now = { 1_000.0 })
        val hits = ArrayList<KeywordHit>()
        pipeline.onKeywordHits = { fresh, _ -> hits.addAll(fresh) }
        pipeline.start(AppSettings.default.apply { keywordAlerts = listOf(KeywordAlert(phrase = "take medicine")) })
        val id = UUID.randomUUID()

        engine.say(id, "how are you")
        audio.window(voiceA)
        engine.say(id, "how are you take medicine now")
        engine.say(id, "how are you take medicine now")
        audio.window(voiceB)
        audio.window(voiceB)
        engine.say(id, "how are you take medicine now", final = true)

        val lines = pipeline.segments
        assertEquals(listOf("how are you", "take medicine now"), lines.map { it.text })
        assertEquals(1, hits.size)
        assertEquals(setOf(lines[1].id), pipeline.keywordHitSegmentIDs)
    }

    @Test
    fun `a keyword said in words that arrive after the change is cut lands on the second line`() = runTest {
        val engine = FakeEngine()
        val audio = FakeAudioCapturer()
        val pipeline = captionPipeline(audio = audio, engineFactory = { engine }, now = { 1_000.0 })
        val hits = ArrayList<KeywordHit>()
        pipeline.onKeywordHits = { fresh, _ -> hits.addAll(fresh) }
        pipeline.start(AppSettings.default.apply { keywordAlerts = listOf(KeywordAlert(phrase = "take medicine")) })
        val id = UUID.randomUUID()

        engine.say(id, "how are you")
        audio.window(voiceA)
        audio.window(voiceB)
        audio.window(voiceB)
        engine.say(id, "how are you take medicine now")
        engine.say(id, "how are you take medicine now")

        val lines = pipeline.segments
        assertEquals(listOf("how are you", "take medicine now"), lines.map { it.text })
        assertEquals(setOf(lines[1].id), pipeline.keywordHits.map { it.segmentID }.toSet())
        assertEquals(setOf(lines[1].id), pipeline.keywordHitSegmentIDs)
        assertEquals(1, hits.size)
    }

    @Test
    fun `a third voice starting its own run takes the cut from its own first window`() = runTest {
        val engine = FakeEngine()
        val audio = FakeAudioCapturer()
        val pipeline = captionPipeline(
            audio = audio,
            engineFactory = { engine },
            now = { 1_000.0 },
            embedder = object : SpeakerEmbedding {
                override val recommendedSimilarityThreshold = 0.75f
                override fun embed(samples: FloatArray, sampleRate: Double): FloatArray? = when {
                    samples[0] > 0.4f -> floatArrayOf(1f, 0f, 0f)
                    samples[0] < -0.4f -> floatArrayOf(0f, 1f, 0f)
                    else -> floatArrayOf(0f, 0f, 1f)
                }
            },
        )
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "one two")
        audio.window(0.5f)
        engine.say(id, "one two three four")
        audio.window(-0.5f)
        engine.say(id, "one two three four five six")
        audio.push(FloatArray(24_000) { 0.5f }.also { it[0] = 0.2f })
        delay(200.milliseconds)
        engine.say(id, "one two three four five six seven")
        audio.push(FloatArray(24_000) { 0.5f }.also { it[0] = 0.2f })
        delay(200.milliseconds)
        engine.say(id, "one two three four five six seven", final = true)

        assertEquals(listOf("one two three four", "five six seven"), pipeline.segments.map { it.text })
    }

    @Test
    fun `a third voice heard while a change waits for words does not become the new line's voice`() = runTest {
        val engine = FakeEngine()
        val audio = FakeAudioCapturer()
        val pipeline = captionPipeline(
            audio = audio,
            engineFactory = { engine },
            now = { 1_000.0 },
            embedder = object : SpeakerEmbedding {
                override val recommendedSimilarityThreshold = 0.75f
                override fun embed(samples: FloatArray, sampleRate: Double): FloatArray? = when {
                    samples[0] > 0.4f -> floatArrayOf(1f, 0f, 0f)
                    samples[0] < -0.4f -> floatArrayOf(0f, 1f, 0f)
                    else -> floatArrayOf(0f, 0f, 1f)
                }
            },
        )
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "are you coming tonight")
        audio.window(0.5f)
        audio.window(-0.5f)
        audio.window(-0.5f)
        audio.push(FloatArray(24_000) { 0.5f }.also { it[0] = 0.2f })
        delay(200.milliseconds)
        engine.say(id, "are you coming tonight yes I will")
        engine.say(id, "are you coming tonight yes I will")

        val lines = pipeline.segments
        assertEquals(listOf("are you coming tonight", "yes I will"), lines.map { it.text })
        val voice = pipeline.nameSpeaker(lines[1], "Bob", onlyThisLine = true)
        assertEquals(listOf(0f, 1f, 0f), voice?.toList())
    }

    @Test
    fun `a final that is the first to carry a known second voice's reply splits it off`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val earlier = UUID.randomUUID()
        val id = UUID.randomUUID()

        val earlierReply = UUID.randomUUID()
        engine.say(earlier, "hello there")
        audio.window(voiceA)
        engine.say(earlier, "hello there", final = true)
        engine.say(earlierReply, "hi")
        audio.window(voiceB)
        engine.say(earlierReply, "hi", final = true)
        engine.say(id, "are you coming tonight")
        audio.window(voiceA)
        audio.window(voiceB)
        engine.say(id, "are you coming tonight yes sure", final = true)

        assertEquals(listOf("hello there", "hi", "are you coming tonight", "yes sure"), pipeline.segments.map { it.text })
    }

    @Test
    fun `speech that ends before enough of the window is speech keeps collecting`() = runTest {
        val sizes = ArrayList<Int>()
        val audio = FakeAudioCapturer()
        val pipeline = captionPipeline(
            audio = audio,
            engineFactory = { FakeEngine() },
            now = { 1_000.0 },
            embedder = object : SpeakerEmbedding {
                override fun embed(samples: FloatArray, sampleRate: Double): FloatArray? {
                    sizes.add(samples.size)
                    return floatArrayOf(1f, 0f, 0f)
                }
            },
        )
        pipeline.start(AppSettings.default)

        audio.push(FloatArray(6_400))
        audio.push(FloatArray(6_400) { 0.5f })
        audio.push(FloatArray(4_800))
        delay(200.milliseconds)
        assertEquals(emptyList(), sizes)
        audio.push(FloatArray(6_400) { 0.5f })
        audio.push(FloatArray(4_800))
        delay(200.milliseconds)

        assertEquals(listOf(24_000), sizes)
    }

    @Test
    fun `a line that took a voice heard before its words came keeps it past one stray window`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        audio.window(voiceA)
        engine.say(id, "are you coming tonight")
        audio.window(voiceB)
        engine.say(id, "are you coming tonight yes")
        audio.window(voiceA)
        engine.say(id, "are you coming tonight yes", final = true)

        val lines = pipeline.segments
        assertEquals(1, lines.size)
        assertEquals(pipeline.speakerClusters.minOf { it.id }, lines[0].speakerClusterID)
    }

    @Test
    fun `a revision with the same number of words still cuts where the first person stopped`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "I can not go")
        audio.window(voiceA)
        engine.say(id, "I cannot go yes")
        audio.window(voiceB)
        engine.say(id, "I cannot go yes")
        audio.window(voiceB)
        engine.say(id, "I cannot go yes", final = true)

        assertEquals(listOf("I cannot go", "yes"), pipeline.segments.map { it.text })
    }

    @Test
    fun `a revision that adds a word to the first person's part does not put it on the second`() = runTest {
        val (pipeline, audio, engine) = start()
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()

        engine.say(id, "are you coming tonight")
        audio.window(voiceA)
        audio.window(voiceB)
        engine.say(id, "are you still coming tonight")
        engine.say(id, "are you still coming tonight")
        audio.window(voiceB)
        assertEquals(listOf("are you still coming tonight"), pipeline.segments.map { it.text })
        engine.say(id, "are you still coming tonight yes I will")
        engine.say(id, "are you still coming tonight yes I will")

        assertEquals(listOf("are you still coming tonight", "yes I will"), pipeline.segments.map { it.text })
    }

    @Test
    fun `a keyword moves with its words when a saved fix changed the number of words`() = runTest {
        val engine = FakeEngine()
        val audio = FakeAudioCapturer()
        val pipeline = captionPipeline(audio = audio, engineFactory = { engine }, now = { 1_000.0 })
        val hits = ArrayList<KeywordHit>()
        pipeline.onKeywordHits = { fresh, _ -> hits.addAll(fresh) }
        pipeline.start(
            AppSettings.default.apply {
                keywordAlerts = listOf(KeywordAlert(phrase = "medicine"))
                wordFixes = listOf(WordFix("can not", "cannot"))
            },
        )
        val id = UUID.randomUUID()

        engine.say(id, "can not go")
        audio.window(voiceA)
        engine.say(id, "can not go medicine now")
        engine.say(id, "can not go medicine now")
        audio.window(voiceB)
        audio.window(voiceB)

        val lines = pipeline.segments
        assertEquals(listOf("cannot go", "medicine now"), lines.map { it.text })
        assertEquals(setOf(lines[1].id), pipeline.keywordHits.map { it.segmentID }.toSet())
        assertEquals(1, hits.size)
    }

    private class HoldThirdEmbedder : SpeakerEmbedding {
        val calls = java.util.concurrent.atomic.AtomicInteger()
        val latch = java.util.concurrent.CountDownLatch(1)
        override fun embed(samples: FloatArray, sampleRate: Double): FloatArray? {
            if (calls.incrementAndGet() == 3) latch.await(20, java.util.concurrent.TimeUnit.SECONDS)
            return FakeEmbedder().embed(samples, sampleRate)
        }
    }

    @Test
    fun `an engine final that arrives while the second window is still measured does not keep the reply on the first line`() = runTest {
        val engine = FakeEngine()
        val audio = FakeAudioCapturer()
        val embedder = HoldThirdEmbedder()
        val pipeline = captionPipeline(
            audio = audio,
            engineFactory = { engine },
            embedder = embedder,
            recovery = AutoRecoveryPolicy.disabled(),
            now = { 1_000.0 },
            embedderContext = kotlinx.coroutines.Dispatchers.Default,
        )
        pipeline.start(AppSettings.default)
        val id = UUID.randomUUID()
        try {
            engine.say(id, "are you coming tonight")
            audio.push(FloatArray(24_000) { voiceA })
            assertTrue(eventuallyInRealTime { embedder.calls.get() >= 1 })
            engine.say(id, "are you coming tonight yes I will")
            audio.push(FloatArray(24_000) { voiceB })
            assertTrue(eventuallyInRealTime { embedder.calls.get() >= 2 })
            engine.say(id, "are you coming tonight yes I will")
            audio.push(FloatArray(24_000) { voiceB })
            assertTrue(eventuallyInRealTime { embedder.calls.get() >= 3 })
            engine.say(id, "are you coming tonight yes I will", final = true)
        } finally {
            embedder.latch.countDown()
        }

        assertTrue(eventuallyInRealTime { pipeline.segments.size == 2 })
        assertEquals(listOf("are you coming tonight", "yes I will"), pipeline.segments.map { it.text })
        assertTrue(pipeline.segments.all { it.isCommitted })
        pipeline.stop()
    }
}
