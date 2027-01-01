package com.arbelonson.ozen.core

import java.util.UUID

internal class HiddenVoiceSpans {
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

    fun readerMatches(gate: HiddenVoiceGate, origin: Long, goesOn: (Long) -> Boolean): List<AudioSpan> {
        val found = sortedSetOf<AudioSpan>(compareBy({ it.start }, { it.end }))
        val turn = mutableListOf<AudioSpan>()
        fun finishTurn() {
            val id = UUID.randomUUID()
            for (speech in turn) recent[speech]?.let { gate.heard(id, it.embedding, it.unnamed, speech.start - origin) }
            if (gate.decision(id, true, 0.0) == HiddenVoice.Line.HIDE) found.addAll(turn)
            gate.forget(id)
            turn.clear()
        }
        var before: AudioSpan? = null
        for ((speech, measurement) in recent) {
            if (turn.isNotEmpty() && speech.start - turn.last().end >= HiddenVoiceReplay.PAUSE) finishTurn()
            if (measurement == null || !gate.canJudge(measurement.embedding, speech.start - origin)) {
                finishTurn()
                before = null
                continue
            }
            turn.add(speech)
            if (!gate.isReader(measurement.embedding, measurement.unnamed, speech.start - origin)) {
                before = null
                continue
            }
            before?.let { found.addAll(listOf(it, speech)) }
            before = speech
        }
        finishTurn()
        before?.let { if (goesOn(it.end)) found.add(it) }
        return found.toList()
    }

    fun guests(gate: HiddenVoiceGate): List<AudioSpan> =
        recent.entries.filter { (_, measurement) -> measurement != null && gate.isGuest(measurement.embedding) }.map { it.key }

    fun starts(): List<Long> = recent.keys.map { it.start }

    fun consume(span: AudioSpan, receive: (FloatArray, Float?) -> Unit) {
        if (recent.isEmpty() || span.end <= span.start) return
        advance(span.end)
        for (entry in recent.entries) {
            val measurement = entry.value ?: continue
            if (span.holds(entry.key)) {
                entry.setValue(null)
                receive(measurement.embedding, measurement.unnamed)
            }
        }
    }

    fun clear() {
        recent.clear()
        latest = 0L
    }

    fun readerSpokeLast(gate: HiddenVoiceGate, origin: Long): Boolean {
        for ((speech, measurement) in recent.entries.reversed()) {
            if (measurement == null) continue
            if (gate.isReader(measurement.embedding, measurement.unnamed, speech.start - origin)) return true
            if (gate.isGuest(measurement.embedding)) return false
        }
        return false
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
