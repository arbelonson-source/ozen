package com.arbelonson.ozen.core

import java.util.UUID
import java.util.concurrent.atomic.AtomicInteger
import kotlin.coroutines.cancellation.CancellationException
import kotlin.time.DurationUnit
import kotlin.time.TimeSource
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.SendChannel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/**
 * Whisper on the phone, for Hebrew-primary live transcription (the Android
 * counterpart of the iPhone's `WhisperKitEngine`). The model itself sits
 * behind [WhisperPasses]; everything that decides when to run it, on what
 * audio and what to show is here.
 *
 * Shape of the streaming loop, and why: Whisper isn't a streaming model --
 * every pass re-decodes a whole (padded-to-30 s) window. So "live" here
 * means re-running the model on the current utterance's audio every
 * ~0.6 s of new speech and showing the latest hypothesis, then running
 * one last, more careful pass when a pause ends the utterance. Audio
 * intake and inference are separate loops on purpose: intake just
 * appends to a buffer and can never fall behind, while inference always
 * works on the *latest* audio -- if a pass takes longer than 0.6 s the
 * next one simply covers more audio, instead of a queue of stale passes
 * building up and the captions drifting further and further behind.
 *
 * [voiceScorerFactory] makes a new voice scorer for each stream (null when
 * the voice model isn't there: then every line goes to Whisper, as before;
 * see `VoiceEvidence`). [timeSource] measures the passes; tests hand in the
 * test scheduler's. [passDispatcher] is where the model runs.
 */
class OnDeviceWhisperEngine(
    private val modelName: String,
    private val loader: WhisperModelLoader,
    private val voiceScorerFactory: () -> ((FloatArray) -> Float?)? = { null },
    private val heat: () -> DeviceHeat = { DeviceHeat.Nominal },
    private val lowPowerMode: () -> Boolean = { false },
    private val onFitMeasurement: (countedPasses: Int, totalSeconds: Double, lowPower: Boolean) -> Unit = { _, _, _ -> },
    private val timeSource: TimeSource = TimeSource.Monotonic,
    private val wallClockSeconds: () -> Double = { System.currentTimeMillis() / 1000.0 },
    private val passDispatcher: CoroutineDispatcher = Dispatchers.Default,
    private val filter: WhisperResultFilter = WhisperResultFilter(),
    private val previewDemand: () -> PreviewDemand = { PreviewDemand() },
    private val pauseSeconds: Double = 0.7,
    /** Audio kept after the last detected speech when finalizing, so a trailing soft consonant isn't clipped. */
    private val trailingPadSeconds: Double = 0.3,
    private val finishedLineFullWindow: Boolean = false,
    private val minimumWindowSeconds: Double = 0.0,
    finishedLineMinimumWindowSeconds: Double? = null,
    private val droppedLines: DroppedLines = DroppedLines.shared,
) : TranscriptionEngine {
    override val kind: TranscriptionEngineKind = TranscriptionEngineKind.WhisperKit

    private val finishedLineMinimumWindowSeconds: Double = finishedLineMinimumWindowSeconds
        ?: PhoneModelCatalog.byFile(modelName)?.finishedLineMinimumWindowSeconds
        ?: WhisperAudioContext.FINISHED_LINE_MINIMUM_SECONDS

    class NotPrepared : IllegalStateException("the on-device model is not prepared")

    /** How long the live preview waits between passes with the phone's heat and battery saver as they are now. */
    fun secondsBetweenLivePasses(lastPassSeconds: Double?): Double =
        InferenceCadence.secondsBetweenLivePasses(heat = heat(), lowPowerMode = lowPowerMode(), lastPassSeconds = lastPassSeconds)

    private val lock = Any()
    private var passes: WhisperPasses? = null
    private var model: WhisperLoadedModel? = null

    // How many times the engine was let go: a load still running then
    // finished into an engine nothing held any more, and its model stayed
    // in memory for good.
    private var lettings = 0
    private var preparing = 0
    private var vocabulary: List<String> = emptyList()
    private var decodeProgress: ((position: Int, tokens: Int) -> Unit)? = null
    private var cellularDownloadAllowed = true

    /**
     * Token ids for the current vocabulary prompt, recomputed only when
     * the list changes (encoding is cheap but runs every pass otherwise).
     */
    private var promptCache: Pair<List<String>, List<Int>>? = null

    /** Rebuilt with the vocabulary; catches the prompt coming back as a caption on a quiet window. */
    private var echoDetector: PromptEchoDetector? = null

    /** How the passes have gone since the engine was made, for the journal. */
    private val tally = PassTally()

    /**
     * WhisperKit keeps decoder state on the instance, and so does a native
     * model, so two passes must never run on it at once. The pipeline cancels
     * a stream on pause, restart or recovery without waiting for it to end,
     * and a cancelled stream can still be inside a pass (a pass doesn't stop
     * part way). The next stream waits for this, at most one pass.
     */
    private val streamLock = Mutex()

    // How often the live preview re-runs is decided per pass by
    // `InferenceCadence` (0.6 s on a cool phone, slower when hot, in Low
    // Power Mode, or when the last pass was itself slow).

    /**
     * A gap this long with no speech ends the current utterance.
     *
     * It was 1.0 s. People answering each other leave shorter gaps than
     * that, so a whole exchange ran into one line: 764 turns of Hebrew
     * broadcast conversation became 139 lines, several voices in each,
     * and 10.0% of the words came out wrong against 8.4% with every turn
     * on its own. At 0.7 s it was 365 lines and 8.9%, and 51.6 min of
     * lectures stayed where they were (13.6% -> 13.3%, 326 lines for 368
     * sentences). Shorter still started cutting sentences in half: at
     * 0.5 s the lectures got worse (14.2%, 494 lines).
     */
    /**
     * How far past the loudness detector's last speech the voice model may
     * keep a line going. Soft words at the end of a sentence fall under that
     * detector, and audio after the line's end was never transcribed
     * (FLEURS he-34 lost its last two words). The limit is for a voice it
     * never hears again, a quiet TV, which must not hold the line.
     */
    private val quietVoiceMostSeconds = 3.0

    /** Audio kept while waiting in silence, so the first syllable of the next sentence is already in the buffer when speech is detected. */
    private val leadingKeepSeconds = 0.5

    /** Real speech needed in a line before its first live pass; a pass over the lead-in alone only costs time and comes back empty. */
    private val firstPassSpeechSeconds = 1.0

    /** Lines shorter than this get one final pass at temperature 0: a retry costs several more seconds before the next line's text. */
    private val retryLineSeconds = 10.0

    /**
     * Whisper's window is 30 s; finalize before that so the model never
     * sees a truncated utterance. Sooner when the line's words would not
     * fit after the names (`WhisperKitDecodeRoom`).
     */
    private val maxUtteranceSeconds = 28.0

    /**
     * How far back from the end a line that ran too long looks for a
     * quiet moment to be cut at (`UtteranceCut`), and the stretch it
     * measures at a time.
     */
    private val longCutLookBackSeconds = 2.0
    private val longCutFrameSeconds = 0.05

    /**
     * The most finished sentences left waiting for a final pass of their
     * own. A pass slower than the pause used to find the next sentence
     * already started, and the pause was never seen: two sentences, often
     * two people, came out as one line. The intake remembers each pause
     * now and every sentence gets its own line; but a phone slower than the
     * talking would then fall further behind with every sentence, so past
     * this many waiting they all share the next line. Replayed on 368
     * sentences of Hebrew lectures: with 1 s live and 1.5 s final passes it
     * was 238 lines and with 2 s / 3 s 155, against 356 with an instant
     * model; remembering the pauses gives 356 up to 3 s / 4.5 s passes,
     * where this never comes into play. With 8 s / 12 s passes it keeps 269
     * lines (125 before) and the longest wait for a line at 43 s, where
     * remembering every pause without it let the wait grow to 139 s. One
     * waiting already merged lines at 4.5 s passes; three or four kept 9-23
     * more lines but let the wait reach 52-67 s.
     */
    private val mostLinesWaiting = 2
    private val sampleRate = 16_000.0

    // MARK: - TranscriptionEngine

    override suspend fun setCellularDownloadAllowed(allowed: Boolean) {
        synchronized(lock) {
            cellularDownloadAllowed = allowed
            loader.setCellularDownloadAllowed(allowed)
        }
    }

    @Volatile private var intakeProgress = AudioIntake.Progress()

    override val intakeSamples: Long get() = intakeProgress.samples
    override val hasUndecodedSpeech: Boolean get() = intakeProgress.waiting

    @Volatile private var yieldedFinals = AtomicInteger()

    override val finalsYielded: Int get() = yieldedFinals.get()

    override suspend fun cancelDownload() {
        loader.cancelDownload()
    }

    override val reportsDecodeProgress: Boolean get() = true
    override val reportsSpeechPositions: Boolean get() = true

    override suspend fun setDecodeProgress(report: ((position: Int, tokens: Int) -> Unit)?) {
        synchronized(lock) { decodeProgress = report }
    }

    override suspend fun setVocabulary(terms: List<String>) {
        val detector = PromptEchoDetector(terms)
        synchronized(lock) {
            vocabulary = terms
            echoDetector = if (detector.isEmpty) null else detector
        }
    }

    override suspend fun pendingDownloadMegabytes(): Int? {
        if (synchronized(lock) { passes } != null) return null
        return loader.pendingDownloadMegabytes()
    }

    override suspend fun pendingInstallMegabytes(): Int? {
        if (synchronized(lock) { passes } != null) return null
        return loader.pendingInstallMegabytes()
    }

    override suspend fun hasModelOnPhone(): Boolean {
        if (synchronized(lock) { passes } != null) return true
        return loader.hasModelOnPhone()
    }

    override suspend fun diagnosticsSummary(): String? = synchronized(lock) { "$modelName: ${tally.summary}" }

    override suspend fun prepare(languageCode: String, progress: (EnginePreparationProgress) -> Unit): EngineAvailability {
        synchronized(lock) { preparing += 1 }
        try {
            return prepareModel(languageCode, progress)
        } finally {
            synchronized(lock) { preparing -= 1 }
        }
    }

    private suspend fun prepareModel(languageCode: String, progress: (EnginePreparationProgress) -> Unit): EngineAvailability {
        val generation = synchronized(lock) {
            if (passes != null) return EngineAvailability.Available
            lettings
        }
        val allowCellular = synchronized(lock) { cellularDownloadAllowed }
        val loaded = try {
            loader.load(languageCode, allowCellular, progress)
        } catch (error: CancellationException) {
            throw error
        } catch (why: EngineUnavailability) {
            return EngineAvailability.Unavailable(why)
        } catch (error: Exception) {
            return EngineAvailability.unavailable(EngineUnavailability.Kind.ModelLoadFailed, "$modelName: $error")
        }
        // One throwaway pass over a second of silence: the first run of a
        // model pays its set-up cost here rather than on the first real
        // sentence somebody says.
        progress(EnginePreparationProgress(EnginePreparationProgress.Stage.WarmingUp, detail = modelName, isFirstTime = loaded.isFirstTime))
        try {
            val warmup = if (loaded.passes is StreamingPasses) WhisperPassOptions.final(languageCode) else WhisperPassOptions.live(languageCode)
            runPass(loaded.passes, FloatArray(sampleRate.toInt()), warmup)
        } catch (error: CancellationException) {
            // Stopped while warming up: nothing holds this model yet, so
            // nothing else would ever give it back.
            loaded.release()
            throw error
        } catch (error: Exception) {
            // A failed warm-up is not a broken model.
        } finally {
            loaded.settled()
        }
        var letGo = false
        val superseded = synchronized(lock) {
            if (lettings != generation) {
                letGo = true
                loaded
            } else if (passes != null) {
                loaded
            } else {
                passes = loaded.passes
                model = loaded
                null
            }
        }
        // Another prepare stored its model while this one loaded: that one
        // stays and this copy goes back rather than sit in memory unused.
        superseded?.release()
        if (letGo) return EngineAvailability.unavailable(EngineUnavailability.Kind.ModelLoadFailed, "$modelName: let go while it loaded")
        return EngineAvailability.Available
    }

    override fun saveFitMeasurement() {
        val reports = synchronized(lock) {
            val due = ArrayList<Triple<Int, Double, Boolean>>(2)
            if (tally.lowPowerPasses > tally.reportedLowPowerPasses && ModelFitWatch.shouldSave(tally.lowPowerPasses)) {
                tally.markLowPowerReported()
                due.add(Triple(tally.lowPowerPasses, tally.lowPowerSeconds, true))
            }
            if (tally.countedPasses > tally.reportedPasses && ModelFitWatch.shouldSave(tally.countedPasses)) {
                tally.markReported()
                due.add(Triple(tally.countedPasses, tally.countedSeconds, false))
            }
            due
        }
        reports.forEach { onFitMeasurement(it.first, it.second, it.third) }
    }

    override fun release() {
        saveFitMeasurement()
        val held = synchronized(lock) {
            lettings += 1
            val current = model
            model = null
            passes = null
            promptCache = null
            current
        }
        held?.release()
    }

    override val holdsModel: Boolean get() = synchronized(lock) { model != null }

    override val isLoadingModel: Boolean get() = synchronized(lock) { preparing > 0 }

    override fun stream(languageCode: String, audio: Flow<FloatArray>): Flow<TranscriptToken> {
        val progress = AudioIntake.Progress()
        intakeProgress = progress
        val finals = AtomicInteger()
        yieldedFinals = finals
        return tokenFlow { tokens ->
            try {
                streamLock.withLock { runStreaming(languageCode, audio, tokens, finals, progress) }
            } finally {
                progress.waiting = false
            }
        }
    }

    // MARK: - Streaming

    // A pass is native code no coroutine can interrupt. Stopping captions
    // asks it to stop, as the iPhone's cancelled WhisperKit pass does, then
    // still waits for it to return, so nothing outlives the stream; running
    // it out instead held the next start (and, on a closed session, the
    // model's memory) for a whole pass, about 30 s on the emulator. The pass
    // is cancelled before it is asked to stop: a stop that lands before its
    // native part begins is cleared there, and the cancel is what keeps it
    // (or a retry at a higher temperature) from beginning at all.
    private suspend fun runPass(passes: WhisperPasses, audio: FloatArray, options: WhisperPassOptions): List<WhisperSegment> {
        val pass = CoroutineScope(passDispatcher).async { passes.run(audio, options) }
        try {
            return pass.await()
        } catch (stopped: CancellationException) {
            pass.cancel()
            passes.abortRunningPass()
            withContext(NonCancellable) { pass.join() }
            throw stopped
        }
    }

    private fun voiceScorerOrNull(): ((FloatArray) -> Float?)? = try {
        voiceScorerFactory()
    } catch (_: java.io.IOException) {
        null
    } catch (_: RuntimeException) {
        null
    }

    private suspend fun runStreaming(
        languageCode: String,
        audio: Flow<FloatArray>,
        tokens: SendChannel<TranscriptToken>,
        finals: AtomicInteger,
        progress: AudioIntake.Progress,
    ) {
        val pipe = synchronized(lock) { passes } ?: throw NotPrepared()
        val specialTokenBegin = pipe.specialTokenBegin

        // Made where the model runs too: its buffer holds 30 s of audio,
        // about 1.9 MB to clear at every start of captions.
        val intake = withContext(passDispatcher) { AudioIntake(voiceScorerOrNull(), (pauseSeconds * sampleRate).toInt(), progress) }
        coroutineScope {
            // Taken in where the model runs, not on the collector's thread:
            // the app collects the captions on its main thread, and the voice
            // check is a small model run four times a second, 1 ms on the
            // emulator but up to 20 ms, more than a frame, and slower on a
            // cheap phone.
            val intakeJob = launch(passDispatcher) {
                try {
                    audio.collect { chunk -> intake.append(chunk) }
                } finally {
                    intake.markFinished()
                }
            }
            try {
                streamLoop(pipe, specialTokenBegin, languageCode, intake, tokens, finals)
            } finally {
                intakeJob.cancel()
                (pipe as? StreamingPasses)?.reset()
            }
        }
    }

    private suspend fun streamLoop(
        pipe: WhisperPasses,
        specialTokenBegin: Int,
        languageCode: String,
        intake: AudioIntake,
        tokens: SendChannel<TranscriptToken>,
        finals: AtomicInteger,
    ) {
        val livePass = WhisperPassOptions.live(languageCode)
        val finalPass = WhisperPassOptions.final(languageCode)
        val speechFilter = filter.forSpeech(languageCode)
        val pauseSamples = (pauseSeconds * sampleRate).toInt()
        val padSamples = (minOf(trailingPadSeconds, pauseSeconds) * sampleRate).toInt()
        val keepSamples = (leadingKeepSeconds * sampleRate).toInt()
        val quietVoiceMostSamples = (quietVoiceMostSeconds * sampleRate).toInt()
        val firstPassSpeechSamples = (firstPassSpeechSeconds * sampleRate).toInt()
        val longCutLookBack = (longCutLookBackSeconds * sampleRate).toInt()
        val longCutFrame = (longCutFrameSeconds * sampleRate).toInt()
        var lastLivePassSeconds: Double? = null
        // A finished line reads its own length plus 5 s, not the whole 30 s
        // window: the pass holds up the next line's first words, and on the
        // emulator a whole window took about 30 s. That margin cost accuracy
        // (164 voice-message pieces of 8 s: 13.5% of words wrong against 11.2%
        // with the whole window), so a phone whose live passes say the whole
        // window takes 1.5 s or less reads it: no longer than the live
        // preview may rest between passes, and the next line's first pass
        // waits for a second of speech anyway. A line that may be retried at a
        // higher temperature counts each retry as another whole pass, so long
        // lines and lines with nothing on screen yet keep their retries and,
        // unless the phone is three times as fast, the margin: those retries
        // are the line's only chance, and a long line's margin already covers
        // most of the window. Remembered across lines, unlike
        // `lastLivePassSeconds`; empty at the start, so the first lines keep
        // the margin until a live pass has been timed.
        val finalWindow = FinalPassWindow()

        // Says how far the decoding has got in the audio this stream was
        // given, for the replay grace (`reportsDecodeProgress`). `gone` is
        // what was dropped from the front of the intake so far.
        val report = synchronized(lock) { decodeProgress }
        var gone = 0
        var yielded = 0
        var told = 0
        fun tell(position: Int) {
            told = maxOf(told, position)
            report?.invoke(told, yielded)
        }
        fun trim(count: Int) {
            intake.drop(count)
            gone += count
        }

        var utteranceID = UUID.randomUUID()
        var samplesAtLastPass = 0
        var lastShownText = ""
        var lastShownConfidence: Float? = null
        var previewsSkipped = false
        var waitingAt = -1
        var waitingSince = timeSource.markNow()

        while (true) {
            currentCoroutineContext().ensureActive()
            // The counts only: most turns just wait for more audio, and
            // copying up to 28 seconds of it twenty times a second to find
            // that out cost battery all through a conversation.
            val status = intake.status()
            val total = status.count

            val speechEnd = status.lastSpeechEnd
            if (speechEnd == null) {
                // Nothing but silence so far: don't run the model at all
                // (that's where hallucinations come from), just keep a
                // little lead-in audio and wait.
                if (total > keepSamples) {
                    trim(total - keepSamples)
                    tell(gone)
                }
                if (status.finished) break
                delay(80)
                continue
            }

            // The longer the names list, the less room is left for the
            // line's own words (`WhisperKitDecodeRoom`). The echo check is
            // read with the list that prompts this pass: a list edited while
            // the pass runs didn't prompt what it brings back.
            val (terms, echo) = synchronized(lock) { vocabulary to echoDetector }
            val prompt = promptTokens(pipe, terms)
            val maxSamples = (WhisperKitDecodeRoom.longestLineSeconds(prompt?.size ?: 0, maxUtteranceSeconds) * sampleRate).toInt()
            // A pause the intake heard while a pass ran ends the line there,
            // though the next sentence has begun (see `mostLinesWaiting`).
            val lineEndAtPause = UtteranceCut.lineEndAtPause(
                pauses = status.pauses,
                speechEnd = speechEnd,
                total = total,
                pause = pauseSamples,
                pad = padSamples,
                maxSamples = maxSamples,
                mostWaiting = mostLinesWaiting,
                finished = status.finished,
            )
            val pauseReached = lineEndAtPause != null
            val tooLong = total >= maxSamples
            val isFinal = pauseReached || tooLong || status.finished
            val stillTalkingAtCap = tooLong && !pauseReached && !status.finished
            if (isFinal && !stillTalkingAtCap) {
                // A voice score needs at most 256 ms of new audio. Give a
                // stalled microphone half a second, then finish with what we have.
                if (waitingAt != gone + total) {
                    waitingAt = gone + total
                    waitingSince = timeSource.markNow()
                }
                if (intake.holdForQuietVoice(
                        lineEndAtPause ?: speechEnd, padSamples, quietVoiceMostSamples,
                        waitForMore = waitingSince.elapsedNow().inWholeMilliseconds < 500,
                    )
                ) {
                    if (!status.finished) delay(50)
                    continue
                }
            }
            val interval = secondsBetweenLivePasses(lastLivePassSeconds)
            val enoughNewAudio = total - samplesAtLastPass >= (interval * sampleRate).toInt()
            val speechSoFar = speechEnd - (status.firstSpeechStart ?: speechEnd)
            val enoughSpeech = speechSoFar >= firstPassSpeechSamples
            val previewDue = enoughNewAudio && enoughSpeech
            val previewsWanted = LivePreviews.wanted(kind, previewDemand())
            // Nobody can see or hear the live line (app away, no lock screen
            // captions, no alert words): only the finished line is worth a
            // model run. Asked again every turn, so the first preview is due
            // at once when that changes (see `LivePreviews`).
            if (!isFinal && !(previewDue && previewsWanted)) {
                if (previewDue) previewsSkipped = true
                delay(50)
                continue
            }

            // Only this loop drops audio from the front, so the first
            // `total` samples are still the ones the counts described.
            val line = UtteranceCut.finishedLine(
                total = total,
                speechEnd = lineEndAtPause ?: speechEnd,
                pad = padSamples,
                maxSamples = maxSamples,
                stillTalkingAtCap = stillTalkingAtCap,
            )
            // Copied where the model runs, as the audio is taken in (see
            // `runStreaming`): up to 28 s of it, every pass.
            val window = withContext(passDispatcher) {
                if (!isFinal) {
                    // At the cap the speaker may already have gone quiet for almost a pause.
                    // The quiet cut looks back from the padded speech end, not always the cap.
                    val safeEnd = if (pipe is StreamingPasses) {
                        val earliestCut = maxSamples - (pauseSamples - padSamples) - longCutLookBack
                        minOf(total, speechEnd + padSamples, earliestCut.coerceAtLeast(0))
                    } else total
                    intake.copySamples(safeEnd)
                } else if (line.cut) {
                    // Still talking at the cap, or more than the longest line
                    // waiting after a slow pass: end the line in the quietest
                    // moment of the last two seconds before the cap rather than
                    // mid-word. What comes after it is kept and starts the next line.
                    val heard = intake.copySamples(line.end)
                    val cut = UtteranceCut.quietestPoint(
                        samples = heard,
                        before = heard.size,
                        lookBack = longCutLookBack,
                        frame = longCutFrame,
                    )
                    heard.copyOfRange(0, cut)
                } else {
                    intake.copySamples(line.end)
                }
            }
            val end = window.size
            samplesAtLastPass = total
            val decidedAt = wallClockSeconds()

            // Kitchen clatter and a running tap pass the energy detector
            // and come back from Whisper as confident Hebrew. A stretch in
            // which the voice model heard no voice at all never reaches
            // Whisper; a line already on screen is always finished. So is
            // the only line of a stream is finished when captions stop (its
            // final quarter-second may not have been scored yet), but what is
            // left after a line already shown is dropped if no voice was heard.
            // Sound in the last chunk, which has not been scored, counts as
            // possible voice when captions stop, so a short last word stays.
            if ((!status.finished || yielded > 0) && intake.hasVoice(end, countUnscoredSound = status.finished) == false && lastShownText.isEmpty()) {
                (pipe as? StreamingPasses)?.reset()
                synchronized(lock) { tally.recordSkippedWithoutVoice() }
                if (isFinal) {
                    trim(end)
                    tell(gone)
                    utteranceID = UUID.randomUUID()
                    samplesAtLastPass = 0
                    lastLivePassSeconds = null
                    previewsSkipped = false
                } else if (total > keepSamples) {
                    // Clatter that keeps the energy detector busy would
                    // otherwise pile up for 28 s, and the first words after
                    // it would wait on a pass over all of it. The half
                    // second kept is longer than a chunk, so a word just
                    // starting (not yet scored) stays.
                    trim(total - keepSamples)
                    tell(gone)
                    samplesAtLastPass = keepSamples
                }
                continue
            }

            var options = if (isFinal) finalPass else livePass
            options = options.copy(promptTokens = prompt, minFrames = WhisperAudioContext.framesIn(maxOf(minimumWindowSeconds, if (isFinal) finishedLineMinimumWindowSeconds else 0.0)))
            val windowSeconds = window.size.toDouble() / sampleRate
            // Live words already on screen stay if this pass comes back empty, so a short line can skip
            // the slow retries; with nothing shown yet, the retries are the line's only chance.
            if (isFinal && windowSeconds < retryLineSeconds && lastShownText.isNotEmpty()) {
                options = options.copy(temperatureFallbackCount = 0)
            }
            if (!isFinal) {
                options = options.copy(maxTokens = WhisperKitDecodeRoom.livePassTokens(windowSeconds))
            } else if (finishedLineFullWindow || finalWindow.usesFullWindow(heat(), lowPowerMode(), attempts = 1 + options.temperatureFallbackCount)) {
                options = options.copy(fullWindow = true)
            }
            // A voice across the room reaches the model quiet; brought up to
            // a common level it made fewer mistakes (speaker across the room
            // 51.3 -> 49.6% of words wrong, 8 dB quieter 86.5 -> 84.9%) and
            // changed nothing up close (see `SpeechGain`). Off the
            // collector's thread too: another copy of the line.
            val heard = if (pipe is StreamingPasses) window else withContext(passDispatcher) { SpeechGain.normalized(window) }
            val passStarted = timeSource.markNow()
            val coolAtStart = pipe !is StreamingPasses && ModelFitWatch.counts(1.0, heat(), lowPowerMode(), kind)
            val saverAtStart = pipe !is StreamingPasses && ModelFitWatch.countsInLowPower(1.0, heat(), lowPowerMode(), kind)
            var retried = false
            val results: List<WhisperSegment> = try {
                runPass(pipe, heard, options)
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                // One pass failing (the model busy, memory tight for a
                // moment) used to end the stream: the pipeline restarted the
                // engine and the sentence being spoken was lost with the
                // buffer. The same window gets one more try first.
                retried = true
                delay(250)
                runPass(pipe, heard, options)
            }
            if (!isFinal) {
                // Only live passes: a final pass may retry at higher
                // temperatures and would overstate how slow the phone is.
                val seconds = passStarted.elapsedNow().toDouble(DurationUnit.SECONDS)
                lastLivePassSeconds = seconds
                finalWindow.recordLivePass(WhisperAudioContext.frames(heard.size, isFinal = false, minFrames = options.minFrames), seconds)
                val reports = synchronized(lock) {
                    tally.recordLivePass(seconds)
                    if (coolAtStart && !retried && ModelFitWatch.counts(seconds, heat(), lowPowerMode(), kind)) tally.recordCountedPass(seconds)
                    // Battery saver on at both ends of the pass: a phone that
                    // always runs in it is judged by its battery saver speed.
                    if (saverAtStart && !retried && ModelFitWatch.countsInLowPower(seconds, heat(), lowPowerMode(), kind)) tally.recordLowPowerPass(seconds)
                    val due = ArrayList<Triple<Int, Double, Boolean>>(2)
                    if (tally.lowPowerPasses - tally.reportedLowPowerPasses >= ModelFitWatch.PASSES_TO_SAVE) {
                        tally.markLowPowerReported()
                        due.add(Triple(tally.lowPowerPasses, tally.lowPowerSeconds, true))
                    }
                    if (tally.countedPasses - tally.reportedPasses >= ModelFitWatch.PASSES_TO_SAVE) {
                        tally.markReported()
                        due.add(Triple(tally.countedPasses, tally.countedSeconds, false))
                    }
                    due
                }
                reports.forEach { onFitMeasurement(it.first, it.second, it.third) }
            }
            // Worked out where the model runs, as its audio was (see
            // `runStreaming`): each segment's scores and the checks on its
            // text, over half a megabyte for a 40-word line, every pass.
            val outcome = withContext(passDispatcher) {
                if (pipe is StreamingPasses) {
                    val text = results.firstOrNull()?.text.orEmpty()
                    return@withContext PassOutcome(
                        results.size, results.size, emptyList(), text, null, emptyList(),
                        if (status.finished) null else intake.voicedChunks(end),
                    )
                }
                val summaries = results.map {
                    WhisperSegmentSummary(
                        text = it.text,
                        noSpeechProb = it.noSpeechProbability,
                        avgLogprob = WhisperPassScoring.averageLogprob(it, specialTokenBegin) ?: Float.NEGATIVE_INFINITY,
                        compressionRatio = WhisperPassScoring.compressionRatio(it, specialTokenBegin),
                        // Only on the pass that stays: a line still being written
                        // changes its mind about words as well as about itself.
                        uncertainWords = if (isFinal) WhisperPassScoring.uncertainWords(it, specialTokenBegin, languageCode) else emptyList(),
                        temperature = it.temperature ?: 0f,
                        scoredOverTokens = true,
                    )
                }
                // A live pass that used all its room was looping on one sound
                // (see `WhisperKitDecodeRoom.livePassTokens`).
                val ranOut = !isFinal && WhisperKitDecodeRoom.livePassRanOut(
                    wordTokens = results.sumOf { segment -> segment.tokens.count { it.id < specialTokenBegin } },
                    seconds = windowSeconds,
                )
                // A thank-you, or a one-word names list read back, alone in a
                // moment of voice is most likely household noise (see
                // `WhisperResultFilter.isUnvoicedPhrase`). When captions stop,
                // the last chunk may not be scored yet.
                val voicedChunks = if (status.finished) null else intake.voicedChunks(end)
                val pass = if (ranOut) WhisperResultFilter.PassText.nothing else speechFilter.passText(summaries, voicedChunks, echo)
                // Confidence has to describe exactly the text being shown, not
                // the whole pass -- a rejected hallucination segment can have a
                // confident logprob of its own and skew the mean either way for
                // content that never reaches the screen.
                PassOutcome(
                    seen = summaries.size,
                    accepted = pass.segments.size,
                    dropped = pass.dropped,
                    text = pass.text,
                    confidence = CaptionConfidence.whisperConfidence(pass.segments),
                    uncertainWords = pass.segments.flatMap { it.uncertainWords },
                    voicedChunks = voicedChunks,
                )
            }
            val text = outcome.text
            if (isFinal) droppedLines.add(outcome.dropped)
            synchronized(lock) {
                tally.recordSegments(seen = outcome.seen, accepted = outcome.accepted)
                if (isFinal) tally.recordFinalPass(cameBackEmpty = text.isEmpty())
            }

            // A final pass that comes back empty (the pad was silence and
            // the model changed its mind) must not erase what was shown --
            // and its confidence describes that unrelated, rejected pass,
            // not the text now being shown again, so it falls back too.
            val shown = if (text.isEmpty()) lastShownText else text
            val shownConfidence = if (text.isEmpty()) lastShownConfidence else outcome.confidence
            if (shown.isNotEmpty() && (isFinal || pipe !is StreamingPasses || shown != lastShownText)) {
                if (isFinal) finals.incrementAndGet()
                tokens.trySend(
                    TranscriptToken(
                        utteranceID = utteranceID,
                        text = shown,
                        isFinal = isFinal,
                        timestamp = if (isFinal && (previewsSkipped || !previewsWanted) && lastShownText.isEmpty()) decidedAt - maxOf(0.0, (total - (status.firstSpeechStart ?: total)).toDouble() / sampleRate - firstPassSpeechSeconds) else wallClockSeconds(),
                        confidence = shownConfidence,
                        uncertainWords = if (text.isEmpty()) emptyList() else outcome.uncertainWords,
                        voicedChunks = if (text.isEmpty()) null else outcome.voicedChunks,
                        speechStartSample = status.firstSpeechStart?.let { gone + it },
                        speechEndSample = gone + end,
                    ),
                )
                yielded += 1
                lastShownText = shown
                lastShownConfidence = shownConfidence
            }

            // With the count of tokens yielded so far: the pipeline acts on
            // the position only once it has handled that many.
            tell(gone + end)
            if (isFinal) {
                trim(end)
                utteranceID = UUID.randomUUID()
                samplesAtLastPass = 0
                lastShownText = ""
                lastShownConfidence = null
                previewsSkipped = false
                // How long a pass over the finished line took says little
                // about the next, shorter one; its first preview shouldn't
                // wait on it.
                lastLivePassSeconds = null
                if (status.finished && total - end == 0) break
            }
        }
    }

    // MARK: - Vocabulary prompt

    /**
     * Encodes the names list the way WhisperKit's own CLI does for
     * `--prompt`: a leading space, special tokens stripped, and only the
     * whole names from the top of the list (ordered most-important-first)
     * that fit the budget.
     */
    private fun promptTokens(pipe: WhisperPasses, terms: List<String>): List<Int>? {
        if (terms.isEmpty() || pipe is StreamingPasses) return null
        synchronized(lock) { promptCache }?.let { cached ->
            if (cached.first == terms) return cached.second
        }
        val begin = pipe.specialTokenBegin
        val encode = { text: String -> pipe.tokenize(text).filter { it < begin } }
        val text = VocabularyHints.whisperPrompt(terms, WhisperKitDecodeRoom.maxPromptTokens) { encode(it).size }
        if (text.isEmpty()) return null
        val ids = encode(" $text").take(WhisperKitDecodeRoom.maxPromptTokens)
        synchronized(lock) { promptCache = terms to ids }
        return ids.ifEmpty { null }
    }
}

private class PassOutcome(
    val seen: Int,
    val accepted: Int,
    val dropped: List<DropReason>,
    val text: String,
    val confidence: Float?,
    val uncertainWords: List<String>,
    val voicedChunks: Int?,
)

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
