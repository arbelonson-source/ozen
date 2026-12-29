package com.arbelonson.ozen.core

internal class HiddenVoiceReplay {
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
}
