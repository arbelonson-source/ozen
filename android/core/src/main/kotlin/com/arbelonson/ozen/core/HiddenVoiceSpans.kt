package com.arbelonson.ozen.core

import java.util.UUID

internal class HiddenVoiceSpans {
    private class Measurement(val embedding: FloatArray, val unnamed: Float?, val ending: UUID?)

    private val recent = LinkedHashMap<AudioSpan, Measurement?>()
    private var latest = 0L

    fun add(embedding: FloatArray, speech: AudioSpan, unnamed: Float? = null, ending: UUID? = null) {
        if (speech.end <= speech.start) return
        advance(speech.end)
        if (speech.end < latest - HISTORY || speech in recent) return
        recent[speech] = Measurement(embedding.copyOf(), unnamed, ending)
        if (recent.size > LIMIT) recent.remove(recent.keys.first())
    }

    fun restoreReplay(source: HiddenVoiceSpans, end: Long, samples: Long) {
        if (samples <= 0L) return
        val replay = AudioSpan(end - samples, end)
        for ((speech, measurement) in source.recent) {
            if (measurement == null || speech.end > end || !replay.holds(speech)) continue
            add(measurement.embedding, AudioSpan(speech.start - end, speech.end - end), measurement.unnamed, measurement.ending)
        }
    }

    // A reader can be identified before the recognizer sends any words.
    // Replay offsets are negative. Keep only the ranges, joining them over
    // pauses only when every retained sample is below the speech floor.
    fun readerRanges(gate: HiddenVoiceGate, origin: Long, audio: RecentAudio, floor: Float): List<AudioSpan> {
        if (recent.isEmpty()) return emptyList()
        val samples = audio.samples()
        val first = audio.totalAppended - samples.size - origin
        fun quiet(position: Long): Boolean {
            val index = position - first
            return index >= 0 && index < samples.size && kotlin.math.abs(samples[index.toInt()]) < floor
        }
        val matches = mutableListOf<AudioSpan>()
        var count = 0
        var start = 0L
        var through = 0L
        for ((speech, measurement) in recent) {
            // A completed line already consumed its windows. Only the
            // preceding uncaptioned speech can claim a checked ending.
            val ending = count >= HiddenVoice.WINDOWS_IN_A_ROW && through >= speech.start &&
                measurement?.ending?.let { it in gate.hiddenProfileIDs } == true
            if (measurement == null || (!ending && !gate.isReader(measurement.embedding, measurement.unnamed, speech.start))) {
                count = 0
                continue
            }
            if (count == 0 || through < speech.start) {
                start = speech.start
                while (quiet(start - 1)) start--
                count = 0
            }
            count++
            through = speech.end
            while (quiet(through)) through++
            if (count >= HiddenVoice.WINDOWS_IN_A_ROW) matches.add(AudioSpan(origin + start, origin + through))
        }
        return matches
    }

    fun consume(span: AudioSpan, receive: (FloatArray, Float?, UUID?) -> Unit) {
        if (recent.isEmpty() || span.end <= span.start) return
        advance(span.end)
        for (entry in recent.entries) {
            val measurement = entry.value ?: continue
            if (span.holds(entry.key)) {
                entry.setValue(null)
                receive(measurement.embedding, measurement.unnamed, measurement.ending)
            }
        }
    }

    fun clear() {
        recent.clear()
        latest = 0L
    }

    private fun advance(end: Long) {
        if (end <= latest) return
        latest = end
        recent.keys.removeAll { it.end < latest - HISTORY }
    }

    private companion object {
        const val HISTORY = 30L * RecognitionRequestPolicy.SAMPLE_RATE
        const val LIMIT = 128
    }
}
