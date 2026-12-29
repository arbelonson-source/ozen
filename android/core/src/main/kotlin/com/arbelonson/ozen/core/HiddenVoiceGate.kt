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

    private class Sample(
        val window: HiddenVoice.Window, val voice: FloatArray, val hidden: Float,
        val other: Float?, val savedGuestLeads: Boolean, val reader: UUID?,
    ) {
        var checkedEnding = false
        fun favorsReader(score: Float): Boolean = score >= WEAKEST &&
            (other == null || other < HiddenVoice.SOMEONE_ELSE_BELOW && score - other >= HiddenVoice.LEAD)
    }
    private val samples = mutableMapOf<UUID, MutableList<Sample>>()
    // A guest can be split off after the reader. Keep the endpoint,
    // so only a line ending at that exact window can use the repeat rule.
    private val weakEndingAt = mutableMapOf<UUID, Int>()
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
            breakContinuity()
            samples.clear()
            weakEndingAt.clear()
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

    fun heard(id: UUID, embedding: FloatArray, unnamed: Float? = null, start: Long = 0L, ending: UUID? = null) {
        val sample = match(embedding, unnamed, start) ?: return
        sample.checkedEnding = ending != null && ending == sample.reader
        val window = sample.window
        val line = windows.getOrPut(id) { mutableListOf() }
        if (line.isEmpty()) matches[id] = mutableListOf()
        if (line.size >= MAX_WINDOWS) matches.remove(id)
        matches[id]?.add(if (window == HiddenVoice.Window.HIDDEN) Match(embedding, unnamed) else null)
        line.add(window)
        // A guest vote still wins unless the whole line repeats a recent caption.
        val prior = samples[id]
        if (embedding.size == 512 && window == HiddenVoice.Window.SOMEONE_ELSE &&
            sample.hidden >= COMPETING_FROM && (sample.other ?: Float.NEGATIVE_INFINITY) + HiddenVoice.LEAD <= sample.hidden &&
            prior != null && prior.size in HiddenVoice.WINDOWS_IN_A_ROW until MAX_WINDOWS &&
            prior.all { it.reader == sample.reader && it.window == HiddenVoice.Window.HIDDEN && it.hidden >= hiddenFrom + MARGIN }
        ) weakEndingAt[id] = line.size
        // Retain references only for a short, intact CAM++ turn. Never
        // judge a longer conversation from a subset of its windows.
        if (line.size == 1 && embedding.size == 512) samples[id] = mutableListOf()
        if (line.size > MAX_WINDOWS || embedding.size != 512 || (!sample.checkedEnding && !sample.favorsReader(sample.hidden))) samples.remove(id)
        samples[id]?.add(sample)
    }

    fun isReader(embedding: FloatArray, unnamed: Float?, start: Long): Boolean =
        match(embedding, unnamed, start)?.window == HiddenVoice.Window.HIDDEN

    fun isGuest(embedding: FloatArray): Boolean = match(embedding, null)?.window == HiddenVoice.Window.SOMEONE_ELSE

    private fun match(embedding: FloatArray, unnamed: Float?, start: Long = 0L): Sample? {
        val profiles = bySize[embedding.size] ?: return null
        if (!embedding.valid()) return null
        var reader: UUID? = null
        var hidden = Float.NEGATIVE_INFINITY
        var other: Float? = null
        for (profile in profiles) {
            val similarity = cosineSimilarity(embedding, profile.embedding)
            if (!similarity.isFinite()) continue
            if (profile.hidden && start < (hiddenUntil[profile.id] ?: Long.MAX_VALUE)) {
                if (similarity > hidden) {
                    hidden = similarity
                    reader = profile.id
                }
            } else other = maxOf(other ?: similarity, similarity)
        }
        if (!hidden.isFinite()) return null
        val savedGuestLeads = other != null && other >= hidden
        if (unnamed != null && unnamed.isFinite()) other = maxOf(other ?: unnamed, unnamed)
        val window = HiddenVoice.window(hidden, other)
        val vote = if (window == HiddenVoice.Window.HIDDEN && hidden < hiddenFrom) HiddenVoice.Window.UNSURE else window
        return Sample(vote, embedding, hidden, other, savedGuestLeads, reader)
    }

    private class Previous(
        val reader: UUID, val end: Long, val voice: FloatArray, val earlier: FloatArray?, val audio: FloatArray?,
    )
    private var previous: Previous? = null

    fun breakContinuity() { previous = null }

    fun precedingAudio(start: Long): FloatArray? = previous?.takeIf { it.end == start }?.audio

    // A short final syllable can sound unlike the reader in isolation.
    // Only two consecutive full matches to the same voice can lend it context.
    fun checkedEnding(
        voice: FloatArray, speech: AudioSpan, full: FloatArray?, unpadded: FloatArray?, overlap: FloatArray?,
        adjacent: FloatArray?, competitor: (FloatArray) -> Float?,
    ): UUID? {
        val prior = previous?.takeIf { it.end == speech.start }
        previous = null
        if (voice.size != 512 || (full == null && overlap == null)) return null
        val raw = match(voice, competitor(voice), speech.start) ?: return null
        val reader = raw.reader ?: return null
        if (full != null && raw.window == HiddenVoice.Window.HIDDEN && raw.favorsReader(raw.hidden)) {
            val earlier = prior?.takeIf { it.reader == reader }?.voice
            previous = Previous(reader, speech.end, voice, earlier, full.takeIf { earlier != null })
        }
        if (prior?.reader != reader || prior.earlier == null || unpadded == null || overlap == null ||
            adjacent == null || adjacent.size != 512 || !adjacent.valid() ||
            raw.window == HiddenVoice.Window.HIDDEN || raw.savedGuestLeads || raw.hidden < COMPETING_FROM ||
            (raw.other != null && (raw.other >= HiddenVoice.SOMEONE_ELSE_BELOW || raw.other > raw.hidden + MARGIN))
        ) return null
        // Repeating a short reply or borrowing the reader's voice can both
        // make it sound like the reader. The word itself must also agree.
        val word = match(unpadded, competitor(unpadded), speech.start) ?: return null
        if (word.reader != reader || word.hidden < HiddenVoice.SOMEONE_ELSE_BELOW - HiddenVoice.LEAD ||
            (word.other != null && word.other >= word.hidden)
        ) return null
        val combined = match(overlap, competitor(overlap), speech.start) ?: return null
        val strong = hiddenFrom + MARGIN
        if (combined.reader != reader || combined.hidden < strong || !combined.favorsReader(combined.hidden)) return null

        val floor = HiddenVoice.SOMEONE_ELSE_BELOW
        val first = cosineSimilarity(unpadded, prior.earlier)
        val second = cosineSimilarity(unpadded, prior.voice)
        val short = cosineSimilarity(unpadded, adjacent)
        val joinedFirst = cosineSimilarity(overlap, prior.earlier)
        val joinedSecond = cosineSimilarity(overlap, prior.voice)
        val joinedWord = cosineSimilarity(overlap, unpadded)

        // A mixed window can sound like the reader even when a guest replies.
        // Ask the word alone to match, or to gain a clear lead when the
        // previous voice is shortened to the same duration.
        val durationGain = short >= word.hidden && short >= maxOf(first, second) + MARGIN
        val direct = minOf(first, second, word.hidden) >= floor && maxOf(first, second) >= hiddenFrom
        val consistent = minOf(raw.hidden, word.hidden, second, short) >= floor + MARGIN && first >= WEAKEST
        if ((word.window == HiddenVoice.Window.HIDDEN || durationGain) && (direct || consistent) &&
            joinedFirst >= floor && joinedSecond >= hiddenFrom && joinedWord >= hiddenFrom
        ) {
            return reader
        }

        // Only blame a weak word on its length if shortening the previous
        // voice also breaks its match, or the two short clips match directly.
        if (word.hidden < floor && short < hiddenFrom && cosineSimilarity(adjacent, prior.voice) >= hiddenFrom) return null
        if (minOf(joinedFirst, joinedSecond) < strong || joinedWord < WEAKEST ||
            short < WEAKEST || short < maxOf(first, second, word.hidden) + MARGIN
        ) return null
        val neighbor = match(adjacent, null, speech.start) ?: return null
        return if (neighbor.reader == reader && neighbor.favorsReader(neighbor.hidden) &&
            (word.hidden + neighbor.hidden) * 0.5f >= floor
        ) reader else null
    }

    fun hasWeakReaderEnding(id: UUID): Boolean = weakEndingAt[id]?.let { it == windows[id]?.size } == true

    fun beganWithReader(id: UUID): Boolean {
        val turn = samples[id] ?: return false
        val reader = turn.firstOrNull()?.reader ?: return false
        return turn.size >= HiddenVoice.WINDOWS_IN_A_ROW && turn.take(HiddenVoice.WINDOWS_IN_A_ROW).all {
            it.reader == reader && it.window == HiddenVoice.Window.HIDDEN && it.hidden >= hiddenFrom + MARGIN
        }
    }

    fun hasReaderEvidence(id: UUID): Boolean {
        val line = windows[id] ?: return false
        return HiddenVoice.Window.HIDDEN in line && HiddenVoice.Window.SOMEONE_ELSE !in line
    }

    fun mayMatchReader(id: UUID): Boolean = samples[id]?.any { it.window == HiddenVoice.Window.HIDDEN } == true

    fun decision(id: UUID, ended: Boolean, waited: Double): HiddenVoice.Line {
        if (!enabled) return HiddenVoice.Line.SHOW
        val votes = windows[id].orEmpty()
        val answer = HiddenVoice.line(votes, ended, waited)
        val turn = samples[id] ?: return answer
        if (answer == HiddenVoice.Line.HIDE) return answer
        // The extra check can only confirm a whole turn. If the ending is
        // a separate reply, its own unmodified vote decides that line.
        val last = turn.lastOrNull()
        if (last?.checkedEnding == true && turn.size >= 3 &&
            turn.dropLast(1).all { it.window == HiddenVoice.Window.HIDDEN && it.reader == last.reader }
        ) return HiddenVoice.Line.HIDE
        // A marginal syllable can still be followed by a clear reader
        // match or a guest. Don't publish the partial and lose its evidence.
        if (!ended && waited >= HiddenVoice.LONGEST_WAIT && mayMatchReader(id)) return HiddenVoice.Line.UNSURE
        if (ended && turn.size >= 3 && confirmsReader(turn)) return HiddenVoice.Line.HIDE
        return answer
    }

    // A single weak syllable between clear matches can look like a
    // different speaker. Check it against the other windows of this turn.
    // A competing voice or a change at either edge always wins.
    private fun confirmsReader(turn: List<Sample>): Boolean {
        val profiles = bySize[turn.first().voice.size] ?: return false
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
        return profiles.any { reader ->
            if (!reader.hidden || cosineSimilarity(reader.embedding, pooled) < hiddenFrom + HiddenVoice.LEAD) return@any false
            val scores = turn.map { cosineSimilarity(reader.embedding, it.voice) }
            val strong = scores.indices.filter { scores[it] >= hiddenFrom }
            if (strong.size < 2 || strong.size * 2 < turn.size) return@any false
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
        val cut = (line.size - count).coerceAtLeast(0)
        if ((weakEndingAt[id] ?: 0) > cut) weakEndingAt.remove(id)
        weakEndingAt.remove(tail)
        samples.remove(id)
        samples.remove(tail)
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
        weakEndingAt.remove(id)
        samples.remove(id)
        matches.remove(id)
        windows.remove(id)
    }

    fun clear() {
        breakContinuity()
        weakEndingAt.clear()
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
