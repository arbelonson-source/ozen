package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

private const val DANA = 0.5f
private const val NEAR_DANA = 0.4f
private const val DOUBTFUL = 0.3f
private const val THIRD = 0.25f
private const val YOSSI = -0.5f

private val VOICES = mapOf(
    DANA to listOf(1f, 0f, 0f),
    NEAR_DANA to listOf(0.8f, 0.6f, 0f),
    DOUBTFUL to listOf(0.3f, 0f, 0.95f),
    THIRD to listOf(0f, 0f, 1f),
    YOSSI to listOf(0f, 1f, 0f),
)

private class LevelVoices : SpeakerEmbedding {
    override fun embed(samples: FloatArray, sampleRate: Double): FloatArray? = VOICES[samples.last()]?.toFloatArray()
}

class CaptionPipelineCorrectedLineVoiceTest {
    private class Room(val pipeline: CaptionPipeline, val engine: FakeEngine, val audio: FakeAudioCapturer) {
        private var chunks = 0
        private var tokens = 0

        suspend fun hear(level: Float) {
            audio.push(FloatArray(24_000) { level })
            audio.push(FloatArray(1))
            chunks += 2
            assertTrue(eventually { pipeline.stats.audioChunksReceived == chunks })
        }

        suspend fun say(text: String, on: UUID = UUID.randomUUID(), final: Boolean = false, from: Int? = null, to: Int? = null): UUID {
            engine.emit(TranscriptToken(on, text, final, 1_000.0, speechStartSample = from, speechEndSample = to))
            tokens += 1
            assertTrue(eventually { pipeline.stats.tokensReceived >= tokens })
            tokens = pipeline.stats.tokensReceived
            return on
        }

        fun name(at: Int): String? = pipeline.segments.getOrNull(at)?.let(pipeline::displayName)

        fun correct(at: Int, to: String): List<Float>? = pipeline.nameSpeaker(pipeline.segments[at], to)?.toList()
    }

    private suspend fun TestScope.room(vararg people: Pair<String, List<Float>>): Room {
        val engine = FakeEngine()
        val audio = FakeAudioCapturer()
        val pipeline = captionPipeline(
            audio = audio,
            engineFactory = { engine },
            embedder = LevelVoices(),
            recovery = AutoRecoveryPolicy.disabled(),
            now = { 1_000.0 },
        )
        for ((name, voice) in people) pipeline.enroll(SpeakerProfile(name = name, embedding = voice.toFloatArray()))
        pipeline.start(AppSettings.default)
        return Room(pipeline, engine, audio)
    }

    private val dana = "Dana" to VOICES.getValue(DANA)
    private val yossi = "Yossi" to VOICES.getValue(YOSSI)
    private val noa = "Noa" to VOICES.getValue(THIRD)
    private val ownVoice = VOICES.getValue(NEAR_DANA)

    @Test
    fun `a short reply named from the voice heard just before it saves that voice, not the average of the person it was taken for`() = runTest {
        val room = room(dana)
        room.hear(NEAR_DANA)
        room.say("yes", final = true)
        assertEquals("Dana", room.name(0))

        assertEquals(ownVoice, room.correct(0, "Moshe"))
        assertEquals("Moshe", room.name(0))
        room.pipeline.stop()
    }

    @Test
    fun `a late line named from the voice heard in its own audio saves that voice, not the average of the person it was taken for`() = runTest {
        val room = room(dana)
        room.hear(NEAR_DANA)
        room.hear(YOSSI)
        room.say("see you at eight", final = true, from = 0, to = 24_000)
        assertEquals("Dana", room.name(0))

        assertEquals(ownVoice, room.correct(0, "Moshe"))
        room.pipeline.stop()
    }

    @Test
    fun `a late line's clear window is kept over a doubtful one after it`() = runTest {
        val room = room(dana)
        room.hear(NEAR_DANA)
        room.hear(DOUBTFUL)
        room.say("see you at eight tomorrow", final = true, from = 0, to = 48_001)
        assertEquals("Dana", room.name(0))

        assertEquals(ownVoice, room.correct(0, "Moshe"))
        room.pipeline.stop()
    }

    @Test
    fun `the end of one person's sentence, taken for the short reply after it, is never saved as the voice of who replied`() = runTest {
        val room = room(dana, yossi)
        val question = room.say("are you coming tonight")
        room.hear(DANA)
        room.say("are you coming tonight", on = question, final = true)
        room.hear(NEAR_DANA)
        room.say("yes", final = true)
        assertEquals("Dana", room.name(1))

        assertEquals(null, room.correct(1, "Moshe"))
        assertFalse(room.pipeline.speakerClusters.any { it.name == "Moshe" })
        assertEquals(null, room.correct(1, "Yossi"))
        assertEquals("Dana", room.name(0))
        assertEquals("Yossi", room.name(1))
        room.pipeline.stop()
    }

    @Test
    fun `an old line moved to a known person counts as moved, and one named after nobody known counts as not named`() = runTest {
        val room = room(dana, yossi)
        room.hear(DANA)
        room.say("good morning", final = true)
        room.pipeline.startNewConversation()

        assertEquals(NamedLine.NotNamed, room.pipeline.nameLine(room.pipeline.segments[0], "Moshe"))
        assertEquals("Dana", room.name(0))
        assertEquals(NamedLine.MovedWithoutVoice, room.pipeline.nameLine(room.pipeline.segments[0], "Yossi"))
        assertEquals("Yossi", room.name(0))
        room.pipeline.stop()
    }

    @Test
    fun `the first half of a line two people shared keeps the first person's voice, not the first moment of the second`() = runTest {
        val room = room(dana)
        val line = room.say("are you coming")
        room.hear(NEAR_DANA)
        room.say("are you coming yes I", on = line)
        room.hear(DOUBTFUL)
        room.say("are you coming yes I will be there", on = line)
        room.hear(DOUBTFUL)
        assertEquals(2, room.pipeline.segments.size)
        assertEquals("Dana", room.name(0))

        assertEquals(ownVoice, room.correct(0, "Moshe"))
        room.pipeline.stop()
    }

    @Test
    fun `a line that ends up with the third voice heard on it keeps that voice, not the second one's`() = runTest {
        val room = room(dana, noa, yossi)
        val line = room.say("are you coming")
        room.hear(DANA)
        room.hear(YOSSI)
        room.hear(YOSSI)
        repeat(3) { room.hear(THIRD) }
        room.say("are you coming", on = line, final = true)
        assertEquals(1, room.pipeline.segments.size)
        assertEquals("Noa", room.name(0))

        assertEquals(VOICES.getValue(THIRD), room.correct(0, "Moshe"))
        room.pipeline.stop()
    }

    @Test
    fun `a line corrected once and then again keeps its own voice, not the voice of whoever talked over its end`() = runTest {
        val room = room(dana, yossi)
        room.say("are you coming")
        room.hear(NEAR_DANA)
        assertEquals(ownVoice, room.correct(0, "Yossi"))
        room.hear(THIRD)
        assertEquals("Yossi", room.name(0))

        assertEquals(ownVoice, room.correct(0, "Moshe"))
        room.pipeline.stop()
    }

    @Test
    fun `the person a line was wrongly taken for is still recognized after a restart`() = runTest {
        val room = room(dana)
        room.hear(NEAR_DANA)
        room.say("yes", final = true)
        val print = assertNotNull(room.correct(0, "Moshe"))
        room.pipeline.stop()

        val restarted = room("Moshe" to print, dana)
        restarted.say("good morning")
        restarted.hear(DANA)
        assertEquals("Dana", restarted.name(0))
        restarted.pipeline.stop()
    }

    private suspend fun TestScope.staysCorrected(ending: suspend Room.(UUID) -> Unit) {
        val room = room(dana, yossi)
        room.hear(DANA)
        val line = room.say("good morning")
        assertEquals("Dana", room.name(0))
        room.correct(0, "Yossi")
        assertEquals("Yossi", room.name(0))

        room.ending(line)
        assertTrue(room.pipeline.segments[0].isCommitted)
        assertEquals("Yossi", room.name(0))
        room.pipeline.stop()
    }

    @Test
    fun `a corrected line stays corrected when quiet closes it`() = runTest {
        staysCorrected { pipeline.commitStaleSegments(now = 1_100.0) }
    }

    @Test
    fun `a corrected line stays corrected when captions pause`() = runTest {
        staysCorrected {
            pipeline.pause()
            assertEquals(PipelinePhase.Paused, pipeline.phase)
            assertEquals("Yossi", name(0))
            // Pause leaves the reader open for a last reply. Finish the
            // fake stream so this checks commitment before the deadline.
            engine.endStream()
            testScheduler.runCurrent()
        }
    }

    @Test
    fun `a corrected line stays corrected when the engine finishes it`() = runTest {
        staysCorrected { line -> say("Good morning.", on = line, final = true) }
    }

    @Test
    fun `a line given to the voice heard on it stays with that voice when quiet closes it`() = runTest {
        val room = room(dana, yossi)
        room.hear(DANA)
        room.say("good morning")
        repeat(2) { room.hear(YOSSI) }
        assertEquals("Yossi", room.name(0))
        room.pipeline.commitStaleSegments(now = 1_100.0)
        assertEquals("Yossi", room.name(0))
        room.pipeline.stop()
    }

    @Test
    fun `a line corrected just before a quiet break stays corrected when the engine finishes it after the break`() = runTest {
        val room = room(dana, yossi)
        room.hear(DANA)
        val line = room.say("good morning")
        room.correct(0, "Yossi")
        room.pipeline.startNewConversation()
        room.say("Good morning.", on = line, final = true)
        assertEquals("Yossi", room.name(0))
        room.pipeline.stop()
    }
}
