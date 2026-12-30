package com.arbelonson.ozen

import com.arbelonson.ozen.core.SpeakerColorSlots
import com.arbelonson.ozen.core.TranscriptSegment

internal class CaptionVoices {
    private class Voice(val cluster: Int, val first: Int) {
        var name: String? = null
    }

    private val voices = ArrayList<Voice>()
    private var people: List<Pair<Int?, String?>> = emptyList()
    private var slots: List<Int?> = emptyList()

    fun update(segments: List<TranscriptSegment>, unchanged: Int, speakerName: (TranscriptSegment) -> String?) {
        voices.removeAll { it.first >= unchanged }
        for (index in unchanged until segments.size) {
            val cluster = segments[index].speakerClusterID ?: continue
            if (indexOf(cluster) < 0) voices.add(Voice(cluster, index))
        }
        for (voice in voices) voice.name = speakerName(segments[voice.first])
        val now = voices.map { Pair<Int?, String?>(it.cluster, it.name) }
        if (now == people) return
        people = now
        val assigned = SpeakerColorSlots.of(now)
        slots = voices.map { assigned.slot(it.cluster, it.name) }
    }

    private fun indexOf(cluster: Int): Int {
        for (index in voices.indices) if (voices[index].cluster == cluster) return index
        return -1
    }

    fun name(cluster: Int?): String? {
        cluster ?: return null
        return voices.getOrNull(indexOf(cluster))?.name
    }

    fun slot(cluster: Int?): Int? {
        cluster ?: return null
        return slots.getOrNull(indexOf(cluster))
    }

    fun clear() {
        voices.clear()
        people = emptyList()
        slots = emptyList()
    }
}
