package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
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
        val (pipeline, audio, _) = makePipeline(audioWatchdog = AudioStallWatchdog(), recovery = AutoRecoveryPolicy.disabled())
        audio.usePhoneSound()
        pipeline.start(AppSettings.default)
        audio.feedAll(List(200) { FloatArray(1_600) })
        val before = pipeline.stats.audioSecondsReceived

        audio.feedAll(List(20) { FloatArray(1_600) { 0.05f } })

        assertTrue(pipeline.phase.isListening)
        assertEquals(0, pipeline.stats.audioStalls)
        assertTrue(pipeline.stats.audioSecondsReceived > before + 1.5)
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
    selectedInputUID = PhoneSound.UID
}
