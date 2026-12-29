package com.arbelonson.ozen.core

import java.util.UUID

/** The stabilizer keeps the engine's full text. Only releases from this queue
 * reach the public transcript, the announcer, saved history and keyword alerts. */
internal class CaptionPipelineVisibility {
    private val gate = HiddenVoiceGate()
    private var lastReadback: HiddenVoiceRepeat.Readback? = null
    private val voices = HiddenVoiceSpans()
    private val replay = HiddenVoiceSpans()
    private var origin = 0L
    private var lastSpeech = 0L
    private var buffered: AudioSpan? = null
    private val held = linkedMapOf<UUID, Held>()
    private val withheld = mutableSetOf<UUID>()
    private var reading: AudioSpan? = null
    private var readerLine: UUID? = null
    private var through = 0L
    private var samplesRead = 0L
    val hiddenReplay = HiddenVoiceReplay()
    var ignoreThrough = 0L
        private set
    private var recentAt = Double.NEGATIVE_INFINITY
    private var unclaimedFrom = 0L

    private class Held(var line: TranscriptSegment, var since: Double, var from: Long) {
        var span: AudioSpan? = null
        var movedToNewAudio = false
        var until = 0L
        var queuedThrough = 0L
        var wasVisible = false
        var updated = true
        var matchedBeforeEdit = false
        var pooledBeforeEdit = false
        val earlierMatch: Boolean get() = matchedBeforeEdit || pooledBeforeEdit
        var matchedPrefix: AudioSpan? = null
        var cutOff = false
        var timedFinal = false
        var repeat: Readback? = null
        var deadline: Double? = since + HiddenVoice.LONGEST_WAIT
    }

    // A late final can arrive after other people have spoken or the
    // original sentence has aged out of the recent captions.
    private class Readback(val shown: List<TranscriptSegment>, val at: Double, val readerEvidence: Boolean)

    val enabled: Boolean get() = gate.enabled
    val hiddenProfileIDs: Set<UUID> get() = gate.hiddenProfileIDs
    fun withheld(id: UUID): Boolean = id in withheld
    fun pendingLineIDs(): Set<UUID> = held.keys.toSet()
    fun pending(id: UUID): Boolean = id in held
    val pending: Boolean get() = held.isNotEmpty()
    val deadline: Double? get() = held.values.firstOrNull { it.updated }?.deadline

    private fun Held.hasBufferedSpeech(): Boolean = buffered?.let { speech ->
        span?.holds(speech) ?: (speech.end > from && (!line.isSettled || speech.start < until))
    } == true

    fun readerRanges(audio: RecentAudio, floor: Float) = voices.readerRanges(gate, origin, audio, floor)

    fun setSpeakerProfiles(
        profiles: List<SpeakerProfile>, size: Int? = null, threshold: Float = HiddenVoice.HIDDEN_FROM,
        hiddenUntil: Map<UUID, Long> = emptyMap(),
    ) {
        // A rename can replace the classifier's samples before a pending
        // final arrives. Never let it erase a match already made.
        fun matched(id: UUID): Boolean {
            val item = held.getValue(id)
            if (gate.decision(id, item.line.isSettled, 0.0) == HiddenVoice.Line.HIDE) return true
            // As on Pause, keep a reader's earlier words private if the edit
            // would cancel the next check on this very line.
            val checking = reading?.let { item.span?.holds(it) ?: (readerLine == id) } == true
            return (checking || item.queuedThrough > samplesRead || item.hasBufferedSpeech()) && gate.hasReaderEvidence(id)
        }
        val before = held.keys.filterTo(mutableSetOf(), ::matched)
        // A mixed turn can already match the reader if it ends here. Keep
        // that verdict across edits without combining old and new windows.
        fun pooled(id: UUID) = gate.decision(id, true, 0.0) == HiddenVoice.Line.HIDE
        val turns = held.keys.filter { it !in before && pooled(it) }
        lastReadback = null
        gate.setSpeakerProfiles(profiles, size, threshold, hiddenUntil)
        for (id in before) {
            if (!matched(id)) held[id]?.matchedBeforeEdit = true
        }
        for (id in turns) {
            if (!pooled(id)) held.getValue(id).pooledBeforeEdit = true
        }
        if (!enabled) {
            voices.clear()
            replay.clear()
            reading = null
            readerLine = null
            buffered = null
        }
    }

    fun offer(
        line: TranscriptSegment, span: AudioSpan?, samples: Long, now: Double,
        wasVisible: Boolean = false, timedFinal: Boolean = line.isSettled && span != null,
        cutOff: Boolean = false,
    ) {
        if (line.id in withheld) return
        val previous = held[line.id]
        // The actual final can move to a guest before the first display deadline.
        if (previous?.span != null && previous.span != span && previous.matchedPrefix == null &&
            gate.decision(line.id, previous.line.isSettled, 0.0) == HiddenVoice.Line.HIDE
        ) rememberReader(previous)
        val first = previous == null || (previous.line.isProvisionalCommit && !previous.cutOff)
        val item = held.getOrPut(line.id) { Held(line, now, unclaimedFrom) }
        if (item.wasVisible && !item.updated) {
            item.since = now
            item.deadline = now + HiddenVoice.LONGEST_WAIT
        }
        if (wasVisible) item.wasVisible = true
        if (cutOff) item.cutOff = true
        item.timedFinal = timedFinal && span != null
        item.line = line
        item.updated = true
        // A timeout or Stop can reuse cached preview bounds. Only a
        // final with its own timing can move a confirmed reader match.
        if (span != null && (item.matchedPrefix == null || timedFinal)) {
            if (item.span?.shared(span) == 0L) item.movedToNewAudio = true
            item.span = span
        }
        item.until = item.span?.end ?: maxOf(item.until, samples)
        item.queuedThrough = maxOf(item.queuedThrough, minOf(samples, item.until))
        val active = reading
        if (readerLine == null && active != null && (span == null || span.holds(active))) readerLine = line.id
        // A recognizer without sample positions can deliver its first words
        // after speech stopped. Consume only unclaimed speech since the last
        // line, never the clusterer's remembered speaker or a reused print.
        val own = when {
            item.matchedPrefix != null -> item.span?.takeUnless { it == item.matchedPrefix }
            item.span != null -> item.span
            first && now - recentAt in 0.0..HiddenVoice.LONGEST_WAIT ->
                AudioSpan(maxOf(unclaimedFrom, lastSpeech - FRESH_SAMPLES), lastSpeech)
            else -> null
        }
        if (own != null) voices.consume(own) { voice, other, ending -> gate.heard(line.id, voice, other, own.start, ending) }
        if (line.isCommitted) unclaimedFrom = maxOf(unclaimedFrom, item.until)
    }

    fun beginWindow(id: UUID?, speech: AudioSpan) {
        buffered = null
        if (speech.end <= ignoreThrough) return
        reading = speech
        readerLine = id?.takeIf { held[it]?.span?.holds(speech) != false }
            ?: held.values.firstOrNull { !it.line.isProvisionalCommit && it.span == null && it.until == it.from }?.line?.id
    }

    private fun competitor(embedding: FloatArray, clusters: List<SpeakerCluster>): Float? {
        // Measure before the current window is added to a centroid. An
        // unnamed cluster can be the reader too, so only a clear guest
        // competes with the saved voices.
        var other: Float? = null
        for (cluster in clusters) {
            if (cluster.name != null) continue
            val score = cosineSimilarity(embedding, cluster.centroid)
            if (score >= HiddenVoiceGate.COMPETING_FROM && (other == null || score > other) && gate.isGuest(cluster.centroid)) {
                other = score
            }
        }
        return other
    }

    fun precedingAudio(start: Long) = gate.precedingAudio(start)

    fun checkedEnding(
        voice: FloatArray, speech: AudioSpan, full: FloatArray?, unpadded: FloatArray?, overlap: FloatArray?,
        adjacent: FloatArray?, clusters: List<SpeakerCluster>,
    ): UUID? = if (reading !== speech) null else gate.checkedEnding(voice, speech, full, unpadded, overlap, adjacent) {
        competitor(it, clusters)
    }

    fun endWindow(
        id: UUID?,
        speech: AudioSpan,
        embedding: FloatArray?,
        end: Long,
        now: Double,
        clusters: List<SpeakerCluster> = emptyList(),
        ending: UUID? = null,
    ): Boolean {
        if (reading !== speech) return false
        through = maxOf(through, end)
        // The previous preview can finish while the next turn is being
        // measured. Only discard its late window if it owned that speech.
        val candidate = id?.takeUnless { it in withheld } ?: readerLine
        reading = null
        readerLine = null
        if (embedding == null || !enabled) return true
        val other = competitor(embedding, clusters)
        replay.add(embedding, AudioSpan(origin + speech.start, origin + speech.end), other, ending)
        // A final can trim the next speaker off a reader's partial.
        // Leave new measurements unclaimed until we have its revised bounds.
        val matching = held.values.firstOrNull { it.span != it.matchedPrefix && it.span?.holds(speech) == true }
        if (matching == null && candidate != null && candidate in withheld) return true
        val target = matching ?: candidate?.let { held[it] }?.takeIf { it.span == null }
            ?: held.values.firstOrNull { it.span == null && it.until >= speech.end }
        if (target != null) {
            gate.heard(target.line.id, embedding, other, speech.start, ending)
            unclaimedFrom = maxOf(unclaimedFrom, speech.end)
        } else {
            voices.add(embedding, speech, other, ending)
            lastSpeech = speech.end
            recentAt = now
        }
        return true
    }

    private fun rememberReader(item: Held) {
        val span = item.span
        val start = when {
            span == null -> item.from
            item.wasVisible -> maxOf(span.start, item.from)
            else -> span.start
        }
        hiddenReplay.confirm(origin + start, origin + minOf(span?.end ?: through, through))
    }

    // Clear leaves the decoder running. Keep only its exclusions until Stop.
    fun discardReplay() {
        replay.clear()
    }

    fun startRun(start: Long, replayed: Long, now: () -> Double) {
        // Tokens from the previous stream are fenced by runID.
        withheld.clear()
        origin = start
        // Keep only the active handover alongside the moving microphone
        // window. A late final can arrive after its first samples age out.
        hiddenReplay.startRun(start, replayed)
        if (!enabled) return
        if (replayed == 0L) {
            replay.clear()
        } else {
            voices.restoreReplay(replay, start, replayed)
            unclaimedFrom = -replayed
            recentAt = now()
        }
    }

    fun bufferedSpeech(start: Long, end: Long) {
        buffered = if (end > ignoreThrough) AudioSpan(start, end) else null
    }

    fun received(end: Long) {
        samplesRead = maxOf(samplesRead, end)
        hiddenReplay.advance(origin + samplesRead)
    }

    fun startAt(samples: Long) {
        gate.breakContinuity()
        replay.clear()
        ignoreThrough = maxOf(0L, samples)
        unclaimedFrom = ignoreThrough
        passed(ignoreThrough)
    }

    fun passed(end: Long): Boolean {
        gate.breakContinuity()
        buffered = null
        received(end)
        val was = through
        through = maxOf(through, end)
        return held.values.any { it.updated && it.line.isCommitted && it.until > was && it.until <= through }
    }

    fun split(id: UUID, tail: UUID, windows: Int) {
        gate.split(id, tail, windows)
        if (readerLine == id) readerLine = tail
    }

    fun finishing() {
        for (item in held.values) if (!item.line.isSettled) item.cutOff = true
    }

    /** Keep display order even when a later line's voice is ready first. */
    fun release(
        now: Double,
        ending: Boolean,
        visible: () -> List<TranscriptSegment>,
        shouldDiscard: (UUID, AudioSpan?) -> Boolean = { _, _ -> false },
        publish: (TranscriptSegment) -> Unit,
    ) {
        val iterator = held.entries.iterator()
        while (iterator.hasNext()) {
            val (id, item) = iterator.next()
            if (!item.updated && !ending && enabled) continue
            val line = item.line
            val waited = now - item.since
            val unmeasured = item.hasBufferedSpeech()
            val matching = readerLine == id || reading?.let { item.span?.holds(it) } == true || item.queuedThrough > samplesRead
            val inFlight = enabled && (unmeasured || matching)
            val missing = !item.wasVisible && item.span == null && item.until <= item.from
            // A deleted voice can leave a final queued before the decoder's cutoff took effect.
            val discarded = shouldDiscard(id, item.span)
            val protected = !discarded && gate.checks(item.span?.start ?: item.from)
            val pending = protected && (inFlight || item.until > through || missing)
            val expired = waited >= HiddenVoice.LONGEST_WAIT
            if (!ending && protected && !expired && (!line.isCommitted || pending)) break
            if (!ending && protected && inFlight && waited < MAX_MATCH_TIME) {
                item.deadline = item.since + MAX_MATCH_TIME
                break
            }
            val decision = if (item.matchedPrefix != null && item.matchedPrefix == item.span) {
                HiddenVoice.Line.HIDE
            } else if (protected) gate.decision(id, ending || line.isCommitted, waited) else HiddenVoice.Line.SHOW
            // A new guest vote can still finish the same utterance.
            if (protected && decision == HiddenVoice.Line.SHOW) item.pooledBeforeEdit = false
            // A later confirmed final can extend the reader's interval.
            if ((item.matchedPrefix == null || item.matchedPrefix != item.span) &&
                (decision == HiddenVoice.Line.HIDE || item.earlierMatch)
            ) rememberReader(item)
            // A guessed end may be a prefix of an earlier caption. Leave
            // the real final free to correct it without delaying other IDs.
            val unsure = decision == HiddenVoice.Line.UNSURE
            val readback = item.repeat
            val unfinished = !line.isSettled || item.cutOff
            val allowShort = unsure && (gate.hasReaderEvidence(id) || readback?.readerEvidence == true)
            val reference = readback?.shown ?: visible()
            val comparedAt = readback?.at ?: now
            val measuredFinal = protected && !unfinished && !pending && !ending
            val weakEnding = measuredFinal && decision == HiddenVoice.Line.SHOW && gate.hasWeakReaderEnding(id)
            // A long, exact repeat can start inside the window and finish just outside it.
            val confirmedReader = measuredFinal && !item.movedToNewAudio &&
                (weakEnding || ((decision == HiddenVoice.Line.HIDE || allowShort) && gate.beganWithReader(id)))
            val checkFirstPreview = confirmedReader && readback == null && waited > 0 && waited <= HiddenVoice.LONGEST_WAIT
            val readAgain = if (confirmedReader && !item.wasVisible && !item.earlierMatch) {
                HiddenVoiceRepeat.confirmedReadback(line, visible().lastOrNull(), if (checkFirstPreview) item.since else now, now, lastReadback)
            } else null
            if (line.isSettled) lastReadback = readAgain
            val exact = readAgain != null || (unsure || weakEnding) && (ending || line.isCommitted) && HiddenVoiceRepeat.matches(
                line, reference, comparedAt, allowShort,
            ) || (checkFirstPreview && HiddenVoiceRepeat.matches(line, reference, item.since))
            val possibleRepeat = unsure && unfinished && (item.cutOff || ending || line.isProvisionalCommit) &&
                (exact || HiddenVoiceRepeat.isPossiblePrefix(line, reference, comparedAt, allowShort))
            // A guessed end can precede the next voice window. Keep a
            // timed reader prefix private until the actual final arrives.
            val readerPrefix = unfinished && (ending || line.isProvisionalCommit) &&
                item.span != null && gate.mayMatchReader(id)
            val timedMatch = item.span != null && !line.isSettled && decision == HiddenVoice.Line.HIDE
            val canWaitForFinal = enabled && !ending && !(matching && waited >= MAX_MATCH_TIME)
            if ((readerPrefix || timedMatch) && canWaitForFinal && !possibleRepeat) {
                if (timedMatch && item.matchedPrefix == null) item.matchedPrefix = item.span
                item.updated = false
                continue
            }
            if (possibleRepeat && !item.cutOff && canWaitForFinal) {
                // Editing another saved person can clear the measurements
                // before the real final arrives. Keep the original evidence.
                item.repeat = Readback(reference.takeLast(HiddenVoiceRepeat.RECENT_LINES), comparedAt, allowShort)
                item.updated = false
                continue
            }
            // A fragment can be the beginning of a repeat. Wait for enough
            // words to compare, even if there is no voice model available.
            if (!ending && !inFlight && !line.isCommitted && decision == HiddenVoice.Line.UNSURE) {
                item.deadline = null
                break
            }
            val hide = discarded || item.earlierMatch || exact || possibleRepeat || readerPrefix ||
                decision == HiddenVoice.Line.HIDE ||
                (inFlight && gate.mayMatchReader(id)) ||
                unsure && (inFlight || item.matchedPrefix != null)
            if (hide) {
                withheld.add(id)
                // Keep the deadline decision private. A timed final can leave
                // the entire pending window to the next speaker.
                val active = reading
                if (readerLine == id && item.timedFinal && !unfinished && active != null &&
                    item.span?.let { it.end <= active.start } == true
                ) readerLine = null
            }
            if (!enabled || ending || line.isSettled || hide) {
                iterator.remove()
                gate.forget(id)
            }
            if (hide) {
                val prefix = visible().lastOrNull { it.id == id }
                if (prefix != null && !prefix.isSettled) publish(prefix.copy(isCommitted = true, isProvisionalCommit = false))
            } else if (item.updated && decision != HiddenVoice.Line.WAIT) {
                item.updated = false
                item.wasVisible = true
                item.repeat = null
                if (!line.isSettled) {
                    // The next words on this ID may be a different person.
                    gate.forget(id)
                    item.from = maxOf(item.until, through)
                }
                publish(line)
            }
        }
    }

    fun clearing(changing: Set<UUID>) {
        for (id in changing) {
            if (held[id]?.earlierMatch == true || gate.decision(id, true, 0.0) == HiddenVoice.Line.HIDE) {
                withheld.add(id)
            }
        }
    }

    // A handover resets the live checks but still needs the old voice
    // windows. Only Clear or Stop should discard the replay as well.
    fun clear() {
        held.clear()
        lastReadback = null
        gate.clear()
        voices.clear()
        reading = null
        buffered = null
        lastSpeech = 0L
        readerLine = null
        recentAt = Double.NEGATIVE_INFINITY
        through = 0L
        samplesRead = 0L
        ignoreThrough = 0L
        unclaimedFrom = 0L
    }

    private companion object {
        const val MAX_MATCH_TIME = 2 * HiddenVoice.LONGEST_WAIT
        val FRESH_SAMPLES = (HiddenVoice.LONGEST_WAIT * RecognitionRequestPolicy.SAMPLE_RATE).toLong()
    }
}
