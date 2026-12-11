package com.arbelonson.ozen.core

import java.util.UUID
import java.util.concurrent.Semaphore
import java.util.concurrent.atomic.AtomicInteger
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertNotEquals
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

private class VoiceGate : SpeakerEmbedding {
    private val gate = Semaphore(0)
    private val entered = AtomicInteger()
    val callsStarted: Int get() = entered.get()

    override fun embed(samples: FloatArray, sampleRate: Double): FloatArray? {
        entered.incrementAndGet()
        gate.acquire()
        return when {
            samples.last() == 0.3f -> floatArrayOf(0.3f, 0f, 0.95f)
            samples.last() == 0.25f -> floatArrayOf(0f, 0f, 1f)
            samples.last() > 0f -> floatArrayOf(1f, 0f, 0f)
            else -> floatArrayOf(0f, 1f, 0f)
        }
    }

    fun release() {
        gate.release()
    }
}

private fun claimToken(id: UUID, text: String, final: Boolean = false) =
    TranscriptToken(utteranceID = id, text = text, isFinal = final, timestamp = 1_000.0)

private fun voice(first: Float) = FloatArray(24_000) { first }

class CaptionPipelineProvisionalVoiceTest {
    private class Room(val pipeline: CaptionPipeline, val engine: FakeEngine, val audio: FakeAudioCapturer, val gate: VoiceGate) {
        var windows = 0
        var chunks = 0

        suspend fun window(samples: FloatArray) {
            audio.push(samples)
            windows++
            chunks++
            assertTrue(eventuallyInRealTime { gate.callsStarted == windows })
            gate.release()
            audio.push(FloatArray(1))
            chunks++
            assertTrue(eventuallyInRealTime { pipeline.stats.audioChunksReceived == chunks })
        }

        suspend fun say(id: UUID, text: String) {
            engine.emit(claimToken(id, text))
            assertTrue(eventually { pipeline.segments.getOrNull(2)?.text == text })
        }

        suspend fun openLineWhileReading(interjection: FloatArray): UUID {
            audio.push(interjection)
            windows++
            chunks++
            assertTrue(eventuallyInRealTime { gate.callsStarted == windows })
            val id = UUID.randomUUID()
            engine.emit(claimToken(id, "how are you"))
            assertTrue(eventually { pipeline.segments.size == 3 })
            gate.release()
            assertTrue(eventuallyInRealTime { pipeline.segments[2].speakerClusterID != null })
            return id
        }
    }

    private suspend fun TestScope.room(): Room {
        val engine = FakeEngine()
        val audio = FakeAudioCapturer()
        val gate = VoiceGate()
        val pipeline = captionPipeline(
            audio = audio,
            engineFactory = { engine },
            embedder = gate,
            recovery = AutoRecoveryPolicy.disabled(),
            now = { 1_000.0 },
            embedderContext = Dispatchers.Default,
        )
        pipeline.start(AppSettings.default)
        repeat(2) { gate.release() }
        val hello = UUID.randomUUID()
        engine.emit(claimToken(hello, "hello"))
        assertTrue(eventually { pipeline.segments.size == 1 })
        audio.push(voice(0.5f))
        assertTrue(eventuallyInRealTime { pipeline.segments[0].speakerClusterID != null })
        engine.emit(claimToken(hello, "hello", final = true))
        assertTrue(eventually { pipeline.segments[0].isCommitted })
        val reply = UUID.randomUUID()
        engine.emit(claimToken(reply, "hi"))
        assertTrue(eventually { pipeline.segments.size == 2 })
        audio.push(voice(-0.5f))
        assertTrue(eventuallyInRealTime { pipeline.segments[1].speakerClusterID != null })
        engine.emit(claimToken(reply, "hi", final = true))
        assertTrue(eventually { pipeline.segments[1].isCommitted })
        return Room(pipeline, engine, audio, gate).also {
            it.windows = 2
            it.chunks = pipeline.stats.audioChunksReceived
        }
    }

    @Test
    fun `a doubtful window after the interjection does not make it the line's voice for good`() = runTest {
        val room = room()
        try {
            val a = room.pipeline.segments[0].speakerClusterID
            val b = room.pipeline.segments[1].speakerClusterID
            val id = room.openLineWhileReading(voice(0.5f))
            assertEquals(a, room.pipeline.segments[2].speakerClusterID)
            room.say(id, "how are you and you")
            room.window(voice(0.3f))
            room.window(voice(-0.5f))

            assertEquals(3, room.pipeline.segments.size)
            assertEquals(b, room.pipeline.segments[2].speakerClusterID)
            assertContentEquals(floatArrayOf(0f, 1f, 0f), room.pipeline.nameSpeaker(room.pipeline.segments[2], "Dana"))
        } finally {
            repeat(4) { room.gate.release() }
            room.pipeline.stop()
        }
    }

    @Test
    fun `a claim made on a doubtful window does not pull the whole line to the third voice later`() = runTest {
        val room = room()
        try {
            val b = room.pipeline.segments[1].speakerClusterID
            val id = room.openLineWhileReading(voice(0.3f))
            room.say(id, "how are you and you")
            room.window(voice(-0.5f))
            assertEquals(b, room.pipeline.segments[2].speakerClusterID)
            room.say(id, "how are you and you too then")
            room.window(voice(0.25f))
            room.window(voice(0.25f))

            assertEquals(4, room.pipeline.segments.size)
            assertEquals(b, room.pipeline.segments[2].speakerClusterID)
            assertNotNull(room.pipeline.segments[3].speakerClusterID)
            assertNotEquals(b, room.pipeline.segments[3].speakerClusterID)
        } finally {
            repeat(4) { room.gate.release() }
            room.pipeline.stop()
        }
    }

    @Test
    fun `when the interjection's own voice is heard again on the line, a later second voice still splits off`() = runTest {
        val room = room()
        try {
            val a = room.pipeline.segments[0].speakerClusterID
            val b = room.pipeline.segments[1].speakerClusterID
            val id = room.openLineWhileReading(voice(0.5f))
            room.window(voice(0.5f))
            room.say(id, "how are you and you")
            room.window(voice(-0.5f))
            room.window(voice(-0.5f))

            assertEquals(4, room.pipeline.segments.size)
            assertEquals(a, room.pipeline.segments[2].speakerClusterID)
            assertEquals(b, room.pipeline.segments[3].speakerClusterID)
        } finally {
            repeat(4) { room.gate.release() }
            room.pipeline.stop()
        }
    }
}
