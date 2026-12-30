package com.arbelonson.ozen.core

import kotlin.math.abs
import kotlin.test.Test
import kotlin.test.assertEquals

private const val PAUSE = 11_200
private const val LOUD = 0.2f
private const val SOFT = 0.0008f

private fun sound(vararg parts: Pair<Float, Int>): FloatArray {
    val signal = FloatArray(parts.sumOf { it.second })
    var at = 0
    for ((amplitude, samples) in parts) {
        signal.fill(amplitude, at, at + samples)
        at += samples
    }
    return signal
}

private fun voiceModel() = FramedVoiceScorer { input ->
    val frames = input.drop(VoiceEvidence.CONTEXT_SAMPLES).chunked(VoiceEvidence.FRAME_SAMPLES)
    FloatArray(frames.size) { at -> if (frames[at].any { abs(it) > 0.0007f }) 0.9f else 0f }
}

private fun AudioIntake.take(signal: FloatArray) {
    for (start in signal.indices step 1_600) append(signal.copyOfRange(start, minOf(start + 1_600, signal.size)))
}

private fun pausesHeard(shift: Int, pause: Int): Int {
    val intake = AudioIntake(null, PAUSE)
    intake.take(sound(0f to shift, LOUD to 8_000, 0f to pause, LOUD to 8_000))
    return intake.status().pauses.size
}

private fun pausesAfterASoftEnding(shift: Int, pause: Int): Int {
    val intake = AudioIntake(voiceModel(), PAUSE)
    intake.take(sound(0f to shift, LOUD to 16_000, SOFT to 9_600, 0f to pause, LOUD to 8_000, 0f to 8_192))
    intake.holdForQuietVoice(intake.status().pauses.firstOrNull() ?: return 0, pad = 4_800, most = 48_000)
    return intake.status().pauses.size
}

private val everyPlaceInABlock = 0 until EnergyVoiceDetector.BLOCK_SAMPLES

private val everyPlaceInAFrameAndABlock = 0 until 22_016 step 7

class PauseBlockRoundingTest {
    @Test
    fun a_soft_word_after_560_ms_keeps_the_line_open_until_scored_or_stopped() {
        val intake = AudioIntake(voiceModel(), PAUSE)
        intake.take(sound(LOUD to 24_000, 0f to 8_960, SOFT to 3_840))
        val end = requireNotNull(intake.status().lastSpeechEnd)
        assertEquals(true, intake.holdForQuietVoice(end, pad = 4_800, most = 48_000))
        assertEquals(end, intake.status().lastSpeechEnd)
        intake.markFinished()
        assertEquals(false, intake.holdForQuietVoice(end, pad = 4_800, most = 48_000))
    }

    private fun check(shifts: IntProgression, expected: Int, heard: (Int) -> Int) {
        val wrong = shifts.count { heard(it) != expected }
        assertEquals(0, wrong, "$wrong of ${shifts.count()} start places wrong")
    }

    @Test
    fun `a pause of exactly 700 ms ends the line wherever it falls in the loudness blocks`() =
        check(everyPlaceInABlock, 1) { pausesHeard(it, PAUSE) }

    @Test
    fun `a pause of 800 ms ends the line wherever it falls in the loudness blocks`() =
        check(everyPlaceInABlock, 1) { pausesHeard(it, 12_800) }

    @Test
    fun `a pause of 500 ms never ends the line`() =
        check(everyPlaceInABlock, 0) { pausesHeard(it, 8_000) }

    @Test
    fun `a pause of exactly 700 ms after a soft ending still ends the line`() =
        check(everyPlaceInAFrameAndABlock, 1) { pausesAfterASoftEnding(it, PAUSE) }

    @Test
    fun `a pause of 800 ms after a soft ending still ends the line`() =
        check(everyPlaceInAFrameAndABlock, 1) { pausesAfterASoftEnding(it, 12_800) }

    @Test
    fun `a pause of 500 ms after a soft ending does not end the line`() =
        check(everyPlaceInAFrameAndABlock, 0) { pausesAfterASoftEnding(it, 8_000) }
}
