package com.arbelonson.ozen.core

import java.util.UUID
import java.util.concurrent.Semaphore
import java.util.concurrent.atomic.AtomicInteger
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

private class LateGate : SpeakerEmbedding {
    private val gate = Semaphore(0)
    private val entered = AtomicInteger()
    val callsStarted: Int get() = entered.get()

    override fun embed(samples: FloatArray, sampleRate: Double): FloatArray {
        entered.incrementAndGet()
        gate.acquire()
        if (samples.last() == 0.25f) return floatArrayOf(0f, 0f, 1f)
        return if (samples.last() > 0f) floatArrayOf(1f, 0f, 0f) else floatArrayOf(0f, 1f, 0f)
    }

    fun release() = gate.release()
}

class CaptionPipelineLateLineVoiceTest {
    private class Room(val pipeline: CaptionPipeline, val engine: FakeEngine, val audio: FakeAudioCapturer, val gate: LateGate) {
        var clock = 1_000.0
        private var windows = 0
        private var chunks = 0

        suspend fun startWindow(level: Float) {
            audio.push(FloatArray(24_000) { level })
            windows++
            chunks++
            assertTrue(eventuallyInRealTime { gate.callsStarted == windows })
        }

        suspend fun finishWindow() {
            gate.release()
            audio.push(FloatArray(1))
            chunks++
            assertTrue(eventuallyInRealTime { pipeline.stats.audioChunksReceived == chunks })
        }

        fun queueWindow(level: Float) {
            audio.push(FloatArray(24_000) { level })
            windows++
            chunks++
        }

        suspend fun silence() {
            audio.push(FloatArray(24_000))
            chunks++
            assertTrue(eventuallyInRealTime { pipeline.stats.audioChunksReceived == chunks })
        }

        suspend fun hear(level: Float): Int {
            startWindow(level)
            finishWindow()
            return pipeline.speakerClusters.maxOf { it.id }
        }

        suspend fun line(text: String, from: Int, to: Int, final: Boolean = true): UUID {
            val id = UUID.randomUUID()
            val count = pipeline.segments.size
            engine.emit(TranscriptToken(id, text, final, clock, speechStartSample = from, speechEndSample = to))
            assertTrue(eventually { pipeline.segments.size == count + 1 })
            return id
        }
    }

    private suspend fun Room.say(id: UUID, text: String, from: Int, to: Int, final: Boolean) {
        engine.emit(TranscriptToken(id, text, final, clock, speechStartSample = from, speechEndSample = to))
        assertTrue(eventually { pipeline.segments.any { it.id == id && it.text == text && it.isCommitted == final } })
    }

    private suspend fun Room.words(id: UUID, text: String, to: Int = 24_000) {
        repeat(2) {
            val expected = pipeline.stats.tokensReceived + 1
            engine.emit(TranscriptToken(id, text, false, clock, speechStartSample = 0, speechEndSample = to))
            assertTrue(eventually { pipeline.stats.tokensReceived == expected })
        }
    }

    private val three = "one two three"
    private val six = "one two three four five six"
    private val nine = "one two three four five six seven eight nine"
    private val thirds = listOf("one two three", "four five six", "seven eight nine")

    private suspend fun Room.questionAnswerAndBack(id: UUID): Pair<Int, Int> {
        words(id, three)
        val a = hear(0.5f)
        val b = hear(-0.5f)
        hear(-0.5f)
        words(id, six)
        silence()
        hear(0.5f)
        hear(0.5f)
        words(id, nine)
        return a to b
    }

    private suspend fun TestScope.inRoom(body: suspend Room.() -> Unit) {
        val engine = FakeEngine()
        val audio = FakeAudioCapturer()
        val gate = LateGate()
        var room: Room? = null
        val pipeline = captionPipeline(
            audio = audio,
            engineFactory = { engine },
            embedder = gate,
            recovery = AutoRecoveryPolicy.disabled(),
            now = { room?.clock ?: 1_000.0 },
            embedderContext = Dispatchers.Default,
        )
        room = Room(pipeline, engine, audio, gate)
        pipeline.start(AppSettings.default)
        try {
            room.body()
        } finally {
            repeat(4) { gate.release() }
            pipeline.stop()
        }
    }

    @Test
    fun `a line that appears long after its words takes the voice heard during them`() = runTest {
        inRoom {
            val a = hear(0.5f)
            clock += 12
            line("see you at eight", 0, 24_000)
            assertEquals(a, pipeline.segments[0].speakerClusterID)
        }
    }

    @Test
    fun `a late line does not take the voice of the person who spoke after it`() = runTest {
        inRoom {
            val a = hear(0.5f)
            val b = hear(-0.5f)
            assertNotEquals(a, b)
            clock += 2
            line("see you at eight", 0, 24_000)
            line("make it nine", 24_001, 48_001)
            assertEquals(a, pipeline.segments[0].speakerClusterID)
            assertEquals(b, pipeline.segments[1].speakerClusterID)
        }
    }

    @Test
    fun `a later voice that runs past the line does not outvote the voice heard through it`() = runTest {
        inRoom {
            val a = hear(0.5f)
            hear(-0.5f)
            line("see you at eight", 0, 37_000)
            assertEquals(a, pipeline.segments[0].speakerClusterID)
        }
    }

    @Test
    fun `a voice still being read when a late line appears stays off it when it was said later`() = runTest {
        inRoom {
            silence()
            startWindow(-0.5f)
            line("see you at eight", 0, 24_000)
            finishWindow()
            assertNull(pipeline.segments[0].speakerClusterID)
        }
    }

    @Test
    fun `a voice read late goes to its own line, not to the line open by then`() = runTest {
        inRoom {
            startWindow(0.5f)
            queueWindow(0.5f)
            line("see you at eight", 0, 48_000)
            line("make it", 60_000, 70_000, final = false)
            gate.release()
            finishWindow()
            assertNotNull(pipeline.segments[0].speakerClusterID)
            assertNull(pipeline.segments[1].speakerClusterID)
        }
    }

    @Test
    fun `a line still open while the next person talks does not take their voice`() = runTest {
        inRoom {
            val first = UUID.randomUUID()
            say(first, "see you", 0, 24_000, final = false)
            silence()
            val b = hear(-0.5f)
            say(first, "see you at eight", 0, 24_000, final = true)
            line("make it nine", 24_000, 48_000)
            assertNull(pipeline.segments[0].speakerClusterID)
            assertEquals(b, pipeline.segments[1].speakerClusterID)
        }
    }

    @Test
    fun `a named line still open while the next person talks keeps its own voice`() = runTest {
        inRoom {
            val first = UUID.randomUUID()
            val a = hear(0.5f)
            say(first, "see you", 0, 24_000, final = false)
            val b = hear(-0.5f)
            assertEquals(b, hear(-0.5f))
            say(first, "see you at eight", 0, 24_000, final = true)
            line("make it nine", 24_000, 72_000)
            assertNotEquals(a, b)
            assertEquals(2, pipeline.segments.size)
            assertEquals(a, pipeline.segments[0].speakerClusterID)
            assertEquals(b, pipeline.segments[1].speakerClusterID)
        }
    }

    @Test
    fun `a voice heard past an open line counts once the line's audio reaches it`() = runTest {
        inRoom {
            val first = UUID.randomUUID()
            say(first, "see you", 0, 24_000, final = false)
            silence()
            val a = hear(0.5f)
            assertNull(pipeline.segments[0].speakerClusterID)
            say(first, "see you at eight", 0, 48_000, final = true)
            assertEquals(a, pipeline.segments[0].speakerClusterID)
        }
    }

    @Test
    fun `a line too short at first to hold its voice takes it when its audio grows`() = runTest {
        inRoom {
            silence()
            val a = hear(0.5f)
            val first = UUID.randomUUID()
            say(first, "see you", 16_000, 32_000, final = false)
            assertNull(pipeline.segments[0].speakerClusterID)
            say(first, "see you at eight", 16_000, 52_800, final = true)
            assertEquals(a, pipeline.segments[0].speakerClusterID)
        }
    }

    @Test
    fun `a held voice that splits a line leaves the voices held after it to the new line`() = runTest {
        inRoom {
            val id = UUID.randomUUID()
            val (a, b) = questionAnswerAndBack(id)
            words(id, nine, 160_000)
            assertNotEquals(a, b)
            assertEquals(thirds, pipeline.segments.map { it.text })
            assertEquals(listOf<Int?>(a, b, a), pipeline.segments.map { it.speakerClusterID })
        }
    }

    @Test
    fun `voices still waiting when a line splits move on to the new line`() = runTest {
        inRoom {
            val id = UUID.randomUUID()
            val (a, b) = questionAnswerAndBack(id)
            words(id, nine, 72_003)
            assertEquals(listOf<Int?>(a, b), pipeline.segments.map { it.speakerClusterID })
            words(id, nine, 160_000)
            assertEquals(thirds, pipeline.segments.map { it.text })
            assertEquals(listOf<Int?>(a, b, a), pipeline.segments.map { it.speakerClusterID })
        }
    }

    @Test
    fun `a held voice said before the cut stays on the first half`() = runTest {
        inRoom {
            val id = UUID.randomUUID()
            words(id, three, 1_000)
            val a = hear(0.5f)
            val b = hear(-0.5f)
            hear(-0.5f)
            words(id, six, 1_000)
            assertEquals(listOf<Int?>(null), pipeline.segments.map { it.speakerClusterID })
            words(id, six, 80_000)
            assertNotEquals(a, b)
            assertEquals(listOf("one two three", "four five six"), pipeline.segments.map { it.text })
            assertEquals(listOf<Int?>(a, b), pipeline.segments.map { it.speakerClusterID })
        }
    }

    @Test
    fun `a held voice with no words of its own does not rename the new half`() = runTest {
        inRoom {
            val id = UUID.randomUUID()
            words(id, three)
            val a = hear(0.5f)
            val b = hear(-0.5f)
            hear(-0.5f)
            hear(0.5f)
            hear(0.5f)
            words(id, six)
            words(id, six, 160_000)
            assertEquals(listOf("one two three", "four five six"), pipeline.segments.map { it.text })
            assertEquals(listOf<Int?>(a, b), pipeline.segments.map { it.speakerClusterID })
        }
    }

    @Test
    fun `voices with no words of their own do not take the new half when the line ends`() = runTest {
        inRoom {
            val id = UUID.randomUUID()
            words(id, three)
            val a = hear(0.5f)
            val b = hear(-0.5f)
            hear(-0.5f)
            hear(0.5f)
            hear(0.5f)
            hear(0.5f)
            words(id, six)
            words(id, six, 180_000)
            engine.emit(TranscriptToken(id, six, true, clock, speechStartSample = 0, speechEndSample = 180_000))
            assertTrue(eventually { pipeline.segments.last().isCommitted })
            assertNotEquals(a, b)
            assertEquals(listOf("one two three", "four five six"), pipeline.segments.map { it.text })
            assertEquals(listOf<Int?>(a, b), pipeline.segments.map { it.speakerClusterID })
        }
    }

    @Test
    fun `a held voice still splits after its own words when the sentence is rewritten`() = runTest {
        inRoom {
            val id = UUID.randomUUID()
            words(id, "cannot go")
            val a = hear(0.5f)
            val b = hear(-0.5f)
            hear(-0.5f)
            words(id, "cannot go yes")
            silence()
            hear(0.5f)
            hear(0.5f)
            val revised = "can not go yes I am back"
            words(id, revised)
            words(id, revised, 160_000)
            assertNotEquals(a, b)
            assertEquals(listOf("can not go", "yes", "I am back"), pipeline.segments.map { it.text })
            assertEquals(listOf<Int?>(a, b, a), pipeline.segments.map { it.speakerClusterID })
        }
    }

    @Test
    fun `held voices with no words of their own do not rename a half that is still open`() = runTest {
        inRoom {
            val id = UUID.randomUUID()
            words(id, three)
            val a = hear(0.5f)
            val b = hear(-0.5f)
            hear(-0.5f)
            for (level in listOf(0.5f, 0.25f, 0.5f, 0.25f, 0.5f)) hear(level)
            words(id, six)
            words(id, six, 220_000)
            assertNotEquals(a, b)
            assertEquals(listOf("one two three", "four five six"), pipeline.segments.map { it.text })
            assertEquals(listOf<Int?>(a, b), pipeline.segments.map { it.speakerClusterID })
        }
    }

    @Test
    fun `a voice heard right after a split is not put on a new half whose audio ends before it`() = runTest {
        inRoom {
            val id = UUID.randomUUID()
            words(id, three, 100_000)
            val a = hear(0.5f)
            words(id, six, 100_000)
            val b = hear(-0.5f)
            hear(-0.5f)
            assertEquals(listOf<Int?>(a, b), pipeline.segments.map { it.speakerClusterID })
            silence()
            silence()
            hear(0.5f)
            hear(0.5f)
            words(id, nine, 100_000)
            assertNotEquals(a, b)
            assertEquals(listOf("one two three", "four five six seven eight nine"), pipeline.segments.map { it.text })
            assertEquals(listOf<Int?>(a, b), pipeline.segments.map { it.speakerClusterID })
        }
    }

    private suspend fun Room.splitWhileAVoiceIsRead(id: UUID, heard: Int): Pair<Int, Int> {
        words(id, three, heard)
        val a = hear(0.5f)
        val b = hear(-0.5f)
        hear(-0.5f)
        startWindow(0.5f)
        words(id, six, heard)
        assertEquals(listOf<Int?>(a, b), pipeline.segments.map { it.speakerClusterID })
        finishWindow()
        hear(0.5f)
        return a to b
    }

    @Test
    fun `a voice still being read when its line splits counts on the new half`() = runTest {
        inRoom {
            val id = UUID.randomUUID()
            val (a, b) = splitWhileAVoiceIsRead(id, 200_000)
            words(id, nine, 200_000)
            assertNotEquals(a, b)
            assertEquals(thirds, pipeline.segments.map { it.text })
            assertEquals(listOf<Int?>(a, b, a), pipeline.segments.map { it.speakerClusterID })
        }
    }

    @Test
    fun `a voice still being read at a split waits until the new half's audio reaches it`() = runTest {
        inRoom {
            val id = UUID.randomUUID()
            val (a, b) = splitWhileAVoiceIsRead(id, 72_003)
            words(id, nine, 72_003)
            assertEquals(listOf<Int?>(a, b), pipeline.segments.map { it.speakerClusterID })
            words(id, nine, 200_000)
            assertNotEquals(a, b)
            assertEquals(thirds, pipeline.segments.map { it.text })
            assertEquals(listOf<Int?>(a, b, a), pipeline.segments.map { it.speakerClusterID })
        }
    }
}
