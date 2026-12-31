package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.math.sqrt

internal class HiddenVoiceGate {
    private val windows = mutableMapOf<UUID, MutableList<HiddenVoice.Window>>()
    // Keep the votes aligned across splits without retaining guest embeddings.
    private class Match(val voice: FloatArray, val unnamed: Float?)
    private val matches = mutableMapOf<UUID, MutableList<Match?>>()
    companion object {
        private const val MAX_WINDOWS = 8
        // Only a small dip below the guest cutoff is eligible. Other
        // weak syllables can fall between the guest and reader thresholds.
        private const val MARGIN = 0.05f
        private const val WEAKEST = HiddenVoice.SOMEONE_ELSE_BELOW - MARGIN
        const val COMPETING_FROM = WEAKEST - HiddenVoice.LEAD
    }

    private class Sample(val window: HiddenVoice.Window, val voice: FloatArray, val hidden: Float, val other: Float?) {
        fun favorsReader(score: Float): Boolean = score >= WEAKEST &&
            (other == null || other < HiddenVoice.SOMEONE_ELSE_BELOW && score - other >= HiddenVoice.LEAD)
    }
    private val samples = mutableMapOf<UUID, MutableList<Sample>>()
    private var saved = emptyList<SpeakerProfile>()
    private var hiddenUntil = emptyMap<UUID, Long>()
    private var lastHiddenSample = 0L
    fun checks(start: Long) = enabled && start < lastHiddenSample
    private var bySize = emptyMap<Int, List<SpeakerProfile>>()
    private var hiddenFrom = HiddenVoice.HIDDEN_FROM
    val enabled: Boolean get() = bySize.isNotEmpty()
    val hiddenProfileIDs: Set<UUID> get() = saved.mapNotNullTo(mutableSetOf()) { if (it.hidden) it.id else null }

    fun setSpeakerProfiles(
        profiles: List<SpeakerProfile>, size: Int? = null, threshold: Float = HiddenVoice.HIDDEN_FROM,
        hiddenUntil: Map<UUID, Long> = emptyMap(),
    ) {
        if (saved.isEmpty() && hiddenUntil.isEmpty() && profiles.none { it.hidden }) return
        val hidden = SavedSpeaker.grouping(profiles).filter { it.isHidden }.mapTo(HashSet()) { it.name }
        lastHiddenSample = if (hidden.isEmpty()) hiddenUntil.values.maxOrNull() ?: 0L else Long.MAX_VALUE
        val next = if (hidden.isEmpty() && hiddenUntil.isEmpty()) emptyList() else profiles
            .filter { (size == null || it.embedding.size == size) && it.embedding.valid() }
            .map { it.copy(hidden = it.name in hidden || it.id in hiddenUntil) }
        // A plain rename leaves the voice unchanged. A merge can change whose words are shown.
        val minimum = maxOf(HiddenVoice.HIDDEN_FROM, threshold)
        val changed = this.hiddenUntil != hiddenUntil || minimum != hiddenFrom || saved.size != next.size || saved.indices.any { !saved[it].sameVoice(next[it]) }
        this.hiddenUntil = hiddenUntil
        hiddenFrom = minimum
        saved = next
        bySize = saved.groupBy { it.embedding.size }
            .filterValues { group -> group.any { it.hidden } }
        if (changed) {
            samples.clear()
            // Preserve a run of clear matches only if all still match.
            // A later guest can finish this line or split onto the next.
            matches.entries.removeAll { (_, turn) ->
                turn.any { it == null || match(it.voice, it.unnamed)?.window != HiddenVoice.Window.HIDDEN }
            }
            windows.keys.retainAll(matches.keys)
        }
    }

    private fun SpeakerProfile.sameVoice(other: SpeakerProfile): Boolean =
        id == other.id && hidden == other.hidden && embedding.contentEquals(other.embedding)

    fun heard(id: UUID, embedding: FloatArray, unnamed: Float? = null, start: Long = 0L) {
        val sample = match(embedding, unnamed, start) ?: return
        val window = sample.window
        val line = windows.getOrPut(id) { mutableListOf() }
        if (line.isEmpty()) matches[id] = mutableListOf()
        if (line.size >= MAX_WINDOWS) matches.remove(id)
        matches[id]?.add(if (window == HiddenVoice.Window.HIDDEN) Match(embedding, unnamed) else null)
        line.add(window)
        // Retain references only for a short, intact CAM++ turn. Never
        // judge a longer conversation from a subset of its windows.
        if (line.size == 1 && embedding.size == 512) samples[id] = mutableListOf()
        if (line.size > MAX_WINDOWS || embedding.size != 512 || !sample.favorsReader(sample.hidden)) samples.remove(id)
        samples[id]?.add(sample)
    }

    /** False once nobody is hidden from this position on. */
    fun canJudge(embedding: FloatArray, start: Long): Boolean = match(embedding, null, start) != null

    fun isReader(embedding: FloatArray, unnamed: Float?, start: Long): Boolean =
        match(embedding, unnamed, start)?.window == HiddenVoice.Window.HIDDEN

    fun isGuest(embedding: FloatArray): Boolean = match(embedding, null)?.window == HiddenVoice.Window.SOMEONE_ELSE

    private fun match(embedding: FloatArray, unnamed: Float?, start: Long = 0L): Sample? {
        val profiles = bySize[embedding.size] ?: return null
        if (!embedding.valid()) return null
        var hidden = Float.NEGATIVE_INFINITY
        var other = unnamed?.takeIf { it.isFinite() }
        for (profile in profiles) {
            val similarity = cosineSimilarity(embedding, profile.embedding)
            if (!similarity.isFinite()) continue
            if (profile.hidden && start < (hiddenUntil[profile.id] ?: Long.MAX_VALUE)) {
                hidden = maxOf(hidden, similarity)
            } else other = maxOf(other ?: similarity, similarity)
        }
        if (!hidden.isFinite()) return null
        val window = HiddenVoice.window(hidden, other)
        val vote = if (window == HiddenVoice.Window.HIDDEN && hidden < hiddenFrom) HiddenVoice.Window.UNSURE else window
        return Sample(vote, embedding, hidden, other)
    }

    fun hasReaderEvidence(id: UUID): Boolean {
        val line = windows[id] ?: return false
        return HiddenVoice.Window.HIDDEN in line && HiddenVoice.Window.SOMEONE_ELSE !in line
    }

    /** One weak syllable within a turn is not a guest. */
    fun heardGuest(id: UUID): Boolean = id !in samples && HiddenVoice.Window.SOMEONE_ELSE in windows[id].orEmpty()

    /** The hidden people whose turn this is if it ends here. */
    fun readers(id: UUID): List<SpeakerProfile> = samples[id]?.let(::readers).orEmpty()

    fun stillHides(reader: SpeakerProfile): Boolean = saved.any { it.hidden && it.sameVoice(reader) }

    fun mayMatchReader(id: UUID): Boolean = samples[id]?.any { it.window == HiddenVoice.Window.HIDDEN } == true

    fun decision(id: UUID, ended: Boolean, waited: Double): HiddenVoice.Line {
        if (!enabled) return HiddenVoice.Line.SHOW
        val votes = windows[id].orEmpty()
        val answer = HiddenVoice.line(votes, ended, waited)
        val turn = samples[id] ?: return answer
        if (answer == HiddenVoice.Line.HIDE) return answer
        // A marginal syllable can still be followed by a clear reader
        // match or a guest. Don't publish the partial and lose its evidence.
        if (!ended && waited >= HiddenVoice.LONGEST_WAIT && mayMatchReader(id)) return HiddenVoice.Line.UNSURE
        if (ended && readers(turn).isNotEmpty()) return HiddenVoice.Line.HIDE
        return answer
    }

    // A single weak syllable between clear matches can look like a
    // different speaker. Check it against the other windows of this turn.
    // A competing voice or a change at either edge always wins.
    private fun readers(turn: List<Sample>): List<SpeakerProfile> {
        if (turn.size < 3) return emptyList()
        val profiles = bySize[turn.first().voice.size] ?: return emptyList()
        fun sum(indices: Iterable<Int>): FloatArray {
            val result = FloatArray(turn.first().voice.size)
            for (i in indices) {
                val voice = turn[i].voice
                val length = sqrt(voice.fold(0f) { total, value -> total + value * value })
                for (j in result.indices) result[j] += voice[j] / length
            }
            return result
        }
        val pooled = sum(turn.indices)
        return profiles.filter { reader ->
            if (!reader.hidden || cosineSimilarity(reader.embedding, pooled) < hiddenFrom + HiddenVoice.LEAD) return@filter false
            val scores = turn.map { cosineSimilarity(reader.embedding, it.voice) }
            val strong = scores.indices.filter { scores[it] >= hiddenFrom }
            if (strong.size < 2 || strong.size * 2 < turn.size) return@filter false
            val reference = sum(strong)
            var dips = 0
            scores.indices.all { i ->
                val score = scores[i]
                if (!turn[i].favorsReader(score)) return@all false
                if (score >= hiddenFrom) return@all true
                if (score < HiddenVoice.SOMEONE_ELSE_BELOW) {
                    if (++dips > 1 || i - 1 !in strong || i + 1 !in strong) return@all false
                }
                val closer = cosineSimilarity(reference, turn[i].voice)
                closer >= HiddenVoice.SOMEONE_ELSE_BELOW + MARGIN && closer > score
            }
        }
    }

    fun split(id: UUID, tail: UUID, count: Int) {
        if (id == tail || count <= 0) return
        val line = windows[id] ?: return
        samples.remove(id)
        samples.remove(tail)
        val cut = (line.size - count).coerceAtLeast(0)
        val moved = line.subList(cut, line.size)
        val target = windows.getOrPut(tail) { mutableListOf() }
        val split = matches[id]?.run { subList(cut, size) }
        if (split != null && moved.size + target.size <= MAX_WINDOWS && (target.isEmpty() || tail in matches)) {
            matches.getOrPut(tail) { mutableListOf() }.addAll(0, split)
        } else {
            matches.remove(tail)
        }
        split?.clear()
        target.addAll(0, moved)
        moved.clear()
        if (line.isEmpty()) forget(id)
    }

    fun forget(id: UUID) {
        samples.remove(id)
        matches.remove(id)
        windows.remove(id)
    }

    fun clear() {
        samples.clear()
        matches.clear()
        windows.clear()
    }

    private fun FloatArray.valid(): Boolean {
        var norm = 0f
        for (sample in this) norm += sample * sample
        return norm > 0f && norm.isFinite()
    }
}
