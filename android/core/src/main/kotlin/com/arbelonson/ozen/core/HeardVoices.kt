package com.arbelonson.ozen.core

internal data class AudioSpan(val start: Long, val end: Long) {
    fun shared(speech: AudioSpan): Long = maxOf(0L, minOf(end, speech.end) - maxOf(start, speech.start))

    fun holds(speech: AudioSpan): Boolean = shared(speech) > 0 && shared(speech) * 2 >= speech.end - speech.start
}

internal class VoicePrint(val embedding: FloatArray, val isClear: Boolean)

internal class HeardVoices {
    class Heard(val cluster: Int, val speech: AudioSpan, val print: VoicePrint)

    private val heard = ArrayDeque<Heard>()

    fun add(cluster: Int, speech: AudioSpan, print: VoicePrint) {
        heard.addLast(Heard(cluster, speech, print))
        if (heard.size > LIMIT) heard.removeFirst()
    }

    fun voice(during: AudioSpan): Heard? {
        val inside = heard.filter { during.holds(it.speech) }
        val samples = HashMap<Int, Long>()
        for (one in inside) samples[one.cluster] = (samples[one.cluster] ?: 0L) + during.shared(one.speech)
        val best = inside.asReversed().maxByOrNull { samples.getValue(it.cluster) } ?: return null
        val own = inside.filter { it.cluster == best.cluster }
        return own.lastOrNull { it.print.isClear } ?: own.last()
    }

    fun clear() = heard.clear()

    private companion object {
        const val LIMIT = 128
    }
}
