package com.arbelonson.ozen.core

internal class HiddenVoiceReplay {
    enum class Talker { READER, SOMEONE_ELSE, NOBODY }

    private val spans = mutableListOf<AudioSpan>()
    private var delivered: List<AudioSpan> = emptyList()

    // What a backup was given as silence in the reader's place.
    private var muted: List<AudioSpan> = emptyList()

    // Where a backup's audio began. The reader's part before it was left out.
    private var backupFrom: Long? = null

    // Talk straight after the reader's that no voice check has covered. It
    // can be theirs or a guest's: a line stays private with it only if
    // nobody else is heard there.
    private val unclear = mutableListOf<AudioSpan>()
    private val capacity = (CaptionPipeline.REPLAY_MAX_SECONDS * RecognitionRequestPolicy.SAMPLE_RATE).toLong()
    private var floor = 0L
    private var protectedThrough = 0L

    fun startRun(start: Long, replayed: Long) {
        if (replayed == 0L) return clear()
        val first = start - replayed
        backupFrom = first
        delivered = spans.mapNotNull {
            val from = maxOf(first, it.start)
            val until = minOf(start, it.end)
            if (from < until) AudioSpan(from, until) else null
        }
        muted = delivered.mapNotNull { span -> span.copy(end = minOf(span.end, protectedThrough)).takeIf { it.start < it.end } }
    }

    val hasProtectedAudio: Boolean get() = protectedThrough > 0 && (spans.isNotEmpty() || delivered.isNotEmpty())

    fun covers(start: Long, end: Long): Boolean =
        end <= protectedThrough && (delivered.any { it.start <= start && it.end >= end } || skip(start) >= end)

    /**
     * Who talks between two microphone positions, and for how long. The
     * silence a recognizer adds to the end of a line can reach into the next
     * one. That talk still goes on where this line ends.
     */
    fun talk(start: Long, end: Long, audio: RecentAudio, threshold: Float): Talk {
        val talk = tally(loudBlocks(start, end, audio, threshold))
        if (loudBlocks(end, minOf(end + STEP, audio.totalAppended), audio, threshold).isNotEmpty()) {
            val whole = tally(loudBlocks(start, end - PAUSE, audio, threshold))
            talk.other = whole.other
            talk.reply = whole.reply
        }
        return talk
    }

    private fun tally(blocks: List<AudioSpan>) = Talk().also { talk ->
        var readerThrough: Long? = null
        for (block in blocks) {
            val known = readerSamples(block)
            val silenced = minOf(known, muted.sumOf { block.shared(it) })
            val size = block.end - block.start
            val unknown = minOf(size - known, unclear.maxOfOrNull { block.shared(it) } ?: 0L)
            talk.add(size, own = known - silenced, unheard = silenced + unknown)
            if (known + unknown > 0 || block.start == readerThrough) readerThrough = block.end else talk.reply += size
        }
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

        /**
         * What someone else says after a break, however short. Talk that runs
         * on from the reader's can be their own sentence.
         */
        var reply = 0L

        /** Speech that is unclear, or that a backup never got. */
        var unheard = 0L
            private set

        fun add(samples: Long, own: Long, unheard: Long) {
            reader += own
            this.unheard += unheard
            other += samples - own - unheard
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
        // A backup can still owe the end of the window it was given.
        unclear.removeAll { it.end <= floor && (delivered.isEmpty() || it.end <= delivered.first().start) }
    }

    /**
     * Whether any of this can still be the reader's. A line of its own after
     * theirs is a guest's, unless a backup never got the reader's part and
     * could only hear the end of it.
     */
    fun touches(start: Long, end: Long): Boolean = AudioSpan(start, end).let { range ->
        readerSamples(range) > 0 || unclear.any { tail ->
            range.shared(tail) > 0 && (backupFrom?.let { it >= tail.start && it < tail.end } == true ||
                muted.any { it.start < tail.start && tail.start <= it.end })
        }
    }

    /** Whether talk goes on from here, with no real pause, for long enough to get a voice check. */
    fun goesOn(after: Long, audio: RecentAudio, threshold: Float): Boolean {
        var through = after
        var heard = 0L
        for (block in loudBlocks(after, audio.totalAppended, audio, threshold)) {
            if (block.start - through >= PAUSE) break
            heard += block.end - block.start
            through = block.end
        }
        return heard >= LEAST_SPEECH
    }

    /**
     * Keeps what the reader has already said private, without their voice
     * print. Quiet around a match goes with it, sample by sample.
     */
    fun protect(matches: List<AudioSpan>, audio: RecentAudio, floor: Float, threshold: Float, nextCheck: (Long) -> Long?) {
        val samples = if (matches.isEmpty()) FloatArray(0) else audio.samples()
        val first = audio.totalAppended - samples.size
        fun quiet(position: Long): Boolean {
            val index = position - first
            return index >= 0 && index < samples.size && kotlin.math.abs(samples[index.toInt()]) < floor
        }
        for (match in matches) {
            var start = match.start
            var through = match.end
            while (quiet(start - 1)) start--
            while (quiet(through)) through++
            confirm(start, through)
            // The end of a sentence can be too short for a voice check, or
            // still waiting for one. Any quiet ends it: a quick answer can
            // be next. As much talk as a full window gets a check of its
            // own, so a guest's longer reply is never taken for it.
            val limit = minOf(match.end + WINDOW, audio.totalAppended, nextCheck(match.end) ?: Long.MAX_VALUE)
            var tail = match.end
            for (block in loudBlocks(match.end, limit, audio, threshold)) {
                if (block.start > tail) break
                tail = block.end
            }
            if (tail > match.end && tail - match.end < WINDOW) unclear.add(AudioSpan(match.end, tail))
        }
        protectedThrough = audio.totalAppended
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
        unclear.clear()
        delivered = emptyList()
        muted = emptyList()
        backupFrom = null
        floor = 0L
        protectedThrough = 0L
    }

    companion object {
        private const val STEP = 1_600L
        private const val WINDOW = 24_000L
        const val LEAST_SPEECH = 6_400L

        /** Less talk than this is a cough or a door, not an answer. */
        const val SHORTEST_REPLY = 3_200L

        /** A shorter pause doesn't end a turn, as in the voice check. */
        const val PAUSE = 4_800L
    }
}
