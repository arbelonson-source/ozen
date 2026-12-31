package com.arbelonson.ozen.core

class RecordedTime(private val rate: Int, private val waiting: Int) {
    private class Read(val frame: Long, val at: Long)

    private val reads = ArrayDeque<Read>()
    private var frames = 0L

    fun reading(now: Long) {
        if (reads.lastOrNull()?.frame == frames) reads.removeLast()
        reads.addLast(Read(frames, now))
        while (reads.size > 1 && isSureAfter(reads[1])) reads.removeFirst()
    }

    fun began(now: Long, count: Int, stamp: Pair<Long, Long>?): Long? {
        val sure = reads.lastOrNull(::isSureAfter)?.at
        val told = stamp?.let { (frame, at) -> at + nanos(frames - frame) }
        frames += count
        val began = if (sure == null || told == null) sure ?: told else maxOf(sure, told)
        return began?.let { minOf(it, now - nanos(count.toLong())) }
    }

    private fun isSureAfter(read: Read): Boolean = read.frame + waiting <= frames

    private fun nanos(frames: Long): Long = frames * 1_000_000_000L / rate
}
