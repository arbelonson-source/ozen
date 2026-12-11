package com.arbelonson.ozen.core

import java.util.concurrent.atomic.AtomicInteger
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

class ReleaseCountingEmbedder : SpeakerEmbedding {
    private val releases = AtomicInteger()
    val releaseCount: Int get() = releases.get()

    override fun embed(samples: FloatArray, sampleRate: Double): FloatArray? = FakeEmbedder().embed(samples, sampleRate)

    override fun releaseModel() {
        releases.incrementAndGet()
    }
}

class VoiceModelReleaseTest {
    private val embedder = ReleaseCountingEmbedder()

    private fun TestScope.pipeline(): CaptionPipeline = captionPipeline(
        audio = FakeAudioCapturer(),
        engineFactory = { FakeEngine(kind = it.engine) },
        embedder = embedder,
        recovery = AutoRecoveryPolicy.disabled(),
    )

    @Test
    fun `stopping captions lets the voice model go`() = runTest {
        val pipeline = pipeline()
        pipeline.start(AppSettings.default)
        pipeline.stop()
        assertTrue(eventually { embedder.releaseCount == 1 }, "released ${embedder.releaseCount} times")
    }

    @Test
    fun `a memory warning while captions run keeps the voice model, so speakers are still told apart`() = runTest {
        val pipeline = pipeline()
        pipeline.start(AppSettings.default)
        pipeline.handleMemoryWarning()
        delay(200.milliseconds)
        assertEquals(PipelinePhase.Listening, pipeline.phase)
        assertEquals(0, embedder.releaseCount)
    }

    @Test
    fun `a memory warning while paused lets the voice model go, unless the phone is saying a reply`() = runTest {
        val pipeline = pipeline()
        pipeline.start(AppSettings.default)
        pipeline.pause()
        pipeline.handleMemoryWarning(pausedForSpeech = true)
        delay(200.milliseconds)
        assertEquals(0, embedder.releaseCount)
        pipeline.handleMemoryWarning()
        assertTrue(eventually { embedder.releaseCount == 1 }, "released ${embedder.releaseCount} times")
    }

    @Test
    fun `a memory warning with captions off lets go of a voice model loaded to record a voice`() = runTest {
        val pipeline = pipeline()
        pipeline.embeddingInBackground(FloatArray(48_000) { 0.5f }, keepModel = true)
        assertEquals(0, embedder.releaseCount)
        pipeline.handleMemoryWarning()
        assertTrue(eventually { embedder.releaseCount == 1 }, "released ${embedder.releaseCount} times")
    }

    @Test
    fun `several recordings in a row keep the voice model until it is let go after the last`() = runTest {
        val pipeline = pipeline()
        repeat(3) { pipeline.embeddingInBackground(FloatArray(48_000) { 0.5f }, keepModel = true) }
        delay(200.milliseconds)
        assertEquals(0, embedder.releaseCount)
        pipeline.releaseVoiceModel()
        assertTrue(eventually { embedder.releaseCount == 1 }, "released ${embedder.releaseCount} times")
    }

    @Test
    fun `recording a voice with captions off lets the voice model go afterwards, and with captions on keeps it`() = runTest {
        val pipeline = pipeline()
        pipeline.embeddingInBackground(FloatArray(48_000) { 0.5f })
        assertTrue(eventually { embedder.releaseCount == 1 }, "released ${embedder.releaseCount} times")
        pipeline.start(AppSettings.default)
        pipeline.embeddingInBackground(FloatArray(48_000) { 0.5f })
        delay(200.milliseconds)
        assertEquals(1, embedder.releaseCount)
    }

    @Test
    fun `a recording being transcribed with captions off has the voice model let go too`() = runTest {
        val pipeline = pipeline()
        pipeline.beginRecordingTranscription()
        assertTrue(eventually { embedder.releaseCount == 1 }, "released ${embedder.releaseCount} times")
    }

    @Test
    fun `listening for sounds alone lets the voice model go`() = runTest {
        val pipeline = captionPipeline(
            audio = FakeAudioCapturer(),
            engineFactory = { FakeEngine(kind = it.engine) },
            embedder = embedder,
            soundDetector = FakeSoundDetector(),
            recovery = AutoRecoveryPolicy.disabled(),
        )
        pipeline.start(AppSettings.default)
        pipeline.listenForSoundsOnly()
        assertTrue(eventually { embedder.releaseCount == 1 }, "released ${embedder.releaseCount} times")
    }
}
