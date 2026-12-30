package com.arbelonson.ozen.core

class VoiceEvidence(private val score: (FloatArray) -> Float?) {
    private class Chunk(val end: Int, val voiced: Boolean?, val voicedFrames: BooleanArray?)

    private var pending = FloatArray(0)
    private var context = FloatArray(CONTEXT_SAMPLES)
    private val chunks = ArrayList<Chunk>()
    private var start = 0
    private var silentRun = 0
    private var received = 0

    fun append(samples: FloatArray) {
        received += samples.size
        pending += samples
        while (pending.size >= CHUNK_SAMPLES) {
            val chunk = pending.copyOfRange(0, CHUNK_SAMPLES)
            pending = pending.copyOfRange(CHUNK_SAMPLES, pending.size)
            val silent = isSilent(chunk)
            silentRun = if (silent) silentRun + 1 else 0
            if (silentRun == SILENT_CHUNKS_BEFORE_FORGETTING) (score as? FramedVoiceScorer)?.forget?.invoke()
            val probability = if (silent) 0f else score(context + chunk)
            val frames = if (silent || probability == null) null else (score as? FramedVoiceScorer)?.lastFrames
            context = chunk.copyOfRange(CHUNK_SAMPLES - CONTEXT_SAMPLES, CHUNK_SAMPLES)
            chunks.add(Chunk(received - pending.size, probability?.let { it >= VOICE_THRESHOLD }, frames?.let { BooleanArray(it.size) { at -> it[at] >= VOICE_THRESHOLD } }))
        }
    }

    private fun overlapping(count: Int): List<Chunk> {
        val end = start + count
        return chunks.filter { it.end > start && it.end - CHUNK_SAMPLES < end }
    }

    private var tailKey = -1
    private var tailVoice: Boolean? = null

    private fun unscoredTailVoice(inFirst: Int): Boolean? {
        val missing = minOf(pending.size, start + inFirst - (received - pending.size))
        if (missing <= 0) return false
        val tail = pending.copyOfRange(0, missing)
        if (isSilent(tail)) return false
        val key = received * 31 + missing
        if (key != tailKey) {
            tailKey = key
            tailVoice = score(context + tail.copyOf(CHUNK_SAMPLES))?.let { it >= VOICE_THRESHOLD }
        }
        return tailVoice
    }

    fun hasVoice(inFirst: Int, countUnscoredSound: Boolean = false): Boolean? {
        val overlapping = overlapping(inFirst)
        if (overlapping.isEmpty()) return null
        if (overlapping.any { it.voiced == true }) return true
        if (countUnscoredSound) {
            val tail = unscoredTailVoice(inFirst)
            if (tail != false) return tail
        }
        return if (overlapping.any { it.voiced == null }) null else false
    }

    fun voiceEnd(from: Int, pause: Int): Int {
        var end = from
        for (chunk in chunks) {
            val frames = chunk.voicedFrames ?: continue
            val first = chunk.end - start - CHUNK_SAMPLES
            for (index in frames.indices) {
                if (!frames[index]) continue
                val at = first + index * FRAME_SAMPLES
                if (at - end >= longestGap(pause)) return end
                end = maxOf(end, at + FRAME_SAMPLES)
            }
        }
        return end
    }

    internal fun mayStillHear(after: Int, pause: Int): Boolean =
        score is FramedVoiceScorer && received - pending.size - start < after + longestGap(pause) && !isSilent(pending)

    fun voicedChunks(inFirst: Int): Int? {
        val overlapping = overlapping(inFirst)
        if (overlapping.isEmpty() || overlapping.any { it.voiced == null }) return null
        return overlapping.count { it.voiced == true }
    }

    fun drop(prefix: Int) {
        start += prefix
        chunks.removeAll { it.end <= start }
        val stale = minOf(pending.size, start - (received - pending.size))
        if (stale > 0) {
            val before = context + pending.copyOfRange(0, stale)
            context = before.copyOfRange(before.size - CONTEXT_SAMPLES, before.size)
            pending = pending.copyOfRange(stale, pending.size)
        }
    }

    companion object {
        const val CHUNK_SAMPLES = 4096
        const val CONTEXT_SAMPLES = 64
        const val FRAME_SAMPLES = 512
        const val VOICE_THRESHOLD = 0.5f
        const val SILENT_RMS = 0.0005f
        const val QUIET_BLOCK_SAMPLES = 512
        const val SILENT_CHUNKS_BEFORE_FORGETTING = 3

        fun longestGap(pause: Int): Int = pause - 2 * FRAME_SAMPLES

        fun isSilent(chunk: FloatArray): Boolean =
            (chunk.indices step QUIET_BLOCK_SAMPLES).all { offset ->
                EnergyVoiceDetector.rms(chunk.copyOfRange(offset, minOf(offset + QUIET_BLOCK_SAMPLES, chunk.size))) < SILENT_RMS
            }
    }
}
