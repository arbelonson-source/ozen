package com.arbelonson.ozen.core

object WhisperAudioContext {
    const val FULL_FRAMES = 1_500
    const val SAMPLES_PER_FRAME = 320
    const val MARGIN_FRAMES = 50
    const val FINAL_MARGIN_FRAMES = 250
    const val FINISHED_LINE_MINIMUM_SECONDS = 15.0
    private const val SAMPLE_RATE = 16_000

    fun framesIn(seconds: Double): Int = (seconds * SAMPLE_RATE / SAMPLES_PER_FRAME).toInt()

    fun frames(sampleCount: Int, isFinal: Boolean, fullWindow: Boolean = false, minFrames: Int = 0): Int {
        if (fullWindow) return FULL_FRAMES
        val margin = if (isFinal) FINAL_MARGIN_FRAMES else MARGIN_FRAMES
        return minOf(FULL_FRAMES, maxOf(minFrames, (sampleCount + SAMPLES_PER_FRAME - 1) / SAMPLES_PER_FRAME + margin))
    }
}
