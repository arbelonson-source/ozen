package com.arbelonson.ozen.core

internal class HiddenVoiceSpans(private val retainPending: Boolean = false) {
    private class Measurement(val embedding: FloatArray, val unnamed: Float?)

    private val recent = LinkedHashMap<AudioSpan, Measurement?>()
    private var latest = 0L

    fun add(embedding: FloatArray, speech: AudioSpan, unnamed: Float? = null) {
        if (speech.end <= speech.start) return
        advance(speech.end)
        if (speech.end < latest - HISTORY || speech in recent) return
        recent[speech] = Measurement(embedding.copyOf(), unnamed)
        if (recent.size > LIMIT) recent.remove(recent.keys.first())
    }

    fun restoreReplay(source: HiddenVoiceSpans, end: Long, samples: Long) {
        if (samples <= 0L) return
        val replay = AudioSpan(end - samples, end)
        for ((speech, measurement) in source.recent) {
            if (measurement == null || speech.end > end || !replay.holds(speech)) continue
            add(measurement.embedding, AudioSpan(speech.start - end, speech.end - end), measurement.unnamed)
        }
    }

    fun consume(span: AudioSpan, timed: Boolean = false, receive: (FloatArray, Float?) -> Unit) {
        if (recent.isEmpty() || span.end <= span.start) return
        advance(span.end)
        val oldest = (if (timed) span.end else latest) - HISTORY
        for (entry in recent.entries) {
            val measurement = entry.value ?: continue
            if (entry.key.end >= oldest && span.holds(entry.key)) {
                entry.setValue(null)
                receive(measurement.embedding, measurement.unnamed)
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
        if (!retainPending) recent.keys.removeAll { it.end < latest - HISTORY }
    }

    private companion object {
        const val HISTORY = 30L * RecognitionRequestPolicy.SAMPLE_RATE
        const val LIMIT = 128
    }
}
