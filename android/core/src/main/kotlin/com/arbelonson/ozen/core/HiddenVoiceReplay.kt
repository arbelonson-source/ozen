package com.arbelonson.ozen.core

internal class HiddenVoiceReplay {
    enum class Talker { READER, SOMEONE_ELSE, NOBODY }

    private val spans = mutableListOf<AudioSpan>()
    private var delivered: List<AudioSpan> = emptyList()
    private val capacity = (CaptionPipeline.REPLAY_MAX_SECONDS * RecognitionRequestPolicy.SAMPLE_RATE).toLong()
    private var floor = 0L
    private var protectedThrough = 0L

    fun startRun(start: Long, replayed: Long) {
        if (replayed == 0L) return clear()
        val first = start - replayed
        delivered = spans.mapNotNull {
            val from = maxOf(first, it.start)
            val until = minOf(start, it.end)
            if (from < until) AudioSpan(from, until) else null
        }
    }

    val hasProtectedAudio: Boolean get() = protectedThrough > 0 && (spans.isNotEmpty() || delivered.isNotEmpty())

    fun covers(start: Long, end: Long): Boolean =
        end <= protectedThrough && (delivered.any { it.start <= start && it.end >= end } || skip(start) >= end)

    /** Who talks first between two microphone positions, and for how long. */
    fun talk(start: Long, end: Long, audio: RecentAudio, threshold: Float): Talk =
        tally(loudBlocks(start, end, audio, threshold))

    private fun tally(blocks: List<AudioSpan>) = Talk().also { talk ->
        for (block in blocks) talk.add(block.end - block.start, readerSamples(block))
    }

    /**
     * Who starts each stretch of talk between two pauses. A recognizer
     * without timing ends a line at a pause like that.
     */
    fun speakers(start: Long, end: Long, audio: RecentAudio, threshold: Float): List<Talker> {
        val turns = mutableListOf<MutableList<AudioSpan>>()
        for (block in loudBlocks(start, end, audio, threshold)) {
            val turn = turns.lastOrNull()
            if (turn != null && block.start - turn.last().end < PAUSE) turn.add(block) else turns.add(mutableListOf(block))
        }
        return turns.map { tally(it).first }.filter { it != Talker.NOBODY }
    }

    /**
     * The parts between two positions with talk in them. Loudness is taken
     * a tenth of a second at a time, as the voice check does: single samples
     * of an ordinary quiet room are louder than the speech floor.
     */
    private fun loudBlocks(start: Long, end: Long, audio: RecentAudio, threshold: Float): List<AudioSpan> {
        if (start >= end) return emptyList()
        val samples = audio.tail(start, Int.MAX_VALUE)
        val kept = audio.totalAppended - samples.size
        val blocks = mutableListOf<AudioSpan>()
        // Sound too old to check could be anyone's.
        if (kept > start) blocks.add(AudioSpan(start, minOf(kept, end)))
        val through = minOf(end, audio.totalAppended)
        var from = maxOf(start, kept)
        while (from < through) {
            val until = minOf(from + STEP, through)
            val level = EnergyVoiceDetector.rms(samples.copyOfRange((from - kept).toInt(), (until - kept).toInt()))
            if (level > threshold) blocks.add(AudioSpan(from, until))
            from = until
        }
        return blocks
    }

    class Talk {
        var first = Talker.NOBODY
            private set
        var reader = 0L
            private set
        var other = 0L
            private set

        fun add(samples: Long, own: Long) {
            reader += own
            other += samples - own
            if (first != Talker.NOBODY) return
            if (other >= SHORTEST_REPLY) first = Talker.SOMEONE_ELSE else if (reader >= LEAST_SPEECH) first = Talker.READER
        }
    }

    private fun readerSamples(block: AudioSpan): Long {
        val protected = block.copy(end = minOf(block.end, protectedThrough))
        return maxOf(spans.sumOf { protected.shared(it) }, delivered.sumOf { protected.shared(it) })
    }

    fun advance(end: Long) {
        floor = maxOf(floor, end - capacity)
        while (spans.isNotEmpty() && spans.first().end <= floor) spans.removeAt(0)
        if (spans.isNotEmpty() && spans.first().start < floor) spans[0] = spans.first().copy(start = floor)
    }

    fun confirm(start: Long, end: Long) {
        var left = maxOf(start, floor)
        if (end <= left) return
        var right = end
        var i = 0
        while (i < spans.size && spans[i].end < left) i++
        while (i < spans.size && spans[i].start <= right) {
            val next = spans.removeAt(i)
            left = minOf(left, next.start)
            right = maxOf(right, next.end)
        }
        spans.add(i, AudioSpan(left, right))
    }

    fun protect(end: Long) {
        protectedThrough = end
    }

    fun skip(start: Long): Long {
        if (start >= protectedThrough) return start
        val span = spans.firstOrNull { it.start <= start && start < it.end } ?: return start
        return minOf(span.end, protectedThrough)
    }

    fun mute(samples: FloatArray, end: Long) {
        val start = end - samples.size
        if (start >= protectedThrough) return
        for (span in spans) {
            val from = maxOf(start, span.start)
            val until = minOf(end, span.end, protectedThrough)
            if (until > from) samples.fill(0f, (from - start).toInt(), (until - start).toInt())
        }
    }

    fun clear() {
        spans.clear()
        delivered = emptyList()
        floor = 0L
        protectedThrough = 0L
    }

    companion object {
        private const val STEP = 1_600L
        private const val PAUSE = 4_800L
        private const val LEAST_SPEECH = 6_400L

        /** Less talk than this is a cough or a door, not an answer. */
        const val SHORTEST_REPLY = 3_200L
    }
}
