package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.runTest

private suspend fun FakeAudioCapturer.feedAll(chunks: List<FloatArray>) {
    for (chunk in chunks) {
        push(chunk)
        delay(100.milliseconds)
    }
}

class CaptionPipelinePhoneSoundSilenceTest {
    @Test
    fun `twenty seconds of exact zeros while the phone's own sound is captioned is not a failure`() = runTest {
        val (pipeline, audio, _) = makePipeline(audioWatchdog = AudioStallWatchdog(), recovery = AutoRecoveryPolicy.disabled())
        audio.usePhoneSound()
        pipeline.start(AppSettings.default)

        audio.feedAll(List(200) { FloatArray(1_600) })

        assertTrue(pipeline.phase.isListening)
        assertEquals(0, pipeline.stats.audioStalls)
    }

    @Test
    fun `captions go on when the phone's sound returns after a silent stretch`() = runTest {
        val engine = FakeEngine()
        val (pipeline, audio, _) = makePipeline(engines = mapOf(engine.kind to engine))
        audio.usePhoneSound()
        pipeline.start(AppSettings.default)
        audio.feedAll(List(200) { FloatArray(1_600) })
        val before = pipeline.stats.audioSecondsReceived
        val heard = engine.samplesSeen.size

        audio.feedAll(List(20) { FloatArray(1_600) { 0.05f } })

        assertTrue(pipeline.phase.isListening)
        assertEquals(0, pipeline.stats.audioStalls)
        assertTrue(pipeline.stats.audioSecondsReceived > before + 1.5)
        val samples = engine.samplesSeen
        assertContentEquals(FloatArray(32_000) { 0.05f }, samples.copyOfRange(heard, samples.size))
    }

    @Test
    fun `a phone sound selection without playback cannot hide a dead microphone`() = runTest {
        val (pipeline, audio, _) = makePipeline()
        audio.availableInputs += PhoneSound.entry
        pipeline.start(AppSettings.default)
        audio.selectInput(PhoneSound.UID)
        audio.feedAll(List(90) { FloatArray(1_600) })

        assertEquals(PipelineFailure.Kind.AudioSessionFailed, pipeline.phase.failure?.kind)
        assertEquals(1, pipeline.stats.audioStalls)
    }

    @Test
    fun `switching back from playback gives the microphone a fresh eight seconds`() = runTest {
        val (pipeline, audio, _) = makePipeline()
        pipeline.start(AppSettings.default)
        val microphone = audio.selectedInputUID!!
        audio.feedAll(List(70) { FloatArray(1_600) })

        audio.usePhoneSound()
        audio.feedAll(List(195) { FloatArray(1_600) })
        // The picker changes half a second before the recorder finishes switching.
        audio.selectInput(microphone)
        audio.feedAll(List(5) { FloatArray(1_600) })
        assertTrue(pipeline.phase.isListening)

        audio.capturingPlayback = false
        audio.feedAll(List(79) { FloatArray(1_600) })
        delay(CaptionPipeline.IDLE_CHECK_SECONDS.seconds)
        assertTrue(pipeline.phase.isListening)
        assertEquals(0, pipeline.stats.audioStalls)
        audio.feedAll(listOf(FloatArray(1_600)))
        delay(CaptionPipeline.IDLE_CHECK_SECONDS.seconds)
        assertEquals(PipelineFailure.Kind.AudioSessionFailed, pipeline.phase.failure?.kind)
        assertEquals(1, pipeline.stats.audioStalls)
    }

    @Test
    fun `phone sound still waiting to be read when the microphone returns is not counted as microphone silence`() = runTest {
        val (pipeline, audio, _) = makePipeline()
        pipeline.start(AppSettings.default)
        val microphone = audio.selectedInputUID!!
        audio.usePhoneSound()
        audio.feedAll(List(20) { FloatArray(1_600) })
        // Recorded from the phone's sound, read only once the recorder is back on the microphone.
        repeat(30) { audio.push(FloatArray(1_600)) }
        audio.selectInput(microphone)
        audio.capturingPlayback = false

        audio.feedAll(List(79) { FloatArray(1_600) })
        delay(CaptionPipeline.IDLE_CHECK_SECONDS.seconds)
        assertTrue(pipeline.phase.isListening)
        assertEquals(0, pipeline.stats.audioStalls)
        audio.feedAll(listOf(FloatArray(1_600)))
        delay(CaptionPipeline.IDLE_CHECK_SECONDS.seconds)
        assertEquals(PipelineFailure.Kind.AudioSessionFailed, pipeline.phase.failure?.kind)
        assertEquals(1, pipeline.stats.audioStalls)
    }

    @Test
    fun `microphone silence still waiting to be read when phone sound takes over does not stop phone sound`() = runTest {
        val (pipeline, audio, _) = makePipeline()
        pipeline.start(AppSettings.default)
        audio.feedAll(List(70) { FloatArray(1_600) })
        // Recorded from the microphone, read only once the recorder has switched to the phone's sound.
        repeat(15) { audio.push(FloatArray(1_600)) }
        audio.usePhoneSound()

        delay(CaptionPipeline.IDLE_CHECK_SECONDS.seconds)
        assertTrue(pipeline.phase.isListening)
        assertEquals(0, pipeline.stats.audioStalls)
        audio.feedAll(List(200) { FloatArray(1_600) })
        assertTrue(pipeline.phase.isListening)
        assertEquals(0, pipeline.stats.audioStalls)
    }

    @Test
    fun `phone sound that stops delivering chunks at all still fails`() = runTest {
        val (pipeline, audio, _) = makePipeline(audioWatchdog = AudioStallWatchdog(stallSeconds = 0.5))
        audio.usePhoneSound()
        pipeline.start(AppSettings.default)
        audio.push(FloatArray(1_600))

        assertTrue(eventually { pipeline.phase.failure?.kind == PipelineFailure.Kind.AudioSessionFailed })
        assertEquals(1, pipeline.stats.audioStalls)
    }

    @Test
    fun `eight seconds of exact zeros from the microphone still fails`() = runTest {
        val (pipeline, audio, _) = makePipeline(audioWatchdog = AudioStallWatchdog(), recovery = AutoRecoveryPolicy.disabled())
        pipeline.start(AppSettings.default)

        audio.feedAll(List(90) { FloatArray(1_600) })

        assertEquals(PipelineFailure.Kind.AudioSessionFailed, pipeline.phase.failure?.kind)
        assertEquals(1, pipeline.stats.audioStalls)
    }
}

private fun FakeAudioCapturer.usePhoneSound() {
    availableInputs = availableInputs + PhoneSound.entry
    selectInput(PhoneSound.UID)
    capturingPlayback = true
}
