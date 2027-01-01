package com.arbelonson.ozen.core

import kotlin.coroutines.cancellation.CancellationException
import kotlin.time.Duration.Companion.seconds
import kotlin.time.DurationUnit
import kotlin.time.TimeMark
import kotlin.time.TimeSource
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.SendChannel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.UUID

/**
 * Live captions from a model on the internet (see `CloudSpeech`), in the
 * same rhythm as the Whisper engine: a short silence ends a line, and a
 * line never runs past 28 seconds.
 *
 * While someone is still talking, the sentence so far goes out again
 * every couple of seconds so words appear as they are said, a long one in
 * pieces of a few seconds ([LiveWindow]); the request after the pause
 * carries the whole sentence and is the one that stays. A live request
 * that fails on a weak connection is simply skipped. A final one gets a
 * second try at once, then the same audio (with whatever was said since)
 * is sent again after a growing pause, up to [FAILURES_BEFORE_STOPPING]
 * rounds: up to eight uploads of one sentence. What was already on
 * screen is kept rather than lost. A key problem, or that many failed
 * rounds in a row, end the stream so the screen can say why.
 *
 * The state a Swift actor would guard is behind one lock that is never
 * held across a suspension. [timeSource] measures the approval and the
 * duration of a live request; tests hand in the test scheduler's.
 */
class CloudSpeechEngine(
    val provider: CloudProvider = CloudProvider.OpenRouter,
    model: String? = null,
    private val http: CloudHTTP = UrlConnectionCloudHTTP(),
    private val filter: WhisperResultFilter = WhisperResultFilter(),
    private val failedSegmentPauseSeconds: Double = 1.0,
    private val approvalSeconds: Double = DEFAULT_APPROVAL_SECONDS,
    private val timeSource: TimeSource = TimeSource.Monotonic,
    /**
     * Where the audio is taken in (each chunk copied into the line's
     * buffer and checked for speech) and where each request's audio is
     * copied out, brought up to a common level and written out as a file:
     * the app collects the captions on its main thread, and a long line is
     * megabytes of that every request.
     */
    private val audioDispatcher: CoroutineDispatcher = Dispatchers.Default,
    private val droppedLines: DroppedLines = DroppedLines.shared,
    private val apiKey: () -> String?,
) : TranscriptionEngine {
    override val kind: TranscriptionEngineKind = TranscriptionEngineKind.Cloud
    val model: String = model ?: provider.defaultModel

    private val lock = Any()
    private var vocabulary: List<String> = emptyList()
    private var echo: PromptEchoDetector? = null

    /**
     * The key the last check approved, so a restart doesn't ask again.
     * Trusted for [approvalSeconds] after the check or the last answered
     * request: the checks for whether the cloud can be reached again use
     * this same engine, and with the approval kept for good every one of
     * them after the first said yes without asking, so captions went back
     * to a cloud still out of reach and lost what was said until the phone
     * took over again.
     * Those checks come seconds apart once the phone is back online, so
     * each one forgets it first ([forgetAvailability]).
     */
    private var approvedKey: String? = null
    private var approvedAt: TimeMark? = null
    private var approvalGeneration = 0

    @Volatile
    private var phoneModelCheck: (suspend () -> Boolean)? = null

    override suspend fun setPhoneModelCheck(check: suspend () -> Boolean) {
        phoneModelCheck = check
    }

    override suspend fun setVocabulary(terms: List<String>) {
        val detector = PromptEchoDetector(terms)
        synchronized(lock) {
            vocabulary = terms
            echo = if (detector.isEmpty) null else detector
        }
    }

    override suspend fun prepare(languageCode: String, progress: (EnginePreparationProgress) -> Unit): EngineAvailability {
        progress(EnginePreparationProgress(EnginePreparationProgress.Stage.CheckingSupport))
        if (!provider.covers(languageCode)) {
            return EngineAvailability.Unavailable(
                EngineUnavailability(EngineUnavailability.Kind.CloudLanguageNotCovered, "the cloud service does not know this language"),
            )
        }
        val key = currentKey() ?: return EngineAvailability.Unavailable(CloudSpeechError.KeyMissing.unavailability)
        val generation = synchronized(lock) {
            val at = approvedAt
            if (approvedKey == key && at != null && at.elapsedNow() < approvalSeconds.seconds) {
                return EngineAvailability.Available
            }
            approvalGeneration
        }
        val response = try {
            http.send(provider.keyCheckRequest(key))
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            return EngineAvailability.Unavailable(CloudSpeechError.classifying(error).unavailability)
        }
        val listingDenied = provider.modelListingDenied(response)
        if (!listingDenied && !provider.acceptsKeyCheck(response)) {
            return EngineAvailability.Unavailable(provider.failure(response).unavailability)
        }
        if (!provider.hasCreditLeft(response)) {
            return EngineAvailability.Unavailable(CloudSpeechError.OutOfCredit.unavailability)
        }
        currentCoroutineContext().ensureActive()
        synchronized(lock) {
            if (generation != approvalGeneration) {
                return EngineAvailability.Unavailable(CloudSpeechError.Offline.unavailability)
            }
            if (listingDenied) return EngineAvailability.Available
            approvedKey = key
            approvedAt = timeSource.markNow()
        }
        return EngineAvailability.Available
    }

    override fun stream(languageCode: String, audio: Flow<FloatArray>): Flow<TranscriptToken> =
        tokenFlow { tokens -> run(plainCode(languageCode), audio, tokens) }

    private fun currentKey(): String? {
        val key = apiKey()?.let { trimmingWhitespaceAndNewlines(it) }
        return if (key.isNullOrEmpty()) null else key
    }

    override suspend fun forgetAvailability() = forgetApproval()

    private fun forgetApproval() {
        synchronized(lock) {
            approvalGeneration += 1
            approvedKey = null
            approvedAt = null
        }
    }

    private fun renewApproval(key: String) {
        synchronized(lock) { if (approvedKey == key) approvedAt = timeSource.markNow() }
    }

    private suspend fun run(languageCode: String, audio: Flow<FloatArray>, tokens: SendChannel<TranscriptToken>) = coroutineScope {
        val key = currentKey() ?: throw CloudSpeechError.KeyMissing
        val intake = SpeechIntake()
        val intakeJob = launch(audioDispatcher) {
            try {
                audio.collect { chunk ->
                    ensureActive()
                    intake.append(chunk)
                }
            } finally {
                intake.markFinished()
            }
        }
        try {
            val rate = SAMPLE_RATE.toDouble()
            val pauseSamples = (PAUSE_SECONDS * rate).toInt()
            val padSamples = (TRAILING_PAD_SECONDS * rate).toInt()
            val keepSamples = (LEADING_KEEP_SECONDS * rate).toInt()
            val maxSamples = (MAX_UTTERANCE_SECONDS * rate).toInt()
            var utteranceID = UUID.randomUUID()
            // Absolute start of the remaining audio, including silence dropped between uploads.
            var origin = 0
            var previousCut: UUID? = null
            var samplesAtLastPass = 0
            var lastShownText = ""
            var lastShownEnd = 0
            var lastLivePassSeconds = 0.0
            var failuresInARow = 0
            var live = LiveWindow(SAMPLE_RATE)

            while (true) {
                ensureActive()
                val status = intake.status()
                val total = status.count
                val speechEnd = status.lastSpeechEnd
                if (speechEnd == null) {
                    // Nothing said yet: no request at all, since silence is
                    // where models invent words, and silence costs money too.
                    if (total > keepSamples) {
                        intake.drop(total - keepSamples)
                        origin += total - keepSamples
                    }
                    if (status.finished) break
                    delay(80)
                    continue
                }

                // Silence ahead of the first word is never sent. It piles up
                // while a request is out, and would be paid for and risk
                // invented words.
                val start = status.firstSpeechStart
                if (start != null && start > keepSamples) {
                    intake.drop(start - keepSamples)
                    origin += start - keepSamples
                    continue
                }

                val pauseReached = total - speechEnd >= pauseSamples
                val tooLong = total >= maxSamples
                val isFinal = pauseReached || tooLong || status.finished
                // Never more often than a request takes, or they would pile up
                // behind each other on a slow connection. Not at all for a
                // service that bills each request as ten seconds or more
                // (`CloudProvider.livePasses`): a guess every two seconds would
                // cost several times the sentence itself.
                val liveSamples = (maxOf(LIVE_PASS_SECONDS, lastLivePassSeconds) * rate).toInt()
                if (!isFinal && (!provider.livePasses || total - samplesAtLastPass < liveSamples)) {
                    delay(50)
                    continue
                }

                val line = UtteranceCut.finishedLine(
                    total = total,
                    speechEnd = speechEnd,
                    pad = padSamples,
                    maxSamples = maxSamples,
                    stillTalkingAtCap = tooLong && !pauseReached && !status.finished,
                )
                val (window, livePass) = withContext(audioDispatcher) {
                    if (!isFinal) {
                        val heard = intake.copySamples(total)
                        val pass = live.pass(heard)
                        heard.copyOfRange(pass.start, pass.end) to pass
                    } else if (line.cut) {
                        val heard = intake.copySamples(line.end)
                        val cut = UtteranceCut.quietestPoint(
                            samples = heard,
                            before = heard.size,
                            lookBack = (LONG_CUT_LOOK_BACK_SECONDS * rate).toInt(),
                            frame = (LONG_CUT_FRAME_SECONDS * rate).toInt(),
                        )
                        heard.copyOfRange(0, cut) to null
                    } else {
                        intake.copySamples(line.end) to null
                    }
                }
                val end = window.size
                samplesAtLastPass = total

                var turns: List<String>? = null
                var lastFailure: CloudSpeechError? = null
                var handsOver = false
                val started = timeSource.markNow()
                for (attempt in 1..(if (isFinal) 2 else 1)) {
                    try {
                        turns = transcribe(window, key, languageCode, isFinal, lastShownText.isNotEmpty())
                        lastFailure = null
                        renewApproval(key)
                        break
                    } catch (error: CloudSpeechError) {
                        if (error.needsPerson) {
                            forgetApproval()
                            throw error
                        }
                        lastFailure = error
                        if (error == CloudSpeechError.Offline || error == CloudSpeechError.TimedOut ||
                            error == CloudSpeechError.SecureLinkFailed
                        ) forgetApproval()
                        // No answer at all: the connection leads nowhere, and
                        // every further try costs the request's whole timeout
                        // while the screen sits empty. With the phone's model
                        // ready, hand over now; the pipeline keeps asking the
                        // cloud and takes captions back when it answers.
                        if (error == CloudSpeechError.TimedOut && phoneModelCheck?.invoke() == true) {
                            handsOver = true
                            break
                        }
                        if (attempt == 1 && isFinal) {
                            delay(400)
                        }
                    }
                }
                // One failed segment is one failure regardless of how many
                // attempts it took to give up on it -- a final segment's own
                // second try isn't a second, unrelated failure.
                if (lastFailure != null) {
                    failuresInARow += 1
                    if (failuresInARow >= FAILURES_BEFORE_STOPPING || handsOver) {
                        // Giving up takes several seconds of retries, and by then
                        // the screen has settled the shown words as a finished
                        // line (the stabilizer's quiet-line safety net), which
                        // stopping leaves as written. Only the engine knows the
                        // rest of the sentence is lost, so it marks the line.
                        val shown = trimmingWhitespace(lastShownText)
                        if (shown.isNotEmpty()) {
                            tokens.trySend(
                                TranscriptToken(
                                    utteranceID = utteranceID,
                                    text = CaptionStabilizer.markingCutOff(shown),
                                    isFinal = true,
                                    isCutOff = true,
                                    historyStartSample = origin,
                                    timestamp = nowSeconds(),
                                ),
                            )
                        }
                        throw lastFailure
                    }
                } else {
                    failuresInARow = 0
                }
                if (!isFinal) {
                    lastLivePassSeconds = started.elapsedNow().toDouble(DurationUnit.SECONDS)
                }

                val timestamp = nowSeconds()
                if (!isFinal) {
                    val text = turns?.joinToString(" ") ?: continue
                    val pass = livePass ?: continue
                    val shown = live.line(text, pass)
                    if (shown != null) {
                        tokens.trySend(TranscriptToken(utteranceID = utteranceID, text = shown, isFinal = false, timestamp = timestamp, continuesAfterCut = previousCut, historyStartSample = origin))
                        lastShownText = shown
                        lastShownEnd = pass.end
                    }
                } else {
                    // A final request that came back empty must not take away
                    // what was already on screen.
                    val finalTurns = turns?.takeIf { it.isNotEmpty() }
                        ?: (if (lastShownText.isEmpty()) emptyList() else listOf(lastShownText))
                    if (turns == null) {
                        // The request itself failed (as opposed to succeeding
                        // with nothing to say). Dropping the intake here would
                        // lose these words outright - or, after a live preview,
                        // commit the preview as the finished line and lose the
                        // rest of the sentence without a mark. Retrying with the
                        // same audio, bounded by the failuresInARow check above,
                        // is the only way not to; if that gives up, the line
                        // shown is cut with the "…" mark (see above).
                        delay((failedSegmentPauseSeconds * failuresInARow.toDouble() * 1_000).toLong())
                        continue
                    }
                    // A final-only upload has no preview to tie it to the speaker.
                    // Separate turns in one response have no individual bounds.
                    val timed = !provider.livePasses && finalTurns.size == 1
                    var lastID: UUID? = null
                    for ((index, turn) in finalTurns.withIndex()) {
                        val turnID = if (index == 0) utteranceID else UUID.randomUUID()
                        lastID = turnID
                        tokens.trySend(
                            TranscriptToken(
                                utteranceID = turnID,
                                text = turn,
                                isFinal = true,
                                timestamp = timestamp,
                                startsNewSpeakerTurn = index > 0,
                                speechStartSample = if (timed) origin else null,
                                speechEndSample = if (timed) origin + end else null,
                                continuesAfterCut = if (index == 0) previousCut else null,
                                historyStartSample = origin,
                            ),
                        )
                    }
                    // A quiet cut can precede the preview that now stands as the final.
                    val consumed = if (line.cut && turns.isEmpty()) maxOf(end, lastShownEnd) else end
                    previousCut = if (line.cut && consumed < speechEnd) lastID else null
                    intake.drop(consumed)
                    origin += consumed
                    utteranceID = UUID.randomUUID()
                    samplesAtLastPass = 0
                    lastShownText = ""
                    lastShownEnd = 0
                    lastLivePassSeconds = 0.0
                    live = LiveWindow(SAMPLE_RATE)
                    if (status.finished && total == consumed) break
                }
            }
        } finally {
            intakeJob.cancel()
        }
    }

    private suspend fun transcribe(window: FloatArray, key: String, languageCode: String, isFinal: Boolean, hasPreview: Boolean): List<String> {
        // The echo check matches the names this request was sent with,
        // even if the list changes while it is out.
        val (names, echo) = synchronized(lock) { vocabulary to echo }
        val request = withContext(audioDispatcher) {
            provider.transcriptionRequest(
                model = model,
                apiKey = key,
                // Measurement mode hands speech from across a room over at
                // -45 to -60 dBFS, where a 16-bit file keeps only a few bits
                // of it.
                wav = WAVFile.pcm16(SpeechGain.normalized(window), SAMPLE_RATE),
                languageCode = languageCode,
                vocabulary = names,
            )
        }
            // A service that streams has no request per sentence; it gets
            // its own engine (see `CloudProvider.engine`).
            ?: throw CloudSpeechError.BadReply
        val response = try {
            http.send(request)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            if (!currentCoroutineContext().isActive) throw CancellationException("cancelled")
            throw CloudSpeechError.classifying(error)
        }
        val dropped = ArrayList<DropReason>()
        // No score and no voice count comes with the words here, so only a
        // line that can hardly be anything else is taken for the list.
        val heard = CloudSpeech.turns(provider.transcript(response), filter.forSpeech(languageCode), dropped).filter {
            val readBack = provider.readsNamesAsText && echo?.isLikelyReadBack(it) == true
            if (readBack) dropped.add(DropReason.NamesList)
            !readBack
        }
        if (isFinal && (!hasPreview || heard.isNotEmpty())) droppedLines.add(dropped)
        return heard
    }

    companion object {
        const val SAMPLE_RATE = 16_000

        /**
         * The phone's model and the home computer end a line after 0.7 s of
         * quiet (measured in `WhisperKitEngine`); this was left at 0.8 when
         * they moved, which ran separate turns together into one line.
         */
        const val PAUSE_SECONDS = 0.7
        const val LIVE_PASS_SECONDS = 2.0
        const val MAX_UTTERANCE_SECONDS = 28.0
        const val FAILURES_BEFORE_STOPPING = 4
        const val DEFAULT_APPROVAL_SECONDS: Double = 30.0
        private const val TRAILING_PAD_SECONDS = 0.3
        private const val LEADING_KEEP_SECONDS = 0.5
        private const val LONG_CUT_LOOK_BACK_SECONDS = 2.0
        private const val LONG_CUT_FRAME_SECONDS = 0.05
    }
}

/**
 * Which part of a sentence still being said a live request carries.
 *
 * Every live request used to carry the whole sentence so far, so a
 * sentence cost the square of its length: 28 seconds of unbroken talk
 * uploaded about 210 seconds of audio, the last requests 26 seconds (over
 * 800 KB) each, paid for in mobile data and in the key's credit, and slow
 * to upload just when the sentence was long. Now, once the part not yet
 * settled reaches [PIECE_SECONDS], a request carries it only up to the
 * quietest moment of its last second, and the words it brings back stay on
 * screen as written; later requests carry only what was said after that
 * moment. No live request carries more than [LONGEST_PIECE_SECONDS], even
 * when a slow request let speech pile up: the next request then settles
 * the oldest part, and the rest follows in the requests after it, so no
 * word is skipped. A sentence of any length costs about three times its
 * length at most. The
 * request after the pause still carries the whole sentence
 * ([CloudSpeechEngine]), so the finished line is written exactly as before
 * and replaces the pieces.
 */
class LiveWindow(val sampleRate: Int) {
    /** [settles]: whether the words that come back for it stay as they are. */
    data class Pass(val start: Int, val end: Int, val settles: Boolean, val atLimit: Boolean = false)

    /** Where the part not yet settled starts, in samples from the sentence's first. */
    var start: Int = 0
        private set
    private val settled = ArrayList<String>()
    private var preview: String? = null

    /** The stretch of [heard], the sentence so far from its first sample, that the next live request carries. */
    fun pass(heard: FloatArray): Pass {
        val rate = sampleRate.toDouble()
        if (heard.size - start < (PIECE_SECONDS * rate).toInt()) return Pass(start, heard.size, settles = false)
        val limit = start + (LONGEST_PIECE_SECONDS * rate).toInt()
        val cut = UtteranceCut.quietestPoint(
            samples = heard,
            before = minOf(heard.size, limit),
            lookBack = (CUT_LOOK_BACK_SECONDS * rate).toInt(),
            frame = (CUT_FRAME_SECONDS * rate).toInt(),
        )
        return Pass(start, cut, settles = true, atLimit = heard.size >= limit)
    }

    /**
     * The live line once [pass] came back with [text]: the settled pieces'
     * words, then these. Null when it heard no words, so the screen keeps
     * what it shows. An empty piece can grow until the limit. Beyond
     * that the cut cannot move, so keep any words already shown for it.
     */
    fun line(text: String, pass: Pass): String? {
        if (text.isEmpty() && !pass.atLimit) return null
        if (text.isNotEmpty()) preview = text
        val shown = if (text.isEmpty()) null else (settled + text).joinToString(" ")
        if (pass.settles) {
            preview?.let { settled.add(it) }
            preview = null
            start = pass.end
        }
        return shown
    }

    companion object {
        /**
         * As long as the short sentences these services get all the time, so
         * a piece still gives the model a sentence's worth of speech to go on.
         */
        const val PIECE_SECONDS = 6.0

        /**
         * Short, so only a word or so waits for the next request (about two
         * seconds later) when a piece settles.
         */
        const val CUT_LOOK_BACK_SECONDS = 1.0

        /**
         * A piece reaches [PIECE_SECONDS] between two requests that are
         * [CloudSpeechEngine.LIVE_PASS_SECONDS] apart, so this is the longest
         * one on a connection that keeps up.
         */
        const val LONGEST_PIECE_SECONDS = PIECE_SECONDS + CloudSpeechEngine.LIVE_PASS_SECONDS
        private const val CUT_FRAME_SECONDS = 0.05
    }
}

private fun nowSeconds(): Double = System.currentTimeMillis() / 1000.0

private fun trimmingWhitespace(text: String): String {
    val scalars = text.codePoints().toArray()
    var from = 0
    var to = scalars.size
    fun isSpace(scalar: Int) = Character.getType(scalar).toByte() == Character.SPACE_SEPARATOR || scalar == 0x09
    while (from < to && isSpace(scalars[from])) from++
    while (to > from && isSpace(scalars[to - 1])) to--
    return String(scalars, from, to - from)
}

private fun trimmingWhitespaceAndNewlines(text: String): String {
    val scalars = text.codePoints().toArray()
    var from = 0
    var to = scalars.size
    fun isSpace(scalar: Int) = when (Character.getType(scalar).toByte()) {
        Character.SPACE_SEPARATOR, Character.LINE_SEPARATOR, Character.PARAGRAPH_SEPARATOR -> true
        else -> scalar in 0x09..0x0D || scalar == 0x85
    }
    while (from < to && isSpace(scalars[from])) from++
    while (to > from && isSpace(scalars[to - 1])) to--
    return String(scalars, from, to - from)
}

private fun tokenFlow(run: suspend (SendChannel<TranscriptToken>) -> Unit): Flow<TranscriptToken> = flow {
    val tokens = Channel<TranscriptToken>(Channel.UNLIMITED)
    coroutineScope {
        val producer = launch {
            try {
                run(tokens)
                tokens.close()
            } catch (error: CancellationException) {
                tokens.close()
                throw error
            } catch (error: Throwable) {
                tokens.close(error)
            }
        }
        try {
            for (token in tokens) emit(token)
        } finally {
            producer.cancel()
        }
    }
}
