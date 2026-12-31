package com.arbelonson.ozen.core

object RecordedTime {
    fun began(now: Long, count: Int, readBefore: Long, rate: Int, stamp: Pair<Long, Long>?, buffered: Int): Long {
        val latest = now - nanos(count.toLong(), rate)
        val (frame, at) = stamp ?: return latest - nanos(buffered.toLong(), rate)
        return minOf(latest, at + nanos(readBefore - frame, rate))
    }

    private fun nanos(frames: Long, rate: Int): Long = frames * 1_000_000_000L / rate
}
