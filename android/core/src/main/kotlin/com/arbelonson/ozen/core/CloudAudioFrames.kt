package com.arbelonson.ozen.core

class CloudAudioFrames {
    private var held = FloatArray(0)
    private val leadIn = ArrayDeque<FloatArray>()
    private var leadInSamples = 0
    private var open = false
    private var quietSamples = 0
    private var unsentSamples = 0

    fun add(samples: FloatArray): List<FloatArray> {
        held += samples
        val frames = ArrayList<FloatArray>()
        while (held.size >= SHORTEST) {
            val size = minOf(held.size, LONGEST)
            gate(held.copyOfRange(0, size), frames)
            held = held.copyOfRange(size, held.size)
        }
        return frames
    }

    fun finish(): FloatArray? {
        if (held.isEmpty()) return null
        val worthSending = open || isLoud(held)
        val last = held + FloatArray(maxOf(0, SHORTEST - held.size))
        held = FloatArray(0)
        val before = if (open) FloatArray(0) else leadIn.fold(FloatArray(0)) { all, piece -> all + piece }
        leadIn.clear()
        leadInSamples = 0
        if (!worthSending) return null
        return before.copyOfRange(maxOf(0, before.size - (LONGEST - last.size)), before.size) + last
    }

    private fun gate(piece: FloatArray, out: MutableList<FloatArray>) {
        if (isLoud(piece)) {
            out.addAll(leadIn)
            leadIn.clear()
            leadInSamples = 0
            out.add(piece)
            open = true
            quietSamples = 0
            unsentSamples = 0
            return
        }
        if (open) {
            out.add(piece)
            quietSamples += piece.size
            if (quietSamples >= HANGOVER) {
                open = false
                unsentSamples = 0
            }
            return
        }
        unsentSamples += piece.size
        leadIn.addLast(piece)
        leadInSamples += piece.size
        if (unsentSamples >= KEEPALIVE) {
            val oldest = leadIn.removeFirst()
            leadInSamples -= oldest.size
            out.add(oldest)
            unsentSamples = 0
        }
        while (leadIn.size > 1 && leadInSamples - leadIn.first().size >= LEAD_IN) {
            leadInSamples -= leadIn.removeFirst().size
        }
    }

    private fun isLoud(samples: FloatArray): Boolean {
        var from = 0
        while (from < samples.size) {
            val to = minOf(from + WINDOW, samples.size)
            var sum = 0.0
            for (index in from until to) sum += samples[index] * samples[index]
            if (Math.sqrt(sum / (to - from)) >= LOUDNESS) return true
            from = to
        }
        return false
    }

    companion object {
        const val SHORTEST = CloudSpeechEngine.SAMPLE_RATE / 20
        const val LONGEST = CloudSpeechEngine.SAMPLE_RATE
        const val LOUDNESS = 0.0005
        const val WINDOW = CloudSpeechEngine.SAMPLE_RATE / 50
        const val LEAD_IN = CloudSpeechEngine.SAMPLE_RATE * 4 / 10
        const val HANGOVER = CloudSpeechEngine.SAMPLE_RATE * 2
        const val KEEPALIVE = CloudSpeechEngine.SAMPLE_RATE * 5
    }
}
