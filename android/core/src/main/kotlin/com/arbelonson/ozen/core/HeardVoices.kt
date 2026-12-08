package com.arbelonson.ozen.core

internal data class AudioSpan(val start: Long, val end: Long) {
    fun holds(speech: AudioSpan): Boolean {
        val shared = minOf(end, speech.end) - maxOf(start, speech.start)
        return shared > 0 && shared * 2 >= speech.end - speech.start
    }
}

internal class HeardVoices {
    private class Heard(val cluster: Int, val speech: AudioSpan)

    private val heard = ArrayDeque<Heard>()

    fun add(cluster: Int, speech: AudioSpan) {
        heard.addLast(Heard(cluster, speech))
        if (heard.size > LIMIT) heard.removeFirst()
    }

    fun voice(during: AudioSpan): Int? {
        val inside = heard.filter { during.holds(it.speech) }
        val samples = HashMap<Int, Long>()
        for (one in inside) samples[one.cluster] = (samples[one.cluster] ?: 0L) + one.speech.end - one.speech.start
        return inside.asReversed().maxByOrNull { samples.getValue(it.cluster) }?.cluster
    }

    fun clear() = heard.clear()

    private companion object {
        const val LIMIT = 128
    }
}
