package com.arbelonson.ozen.core

import java.util.UUID

internal class HiddenVoiceGate {
    private val windows = mutableMapOf<UUID, MutableList<HiddenVoice.Window>>()
    private val firstMatch = mutableMapOf<UUID, Pair<FloatArray, Float?>>()
    private var saved = emptyList<SpeakerProfile>()
    private var bySize = emptyMap<Int, List<SpeakerProfile>>()
    private var hiddenFrom = HiddenVoice.HIDDEN_FROM
    val enabled: Boolean get() = bySize.isNotEmpty()

    fun setSpeakerProfiles(profiles: List<SpeakerProfile>, size: Int? = null, threshold: Float = HiddenVoice.HIDDEN_FROM) {
        if (saved.isEmpty() && profiles.none { it.hidden }) return
        val hidden = SavedSpeaker.grouping(profiles).filter { it.isHidden }.mapTo(HashSet()) { it.name }
        val next = if (hidden.isEmpty()) emptyList() else profiles
            .filter { (size == null || it.embedding.size == size) && it.embedding.valid() }
            .map { it.copy(hidden = it.name in hidden) }
        // A plain rename leaves the voice unchanged. A merge can change whose words are shown.
        val minimum = maxOf(HiddenVoice.HIDDEN_FROM, threshold)
        val changed = minimum != hiddenFrom || saved.size != next.size || saved.indices.any { !saved[it].sameVoice(next[it]) }
        hiddenFrom = minimum
        saved = next
        bySize = saved.groupBy { it.embedding.size }
            .filterValues { group -> group.any { it.hidden } }
        if (changed) {
            firstMatch.entries.removeAll { (_, sample) -> match(sample.first, sample.second) != HiddenVoice.Window.HIDDEN }
            windows.keys.retainAll(firstMatch.keys)
        }
    }

    private fun SpeakerProfile.sameVoice(other: SpeakerProfile): Boolean =
        id == other.id && hidden == other.hidden && embedding.contentEquals(other.embedding)

    fun heard(id: UUID, embedding: FloatArray, unnamed: Float? = null) {
        val window = match(embedding, unnamed) ?: return
        val line = windows.getOrPut(id) { mutableListOf() }
        if (line.isEmpty() && window == HiddenVoice.Window.HIDDEN) firstMatch[id] = embedding to unnamed
        else firstMatch.remove(id)
        line.add(window)
    }

    fun isGuest(embedding: FloatArray): Boolean = match(embedding, null) == HiddenVoice.Window.SOMEONE_ELSE

    private fun match(embedding: FloatArray, unnamed: Float?): HiddenVoice.Window? {
        val profiles = bySize[embedding.size] ?: return null
        if (!embedding.valid()) return null
        var hidden = Float.NEGATIVE_INFINITY
        var other = unnamed?.takeIf { it.isFinite() }
        for (profile in profiles) {
            val similarity = cosineSimilarity(embedding, profile.embedding)
            if (!similarity.isFinite()) continue
            if (profile.hidden) hidden = maxOf(hidden, similarity) else other = maxOf(other ?: similarity, similarity)
        }
        if (!hidden.isFinite()) return null
        val window = HiddenVoice.window(hidden, other)
        return if (window == HiddenVoice.Window.HIDDEN && hidden < hiddenFrom) HiddenVoice.Window.UNSURE else window
    }

    fun hasReaderEvidence(id: UUID): Boolean {
        val line = windows[id] ?: return false
        return HiddenVoice.Window.HIDDEN in line && HiddenVoice.Window.SOMEONE_ELSE !in line
    }

    fun decision(id: UUID, ended: Boolean, waited: Double): HiddenVoice.Line =
        if (enabled) HiddenVoice.line(windows[id].orEmpty(), ended, waited) else HiddenVoice.Line.SHOW

    fun split(id: UUID, tail: UUID, count: Int) {
        if (id == tail || count <= 0) return
        val line = windows[id] ?: return
        firstMatch.remove(tail)
        val moved = line.subList((line.size - count).coerceAtLeast(0), line.size)
        windows.getOrPut(tail) { mutableListOf() }.addAll(0, moved)
        moved.clear()
        if (line.isEmpty()) forget(id)
    }

    fun forget(id: UUID) {
        firstMatch.remove(id)
        windows.remove(id)
    }

    fun clear() {
        firstMatch.clear()
        windows.clear()
    }

    private fun FloatArray.valid(): Boolean {
        var norm = 0f
        for (sample in this) norm += sample * sample
        return norm > 0f && norm.isFinite()
    }
}
