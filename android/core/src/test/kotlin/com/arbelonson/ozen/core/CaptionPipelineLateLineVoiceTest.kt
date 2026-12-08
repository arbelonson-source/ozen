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
}
