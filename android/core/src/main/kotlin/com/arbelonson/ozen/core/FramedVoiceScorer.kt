package com.arbelonson.ozen.core

class FramedVoiceScorer(private val read: (FloatArray) -> FloatArray?) : (FloatArray) -> Float? {
    var lastFrames: FloatArray? = null
        private set

    override fun invoke(input: FloatArray): Float? {
        lastFrames = read(input)
        return lastFrames?.let(SileroScores::noisyOr)
    }
}
