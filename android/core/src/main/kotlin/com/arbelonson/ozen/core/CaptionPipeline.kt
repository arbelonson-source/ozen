package com.arbelonson.ozen.core

import java.math.BigDecimal
import java.math.MathContext
import java.text.BreakIterator
import java.util.Locale
import java.util.UUID
import kotlin.coroutines.CoroutineContext
import kotlin.coroutines.cancellation.CancellationException
import kotlin.math.log10
import kotlin.time.DurationUnit
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeMark
import kotlin.time.TimeSource
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.flow.takeWhile
import kotlinx.coroutines.flow.transformWhile
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/**
 * The live pipeline: microphone permission, audio session and input list,
 * engine preparation (with progress), capture, tokens fanned into caption
 * segments and speaker clusters. Every step lands in [phase], in order, so
 * the screen always reflects what's actually happening.
 *
 * Why the order matters: the first build prepared the engine *before*
 * touching audio, which meant the mic picker sat empty and the status
 * said "not checked" for the whole multi-minute Whisper download. Here the
 * audio session (cheap) comes first, so microphones are listed within a
 * second of launch, and the slow engine step reports progress the whole
 * time.
 *
 * Portable on purpose: every dependency is an interface, so this entire
 * sequence, including failure paths and engine hot-swapping, is unit
 * tested on the JVM with fakes before it ever meets a real device.
 *
 * Confinement: everything here belongs to one context, the dispatcher of
 * [scope] (the main thread in the app, a test dispatcher in tests). Every
 * public member must be used from it, and the callbacks the audio layer and
 * the network monitor hold must be invoked on it. The jobs this class starts
 * run in [scope]; [stop] and its relatives cancel them as the Swift tasks
 * were cancelled.
 */
class CaptionPipeline(
    private val scope: CoroutineScope,
    private val audio: AudioCapturing,
    private val engineFactory: (AppSettings) -> TranscriptionEngine,
    private val embedder: SpeakerEmbedding,
    private val soundDetector: SoundEventDetecting? = null,
    soundPolicy: SoundEventPolicy = SoundEventPolicy(),
    clusterer: EmbeddingClusterer = EmbeddingClusterer(),
    stabilizer: CaptionStabilizer = CaptionStabilizer(),
    recovery: AutoRecoveryPolicy = AutoRecoveryPolicy(),
    audioWatchdog: AudioStallWatchdog = AudioStallWatchdog(),
    private val network: NetworkMonitoring? = null,
    private val availableStorageBytes: (suspend () -> Long?)? = null,
    private val now: () -> Double = { System.currentTimeMillis() / 1000.0 },
    private val timeSource: TimeSource = TimeSource.Monotonic,
    private val embedderContext: CoroutineContext = Dispatchers.Default,
    private val retryWait: RetryWait = RetryWait(),
) {
    var phase: PipelinePhase = PipelinePhase.Idle
        private set(value) {
            val old = field
            field = value
            if (reviewRouting()) onInputsChanged?.invoke()
            // Download progress moves many times a second; only a change
            // of step is news.
            noteStep(old)
            if (value.isListening) {
                networkReturnReset.clear()
                deferredNetworkReturn?.cancel()
                deferredNetworkReturn = null
            }
            if (old.preparationProgress != null && value.preparationProgress != null) {
                onPreparationProgress?.invoke(value)
                return
            }
            onPhaseChange?.invoke(value)
        }

    /**
     * The lines on screen, oldest first. Each change makes a new list, so
     * one already handed out (to the screen, a save, the screen reader)
     * never changes under its reader, and the screen sees a new value at
     * every word. The new list shares all but one block of 64 lines with
     * the old one: copying every line at every word left about 40 KB of
     * garbage per word at 10,000 lines, several times over, and the
     * garbage collector of a cheap phone kept running while people talked.
     */
    val segments: List<TranscriptSegment> get() = shownLines
    private var shownLines = ChunkedList.empty<TranscriptSegment>()
    private val visibility = CaptionPipelineVisibility()
    private var voiceDeadline: Job? = null
    private var savedProfiles: List<SpeakerProfile>? = null
    var availableInputs: List<AudioInputDescriptor> = emptyList()
        private set
    var selectedInputUID: String? = null
        private set
    var activeEngineKind: TranscriptionEngineKind? = null
        private set
    var speakerClusters: List<SpeakerCluster> = emptyList()
        private set

    private var statsData = PipelineStats()

    val stats: PipelineStats get() = statsData.copy()

    /**
     * Lines finished since launch, as `stats.segmentsCommitted`, but
     * observed on its own: `stats` changes with every chunk of audio, and
     * a caption screen that read it to hear of finished lines was drawn
     * again ten or more times a second, silence included. It also moves
     * when a line finished on the stale-commit guess finishes again (see
     * [noteFinished]), which `segmentsCommitted` counts once.
     */
    var committedLineCount = 0
        private set

    /** When listening last began, as `stats.sessionStartedAt`, observed on its own for the same reason. */
    var listeningStartedAt: Double? = null
        private set

    /** Alert sounds heard too faintly to alert, for the diagnostics report. */
    var soundNearMisses = SoundNearMisses()
        private set

    /** The classifier confidence a sound needs to raise an alert. */
    val soundAlertConfidence: Double get() = soundPolicy.minimumConfidence

    /** Failures, retries and recoveries in order, for the diagnostics report. */
    var eventLog = PipelineEventLog()
        private set

    /** Called with each event as it is kept, for the journal on disk. */
    var onEvent: ((PipelineEvent) -> Unit)? = null
    private var stepBeganAt: Double? = null

    /**
     * Keywords the reader asked to be told about, as they're spotted in
     * captions. Each entry fires once per utterance (partial updates of
     * the same sentence don't re-fire), newest last, capped so a long
     * evening never grows this without bound.
     */
    var keywordHits: List<KeywordHit> = emptyList()
        private set

    /** Segments that contain at least one keyword hit, for highlighting. */
    var keywordHitSegmentIDs: Set<UUID> = emptySet()
        private set

    /** A voice sample for a speaker profile is being recorded. */
    var isRecordingVoice = false
        private set

    /**
     * An external microphone went away mid-conversation and the phone's
     * own took over: said on screen, since captions get worse quietly.
     */
    var microphoneDrop = MicrophoneDropNotice()
        private set
    private var lastSelectedInput: AudioInputDescriptor? = null

    /**
     * The picked microphone is listed but the recording is routed to a
     * different one for longer than [RoutedElsewhere.SETTLE_SECONDS]: a
     * Bluetooth pick the phone did not honour. Said on screen, since the
     * captions then come from the wrong place.
     */
    var routedElsewhere: RoutedElsewhere? = null
        private set
    private var routingCandidate: RoutedElsewhere? = null
    private var routingTask: Job? = null

    /**
     * Her own pick stopped sending sound [FALLBACK_AFTER_FAILURES] times in
     * a row, so captions listen through the phone's own microphone until she
     * picks one, the pick comes back after going away, or captions stop. The
     * saved pick is never changed.
     */
    private var fallback: RoutedElsewhere? = null
    private var failingPick: String? = null
    private var pickFailures = 0
    private var pickLeftTheList = false

    /** The microphone really recording, when the audio layer can tell. */
    val inputInUse: AudioInputDescriptor? get() = audio.inputInUse

    /** Doorbell/siren/kettle alerts that passed [soundPolicy], newest last. */
    var soundAlerts: List<SoundAlert> = emptyList()
        private set

    /**
     * The alert the caption screen shows, buzzes for and reads out: the
     * newest, except that a weaker label from the same classifier reading
     * (a smoke alarm also scored as an alarm clock) doesn't take the
     * stronger one's place. Dismissing a banner leaves it as it is, so the
     * alert before it isn't replayed as if it had just been heard.
     */
    var screenSoundAlert: SoundAlert? = null
        private set
    private var screenSoundAlertRaisedAt: Double? = null

    /**
     * The alert whose banner the screen shows. A lesser sound heard while
     * it lasts is [screenSoundAlert] (it buzzes and is read out) but
     * doesn't take the banner (`SoundAlert.takesBanner`): closing a
     * covering screen handed the banner to the kettle, not the alarm.
     */
    var bannerSoundAlert: SoundAlert? = null
        private set
    private var bannerSoundAlertRaisedAt: Double? = null

    /** Tunable from Settings without a restart. */
    var soundPolicy: SoundEventPolicy = soundPolicy
    private var soundsIgnoredFrom: Double = 0.0
    private var soundsIgnoredUntil: Double = 0.0

    private var settingsInUse: AppSettings? = null

    /**
     * The settings the running (or last-run) session was started with.
     * Engine/model/language changes need a restart; input changes don't.
     */
    val activeSettings: AppSettings? get() = settingsInUse?.copy()

    /**
     * Cloud captions stopped for something only a person can fix (no
     * key, no credit) or no internet, and the phone's own model, already
     * downloaded, took over. Lasts until captions are next started with
     * the chosen settings; the saved choice itself is never changed.
     */
    var isCoveringForCloud = false
        private set

    /**
     * Why the phone's model took over, while it covers: a refused home
     * server pairing code needs someone to re-enter it, an unreachable
     * server doesn't.
     */
    var coverReason: EngineUnavailability.Kind? = null
        private set

    /** What the failure that made the phone cover said, so the screen can tell a changed pairing from a wrong or missing code. */
    var coverDetail: String? = null
        private set

    /**
     * While the phone covers for a home computer it couldn't reach, how
     * often to look whether the computer is back. Without it a single
     * dropped connection kept a phone that is never stopped on its own
     * model for good.
     */
    var homeServerRecheckSeconds: Double = 60.0

    /**
     * A computer that restarted is back within seconds, and talk that never
     * goes quiet needs answers in a row, a minute apart: after the phone's
     * model takes over, checks start this far apart for
     * [homeServerReturnSeconds], however long each one takes to give up.
     * Once it answers, the answers still missing for a switch at a breath
     * are asked for this far apart too. Not for a computer that keeps dropping, which keeps its
     * longer wait.
     */
    var homeServerReturnCheckSeconds: Double = 5.0
    var homeServerReturnSeconds: Double = 60.0

    /**
     * With no backup on the phone, captions stop when the home computer
     * can't be reached, and once the quick retries run out it is asked
     * this often at first. Shorter than the switch-back minute: here
     * nothing is being captioned meanwhile, and a computer that woke up
     * just after a check left her without captions for most of a minute
     * more (44 s in a drill with the real server). A check is one
     * connection attempt. After two minutes the checks come further apart
     * (see [WaitingPace]).
     */
    var homeServerWaitSeconds: Double = 15.0

    /**
     * The cloud counterpart of [homeServerWaitSeconds]: with a cloud engine
     * chosen, no model on the phone to take over and the quick retries used
     * up, the cloud is asked this often and captions start once it answers.
     * Calmer than the home computer's 15 s: the cloud is asked over the
     * internet, and an outage there rarely ends within seconds. After two
     * minutes the checks come further apart (see [WaitingPace]).
     */
    var cloudWaitSeconds: Double = 30.0

    /**
     * Someone is looking at the captions: the caption screen in front with
     * the screen on, as the app reports it. Captions waiting for the
     * computer or the cloud then keep asking at their first, quick pace
     * (see [nextCheckWait]): with the waits slowed down regardless, a
     * computer back from an update was found minutes late while the person
     * watched the screen. Coming back in sight asks at once.
     */
    @Volatile
    var watched: Boolean = false
        set(value) {
            val back = value && !field
            field = value
            if (back) retryWait.nudge()
        }

    private val cloudProblemsForAPerson = setOf(
        EngineUnavailability.Kind.CloudKeyNeeded,
        EngineUnavailability.Kind.CloudOutOfCredit,
        EngineUnavailability.Kind.CloudLanguageNotCovered,
    )

    /**
     * While the phone covers for the cloud after losing the internet, how
     * often to look whether it can be reached again. Without it, a single
     * dropped connection kept a phone that is never stopped on its own
     * model for good (the weaker, more battery-hungry choice) until
     * someone restarted the app.
     */
    var cloudRecheckSeconds: Double = 60.0

    /** How long a download waits for the system's first word on the network. */
    var networkFirstReportWaitSeconds: Double = 2.0

    /**
     * Only switch back after this long without new words or speech, so a
     * sentence isn't cut in half.
     */
    var homeServerSwitchBackQuietSeconds: Double = 2.0

    /**
     * What the phone's model waits through while it loads, when it is not
     * a first set-up, before the screen says it can take a few minutes:
     * 15 seconds. A test holds it until it has seen the plain "loading",
     * which a busy machine could otherwise sleep straight through.
     */
    var slowLoadWait: suspend () -> Unit = { delay(15.seconds) }

    /**
     * How long a download may send no progress before its time left is
     * taken off the screen: at least this long, and [downloadQuietGaps]
     * times its usual gap between reports, so a slow connection that
     * reports every 20 seconds doesn't make it flicker. At the end of the
     * recommended model's download the files are checked and compiled
     * with no progress for a minute or more, and the last estimate, "less
     * than a minute left", stayed on screen all that time.
     */
    var downloadQuietSeconds: Double = 30.0
    var downloadQuietGaps: Double = 3.0

    /**
     * After this many checks in a row found it back, switch at the next
     * finished line even without a quiet moment: a TV or a lively table
     * may never go quiet for long, and every minute on the phone's own
     * model is a minute of weaker captions.
     */
    var switchBackAfterAnsweredChecks = 3

    /**
     * That switch still waits for a breath this long since the last
     * speech: the phone's model writes nothing for the first second or
     * so of a sentence, and switching then loses its start.
     */
    var switchBackBreathSeconds: Double = 0.4

    /**
     * How long a breath is looked for after a check that allows that
     * switch, before waiting for the next check a minute later.
     */
    var switchBackBreathWaitSeconds: Double = 10.0

    /**
     * A computer that answers the check but drops again soon after
     * captions went back to it (one that hangs on audio stalls for 35 s
     * first) would otherwise be switched to every minute, each time
     * costing her half a minute of captions. Every drop within this long
     * of switching back doubles the wait before the next try, up to 16
     * times; a drop after a good stretch starts over.
     */
    var homeServerFlapWindowSeconds: Double = 300.0
    private var homeServerSwitchedBackAt: TimeMark? = null
    private var homeServerFlaps = 0
    val currentHomeServerRecheckSeconds: Double
        get() = homeServerRecheckSeconds * (1 shl homeServerFlaps).toDouble()

    /**
     * The same for the cloud: a connection that answers the check but
     * drops again soon after switching back doubles the wait, up to 16x.
     */
    var cloudFlapWindowSeconds: Double = 300.0
    private var cloudSwitchedBackAt: TimeMark? = null
    private var cloudFlaps = 0

    /**
     * A phone back online asks the cloud at once instead of at the next
     * [cloudRecheckSeconds], and for a few checks after, this far apart:
     * the first may come before the connection carries anything, and talk
     * that never goes quiet needs answers in a row. Not for a connection
     * that keeps dropping, which keeps its longer wait.
     */
    var cloudReturnCheckSeconds: Double = 5.0
    private var connectionReports = 0
    private var cloudNetworkLost = false
    private var cloudNetworkReturned = false
    private var homeComputerTriedAfterPhoneModel = false
    val currentCloudRecheckSeconds: Double
        get() = cloudRecheckSeconds * (1 shl cloudFlaps).toDouble()
    private var coveredSettings: AppSettings? = null

    /**
     * The last half-minute of microphone sound, in memory only, so that
     * "mark a problem" can keep what was actually heard. Cleared when
     * captions stop.
     */
    private val recentAudio = RecentAudio(seconds = 30.0, sampleRate = 16_000.0)
    val recentAudioSamples: FloatArray get() = recentAudio.tail(markedSoundStart, Int.MAX_VALUE)
    private var markedSoundStart = 0L

    /** The sound so far belongs to the conversation before: a problem marked in the next one keeps none of it. */
    fun forgetRecentSound() {
        markedSoundStart = recentAudio.totalAppended
    }

    /**
     * What a home computer that vanished took with it: see [prepareReplay].
     * [lastFinalHeard] is where in [recentAudio] the newest line it finished
     * was first heard, from its first partial, so a final that comes late
     * does not move the replay start past speech it never captioned.
     */
    private var sessionAudioStart = 0L
    private var replayFloor = 0L
    private var historyResumedAt = 0L
    private var untimedReplayOpen = false
    private var lastFinalHeard: HeardLine? = null
    private var cutOffHeard: HeardLine? = null
    private val utteranceFirstHeard = HashMap<UUID, Long>()
    private var pendingReplay = FloatArray(0)
    private var pendingReplayDedupe: List<String> = emptyList()
    private var replayDedupeHidden = false
    private var replayDedupe: List<String> = emptyList()
    private var replayUtterance: UUID? = null
    private var replayVoiceStart: Long? = null
    private var replayVoiceLine: UUID? = null
    private var replayGraceCrossedMidUtterance = false
    private var pendingReplayedLines: Set<UUID> = emptySet()
    private var replayedLines: Set<UUID> = emptySet()

    private class HeardLine(val id: UUID, val position: Long, val text: String, val endedAt: Long, val timedEnd: Long? = null)

    /**
     * Where a replay begins in [recentAudio], the last line's words it
     * leaves out, and when each open line was first heard. A start that
     * ends before its engine hears the replay (a phone model refused for
     * memory or that fails to load) leaves its own in [unheardReplayFrom]:
     * the next cover replays from there, not from the failed start's
     * beginning, which left out what was said before the cloud was lost.
     */
    private class ReplayFrom(
        val begin: Long,
        val dedupe: List<String>,
        val dedupeEndedAt: Long?,
        val dedupeID: UUID?,
        val firstHeard: Map<UUID, Long>,
        val heardAt: Long?,
        val cutOff: HeardLine?,
        val timedEnd: Long?,
    )
    private var pendingReplayFrom: ReplayFrom? = null
    private var unheardReplayFrom: ReplayFrom? = null
    private var homeServerRecheck: Job? = null
    private var cloudRecheck: Job? = null

    /**
     * The room the last download refused for want of space needed, so a
     * return to the app only retries once that much is free.
     */
    private var storageNeededMegabytes: Int? = null
    private var nextStartCoversCloud = false

    /** Set while a failure is waiting to be retried automatically. */
    var scheduledRetry: ScheduledRetry? = null
        private set

    /**
     * The failure a model on the phone is getting ready to cover, from
     * the moment the failure is shown until the cover starts or won't.
     */
    private var pendingCover: PipelineFailure? = null

    /**
     * Captions stopped, but a retry or the phone's own model is on its
     * way: no reason to tell her they stopped.
     */
    val isRecoveringByItself: Boolean get() = scheduledRetry != null || pendingCover != null

    /**
     * How long the model download has left at its current pace, while
     * one runs and there's enough to go on (see `DownloadEstimator`).
     */
    var downloadSecondsRemaining: Double? = null
        private set

    /** When the preparation progress on screen was last replaced. */
    private var progressShownAt: Double = Double.NEGATIVE_INFINITY
    private var downloadEstimator = DownloadEstimator()
    private var downloadQuiet: Job? = null

    /**
     * Called for every new sound alert the screen takes up, e.g. to post a
     * notification while the app isn't on screen: not for a weaker label
     * of the same reading, so a smoke alarm also scored as an alarm clock
     * is one notification, not a second naming the clock.
     */
    var onSoundLabelChanged: ((SoundAlert) -> Unit)? = null
    var onSoundAlert: ((SoundAlert) -> Unit)? = null

    /** Called with the fresh keyword hits in a line, and the line itself. */
    var onKeywordHits: ((List<KeywordHit>, TranscriptSegment) -> Unit)? = null

    /**
     * Called when [phase] moves to another step (not for each bit of
     * download progress). Runs as the phase is set, before the pipeline
     * has finished reacting to it: a failure's retry, for one, is lined up
     * just after.
     */
    var onPhaseChange: ((PipelinePhase) -> Unit)? = null

    /** The model behind the built-in recognition began to load, which no change of step announces. */
    var onWaitingModelLoading: (() -> Unit)? = null

    /**
     * Each later step or percent while the engine gets ready, which
     * [onPhaseChange] leaves out. The screen has to hear them: without
     * them it said "Checking the transcription engine" for a whole
     * download, never its percent or the set-up after it.
     */
    var onPreparationProgress: ((PipelinePhase) -> Unit)? = null

    /**
     * A caption line was added or changed, or the transcript was cleared.
     * For what follows the captions outside the app's own screen (the
     * lock screen).
     */
    var onCaptionsChanged: (() -> Unit)? = null

    /** History follows a line's privacy choice before either part reaches the screen. */
    var onLineSplit: ((UUID, UUID) -> Unit)? = null

    /** Earlier speech can acquire a new ID after saving has resumed. */
    var onPrivateLine: ((UUID) -> Unit)? = null

    // A request can first assign an ID after another microphone chunk.
    // Separate untimed recognition at the recorded boundary, even if the
    // engine is still reading queued audio when the switch changes.
    private fun historyRequests(
        engine: TranscriptionEngine,
        language: String,
        audio: Flow<FloatArray>,
    ): Flow<TranscriptToken> {
        if (engine.kind != TranscriptionEngineKind.Cloud && engine.kind != TranscriptionEngineKind.AppleSpeech) {
            return engine.stream(language, audio)
        }
        val base = sessionAudioStart - replayedSamples
        val run = runID
        fun open(): Pair<Channel<FloatArray>, Flow<TranscriptToken>> {
            val input = Channel<FloatArray>(AudioFanOut.DEFAULT_BUFFER_LIMIT, BufferOverflow.DROP_OLDEST)
            return input to engine.stream(language, input.receiveAsFlow())
        }
        val first = open()
        return channelFlow {
            var origin = 0
            var finishing: Job? = null
            lateinit var pump: Job
            fun request(start: Int): Pair<Channel<FloatArray>, Job> {
                val (input, tokens) = if (start == 0) first else open()
                val reader = launch {
                    try {
                        tokens.collect { token ->
                            send(
                                token.copy(
                                    historyStartSample = start + (token.historyStartSample ?: 0),
                                    speechStartSample = token.speechStartSample?.plus(start),
                                    speechEndSample = token.speechEndSample?.plus(start),
                                ),
                            )
                        }
                    } catch (error: Exception) {
                        if (start == origin) throw error
                    } finally {
                        if (isActive && start == origin) {
                            // The pause deadline cancels the whole flow. A
                            // silent new request must not end it early.
                            if (pausedRun == run) finishing?.join() else finishing?.cancel()
                            pump.cancel()
                        }
                    }
                }
                return input to reader
            }
            pump = launch(start = CoroutineStart.LAZY) {
                var active = request(0)
                var position = 0
                try {
                    audio.collect { chunk ->
                        val boundary = historyResumedAt - base
                        if (boundary > origin && position >= boundary) {
                            // End the audio but keep the last reply for live captions.
                            finishing?.cancel()
                            finishing = active.second
                            origin = position
                            active.first.close()
                            if (engine.kind == TranscriptionEngineKind.AppleSpeech) {
                                // Android needs the previous recognizer released first.
                                // The fan-out holds 3,000 chunks (normally 25 in this wait).
                                val previous = active.second
                                if (withTimeoutOrNull(2_500L) { previous.join() } == null) {
                                    // Pause already bounds both readers with one four-second deadline.
                                    if (pausedRun == run) previous.join() else previous.cancelAndJoin()
                                }
                                finishing = null
                            }
                            active = request(origin)
                        }
                        active.first.trySend(chunk)
                        position += chunk.size
                    }
                } finally {
                    active.first.close()
                }
            }
            pump.start()
        }
    }

    fun historySavingResumed() {
        historyResumedAt = recentAudio.totalAppended
        // The next reply can belong to audio sent before saving resumed.
        (currentEngine as? HomeServerEngine)?.includeSpeechBounds = true
    }

    /** Includes provisional readbacks waiting for the engine's final words. */
    fun pendingLineIDs(): Set<UUID> = visibility.pendingLineIDs()

    /**
     * The microphones, the one in use, or [microphoneDrop] changed: a
     * microphone plugged in or out, a refresh, a choice in the picker.
     * Android's screens don't observe the pipeline as SwiftUI's do.
     */
    var onInputsChanged: (() -> Unit)? = null

    val inputLevel: Float get() = audio.inputLevel

    /** The connection as last reported, for diagnostics; null when unknown. */
    val networkConditions: NetworkConditions? get() = network?.current

    /** The connection changed, so the status line can follow it live. */
    var onNetworkChanged: (() -> Unit)? = null

    /** The engine of the current run, so vocabulary edits reach it live. */
    private var currentEngine: TranscriptionEngine? = null
    private var keywordLine: UUID? = null
    private var cutBeforeKeywordLine: UUID? = null
    private var keywordMatcher = KeywordAlertMatcher(emptyList())
    private var keywordDeduplicator = KeywordAlertDeduplicator()
    private var clusterer: EmbeddingClusterer = clusterer
    private var stabilizer: CaptionStabilizer = stabilizer
    private val engineCache = LinkedHashMap<String, TranscriptionEngine>()
    private val clearedUtterances = HashMap<UUID, List<String>>()

    private class ClearedTurnCarry(val timestamp: Double, val words: List<String>)

    /**
     * The cloud finishes a sentence as one line per speaker, each after
     * the first under a new id. The cleared words the first line did not
     * use belong to the next speaker's line of the same finished sentence.
     */
    private var clearedTurnCarry: ClearedTurnCarry? = null

    /**
     * Each sentence still being said, as the engine last sent it, before
     * any cleared words were cut from it.
     */
    private val incomingText = HashMap<UUID, String>()
    private var fanOut: FlowAudioFanOut? = null
    private var streamTask: Job? = null
    private var pausedRun: UUID? = null
    private var pauseDeadline: Job? = null
    var onPauseFinished: (() -> Unit)? = null
    private var embeddingTask: Job? = null
    private var soundTask: Job? = null

    /** Changes with every start of the sound detector; see [soundAvailabilityReporter]. */
    private var soundDetectorToken: UUID? = null

    private var soundClassifierUnavailable = false
        set(value) {
            if (field == value) return
            field = value
            statsData.soundDetectionRunning = !value && soundTask != null
            onSoundAlertsAvailabilityChange?.invoke()
        }

    /**
     * Sound alerts are on, and the classifier can't be made to work: it
     * keeps being tried again, and this clears when one works.
     */
    val soundAlertsNotWorking: Boolean get() = (soundClassifierUnavailable || soundsOnlyMicrophoneSilent) && soundPolicy.preferences.isEnabled

    /**
     * Sounds alone are listened for and the microphone has sent nothing but
     * exact zeros for [SOUNDS_ONLY_SILENCE_SECONDS]: an unrouted or blocked
     * microphone, not a quiet room (a real one always has a noise floor).
     * Listening goes on and this clears the moment real audio returns.
     */
    val soundAlertsMicrophoneSilent: Boolean get() = soundsOnlyMicrophoneSilent && soundPolicy.preferences.isEnabled

    private var soundsOnlyMicrophoneSilent = false
        set(value) {
            if (field == value) return
            field = value
            onSoundAlertsAvailabilityChange?.invoke()
        }

    /**
     * Sound alerts are on and something is meant to be listening: captions
     * are running or on their way back, or sounds alone were chosen. False
     * once she turned them off or paused or stopped on purpose.
     */
    val soundAlertsMeantToRun: Boolean
        get() = soundPolicy.preferences.isEnabled && (soundsOnlyChosen || (phase != PipelinePhase.Idle && phase != PipelinePhase.Paused))

    /** Called when [soundAlertsNotWorking] may have changed. */
    var onSoundAlertsAvailabilityChange: (() -> Unit)? = null

    /**
     * The microphone is on for sound alerts alone, while captions wait to
     * come back (see [listenForSoundsMeanwhile]). The phone's battery runs
     * down then too, so its warnings stay on.
     */
    var isListeningForSoundsOnly = false
        private set
    /**
     * Sounds alone were asked for (see [listenForSoundsOnly]), as against
     * being the fallback of a failure. A call or a voice sample takes the
     * microphone for a while; this brings the sounds back after.
     */
    var soundsOnlyChosen = false
        private set

    /** What the screen says: chosen, and not switched off between two tries. */
    val soundsOnlyShown: Boolean get() = soundsOnlyChosen && soundPolicy.preferences.isEnabled

    /**
     * With [soundsOnlyShown]: the microphone stopped and nothing is heard, so
     * nobody may be told that sounds are listened for. Not said for the first
     * retries of a microphone that did deliver, over in a few seconds; true
     * until it delivers again, not only until it opens. The choice itself stands meanwhile, and with it
     * the listening service: without that Android takes the microphone away.
     */
    val soundsOnlyStartingAgain: Boolean
        get() = soundsOnlyShown && (soundsOnlyOutLong || (!isListeningForSoundsOnly && otherAppWait.waiting && otherAppWait.attempts > 0))

    private var soundsOnlyOutLong = false
        set(value) {
            if (field == value) return
            field = value
            onPhaseChange?.invoke(phase)
        }

    /** What [soundsOnlyChunks] stood at when the microphone was last lost: no more by the next loss, and it opened without ever delivering. */
    private var soundsOnlyChunksWhenLost = 0

    private val soundsOnlyOpening = ArrayList<UUID>()

    /**
     * Sounds alone were chosen, and the microphone stopped and would not
     * open again however often it was tried: the status no longer says it
     * listens, and the phone put away is told. Cleared by the next start,
     * stop or choice of sounds alone.
     */
    var soundsOnlyStoppedByItself = false
        private set

    private var soundsOnlyAttempts = 0
    private val otherAppWait = OtherAppWait()
    private var otherAppHoldTask: Job? = null

    /** Another app has held the microphone since sound alerts last heard it; the notice's minute runs through the retries. */
    val isWaitingOnOtherApp: Boolean get() = soundsOnlyChosen && otherAppWait.waiting
    private var soundsOnlySince: Double? = null
    private var soundsOnlyRetryTask: Job? = null
    private var soundsOnlyWatch: Job? = null

    @Volatile
    private var soundsOnlyChunks = 0

    private var soundsOnlySilence = AudioStallWatchdog(silenceSeconds = SOUNDS_ONLY_SILENCE_SECONDS)

    private var staleCommitTask: Job? = null
    private val staleWake = Channel<Unit>(Channel.CONFLATED)
    private var staleLoopIdle = false
    internal var staleCheckObserver: ((Double) -> Unit)? = null
    private var utteranceClusterAssignments = HashMap<UUID, Int>()
    private var correctedUtterances = HashSet<UUID>()

    /** The voice print heard for each recent line, so a line said to be someone else can seed that person's voice (see [keepPrint]). */
    private var utteranceEmbeddings = HashMap<UUID, VoicePrint>()
    private var utteranceEmbeddingOrder = ArrayDeque<UUID>()

    /**
     * Decides whether an embedding window holds a voice at all. Silence
     * and background noise must not open phantom speakers or drag a real
     * person's voice profile toward the fridge hum.
     */
    private var embeddingVoiceDetector = EnergyVoiceDetector()

    /**
     * When the microphone last heard speech, words or not: the phone's
     * model writes a sentence's first word a second or two after it
     * began, and a switch back in that gap lost the sentence's start.
     */
    private var lastSpeechAt: Double? = null

    /**
     * The run whose voice analysis is going on. Audio waits unheard until
     * it ends (the first model load can take tens of seconds), so an old
     * [lastSpeechAt] doesn't mean the room is quiet. What waited is read
     * without suspending once it ends, before any switch back can look.
     */
    private var analyzingVoiceRun: UUID? = null
    private var silencePhraseGuard = SilencePhraseGuard()
    private val handFixes = HashMap<UUID, WordFixes.HandEdits>()

    /** [print] is null when the window may be the end of that person's own line: the reply after it can be anybody's. */
    private class RecentSpeechCluster(val id: Int, val at: Double, val print: VoicePrint?)

    /**
     * What the voice windows have said about the line being written: the
     * windows heard per voice, the words on the line when the previous
     * window ended, and a run of windows that were not the line's voice
     * (or doubtful), with the word it began at.
     */
    private class LineVoice(val line: UUID) {
        val windows = HashMap<Int, Int>()
        var speaker: Int? = null
        var boundaryWords = 0
        var suspectStart: Int? = null
        var suspectCluster: Int? = null
        var suspectWindows = 0
        var suspectEmbedding: FloatArray? = null

        /** The newest clear window of each voice heard on the line. */
        val clearPrints = HashMap<Int, FloatArray>()
        var suspectKnown = false
        var claimedLate = false

        /** The line's engine words (comparable) when the previous window ended, and those said before the suspect run. */
        var boundaryText: List<String> = emptyList()
        var suspectPrefix: List<String> = emptyList()
        var confirmedCluster: Int? = null
        var confirmedStart = 0

        /** Windows of other voices that were held, then moved here by a split with no words of their own past [wordlessFrom]. */
        val wordless = HashMap<Int, Int>()
        var wordlessFrom = 0

        /** One window of another voice already known: a reply the end of the line will split off. */
        fun knownReplyPending(): Boolean {
            val cluster = suspectCluster ?: return false
            return suspectKnown && cluster != speaker && (suspectStart ?: 0) > 0 && suspectEmbedding != null
        }
    }

    private val lineVoices = HashMap<UUID, LineVoice>()

    /** A line's voice record; one that already took a speaker (heard before its words came) starts with that voice. */
    private fun voiceFor(line: UUID): LineVoice = lineVoices.getOrPut(line) {
        LineVoice(line).also { voice ->
            utteranceClusterAssignments[line]?.let {
                voice.speaker = it
                voice.windows[it] = 1
            }
        }
    }

    /**
     * After a line was split, the engine keeps sending the whole sentence
     * under its own id: the words already said ([spoken], as comparable
     * words) are cut off each time and the rest goes to the line [target].
     * Keyed by the engine's id; a second split extends the same route.
     */
    private class LineSplit(val target: UUID, val spoken: List<String>, val parts: List<UUID>, val reply: List<String>, val cuts: List<Int>)

    private val lineSplits = HashMap<UUID, LineSplit>()
    private val lineSplitOwners = HashMap<UUID, UUID>()
    private val splitSuccessors = HashMap<UUID, UUID>()

    /**
     * The speaker of the most recent window that held speech while no line
     * was open. A short reply ("ken", yes) is often over before its
     * caption line exists, so a new line with no speaker yet takes this one
     * if it is recent.
     */
    private var recentSpeechCluster: RecentSpeechCluster? = null

    /**
     * Every voice window of this run with where its speech was, and where
     * each recent line's audio was, both counted in samples of the live
     * audio. A line that appears late (a slow phone, the app in the
     * background) takes the voice heard in its own audio, never whoever
     * spoke last. Engines that don't say where a line's audio was leave it
     * to [recentSpeechCluster].
     */
    private val heardVoices = HeardVoices()
    private val lineSpans = LinkedHashMap<UUID, AudioSpan>()

    private class VoiceWindow(
        val embedding: FloatArray,
        val cluster: Int,
        val opened: Boolean,
        val openedByPair: Boolean,
        val doubtful: Boolean,
        val speech: AudioSpan,
        val place: WordPlace,
    )

    /** Where on its line's words a voice window was heard. */
    private class WordPlace(val wordsBefore: Int, val prefixBefore: List<String>, val wordless: Boolean = false)

    private class VoiceBeingRead(val line: UUID, val place: WordPlace)

    /**
     * The open line of the window being read now: a split meanwhile moves
     * it to the new line, as it moves the windows waiting for the line.
     */
    private var voiceBeingRead: VoiceBeingRead? = null

    private class AwaitedVoices(val line: UUID, val windows: List<VoiceWindow>)

    /**
     * Voice windows heard past the audio an open line has reported so far.
     * The line's next words show whether they were said on it.
     */
    private var awaitedVoices: AwaitedVoices? = null

    private fun hearAwaitedVoices(token: TranscriptToken) {
        val line = lineSplits[token.utteranceID]?.target ?: token.utteranceID
        if (awaitedVoices?.line != line) return
        val start = token.speechStartSample
        val end = token.speechEndSample
        if (start != null && end != null) {
            val span = AudioSpan(start - replayedSamples, end - replayedSamples)
            // Read again after each one: a split moves the rest to the new line.
            while (true) {
                val awaited = awaitedVoices ?: break
                val window = awaited.windows.firstOrNull { span.holds(it.speech) } ?: break
                awaitedVoices = AwaitedVoices(awaited.line, awaited.windows - window)
                hearOnOpenLine(window, awaited.line)
            }
        }
        if (token.isFinal || awaitedVoices?.windows?.isEmpty() == true) awaitedVoices = null
    }

    /**
     * A window's place on the new line of a split, counted from the cut.
     * One with no words of its own past the cut counts as heard after the
     * words there now, as a live window would.
     */
    private fun moved(place: WordPlace, cut: Int, engineWords: List<String>, next: LineVoice): WordPlace {
        val end = alignedPosition(place.wordsBefore, place.prefixBefore, engineWords) ?: engineWords.size
        val wordless = end <= cut || end >= engineWords.size
        return WordPlace(
            if (wordless) next.boundaryWords else end - cut,
            if (wordless) next.boundaryText else next.boundaryText.take(end - cut),
            wordless,
        )
    }

    /**
     * Voices still waiting for a line that was just split were heard after
     * the voice that split it, so they wait for the new line.
     */
    private fun moveAwaitedVoices(line: UUID, tailID: UUID, cut: Int, engineWords: List<String>, next: LineVoice) {
        val awaited = awaitedVoices?.takeIf { it.line == line } ?: return
        val windows = awaited.windows.map {
            VoiceWindow(
                it.embedding, it.cluster, it.opened, it.openedByPair, it.doubtful, it.speech,
                moved(it.place, cut, engineWords, next),
            )
        }
        awaitedVoices = AwaitedVoices(tailID, windows)
    }

    private fun awaitAudio(line: UUID, window: VoiceWindow) {
        val waiting = awaitedVoices?.takeIf { it.line == line }?.windows.orEmpty()
        awaitedVoices = AwaitedVoices(line, (waiting + window).takeLast(AWAITED_VOICE_LIMIT))
    }

    private fun hearOnOpenLine(window: VoiceWindow, line: UUID) = hearOnOpenLine(
        window.embedding, window.cluster, line, window.place.wordsBefore, window.place.prefixBefore,
        window.opened, window.openedByPair, window.doubtful, window.place.wordless,
    )

    /** Samples of replay the engine hears before the live audio, which the voice reader never gets. */
    private var replayedSamples = 0L

    /**
     * Where the speech ends in the audio replayed to the engine, until a
     * finished line of its own reaches there (within half a second).
     */
    private var replayOwedUntil: Int? = null
    private var pendingReplayOwed: Int? = null

    // Once hiding ends, a timed final can join a guest's answer to a
    // hidden draft. Only consider new words after speech resumes.
    // A longer timestamp alone can just be silence added by the engine.
    private fun hasReplyAfterReader(span: AudioSpan): Boolean {
        if (span.start < 0 || span.end <= span.start) return false
        val start = sessionAudioStart + span.start
        val after = visibility.hiddenReplay.skip(start)
        if (after <= start) return false
        val audio = recentAudio.tail(after, Int.MAX_VALUE)
        val end = recentAudio.totalAppended
        val step = RecognitionRequestPolicy.SAMPLE_RATE / 10
        val limit = (minOf(end, sessionAudioStart + span.end) - (end - audio.size)).coerceAtLeast(0).toInt()
        var paused = false
        var speech = 0
        for (i in 0..(limit - step) step step) {
            if (EnergyVoiceDetector.rms(audio.copyOfRange(i, i + step)) <= embeddingVoiceDetector.threshold) {
                paused = true
                speech = 0
            } else if (paused) {
                speech++
                if (speech == 2) return true
            }
        }
        return false
    }

    private fun noteSpan(token: TranscriptToken): AudioSpan? {
        val start = token.speechStartSample ?: return null
        val end = token.speechEndSample ?: return null
        val span = AudioSpan(start - replayedSamples, end - replayedSamples)
        setSpan(span, token.utteranceID)
        return span
    }

    private fun setSpan(span: AudioSpan, line: UUID) {
        lineSpans[line] = span
        if (lineSpans.size > LINE_SPAN_LIMIT) lineSpans.remove(lineSpans.keys.first())
    }

    /** The earliest line still without a speaker whose own audio holds [speech]. */
    private fun lineAwaiting(speech: AudioSpan): TranscriptSegment? =
        lineSpans.filterValues { it.holds(speech) }.keys.firstNotNullOfOrNull { id ->
            (if (visibility.enabled) stabilizer.line(id) else segments.lastOrNull { it.id == id })?.takeIf {
                it.speakerClusterID == null && utteranceClusterAssignments[id] == null && id !in correctedUtterances
            }
        }

    /**
     * Every `start()` gets a fresh run id; async continuations from an
     * earlier run (a progress callback arriving after a restart, say)
     * compare against it and drop themselves instead of clobbering state.
     */
    private var runID: UUID = UUID.randomUUID()

    /**
     * Set for as long as `engine.prepare()` is actually running, even
     * after `stop()`/`restart()` abandons that run: `prepare()` has no way
     * to cancel a model download or load already under way, so it keeps
     * using memory until it finishes on its own. A new `start()` waits for
     * it before beginning its own (two multi-hundred-megabyte models
     * loading at once is exactly the kind of memory pressure iOS kills
     * apps over) and then goes ahead, so a restart still restarts.
     *
     * While it waits the screen says the model is loading (a start that
     * just sat there looked like a tap that did nothing, for as long as a
     * stuck download took), and a stop in the meantime is kept: the
     * waiting start gives up instead of starting captions she stopped.
     */
    private var isPreparingEngine = false

    private class Preparing(val variant: String, val engine: TranscriptionEngine)

    /** The model the phone is preparing, and its engine, while it does. */
    private var preparing: Preparing? = null
    private val preparationWaiters = ArrayList<CompletableDeferred<Unit>>()

    /**
     * The newest start waiting on an abandoned load. Two model switches in
     * a row both waited, and the older one, a model she had already
     * switched away from, went ahead while her last choice was dropped.
     */
    private var newestWaitingStart: UUID? = null

    /**
     * What a start waiting on an abandoned preparation shows: "loading"
     * at first, then that preparation's own progress (see `start`).
     */
    private var waitingShown: EnginePreparationProgress? = null
    private var stopCount = 0

    /**
     * Counts [restart] calls and what else replaces one (the model taking
     * over, settings changed while paused): a restart still asking what
     * covers for the model gives way to the newer one.
     */
    private var restartCount = 0
    private var waitingForModelPause: UUID? = null

    /** Counts [pause] calls: one asked while a restart was still asking what covers for the model wins, also over a voice sample after it. */
    private var pauseCount = 0
    private var recovery: AutoRecoveryPolicy = recovery.copy()

    /** Notices capture that died while the screen still says "listening". */
    private var audioWatchdog: AudioStallWatchdog = audioWatchdog.copy()
    private var retryTask: Job? = null
    private var retryToken: UUID? = null
    private var listeningSince: Double? = null

    /**
     * A phone call (or another app) holds the audio session. Retrying
     * then would only use up attempts; recovery waits for it to end.
     */
    private var systemInterrupted = false
    private var soundsOnlyAskedDuringCall = false
    private var soundsOnlyAskedBack = false

    /** Sounds alone were asked for during a call and start when it ends: not chosen yet, and not given up either. */
    val soundsOnlyWaitsForCall: Boolean get() = soundsOnlyAskedDuringCall

    /**
     * A retry that came due while a voice sample was recording, with the
     * settings it was asked with; it runs when the recording ends.
     */
    private class HeldRetry(val settings: AppSettings?)

    private var retryAfterRecording: HeldRetry? = null

    /** Read the live choice when the microphone comes back, including a move away from cloud captions. */
    var settingsAfterVoiceSample: (() -> AppSettings)? = null

    val startsAfterVoiceSample: Boolean get() = retryAfterRecording != null || restartAfterRecording != null

    private fun holdStartForVoiceSample(settings: AppSettings?): Boolean {
        if (!isRecordingVoice) return false
        if (phase == PipelinePhase.Idle || phase == PipelinePhase.Paused || phase is PipelinePhase.Failed) {
            retryAfterRecording = HeldRetry(settings?.copy())
        }
        return true
    }

    /**
     * A recording is being turned into text with its own copy of a speech
     * model. Captions that come back by themselves meanwhile (Wi-Fi for a
     * waiting download, the home computer or a microphone returning) would
     * load a second model beside it: that retry waits for the recording to
     * be done, as one waits for a voice sample.
     */
    var isTranscribingRecording = false
        private set
    private var retryAfterTranscription: HeldRetry? = null
    private var startAfterTranscription: AppSettings? = null
    private var restartAfterRecording: AppSettings? = null

    private class CellularApproval(settings: AppSettings?) {
        private val file = settings?.phoneModel?.file

        fun matches(settings: AppSettings): Boolean =
            settings.engine == TranscriptionEngineKind.WhisperKit && settings.phoneModel.file == file
    }

    private var cellularApproval: CellularApproval? = null
    val cellularDownloadApproved: Boolean get() = cellularApproval != null

    private fun allowsCellularDownload(settings: AppSettings): Boolean =
        settings.allowCellularModelDownload || cellularApproval?.matches(settings) == true

    private var lastNetwork: NetworkConditions? = null
    private var networkRetryTask: Job? = null
    private var microphoneRetryTask: Job? = null

    /**
     * The run whose microphone opened before its model finished loading
     * (a takeover), so a microphone the phone gives up on meanwhile ends
     * it then instead of showing "Listening" on nothing after the load.
     */
    private var earlyCaptureRun: UUID? = null
    private var hiddenUntil = emptyMap<UUID, Long>()
    private var bufferedThrough: Long? = null
    private var discardedThrough = 0L
    private var lastMicrophoneChangeRetryAt: Double? = null

    init {
        lastNetwork = network?.current
        network?.onChange = { conditions -> networkConditionsChanged(conditions) }
    }

    // region Lifecycle

    /**
     * Asks for the microphone up front (the onboarding walkthrough does
     * this on its own page, with an explanation, instead of the system
     * prompt ambushing the user on top of a black screen).
     */
    suspend fun requestMicrophonePermission(): AudioPermission = audio.requestPermission()

    suspend fun start(settings: AppSettings) = startSession(settings, changingModel = false)

    private suspend fun startSession(settings: AppSettings, changingModel: Boolean) {
        if (audio.needsCaptionSource) return
        cancelPausedReply()
        val restartedByCover = coverRestartPending
        coverRestartPending = false
        if (!restartedByCover && (phase.isListening || phase.isTransitioning)) return
        if (holdStartForVoiceSample(settings)) return
        soundsOnlyAskedDuringCall = false
        if (isTranscribingRecording) {
            startAfterTranscription = settings.copy()
            return
        }
        startAfterTranscription = null
        // Only a second model loading on the phone is worth waiting for: the
        // home computer, the cloud and Apple's recognizer load nothing here,
        // and waiting kept captions on "loading model" after the home
        // computer's address was entered during a load, until the app was
        // closed.
        val startsStarterBesideModel = starterCover && nextStartCoversCloud && waitingModelJob != null
        if (isPreparingEngine && settings.engine == TranscriptionEngineKind.WhisperKit && !startsStarterBesideModel) {
            val stops = stopCount
            val mine = UUID.randomUUID()
            newestWaitingStart = mine
            val waiting = EnginePreparationProgress(EnginePreparationProgress.Stage.LoadingModel)
            waitingShown = waiting
            phase = PipelinePhase.PreparingEngine(waiting)
            val slowWait = scope.launch { sayWaitIsSlow(mine) }
            // A download of a model no longer chosen held this start up for
            // as long as it had left, minutes on a slow connection, before
            // the new choice even began. A download holds no model in
            // memory, so it is stopped; a model already loading is still
            // waited for.
            val inFlight = preparing
            if (inFlight != null && inFlight.variant != settings.whisperModelVariant) {
                val abandoned = inFlight.engine
                scope.launch { abandoned.cancelDownload() }
            }
            while (isPreparingEngine) {
                val waiter = CompletableDeferred<Unit>()
                preparationWaiters.add(waiter)
                waiter.await()
            }
            slowWait.cancel()
            val shown = waitingShown ?: waiting
            if (newestWaitingStart == mine) waitingShown = null
            if (stopCount != stops || newestWaitingStart != mine || phase != PipelinePhase.PreparingEngine(shown)) return
            phase = PipelinePhase.Idle
        }
        cancelScheduledRetry()
        stopListeningForSounds()
        soundsOnlyChosen = false
        soundsOnlyStoppedByItself = false
        cancelSoundsOnlyRetry()
        val run = UUID.randomUUID()
        runID = run
        sessionAudioStart = recentAudio.totalAppended
        if (settings.engine == TranscriptionEngineKind.Cloud) {
            cloudNetworkLost = false
            cloudNetworkReturned = false
        }
        lastFinalHeard = null
        cutOffHeard = null
        utteranceFirstHeard.clear()
        val selectedReplay = pendingReplay
        // Voice windows use zero for the first live sample. A cut-off line
        // can replace the prefix, in which case its timing is unknown.
        replayVoiceStart = pendingReplayFrom?.takeIf { it.dedupe == pendingReplayDedupe }
            ?.timedEnd?.minus(sessionAudioStart)
        replayVoiceLine = null
        unheardReplayFrom = pendingReplayFrom
        pendingReplayFrom = null
        replayDedupe = pendingReplayDedupe
        replayUtterance = null
        replayGraceCrossedMidUtterance = false
        replayedLines = if (selectedReplay.isEmpty()) emptySet() else pendingReplayedLines
        pendingReplay = FloatArray(0)
        pendingReplayDedupe = emptyList()
        pendingReplayedLines = emptySet()
        homeSilentUntil.clear()
        // A temporary recognizer keeps the original choice of model.
        if (!nextStartCoversCloud && cellularApproval?.matches(settings) == false) cellularApproval = null
        val starting = settings.copy()
        settingsInUse = starting
        applySpeakerProfiles(savedProfiles ?: starting.speakerProfiles)
        isCoveringForCloud = nextStartCoversCloud
        nextStartCoversCloud = false
        if (!isCoveringForCloud) {
            starterCover = false
            coverReason = null
            coverDetail = null
            coveredSettings = null
            homeComputerTriedAfterPhoneModel = false
            homeServerRecheck?.cancel()
            homeServerRecheck = null
            cloudRecheck?.cancel()
            cloudRecheck = null
            endWaitingModel()
        }
        storageNeededMegabytes = null
        // The stored threshold is the person's own choice once they've
        // touched it, but at the untouched app default it's specifically
        // calibrated for CAM++; a silent fallback to a different embedder
        // (see SpeakerEmbedding.recommendedSimilarityThreshold) needs its
        // own default instead of inheriting one tuned for a completely
        // different score scale.
        clusterer.similarityThreshold =
            if (settings.speakerSimilarityThreshold == AppSettings.default.speakerSimilarityThreshold) {
                embedder.recommendedSimilarityThreshold
            } else {
                settings.speakerSimilarityThreshold
            }
        keywordMatcher = KeywordAlertMatcher(settings.keywordAlerts, settings.languageCode)
        soundPolicy.preferences = settings.soundAlerts

        phase = PipelinePhase.RequestingMicrophonePermission
        val permission = audio.requestPermission()
        if (runID != run) return
        if (permission != AudioPermission.Granted) {
            fail(PipelineFailure.Kind.MicrophonePermissionDenied, "AVAudioApplication record permission denied")
            return
        }

        // Before the session, not after: a session refused at launch (a
        // hearing aid still connecting) left nothing to hear the aid
        // arrive, and captions stayed stopped until someone tapped Retry.
        audio.onInputsChanged = { inputsChanged() }
        if (failingPick != null && failingPick != settings.preferredInputUID) endFallback()
        try {
            audio.prepareSession(fallback?.inUse?.uid ?: settings.preferredInputUID)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            if (runID != run) return
            fail(PipelineFailure.Kind.AudioSessionFailed, describe(error))
            return
        }
        if (runID != run) return
        audio.onCaptureLost = { captureLost(run) }
        syncInputs()
        if (availableInputs.isEmpty()) {
            fail(PipelineFailure.Kind.NoAudioInputs, "AVAudioSession reported no available inputs")
            return
        }

        val engine = cachedEngine(settings)
        activeEngineKind = engine.kind
        phase = PipelinePhase.PreparingEngine(EnginePreparationProgress(EnginePreparationProgress.Stage.CheckingSupport))
        // A download that failed earlier and is starting again is timed afresh.
        downloadEstimator.reset()
        downloadQuiet?.cancel()
        downloadSecondsRemaining = null
        var allowCellular = allowsCellularDownload(settings)
        val megabytes = engine.pendingDownloadMegabytes()
        if (megabytes != null) {
            if (runID != run) return
            // Right after launch the system may not have said yet whether
            // this is Wi-Fi; hundreds of megabytes are worth a short wait
            // for the answer rather than starting on a phone plan.
            if (network != null && network.current == null && !allowCellular) {
                val deadline = timeSource.markNow() + networkFirstReportWaitSeconds.seconds
                while (network.current == null && deadline.hasNotPassedNow()) {
                    delay(50.milliseconds)
                }
                if (runID != run) return
            }
            if (refuseDownload(megabytes, allowCellular)) return
            // The room it needs, not only the download: a model compiled on
            // the phone needs about twice its download for a while, and
            // checking the download alone let one start that couldn't finish.
            val neededMegabytes = engine.pendingInstallMegabytes() ?: megabytes
            if (runID != run) return
            val missing = storageShortfall(neededMegabytes)
            if (runID != run) return
            if (missing != null) {
                storageNeededMegabytes = neededMegabytes
                fail(
                    PipelineFailure.Kind.EngineUnavailable,
                    "$megabytes MB to download, $missing MB more free space needed",
                    EngineUnavailability(EngineUnavailability.Kind.NotEnoughStorage, "checked before download", megabytes, missing),
                )
                return
            }
            // The switch may have been turned off during the file and free-space
            // checks above, which a start covering the chosen model (Base)
            // doesn't refresh its settings for: asked again, as it is now.
            allowCellular = allowsCellularDownload(settingsInUse ?: settings)
            if (refuseDownload(megabytes, allowCellular)) return
            if (builtInCoversFirstDownload && !isCoveringForCloud && settings.engine == TranscriptionEngineKind.WhisperKit &&
                coverDownloadWithBuiltIn(settings, run)
            ) {
                return
            }
            // The built-in recognition didn't take the first captions: the
            // download goes on as without a cover, on the permission and
            // connection as they are after the wait, not as they were.
            if (builtInCoversFirstDownload && settings.engine == TranscriptionEngineKind.WhisperKit && !isCoveringForCloud) {
                allowCellular = allowsCellularDownload(settingsInUse ?: settings)
                if (refuseDownload(megabytes, allowCellular)) return
            }
            if (starterCoversFirstDownload && !starterGivenUp && !isCoveringForCloud && settings.engine == TranscriptionEngineKind.WhisperKit) {
                if (coverDownloadWithStarter(settings, megabytes, neededMegabytes, run)) return
                allowCellular = allowsCellularDownload(settingsInUse ?: settings)
                if (refuseDownload(megabytes, allowCellular)) return
            }
        }
        // A new phone model or a fallback can take seconds to load. The
        // microphone listens from now, and what is said meanwhile waits in
        // its stream for the model instead of being lost.
        if (runID != run) return
        val listenDuringLoad = isCoveringForCloud ||
            (changingModel && settings.engine == TranscriptionEngineKind.WhisperKit && megabytes == null)
        val earlySource = if (listenDuringLoad) startTaggedCaptureOrNull() else null
        earlyCaptureRun = if (earlySource == null) null else run
        // A backup already tracks reader matches in its replay. Only a new
        // phone model has this separate, unclassified microphone buffer.
        bufferedThrough = if (changingModel && selectedReplay.isEmpty() && earlySource != null) 0L else null
        // The real microphone only starts recording when its flow is first
        // collected: collected from here, what is said while the model
        // loads waits in the fan-out's buffers instead of being lost.
        val earlyFan = if (earlySource == null) null else audioFanOut(earlySource, run)
        fanOut = earlyFan
        if (runID != run) return abandon(earlyFan)
        val loadsModelOnPhone = settings.engine == TranscriptionEngineKind.WhisperKit && !startsStarterBesideModel
        if (loadsModelOnPhone) {
            isPreparingEngine = true
            preparing = Preparing(settings.whisperModelVariant, engine)
        }
        val slowLoad = if (loadsModelOnPhone) scope.launch { sayLoadIsSlow(run) } else null
        val availability = try {
            // Checked above only as the download starts: without this, a
            // download that began on Wi-Fi went on over the phone plan when
            // Wi-Fi dropped between two of the model's files.
            engine.setCellularDownloadAllowed(allowCellular)
            engine.prepareForCaptions(settings.languageCode) { progress ->
                scope.launch {
                    // Abandoned, with a later start waiting for it to finish.
                    if (runID != run && showToWaitingStart(progress)) return@launch
                    val current = phase
                    if (runID != run || current !is PipelinePhase.PreparingEngine) return@launch
                    val time = now()
                    if (!progress.isNews(current.progress, progressShownAt, time)) return@launch
                    progressShownAt = time
                    phase = PipelinePhase.PreparingEngine(progress)
                    trackDownload(progress, time)
                }
            }
        } catch (error: Throwable) {
            // An abandoned load can fail after a different engine has started.
            if (runID == run || error is CancellationException) throw error
            noteUnrelatedError(error)
            return abandon(earlyFan)
        } finally {
            slowLoad?.cancel()
            if (loadsModelOnPhone) finishPreparing(engine)
        }
        if (runID != run) return abandon(earlyFan)
        if (availability is EngineAvailability.Unavailable) {
            var why = availability.why
            // Refused because the only connection left is cellular: the
            // same wait for Wi-Fi as before a download, with its "download
            // now anyway", rather than a failed download. Only while there
            // is still something to download (a failure with the model all
            // there, say fetching its tokenizer, keeps its retry timer), and
            // decided after asking, from the connection and the cellular
            // switch as they are now: Wi-Fi back by then, or cellular
            // downloads switched on meanwhile, is no reason to wait.
            if (why.kind == EngineUnavailability.Kind.ModelDownloadFailed) {
                val pending = engine.pendingDownloadMegabytes()
                if (runID != run) return abandon(earlyFan)
                val allowCellularNow = allowsCellularDownload(settingsInUse ?: settings)
                if (pending != null &&
                    ModelDownloadGate.decide(network?.current, allowCellularNow) == ModelDownloadGate.Decision.WaitForWiFi
                ) {
                    why = EngineUnavailability(
                        EngineUnavailability.Kind.WaitingForWiFi,
                        "cellular or Low Data Mode after: ${why.detail}",
                        pending,
                        connectionLost = why.connectionLost,
                    )
                }
            }
            fail(PipelineFailure.Kind.EngineUnavailable, why.detail, why)
            return
        }
        if (cellularApproval?.matches(settings) == true) cellularApproval = null
        val sentVocabulary = settingsInUse?.vocabulary ?: settings.vocabulary
        engine.setVocabulary(primedVocabulary(sentVocabulary))
        if (runID != run) return abandon(earlyFan)
        engine.setPhoneModelCheck { phoneModelCanCover() }
        currentEngine = engine
        val newestVocabulary = settingsInUse?.vocabulary
        if (newestVocabulary != null && newestVocabulary != sentVocabulary) {
            engine.setVocabulary(primedVocabulary(newestVocabulary))
            if (runID != run) return abandon(earlyFan)
        }

        phase = PipelinePhase.StartingAudio
        val fan: FlowAudioFanOut
        if (earlyFan != null) {
            fan = earlyFan
        } else {
            try {
                fan = audioFanOut(audio.startTaggedCapture(), run)
            } catch (error: Exception) {
                fail(PipelineFailure.Kind.AudioSessionFailed, describe(error))
                return
            }
        }
        // The pump can run inline in the fan-out's constructor and fail the
        // run before it returns; the dead fan-out must not start listening.
        if (runID != run) return abandon(fan)
        fanOut = fan
        earlyCaptureRun = run
        var crossing: ReplayCrossing? = null
        if (unheardReplayFrom != null && selectedReplay.isNotEmpty() && engine.reportsDecodeProgress) {
            val counter = ReplayCrossing()
            crossing = counter
            val grace = (REPLAY_WORDS_GRACE_SECONDS * SAMPLE_RATE).toLong()
            val replayCount = selectedReplay.size
            counter.setGraceEnd(replayCount + grace)
            engine.setDecodeProgress { position, tokens ->
                if (counter.decodedLive(position - replayCount, grace, tokens)) {
                    scope.launch { if (counter.crossingDue()) endReplayOverlap(run) }
                }
            }
        } else {
            engine.setDecodeProgress(null)
        }
        // The engine call above can suspend; a stop meanwhile must not start a stale stream.
        if (runID != run) return abandon(fan)
        val awaitsConnection = cloudWaitRestarted && engine.reportsConnection
        if (awaitsConnection) {
            connectionPendingRun = run
            engine.setConnectionReport { scope.launch { confirmConnection(run) } }
        } else {
            connectionPendingRun = null
            engine.setConnectionReport(null)
        }
        if (runID != run) return abandon(fan)
        // Clear can invalidate the selected replay during either call above.
        earlyCaptureRun = null
        // Listening can start before the model returns its first buffered words.
        if (bufferedThrough != null) {
            bufferedThrough = if (engine.reportsSpeechPositions && visibility.enabled) fan.engineSamples else null
        }
        val replay = if (unheardReplayFrom == null) FloatArray(0) else selectedReplay
        // Hiding can be switched off during preparation. The decoder
        // already knows the replay length, so keep the guest's offsets.
        visibility.hiddenReplay.mute(replay, sessionAudioStart)
        unheardReplayFrom = null
        sessionAudioStart = maxOf(sessionAudioStart, replayFloor)
        val engineAudio = if (replay.isEmpty()) {
            crossing = null
            fan.outputs[0]
        } else {
            replaying(replay, fan.outputs[0], run, if (crossing == null) ReplayCrossing() else null)
        }
        replayedSamples = replay.size.toLong()
        untimedReplayOpen = replayedSamples > 0
        replayOwedUntil = pendingReplayOwed.takeIf { replay.isNotEmpty() && engine.reportsSpeechPositions }
        heardVoices.clear()
        resetVisibility()
        visibility.startRun(sessionAudioStart, replayedSamples, now)
        lineSpans.clear()
        awaitedVoices = null
        finalsHandled = 0
        (engine as? HomeServerEngine)?.includeSpeechBounds = visibility.enabled || historyResumedAt > 0
        val tokens = historyRequests(engine, settings.languageCode, engineAudio)
        val embedderAudio = fan.taggedOutputs[1]
        val soundObservations = soundDetector?.readings(whileSoundAlertsAreOn(fan.outputs[2]), soundAvailabilityReporter())

        if (!awaitsConnection) publishListening()

        embeddingTask = scope.launch {
            consumeEmbeddings(embedderAudio, run)
        }

        if (soundObservations != null) {
            statsData.soundDetectionRunning = true
            soundTask = scope.launch {
                soundObservations.takeWhile { runID == run }.collect { handleSoundReading(it) }
                // The classifier's flow can end on its own (the request
                // failed); captions carry on, but diagnostics should say
                // sound alerts are off rather than let them look armed.
                if (runID != run || !isActive) return@launch
                statsData.soundDetectionRunning = false
            }
        }

        streamTask = scope.launch {
            var knownFailure: EngineUnavailability? = null
            var stopReason: String? = null
            try {
                tokens.takeWhile { runID == run || pausedRun == run }.collect { token ->
                    confirmConnection(run)
                    if (crossing?.beginsAfterGrace(token.speechStartSample) == true) endReplayOverlap(run)
                    handleToken(token)
                    if (token.isFinal) finalsHandled += 1
                    if (crossing?.tokenHandled() == true) endReplayOverlap(run)
                }
            } catch (error: CancellationException) {
                throw error
            } catch (error: CloudSpeechError) {
                knownFailure = error.unavailability
                stopReason = describe(error)
            } catch (error: EngineUnavailability) {
                knownFailure = error
                stopReason = error.detail
            } catch (error: Exception) {
                stopReason = describe(error)
            }
            if (pausedRun == run) {
                finishPause(missing = stopReason != null)
                return@launch
            }
            // Reaching here while still "listening" means the engine gave up
            // on its own (recognizer error, model crash) while audio is
            // still flowing. That's a failure the user should see and be
            // able to retry, not a silent stop.
            if (runID != run || !(phase.isListening || connectionPendingRun == run)) return@launch
            // A mid-stream failure the engine already named (a rejected
            // key, no credit, the home server gone) -- reporting it
            // generically would show the wrong message, let
            // AutoRecoveryPolicy auto-retry a problem only a person can fix,
            // and keep CloudCover from handing over to the phone.
            if (knownFailure != null) {
                fail(PipelineFailure.Kind.EngineUnavailable, stopReason ?: "engine stream ended", knownFailure)
            } else {
                fail(PipelineFailure.Kind.TranscriptionStopped, stopReason ?: "engine stream ended")
            }
        }

        staleCommitTask = scope.launch {
            var carriedSeconds = 0.0
            while (isActive) {
                if (runID != run) return@launch
                val idle = !stabilizer.hasOpenLine
                val planned = if (idle) IDLE_CHECK_SECONDS else AudioStallWatchdog.TICK_SECONDS
                staleCheckObserver?.invoke(planned)
                val started = now()
                staleWake.tryReceive()
                staleLoopIdle = idle
                val woken = if (idle) {
                    withTimeoutOrNull(planned.seconds) { staleWake.receive() } != null
                } else {
                    delay(planned.seconds)
                    false
                }
                staleLoopIdle = false
                if (runID != run) return@launch
                val elapsed = if (woken) minOf(planned, now() - started) else planned
                commitStaleSegments()
                val total = carriedSeconds + elapsed
                val ticks = audioWatchdog.ticksForElapsed(total)
                carriedSeconds = maxOf(0.0, total - ticks * AudioStallWatchdog.TICK_SECONDS)
                checkAudioIsArriving(ticks)
            }
        }
    }

    fun stop() {
        cellularApproval = null
        stopCount += 1
        forgetCloudWaitRestart()
        soundsOnlyAskedDuringCall = false
        starterGivenUp = false
        starterCutOff = false
        connectionBackDuringStarter = false
        if (starterCover && waitingModelJob == null) preparing?.engine?.let { starting -> scope.launch { starting.cancelDownload() } }
        starterCover = false
        endWaitingModel()
        recentAudio.clear()
        historyResumedAt = 0L
        untimedReplayOpen = false
        discardReplay()
        homeServerRecheck?.cancel()
        homeServerRecheck = null
        cloudRecheck?.cancel()
        cloudRecheck = null
        cancelScheduledRetry()
        // Stopped by hand: nothing held for a voice sample's end may start
        // captions again.
        retryAfterRecording = null
        restartAfterRecording = null
        retryAfterTranscription = null
        startAfterTranscription = null
        recovery.reset()
        outageWaited = 0.0
        listeningSince = null
        soundsOnlyStoppedByItself = false
        meanwhileRestartAttempts = 0
        meanwhileRunningSince = null
        endFallback()
        dismissMicrophoneDrop()
        saveFitMeasurements()
        tearDownSession()
        phase = PipelinePhase.Idle
        releaseVoiceModel()
    }

    /** Nothing to stop: captions are off and no sounds are listened for alone. */
    val isOff: Boolean get() = phase == PipelinePhase.Idle && !soundsOnlyChosen && !startsAfterVoiceSample

    /**
     * For a pipeline that is being thrown away: [stop] keeps the engine
     * for a quick start again, and on Android nothing but
     * [dropEngines] frees the model it holds, so a closed pipeline's
     * model stayed loaded beside the next one's.
     */
    fun close() {
        stop()
        dropEngines()
    }

    /** Running, starting, or a failure whose retry is lined up: any of these may load a speech model again on its own. */
    val mayLoadModels: Boolean get() = phase.isListening || phase.isTransitioning || isRecoveringByItself

    /**
     * How many kept engines hold a loaded on-phone model right now; zero
     * once [releaseModels] ran. A home-computer or cloud engine, kept to
     * check whether it answers again, holds none, and neither does a phone
     * engine that hasn't loaded its model yet.
     */
    val loadedModelCount: Int get() = engineCache.values.count { it.holdsModel }

    /**
     * How many engines are loading an on-phone model right now, the kept
     * ones and the one getting ready behind the built-in recognition, which
     * joins the kept ones only when done. One stopped meanwhile still holds
     * its model when done.
     */
    val loadingModelCount: Int get() {
        val waiting = waitingModelEngine?.takeIf { engine -> engineCache.values.none { it === engine } }
        return engineCache.values.count { it.isLoadingModel } + (if (waiting != null && (waitingModelGettingReady || waiting.isLoadingModel)) 1 else 0)
    }

    /** Gives the loaded speech model back while captions are not running, so a recording can be transcribed with its own copy. */
    fun releaseModels() {
        cancelPausedReply()
        if (!phase.isListening && !phase.isTransitioning) {
            dropEngines()
            releaseVoiceModel()
        }
    }

    /** Gives the loaded speech model back for a recording, and holds automatic retries until [endRecordingTranscription]. */
    fun beginRecordingTranscription() {
        isTranscribingRecording = true
        releaseModels()
    }

    /** The recording is done or was cancelled: a held start or retry can use the model now. */
    fun endRecordingTranscription() {
        isTranscribingRecording = false
        getWaitingModelReadyIfAllowed()
        val held = retryAfterTranscription
        retryAfterTranscription = null
        if (held != null) {
            startAfterTranscription = null
            scope.launch { retry(held.settings) }
            return
        }
        val requested = startAfterTranscription ?: return
        scope.launch {
            if (startAfterTranscription !== requested) return@launch
            startAfterTranscription = null
            if (!phase.isListening && !phase.isTransitioning) start(requested)
        }
    }

    // A cancelled or failed load must also release starts and recordings waiting for it.
    private fun finishPreparing(engine: TranscriptionEngine) {
        if (preparing?.engine !== engine) return
        isPreparingEngine = false
        preparing = null
        val waiters = preparationWaiters.toList()
        preparationWaiters.clear()
        waiters.forEach { it.complete(Unit) }
    }

    /**
     * Captions stopped while their model was still loading go on loading it
     * to the end. A recording waits that out before loading its own, so the
     * two are never in memory at once; a download holds no model, so it is
     * stopped rather than waited for.
     */
    suspend fun waitOutAbandonedLoad() {
        preparing?.engine?.cancelDownload()
        while (isPreparingEngine) {
            val waiter = CompletableDeferred<Unit>()
            preparationWaiters.add(waiter)
            waiter.await()
        }
    }

    /**
     * The system is short of memory and ends the biggest apps first; a loaded
     * speech model makes this one of the biggest. The warning goes in the
     * diagnostics timeline, since an app the system ended leaves no other trace.
     * With captions not actually running -- idle, paused waiting to be
     * resumed, or failed with no retry coming -- the engine kept loaded
     * for a quick start or resume is let go too: the next one spends a
     * few seconds loading the model again, where the system ending the app
     * instead would lose the conversation already on screen. Only while
     * captions are running does it stay, and while [pausedForSpeech]: the
     * phone saying a reply holds them for a phrase, and loading the model
     * again then would miss the first words of the answer.
     */
    fun handleMemoryWarning(footprintBytes: Long? = null, pausedForSpeech: Boolean = false, severity: MemorySeverity = MemorySeverity.Low) {
        cancelPausedReply()
        logEvent(PipelineEvent.Kind.MemoryWarning(footprintBytes?.let { (it / StorageSpaceGate.BYTES_PER_MEGABYTE).toInt() }))
        val current = phase
        val notRunning = when {
            current == PipelinePhase.Idle -> true
            current == PipelinePhase.Paused && !pausedForSpeech -> true
            current is PipelinePhase.Failed && scheduledRetry == null -> true
            else -> false
        }
        MemoryTrimPlan.actions(severity, captionsRunning = !notRunning).forEach {
            when (it) {
                MemoryTrimAction.DropEngines -> dropEngines()
                MemoryTrimAction.ReleaseVoiceModel -> releaseVoiceModel()
                MemoryTrimAction.ReleaseWaitingModel -> releaseReadyWaitingModel()
            }
        }
    }

    /**
     * The speaker voice model (about 40 MB once TensorFlow Lite has made
     * it ready) is let go once captions are not running: it was loaded on
     * the first voice heard and kept for as long as the app ran, after
     * captions stopped too. The next voice heard loads it again, off the
     * main thread. Let go on the embedder's own thread, which waits out
     * a voice print being made rather than holding the main thread.
     */
    fun releaseVoiceModel() {
        val embedder = this.embedder
        scope.launch {
            if (phase.isListening || phase.isTransitioning) return@launch
            withContext(embedderContext) { embedder.releaseModel() }
        }
    }

    /**
     * The notification's Stop: running captions pause so they can be
     * resumed, but a start still loading, or a failure waiting to retry by
     * itself, is cancelled outright. Paused alone left that start going and
     * the retry timer running after the notification was gone.
     */
    fun stopFromNotification() {
        startAfterTranscription = null
        soundsOnlyAskedDuringCall = false
        when (phase) {
            PipelinePhase.Idle, PipelinePhase.Paused -> if (soundsOnlyChosen || isRecordingVoice) stop()
            PipelinePhase.Listening -> pause()
            else -> stop()
        }
    }

    fun pause() {
        startAfterTranscription = null
        if (!phase.isListening) return
        pauseCount += 1
        listeningSince = null
        if ((fanOut?.engineSamples ?: 0L) > 0 && streamTask != null) {
            // Only the token reader may outlive capture.
            val run = runID
            pausedRun = run
            stopCapture()
            if (visibility.pending) settleOpenLines()
            pauseDeadline = scope.launch {
                delay(4000)
                if (pausedRun == run) finishPause(missing = true)
            }
        } else {
            tearDownSession()
        }
        phase = PipelinePhase.Paused
        saveFitMeasurements()
    }

    fun cancelPausedReply() {
        if (pausedRun != null) finishRecognition()
    }

    private fun finishPause(missing: Boolean) {
        if (missing && !stabilizer.hasOpenLine) {
            handleToken(TranscriptToken(UUID.randomUUID(), CaptionStabilizer.CUT_OFF_MARK, true, now()))
        }
        finishRecognition()
        onPauseFinished?.invoke()
    }

    /** The engines stay loaded through a stop or a pause, so the timing of the counted passes is handed over now. */
    private fun saveFitMeasurements() {
        engineCache.values.toList().forEach { it.saveFitMeasurement() }
    }

    /**
     * [settings] defaults to the snapshot from the last `start(settings)`,
     * but a caller that tracks its own live settings (the app's view
     * model) should pass its current value: any engine, model, keyword
     * alert, sound preference, or speaker threshold change made while
     * paused would otherwise vanish on resume, silently restarting with
     * whatever was in effect before the pause.
     */
    suspend fun resume(settings: AppSettings? = null) {
        if (audio.needsCaptionSource) return
        cancelPausedReply()
        if (phase != PipelinePhase.Paused || holdStartForVoiceSample(settings)) return
        soundsOnlyAskedDuringCall = false
        // A pause is not a new start: the phone's model that was covering
        // for the cloud or the home computer (the caller's settings still
        // say so) carries on, rather than trying it again with nothing
        // buffered and then reloading the model. The recheck brings it
        // back once it answers.
        val instead = insteadOfARefusingBuiltIn()
        if (phase != PipelinePhase.Paused || holdStartForVoiceSample(settings)) return
        val effective = instead ?: keepCovering((settings ?: settingsInUse)?.copy() ?: return)
        phase = PipelinePhase.Idle
        start(effective)
    }

    /**
     * Asked again before the built-in recognition starts anew (a resume,
     * a retry): one that refuses now (the recognizer stopped taking Ozen's
     * audio, or its language left the phone) gives way to the model it
     * stood in for, which waits for Wi-Fi as before or downloads if it
     * can, instead of a failure about an engine nobody chose. The settings
     * to start with in its place, or null to carry on as before.
     */
    private suspend fun insteadOfARefusingBuiltIn(): AppSettings? {
        if (!isCoveringForCloud || coverReason != EngineUnavailability.Kind.WaitingForWiFi || waitingModelReady || starterCover) return null
        val chosen = coveredSettings?.copy() ?: return null
        val builtIn = BuiltInWhileWaiting.captionSettings(chosen)
        val why = probeEngine(builtIn).checkAvailability(builtIn.languageCode).unavailability ?: return null
        logEvent(PipelineEvent.Kind.Note("the built-in recognition can't caption any more (${why.kind.rawValue}), back to the model it stood in for"))
        return chosen
    }

    /**
     * Starting again while the phone's model covers (a resume, or a retry
     * after the covering model itself failed) goes on covering: the
     * recheck keeps trying what was chosen. Started from the phone's own
     * settings, as a retry or a plain resume is, the cover was dropped
     * and the home computer or the cloud was never tried again.
     *
     * The phone's built-in recognition standing in for a model that waits
     * for Wi-Fi goes on likewise, from her settings or its own, until that
     * model is ready; then the start is the model itself.
     */
    private fun keepCovering(settings: AppSettings): AppSettings {
        if (!isCoveringForCloud) return settings
        if (coverReason == EngineUnavailability.Kind.WaitingForWiFi) {
            val starter = starterCover
            val chosen = if (starter || settings.engine == TranscriptionEngineKind.AppleSpeech) coveredSettings?.copy() ?: settings else settings
            val resumed = if (starter) StarterModel.resumeSettings(chosen, waitingModelReady) else BuiltInWhileWaiting.resumeSettings(chosen, waitingModelReady)
            nextStartCoversCloud = resumed.keepsBuiltIn
            return resumed.settings
        }
        if (settings.engine == TranscriptionEngineKind.Cloud || settings.engine == TranscriptionEngineKind.HomeServer) {
            val homeCoversCloud = coveredSettings?.engine == TranscriptionEngineKind.Cloud &&
                settingsInUse?.engine == TranscriptionEngineKind.HomeServer
            settings.engine = if (homeCoversCloud) TranscriptionEngineKind.HomeServer else TranscriptionEngineKind.WhisperKit
        }
        nextStartCoversCloud = true
        return settings
    }

    /**
     * Her settings changed while captions were paused (the home computer's
     * address or code, the engine, a model). The phone's model covering
     * for the computer or the cloud is let go, so resuming tries what she
     * chose now: kept, the cover carried on and its recheck kept trying
     * the address from before the change, never switching over. A restart
     * held for a voice sample's end predates the change and is let go too:
     * kept, the recording's end started captions in the old language.
     */
    fun settingsChangedWhilePaused() {
        cancelPausedReply()
        if (phase != PipelinePhase.Paused) return
        cellularApproval = null
        restartCount += 1
        restartAfterRecording = null
        if (settingsAfterVoiceSample == null) retryAfterRecording = null
        if (!isCoveringForCloud) return
        isCoveringForCloud = false
        nextStartCoversCloud = false
        coverReason = null
        coverDetail = null
        coveredSettings = null
        endWaitingModel()
        homeServerRecheck?.cancel()
        homeServerRecheck = null
        cloudRecheck?.cancel()
        cloudRecheck = null
    }

    /**
     * Stops and starts again with new settings: the engine, model, or
     * language changed. The transcript is kept; a switch mid-conversation
     * shouldn't wipe what was already read.
     */
    suspend fun restart(settings: AppSettings, latest: (() -> AppSettings)? = null) {
        if (audio.needsCaptionSource) return
        restartCount += 1
        val mine = restartCount
        val current = if (isCoveringForCloud) coveredSettings else settingsInUse
        val sameLanguage = phase.isListening && current?.engine == TranscriptionEngineKind.WhisperKit &&
            settings.engine == current.engine && current.spokenLanguage == settings.spokenLanguage
        val changingModel = sameLanguage && current != null &&
            (current.whisperModelVariant != settings.whisperModelVariant || current.phoneModel.file != settings.phoneModel.file)
        val replacingWait = waitingForModelPause == runID
        waitingForModelPause = null
        // Reselecting the running model cancels the wait without cutting off its final line.
        // A queued download callback can also run after that choice has been undone.
        if ((replacingWait || (latest != null && !isCoveringForCloud)) && sameLanguage &&
            !changingModel && current.preferredInputUID == settings.preferredInputUID
        ) return
        if (changingModel) {
            val run = runID
            waitingForModelPause = run
            try {
                while (!canSwitchBack(switchBackAfterAnsweredChecks)) {
                    // Check between 100 ms microphone reads so silence awaiting intake cannot block every check.
                    delay(50.milliseconds)
                    if (runID != run || restartCount != mine || !phase.isListening) return
                }
            } finally {
                if (restartCount == mine) waitingForModelPause = null
            }
        }
        forgetCloudWaitRestart()
        // A voice sample holds the microphone: tearing the session down cut
        // it short, and `start` then refused to run, leaving captions idle
        // with nothing to bring them back. The restart waits for it.
        if (isRecordingVoice) {
            restartAfterRecording = settings.copy()
            return
        }
        cancelScheduledRetry()
        recovery.reset()
        val stops = stopCount
        val pauses = pauseCount
        val pausedBefore = phase == PipelinePhase.Paused
        // The request is what the cover covers for from now on: the model
        // getting ready while the cover is asked takes over in the new
        // language, and a switch changed meanwhile (sound alerts, mobile
        // data downloads) lands in it instead of being undone afterwards.
        val asks = coversSameModel(settings)
        var covers = false
        if (asks) {
            coveredSettings = settings.copy()
            covers = coverThroughRestart(settings)
        }
        // What happened while the cover was asked wins: a stop, a newer
        // restart (the model taking over and settings changed while paused
        // among them), a pause (the notification's Stop, also when a voice
        // sample follows it), or a voice sample that took the microphone,
        // which runs this restart once it ends.
        if (stopCount != stops || restartCount != mine) return
        val requested = when {
            asks -> coveredSettings?.copy() ?: settings
            changingModel -> latest?.invoke() ?: settings
            else -> settings
        }
        if (phase == PipelinePhase.Paused && pauseCount != pauses) return
        if (isRecordingVoice) {
            restartAfterRecording = requested.copy()
            return
        }
        if (phase == PipelinePhase.Paused && !pausedBefore) return
        tearDownSession()
        phase = PipelinePhase.Idle
        statsData.engineRestarts += 1
        val cover = if (covers && coversSameModel(requested)) {
            if (starterCover) StarterModel.settingsFor(requested) else BuiltInWhileWaiting.captionSettings(requested)
        } else {
            null
        }
        if (cover == null) {
            startSession(requested, changingModel)
            return
        }
        logEvent(PipelineEvent.Kind.Note("captions start again on what covers for the model while it gets ready"))
        coveredSettings = requested.copy()
        nextStartCoversCloud = true
        // The starter loading again counts as a model getting ready: a
        // retry of the chosen model meanwhile would load both at once.
        val startsStarter = starterCover
        if (startsStarter) starterStarting += 1
        try {
            start(cover)
        } finally {
            if (startsStarter) starterStarting -= 1
        }
        getWaitingModelReadyIfAllowed()
    }

    /**
     * A restart on the same model while it gets ready behind the built-in
     * recognition or the starter (the spoken language changed, say) goes
     * on with that cover in the new settings: waiting for the model's
     * preparation instead turned captions off until the download ended,
     * minutes on a slow connection. False where the cover can't caption
     * the new settings; the start then waits for the model, as before.
     */
    private suspend fun coverThroughRestart(settings: AppSettings): Boolean {
        if (starterCover) return StarterModel.settingsFor(settings) != null
        val builtIn = BuiltInWhileWaiting.captionSettings(settings)
        val answer = probeEngine(builtIn).checkAvailability(builtIn.languageCode)
        return answer.unavailability == null
    }

    private fun coversSameModel(settings: AppSettings): Boolean {
        val covered = coveredSettings ?: return false
        if (!isCoveringForCloud || coverReason != EngineUnavailability.Kind.WaitingForWiFi || waitingModelReady) return false
        return settings.engine == TranscriptionEngineKind.WhisperKit && engineCacheKey(covered) == engineCacheKey(settings)
    }

    /**
     * Starts again after a failure. Anything but a failure is left alone:
     * retrying in the middle of a start would begin a second model
     * download or load on the same engine while the first is still going.
     * See [resume]: defaults to the last-started snapshot, but a caller
     * with its own live settings should pass the current value so a change
     * made while failed isn't silently dropped on retry.
     */
    suspend fun retry(settings: AppSettings? = null) {
        if (audio.needsCaptionSource) return
        if (phase !is PipelinePhase.Failed) return
        val effective = (settings ?: settingsInUse)?.copy() ?: return
        val failedAs = phase
        val instead = insteadOfARefusingBuiltIn()
        if (phase != failedAs) return
        // A voice sample holds the microphone. Tearing the session down cut
        // it short, and `start` then refused to run, so captions stayed
        // stopped with no retry left to bring them back.
        if (isRecordingVoice) {
            retryAfterRecording = HeldRetry(settings?.copy())
            return
        }
        if (isTranscribingRecording) {
            retryAfterTranscription = HeldRetry(settings?.copy())
            return
        }
        cancelScheduledRetry()
        tearDownSession()
        // Straight from the failure to starting, never through .idle, which
        // means stopped on purpose (the "captions came back" announcement
        // forgets the failure there).
        start(instead ?: keepCovering(effective))
    }

    /**
     * The Retry button. A person asked, so automatic recovery starts over
     * too: the attempts were used up (that is why captions stopped), and
     * a glitch in the first minute after the tap found none left, so
     * captions stopped again until someone noticed.
     */
    suspend fun retryAfterTap(settings: AppSettings? = null) {
        if (phase !is PipelinePhase.Failed) return
        forgetCloudWaitRestart()
        recovery.reset()
        outageWaited = 0.0
        letCutOffStarterBack()
        retry(settings)
    }

    fun clearTranscript() {
        cancelPausedReply()
        keywordLine = null
        cutBeforeKeywordLine = null
        shownLines = ChunkedList.empty()
        discardReplay()
        if (earlyCaptureRun == runID) {
            if (hiddenUntil.isNotEmpty()) {
                hiddenUntil = emptyMap()
                applySpeakerProfiles(savedProfiles.orEmpty())
            }
            fanOut?.discardBeforeListening()
        }
        try {
            // The engine keeps sending the sentence being said, each time with
            // all of its words so far; to a fresh stabilizer it looked new, and
            // the words from before "Delete all captions from the screen" came
            // straight back. The words each such line has sent so far are
            // remembered so only what is said after the tap shows (see
            // `handleToken`); a second clear in the same sentence remembers
            // the whole sentence again, which already holds the first one's.
            val stillChanging = stabilizer.stillChangingIDs
            visibility.clearing(stillChanging)
            resetVisibility()
            if (visibility.enabled) visibility.startAt(recentAudio.totalAppended - sessionAudioStart)
            for (segment in stabilizer.segments) {
                if (segment.id !in stillChanging) continue
                val sent = comparableWords(incomingText[segment.id] ?: segment.text)
                val before = clearedUtterances[segment.id]
                if (before == null) {
                    clearedUtterances[segment.id] = sent
                    continue
                }
                // The engine's last version can be shorter than what the screen
                // shows (it took a word back, and that version, all cleared
                // words, was ignored): then the words cleared before and those
                // shown since are what this clear takes away.
                val shown = comparableWords(segment.text)
                clearedUtterances[segment.id] = if (sent.takeLast(shown.size) == shown) sent else before + shown
            }
            incomingText.keys.retainAll(stillChanging)
            stabilizer = CaptionStabilizer(silenceCommitThreshold = stabilizer.silenceCommitThreshold)
            startNewConversation()
            clusterer.linesCleared()
            keywordHits = emptyList()
            keywordHitSegmentIDs = emptySet()
            handFixes.clear()
            keywordDeduplicator.forgetAll()
        } finally {
            onCaptionsChanged?.invoke()
        }
    }

    // endregion

    // region Alerts

    /**
     * Replaces the keyword list without a restart; the deduplicator is
     * reset so a newly added word can fire on a sentence still pending.
     * Also re-primes the running engine, since a word added, removed or
     * toggled here changes which alert phrases belong in its hint list.
     */
    fun setKeywordAlerts(alerts: List<KeywordAlert>, reprime: Boolean = true) {
        keywordMatcher = KeywordAlertMatcher(alerts, keywordMatcher.captionLanguage)
        settingsInUse?.keywordAlerts = alerts
        // Switching back from a cover starts again from what was covered:
        // without this, a word added meanwhile stopped firing.
        coveredSettings?.keywordAlerts = alerts
        keywordDeduplicator.forgetAll()
        if (!reprime) return
        val userVocabulary = settingsInUse?.vocabulary ?: emptyList()
        scope.launch {
            val terms = primedVocabulary(userVocabulary)
            val engine = currentEngine
            if (engine == null || !(phase.isListening || phase == PipelinePhase.Paused)) return@launch
            engine.setVocabulary(terms)
        }
    }

    fun dismissSoundAlert(id: UUID) {
        soundAlerts = soundAlerts.filter { it.id != id }
        // Tapped away, an alarm no longer holds the banner: kept, a sound
        // heard after it never took the banner, and closing a covering
        // screen handed back nothing.
        if (bannerSoundAlert?.id == id) {
            val latest = if (screenSoundAlert?.id == id) null else screenSoundAlert
            bannerSoundAlert = latest
            bannerSoundAlertRaisedAt = if (latest == null) null else screenSoundAlertRaisedAt
        }
    }

    fun clearSoundAlerts() {
        soundAlerts = emptyList()
        screenSoundAlert = null
        screenSoundAlertRaisedAt = null
        bannerSoundAlert = null
        bannerSoundAlertRaisedAt = null
    }

    /**
     * [screenSoundAlert] while its banner time lasts, null after. The
     * caption screen only sees what changed while the app was away once
     * she comes back to it: an alert heard then was already a notification,
     * and buzzing, flashing or reading it out now would pass it off as new.
     */
    val currentScreenSoundAlert: SoundAlert?
        get() {
            val alert = screenSoundAlert ?: return null
            return if (bannerSecondsLeft(alert) > 0) alert else null
        }

    /** [bannerSoundAlert] while its banner time lasts, null after. */
    val currentBannerSoundAlert: SoundAlert?
        get() {
            val alert = bannerSoundAlert ?: return null
            return if (bannerSecondsLeft(alert) > 0) alert else null
        }

    /**
     * How long [alert]'s banner still has: the rest of its time when it is
     * the screen's alert, its whole time otherwise. A banner shown over a
     * sheet went with the sheet; shown again on the caption screen, a
     * siren's keeps the rest of its time to the next alert, and a banner
     * whose time is up isn't shown again.
     */
    fun bannerSecondsLeft(alert: SoundAlert): Double {
        val raisedAt = when (alert.id) {
            screenSoundAlert?.id -> screenSoundAlertRaisedAt
            bannerSoundAlert?.id -> bannerSoundAlertRaisedAt
            else -> null
        }
        val raised = raisedAt ?: return alert.bannerSeconds
        // A clock set back since would otherwise add the jump to the time left.
        return minOf(alert.bannerSeconds, maxOf(0.0, alert.bannerSeconds - (now() - raised)))
    }

    /**
     * Stops taking a buzz for a sound while the phone vibrates for an
     * alert, and for a moment after, since the classifier reports what it
     * heard a little late. A phone buzzing on a table is, to the
     * classifier, a phone ringing or an alarm clock: without this the
     * vibration raises an alert of its own, which vibrates again. Only
     * `SoundEventCatalog.vibrationLookalikes` are ignored; a siren, a smoke
     * alarm or the doorbell in the same moment still comes through.
     */
    fun ignoreSounds(whileVibrating: AlertVibration) {
        val start = now()
        val end = start + whileVibrating.totalSeconds + SOUND_REPORT_DELAY_SECONDS
        // A buzz still going on carries on; otherwise the window starts now.
        // Kept as a range: a clock set back an hour after a buzz otherwise
        // left phones ringing and knocks ignored until it caught up.
        if (start >= soundsIgnoredFrom && start < soundsIgnoredUntil) {
            soundsIgnoredUntil = maxOf(soundsIgnoredUntil, end)
        } else {
            soundsIgnoredFrom = start
            soundsIgnoredUntil = end
        }
    }

    private var readingSoundAlerts: List<SoundAlert> = emptyList()

    internal fun handleSoundReading(reading: List<SoundObservation>) {
        val alerts = reading.mapNotNullTo(ArrayList(), ::evaluateSound)
        // Only an independently confirmed siren can take a siren's place.
        // Leave a simultaneous smoke alarm or other sound in its own slot.
        val air = alerts.indexOfFirst { it.event.identifier == "civil_defense_siren" }
        if (air > 0) {
            val ordinary = alerts.indexOfFirst { SoundEventCatalog.alertKey(it.event) == "siren" }
            if (ordinary in 0 until air) java.util.Collections.swap(alerts, ordinary, air)
        }
        alerts.forEach(::presentSound)
    }

    private fun evaluateSound(observation: SoundObservation): SoundAlert? {
        // Judged by when the classifier produced the reading, not when it
        // got here, and dropped before the policy, so the phone's own buzz
        // doesn't start a cooldown that would hide a real ring right after.
        if (observation.timestamp >= soundsIgnoredFrom && observation.timestamp < soundsIgnoredUntil &&
            SoundEventCatalog.vibrationLookalikes.contains(observation.identifier)
        ) {
            return null
        }
        soundNearMisses.record(observation, soundPolicy.requiredConfidence(observation.identifier))
        soundPolicy.evaluate(observation)?.let { return it }
        val shown = bannerSoundAlert
        if (shown != null && shown.uncertainBang && observation.confidence >= 0.85 &&
            observation.timestamp - shown.timestamp in 0.0..1.5 &&
            observation.identifier == shown.event.identifier &&
            soundPolicy.preferences.isEnabled && !soundPolicy.preferences.isMuted(observation.identifier)
        ) {
            val event = SoundEventCatalog.event(observation.identifier) ?: return null
            val corrected = shown.copy(event = event, confidence = observation.confidence)
            bannerSoundAlert = corrected
            if (screenSoundAlert?.id == shown.id) screenSoundAlert = corrected
            soundAlerts = soundAlerts.map { if (it.id == shown.id) corrected else it }
            onSoundLabelChanged?.invoke(corrected)
        }
        return null
    }

    private fun presentSound(alert: SoundAlert) {
        soundAlerts = soundAlerts + alert
        // Announce only the preferred label for one sound. A different
        // sound still gets its own cue without displacing the banner.
        if (readingSoundAlerts.firstOrNull()?.timestamp != alert.timestamp) readingSoundAlerts = emptyList()
        val weakerInSameReading = readingSoundAlerts.any {
            it.event.importance >= alert.event.importance &&
                SoundEventCatalog.mayBeSameSound(it.event.identifier, alert.event.identifier)
        }
        if (!weakerInSameReading) {
            val outranked = readingSoundAlerts.any { it.event.importance >= alert.event.importance }
            readingSoundAlerts = readingSoundAlerts + alert
            if (!outranked) {
                if (alert.takesBanner(currentBannerSoundAlert)) {
                    bannerSoundAlert = alert
                    bannerSoundAlertRaisedAt = now()
                }
                screenSoundAlert = alert
                screenSoundAlertRaisedAt = now()
            }
            onSoundAlert?.invoke(alert)
        }
        if (soundAlerts.size > MAX_SOUND_ALERTS) {
            soundAlerts = soundAlerts.drop(soundAlerts.size - MAX_SOUND_ALERTS)
        }
    }

    private fun scanForKeywords(segment: TranscriptSegment) {
        if (visibility.withheld(segment.id)) return
        var matches = if (segment.isCommitted) keywordMatcher.matches(segment.text) else keywordMatcher.matchesInLiveText(segment.text)
        val previous = cutBeforeKeywordLine
        if (segment.id == keywordLine && previous != null && !visibility.withheld(previous) && segments.size >= 2) {
            val left = segments[segments.size - 2]
            val current = segments.last()
            if (current.id == segment.id && left.id == previous && left.isSettled && left.languageCode == current.languageCode &&
                left.speakerClusterID == current.speakerClusterID
            ) {
                val crossing = keywordMatcher.matchesAcrossCut(left.text, segment.text, live = !segment.isCommitted)
                // A preview can have shown the whole phrase before the engine chose the cut.
                val reported = crossing.filter { match ->
                    keywordHits.any { it.segmentID == previous && it.match == match }
                }
                if (reported.isNotEmpty()) keywordDeduplicator.newMatches(segment.id, reported)
                matches = crossing.map { it.copy(wordIndex = 0) } + matches
            }
        }
        if (matches.isEmpty()) {
            // The finished text can take back a word a live guess had: the
            // line's bell and highlight follow what the line says now.
            // Copied only when that changes: the set holds every line that
            // said a saved word, and each word of each line comes here.
            if (segment.id in keywordHitSegmentIDs) keywordHitSegmentIDs = keywordHitSegmentIDs - segment.id
            return
        }
        // Marked whenever it says the word, even when that isn't news: a
        // live guess can drop the word and the finished text bring it back.
        if (segment.id !in keywordHitSegmentIDs) keywordHitSegmentIDs = keywordHitSegmentIDs + segment.id
        val fresh = keywordDeduplicator.newMatches(segment.id, matches)
        if (fresh.isEmpty()) return
        val timestamp = now()
        val hits = fresh.map { KeywordHit(segmentID = segment.id, match = it, timestamp = timestamp) }
        keywordHits = keywordHits + hits
        onKeywordHits?.invoke(hits, segment)
        if (keywordHits.size > MAX_KEYWORD_HITS) {
            keywordHits = keywordHits.drop(keywordHits.size - MAX_KEYWORD_HITS)
        }
    }

    // endregion

    // region Inputs

    /**
     * Switches to the input [uid]. Returns whether that input is the one
     * in use afterwards: the system can refuse it, or settle on another.
     */
    fun selectInput(uid: String): Boolean {
        endFallback()
        // A playback grant cannot be saved as a preferred microphone.
        if (!PhoneSound.isPhoneSound(uid)) {
            settingsInUse?.preferredInputUID = uid
            coveredSettings?.preferredInputUID = uid
        }
        try {
            audio.selectInput(uid)
            statsData.inputChanges += 1
            syncInputs()
            // Her own choice in the picker: the microphone she left was
            // not lost, and saying "disconnected" would be untrue.
            if (selectedInputUID == uid) dismissMicrophoneDrop()
        } catch (error: Exception) {
            // A failed switch leaves the previous input active, which is
            // strictly better than dropping a live conversation over a mic
            // the system refused. The caller says so on screen.
        }
        return selectedInputUID == uid
    }

    /**
     * Re-reads the input list from the audio layer. Public so the mic
     * picker can refresh on demand ("I just plugged it in"): asks the
     * system again rather than re-reading the last list, which is empty if
     * captions never got as far as setting up the microphone.
     */
    fun refreshInputs() {
        // A fresh process can need the picker before any recorder has opened.
        audio.onInputsChanged = { inputsChanged() }
        audio.refreshInputs()
        syncInputs()
    }

    private fun inputsChanged() {
        statsData.inputChanges += 1
        syncInputs()
        retryWhenMicrophonesChange()
    }

    /**
     * Captions stopped for a microphone problem with no retry left (a
     * hearing aid at the edge of its range dropping out a few times in a
     * minute uses them up) stayed stopped after it came back, until
     * someone tapped: a change of microphones is a new chance, as a
     * returning network is for a download. At most once in
     * [MICROPHONE_CHANGE_RETRY_SECONDS], since taking the session down can
     * itself be reported as a change.
     */
    private fun retryWhenMicrophonesChange() {
        if (microphoneRetryTask != null || scheduledRetry != null || systemInterrupted) return
        val kind = phase.failure?.kind ?: return
        if (kind != PipelineFailure.Kind.AudioSessionFailed && kind != PipelineFailure.Kind.NoAudioInputs) return
        if (availableInputs.isEmpty()) return
        val at = now()
        val last = lastMicrophoneChangeRetryAt
        if (last != null && at >= last && at - last < MICROPHONE_CHANGE_RETRY_SECONDS) return
        lastMicrophoneChangeRetryAt = at
        recovery.reset()
        // A voice sample holds the microphone: captions try again when it
        // is done, as a Retry tapped meanwhile would. Dropped here, the
        // change was never answered and captions stayed stopped.
        if (isRecordingVoice) {
            logEvent(PipelineEvent.Kind.Note("the microphones changed during a voice recording, trying captions again after it"))
            if (retryAfterRecording == null) retryAfterRecording = HeldRetry(null)
            return
        }
        logEvent(PipelineEvent.Kind.Note("the microphones changed, trying captions again"))
        microphoneRetryTask = scope.launch {
            retry()
            microphoneRetryTask = null
        }
    }

    private fun syncInputs() {
        availableInputs = audio.availableInputs
        if (PhoneSound.isPhoneSound(audio.selectedInputUID)) endFallback() else returnToPickIfBack()
        val previous = selectedInputUID
        selectedInputUID = audio.selectedInputUID
        val current = availableInputs.firstOrNull { it.uid == selectedInputUID }
        if (selectedInputUID != previous) {
            if (PhoneSound.isPhoneSound(previous) != PhoneSound.isPhoneSound(selectedInputUID)) discardReplay()
            if (current != null) {
                journalOnly(PipelineEvent.Kind.Input(current.portName, current.portType))
            }
            // Only stopped captions let it go unsaid: paused, starting or
            // waiting to try again, they come back on whatever microphone
            // is left, with nothing saying it changed. Sound alerts alone
            // keep the phase Idle but are listening too, so they say it,
            // also in the short while the microphone is still being opened.
            val soundsOnlyOpeningNow = soundsOnlyChosen && runID in soundsOnlyOpening
            microphoneDrop.inputChanged(lastSelectedInput, current, phase != PipelinePhase.Idle || isListeningForSoundsOnly || soundsOnlyOpeningNow, settingsInUse?.preferredInputUID)
            // Her pick fell silent and is still listed, not disconnected:
            // the routing notice says what happened. One event, one notice.
            if (fallback != null && microphoneDrop.lost?.uid == fallback?.picked?.uid) microphoneDrop.dismiss()
        }
        // Remembered apart from the list: the one that just went away is
        // no longer in it.
        if (current != null) lastSelectedInput = current
        reviewRouting()
        onInputsChanged?.invoke()
    }

    private fun routingNow(): RoutedElsewhere? {
        if (phase != PipelinePhase.Listening) return null
        fallback?.let { held -> return if (availableInputs.any { it.uid == held.picked.uid }) held else null }
        val picked = availableInputs.firstOrNull { it.uid == selectedInputUID } ?: return null
        // Only her own pick: what the phone chose by itself was never promised.
        if (PhoneSound.isPhoneSound(picked.uid) || settingsInUse?.preferredInputUID != picked.uid) return null
        val used = audio.inputInUse ?: return null
        // Phones list their bottom and back microphones apart, under one name,
        // and record from either.
        if (picked.portType == AudioPortType.BuiltInMic && used.portType == AudioPortType.BuiltInMic) return null
        return if (used.uid != picked.uid) RoutedElsewhere(picked, used) else null
    }

    /** Arms the settle timer for a new mismatch, and takes the notice down once the mismatch is over. Returns whether the notice changed now. */
    private fun reviewRouting(): Boolean {
        val candidate = routingNow()
        if (candidate == routingCandidate) return false
        routingCandidate = candidate
        routingTask?.cancel()
        routingTask = null
        val hadNotice = routedElsewhere != null
        routedElsewhere = null
        if (candidate != null) {
            routingTask = scope.launch {
                delay(RoutedElsewhere.SETTLE_SECONDS.seconds)
                if (routingCandidate == candidate) {
                    routedElsewhere = candidate
                    onInputsChanged?.invoke()
                }
            }
        }
        return hadNotice
    }

    /**
     * Her own pick, when it is the microphone listening and not one of the
     * phone's own. A pick the system accepted while it records from another
     * input is not listening: silence there is not the pick's.
     */
    private fun pickInUse(): AudioInputDescriptor? {
        if (fallback != null) return null
        val preferred = settingsInUse?.preferredInputUID ?: return null
        if (selectedInputUID != preferred || PhoneSound.isPhoneSound(preferred)) return null
        val used = audio.inputInUse
        if (used != null && used.uid != preferred) return null
        return availableInputs.firstOrNull { it.uid == preferred && it.portType != AudioPortType.BuiltInMic }
    }

    /**
     * Counts a failure of the watchdog against her pick. The second in a row
     * hands the next start to the phone's own microphone: retrying the same
     * silent pick only failed again until the retries ran out. Returns the
     * pick's name for the failure, or null when it was not her pick.
     */
    private fun countPickFailure(): String? {
        val pick = pickInUse() ?: return null
        val since = listeningSince
        if (failingPick != pick.uid || (since != null && now() - since >= recovery.healthyListeningSeconds)) pickFailures = 0
        failingPick = pick.uid
        pickFailures += 1
        val builtIn = availableInputs.firstOrNull { it.portType == AudioPortType.BuiltInMic }
        if (pickFailures >= FALLBACK_AFTER_FAILURES && builtIn != null) {
            fallback = RoutedElsewhere(pick, builtIn)
            pickLeftTheList = false
            logEvent(PipelineEvent.Kind.Note("the picked microphone sent no sound twice, trying the phone's own"))
        }
        return pick.portName
    }

    private fun endFallback() {
        fallback = null
        failingPick = null
        pickFailures = 0
        pickLeftTheList = false
    }

    /** The pick went away and came back (reconnected): it is tried again, at once while listening. */
    private fun returnToPickIfBack() {
        val held = fallback ?: return
        if (availableInputs.none { it.uid == held.picked.uid }) {
            pickLeftTheList = true
            return
        }
        if (!pickLeftTheList) return
        endFallback()
        if (!phase.isListening) return
        try {
            audio.selectInput(held.picked.uid)
        } catch (error: Exception) {
            // Refused: captions carry on through the phone's own microphone.
        }
    }

    /** Hides the routing notice until the routing changes again: the same mismatch is not armed twice. */
    fun dismissRoutedElsewhere() {
        if (routedElsewhere == null) return
        routedElsewhere = null
        onInputsChanged?.invoke()
    }

    /** Hides the notice until another microphone drops. */
    fun dismissMicrophoneDrop() {
        microphoneDrop.dismiss()
        onInputsChanged?.invoke()
    }

    /**
     * What the running engine says about its own work; see
     * `TranscriptionEngine.diagnosticsSummary`.
     */
    suspend fun engineDiagnostics(): String? = currentEngine?.diagnosticsSummary()

    /**
     * An error nothing caught, from any coroutine on the session's scope.
     * It is written to the event log (the class and a short message, never
     * what was said or heard) and listening goes the way of any other
     * failure: captions stop with the notice and come back by the retry
     * back-off, sound alerts by their own retries. Closing the app would
     * end the overnight sound alerts silently.
     */
    fun unexpectedError(error: Throwable) {
        if (error is CancellationException) return
        val text = "unexpected error: ${error.javaClass.name}: ${error.message.orEmpty().take(UNEXPECTED_MESSAGE_LIMIT)}"
        logEvent(PipelineEvent.Kind.Note(text))
        val current = phase
        when {
            current is PipelinePhase.Failed -> restartMeanwhileSounds(current.reason)
            current == PipelinePhase.Idle || current == PipelinePhase.Paused -> if (soundsOnlyChosen) {
                stopListeningForSounds()
                retrySoundsOnly()
            }
            else -> fail(PipelineFailure.Kind.TranscriptionStopped, text)
        }
    }

    /**
     * An error from work that is not part of captions, such as a settings
     * check: it is written to the event log and nothing more, so a healthy
     * session is not stopped for it.
     */
    fun noteUnrelatedError(error: Throwable) {
        if (error is CancellationException) return
        logEvent(PipelineEvent.Kind.Note("unrelated error: ${error.javaClass.name}: ${error.message.orEmpty().take(UNEXPECTED_MESSAGE_LIMIT)}"))
    }


    private var meanwhileRestartTask: Job? = null
    private var meanwhileRestartAttempts = 0
    private var meanwhileRunningSince: Double? = null

    /**
     * An unexpected error while captions are already failed leaves the
     * failure and its notice as they are. But the sounds kept for the wait
     * (see [listenForSoundsMeanwhile]) may have died with it, and a failure
     * that needs a person has no retry that would open them again: sound
     * alerts stayed off all night. They are opened again after the sound
     * retries' back-off ([SOUNDS_ONLY_RETRY_SECONDS]). Once those run out
     * [soundsOnlyStoppedByItself] is set, which is what the "sound alerts
     * stopped" notice and banner are shown for; a new failure's fallback,
     * a start, a stop or a choice of sounds alone clears it.
     */
    private fun restartMeanwhileSounds(failure: PipelineFailure) {
        if (!meanwhileSoundsWanted(failure)) return
        if (isListeningForSoundsOnly && soundTask?.isActive == true) return
        if (meanwhileRestartTask?.isActive == true) return
        val began = meanwhileRunningSince
        meanwhileRunningSince = null
        if (began != null && now() - began >= SOUNDS_ONLY_HEALTHY_SECONDS) meanwhileRestartAttempts = 0
        val wait = SOUNDS_ONLY_RETRY_SECONDS.getOrNull(meanwhileRestartAttempts)
        stopListeningForSounds()
        if (wait == null) {
            logEvent(PipelineEvent.Kind.Note("sounds while captions wait: they did not come back, sound alerts stopped"))
            soundsOnlyStoppedByItself = true
            onPhaseChange?.invoke(phase)
            return
        }
        meanwhileRestartAttempts += 1
        val run = runID
        meanwhileRestartTask = scope.launch {
            delay(wait.seconds)
            meanwhileRestartTask = null
            val current = phase as? PipelinePhase.Failed ?: return@launch
            if (runID != run || current.reason != failure || isListeningForSoundsOnly || !meanwhileSoundsWanted(current.reason)) return@launch
            listenForSoundsMeanwhile(current.reason)
            if (isListeningForSoundsOnly) {
                meanwhileRunningSince = now()
                onPhaseChange?.invoke(phase)
            }
        }
    }

    private fun meanwhileSoundsWanted(failure: PipelineFailure): Boolean =
        failure.kind == PipelineFailure.Kind.EngineUnavailable && !systemInterrupted && !isRecordingVoice &&
            soundDetector != null && soundPolicy.preferences.isEnabled && !soundsOnlyChosen &&
            (retryToken != null || homeServerRecheck != null || cloudRecheck != null || comesBackWithoutTimer(failure))

    private fun logEvent(kind: PipelineEvent.Kind) {
        val count = eventLog.events.size
        val last = eventLog.events.lastOrNull()
        eventLog.record(kind, now())
        val event = eventLog.events.lastOrNull()
        if (event != null && (eventLog.events.size != count || event != last)) {
            onEvent?.invoke(event)
        }
    }

    /**
     * Steps and microphone changes would crowd the short in-memory log out
     * of the failures it is there to tell in order; the journal has room.
     */
    private fun journalOnly(kind: PipelineEvent.Kind) {
        onEvent?.invoke(PipelineEvent(now(), kind))
    }

    /**
     * A line for each step of getting ready, with how long the one before
     * took. Download percentages aren't steps.
     */
    private fun noteStep(old: PipelinePhase) {
        val name = stepName(phase)
        if (name == stepName(old)) return
        val time = now()
        val began = stepBeganAt
        val took = if (began == null) null else time - began
        stepBeganAt = time
        // Listening, failures and pauses have their own, fuller lines.
        if (!phase.isTransitioning) return
        journalOnly(PipelineEvent.Kind.Step(name, if (old.isTransitioning) took else null))
    }

    // endregion

    // region Speakers

    /**
     * What the active embedder's output looks like: what it declares, or
     * else probed on silence (enrollment is rare, not on the hot audio
     * path). Declaring it matters: this runs at launch, on the main
     * thread, and a probe loads the model.
     * A profile saved by a since-replaced embedder (see
     * `EmbeddingClusterer.assign`) is a different length and can never be
     * matched against live speech; seeding it anyway would still count as
     * a real "speaker identified" in diagnostics forever.
     */
    private val expectedEmbeddingLength: Int?
        get() {
            embedder.embeddingLength?.let { return it }
            return embedder.embed(FloatArray((EMBEDDING_WINDOW_SECONDS * SAMPLE_RATE).toInt()), SAMPLE_RATE)?.size
        }

    /**
     * False for a voice print the current embedder can't compare against
     * live speech: that person is never named until recorded again.
     */
    fun canRecognize(profile: SpeakerProfile): Boolean {
        val expected = expectedEmbeddingLength ?: return true
        return profile.embedding.size == expected
    }

    /**
     * Seeds the clusterer with a saved profile so that person is named
     * from their first utterance. Does nothing for a profile whose voice
     * print predates the current embedder; see [expectedEmbeddingLength].
     */
    fun enroll(profile: SpeakerProfile) {
        if (!canRecognize(profile)) return
        profileClusters[profile.id] = clusterer.enroll(profile.name, profile.embedding)
        speakerClusters = clusterer.clusters
    }

    /**
     * Which voice each saved profile was seeded as, so deleting one of
     * several prints under the same name stops that one being listened for.
     */
    private val profileClusters = HashMap<UUID, Int>()

    /**
     * A saved voice print was deleted while the person keeps another one:
     * the deleted print (a recording of the wrong person, say) no longer
     * puts their name on anyone for the rest of this session.
     */
    fun forgetProfile(id: UUID) {
        val clusterID = profileClusters.remove(id) ?: return
        clusterer.forgetName(clusterID)
        speakerClusters = clusterer.clusters
    }

    /**
     * Computes an embedding from an enrollment recording, or null if the
     * recording was too short to say anything about the voice.
     */
    fun embedding(forEnrollmentSamples: FloatArray): FloatArray? =
        averagePrint(speechWindows(forEnrollmentSamples), embedder, SAMPLE_RATE)

    /**
     * The same, with the model run off the main thread. Enrolling can be
     * the first time the speaker model is needed, and its first load can
     * take seconds: the screen stays responsive meanwhile.
     */
    suspend fun embeddingInBackground(forEnrollmentSamples: FloatArray, keepModel: Boolean = false): FloatArray? {
        val windows = speechWindows(forEnrollmentSamples)
        val embedder = this.embedder
        return withContext(embedderContext) {
            averagePrint(windows, embedder, SAMPLE_RATE)
        }.also { if (!keepModel) releaseVoiceModel() }
    }

    /**
     * How far past its length an enrollment recording may run before it
     * is given up on.
     */
    internal var enrollmentStallSeconds: Double = 5.0

    /**
     * Records [seconds] of audio for voice enrollment through the *same*
     * capture path live captioning uses: same input, same 16 kHz format
     * the embedder is calibrated for. (The first build used a separate
     * recorder at the hardware's native rate, so enrolled profiles were
     * computed on 48 kHz audio and could never match live 16 kHz
     * embeddings.) Live captioning is paused for the duration and
     * resumed afterwards if it was running.
     */
    suspend fun captureEnrollmentSamples(seconds: Double, onProgress: (Double) -> Unit = {}): FloatArray {
        // Still starting counts as running: torn down for the recording,
        // a start that was under way was left paused for good.
        val wasRunning = phase.isListening || phase.isTransitioning
        if (wasRunning) {
            saveFitMeasurements()
            tearDownSession()
            retryAfterRecording = HeldRetry(null)
            phase = PipelinePhase.Paused
        }

        val collected = FloatList()
        var wasCancelled = false
        val target = (seconds * SAMPLE_RATE).toInt()
        // A Siri "start captions" meanwhile would take the microphone from
        // the recording; it waits for the recording to end instead.
        isRecordingVoice = true
        try {
            stopListeningForSounds()
            val stream = enrollmentCapture()
            if (stream != null) {
                // A microphone that stops delivering would keep the recording
                // screen up for good, its cancel button disabled. Stopping
                // capture ends the stream, and a short recording is refused
                // like a quiet one.
                val stall = enrollmentStallSeconds
                val deadline = scope.launch {
                    delay((seconds + stall).seconds)
                    if (!isActive) return@launch
                    audio.stopCapture()
                }
                var reached = false
                // A cancelled recording ends like a finished one, with what
                // it has heard, and captions come back (a cancelled Swift
                // task leaves its stream loop and carries on).
                try {
                    stream.transformWhile { chunk ->
                        emit(chunk)
                        !reached
                    }.collect { chunk ->
                        collected.append(AudioFanOut.withoutGlitches(chunk))
                        onProgress(minOf(collected.size.toDouble() / target.toDouble(), 1.0))
                        if (collected.size >= target) reached = true
                    }
                } catch (error: CancellationException) {
                    wasCancelled = true
                } catch (error: Exception) {
                    // The microphone could not be opened or died: what was
                    // heard is a short recording, refused like a quiet one.
                }
                deadline.cancel()
                audio.stopCapture()
            }
        } catch (error: CancellationException) {
            wasCancelled = true
        } finally {
            isRecordingVoice = false
        }

        val afterwards: suspend () -> Unit = {
            val restartSettings = restartAfterRecording
            val held = retryAfterRecording
            restartAfterRecording = null
            retryAfterRecording = null
            if (restartSettings != null) {
                restart(settingsAfterVoiceSample?.invoke() ?: restartSettings)
            } else if (held != null) {
                val requested = settingsAfterVoiceSample?.invoke() ?: held.settings
                when (phase) {
                    PipelinePhase.Idle -> if (requested != null) start(requested)
                    PipelinePhase.Paused -> resume(requested)
                    is PipelinePhase.Failed -> retry(requested)
                    else -> Unit
                }
            } else if (wasRunning) {
                resume()
            } else if (soundsOnlyChosen) {
                resumeSoundsOnly()
            } else {
                val current = phase
                if (current is PipelinePhase.Failed &&
                    (retryToken != null || homeServerRecheck != null || comesBackWithoutTimer(current.reason))
                ) {
                    listenForSoundsMeanwhile(current.reason)
                }
            }
        }
        if (wasCancelled) withContext(NonCancellable) { afterwards() } else afterwards()
        return collected.toFloatArray()
    }

    /**
     * Starts capture for enrollment. Captions may never have run since the
     * app opened (it's done from Settings), and then there is no audio
     * session to capture from: set one up first, instead of recording
     * nothing and blaming a quiet room.
     */
    private suspend fun enrollmentCapture(): Flow<FloatArray>? {
        val stops = stopCount
        startCaptureOrNull()?.let { return it }
        if (audio.requestPermission() != AudioPermission.Granted || stopCount != stops) return null
        val preferredInput = settingsInUse?.preferredInputUID ?: audio.selectedInputUID
        try {
            audio.prepareSession(preferredInput)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            return null
        }
        return if (stopCount == stops) startCaptureOrNull() else null
    }

    private fun audioFanOut(source: Flow<CapturedChunk>, run: UUID) = FlowAudioFanOut(
        source,
        scope,
        count = if (soundDetector == null) 2 else 3,
        onGlitch = { if (runID == run) statsData.glitchedAudioChunks += 1 },
        onFailure = { error ->
            if (runID == run) fail(PipelineFailure.Kind.AudioSessionFailed, describe(error))
        },
        // Kept as each chunk arrives, not as the voice reader takes it: what
        // waited for the reader while it worked on a voice was missing from
        // a marked problem's clip and from the home computer's replay, and
        // was never kept at all when the session ended first.
        onChunk = { chunk -> if (runID == run) recentAudio.append(chunk) },
    )

    private fun abandon(fan: FlowAudioFanOut?) {
        fan?.cancel()
        if (fanOut === fan) fanOut = null
    }

    private fun startCaptureOrNull(): Flow<FloatArray>? = try {
        audio.startCapture()
    } catch (error: Exception) {
        null
    }

    private fun startTaggedCaptureOrNull(): Flow<CapturedChunk>? = try {
        audio.startTaggedCapture()
    } catch (error: Exception) {
        null
    }

    /**
     * Tags an inferred cluster with a real name after the fact, returning
     * the voice print the caller should save for it.
     *
     * A name typed on a line whose voice already carries a different name
     * is a spelling fix only when it looks like one (see [isRespelling]).
     * Otherwise the phone took this line for the wrong person: only this
     * line moves, to the voice already named so, or to a new one seeded
     * from the line's own voice, and the other person's voice keeps their
     * name, as on the iPhone. Renaming the whole voice renamed every earlier
     * and later line of the first person. [onlyThisLine] moves the line even
     * when the name looks like a spelling fix: the person said it was
     * someone else (Noa and Noam).
     */
    fun nameSpeaker(of: TranscriptSegment, name: String, onlyThisLine: Boolean = false): FloatArray? =
        (nameLine(of, name, onlyThisLine) as? NamedLine.Voice)?.print

    /**
     * [nameSpeaker], telling a line moved to a person the phone already
     * knows, with no voice print of its own to save, from one that couldn't
     * be named at all.
     */
    fun nameLine(of: TranscriptSegment, name: String, onlyThisLine: Boolean = false): NamedLine {
        val clusterID = of.speakerClusterID ?: return NamedLine.NotNamed
        val cluster = clusterer.clusters.firstOrNull { it.id == clusterID }
        if (cluster != null && (onlyThisLine || !isRespelling(name, of))) return moveLine(of, name)
        clusterer.nameCluster(clusterID, name)
        speakerClusters = clusterer.clusters
        return clusterer.clusters.firstOrNull { it.id == clusterID }?.let { NamedLine.Voice(it.centroid) } ?: NamedLine.NotNamed
    }

    /**
     * Gives back the line's own voice only, never the average of the person
     * it was taken for. Saved under the new name, that average had the wrong
     * person called by it from then on, after a restart too.
     */
    private fun moveLine(line: TranscriptSegment, name: String): NamedLine {
        val ownVoice = utteranceEmbeddings[line.id]?.embedding
        val target = clusterer.clusters.firstOrNull { it.name == name }?.id
            ?: ownVoice?.let { clusterer.enrollWithoutMerging(name, it) }
            ?: return NamedLine.NotNamed
        utteranceClusterAssignments[line.id] = target
        correctedUtterances.add(line.id)
        val index = segments.indexOfLast { it.id == line.id }
        if (index >= 0) {
            setSegment(index, segments[index].copy(speakerClusterID = target))
            onCaptionsChanged?.invoke()
        }
        speakerClusters = clusterer.clusters
        return ownVoice?.let { NamedLine.Voice(it) } ?: NamedLine.MovedWithoutVoice
    }

    /**
     * Whether [name], typed on [ofLine], fixes the spelling of the name its
     * voice already has (or names a voice that has none), rather than
     * calling someone else: close to the old name, about one letter in four
     * at most, and no other voice called so. As on the iPhone.
     */
    fun isRespelling(name: String, ofLine: TranscriptSegment): Boolean {
        val clusterID = ofLine.speakerClusterID ?: return false
        val cluster = clusterer.clusters.firstOrNull { it.id == clusterID } ?: return true
        val old = cluster.name
        if (old == null || old == name) return true
        if (clusterer.clusters.any { it.name == name }) return false
        val before = letters(old.lowercase())
        val after = letters(name.lowercase())
        return editDistance(before, after) <= maxOf(1, minOf(letters(old).size, letters(name).size) / 4)
    }

    /** Whether the phone still has the voice of [of]: one heard long ago has been let go, and naming it would do nothing. */
    fun hasVoice(of: TranscriptSegment): Boolean = of.speakerClusterID?.let { clusterer.cluster(it) } != null

    fun displayName(forSegment: TranscriptSegment): String = clusterer.displayName(forSegment.speakerClusterID)

    /** [displayName] as the voices are named now, for a save made on another thread (see [EmbeddingClusterer.displayNames]). */
    fun speakerNames(): (TranscriptSegment) -> String {
        val names = clusterer.displayNames()
        return { names(it.speakerClusterID) }
    }

    /**
     * A conversation ended: the next one's unnamed voices are numbered
     * from 1 again (see `EmbeddingClusterer.startNewConversation`), and the
     * record of which finished line belongs to whom is let go.
     */
    fun startNewConversation() {
        if (currentEngine is HomeServerEngine) historySavingResumed()
        cancelPausedReply()
        keywordLine = null
        cutBeforeKeywordLine = null
        clusterer.startNewConversation()
        speakerClusters = clusterer.clusters
        recentSpeechCluster = null
        heardVoices.clear()
        lineSpans.clear()
        awaitedVoices = null
        utteranceClusterAssignments = HashMap()
        utteranceEmbeddings = HashMap()
        utteranceEmbeddingOrder = ArrayDeque()
        correctedUtterances = HashSet()
        lineVoices.clear()
    }

    /** A saved speaker was renamed; lines already on screen follow. */
    fun renameSpeakers(named: String, to: String) {
        clusterer.renameClusters(named, to)
        speakerClusters = clusterer.clusters
    }

    /** A saved speaker was deleted; lines stop showing the name. */
    fun forgetSpeakerName(name: String) {
        clusterer.forgetName(name)
        speakerClusters = clusterer.clusters
    }

    // A choice made while listening also goes into the active settings, as
    // keyword alerts and vocabulary do: every automatic retry starts from
    // that copy, and it used to put back what was chosen at Start - a
    // doorbell switched on mid-evening went quiet again while Settings
    // still showed it on.
    fun setSpeakerSimilarityThreshold(threshold: Float) {
        clusterer.similarityThreshold = threshold
        settingsInUse?.speakerSimilarityThreshold = threshold
        coveredSettings?.speakerSimilarityThreshold = threshold
    }

    val speakerSimilarityThreshold: Float get() = clusterer.similarityThreshold

    /**
     * The phone's model chosen while captions come from the home computer
     * or the cloud. A cover loads the phone's model from these settings:
     * it asked for the one set when captions started, which the backup
     * download may never have fetched, and a model still to download is
     * never started behind her back, so captions stopped instead.
     */
    fun setWhisperModelVariant(variant: String) {
        settingsInUse?.whisperModelVariant = variant
        coveredSettings?.whisperModelVariant = variant
    }

    /**
     * The phone's model was changed while captions run. Only the phone's
     * own engine runs the new model now (also while the built-in recognition
     * waits for it to download), so it restarts; captions from the home
     * computer or the cloud carry on untouched and only the copy a
     * later cover loads from learns the choice. A cover that runs keeps its
     * own settings, so the lines it scores name the model it loaded.
     */
    suspend fun phoneModelChanged(variant: String, file: String?, restartWith: () -> AppSettings) {
        val chosen = coveredSettings?.engine ?: settingsInUse?.engine
        if (chosen == null || chosen == TranscriptionEngineKind.WhisperKit) {
            restart(restartWith(), latest = restartWith)
            return
        }
        cellularApproval = null
        coveredSettings?.whisperModelVariant = variant
        coveredSettings?.phoneModelFile = file
        if (isCoveringForCloud && phase !is PipelinePhase.Failed) return
        settingsInUse?.whisperModelVariant = variant
        settingsInUse?.phoneModelFile = file
    }

    /**
     * Saved settings came back in place of the ones captions began with
     * (`SettingsStore.saveTakingUp`): the voices they hold are listened for,
     * and their sound alerts apply at once, also while captions are paused or
     * only sounds are listened for, where no restart reaches. Captions start
     * again only by the caller's restart, while they run. The iPhone's
     * pipeline does the same.
     */
    fun settingsTakenUp(settings: AppSettings, before: AppSettings) {
        setSpeakerProfiles(settings.speakerProfiles)
        settings.speakerProfiles.filter { profile -> before.speakerProfiles.none { it.id == profile.id } }.forEach(::enroll)
        if (soundPolicy.preferences != settings.soundAlerts) setSoundAlertPreferences(settings.soundAlerts)
    }

    /** Saved voice preferences change independently of the speaker labels. */
    fun setSpeakerProfiles(profiles: List<SpeakerProfile>) {
        // A fallback or retry can resume a settings copy made before a
        // suspended model check. The live list supplied by the session wins.
        val snapshot = profiles.map { it.copy() }
        val preparing = earlyCaptureRun == runID
        val buffered = bufferedThrough
        if (buffered != null) fanOut?.let { fan ->
            val boundary = if (preparing) fan.engineSamples else buffered
            val old = SavedSpeaker.grouping(settingsInUse?.speakerProfiles.orEmpty())
                .filter { it.isHidden }.flatMap { it.profileIDs }
            hiddenUntil = hiddenUntil + old.associateWith { boundary }
            val removed = hiddenUntil.keys - snapshot.map { it.id }.toSet()
            if (removed.isNotEmpty() && preparing) {
                // Deleting a print makes the unopened audio impossible to classify.
                hiddenUntil = emptyMap()
                fan.discardBeforeListening()
                replayFloor = recentAudio.totalAppended
            } else if (removed.isNotEmpty()) {
                // The running decoder already has this audio. Drop only its private prefix.
                discardedThrough = maxOf(discardedThrough, removed.maxOf { hiddenUntil.getValue(it) })
                replayFloor = maxOf(replayFloor, sessionAudioStart + discardedThrough)
            }
        }
        if (hiddenUntil.isNotEmpty()) {
            val visible = SavedSpeaker.grouping(snapshot).filterNot { it.isHidden }.flatMap { it.profileIDs }
            hiddenUntil = hiddenUntil.filter { (id, end) -> end > 0 && id in visible }
        }
        savedProfiles = snapshot
        applySpeakerProfiles(snapshot)
    }

    private fun applySpeakerProfiles(profiles: List<SpeakerProfile>) {
        settingsInUse?.speakerProfiles = profiles
        coveredSettings?.speakerProfiles = profiles
        val wasEnabled = visibility.enabled
        val previousReaders = visibility.hiddenProfileIDs
        if (profiles.any { it.hidden } || hiddenUntil.isNotEmpty()) {
            visibility.setSpeakerProfiles(profiles, embedder.embeddingLength, embedder.recommendedSimilarityThreshold, hiddenUntil)
        } else {
            visibility.setSpeakerProfiles(profiles)
        }
        (currentEngine as? HomeServerEngine)?.includeSpeechBounds = visibility.enabled || historyResumedAt > 0
        if (!wasEnabled && visibility.enabled) {
            val samples = recentAudio.totalAppended - sessionAudioStart
            visibility.startAt(samples)
            val changing = stabilizer.stillChangingIDs
            for (line in segments) {
                if (line.id in changing) visibility.offer(line, lineSpans[line.id], samples, now(), wasVisible = true)
            }
        }
        if (visibility.pending) releaseCaptions()
        if (wasEnabled && !visibility.hiddenProfileIDs.containsAll(previousReaders)) {
            visibility.hiddenReplay.protect(recentAudio.totalAppended)
        }
    }

    fun setSoundAlertPreferences(preferences: SoundAlertPreferences) {
        soundPolicy.preferences = preferences
        settingsInUse?.soundAlerts = preferences
        coveredSettings?.soundAlerts = preferences
        onSoundAlertsAvailabilityChange?.invoke()
        if (!soundsOnlyChosen) {
            switchFallbackSounds(preferences.isEnabled)
            return
        }
        if (!preferences.isEnabled) {
            // Listening ends with the switch, but the choice stays, so turning
            // the alerts on again opens the microphone, and no timer opens it
            // meanwhile.
            cancelSoundsOnlyRetry()
            stopListeningForSounds()
            onPhaseChange?.invoke(phase)
        } else if (!isListeningForSoundsOnly && soundsOnlyRetryTask == null && runID !in soundsOnlyOpening) {
            scope.launch { resumeSoundsOnly() }
        }
    }

    /**
     * The microphone kept for sounds while captions wait (see
     * [listenForSoundsMeanwhile]) goes with the switch too: nothing else
     * uses it then. Switching on again reopens it whenever the failure
     * still holds the fallback (a retry or a wait lined up), whether it was
     * open before or not. After Stop the phase is not a failure.
     */
    private fun switchFallbackSounds(on: Boolean) {
        val failure = phase.failure
        if (!on) {
            if (!isListeningForSoundsOnly || failure == null) return
            stopListeningForSounds()
            onPhaseChange?.invoke(phase)
            return
        }
        if (failure == null || isListeningForSoundsOnly) return
        if (retryToken == null && homeServerRecheck == null && cloudRecheck == null && !comesBackWithoutTimer(failure)) return
        listenForSoundsMeanwhile(failure)
        if (isListeningForSoundsOnly) onPhaseChange?.invoke(phase)
    }

    // endregion

    // region Tokens

    /**
     * Commits segments the engine never marked final once they've been
     * quiet long enough. Called on a timer while listening; exposed so
     * tests can drive it with a controlled clock.
     */
    fun commitStaleSegments(now: Double? = null) {
        val timestamp = now ?: this.now()
        // Give a slow pass one extra interval without moving a hidden voice's deadline.
        val awaitingDecode = stabilizer.hasOpenLine && !visibility.pending && phase.isListening &&
            currentEngine?.let { it.hasUndecodedSpeech || it.finalsYielded > finalsHandled } == true
        val committed = stabilizer.commitStale(timestamp, awaitingDecode)
        for (segment in committed) {
            acceptLine(segment)
        }
        if (visibility.pending) releaseCaptions(timestamp)
        if (committed.isNotEmpty()) {
            statsData.hasOpenLine = stabilizer.hasOpenLine
        }
    }

    /** Commits the line already shown for [id], if any, as it stands. */
    private fun commitWithoutNewWords(id: UUID) {
        val segment = stabilizer.commit(id) ?: return
        acceptLine(segment)
        statsData.hasOpenLine = stabilizer.hasOpenLine
    }

    private fun handleToken(incoming: TranscriptToken) {
        try {
            handleTokenInner(incoming)
            if (visibility.pending) releaseCaptions()
        } finally {
            finishCrossedOverlap()
        }
    }

    /**
     * The grace passed while a replay line was open: once that line is
     * over, whatever it did not rewrite is the live speech's to keep.
     */
    private fun finishCrossedOverlap() {
        if (!replayGraceCrossedMidUtterance || replayUtterance != null) return
        replayGraceCrossedMidUtterance = false
        replayedLines = emptySet()
        replayDedupe = emptyList()
    }

    /**
     * With the replay still owed a finished line the overlap does not end at
     * [REPLAY_WORDS_GRACE_SECONDS], since the engine may write it later than
     * that: words that begin after the replayed audio are the live speech's.
     */
    private fun endsReplayOverlapAtLiveSpeech(token: TranscriptToken): Boolean {
        if (replayedSamples == 0L) return false
        val start = token.speechStartSample ?: return false
        return start >= replayedSamples
    }

    // Align the entire draft, including the replies. A cut is a position in
    // the final, never a reason to keep words from an earlier pass.
    private fun finalCuts(cuts: List<Int>, draft: List<String>, final: List<String>, raw: List<String>): List<Int> {
        val m = draft.size
        val n = final.size
        if (m > 1_000_000 / maxOf(1, n)) return cuts.map { minOf(it, n) }
        val cost = Array(m + 1) { IntArray(n + 1) }
        for (j in 0..n) cost[m][j] = n - j
        for (i in m - 1 downTo 0) {
            cost[i][n] = m - i
            for (j in n - 1 downTo 0) {
                cost[i][j] = if (draft[i] == final[j]) cost[i + 1][j + 1]
                else 1 + minOf(cost[i + 1][j + 1], cost[i + 1][j], cost[i][j + 1])
            }
        }
        var i = 0
        var j = 0
        return cuts.map { cut ->
            val lineStart = j
            while (i < cut && j < n) {
                // After a shortened, heavily rewritten head, keep the last
                // word for the reply if both placements cost the same.
                if (i + 1 == cut && j + 1 == n && j < i && j > 0 && cost[0][0] - cost[i][j] > 1 &&
                    cost[i][j] == 1 + cost[i + 1][j]
                ) {
                    i++
                } else if (draft[i] == final[j] || cost[i][j] == 1 + cost[i + 1][j + 1]) {
                    i++
                    j++
                } else if (cost[i][j] == 1 + cost[i + 1][j]) {
                    i++
                } else {
                    j++
                }
            }
            // Keep the aligned division unless the insertion completes
            // a phrase on the left. A period may end a title or list marker.
            if (j == 0 || j == n || i != cut || draft[i] == final[j] ||
                cost[i][j] != 1 + cost[i][j + 1] || cost[i][j] == 1 + cost[i + 1][j + 1]
            ) return@map j
            val left = final[j - 1]
            val added = final[j]
            val period = raw[j - 1].last() == '.'
            val title = period && left in listOf("mr", "mrs", "ms", "dr", "prof")
            val marker = j == lineStart + 1 && period && left.isNotEmpty() && left.all(Char::isDigit) &&
                added !in listOf("yes", "no", "כן", "לא")
            val number = left.any(Char::isDigit) || NumberWordProfile.isCountingWordInAnyLanguage(left)
            val unit = number && NumberWordProfile.isUnitInAnyLanguage(added)
            val courtesy = left in listOf("yes", "no", "כן", "לא") && added in listOf("please", "thanks", "בבקשה", "תודה")
            val ended = raw[j - 1].last() in ".!?؟。！？"
            if (title || marker || (!ended && (unit || courtesy))) j++
            j
        }
    }

    private fun correctedSplitReply(id: UUID, text: String, route: LineSplit): String? {
        val raw = splitWords(text)
        val ids = listOf(id) + route.parts
        if (raw.isEmpty() || ids.any { visibility.withheld(it) || stabilizer.line(it) == null }) return null
        val cuts = finalCuts(route.cuts, (route.spoken + route.reply).map { it.lowercase() }, comparableWords(text.lowercase()), raw)
        var start = 0
        for ((line, end) in ids.zip(cuts + raw.size)) {
            val from = start
            start = end
            val head = stabilizer.line(line) ?: continue
            if (line in handFixes || segments.lastOrNull { it.id == line }?.text != head.text) continue
            if (from == end) {
                stabilizer.commit(line)
                shownLines = ChunkedList.of(segments.filter { it.id != line })
                val previous = splitSuccessors.entries.firstOrNull { it.value == line }?.key
                if (previous != null) {
                    val next = splitSuccessors.remove(line)
                    if (next == null) splitSuccessors.remove(previous) else splitSuccessors[previous] = next
                    if (keywordLine == line) keywordLine = previous
                    if (cutBeforeKeywordLine == line) cutBeforeKeywordLine = previous
                }
                keywordHitSegmentIDs = keywordHitSegmentIDs - line
                incomingText.remove(line)
                statsData.hasOpenLine = stabilizer.hasOpenLine
                onCaptionsChanged?.invoke()
                continue
            }
            val part = raw.subList(from, end).joinToString(" ")
            if (line == route.target) return part
            val fixed = WordFixes.apply(settingsInUse?.wordFixes.orEmpty(), part)
            if (head.text == fixed) continue
            val updated = stabilizer.reviseSplitHead(line, fixed)
            if (updated != null) {
                upsert(updated)
                if (!visibility.enabled) scanForKeywords(updated)
            }
        }
        return ""
    }

    private fun handleTokenInner(arrived: TranscriptToken) {
        var incoming = arrived
        statsData.tokensReceived += 1
        if (discardedThrough > 0 && (arrived.speechStartSample ?: 0) < replayedSamples + discardedThrough) return
        val owed = replayOwedUntil
        val end = arrived.speechEndSample
        if (arrived.isFinal && owed != null && end != null && end >= owed - (SAMPLE_RATE / 2).toInt()) replayOwedUntil = null
        // The switch can change after the replacement has heard the replay.
        val start = arrived.speechStartSample
        if (start != null && end != null && start < replayedSamples && start < end) {
            val origin = sessionAudioStart - replayedSamples
            if (visibility.hiddenReplay.covers(origin + start, origin + end)) return
        }
        // ivrit.ai's model starts some lines with an invisible direction
        // mark; kept, it would travel into saved conversations and search.
        val fixes = settingsInUse?.wordFixes.orEmpty()
        var cleaned = trimmingReplayedWords(incoming, HebrewText.removingDirectionMarks(incoming.text)) ?: return
        hearAwaitedVoices(incoming)
        if (incoming.isFinal) {
            // A final can be the first to carry words past a confirmed
            // change of speaker: show them once as an update, so the line is
            // cut there, before the final is handled as usual. The update carries
            // the text with replayed words already removed, as the final does.
            val line = lineSplits[incoming.utteranceID]?.target ?: incoming.utteranceID
            val waiting = lineVoices[line]
            if (waiting != null && (waiting.confirmedCluster != null || waiting.knownReplyPending())) {
                stabilizer.prepareFinalSplit(line)
                handleTokenInner(incoming.copy(text = cleaned, isFinal = false, startsNewSpeakerTurn = false))
            }
            splitOnEndOfLine(incoming.utteranceID)
        }
        if (replayDedupe.isEmpty()) {
            if (utteranceFirstHeard.size > 64) utteranceFirstHeard.clear()
            val heardAt = utteranceFirstHeard[incoming.utteranceID] ?: recentAudio.totalAppended
            // A line cut off by a lost connection was never finished: the replay hears it again.
            val finished = incoming.isFinal && !incoming.isCutOff
            if (finished) utteranceFirstHeard.remove(incoming.utteranceID) else utteranceFirstHeard[incoming.utteranceID] = heardAt
            if (finished && cleaned.isNotEmpty()) {
                val captured = recentAudio.totalAppended
                val timedEnd = if (visibility.enabled && settingsInUse?.engine == TranscriptionEngineKind.HomeServer && end != null) {
                    (sessionAudioStart + end - replayedSamples).takeIf { it in sessionAudioStart..captured }
                } else null
                // A delayed first result can arrive after the next person
                // has finished. Replay from the earlier audio boundary.
                val endedAt = timedEnd ?: captured
                lastFinalHeard = HeardLine(incoming.utteranceID, minOf(heardAt, endedAt), cleaned, endedAt, timedEnd)
            }
            if (incoming.isCutOff && cleaned.isNotEmpty()) {
                cutOffHeard = HeardLine(incoming.utteranceID, heardAt, cleaned, recentAudio.totalAppended)
            } else if (finished) cutOffHeard = null
        }
        if (incoming.isFinal) incomingText.remove(incoming.utteranceID) else incomingText[incoming.utteranceID] = cleaned
        // A line a second speaker split keeps arriving from the engine as
        // one sentence: what was already said stays on the lines it was
        // cut into, and the rest goes to the line that took over.
        val route = lineSplits[incoming.utteranceID]
        if (route != null) {
            if (incoming.isFinal) {
                lineSplits.remove(incoming.utteranceID)
                lineSplitOwners.remove(route.target)
                // A cut-off sentence is replayed, and every line it was split into goes with it.
                if (!incoming.isCutOff) route.parts.forEach(utteranceFirstHeard::remove)
            }
            val reply = if (incoming.isFinal) correctedSplitReply(incoming.utteranceID, cleaned, route) else null
            if (reply == "") return
            val rest = reply ?: run {
                val aligned = wordsAfterOrNull(cleaned, route.spoken)
                if (aligned != null) aligned.first else wordsAfterUnmatched(cleaned, route.spoken)
            }
            if (rest == null) {
                statsData.lastTokenAt = now()
                if (incoming.isFinal) commitWithoutNewWords(route.target)
                return
            }
            incoming = incoming.copy(utteranceID = route.target, text = rest, startsNewSpeakerTurn = false)
            cleaned = rest
            if (incoming.isFinal) incomingText.remove(route.target) else incomingText[route.target] = rest
        }
        // A sentence cleared from the screen mid-way keeps arriving with all
        // of its words so far. Dropping it whole lost everything said after
        // the tap, on screen and in History; only the words that are the
        // cleared ones again stay gone (see `wordsAfter`).
        val carry = clearedTurnCarry
        if (carry != null && incoming.isFinal && incoming.startsNewSpeakerTurn &&
            incoming.timestamp == carry.timestamp && clearedUtterances[incoming.utteranceID] == null
        ) {
            clearedUtterances[incoming.utteranceID] = carry.words
        }
        clearedTurnCarry = null
        val cleared = clearedUtterances[incoming.utteranceID]
        if (cleared != null) {
            val (rest, clearedWordsUsed) = wordsAfter(cleaned, cleared)
            if (incoming.isFinal) {
                // A first line of only cleared words keeps what it showed
                // after the tap, so the next speaker's line leaves it out too.
                var carried = cleared.drop(clearedWordsUsed)
                if (rest == null) {
                    val shown = stabilizer.line(incoming.utteranceID)
                    if (shown != null) carried = carried + comparableWords(shown.text)
                }
                if (carried.isNotEmpty()) clearedTurnCarry = ClearedTurnCarry(incoming.timestamp, carried)
            }
            if (rest == null) {
                // Only cleared words: a final still finishes what was shown
                // after the tap, instead of leaving it "still settling".
                statsData.lastTokenAt = now()
                if (incoming.isFinal) commitWithoutNewWords(incoming.utteranceID)
                return
            }
            cleaned = rest
        }
        val heardText = cleaned
        cleaned = WordFixes.apply(fixes, cleaned)
        val token = if (cleaned == incoming.text) {
            incoming
        } else {
            TranscriptToken(
                utteranceID = incoming.utteranceID,
                text = cleaned,
                isFinal = incoming.isFinal,
                timestamp = incoming.timestamp,
                speakerClusterID = incoming.speakerClusterID,
                confidence = incoming.confidence,
                startsNewSpeakerTurn = incoming.startsNewSpeakerTurn,
                uncertainWords = WordFixes.applyToUncertain(fixes, heardText, incoming.uncertainWords.map { HebrewText.removingDirectionMarks(it) }),
                voicedChunks = incoming.voicedChunks,
                historyStartSample = incoming.historyStartSample,
                speechStartSample = incoming.speechStartSample,
                speechEndSample = incoming.speechEndSample,
                reusesPreview = incoming.reusesPreview,
            )
        }
        statsData.lastTokenAt = now()
        // A brand-new utterance with nothing to show yet isn't worth an
        // (empty) row on screen; wait for text before creating it.
        // Searched from the end, where the line being written is: a phone
        // left listening for days holds thousands of lines.
        val isKnown = stabilizer.line(token.utteranceID) != null
        if (!isKnown && isBlank(token.text)) {
            return
        }
        // "toda. toda. toda." ("thanks") invented window after window on a
        // quiet room: see `SilencePhraseGuard`. Suppressing this token
        // still must not swallow a true final: the words already shown
        // are good, so commit them now instead of leaving the line
        // "still settling" until the stale-commit safety net catches up.
        if (!silencePhraseGuard.admits(token.copy(text = heardText), now(), hasPreview = isKnown)) {
            if (token.isFinal) commitWithoutNewWords(token.utteranceID)
            return
        }
        if (endsReplayOverlapAtLiveSpeech(token)) {
            replayedLines = emptySet()
            replayDedupe = emptyList()
        }
        excludePrivateSpeech(token)
        dropLinesTheReplayRewrites()
        val span = noteSpan(token)
        var enriched = token
        if (token.utteranceID in correctedUtterances) {
            enriched = enriched.copy(speakerClusterID = utteranceClusterAssignments[token.utteranceID])
        } else if (enriched.speakerClusterID == null) {
            val assigned = utteranceClusterAssignments[token.utteranceID]
            if (assigned != null) {
                enriched = enriched.copy(speakerClusterID = assigned)
            } else if (!token.startsNewSpeakerTurn) {
                val voice: Pair<Int, VoicePrint?>? = if (span != null) {
                    if (stabilizer.line(token.utteranceID)?.speakerClusterID == null) heardVoices.voice(span)?.let { it.cluster to it.print } else null
                } else if (!isKnown) {
                    recentSpeechCluster?.takeIf { now() - it.at <= RECENT_SPEECH_CLUSTER_SECONDS }?.let { it.id to it.print }
                } else {
                    null
                }
                if (voice != null) {
                    val (cluster, print) = voice
                    enriched = enriched.copy(speakerClusterID = cluster)
                    if (print != null) keepPrint(print, token.utteranceID)
                    utteranceClusterAssignments[token.utteranceID] = cluster
                }
            }
        }
        enriched = enriched.copy(
            scoredBy = settingsInUse?.let { CaptionConfidence.Scorer(it.engine, it.whisperModelVariant) },
            languageCode = settingsInUse?.languageCode,
        )
        val previously = stabilizer.line(token.utteranceID)
        if (!visibility.enabled && visibility.withheld(token.utteranceID) && previously != null) {
            // Keep the hidden draft as the comparison point through later previews.
            if (!token.isFinal) return
            if (!previously.isSettled && !incoming.isCutOff && span != null && hasReplyAfterReader(span)) {
                val draft = comparableWords(previously.text)
                val words = comparableWords(token.text)
                // A revised private prefix needs two unchanged words at its
                // end. A change at the boundary could belong to either voice.
                val revised = draft.size >= 3 && words.size > draft.size &&
                    (draft.size - 2 until draft.size).all { draft[it].isNotEmpty() && draft[it].equals(words[it], ignoreCase = true) } &&
                    draft.indices.count { !draft[it].equals(words[it], ignoreCase = true) } == 1
                if (draft.isNotEmpty() && words.size > draft.size &&
                    (revised || draft.indices.all { draft[it].equals(words[it], ignoreCase = true) })
                ) {
                    val reply = splitWords(token.text).drop(draft.size).joinToString(" ")
                    enriched = enriched.copy(text = reply, uncertainWords = enriched.uncertainWords.filter { reply.contains(it) })
                    visibility.showReply(token.utteranceID)
                }
            }
        }
        if (previously == null) {
            var previous = incoming.continuesAfterCut
            while (previous != null && !visibility.withheld(previous)) {
                previous = splitSuccessors[previous] ?: break
            }
            cutBeforeKeywordLine = previous?.takeIf { it == keywordLine }
            keywordLine = token.utteranceID
        }
        if (keywordLine == token.utteranceID && (token.startsNewSpeakerTurn || incoming.isCutOff)) cutBeforeKeywordLine = null
        val segment = stabilizer.ingest(enriched)
        acceptLine(segment, previously, countFirst = true, timedFinal = token.isFinal && span != null, cutOff = incoming.isCutOff)
        statsData.hasOpenLine = stabilizer.hasOpenLine
        if (statsData.hasOpenLine && staleLoopIdle) staleWake.trySend(Unit)
        if (!token.isFinal) retryConfirmedSplit(token.utteranceID)
        if (visibility.enabled || visibility.withheld(segment.id)) return
        // A retry can have cut the line just now: the two lines it made are
        // read, not the line as it was before, so the hit lands on the right one.
        val successor = splitSuccessors[token.utteranceID]
        val kept = if (successor != null) stabilizer.line(token.utteranceID) else null
        val rest = if (successor != null) stabilizer.line(successor) else null
        if (kept != null && kept.isCommitted && rest != null) {
            scanForKeywords(withHandFixes(kept))
            scanForKeywords(withHandFixes(rest))
        } else {
            scanForKeywords(withHandFixes(segment))
        }
    }

    private class StopLoop : RuntimeException(null, null, false, false)


    private suspend fun consumeEmbeddings(audioStream: Flow<CapturedChunk>, run: UUID) {
        var buffer = FloatList()
        var speechSamples = 0
        var silentSamples = 0
        var heardSamples = 0L
        var speechFrom: Long? = null
        var speechTo = 0L
        var leadingQuiet = 0
        var edge: EnergyVoiceDetector.Rise? = null
        var followsSpeech = false
        val windowSamples = (EMBEDDING_WINDOW_SECONDS * SAMPLE_RATE).toInt()
        val minimumSpeech = windowSamples * MINIMUM_SPEECH_FRACTION_FOR_EMBEDDING
        try {
            audioStream.collect { captured ->
                if (runID != run) throw StopLoop()
                val chunk = captured.samples
                statsData.audioChunksReceived += 1
                // Exact zeros are what a captured phone sound delivers while nothing plays
                // (a paused video, a quiet stretch of a call): only chunks that stop coming
                // are a failure there, and those still reach the stall check. Each chunk says
                // what it was recorded from: one that waited here through a switch back to
                // the microphone is still phone sound.
                audioWatchdog.heard(chunk, systemInterrupted || captured.playback)
                statsData.audioSecondsReceived += chunk.size.toDouble() / SAMPLE_RATE
                statsData.lastAudioAt = now()

                // Clear and phone calls can arrive with a partial window
                // buffered or whole chunks still waiting for the embedder.
                if (visibility.enabled && (systemInterrupted || heardSamples - buffer.size < visibility.ignoreThrough)) {
                    leadingQuiet = 0
                    edge = null
                    followsSpeech = false
                    if (buffer.size > 0) {
                        buffer = FloatList()
                        speechSamples = 0
                        silentSamples = 0
                        speechFrom = null
                    }
                    if (systemInterrupted || heardSamples < visibility.ignoreThrough) {
                        heardSamples += chunk.size
                        return@collect
                    }
                }
                val isSpeech = embeddingVoiceDetector.isSpeech(chunk)
                statsData.inputLevels.add(embeddingVoiceDetector.lastLevel)
                if (embeddingVoiceDetector.noiseFloor > 0) {
                    statsData.noiseFloorDecibels = (20f * log10(embeddingVoiceDetector.noiseFloor)).toDouble()
                }
                statsData.noiseMarginDecibels = (20f * log10(embeddingVoiceDetector.currentNoiseFloorRatio)).toDouble()
                val onsetFrame = (SAMPLE_RATE / 100).toInt()
                val rise = if (visibility.enabled && isSpeech && buffer.size >= MINIMUM_PARTIAL_SPEECH_SAMPLES &&
                    (leadingQuiet > 0 || heardSamples == buffer.size.toLong())
                ) embeddingVoiceDetector.roomBeforeRise(buffer.size, chunk, onsetFrame, edge) else null
                edge = rise?.takeIf { it.pending }
                if (rise != null && !rise.pending) {
                    leadingQuiet = minOf(windowSamples, leadingQuiet + buffer.size - rise.keep)
                    buffer.keepLast(rise.keep)
                    speechSamples = rise.keep
                    speechFrom = if (rise.keep > 0) heardSamples - rise.keep else null
                    visibility.passed(heardSamples - rise.keep)
                }
                val onset = if (visibility.enabled && isSpeech && speechSamples == 0 && (leadingQuiet > 0 || heardSamples == 0L)) {
                    embeddingVoiceDetector.speechOffset(chunk, onsetFrame, rise?.room ?: embeddingVoiceDetector.threshold)
                } else 0
                if (isSpeech) {
                    lastSpeechAt = now()
                    speechSamples += chunk.size - onset
                    statsData.speechChunks += 1
                    if (speechFrom == null) speechFrom = heardSamples + onset
                    speechTo = heardSamples + chunk.size
                    leadingQuiet = minOf(windowSamples, leadingQuiet + onset)
                }
                heardSamples += chunk.size
                if (visibility.enabled) {
                    visibility.received(heardSamples)
                    // Start the reader check on speech. A pause of a different
                    // length must not change the windows for the same words.
                    if (speechSamples == 0) {
                        leadingQuiet = minOf(windowSamples, leadingQuiet + chunk.size)
                        if (visibility.passed(heardSamples)) releaseCaptions()
                        return@collect
                    }
                }
                buffer.append(if (onset == 0) chunk else chunk.copyOfRange(onset, chunk.size))
                if (isSpeech) silentSamples = 0 else silentSamples += chunk.size
                // Use the full window when it has enough speech. Closing it
                // early can change a match just because the last chunk moved.
                // A short reply still gets a check after 0.3 s of quiet.
                val partialReady = speechSamples >= MINIMUM_PARTIAL_SPEECH_SAMPLES && silentSamples >= PARTIAL_WINDOW_SILENCE_SAMPLES &&
                    (!visibility.enabled || speechSamples < minimumSpeech) &&
                    speechSamples.toDouble() / buffer.size.toDouble() >= MINIMUM_SPEECH_FRACTION_FOR_EMBEDDING
                // A brief pause inside a turn should not push the last
                // syllable into a window of its own. Keep the original
                // timing without feeding the pause to the voice model.
                val afterPause = followsSpeech && leadingQuiet > 0 && leadingQuiet <= minimumSpeech &&
                    speechSamples >= minimumSpeech && buffer.size + leadingQuiet >= windowSamples
                // The last 10 ms may be the first sound of the reader. At an
                // exact cut the next buffer can confirm it without losing a tail.
                val waitForRise = edge != null && buffer.size == windowSamples
                if (waitForRise || (buffer.size < windowSamples && !partialReady && !afterPause)) {
                    if (visibility.enabled && speechSamples >= MINIMUM_PARTIAL_SPEECH_SAMPLES) {
                        // A short reply after a long pause may still have
                        // too little speech for a pending match at Stop.
                        val remaining = maxOf(0, windowSamples - leadingQuiet - buffer.size)
                        if (speechSamples + remaining >= minimumSpeech) {
                            visibility.bufferedSpeech(speechFrom ?: heardSamples, speechTo)
                        } else if (visibility.passed(heardSamples)) releaseCaptions()
                    }
                    return@collect
                }
                // The model takes one fixed window. Keep speech over its
                // right edge for the next match, without moving the clock.
                val extra = if (visibility.enabled && chunk.size <= windowSamples) {
                    maxOf(0, buffer.size - windowSamples)
                } else 0
                edge = null
                val window = buffer.toFloatArray(buffer.size - extra)
                silentSamples = 0
                val tail = if (isSpeech && extra > 0) chunk.copyOfRange(chunk.size - extra, chunk.size) else null
                val boundary = heardSamples - extra
                // The words on the line when this window ended, and when the
                // one before it did: where a second voice began is read from them.
                val openLine = stabilizer.lastUnsettledLine?.takeUnless { visibility.enabled && it.isProvisionalCommit }
                var wordsBefore = 0
                var prefixBefore: List<String> = emptyList()
                if (openLine != null) {
                    if (lineVoices.size > 64) lineVoices.keys.retainAll(setOf(openLine.id))
                    val lineVoice = voiceFor(openLine.id)
                    wordsBefore = lineVoice.boundaryWords
                    prefixBefore = lineVoice.boundaryText
                    lineVoice.boundaryText = comparableWords(incomingText[openLine.id] ?: openLine.text)
                    lineVoice.boundaryWords = wordList(incomingText[openLine.id] ?: openLine.text).size
                }
                val speechFraction = (speechSamples - if (isSpeech) extra else 0).toDouble() / window.size
                buffer = FloatList()
                val speech = AudioSpan(speechFrom ?: boundary, minOf(speechTo, boundary))
                leadingQuiet = 0
                if (tail != null && EnergyVoiceDetector.rms(tail) > embeddingVoiceDetector.threshold) buffer.append(tail)
                speechSamples = buffer.size
                speechFrom = if (speechSamples > 0) boundary else null
                followsSpeech = visibility.enabled && speechFraction >= MINIMUM_SPEECH_FRACTION_FOR_EMBEDDING &&
                    boundary - speechTo < PARTIAL_WINDOW_SILENCE_SAMPLES
                val checkedThrough = heardSamples - speechSamples
                if (visibility.enabled && speechFraction < MINIMUM_SPEECH_FRACTION_FOR_EMBEDDING) {
                    visibility.passed(checkedThrough)
                    if (visibility.pending) releaseCaptions()
                }
                if (speechFraction < MINIMUM_SPEECH_FRACTION_FOR_EMBEDDING) return@collect

                // A few hundred spectrum frames per window: real work, done off
                // the main thread so the caption screen stays smooth while
                // people talk. Chunks arriving meanwhile wait in the stream.
                val embedder = this.embedder
                // The line being written while this audio was heard, taken now:
                // the first embedding loads the model and can take many seconds,
                // and asking afterwards gave the voice to whichever line had
                // started meanwhile, leaving the speaker's own line unnamed.
                val heardDuring = openLine?.id
                // With no line open, the newest line that exists now: lines after
                // it began after this audio was heard.
                val lastBefore = stabilizer.lastLine?.id
                analyzingVoiceRun = run
                voiceBeingRead = heardDuring?.let { VoiceBeingRead(it, WordPlace(wordsBefore, prefixBefore)) }
                if (visibility.enabled) visibility.beginWindow(heardDuring, speech)
                // Pad a mostly quiet CAM++ window with its own speech.
                // Only the model input changes. This is still one vote.
                val voiced = window.size - (boundary - speech.end).toInt()
                val pad = visibility.enabled && embedder.embeddingLength == 512 &&
                    window.size == windowSamples && voiced > 0 && voiced * 2 <= window.size
                val computed = withContext(embedderContext) {
                    if (pad) for (i in voiced until window.size) window[i] = window[i - voiced]
                    embedder.embed(window, SAMPLE_RATE)
                }
                if (analyzingVoiceRun == run) analyzingVoiceRun = null
                if (runID != run) throw StopLoop()
                if (visibility.enabled &&
                    !visibility.endWindow(voiceBeingRead?.line, speech, computed, checkedThrough, now(), clusterer.clusters)
                ) {
                    voiceBeingRead = null
                    return@collect
                }
                // A glitched buffer can make NaNs; one NaN centroid would never
                // match anything again and open a new "speaker" every window.
                if (computed == null || !computed.all { it.isFinite() }) {
                    if (visibility.pending) releaseCaptions()
                    return@collect
                }
                val clusterID = clusterer.assign(computed)
                val opened = clusterer.lastWindowOpened
                val openedByPair = clusterer.lastWindowOpenedByPair
                val doubtful = clusterer.lastWindowDoubtful
                if (opened) {
                    statsData.speakerClustersOpened += 1
                }
                speakerClusters = clusterer.clusters
                val print = VoicePrint(computed, isClear = !doubtful)
                heardVoices.add(clusterID, speech, print)

                val read = voiceBeingRead
                voiceBeingRead = null
                val voice = VoiceWindow(
                    computed, clusterID, opened, openedByPair, doubtful, speech,
                    read?.place ?: WordPlace(wordsBefore, prefixBefore),
                )
                // A line takes only a voice heard in its own audio. An open
                // line's audio may not have been reported that far yet.
                var saidOn = read?.line
                val reported = saidOn?.let { lineSpans[it] }
                if (saidOn != null && reported != null && !reported.holds(speech)) {
                    if (speech.end > reported.end && stabilizer.line(saidOn)?.isSettled == false) {
                        awaitAudio(saidOn, voice)
                        if (visibility.pending) releaseCaptions()
                        return@collect
                    }
                    saidOn = null
                }
                if (saidOn == null) {
                    // Heard before any line was open. A line that opened while
                    // the embedding ran, and has no speaker yet, takes this
                    // voice (the earliest such line); a slow first embedding
                    // used to leave a short first line unnamed. Otherwise the
                    // line about to start takes it. A window an open line
                    // claimed is that line's speaker, not the next one's;
                    // passing it on named a short reply by someone else after
                    // the person asking.
                    val openedLine = lineAwaiting(speech) ?: lineOpenedAfter(lastBefore)
                    if (openedLine != null) {
                        hearOnOpenLine(computed, clusterID, openedLine.id, 0, emptyList(), opened, openedByPair, doubtful)
                        lineVoices[openedLine.id]?.claimedLate = true
                        recentSpeechCluster = null
                    } else {
                        val lineBefore = lastBefore?.let { id -> segments.lastOrNull { it.id == id } }
                        recentSpeechCluster = RecentSpeechCluster(clusterID, now(), if (lineBefore?.speakerClusterID == clusterID) null else print)
                    }
                    if (visibility.pending) releaseCaptions()
                    return@collect
                }
                hearOnOpenLine(voice, saidOn)
                if (visibility.pending) releaseCaptions()
            }
        } catch (_: StopLoop) {
            return
        }
    }

    /**
     * The earliest line after [lastBefore] with no speaker yet and no word
     * on where its audio was (see [lineAwaiting] for those). Looks from
     * the end, where new lines are. When [lastBefore] is no longer in the
     * list (a replay dropped it), nothing is claimed: the voice then waits
     * for the line about to start, as before.
     */
    private fun lineOpenedAfter(lastBefore: UUID?): TranscriptSegment? {
        if (visibility.enabled && stabilizer.lastLine?.id == lastBefore) return null
        val lines = if (visibility.enabled) stabilizer.segments else segments
        var start = 0
        if (lastBefore != null) {
            val index = lines.indexOfLast { it.id == lastBefore }
            if (index < 0) return null
            start = index + 1
        }
        for (i in start until lines.size) {
            val line = lines[i]
            if (line.speakerClusterID == null && utteranceClusterAssignments[line.id] == null &&
                line.id !in correctedUtterances && line.id !in lineSpans
            ) {
                return line
            }
        }
        return null
    }

    private fun wordList(text: String): List<String> = text.trim().split(WHITESPACE).filter { it.isNotEmpty() }

    private fun wordsFrom(text: String, from: Int): String = wordList(text).drop(from).joinToString(" ")

    /**
     * A window heard while [line] was being written. A line's speaker is the
     * voice heard over most of it, not the last one. A window of another
     * voice starts a run; heard in two windows in a row (or opened as a new
     * speaker by two agreeing windows) the person is confirmed: the words
     * said before the run began stay with the first person and the rest
     * becomes a line of its own. One stray window changes nothing, and a
     * doubtful window is never a window of the other voice.
     */
    private fun hearOnOpenLine(
        embedding: FloatArray,
        cluster: Int,
        line: UUID,
        wordsBefore: Int,
        prefixBefore: List<String>,
        opened: Boolean,
        openedByPair: Boolean,
        doubtful: Boolean,
        wordless: Boolean = false,
    ) {
        val voice = voiceFor(line)
        if (voice.claimedLate && !doubtful) {
            voice.claimedLate = false
            val heard = voice.speaker
            if (heard != null && heard != cluster && line !in correctedUtterances) {
                voice.speaker = cluster
                voice.windows.clear()
                voice.windows[cluster] = 1
                voice.suspectStart = null
                voice.suspectCluster = null
                voice.suspectWindows = 0
                voice.suspectEmbedding = null
                voice.suspectKnown = false
                voice.suspectPrefix = emptyList()
                voice.confirmedCluster = null
                voice.confirmedStart = 0
                giveVoice(embedding, cluster, line)
                return
            }
        }
        voice.windows[cluster] = (voice.windows[cluster] ?: 0) + 1
        if (!doubtful) voice.clearPrints[cluster] = embedding
        if (wordless && cluster != voice.speaker) {
            voice.wordless[cluster] = (voice.wordless[cluster] ?: 0) + 1
            voice.wordlessFrom = wordsBefore
        }
        if (line in correctedUtterances) {
            giveVoice(embedding, cluster, line, isClear = !doubtful)
            return
        }
        val speaker = voice.speaker
        if (speaker == null || speaker == cluster) {
            if (doubtful) {
                if (voice.suspectStart == null) {
                    voice.suspectStart = wordsBefore
                    voice.suspectPrefix = prefixBefore
                }
                if (voice.confirmedCluster == null) {
                    voice.suspectCluster = null
                    voice.suspectWindows = 0
                }
            } else {
                voice.suspectStart = null
                voice.suspectCluster = null
                voice.suspectWindows = 0
                voice.confirmedCluster = null
                voice.suspectEmbedding = null
            }
            if (voice.speaker == null) voice.speaker = cluster
            giveVoice(embedding, cluster, line, isClear = !doubtful)
            return
        }
        // Once a change is confirmed and waiting for the engine's words, a window
        // of any other voice is only counted: the voice kept for the new line
        // must be one heard for the confirmed person.
        val waitingFor = voice.confirmedCluster
        if (waitingFor != null && cluster != waitingFor) return
        if (voice.suspectStart == null) {
            voice.suspectStart = wordsBefore
            voice.suspectPrefix = prefixBefore
        }
        if (doubtful && voice.confirmedCluster == null) {
            voice.suspectCluster = null
            voice.suspectWindows = 0
            return
        }
        voice.suspectEmbedding = embedding
        if (voice.suspectCluster == cluster) {
            voice.suspectWindows += 1
        } else {
            // Another voice starting its own run (B, then C) takes the boundary
            // from its first window; two agreeing windows keep the earlier one.
            if (voice.suspectCluster != null && !openedByPair) {
                voice.suspectStart = wordsBefore
                voice.suspectPrefix = prefixBefore
            }
            voice.suspectCluster = cluster
            voice.suspectWindows = 1
            voice.suspectKnown = !opened
        }
        if (openedByPair || voice.suspectWindows >= WINDOWS_TO_CONFIRM_SPEAKER_CHANGE) {
            voice.confirmedCluster = cluster
            voice.confirmedStart = voice.suspectStart ?: wordsBefore
        }
        val confirmed = voice.confirmedCluster
        if (confirmed != null && trySplit(line, voice.confirmedStart, confirmed, embedding, voice)) return
        val votes = votes(voice, line)
        if (voice.confirmedCluster == null && (votes[cluster] ?: 0) > (votes[speaker] ?: 0)) {
            voice.speaker = cluster
            giveVoice(embedding, cluster, line)
        }
    }

    /**
     * The windows that count toward a line's speaker: a voice with no words
     * of its own on the line takes none of them.
     */
    private fun votes(voice: LineVoice, line: UUID): Map<Int, Int> {
        val written = wordList(incomingText[line] ?: stabilizer.line(line)?.text.orEmpty()).size
        if (written > voice.wordlessFrom) return voice.windows
        return voice.windows.mapValues { it.value - (voice.wordless[it.key] ?: 0) }
    }

    /** The engine sent more words for a line whose change of speaker is confirmed: try the cut again. */
    private fun retryConfirmedSplit(line: UUID) {
        val voice = lineVoices[line] ?: return
        val confirmed = voice.confirmedCluster ?: return
        val embedding = voice.suspectEmbedding ?: return
        if (line in correctedUtterances) return
        trySplit(line, voice.confirmedStart, confirmed, embedding, voice)
    }

    /**
     * The engine is ending the line: one window of another voice already
     * known, that no window of the first person has answered since, is a
     * short reply, too short for two windows. Splits on it now, before the
     * final reaches the line. A voice never heard before still needs two.
     */
    private fun splitOnEndOfLine(engineID: UUID) {
        val line = lineSplits[engineID]?.target ?: engineID
        val voice = lineVoices[line] ?: return
        if (line in correctedUtterances) return
        val embedding = voice.suspectEmbedding ?: return
        if (voice.confirmedCluster != null) {
            retryConfirmedSplit(line)
            val still = lineVoices[line] ?: return
            val votes = votes(still, line)
            val top = votes.maxByOrNull { it.value } ?: return
            if (top.key != still.speaker && top.value > (votes[still.speaker ?: -1] ?: 0)) {
                still.speaker = top.key
                giveVoice(still.clearPrints[top.key] ?: embedding.takeIf { top.key == still.confirmedCluster }, top.key, line)
            }
            return
        }
        val speaker = voice.speaker ?: return
        val start = voice.suspectStart ?: return
        val cluster = voice.suspectCluster ?: return
        if (!voice.suspectKnown || cluster == speaker || start <= 0) return
        trySplit(line, start, cluster, embedding, voice)
    }

    /**
     * Where the [count] words heard earlier ([prefix]) end in the line's words
     * now (a revised "can not" / "cannot" moves the count). Null when they
     * reach the end of the line.
     */
    private fun alignedPosition(count: Int, prefix: List<String>, engineWords: List<String>): Int? {
        if (prefix.isEmpty()) return count
        val current = engineWords.joinToString(" ")
        val aligned = wordsAfterOrNull(current, prefix, speakerBoundary = true)
        val rest = (if (aligned != null) aligned.first else wordsAfterUnmatched(current, prefix)) ?: return null
        val position = engineWords.size - wordList(rest).size
        return if (position <= 0) count else position
    }

    /**
     * Moves the words from [start] (engine words) on to a new line of voice
     * [cluster]. With nothing said before that point the whole line is that
     * voice's. False when the line can't be split yet: the engine has not
     * written words past [start], the engine is the cloud (which finishes a
     * sentence as one line per speaker itself), or the screen was cleared
     * mid-line.
     */
    private fun trySplit(line: UUID, start: Int, cluster: Int, embedding: FloatArray, voice: LineVoice): Boolean {
        if (settingsInUse?.engine == TranscriptionEngineKind.Cloud) return false
        if (start == 0) {
            voice.speaker = cluster
            voice.confirmedCluster = null
            voice.suspectStart = null
            voice.suspectCluster = null
            voice.suspectWindows = 0
            giveVoice(embedding, cluster, line)
            return true
        }
        // A late voice result must not give discarded words a fresh caption ID.
        if (discardedLine(line)) return false
        val engineID = lineSplitOwners[line] ?: line
        if (clearedUtterances[engineID] != null || clearedUtterances[line] != null) return false
        val shown = stabilizer.line(line) ?: return false
        val engineText = incomingText[line]
        val engineWords = wordList(engineText ?: shown.text)
        // Aligned to the end of the line: the first person's words are all
        // there is yet; wait for more.
        val cut = alignedPosition(start, voice.suspectPrefix, engineWords) ?: return false
        if (cut >= engineWords.size) return false
        // The line shows the engine's words after the saved fixes, which can
        // add or remove words: the cut is counted in the engine's words.
        val fixes = settingsInUse?.wordFixes.orEmpty()
        val shownCut = if (engineText != null && fixes.isNotEmpty()) {
            wordList(WordFixes.apply(fixes, engineWords.take(cut).joinToString(" "))).size
        } else {
            cut
        }
        val shownWords = wordList(shown.text)
        if (shownWords.size <= shownCut) return false
        val tailID = UUID.randomUUID()
        val sent = comparableWords(engineWords.joinToString(" "))
        val (head, tail) = stabilizer.split(
            line,
            shownWords.take(shownCut).joinToString(" "),
            tailID,
            shownWords.drop(shownCut).joinToString(" "),
            allowFinished = true,
        ) ?: return false
        splitHandEdit(head, tail)
        onLineSplit?.invoke(line, tailID)
        // The engine's final may have come while the second voice was still being
        // measured: both parts are then finished and nothing more is routed.
        val alreadyFinished = shown.isSettled
        val spoken = (lineSplits[engineID]?.spoken ?: emptyList()) + sent.take(cut)
        if (lineSplits.size > MAX_SPLIT_ROUTES) {
            // Only routes whose later line is settled can no longer be written to.
            // A line missing after a screen clear is still written to by its
            // engine sentence: that route stays until the final.
            val over = lineSplits.filter { (id, route) -> id != engineID && stabilizer.line(route.target)?.isSettled == true }.keys
            over.forEach { lineSplitOwners.remove(lineSplits.remove(it)?.target) }
        }
        lineSplitOwners.remove(line)
        if (!alreadyFinished) {
            lineSplits[engineID] = LineSplit(
                tailID, spoken, (lineSplits[engineID]?.parts ?: emptyList()) + tailID, sent.drop(cut),
                (lineSplits[engineID]?.cuts ?: emptyList()) + spoken.size,
            )
            lineSplitOwners[tailID] = engineID
            utteranceFirstHeard[engineID]?.let { utteranceFirstHeard[tailID] = it }
            if (engineText != null) incomingText[tailID] = engineWords.drop(cut).joinToString(" ")
        }
        if (splitSuccessors.size > 32) splitSuccessors.clear()
        splitSuccessors[line] = tailID
        if (keywordLine == line) keywordLine = tailID
        // The first part keeps the speaker shown on screen, which the voice
        // analysis changes without touching the stabilizer's copy.
        val shownSpeaker = segments.lastOrNull { it.id == line }?.speakerClusterID
        val keptHead = if (shownSpeaker != null) head.copy(speakerClusterID = shownSpeaker) else head
        if (visibility.enabled) {
            val count = if (voice.confirmedCluster != null) maxOf(2, voice.suspectWindows) else 1
            visibility.split(line, tailID, count)
        }
        acceptLine(keptHead, shown)
        acceptLine(tail, null)
        // The line said a saved word before it was cut: both halves follow
        // what they say now, and the second does not ring for it again.
        if (!visibility.enabled && !visibility.withheld(line)) {
            val alreadyAlerted = ArrayList<KeywordMatch>()
            keywordHits = keywordHits.map { hit ->
                if (hit.segmentID != line || hit.match.wordIndex < shownCut) {
                    hit
                } else {
                    val moved = hit.match.copy(wordIndex = hit.match.wordIndex - shownCut)
                    alreadyAlerted.add(moved)
                    hit.copy(segmentID = tailID, match = moved)
                }
            }
            keywordDeduplicator.newMatches(tailID, alreadyAlerted)
            scanForKeywords(withHandFixes(head))
            scanForKeywords(withHandFixes(tail))
        }
        lineVoices.remove(line)
        lineVoices[tailID] = LineVoice(tailID).also {
            it.windows[cluster] = maxOf(1, voice.suspectWindows)
            it.clearPrints[cluster] = embedding
            it.speaker = cluster
            it.boundaryWords = engineWords.size - cut
            it.boundaryText = comparableWords(engineWords.drop(cut).joinToString(" "))
        }
        giveVoice(embedding, cluster, tailID)
        lineSpans[line]?.let { setSpan(it, tailID) }
        moveAwaitedVoices(line, tailID, cut, engineWords, voiceFor(tailID))
        voiceBeingRead?.takeIf { it.line == line }?.let {
            voiceBeingRead = VoiceBeingRead(tailID, moved(it.place, cut, engineWords, voiceFor(tailID)))
        }
        statsData.hasOpenLine = stabilizer.hasOpenLine
        return true
    }

    /**
     * Keeps the newest voice print of a line. A doubtful window never
     * replaces a clear one: it can be the next person starting to talk. Nor
     * does any window once the person said whose line it is.
     */
    private fun keepPrint(print: VoicePrint, line: UUID) {
        if (utteranceEmbeddings[line]?.isClear == true && (!print.isClear || line in correctedUtterances)) return
        if (utteranceEmbeddings.put(line, print) == null) {
            utteranceEmbeddingOrder.addLast(line)
            if (utteranceEmbeddingOrder.size > UTTERANCE_EMBEDDING_LIMIT) {
                val evicted = utteranceEmbeddingOrder.removeFirst()
                utteranceEmbeddings.remove(evicted)
                utteranceClusterAssignments.remove(evicted)
            }
        }
    }

    /**
     * [embedding] is null when none of [clusterID]'s own windows was clear:
     * the print of the voice the line had before is not theirs either.
     */
    private fun giveVoice(embedding: FloatArray?, clusterID: Int, line: UUID, isClear: Boolean = true) {
        if (embedding != null) {
            keepPrint(VoicePrint(embedding, isClear), line)
        } else if (utteranceEmbeddings.remove(line) != null) {
            utteranceEmbeddingOrder.remove(line)
        }
        // A line the person moved to someone else stays there.
        if (line in correctedUtterances) return
        utteranceClusterAssignments[line] = clusterID
        // Writing an unchanged value still tells every observer the
        // transcript changed and redraws the caption list, every 1.5 s
        // of speech; only write when the speaker actually changed.
        val index = segments.indexOfLast { it.id == line }
        if (index >= 0 && segments[index].speakerClusterID != clusterID) {
            setSegment(index, segments[index].copy(speakerClusterID = clusterID))
            onCaptionsChanged?.invoke()
        }
    }

    /**
     * Counts a line the first time it finishes. One finished on the guess
     * that the engine went quiet (`CaptionStabilizer.commitStale`) can
     * finish again, by the engine's own late final or after reopening:
     * still one line, but its words may have changed since it was read
     * out, so [committedLineCount] moves for `CaptionAnnouncer` to
     * look at it again. That used to wait for the next line to finish.
     */
    private fun noteFinished(segment: TranscriptSegment, previously: TranscriptSegment?) {
        if (!segment.isCommitted) return
        if (previously != null && previously.isCommitted && (previously.isSettled || !segment.isSettled)) return
        if (previously != null && (previously.isCommitted || previously.isProvisionalCommit)) {
            committedLineCount += 1
        } else {
            statsData.segmentsCommitted += 1
            committedLineCount += 1
        }
    }

    private fun acceptLine(
        line: TranscriptSegment,
        previous: TranscriptSegment? = segments.lastOrNull { it.id == line.id },
        countFirst: Boolean = false,
        timedFinal: Boolean = false,
        cutOff: Boolean = false,
    ) {
        if (visibility.withheld(line.id)) return
        if (visibility.enabled) {
            // When the backup joins an already shown prefix to a reply,
            // the prefix's speaker cannot identify the remaining words.
            val span = lineSpans[line.id]
            val floor = replayVoiceStart
            val speech = if (line.id == replayVoiceLine && span != null && floor != null) {
                AudioSpan(maxOf(span.start, floor), span.end)
            } else span
            visibility.offer(line, speech, recentAudio.totalAppended - sessionAudioStart, now(), timedFinal = timedFinal, cutOff = cutOff)
            return
        }
        if (countFirst) noteFinished(line, previous)
        upsert(line)
        if (!countFirst) noteFinished(line, previous)
    }

    // A split can have the parent's audio timing before it gets its own final.
    private fun discardedLine(id: UUID, span: AudioSpan? = null): Boolean =
        discardedThrough > 0 && (span?.start ?: lineSpans[id]?.start ?: 0L) < discardedThrough

    private fun releaseCaptions(timestamp: Double = now(), ending: Boolean = false) {
        visibility.release(timestamp, ending, { segments }, ::discardedLine, { handFixes[it.id]?.reading ?: it.text }) { raw ->
            val speaker = utteranceClusterAssignments[raw.id] ?: raw.speakerClusterID
            val line = if (speaker == raw.speakerClusterID) raw else raw.copy(speakerClusterID = speaker)
            noteFinished(line, segments.lastOrNull { it.id == line.id })
            upsert(line)
            scanForKeywords(withHandFixes(line))
        }
        val deadline = visibility.deadline
        if (deadline == null || ending) {
            voiceDeadline?.cancel()
            voiceDeadline = null
        } else if (voiceDeadline == null) {
            voiceDeadline = scope.launch {
                delay((deadline - timestamp).coerceAtLeast(0.001).seconds)
                voiceDeadline = null
                releaseCaptions(maxOf(now(), deadline))
            }
        }
    }

    private fun resetVisibility() {
        voiceDeadline?.cancel()
        voiceDeadline = null
        visibility.clear()
    }

    private fun setSegment(index: Int, segment: TranscriptSegment) {
        shownLines = shownLines.replacing(index, segment)
    }

    // The old ID now names only the first speaker. Re-anchor a single
    // changed word only if the two readings still reconstruct the edit.
    private fun splitHandEdit(head: TranscriptSegment, tail: TranscriptSegment) {
        val edits = handFixes.remove(head.id) ?: return
        val reading = head.text + " " + tail.text
        if (reading != edits.reading) return
        val corrected = edits.replay(reading)
        val heard = WordFixes.wordsOf(reading)
        val written = WordFixes.wordsOf(corrected)
        if (heard.size != written.size) return
        val index = heard.indices.singleOrNull { heard[it] != written[it] } ?: return
        val cut = WordFixes.wordsOf(head.text).size
        val part = if (index < cut) head else tail
        val local = if (index < cut) index else index - cut
        val moved = WordFixes.HandEdits(part.text)
        val text = moved.correct(WordFix(heard[index], written[index], local..local), part.text)
        val joined = if (index < cut) text + " " + tail.text else head.text + " " + text
        if (joined == corrected) handFixes[part.id] = moved
    }

    private fun withHandFixes(segment: TranscriptSegment, remember: Boolean = false): TranscriptSegment {
        val fixes = handFixes[segment.id] ?: return segment
        if (remember) fixes.reading = segment.text
        return segment.copy(text = fixes.replay(segment.text))
    }

    private fun upsert(shown: TranscriptSegment) {
        val segment = withHandFixes(shown, remember = true)
        val index = segments.indexOfLast { it.id == segment.id }
        if (index >= 0) {
            // The voice analysis and the person name the speaker on the shown
            // line only; the stabilizer's copy, committed after a pause,
            // has none or the one from before, and put that one back.
            val speaker = utteranceClusterAssignments[segment.id] ?: segments[index].speakerClusterID ?: segment.speakerClusterID
            val merged = if (speaker == segment.speakerClusterID) segment else segment.copy(speakerClusterID = speaker)
            // Every write draws the caption list again, and a line being
            // written is read again several times a second.
            if (!segments[index].readsTheSame(merged)) setSegment(index, merged)
        } else {
            shownLines = shownLines.adding(segment)
        }
        onCaptionsChanged?.invoke()
    }

    // endregion

    // region Plumbing

    /**
     * Applies a new hint list to the running engine (and remembers it for
     * the next start) without restarting; a name added mid-conversation
     * should help from the next sentence on.
     */
    suspend fun setVocabulary(terms: List<String>) {
        val cleaned = VocabularyHints.normalized(terms)
        settingsInUse?.vocabulary = cleaned
        coveredSettings?.vocabulary = cleaned
        val engine = currentEngine
        if (engine == null || !(phase.isListening || phase == PipelinePhase.Paused)) return
        engine.setVocabulary(primedVocabulary(cleaned))
    }

    /** A word fixed by hand on a finished line (an open one would be written back by the engine): the shown line changes, so saves and redraws carry the new words. */
    fun replaceText(id: UUID, text: String): Boolean {
        val index = segments.indexOfLast { it.id == id }
        if (index < 0 || !segments[index].isCommitted) return false
        setSegment(index, segments[index].copy(text = text))
        keywordHitSegmentIDs = if (keywordMatcher.matches(text).isEmpty()) keywordHitSegmentIDs - id else keywordHitSegmentIDs + id
        onCaptionsChanged?.invoke()
        return true
    }

    /**
     * Lines put in place as if they had been heard, as the iPhone's
     * `seedForScreenshots` does, for the screen tour and the caption
     * screen's device tests: a line only drawn on the screen can't take a
     * fix the way a heard one does. Nothing else is told, so whatever the
     * caller already shows stays.
     */
    fun seedLinesForScreenshots(lines: List<TranscriptSegment>) {
        shownLines = ChunkedList.of(lines)
        committedLineCount = lines.count { it.isCommitted }
    }

    /**
     * Fixes one word of a finished line by hand. The line is read as it is
     * now, the fix is kept for it when the engine rewrites the line later,
     * and the keyword highlight follows the new text. Null when the line is
     * gone or still being heard, or when the fix changed nothing in it: the
     * engine can rewrite the line under an open Fix a word, and History asks
     * from another thread, so only this step can tell whether the fix took.
     * The iPhone's `correctWord` answers the same way.
     */
    fun correctWord(id: UUID, fix: WordFix): String? {
        val index = segments.indexOfLast { it.id == id }
        if (index < 0 || !segments[index].isCommitted) return null
        val current = segments[index].text
        val edits = handFixes[id] ?: WordFixes.HandEdits(current)
        val text = edits.correct(fix, current)
        if (text == current) return null
        if (edits.isEmpty) handFixes.remove(id) else handFixes[id] = edits
        setSegment(index, segments[index].copy(text = text))
        keywordHitSegmentIDs = if (keywordMatcher.matches(text).isEmpty()) keywordHitSegmentIDs - id else keywordHitSegmentIDs + id
        onCaptionsChanged?.invoke()
        return text
    }

    fun setWordFixes(fixes: List<WordFix>) {
        val cleaned = WordFixes.normalized(fixes)
        settingsInUse?.wordFixes = cleaned
        coveredSettings?.wordFixes = cleaned
    }

    /**
     * The engine hint list actually sent, merging in every enabled
     * keyword alert's phrase (see `VocabularyHints.combining`): the
     * alert list changing (a word added, removed or toggled) also needs
     * this to be resent, not just the plain vocabulary list changing.
     */
    private fun primedVocabulary(userVocabulary: List<String>): List<String> =
        VocabularyHints.combining(userVocabulary, keywordMatcher.alerts).also(silencePhraseGuard::setListedWords)

    private fun trackDownload(progress: EnginePreparationProgress, time: Double) {
        downloadQuiet?.cancel()
        val fraction = progress.fraction
        if (progress.stage != EnginePreparationProgress.Stage.DownloadingModel || fraction == null) {
            downloadEstimator.reset()
            downloadSecondsRemaining = null
            return
        }
        networkReturnReset.noteDownload(fraction)
        downloadEstimator.record(fraction, time)
        downloadSecondsRemaining = downloadEstimator.secondsRemaining()
        if (downloadSecondsRemaining == null) return
        val quiet = downloadEstimator.quietLimit(downloadQuietSeconds, downloadQuietGaps)
        downloadQuiet = scope.launch {
            delay(quiet.seconds)
            if (!isActive) return@launch
            downloadSecondsRemaining = null
        }
    }

    private fun reusableEngine(key: String): TranscriptionEngine? {
        val engine = engineCache[key] ?: return null
        if (engine is HomeServerEngine && !engine.hasCurrentCode()) {
            engineCache.remove(key)
            engine.release()
            return null
        }
        return engine
    }

    private fun cachedEngine(settings: AppSettings): TranscriptionEngine {
        val key = engineCacheKey(settings)
        // Only the engine in use is kept. A Whisper engine holds its loaded
        // model, hundreds of megabytes to 3 GB; every model tried once in
        // the model list used to stay loaded for as long as the app ran,
        // until the system ended the app for using too much memory. Going back to
        // an earlier one loads it again, which takes seconds; restarts and
        // retries on the same settings still reuse it.
        val cached = reusableEngine(key)
        if (cached != null) {
            dropEngines(keeping = cached)
            engineCache[key] = cached
            return cached
        }
        dropEngines()
        val engine = engineFactory(settings)
        engineCache[key] = engine
        return engine
    }

    /**
     * Empties the cache, telling each engine let go to give its model back
     * (see `TranscriptionEngine.release`): on the iPhone the last reference
     * to an engine frees its model, on Android nothing does but this.
     */
    private fun dropEngines(keeping: TranscriptionEngine? = null) {
        val dropped = engineCache.values.filter { it !== keeping }
        engineCache.clear()
        dropped.forEach { it.release() }
    }

    /**
     * Whether the phone's own model is already installed to take over from
     * the cloud (see [CloudCover]); never while it is the one covering.
     */
    private suspend fun phoneModelCanCover(): Boolean {
        val settings = settingsInUse ?: return false
        if (settings.engine != TranscriptionEngineKind.Cloud || isCoveringForCloud) return false
        val onPhone = settings.copy()
        onPhone.engine = TranscriptionEngineKind.WhisperKit
        if (probeEngine(onPhone).hasModelOnPhone()) return true
        if (settings.homeServerAddress.isBlank()) return false
        val home = settings.copy()
        home.engine = TranscriptionEngineKind.HomeServer
        val key = engineCacheKey(home)
        val until = homeSilentUntil[key]
        if (until != null && now() < until) return false
        val answers = probeEngine(home).checkAvailability(home.languageCode) == EngineAvailability.Available
        if (answers) homeSilentUntil.remove(key) else homeSilentUntil[key] = now() + HOME_SILENT_SECONDS
        return answers
    }

    // A home computer that did not answer the hand-over check is not asked
    // again on every cloud timeout for this long: away from home each check
    // can wait for its own timeout, on top of the request's.
    private val homeSilentUntil = HashMap<String, Double>()

    /**
     * For asking the home computer or the cloud whether it answers again
     * while the phone covers for it. Their engines are light, so one is
     * kept beside the phone's loaded model: going through [cachedEngine]
     * threw that model out at every check, and the next pause or resume
     * loaded it all over again.
     */
    private fun probeEngine(settings: AppSettings): TranscriptionEngine {
        val key = engineCacheKey(settings)
        reusableEngine(key)?.let { return it }
        val engine = engineFactory(settings)
        engineCache[key] = engine
        return engine
    }

    // The phone's model is the spoken language's own file on Android, not
    // the variant as on the iPhone: switching to a language with another
    // file kept captioning with the old language's model, or downloaded it.
    private fun engineCacheKey(settings: AppSettings): String =
        "${settings.engine.rawValue}|${settings.whisperModelVariant}|${settings.allowServerFallbackForAppleSpeech}|" +
            "${settings.cloudProvider.rawValue}|${settings.chosenCloudModel}|${settings.homeServerAddress}|${settings.homeServerCertificatePin}|${settings.homeServerCodeId}|${settings.homeServerBeam}|" +
            settings.phoneModel.file

    /**
     * A tap that stopped delivering (see `AudioStallWatchdog`) becomes a
     * visible failure, which automatic recovery answers with a fresh
     * audio engine: the same thing a manual stop and start would do.
     */
    private fun checkAudioIsArriving(elapsedTicks: Int = 1) {
        if (!phase.isListening && !(connectionPendingRun != null && connectionPendingRun == runID)) return
        val stalled = audioWatchdog.tick(
            statsData.audioChunksReceived,
            systemInterrupted,
            elapsedTicks,
        )
        // Chunks that are all exact zeros (a Bluetooth or USB microphone
        // that is not routed, a blocked microphone on older Android) count
        // as arriving above, yet carry nothing; the recovery limits stop a
        // microphone that stays silent from restarting for ever. The silence is
        // counted from the microphone's own chunks; ones still waiting when the
        // recorder moved to the phone's sound say nothing about what records now.
        val silent = !stalled && !systemInterrupted && !audio.capturingPlayback && audioWatchdog.isSilent
        if (!stalled && !silent) return
        // Before Android 10 a call turns the recording to zeros without a
        // word: asked, the capture reports it as the call, and captions come
        // back when it ends instead of after retries of up to five minutes.
        if (silent && audio.silenceIsCall()) return
        statsData.audioStalls += 1
        logEvent(PipelineEvent.Kind.MicrophoneStalled)
        val reason = if (stalled) "no audio from the microphone for ${audioWatchdog.stallSeconds.toInt()} s"
        else "the microphone delivered only silence for ${audioWatchdog.silenceSeconds.toInt()} s"
        fail(PipelineFailure.Kind.AudioSessionFailed, reason, inputName = countPickFailure())
    }

    /**
     * The phone's model says "loading" once and nothing more until it is
     * ready. A load the system turned into a set-up of minutes (it had thrown the
     * compiled copy away) said "just a moment" for all of them.
     * The same for a start waiting on an earlier load, which says nothing
     * more either (a model changed during a set-up of minutes).
     */
    /**
     * A start waiting for a preparation it didn't begin shows what is
     * really happening (the rest of a download, a first set-up) instead of
     * "loading" for as long as it takes. False when no start waits on
     * screen.
     */
    private fun showToWaitingStart(progress: EnginePreparationProgress): Boolean {
        val waiting = waitingShown ?: return false
        if (phase != PipelinePhase.PreparingEngine(waiting)) return false
        val time = now()
        if (!progress.isNews(waiting, progressShownAt, time)) return true
        progressShownAt = time
        waitingShown = progress
        phase = PipelinePhase.PreparingEngine(progress)
        trackDownload(progress, time)
        return true
    }

    private suspend fun sayWaitIsSlow(waiter: UUID) {
        slowLoadWait()
        val current = waitingShown
        if (!currentCoroutineContext().isActive || newestWaitingStart != waiter || current == null) return
        if (phase != PipelinePhase.PreparingEngine(current) ||
            current.stage != EnginePreparationProgress.Stage.LoadingModel || current.isFirstTime || current.isTakingLong
        ) {
            return
        }
        val shown = current.copy(isTakingLong = true)
        waitingShown = shown
        phase = PipelinePhase.PreparingEngine(shown)
    }

    private suspend fun sayLoadIsSlow(run: UUID) {
        slowLoadWait()
        val current = phase
        if (!currentCoroutineContext().isActive || runID != run || current !is PipelinePhase.PreparingEngine) return
        val shown = current.progress
        if (shown.stage != EnginePreparationProgress.Stage.LoadingModel || shown.isFirstTime || shown.isTakingLong) return
        phase = PipelinePhase.PreparingEngine(shown.copy(isTakingLong = true))
    }

    private fun captureLost(run: UUID) {
        if (runID != run || !(phase.isListening || earlyCaptureRun == run || connectionPendingRun == run)) return
        if (systemInterrupted && earlyCaptureRun != run) return
        statsData.audioStalls += 1
        logEvent(PipelineEvent.Kind.MicrophoneStalled)
        fail(PipelineFailure.Kind.AudioSessionFailed, "the microphone never settled after it changed", inputName = countPickFailure())
    }

    private fun fail(
        kind: PipelineFailure.Kind,
        detail: String,
        engineUnavailability: EngineUnavailability? = null,
        inputName: String? = null,
    ) {
        tearDownSession()
        val failure = PipelineFailure(kind, detail, engineUnavailability, inputName)
        val onPhone = settingsInUse?.let { CloudCover.phoneSettings(it, failure) }
        // Set before the phase: whoever reacts to the failure looks before
        // the cover has had a turn to start.
        val reportsAtFailure = connectionReports
        pendingCover = if (onPhone == null) null else failure
        val retryIn = if (onPhone == null) lineUpRetry(failure) else null
        phase = PipelinePhase.Failed(failure)
        logEvent(PipelineEvent.Kind.Failed(failure))
        if (onPhone != null) {
            scope.launch { coverForCloud(onPhone, failure, reportsAtFailure) }
            return
        }
        startRetry(failure, retryIn)
    }

    /**
     * The cover for [failure] started or won't: if captions are still
     * stopped by it, whoever decided they are coming back looks again.
     */
    private fun coverSettled(failure: PipelineFailure) {
        if (pendingCover != failure) return
        pendingCover = null
        val current = phase
        if (current is PipelinePhase.Failed && current.reason == failure) onPhaseChange?.invoke(current)
    }

    /**
     * See [isCoveringForCloud]. Only a model that is already on the phone
     * takes over: a surprise download of hundreds of megabytes is not a
     * fair way to find out the cloud stopped.
     */
    private suspend fun coverForCloud(
        phoneSettings: AppSettings,
        failure: PipelineFailure,
        reportsAtFailure: Int,
        retryIfNotCovered: Boolean = true,
    ) {
        var settings = phoneSettings
        try {
            // Someone may have stopped, retried or restarted captions since
            // the failure; then the engine cache is theirs to fill, not ours.
            val before = phase
            if (before !is PipelinePhase.Failed || before.reason != failure) return
            val engine = cachedEngine(settings)
            var needsDownload = !engine.hasModelOnPhone()
            val current = phase
            if (current !is PipelinePhase.Failed || current.reason != failure) return
            if (needsDownload) {
                val home = homeComputerCover(settings, failure, settingsInUse)
                val still = phase
                if (still !is PipelinePhase.Failed || still.reason != failure) return
                // The phone's model may have finished downloading during the
                // check, whatever it answered: it keeps its place first.
                val phoneReady = engine.hasModelOnPhone()
                val last = phase
                if (last !is PipelinePhase.Failed || last.reason != failure) return
                if (phoneReady) {
                    needsDownload = false
                } else if (home != null) {
                    settings = home
                    needsDownload = false
                }
            }
            // Read again after the check: a name added or a microphone picked
            // during it reached the active settings, not the copy made before
            // it. A different model picked meanwhile is not the one checked.
            val onPhone = (settingsInUse ?: settings).copy()
            onPhone.engine = settings.engine
            if (needsDownload || engineCacheKey(onPhone) != engineCacheKey(settings)) {
                if (retryIfNotCovered) {
                    scheduleAutoRecovery(failure)
                } else if (!waitForHomeServer(failure) && waitForCloud(failure)) {
                    listenForSoundsMeanwhile(failure)
                }
                return
            }
            // A voice sample that began during the check holds the microphone:
            // `start` refused to run, the cover's flags stayed set for the next
            // start, and nothing brought captions back after the recording.
            if (isRecordingVoice) {
                if (retryAfterRecording == null) retryAfterRecording = HeldRetry(null)
                return
            }
            if (audio.needsCaptionSource) return
            val source = if (settingsInUse?.engine == TranscriptionEngineKind.HomeServer) "home computer" else "cloud"
            val destination = if (onPhone.engine == TranscriptionEngineKind.HomeServer) "the home computer" else "the phone's own model"
            logEvent(PipelineEvent.Kind.Note("$source unavailable, trying $destination"))
            prepareReplay()
            nextStartCoversCloud = true
            val homeCoversCloud = isCoveringForCloud && coveredSettings?.engine == TranscriptionEngineKind.Cloud &&
                settingsInUse?.engine == TranscriptionEngineKind.HomeServer
            if (!homeCoversCloud) {
                coverReason = failure.engineUnavailability?.kind
                coverDetail = failure.engineUnavailability?.detail
                coveredSettings = settingsInUse?.copy()
            }
            start(onPhone)
            homeComputerAfterPhoneModelFailed(failure)
            if (coverReason == EngineUnavailability.Kind.HomeServerUnreachable &&
                coveredSettings?.engine == TranscriptionEngineKind.HomeServer
            ) {
                val back = homeServerSwitchedBackAt
                if (back != null && back.elapsedNow() < homeServerFlapWindowSeconds.seconds) {
                    homeServerFlaps = minOf(homeServerFlaps + 1, 4)
                } else {
                    homeServerFlaps = 0
                }
                homeServerSwitchedBackAt = null
                recheckHomeServer()
            }
            if ((coverReason == EngineUnavailability.Kind.NoInternet || coverReason == EngineUnavailability.Kind.TemporarilyUnavailable) &&
                coveredSettings?.engine == TranscriptionEngineKind.Cloud
            ) {
                val back = cloudSwitchedBackAt
                if (back != null && back.elapsedNow() < cloudFlapWindowSeconds.seconds) {
                    cloudFlaps = minOf(cloudFlaps + 1, 4)
                } else {
                    cloudFlaps = 0
                }
                cloudSwitchedBackAt = null
                recheckCloud(connectionBack = cloudFlaps == 0 && (connectionReports != reportsAtFailure || cloudNetworkReturned) && lastNetwork?.isConnected == true)
            }
        } finally {
            coverSettled(failure)
        }
    }

    /**
     * With no phone model to take over from a cloud that can't be reached,
     * a paired home computer that answers on the local network captions
     * instead; the cloud is asked again as for the phone's model.
     */
    private suspend fun homeComputerCover(phone: AppSettings, failure: PipelineFailure, chosen: AppSettings?): AppSettings? {
        val kind = failure.engineUnavailability?.kind
        if (kind != EngineUnavailability.Kind.NoInternet && kind != EngineUnavailability.Kind.TemporarilyUnavailable) return null
        if (chosen == null || chosen.engine != TranscriptionEngineKind.Cloud || chosen.homeServerAddress.isBlank()) return null
        val home = phone.copy()
        home.engine = TranscriptionEngineKind.HomeServer
        if (probeEngine(home).checkAvailability(home.languageCode) != EngineAvailability.Available) return null
        return home
    }

    /**
     * A phone model that is installed but fails to load, or that the phone
     * has too little memory for, while it covers the cloud: the home
     * computer is tried once as the next cover, with the same conditions
     * as when no model is installed. Once per cover, so a computer that
     * then fails does not send captions back and forth.
     */
    private suspend fun homeComputerAfterPhoneModelFailed(failure: PipelineFailure) {
        if (!isCoveringForCloud || homeComputerTriedAfterPhoneModel) return
        val loadFailure = (phase as? PipelinePhase.Failed)?.reason ?: return
        val kind = loadFailure.engineUnavailability?.kind
        if (kind != EngineUnavailability.Kind.ModelLoadFailed && kind != EngineUnavailability.Kind.NotEnoughMemory) return
        val onPhone = settingsInUse ?: return
        if (onPhone.engine != TranscriptionEngineKind.WhisperKit) return
        if (homeComputerCover(onPhone, failure, coveredSettings) == null) return
        val still = phase
        if (still !is PipelinePhase.Failed || still.reason != loadFailure || isRecordingVoice) return
        val latest = settingsInUse ?: return
        if (engineCacheKey(latest) != engineCacheKey(onPhone)) return
        val home = latest.copy()
        home.engine = TranscriptionEngineKind.HomeServer
        homeComputerTriedAfterPhoneModel = true
        cancelScheduledRetry()
        logEvent(PipelineEvent.Kind.Note("the phone's model didn't load, the home computer took over"))
        prepareReplay(unheardReplayFrom ?: replayFromNow())
        nextStartCoversCloud = true
        start(home)
    }

    /**
     * See [homeServerRecheckSeconds]. Goes back to the chosen settings
     * once the computer answers and nobody is mid-sentence. The quick checks
     * count from here, with the phone's model ready. None of them switches
     * back while [replayOwedUntil] is set, since a restart would lose the
     * sentence; after 12 answers a model that still hasn't written it is not
     * going to.
     */
    private fun recheckHomeServer() {
        val ready = timeSource.markNow()
        homeServerRecheck?.cancel()
        homeServerRecheck = scope.launch {
            var answered = 0
            var checkStarted: TimeMark? = null
            while (isActive) {
                if (checkStarted != null || coverDetail != HomeServer.WAITING_APPROVAL) {
                    delay(nextHomeServerCheckWait(ready, answered, checkStarted))
                }
                checkStarted = timeSource.markNow()
                if (!isActive || !isCoveringForCloud) return@launch
                val chosen = coveredSettings
                if (chosen == null || chosen.engine != TranscriptionEngineKind.HomeServer) return@launch
                if (!coverCanBeReplaced) continue
                val early = isHurryingHome(ready)
                val server = probeEngine(chosen)
                // Answers this close together would come from the engine's
                // memory of the last one, not from the computer.
                (server as? HomeServerEngine)?.forgetVerified()
                val answer = server.checkAvailability(chosen.languageCode)
                val covered = coveredSettings
                if (coverDetail == HomeServer.WAITING_APPROVAL && isActive && isCoveringForCloud &&
                    covered != null && engineCacheKey(covered) == engineCacheKey(chosen) &&
                    answer.unavailability?.kind == EngineUnavailability.Kind.HomeServerUnreachable
                ) {
                    coverDetail = answer.unavailability?.detail
                    onCaptionsChanged?.invoke()
                }
                if (refusedAfterWaiting(coverReason?.let { EngineUnavailability(it, coverDetail.orEmpty()) }, answer) &&
                    isActive && isCoveringForCloud && covered != null && engineCacheKey(covered) == engineCacheKey(chosen)
                ) {
                    // As when the computer refuses the pairing from the start: the phone's model
                    // carries on, the screen says the pairing was refused, and nothing asks again.
                    logEvent(PipelineEvent.Kind.Note("the home computer answers again but refuses the pairing, the phone's model carries on"))
                    coverReason = EngineUnavailability.Kind.HomeServerRejected
                    coverDetail = answer.unavailability?.detail
                    homeServerRecheck = null
                    onCaptionsChanged?.invoke()
                    return@launch
                }
                if (answer != EngineAvailability.Available ||
                    !isActive || !isCoveringForCloud || !coverCanBeReplaced
                ) {
                    answered = 0
                    continue
                }
                answered += 1
                if (early && replayOwedUntil != null && answered < 12) continue
                if (!switchBackMomentCame(answered)) continue
                // Read again after the check and the wait: a name or a
                // microphone chosen meanwhile reached `coveredSettings`, not
                // this copy. Another address or model was not the one asked.
                val latest = coveredSettings
                if (latest == null || engineCacheKey(latest) != engineCacheKey(chosen)) {
                    answered = 0
                    continue
                }
                logEvent(PipelineEvent.Kind.Note("the home computer answers again, switching back to it"))
                homeServerRecheck = null
                homeServerSwitchedBackAt = timeSource.markNow()
                switchBack(latest.copy())
                return@launch
            }
        }
    }

    /**
     * Captions waited, stopped or on the phone's model, for a home computer that did not
     * answer or a saved code that would not open, and a later check found the computer
     * refusing the pairing (the code, or a changed certificate): from then on only a
     * person can help, as with a pairing refused from the start.
     */
    private fun refusedAfterWaiting(waitingFor: EngineUnavailability?, answer: EngineAvailability): Boolean =
        waitingFor?.kind == EngineUnavailability.Kind.HomeServerUnreachable &&
            answer.unavailability?.kind == EngineUnavailability.Kind.HomeServerRejected

    /**
     * The refusal a wait's check just brought, shown as captions failing with it, the same way
     * as a refusal when captions start. Not by trying again: the engine remembers only an
     * approval, so the new try asks the computer once more, and a connection lost on that
     * try showed "can't reach the computer" and waited on, hiding the refusal. Keep the
     * answer in this wait until the recording releases its model and a backup can start.
     */
    private fun showRefusal(answer: EngineAvailability) {
        val why = answer.unavailability ?: return
        fail(PipelineFailure.Kind.EngineUnavailable, why.detail, why)
    }

    private fun isHurryingHome(fellBack: TimeMark): Boolean =
        homeServerFlaps == 0 && fellBack.elapsedNow() < homeServerReturnSeconds.seconds

    /**
     * The quick checks are timed from the start of the one before, so a
     * computer that is off and takes seconds to give up on doesn't stretch them.
     */
    private fun nextHomeServerCheckWait(fellBack: TimeMark, answered: Int, started: TimeMark?): Duration {
        val confirming = homeServerFlaps == 0 && answered > 0 && answered < switchBackAfterAnsweredChecks
        if (!isHurryingHome(fellBack) && !confirming) return currentHomeServerRecheckSeconds.seconds
        val apart = minOf(homeServerReturnCheckSeconds, currentHomeServerRecheckSeconds).seconds
        return (apart - (started?.elapsedNow() ?: Duration.ZERO)).coerceAtLeast(Duration.ZERO)
    }

    /**
     * See [cloudRecheckSeconds]. Only for a dropped connection: a key or
     * credit problem needs a person to fix it, not a periodic retry, and
     * `PhasePresentation` already gives them a way to Settings for those.
     * Goes back to the cloud once it can be reached again and nobody is
     * mid-sentence. The quick checks after a network return wait while
     * [replayOwedUntil] is set, as for the home computer; they last a few
     * checks, after which a model that hasn't written it is not waited for.
     */
    private fun recheckCloud(connectionBack: Boolean = false) {
        cloudRecheck?.cancel()
        cloudRecheck = scope.launch {
            var answered = 0
            var soonChecks = if (connectionBack) switchBackAfterAnsweredChecks + 2 else 0
            var atOnce = connectionBack
            while (isActive) {
                if (!atOnce) delay((if (soonChecks > 0) cloudReturnCheckSeconds else currentCloudRecheckSeconds).seconds)
                atOnce = false
                if (!isActive || !isCoveringForCloud) return@launch
                val chosen = coveredSettings
                if (chosen == null || chosen.engine != TranscriptionEngineKind.Cloud) return@launch
                if (!coverCanBeReplaced) continue
                val early = soonChecks > 0
                if (early) soonChecks -= 1
                val cloud = probeEngine(chosen)
                cloud.forgetAvailability()
                if (cloud.checkAvailability(chosen.languageCode) != EngineAvailability.Available ||
                    !isActive || !isCoveringForCloud || !coverCanBeReplaced
                ) {
                    answered = 0
                    continue
                }
                answered += 1
                if (early && replayOwedUntil != null) continue
                if (!switchBackMomentCame(answered)) continue
                // Read again after the check and the wait: a name or a
                // microphone chosen meanwhile reached `coveredSettings`, not
                // this copy. Another address or model was not the one asked.
                val latest = coveredSettings
                if (latest == null || engineCacheKey(latest) != engineCacheKey(chosen)) {
                    answered = 0
                    continue
                }
                logEvent(PipelineEvent.Kind.Note("the cloud answers again, switching back to it"))
                cloudRecheck = null
                cloudSwitchedBackAt = timeSource.markNow()
                switchBack(latest.copy())
                return@launch
            }
        }
    }

    /**
     * A cover that is listening, or one whose own model has failed: the
     * phone's model failing for good (a load that runs out of memory)
     * left captions stopped with the computer or cloud healthy, because
     * the checks waited for listening and a retry covers again.
     */
    private val coverCanBeReplaced: Boolean
        get() {
            if (phase is PipelinePhase.Failed) return !isRecordingVoice && !systemInterrupted
            return phase.isListening
        }

    /**
     * From a failure, through `retry` rather than `.idle`, which means
     * stopped on purpose and would skip "captions came back".
     */
    private suspend fun switchBack(chosen: AppSettings) {
        if (phase is PipelinePhase.Failed) {
            isCoveringForCloud = false
            retry(chosen)
        } else {
            restart(chosen)
        }
    }

    private fun canSwitchBack(answeredChecks: Int): Boolean {
        if (analyzingVoiceRun == runID) return false
        currentEngine?.let { engine ->
            // Check in order: queued audio can become speech, then a final.
            val taken = engine.intakeSamples
            if (taken != null && taken < (fanOut?.engineSamples ?: 0L) + replayedSamples) return false
            if (engine.hasUndecodedSpeech || engine.finalsYielded > finalsHandled) return false
        }
        if (isBetweenSentences) return true
        if (answeredChecks < switchBackAfterAnsweredChecks) return false
        val lineOpen = stabilizer.lastLine?.let { !it.isCommitted } ?: false
        val breathing = lastSpeechAt?.let { now() - it >= switchBackBreathSeconds } ?: true
        return !lineOpen && breathing
    }

    /**
     * Now, or at a breath within [switchBackBreathWaitSeconds] once enough
     * checks allow switching without a quiet moment. Counted in steps, not
     * by `now()`, which tests may hold still.
     */
    private suspend fun switchBackMomentCame(answeredChecks: Int): Boolean {
        if (canSwitchBack(answeredChecks)) return true
        if (answeredChecks < switchBackAfterAnsweredChecks) return false
        repeat((switchBackBreathWaitSeconds * 10).toInt()) {
            delay(100.milliseconds)
            if (!currentCoroutineContext().isActive || !isCoveringForCloud || !coverCanBeReplaced) return false
            if (canSwitchBack(answeredChecks)) return true
        }
        return false
    }

    private val isBetweenSentences: Boolean
        get() {
            if (stabilizer.lastLine?.let { !it.isCommitted } == true) return false
            val speechAt = lastSpeechAt
            if (speechAt != null && now() - speechAt < homeServerSwitchBackQuietSeconds) return false
            val lastTokenAt = statsData.lastTokenAt ?: return true
            return now() - lastTokenAt >= homeServerSwitchBackQuietSeconds
        }

    // endregion

    // region Downloads and the network

    /** While the phone's built-in recognition captions for a model that waits for Wi-Fi: that model is being downloaded or loaded behind it. */
    var waitingModelGettingReady = false
        private set(value) {
            if (field == value) return
            field = value
            onCaptionsChanged?.invoke()
        }

    /** How many times captions went over from the built-in recognition to the model once it was ready, for the screen to say so. */
    var builtInHandOvers = 0
        private set(value) {
            field = value
            onCaptionsChanged?.invoke()
        }

    /** Whether a start that has to download the model first captions with the phone's built-in recognition meanwhile, not after the download. */
    var builtInCoversFirstDownload = false

    /** Whether a start that has to download the model first captions with the small Base model while the chosen one downloads, where the built-in recognition can't. */
    var starterCoversFirstDownload = false

    private var starterCover = false
    private var finalsHandled = 0
    private var starterGivenUp = false
    // Base was given up only because its download was cut off. It is tried
    // again once the connection returns or the person taps Retry, not at
    // every timed retry: each try that fails uses up one of those.
    private var starterCutOff = false

    // The connection came back while a Base start was still running, so the
    // report could not bring Base back yet: a cut-off that start ends with
    // uses it, once.
    private var connectionBackDuringStarter = false

    private fun letCutOffStarterBack() {
        if (starterCutOff) starterGivenUp = false
    }
    // Counts the Base starts running: a network change then must not begin the
    // chosen model's download beside them, which a Base start would overwrite.
    // A counter, so an obsolete start finishing can't clear a newer one's hold.
    private var starterStarting = 0

    /** Whether the captions now come from the Base starter model, with the chosen model downloading or loading behind it. */
    val coversWithStarter: Boolean get() = isCoveringForCloud && starterCover

    /** How often a ready model looks for its moment to take over. */
    var handOverCheckSeconds = 1.0

    /**
     * A model that didn't get ready behind the built-in recognition (a
     * download cut off on Wi-Fi) is tried again this often, besides at
     * every change of connection.
     */
    var waitingModelRetrySeconds = 60.0

    /**
     * After a critical memory warning let go of the ready waiting model, it
     * is not loaded again for this long: a connection change straight after
     * would take the memory right back while the phone is still short.
     */
    var memoryReliefSeconds = 120.0

    private var waitingModelHeldUntil: kotlin.time.TimeMark? = null
    private var waitingModelJob: Job? = null
    private var waitingModelRetry: Job? = null
    private var waitingModelReady = false
    private var waitingModelLacksRoom = false

    /**
     * The engine getting the waiting model ready, kept out of the engine
     * cache until it is: a restart of the built-in recognition empties the
     * cache, and on Android that releases what it drops, mid-download.
     */
    private var waitingModelEngine: TranscriptionEngine? = null
    private var waitingModelKey: String? = null

    private var coverRestartPending = false

    private fun refuseDownload(megabytes: Int, allowCellular: Boolean): Boolean {
        when (ModelDownloadGate.decide(network?.current, allowCellular)) {
            ModelDownloadGate.Decision.Proceed -> return false
            ModelDownloadGate.Decision.WaitForWiFi -> fail(
                PipelineFailure.Kind.EngineUnavailable,
                "$megabytes MB to download, waiting for Wi-Fi",
                EngineUnavailability(EngineUnavailability.Kind.WaitingForWiFi, "cellular or Low Data Mode", megabytes),
            )
            ModelDownloadGate.Decision.Offline -> fail(
                PipelineFailure.Kind.EngineUnavailable,
                "$megabytes MB to download, no internet connection",
                EngineUnavailability(EngineUnavailability.Kind.ModelDownloadFailed, "offline", megabytes, connectionLost = true),
            )
        }
        return true
    }

    /** Starts the first captions on the built-in recognition while the chosen model's download goes on behind it; false where the recognizer can't run here. */
    private suspend fun coverDownloadWithBuiltIn(settings: AppSettings, run: UUID): Boolean {
        val builtIn = BuiltInWhileWaiting.captionSettings(settings)
        val answer = probeEngine(builtIn).checkAvailability(builtIn.languageCode)
        if (runID != run) return true
        answer.unavailability?.let { why ->
            logEvent(PipelineEvent.Kind.Note("the built-in recognition can't caption while the model downloads: ${why.kind.rawValue}"))
            return false
        }
        logEvent(PipelineEvent.Kind.Note("the built-in recognition captions while the model downloads"))
        // Read again after the probe: a switch changed meanwhile (sound
        // alerts, a word, the input) reached `settingsInUse`, not the copy
        // this start was handed, and neither the cover nor the model it
        // hands over to may go back to the old one.
        val latest = (settingsInUse ?: settings).copy()
        tearDownSession()
        coverRestartPending = true
        nextStartCoversCloud = true
        coverReason = EngineUnavailability.Kind.WaitingForWiFi
        coveredSettings = latest
        start(BuiltInWhileWaiting.captionSettings(latest))
        getWaitingModelReadyIfAllowed()
        return true
    }

    /**
     * Where the built-in recognition can't caption, the small Base model
     * downloads first and writes the first captions, through the same cover
     * as the built-in recognition; the chosen model downloads behind it and
     * takes over at a pause. Base that can't get ready leaves the chosen
     * model's own download first, as before. False where there is no starter.
     */
    private suspend fun coverDownloadWithStarter(settings: AppSettings, chosenLeftMegabytes: Int, chosenNeedsMegabytes: Int, run: UUID): Boolean {
        val probed = StarterModel.settingsFor(settingsInUse ?: settings) ?: return false
        val probe = probeEngine(probed)
        // Back after a cut-off: the chosen model went on downloading in
        // Base's place meanwhile, and may now be the nearer of the two.
        if (starterCutOff) {
            val starterLeft = probe.pendingDownloadMegabytes()
            if (runID != run) return true
            if (StarterModel.chosenIsFurtherAlong(chosenLeftMegabytes, starterLeft)) {
                logEvent(PipelineEvent.Kind.Note("the chosen model has no more left to download than Base, the chosen model downloads first"))
                return false
            }
        }
        val starterNeeds = probe.pendingInstallMegabytes()
        if (runID != run) return true
        val noRoomForBoth = storageShortfall((starterNeeds ?: 0) + chosenNeedsMegabytes) != null
        if (runID != run) return true
        if (noRoomForBoth) {
            logEvent(PipelineEvent.Kind.Note("no room for both Base and the chosen model, the chosen model downloads first"))
            return false
        }
        // Kept as the covered settings themselves, so what is changed while
        // Base gets ready also reaches the fallback to the chosen model.
        val latest = (settingsInUse ?: settings).copy()
        val starter = StarterModel.settingsFor(latest) ?: return false
        if (starterNeeds != null && !latest.allowCellularModelDownload && cellularApproval?.matches(latest) == true) return false
        logEvent(PipelineEvent.Kind.Note("the Base starter model captions while the chosen model downloads"))
        tearDownSession()
        coverRestartPending = true
        nextStartCoversCloud = true
        coverReason = EngineUnavailability.Kind.WaitingForWiFi
        coveredSettings = latest
        starterCover = true
        starterStarting += 1
        try {
            start(starter)
        } finally {
            starterStarting -= 1
        }
        if (!coversWithStarter) return true
        val failure = (phase as? PipelinePhase.Failed)?.takeIf { it.reason.engineUnavailability != null }
        if (failure != null) {
            logEvent(PipelineEvent.Kind.Note("the Base starter model didn't get ready, the chosen model downloads first: ${failure.reason.detail}"))
            cancelScheduledRetry()
            val canDownload = ModelDownloadGate.decide(network?.current, allowsCellularDownload(latest)) == ModelDownloadGate.Decision.Proceed
            val connectionBack = connectionBackDuringStarter
            connectionBackDuringStarter = false
            // Only a download refused or stopped for want of a connection
            // waits for one; any other failure gives Base up. A cut-off is
            // kept while it waits too, so the two downloads' remaining sizes
            // are compared when the connection returns.
            val cutOff = StarterModel.wasOnlyCutOff(failure.reason.engineUnavailability)
            if (StarterModel.waitsForConnection(failure.reason.engineUnavailability, canDownload)) {
                if (cutOff) starterCutOff = true
            } else {
                starterCutOff = cutOff
                starterGivenUp = !(cutOff && connectionBack)
            }
            starterCover = false
            tearDownSession()
            phase = PipelinePhase.Idle
            start(latest)
            return true
        }
        connectionBackDuringStarter = false
        getWaitingModelReadyIfAllowed()
        return true
    }

    /**
     * "Captions now with the phone's built-in recognition": while her
     * model waits for Wi-Fi, the phone's own recognizer captions on the
     * phone alone, through the same cover as for the cloud, as on the
     * iPhone. Her settings stay the ones covered, and the model takes over
     * once it has downloaded (see `BuiltInWhileWaiting`). The recognizer is
     * asked first, so one that can't run here leaves captions waiting as
     * they were, sounds still listened for, instead of a failure about an
     * engine she never chose.
     */
    suspend fun captionWithBuiltInWhileWaiting(settings: AppSettings? = null) {
        val waiting = phase.failure ?: return
        if (!isWaitingForWiFi || isRecordingVoice || isTranscribingRecording) return
        val chosen = (settings ?: settingsInUse)?.copy() ?: return
        if (chosen.engine != TranscriptionEngineKind.WhisperKit) return
        val builtIn = BuiltInWhileWaiting.captionSettings(chosen)
        val answer = probeEngine(builtIn).checkAvailability(builtIn.languageCode)
        if (audio.needsCaptionSource || phase != PipelinePhase.Failed(waiting)) return
        answer.unavailability?.let { why ->
            logEvent(PipelineEvent.Kind.Note("the built-in recognition can't caption while the model waits: ${why.kind.rawValue}"))
            return
        }
        logEvent(PipelineEvent.Kind.Note("the built-in recognition captions while the model waits for Wi-Fi"))
        nextStartCoversCloud = true
        coverReason = EngineUnavailability.Kind.WaitingForWiFi
        coveredSettings = chosen
        start(builtIn)
        getWaitingModelReadyIfAllowed()
    }

    /**
     * See [captionWithBuiltInWhileWaiting]: the model is downloaded and
     * loaded behind the built-in recognition as soon as the connection
     * allows. It counts as the engine being prepared, so a start of the
     * phone's model meanwhile waits for it instead of preparing the same
     * engine twice, and a recording being transcribed stops its download.
     */
    private fun getWaitingModelReadyIfAllowed(conditions: NetworkConditions? = null) {
        val chosen = coveredSettings?.copy() ?: return
        if (!isCoveringForCloud || coverReason != EngineUnavailability.Kind.WaitingForWiFi || phase == PipelinePhase.Idle) return
        if (waitingModelJob != null || waitingModelReady || isPreparingEngine || isTranscribingRecording || starterStarting > 0) return
        val allowCellular = allowsCellularDownload(chosen)
        if (ModelDownloadGate.decide(conditions ?: network?.current, allowCellular) != ModelDownloadGate.Decision.Proceed) return
        val held = waitingModelHeldUntil
        if (held != null) {
            if (held.hasNotPassedNow()) {
                if (waitingModelRetry == null) {
                    val left = -held.elapsedNow()
                    waitingModelRetry = scope.launch {
                        delay(left)
                        waitingModelRetry = null
                        getWaitingModelReadyIfAllowed()
                    }
                }
                return
            }
            waitingModelHeldUntil = null
        }
        waitingModelRetry?.cancel()
        waitingModelRetry = null
        val key = engineCacheKey(chosen)
        val engine = waitingModelEngine?.takeIf { waitingModelKey == key } ?: run {
            waitingModelEngine?.let { old -> if (engineCache.values.none { it === old }) old.release() }
            engineFactory(chosen).also {
                waitingModelEngine = it
                waitingModelKey = key
            }
        }
        isPreparingEngine = true
        preparing = Preparing(chosen.whisperModelVariant, engine)
        waitingModelGettingReady = true
        logEvent(PipelineEvent.Kind.Note("the waiting model gets ready behind the built-in recognition"))
        onWaitingModelLoading?.invoke()
        waitingModelJob = scope.launch(start = CoroutineStart.ATOMIC) {
            var availability: EngineAvailability? = null
            try {
                ensureActive()
                // The room it needs, checked as a start checks it: a phone too
                // full for the model doesn't begin a download that can't finish.
                val megabytes = engine.pendingDownloadMegabytes()
                if (megabytes != null) {
                    val needed = engine.pendingInstallMegabytes() ?: megabytes
                    storageShortfall(needed)?.let { missing ->
                        storageNeededMegabytes = needed
                        availability = EngineAvailability.Unavailable(
                            EngineUnavailability(EngineUnavailability.Kind.NotEnoughStorage, "checked before download", megabytes, missing),
                        )
                    }
                }
                if (availability == null) {
                    // Asked again after the awaits above: a Stop, or cellular
                    // downloads turned off, meanwhile reached the pipeline but
                    // not the `allowCellular` this job was started with.
                    ensureActive()
                    val live = liveCellularPermission(allowCellular)
                    if (ModelDownloadGate.decide(network?.current, live) != ModelDownloadGate.Decision.Proceed) {
                        availability = EngineAvailability.unavailable(
                            EngineUnavailability.Kind.WaitingForWiFi,
                            "cellular downloads were turned off before the download began",
                        )
                    } else {
                        engine.setCellularDownloadAllowed(live)
                        val latest = liveCellularPermission(live)
                        if (latest != live) engine.setCellularDownloadAllowed(latest)
                        ensureActive()
                    }
                }
                if (availability == null) {
                    availability = engine.prepare(chosen.languageCode) { progress -> scope.launch { showToWaitingStart(progress) } }
                }
            } finally {
                // A throw skips waitingModelPrepared. Let the next connection change retry.
                if (availability == null && waitingModelJob === coroutineContext[Job]) waitingModelJob = null
                finishPreparing(engine)
                if (waitingModelEngine === engine) {
                    waitingModelGettingReady = false
                } else if (engineCache.values.none { it === engine }) {
                    engine.release()
                }
            }
            ensureActive()
            waitingModelPrepared(availability ?: return@launch, engine, key)
        }
    }

    private fun liveCellularPermission(fallback: Boolean): Boolean {
        val covered = coveredSettings ?: return fallback
        return allowsCellularDownload(covered)
    }

    private suspend fun waitingModelPrepared(availability: EngineAvailability, engine: TranscriptionEngine, key: String) {
        val chosen = coveredSettings
        if (!isCoveringForCloud || coverReason != EngineUnavailability.Kind.WaitingForWiFi || chosen == null ||
            engineCacheKey(chosen) != key || waitingModelEngine !== engine
        ) {
            waitingModelJob = null
            return
        }
        val why = availability.unavailability
        if (why != null) {
            waitingModelJob = null
            logEvent(PipelineEvent.Kind.Note("the waiting model didn't get ready, the built-in recognition carries on: ${why.detail}"))
            // Retrying on a timer can't free up space: a return to the app
            // tries again once there is room (`appDidBecomeActive`).
            waitingModelLacksRoom = why.kind == EngineUnavailability.Kind.NotEnoughStorage
            if (!waitingModelLacksRoom) retryWaitingModelLater()
            return
        }
        cellularApproval = null
        // A recording being transcribed loads a model of its own and waited
        // for this load to end, so that two are never in memory at once:
        // kept, this one stayed loaded beside it. It loads again, from the
        // phone now, once the recording is done.
        if (isTranscribingRecording) {
            waitingModelJob = null
            engine.release()
            logEvent(PipelineEvent.Kind.Note("the waiting model is let go while a recording is transcribed"))
            return
        }
        waitingModelReady = true
        engineCache[key] = engine
        logEvent(PipelineEvent.Kind.Note("the waiting model is ready"))
        handOverWhenTheMomentComes(key)
    }

    /**
     * A model ready behind the built-in recognition takes over at the
     * next pause in the speech, as the home computer does when it answers
     * again, or at once if the built-in itself stopped. Not while captions
     * are paused or starting: a resume then starts the model directly.
     */
    private suspend fun handOverWhenTheMomentComes(key: String) {
        while (currentCoroutineContext().isActive) {
            val covered = coveredSettings
            if (!isCoveringForCloud || coverReason != EngineUnavailability.Kind.WaitingForWiFi || covered == null || engineCacheKey(covered) != key) return
            val decision = BuiltInWhileWaiting.handOver(waitingModelReady, phase, isRecordingVoice || systemInterrupted)
            var moment = decision == BuiltInWhileWaiting.HandOver.Now
            if (decision == BuiltInWhileWaiting.HandOver.AtNextPause) moment = switchBackMomentCame(switchBackAfterAnsweredChecks)
            // Read again after the wait: a name or a word added meanwhile
            // reached `coveredSettings`, not a copy taken before it.
            val latest = coveredSettings
            if (moment && waitingForModelPause != runID && currentCoroutineContext().isActive &&
                isCoveringForCloud && latest != null && engineCacheKey(latest) == key
            ) {
                waitingModelJob = null
                logEvent(PipelineEvent.Kind.Note("the model is ready, captions go over to it from the built-in recognition"))
                restartCount += 1
                switchBack(latest.copy())
                if (phase.isListening && activeEngineKind == latest.engine) builtInHandOvers += 1
                return
            }
            delay((handOverCheckSeconds * 1_000).toLong().milliseconds)
        }
    }

    private fun retryWaitingModelLater() {
        waitingModelRetry?.cancel()
        waitingModelRetry = scope.launch {
            delay((waitingModelRetrySeconds * 1_000).toLong().milliseconds)
            waitingModelRetry = null
            getWaitingModelReadyIfAllowed()
        }
    }

    private fun releaseReadyWaitingModel() {
        if (!waitingModelReady) return
        val engine = waitingModelEngine?.takeIf { it !== currentEngine }
        engine?.let { kept -> engineCache.values.removeAll { it === kept } }
        endWaitingModel()
        engine?.release()
        waitingModelHeldUntil = timeSource.markNow() + memoryReliefSeconds.seconds
        waitingModelRetry?.cancel()
        waitingModelRetry = scope.launch {
            delay(memoryReliefSeconds.seconds)
            waitingModelRetry = null
            getWaitingModelReadyIfAllowed()
        }
    }

    private fun endWaitingModel() {
        val job = waitingModelJob
        waitingModelJob = null
        val running = job?.isActive == true
        job?.cancel()
        waitingModelRetry?.cancel()
        waitingModelRetry = null
        val engine = waitingModelEngine
        waitingModelEngine = null
        waitingModelKey = null
        if (engine != null && engineCache.values.none { it === engine }) {
            // Still getting ready: its download is stopped, and the job's
            // end lets the engine go once preparing has let go of it.
            if (running) scope.launch { engine.cancelDownload() } else engine.release()
        }
        waitingModelReady = false
        waitingModelLacksRoom = false
        waitingModelGettingReady = false
    }

    private val downloadingSettings: AppSettings?
        get() = if (starterCover && starterStarting > 0 && waitingModelJob == null) settingsInUse else coveredSettings ?: settingsInUse

    suspend fun approveCellularDownload() {
        val covering = phase != PipelinePhase.Idle && isCoveringForCloud &&
            coverReason == EngineUnavailability.Kind.WaitingForWiFi && !waitingModelReady
        // A late tap can close the dialog, but cannot authorize a future download.
        if (!isWaitingForWiFi && !covering && cellularApproval != null) return
        cellularApproval = CellularApproval(downloadingSettings.takeIf { isWaitingForWiFi || covering })
        getWaitingModelReadyIfAllowed()
        if (!isWaitingForWiFi) return
        retry()
    }

    /** The Settings switch for downloading over cellular changed. */
    suspend fun setAllowCellularModelDownload(allowed: Boolean) {
        if (!allowed) cellularApproval = null
        settingsInUse?.allowCellularModelDownload = allowed
        coveredSettings?.allowCellularModelDownload = allowed
        // A model already downloading (behind the built-in recognition, or
        // for a start) took the earlier answer with it, and kept using the
        // phone plan after cellular downloads were turned off.
        preparing?.engine?.setCellularDownloadAllowed(allowed)
        getWaitingModelReadyIfAllowed()
        if (!allowed || !isWaitingForWiFi) return
        retry()
    }

    /**
     * The app is back on screen. If the model was waiting for room on the
     * phone and there is room now (she freed some up in the Settings
     * app), the download starts without anyone having to tap.
     */
    suspend fun appDidBecomeActive() {
        if (waitingModelLacksRoom && isCoveringForCloud && coverReason == EngineUnavailability.Kind.WaitingForWiFi) {
            storageNeededMegabytes?.let { if (storageShortfall(it) != null) return }
            waitingModelLacksRoom = false
            getWaitingModelReadyIfAllowed()
            return
        }
        val why = phase.failure?.engineUnavailability ?: return
        if (why.kind != EngineUnavailability.Kind.NotEnoughStorage || phase.isTransitioning) return
        val megabytes = storageNeededMegabytes ?: why.downloadMegabytes
        if (megabytes != null && storageShortfall(megabytes) != null) {
            return
        }
        // Asking for the free space suspends: captions may have moved on meanwhile.
        if (phase.failure?.engineUnavailability !== why) return
        retry()
    }

    private suspend fun storageShortfall(megabytes: Int): Int? =
        StorageSpaceGate.shortfallMegabytes(megabytes, availableStorageBytes?.invoke())

    private val isWaitingForWiFi: Boolean
        get() = phase.failure?.engineUnavailability?.kind == EngineUnavailability.Kind.WaitingForWiFi

    /**
     * A download that was waiting for Wi-Fi, or failed for want of a
     * connection, starts as soon as the connection allows it, without
     * waiting out the retry timer. So do captions from the cloud or the
     * home computer that stopped when the internet went: the timer gives
     * up after about half a minute, and a router takes longer to restart.
     * Not during a phone call, which holds the microphone: the call's end
     * starts a fresh set of attempts instead. Captions waiting for the
     * computer or the cloud ask at once on any other connection that comes
     * (from mobile data to Wi-Fi, say): their checks come minutes apart
     * after a while, and the phone may be asleep between them.
     */
    private fun networkConditionsChanged(conditions: NetworkConditions) {
        val allowCellular = allowsCellularDownload
        val previous = lastNetwork
        lastNetwork = conditions
        val couldDownload = previous?.let { ModelDownloadGate.canRetryDownload(it, allowCellular) } ?: false
        if (!couldDownload && ModelDownloadGate.canRetryDownload(conditions, allowCellular)) {
            if (starterStarting > 0) connectionBackDuringStarter = true
            letCutOffStarterBack()
        }
        onNetworkChanged?.invoke()
        getWaitingModelReadyIfAllowed(conditions)
        if (settingsInUse?.engine == TranscriptionEngineKind.Cloud) {
            if (!conditions.isConnected) {
                cloudNetworkLost = true
                cloudNetworkReturned = false
            } else if (cloudNetworkLost) {
                cloudNetworkReturned = true
            }
        }
        if (conditions.isConnected) {
            connectionReports += 1
            if (cloudRecheck?.isActive == true && cloudFlaps == 0) recheckCloud(connectionBack = true)
        }
        if (networkRetryTask != null || systemInterrupted) return
        val kind = phase.failure?.engineUnavailability?.kind ?: return
        val returned = when (kind) {
            EngineUnavailability.Kind.WaitingForWiFi, EngineUnavailability.Kind.ModelDownloadFailed -> {
                val wasUsable = previous?.let { ModelDownloadGate.canRetryDownload(it, allowCellular) } ?: false
                !wasUsable && ModelDownloadGate.canRetryDownload(conditions, allowCellular)
            }
            EngineUnavailability.Kind.NoInternet ->
                conditions.isConnected && !(homeServerRecheck?.isActive == true && settingsInUse?.engine == TranscriptionEngineKind.Cloud) &&
                    (!asksOnItsOwn || previous == conditions || !(previous?.isConnected ?: false))
            EngineUnavailability.Kind.HomeServerUnreachable ->
                conditions.isConnected && (!asksOnItsOwn || previous == conditions || !(previous?.isConnected ?: false))
            else -> false
        }
        if (!returned) {
            if (conditions.isConnected) retryWait.nudge()
            return
        }
        if (isDownloadWait(kind) && !networkReturnReset.allows(returnClockSeconds())) {
            deferNetworkReturn()
            return
        }
        recovery.reset()
        startNetworkRetry()
    }

    private fun returnClockSeconds() = returnClock.elapsedNow().toDouble(DurationUnit.SECONDS)

    private fun deferNetworkReturn() {
        deferredNetworkReturn?.cancel()
        deferredNetworkReturn = scope.launch {
            while (true) {
                val left = networkReturnReset.waitLeft(returnClockSeconds())
                if (left <= 0.0) break
                delay(left.seconds)
            }
            deferredNetworkReturn = null
            val kind = phase.failure?.engineUnavailability?.kind ?: return@launch
            val current = lastNetwork ?: return@launch
            if (networkRetryTask != null || systemInterrupted || !isDownloadWait(kind)) return@launch
            if (!ModelDownloadGate.canRetryDownload(current, allowsCellularDownload)) return@launch
            if (!networkReturnReset.allows(returnClockSeconds())) return@launch
            recovery.reset()
            startNetworkRetry()
        }
    }

    private var deferredNetworkReturn: Job? = null

    private val networkReturnReset = NetworkReturnReset()
    private val returnClock = timeSource.markNow()

    private fun isDownloadWait(kind: EngineUnavailability.Kind) =
        kind == EngineUnavailability.Kind.WaitingForWiFi || kind == EngineUnavailability.Kind.ModelDownloadFailed

    private var settingUpWait = false
    private var cloudWaitRestarted = false
    private var connectionPendingRun: UUID? = null

    private fun forgetCloudWaitRestart() {
        cloudWaitRestarted = false
        connectionPendingRun = null
    }

    private fun publishListening() {
        statsData.sessionStartedAt = now()
        listeningStartedAt = statsData.sessionStartedAt
        phase = PipelinePhase.Listening
        logEvent(PipelineEvent.Kind.Listening)
        listeningSince = now()
        cloudWaitRestarted = false
        outageWaited = 0.0
        audioWatchdog.reset()
    }

    private fun confirmConnection(run: UUID) {
        if (connectionPendingRun != run || runID != run) return
        connectionPendingRun = null
        publishListening()
    }

    private val asksOnItsOwn: Boolean
        get() = settingUpWait || retryTask?.isActive == true || homeServerRecheck?.isActive == true || cloudRecheck?.isActive == true

    private val allowsCellularDownload: Boolean
        get() = downloadingSettings?.let { allowsCellularDownload(it) } == true

    private fun startNetworkRetry() {
        networkRetryTask = scope.launch {
            retry()
            networkRetryTask = null
        }
    }

    // endregion

    // region Automatic recovery

    /**
     * Tells the pipeline a phone call (or another app) took or released
     * the audio session. While it's held no retry runs; when it's
     * released a failed pipeline gets a fresh set of attempts.
     */
    fun systemInterruptionChanged(active: Boolean) {
        val quiet = soundsOnlyChosen
        if (active != systemInterrupted) {
            if (active) {
                if (quiet) endOtherAppWaitIfHeld()
                if (!quiet || otherAppWait.interrupted(now())) logEvent(PipelineEvent.Kind.PhoneCall(true))
            } else if (!quiet) {
                otherAppWait.reset()
                logEvent(PipelineEvent.Kind.PhoneCall(false))
            }
        }
        if (active != systemInterrupted && visibility.enabled) {
            if (visibility.pending) releaseCaptions(ending = true)
            resetVisibility()
            visibility.startAt(recentAudio.totalAppended - sessionAudioStart)
        }
        systemInterrupted = active
        if (active) {
            otherAppHoldTask?.cancel()
            cancelScheduledRetry()
            cancelSoundsOnlyRetry()
            stopListeningForSounds()
        } else {
            if (soundsOnlyAskedDuringCall && !soundsOnlyChosen) {
                scope.launch {
                    if (!soundsOnlyAskedDuringCall) return@launch
                    soundsOnlyAskedDuringCall = false
                    listenForSoundsOnly(broughtBack = soundsOnlyAskedBack)
                }
                return
            }
            if (soundsOnlyChosen) {
                // Taken again and again: opening it is not hearing with it, so it
                // is called listening only once sound arrives.
                if (otherAppWait.attempts == 0) soundsOnlyAttempts = 0 else soundsOnlyOutLong = true
                val delaySeconds = otherAppWait.nextDelaySeconds()
                cancelSoundsOnlyRetry()
                soundsOnlyRetryTask = scope.launch {
                    if (delaySeconds > 0) delay(delaySeconds.seconds)
                    soundsOnlyRetryTask = null
                    resumeSoundsOnly()
                }
                return
            }
            val failure = phase.failure ?: return
            recovery.reset()
            scheduleAutoRecovery(failure)
            // Wi-Fi that came back during the call was passed over, and
            // waiting for Wi-Fi has no timer to try again: captions stayed
            // stopped on a connection that could take the download.
            val connection = lastNetwork
            if (isWaitingForWiFi && networkRetryTask == null && connection != null &&
                ModelDownloadGate.canRetryDownload(connection, allowsCellularDownload)
            ) {
                startNetworkRetry()
            }
        }
    }

    private fun scheduleAutoRecovery(failure: PipelineFailure) = startRetry(failure, lineUpRetry(failure))

    /**
     * Decides when [failure] is tried again and lines that retry up. [fail]
     * does this before it sets the phase: whoever reacts to the failure must
     * already see captions on their way back, or a glitch that fixes itself
     * reads as captions stopped for good, with a "captions stopped" notice
     * on a phone that was put away. Null while a call holds the microphone
     * or once the retries ran out; [startRetry] tells the two apart.
     */
    private fun lineUpRetry(failure: PipelineFailure): Double? {
        val since = listeningSince
        if (since != null && now() - since >= recovery.healthyListeningSeconds) {
            recovery.reset()
        }
        listeningSince = null
        cancelScheduledRetry()
        if (systemInterrupted) return null
        if (failure.engineUnavailability?.detail == HomeServer.WAITING_APPROVAL) return null
        val delaySeconds = recovery.nextDelay(failure) ?: return null
        scheduledRetry = ScheduledRetry(now() + delaySeconds, recovery.attempts)
        return delaySeconds
    }

    private fun startRetry(failure: PipelineFailure, delaySeconds: Double?) {
        if (systemInterrupted) return
        if (delaySeconds == null) {
            coverOnceRetriesRunOut(failure)
            val kind = failure.engineUnavailability?.kind
            val phoneWrites = settingsInUse?.let { PhoneModelLanguage.anyModelWrites(it.spokenLanguage) } ?: true
            val waitsForCloud = (kind == EngineUnavailability.Kind.NoInternet ||
                (kind == EngineUnavailability.Kind.TemporarilyUnavailable && !phoneWrites)) && waitForCloud(failure)
            if (waitForHomeServer(failure) || waitsForCloud || comesBackWithoutTimer(failure)) {
                listenForSoundsMeanwhile(failure)
            }
            return
        }
        // Whoever heard of the failure may have started captions again.
        if (scheduledRetry == null) return

        val token = UUID.randomUUID()
        retryToken = token
        val keepUp = keepsUpForQuickRetry(failure, delaySeconds)
        // The captions back in sight retry at once, as the longer waits do.
        val nudgedAtSchedule = retryWait.nudged
        logEvent(PipelineEvent.Kind.RetryScheduled(recovery.attempts, delaySeconds))
        retryTask = scope.launch {
            // Counted on a clock that goes on while the phone sleeps, with
            // the processor kept up meanwhile (see `RetryWait`): a
            // coroutine's delay stops with the processor, and with the
            // screen off a retry due in seconds came minutes late. It stays
            // up until the retry has started the engine too: let go when
            // the wait ended, the processor could sleep halfway through
            // the connection or model load the retry begins. Once the
            // outage has used up its time kept up, only the retry is
            // (see `keepsUpForQuickRetry`).
            retryWait.whileDue {
                retryWait.wait(delaySeconds.seconds, keepUp = keepUp, nudgedSince = nudgedAtSchedule)
                if (!isActive || retryToken != token || phase !is PipelinePhase.Failed) return@launch
                // Detach from this task before retrying: `retry` cancels any
                // scheduled retry, and cancelling the task it's running on
                // would cancel the model download it's about to start.
                retryTask = null
                retryToken = null
                scheduledRetry = null
                retry()
            }
        }
        listenForSoundsMeanwhile(failure)
    }

    /**
     * Whether the processor stays up through the wait before a quick retry
     * of [failure]. The quick retries (1, 3, 8 and 20 s) come again after
     * every network return and every call's end, each time with the
     * processor kept up: a connection dropping every few minutes kept the
     * phone up half a minute each time, all through an outage whose ten
     * minutes kept up were already spent. Their waits now count toward
     * that time ([outageWaited], see [nextCheckWait]), and once it is
     * spent the phone may sleep through them; the retry itself still runs
     * kept up as soon as the phone is awake. A retry after a new
     * connection still asks at once ([networkConditionsChanged]), and
     * while someone watches the captions the screen keeps the phone up
     * anyway. Only these quick retries count: a model download's are
     * minutes apart for the download's own sake.
     */
    private fun keepsUpForQuickRetry(failure: PipelineFailure, delaySeconds: Double): Boolean {
        if (watched || AutoRecoveryPolicy.schedule(failure) != AutoRecoveryPolicy.Schedule.Glitch) return true
        outageWaited += delaySeconds
        return outageWaited <= WaitingPace.KEPT_UP_SECONDS
    }

    /**
     * Sound alerts switched off give the classifier nothing to hear: it ran
     * twice a second all through the captions for nothing but the near-miss
     * count, and never loads its model until they are on. The switch is read
     * for every chunk. After a gap the classifier is given an empty chunk
     * first ([SoundAlertGate]), and drops the audio it still holds
     * ([SoundWindows]): its windows overlap, so that audio would otherwise
     * be joined to sound from after the switch came back on and heard as a
     * sound that never happened, or classified on its own, an alarm from
     * before the switch went off shown as if it were ringing now.
     */
    private fun whileSoundAlertsAreOn(audio: Flow<FloatArray>): Flow<FloatArray> = flow {
        val gate = SoundAlertGate()
        audio.collect { chunk -> gate.pass(chunk, soundPolicy.preferences.isEnabled).forEach { emit(it) } }
    }

    /**
     * Captions stopped because their engine can't run for now (the home
     * computer asleep, the cloud down, a model download being retried)
     * used to take sound alerts down with them: the microphone stayed off
     * until captions came back, all night with the computer off, and
     * nothing said so. While a retry or the wait for the computer is lined
     * up it stays on for sounds alone. Not for a microphone that failed,
     * nor during a call, which has it.
     */
    private fun listenForSoundsMeanwhile(failure: PipelineFailure) {
        stopListeningForSounds()
        if (failure.kind != PipelineFailure.Kind.EngineUnavailable || systemInterrupted || isRecordingVoice) return
        if (soundDetector == null || !soundPolicy.preferences.isEnabled) return
        audio.endPhoneSound()
        // Room audio is for the detector only until the person chooses
        // a caption source again. Keep its own microphone retries alive.
        if (audio.needsCaptionSource && scheduledRetry != null) {
            cancelScheduledRetry()
            onPhaseChange?.invoke(phase)
        }
        val source = startCaptureOrNull() ?: return restartMeanwhileSounds(failure)
        soundsOnlyStoppedByItself = false
        beginSoundsOnly(source)
    }

    /**
     * For the night: captions stop and the speech model is let go, while
     * the microphone and the sound classifier go on, so a smoke alarm is
     * still heard and the phone has a smaller app to end when memory runs
     * short. Not during a call or a voice sample. A start still loading,
     * or a failure, is stopped for it: the button did nothing there before.
     * Starting captions again (or stopping) ends it. [settings] are the
     * live ones, for a pipeline that never started. [broughtBack]: the
     * night choice coming back after the app was ended, not a tap. A
     * microphone that will not open is then tried again like any coming
     * back, and running out of tries stops the sounds by themselves
     * ([soundsOnlyStoppedByItself]) instead of leaving nothing chosen.
     */
    suspend fun listenForSoundsOnly(settings: AppSettings? = null, broughtBack: Boolean = false) {
        startAfterTranscription = null
        if (runID in soundsOnlyOpening) return
        if (settings != null) {
            settingsInUse = settings.copy()
            soundPolicy.preferences = settings.soundAlerts
        }
        if (isRecordingVoice || soundDetector == null || !soundPolicy.preferences.isEnabled) return
        if (systemInterrupted) {
            soundsOnlyAskedDuringCall = true
            soundsOnlyAskedBack = broughtBack
            return
        }
        val loading = phase.isTransitioning
        if (loading || phase is PipelinePhase.Failed) stop()
        val wasListening = phase.isListening
        stopListeningForSounds()
        cancelScheduledRetry()
        saveFitMeasurements()
        tearDownSession()
        if (!loading) dropEngines()
        releaseVoiceModel()
        soundsOnlyOutLong = false
        soundsOnlyChunksWhenLost = soundsOnlyChunks
        soundsOnlyChosen = true
        soundsOnlyStoppedByItself = false
        soundsOnlyAttempts = 0
        otherAppWait.reset()
        if (wasListening) {
            listeningSince = null
            phase = PipelinePhase.Paused
        } else {
            onPhaseChange?.invoke(phase)
        }
        if (loading) {
            scope.launch {
                waitOutAbandonedLoad()
                if (soundsOnlyChosen) dropEngines()
            }
        }
        openSoundsOnly(retrying = broughtBack)
    }

    /**
     * Sounds alone come back by themselves after a call, a voice sample or
     * a microphone that stopped, as long as they are still chosen.
     */
    private suspend fun resumeSoundsOnly() {
        if (!soundsOnlyChosen || isListeningForSoundsOnly || systemInterrupted || isRecordingVoice) return
        if (!soundPolicy.preferences.isEnabled || runID in soundsOnlyOpening) return
        openSoundsOnly(retrying = true)
    }

    /**
     * A tap that cannot open the microphone leaves nothing chosen. Coming
     * back by itself, it is tried again a few times first: the phone app
     * can hold the microphone a moment after a call.
     */
    private suspend fun openSoundsOnly(retrying: Boolean) {
        val run = runID
        soundsOnlyOpening.add(run)
        try {
            openSoundsOnlyOnce(retrying)
        } finally {
            soundsOnlyOpening.remove(run)
        }
    }

    private suspend fun openSoundsOnlyOnce(retrying: Boolean) {
        val run = runID
        audio.onInputsChanged = { inputsChanged() }
        val permission = audio.requestPermission()
        if (runID != run || !soundsOnlyChosen || isListeningForSoundsOnly || !soundPolicy.preferences.isEnabled) return
        audio.endPhoneSound()
        val opened = permission == AudioPermission.Granted && try {
            audio.prepareSession(settingsInUse?.preferredInputUID ?: audio.selectedInputUID)
            true
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            false
        }
        if (runID != run || !soundsOnlyChosen || isListeningForSoundsOnly || !soundPolicy.preferences.isEnabled) return
        if (systemInterrupted || isRecordingVoice) return
        val source = if (opened) startCaptureOrNull() else null
        if (source == null) {
            if (retrying && permission == AudioPermission.Granted) {
                retrySoundsOnly()
            } else {
                soundsOnlyChosen = false
                soundsOnlyStoppedByItself = retrying
                onPhaseChange?.invoke(phase)
            }
            return
        }
        syncInputs()
        beginSoundsOnly(source)
        onPhaseChange?.invoke(phase)
    }

    private fun beginSoundsOnly(source: Flow<FloatArray>) {
        val detector = soundDetector ?: return
        val run = runID
        val chosen = soundsOnlyChosen
        if (chosen && otherAppWait.waiting) watchOtherAppHold()
        lateinit var fan: FlowAudioFanOut
        // Counted as the microphone hands chunks over, not as the classifier
        // takes them: a classifier slow for a few seconds is not a
        // microphone that stopped.
        val counted = source.onEach {
            if (chosen && otherAppWait.waiting && otherAppHoldTask == null) watchOtherAppHold()
            soundsOnlyChunks += 1
            soundsOnlySilence.heard(it, systemInterrupted)
        }
        fan = FlowAudioFanOut(
            scope,
            counted,
            count = 1,
            onFailure = { soundsOnlyLost(fan, "the microphone failed") },
        )
        fanOut = fan
        isListeningForSoundsOnly = true
        statsData.soundDetectionRunning = true
        val readings = detector.readings(whileSoundAlertsAreOn(fan.outputs[0]), soundAvailabilityReporter())
        soundTask = scope.launch {
            readings.takeWhile { runID == run }.collect { handleSoundReading(it) }
            // Stopped on purpose, the stop already said so; a task stopped
            // for a voice sample woke late enough to call the next one's
            // sounds off.
            if (runID != run || !isActive) return@launch
            statsData.soundDetectionRunning = false
        }
        watchSoundsOnly(fan)
    }

    /**
     * A microphone that stops in the night (a route change, another app,
     * nothing arriving) is opened again; the screen said it listened while
     * nothing did.
     */
    private fun watchSoundsOnly(fan: FlowAudioFanOut) {
        soundsOnlySince = now()
        soundsOnlySilence.reset()
        audio.onCaptureLost = { soundsOnlyLost(fan, "the microphone never settled after it changed") }
        soundsOnlyWatch?.cancel()
        var seen = soundsOnlyChunks
        soundsOnlyWatch = scope.launch {
            var quiet = 0
            while (isActive) {
                delay(SOUNDS_ONLY_STALL_CHECK_SECONDS.seconds)
                if (fanOut !== fan) return@launch
                soundsOnlyMicrophoneSilent = soundsOnlySilence.isSilent
                val count = soundsOnlyChunks
                val parked = audio.waitingForMicrophone
                if (parked) {
                    otherAppHoldTask?.cancel()
                    otherAppHoldTask = null
                }
                if (count != seen || systemInterrupted || parked) {
                    if (count != seen) soundsOnlyOutLong = false
                    seen = count
                    quiet = 0
                    continue
                }
                quiet += 1
                if (quiet >= SOUNDS_ONLY_STALL_CHECKS) {
                    soundsOnlyLost(fan, "no audio from the microphone")
                    return@launch
                }
            }
        }
    }

    private fun soundsOnlyLost(fan: FlowAudioFanOut, reason: String) {
        if (fanOut !== fan || !isListeningForSoundsOnly || systemInterrupted) return
        statsData.audioStalls += 1
        logEvent(PipelineEvent.Kind.Note("sounds only: $reason"))
        stopListeningForSounds()
        if (soundsOnlyChosen) {
            if (soundsOnlyChunks == soundsOnlyChunksWhenLost) soundsOnlyOutLong = true
            soundsOnlyChunksWhenLost = soundsOnlyChunks
            retrySoundsOnly()
        } else {
            phase.failure?.let { restartMeanwhileSounds(it) }
        }
    }

    /** See [SOUNDS_ONLY_RETRY_SECONDS]; a call holds the retries, and its end brings the sounds back. */
    private fun retrySoundsOnly() {
        if (!soundsOnlyChosen || systemInterrupted || !soundPolicy.preferences.isEnabled) return
        val since = soundsOnlySince
        if (since != null && now() - since >= SOUNDS_ONLY_HEALTHY_SECONDS) soundsOnlyAttempts = 0
        soundsOnlySince = null
        val wait = SOUNDS_ONLY_RETRY_SECONDS.getOrNull(soundsOnlyAttempts)
        if (wait == null) {
            logEvent(PipelineEvent.Kind.Note("sounds only: the microphone did not come back, sound alerts stopped"))
            soundsOnlyChosen = false
            soundsOnlyStoppedByItself = true
            onPhaseChange?.invoke(phase)
            return
        }
        soundsOnlyAttempts += 1
        if (soundsOnlyAttempts > SOUNDS_ONLY_QUIET_RETRIES) soundsOnlyOutLong = true
        soundsOnlyRetryTask?.cancel()
        soundsOnlyRetryTask = scope.launch {
            delay(wait.seconds)
            soundsOnlyRetryTask = null
            resumeSoundsOnly()
        }
    }

    private fun watchOtherAppHold() {
        otherAppWait.resumed(now())
        otherAppHoldTask?.cancel()
        otherAppHoldTask = scope.launch {
            delay((OtherAppWait.HOLD_SECONDS + 0.5).seconds)
            if (audio.waitingForMicrophone) otherAppHoldTask = null
            if (systemInterrupted || !isListeningForSoundsOnly) return@launch
            if (endOtherAppWaitIfHeld()) onPhaseChange?.invoke(phase)
        }
    }

    private fun endOtherAppWaitIfHeld(): Boolean {
        if (otherAppHoldTask == null || audio.waitingForMicrophone || !otherAppWait.held(now())) return false
        soundsOnlyAttempts = 0
        logEvent(PipelineEvent.Kind.PhoneCall(false))
        return true
    }

    private fun cancelSoundsOnlyRetry() {
        soundsOnlyRetryTask?.cancel()
        soundsOnlyRetryTask = null
    }

    /**
     * Waiting for Wi-Fi or for room on the phone has no timer, but
     * captions come back by themselves: on the next change of connection,
     * or when the app is opened again with room. So do captions stopped by
     * no saved home-computer address or by a plain ws:// one the phone
     * refuses: saving an address in Settings restarts them. A computer
     * that cannot caption the language is the same: no timer asks it again,
     * and only a change of language or engine brings captions back. The
     * microphone was off for sounds all that time, and a smoke alarm went
     * unheard.
     */
    private fun comesBackWithoutTimer(failure: PipelineFailure): Boolean {
        if (audio.needsCaptionSource) return true
        if (HomeServer.missingAddress(failure.engineUnavailability) || HomeServer.refusedPlainAddress(failure.engineUnavailability)) return true
        val kind = failure.engineUnavailability?.kind ?: return false
        return kind == EngineUnavailability.Kind.WaitingForWiFi || kind == EngineUnavailability.Kind.NotEnoughStorage ||
            HomeServer.languageNotCovered(failure.engineUnavailability)
    }

    private fun soundAvailabilityReporter(): (Boolean) -> Unit {
        val token = UUID.randomUUID()
        soundDetectorToken = token
        return { available ->
            scope.launch {
                if (soundDetectorToken == token && soundTask != null) soundClassifierUnavailable = !available
            }
        }
    }

    private fun stopListeningForSounds() {
        if (!isListeningForSoundsOnly) return
        isListeningForSoundsOnly = false
        soundsOnlyWatch?.cancel()
        soundsOnlyWatch = null
        soundTask?.cancel()
        soundTask = null
        soundClassifierUnavailable = false
        soundsOnlyMicrophoneSilent = false
        fanOut?.cancel()
        fanOut = null
        audio.stopCapture()
        statsData.soundDetectionRunning = false
    }

    /**
     * A cloud that stays busy or broken through every retry is covered
     * like a lost connection: captions stopping for good, with a phone
     * model already downloaded, left her with nothing until someone
     * tapped retry. A single hiccup is still only retried.
     */
    private fun coverOnceRetriesRunOut(failure: PipelineFailure) {
        if (failure.engineUnavailability?.kind != EngineUnavailability.Kind.TemporarilyUnavailable) return
        val chosen = settingsInUse ?: return
        if (chosen.engine != TranscriptionEngineKind.Cloud) return
        if (!PhoneModelLanguage.anyModelWrites(chosen.spokenLanguage)) return
        val onPhone = chosen.copy()
        onPhone.engine = TranscriptionEngineKind.WhisperKit
        val reportsAtFailure = connectionReports
        pendingCover = failure
        scope.launch { coverForCloud(onPhone, failure, reportsAtFailure, retryIfNotCovered = false) }
    }

    /**
     * With no model on the phone to take over, an unreachable home
     * computer left captions stopped once the quick retries ran out, even
     * after it woke up: only a tap, or the phone's own network dropping
     * and coming back, started them again. Asks the computer every
     * [homeServerWaitSeconds], less often after a while (see
     * [nextCheckWait]), and starts captions once it answers. A refused
     * code needs a person, so it isn't asked again, and neither is a plain
     * ws:// address out on the internet, which the phone itself refuses
     * before asking, nor no saved address at all.
     */
    private fun waitForHomeServer(failure: PipelineFailure): Boolean {
        if (failure.engineUnavailability?.kind != EngineUnavailability.Kind.HomeServerUnreachable ||
            HomeServer.refusedPlainAddress(failure.engineUnavailability) ||
            HomeServer.languageNotCovered(failure.engineUnavailability) ||
            HomeServer.missingAddress(failure.engineUnavailability) ||
            settingsInUse?.engine != TranscriptionEngineKind.HomeServer
        ) {
            return false
        }
        homeServerRecheck?.cancel()
        // Read before the wait is launched: a network joined in between
        // asks at once, rather than a whole quick step later.
        val nudgedAtFailure = retryWait.nudged
        // Once, not per check: a diagnostics report went from the last
        // quick retry straight to "answers again" a minute later, and a
        // computer that never answered left no sign the phone was waiting.
        settingUpWait = true
        logEvent(PipelineEvent.Kind.Note("waiting for the home computer, asking it every ${formatG(homeServerWaitSeconds)} s"))
        settingUpWait = false
        homeServerRecheck = scope.launch {
            // The processor stays up from the first wait until captions
            // start or the wait ends, not only through the waits: each
            // check is a connection attempt, which sleeps just as badly.
            // Only for the first ten minutes or so of waits, though (see
            // `nextCheckWait`).
            retryWait.whileDue {
                val pace = WaitingPace(homeServerWaitSeconds, alreadyWaited = outageWaited)
                var seen = nudgedAtFailure
                var askNow = failure.engineUnavailability?.detail == HomeServer.WAITING_APPROVAL
                var heldRefusal: Pair<String, EngineAvailability>? = null
                while (isActive) {
                    if (!askNow) nextCheckWait(pace, seen, "the home computer")
                    askNow = false
                    seen = retryWait.nudged
                    val current = phase
                    if (!isActive || current !is PipelinePhase.Failed || current.reason != failure) return@launch
                    // Read again on every pass: a backup model picked, a name
                    // added or a microphone chosen during the wait reached
                    // the active settings, and a copy from the start of the wait
                    // checked the old model (never taking over) or covered
                    // with the old names.
                    val chosen = settingsInUse
                    if (chosen == null || chosen.engine != TranscriptionEngineKind.HomeServer) return@launch
                    // A voice sample recording holds the microphone: the retry
                    // would stop its capture and then not start, and this wait
                    // would be over. It waits for the recording instead.
                    if (systemInterrupted || isRecordingVoice) continue
                    val key = engineCacheKey(chosen)
                    if (heldRefusal?.first != key) heldRefusal = null
                    val answer = heldRefusal?.second ?: cachedEngine(chosen).checkAvailability(chosen.languageCode)
                    val still = phase
                    val answeredQuestion = failure.engineUnavailability?.detail == HomeServer.WAITING_APPROVAL &&
                        answer is EngineAvailability.Unavailable
                    if ((answeredQuestion || refusedAfterWaiting(failure.engineUnavailability, answer)) && isActive &&
                        !systemInterrupted && !isRecordingVoice && still is PipelinePhase.Failed && still.reason == failure
                    ) {
                        if (settingsInUse?.let { engineCacheKey(it) } != key) continue
                        if (isTranscribingRecording) {
                            heldRefusal = key to answer
                            continue
                        }
                        if (!answeredQuestion) logEvent(PipelineEvent.Kind.Note("the home computer answers again but refuses the pairing, showing it"))
                        homeServerRecheck = null
                        showRefusal(answer)
                        return@launch
                    }
                    if (answer != EngineAvailability.Available || !isActive || systemInterrupted || isRecordingVoice ||
                        still !is PipelinePhase.Failed || still.reason != failure
                    ) {
                        if (coverWithReadyBackup(failure)) return@launch
                        continue
                    }
                    logEvent(PipelineEvent.Kind.Note("the home computer answers again, starting captions"))
                    homeServerRecheck = null
                    recovery.reset()
                    retry()
                    return@launch
                }
            }
        }
        return true
    }

    /**
     * The cloud counterpart of [waitForHomeServer], started from the same
     * place (a failed cover with nothing on the phone to take over): a
     * cloud that stayed unreachable through every quick retry, on a phone
     * with no model installed, left captions stopped until a tap. Asks the
     * cloud every [cloudWaitSeconds], less often after a while (see
     * [nextCheckWait]), and starts captions once it answers.
     * Only for a passing problem: a key, credit or permission problem needs
     * a person, and `PhasePresentation` already points them to Settings.
     */
    private fun waitForCloud(failure: PipelineFailure): Boolean {
        val kind = failure.engineUnavailability?.kind
        if ((kind != EngineUnavailability.Kind.TemporarilyUnavailable && kind != EngineUnavailability.Kind.NoInternet) ||
            settingsInUse?.engine != TranscriptionEngineKind.Cloud
        ) {
            return false
        }
        homeServerRecheck?.cancel()
        val nudgedAtFailure = retryWait.nudged
        val restartedByTheWait = cloudWaitRestarted
        cloudWaitRestarted = false
        if (!restartedByTheWait) {
            logEvent(PipelineEvent.Kind.Note("waiting for the cloud, asking it every ${formatG(cloudWaitSeconds)} s"))
        }
        homeServerRecheck = scope.launch {
            retryWait.whileDue {
                val pace = WaitingPace(cloudWaitSeconds, alreadyWaited = outageWaited)
                var seen = nudgedAtFailure
                while (isActive) {
                    nextCheckWait(pace, seen, "the cloud")
                    seen = retryWait.nudged
                    val current = phase
                    if (!isActive || current !is PipelinePhase.Failed || current.reason != failure) return@launch
                    val chosen = settingsInUse
                    if (chosen == null || chosen.engine != TranscriptionEngineKind.Cloud) return@launch
                    if (systemInterrupted || isRecordingVoice) continue
                    val answer = probeEngine(chosen).checkAvailability(chosen.languageCode)
                    val still = phase
                    if (!isActive || systemInterrupted || isRecordingVoice || still !is PipelinePhase.Failed || still.reason != failure) continue
                    if (answer != EngineAvailability.Available) {
                        if (answer.unavailability?.kind !in cloudProblemsForAPerson) continue
                        // A key or credit problem found while waiting is the
                        // real reason now: a try shows it, with its way to
                        // Settings, instead of the outage message staying up.
                        logEvent(PipelineEvent.Kind.Note("the cloud answers with a problem only a person can fix, showing it"))
                        homeServerRecheck = null
                        retry()
                        return@launch
                    }
                    logEvent(PipelineEvent.Kind.Note("the cloud answers again, starting captions"))
                    homeServerRecheck = null
                    cloudWaitRestarted = true
                    retry()
                    return@launch
                }
            }
        }
        return true
    }

    /**
     * The wait before the next check of [waitForHomeServer] or
     * [waitForCloud]. Asked every 15 s (or 30 s) for as long as it took,
     * with the processor kept up all the while, a computer left off at
     * home or a cloud that stayed down kept the phone from sleeping all
     * day. While someone watches the captions ([watched]) that pace stays:
     * the screen keeps the phone up anyway. Out of sight the checks keep
     * their first pace for two minutes, then come further apart, up to
     * five minutes; the processor is kept up only for the waits out of
     * sight that end within the first ten minutes of them. After that a check
     * comes due on a clock that goes on while the phone sleeps, and runs
     * as soon as the phone is awake again for anything (the screen turned
     * on, sound alerts listening, another app): no alarm wakes it just for
     * this. A new connection ([nudge][RetryWait.nudge] from
     * [networkConditionsChanged]) or the captions coming back in sight cut
     * the wait short, so joining home Wi-Fi or opening the app asks at
     * once, and the pace starts over from the first, quick one; the ten
     * minutes kept up are not given again, or a connection that keeps
     * changing would keep the phone up all day once more. Nor are they
     * given again when the wait itself starts over while captions stay
     * stopped (the network dropping and coming back, a call ending): what
     * was spent is kept in [outageWaited], with the quick retries before
     * each new wait (see [keepsUpForQuickRetry]).
     * Captions coming back end the wait; the next one starts afresh, as
     * does a stop or a Retry tap.
     */
    /** The waits [nextCheckWait] and [keepsUpForQuickRetry] have counted since captions last ran; see there. */
    internal var outageWaited = 0.0
        private set

    private suspend fun nextCheckWait(pace: WaitingPace, seen: Long, asked: String) {
        val step = pace.next(watched)
        outageWaited = pace.waited
        if (step.letsGo) logEvent(PipelineEvent.Kind.Note("still no answer from $asked, the phone may sleep between checks now"))
        if (retryWait.wait(step.seconds.seconds, keepUp = step.keptUp, nudgedSince = seen)) {
            pace.startOver()
            logEvent(PipelineEvent.Kind.Note("a new connection or the captions back in sight, asking $asked again now"))
        }
    }

    /**
     * The phone's backup can finish downloading while captions wait for
     * the computer (Settings, Home computer), and its row then says the
     * phone carries on by itself: it takes over here instead of the wait
     * going on until the computer answers or someone taps Retry.
     */
    private suspend fun coverWithReadyBackup(failure: PipelineFailure): Boolean {
        val chosen = settingsInUse ?: return false
        if (chosen.engine != TranscriptionEngineKind.HomeServer) return false
        val onPhone = CloudCover.phoneSettings(chosen, failure) ?: return false
        if (!probeEngine(onPhone).hasModelOnPhone()) return false
        val still = phase
        if (!currentCoroutineContext().isActive || systemInterrupted || isRecordingVoice || isTranscribingRecording ||
            still !is PipelinePhase.Failed || still.reason != failure
        ) {
            return false
        }
        logEvent(PipelineEvent.Kind.Note("the phone's backup is ready, starting captions on it"))
        homeServerRecheck = null
        recovery.reset()
        coverForCloud(onPhone, failure, connectionReports, retryIfNotCovered = false)
        return true
    }

    private fun cancelScheduledRetry() {
        retryTask?.cancel()
        retryTask = null
        retryToken = null
        scheduledRetry = null
    }

    private fun tearDownSession() {
        stopCapture()
        finishRecognition()
    }

    private fun stopCapture() {
        waitingForModelPause = null
        runID = UUID.randomUUID()
        meanwhileRestartTask?.cancel()
        meanwhileRestartTask = null
        statsData.soundDetectionRunning = false
        embeddingTask?.cancel()
        embeddingTask = null
        soundTask?.cancel()
        soundTask = null
        soundClassifierUnavailable = false
        soundsOnlyMicrophoneSilent = false
        isListeningForSoundsOnly = false
        soundsOnlyChosen = false
        soundsOnlyWatch?.cancel()
        soundsOnlyWatch = null
        cancelSoundsOnlyRetry()
        staleCommitTask?.cancel()
        staleCommitTask = null
        fanOut?.cancel()
        audio.stopCapture()
    }

    private fun settleOpenLines() {
        if (visibility.pending) visibility.finishing()
        finishOpenLines()
        if (visibility.pending) releaseCaptions(ending = true)
    }

    private fun finishRecognition() {
        pausedRun = null
        pauseDeadline?.cancel()
        pauseDeadline = null
        settleOpenLines()
        fanOut = null
        homeSilentUntil.clear()
        currentEngine = null
        recentSpeechCluster = null
        lineSplits.clear()
        lineSplitOwners.clear()
        splitSuccessors.clear()
        streamTask?.cancel()
        streamTask = null
        resetVisibility()
        hiddenUntil = emptyMap()
        bufferedThrough = null
        discardedThrough = 0L
    }

    /**
     * The words of a line cut off mid-sentence (paused, stopped, the
     * microphone failed) are as final as they will get. Left open, the
     * line stayed dimmed like text still arriving, was saved unfinished,
     * and was never read out to the screen reader.
     */
    private fun finishOpenLines() {
        val finished = stabilizer.commitAll()
        if (finished.isEmpty()) return
        for (segment in finished) {
            acceptLine(segment)
        }
        statsData.hasOpenLine = false
    }

    // endregion

    internal class FloatList {
        private var data = FloatArray(1024)
        var size = 0
            private set

        fun append(chunk: FloatArray) {
            if (size + chunk.size > data.size) data = data.copyOf(maxOf(data.size * 2, size + chunk.size))
            System.arraycopy(chunk, 0, data, size, chunk.size)
            size += chunk.size
        }

        fun keepLast(count: Int) {
            System.arraycopy(data, size - count, data, 0, count)
            size = count
        }

        fun toFloatArray(count: Int = size): FloatArray = data.copyOf(count)
    }

    /** Where the first quiet as long as the one that ends a line starts, in steps of [speech]. */
    private fun firstPause(speech: List<Boolean>): Int? = (0..speech.size - REPLAY_PAUSE_STEPS).firstOrNull { first ->
        (first until first + REPLAY_PAUSE_STEPS).none { speech[it] }
    }

    // Clear leaves the live sample clock running. A later handover must
    // neither replay earlier speech nor trim a new line against old words.
    private fun discardReplay() {
        replayFloor = recentAudio.totalAppended
        visibility.discardReplay()
        lastFinalHeard = null
        cutOffHeard = null
        utteranceFirstHeard.clear()
        pendingReplay = FloatArray(0)
        pendingReplayDedupe = emptyList()
        pendingReplayedLines = emptySet()
        pendingReplayFrom = null
        unheardReplayFrom = null
        replayedLines = emptySet()
        replayDedupe = emptyList()
        replayVoiceStart = null
        replayVoiceLine = null
        replayUtterance = null
        replayOwedUntil = null
    }

    private fun replayFromNow(): ReplayFrom {
        var begin = maxOf(sessionAudioStart, replayFloor)
        var dedupe = emptyList<String>()
        lastFinalHeard?.let { heard ->
            begin = maxOf(begin, heard.position - (REPLAY_MARGIN_SECONDS * SAMPLE_RATE).toLong())
            dedupe = comparableWords(heard.text)
        }
        return ReplayFrom(
            begin, dedupe, lastFinalHeard?.endedAt, lastFinalHeard?.id, HashMap(utteranceFirstHeard),
            lastFinalHeard?.position, cutOffHeard, lastFinalHeard?.timedEnd,
        )
    }

    /**
     * What was said while the home computer or the cloud was already gone,
     * but before the phone gave up on it, never got a caption: the phone's
     * model hears it first, then the live audio, as on the iPhone. Only the
     * speech after the last line that engine finished, from a little before it so
     * a half-heard word is whole, and never more than [REPLAY_MAX_SECONDS].
     */
    private fun prepareReplay(from: ReplayFrom = replayFromNow()) {
        pendingReplay = FloatArray(0)
        pendingReplayedLines = emptySet()
        pendingReplayFrom = from
        val begin = visibility.hiddenReplay.skip(maxOf(from.begin, replayFloor))
        pendingReplayDedupe = from.dedupe
        replayDedupeHidden = from.dedupeID?.let(visibility::withheld) == true
        val tailEnd = recentAudio.totalAppended
        var tail = recentAudio.tail(begin, (REPLAY_MAX_SECONDS * SAMPLE_RATE).toInt())
        val slack = if (tailEnd - tail.size > begin) (REPLAY_MARGIN_SECONDS * SAMPLE_RATE).toLong() else 0L
        val detector = EnergyVoiceDetector()
        val step = (SAMPLE_RATE / 10).toInt()
        val speech = (tail.indices step step).map { detector.isSpeech(tail.copyOfRange(it, minOf(it + step, tail.size))) }
        // The margin can reach back into the line before the last finished one,
        // which would then show again: start at the first pause in it instead.
        var skipped = 0
        val heardAt = from.heardAt
        if (heardAt != null && slack == 0L) {
            val pause = firstPause(speech)
            if (pause != null && tailEnd - tail.size + pause * step < heardAt) skipped = pause
        }
        if (speech.drop(skipped).none { it }) {
            pendingReplayDedupe = emptyList()
            return
        }
        tail = tail.copyOfRange(skipped * step, tail.size)
        pendingReplay = tail
        pendingReplayOwed = (speech.lastIndexOf(true) - skipped + 1) * step
        val windowStart = tailEnd - tail.size
        // A line that ended before a window the cap cut short isn't in the
        // replay: its words at the start of a new line are the new line's own.
        if (windowStart > begin && from.dedupeEndedAt != null && windowStart >= from.dedupeEndedAt) pendingReplayDedupe = emptyList()
        var inside = from.firstHeard.filterValues { it >= windowStart + slack }
        // An unfinished line that began before the replayed audio stays on screen: trim against its words.
        // Its first preview can come long after it began, so in a window the cap cut
        // short only a pause before that preview shows that the line starts inside.
        from.cutOff?.let { cut ->
            val before = ((cut.position - windowStart) / step).toInt()
            if (cut.position < windowStart + slack || slack > 0L && firstPause(speech.take(maxOf(before, 0))) == null) {
                pendingReplayDedupe = comparableWords(cut.text)
                replayDedupeHidden = visibility.withheld(cut.id)
                inside = inside.filterValues { it != cut.position }
            }
        }
        pendingReplayedLines = segments.filter { it.isCommitted && it.id in inside.keys }.map { it.id }.toSet()
    }

    // A late first caption or a replacement recognizer can give private
    // speech a new ID. Sample zero includes any replay before the live mic.
    private fun excludePrivateSpeech(token: TranscriptToken) {
        if (historyResumedAt == 0L) return
        val firstPublic = historyResumedAt - (sessionAudioStart - replayedSamples)
        if (firstPublic <= 0) return
        val prefix = replayVoiceStart
        if (token.utteranceID == replayVoiceLine && prefix != null && prefix + replayedSamples >= firstPublic) return
        val start = token.historyStartSample ?: token.speechStartSample
        val end = token.speechEndSample
        if (start != null && start >= firstPublic) {
            untimedReplayOpen = false
            return
        }
        // Until new audio arrives, even an untimed result is private.
        if (currentEngine !is HomeServerEngine && start == null && !untimedReplayOpen && recentAudio.totalAppended > historyResumedAt &&
            (end == null || end > firstPublic)
        ) return
        onPrivateLine?.invoke(token.utteranceID)
        if (token.isFinal && end != null && end >= firstPublic) untimedReplayOpen = false
    }

    /**
     * The lines the engine that failed never finished were kept, cut off,
     * and the replay hears the same speech again: once the replay shows
     * words, those lines go, so nothing is on screen or saved twice. Only
     * lines that began inside the replayed audio go; one that began before
     * it keeps its earlier words. A replay that shows no words before
     * [REPLAY_WORDS_GRACE_SECONDS] of live audio have passed (see
     * [replaying]) keeps the lines for good: words after that are the
     * live speech's.
     */
    private fun dropLinesTheReplayRewrites() {
        if (replayedLines.isEmpty()) return
        val gone = replayedLines
        replayedLines = emptySet()
        shownLines = ChunkedList.of(segments.filter { it.id !in gone })
        onCaptionsChanged?.invoke()
    }

    /**
     * The replay, a fifth of a second at a time, then the live audio. Cold,
     * so it holds nothing beyond the replay itself: the live audio waits in
     * the fan-out's own bounded channel meanwhile.
     */
    private fun replaying(replay: FloatArray, live: Flow<FloatArray>, run: UUID, byPulls: ReplayCrossing?): Flow<FloatArray> = flow {
        val step = (SAMPLE_RATE / 5).toInt()
        for (start in replay.indices step step) emit(replay.copyOfRange(start, minOf(start + step, replay.size)))
        var liveFed = 0L
        val grace = (REPLAY_WORDS_GRACE_SECONDS * SAMPLE_RATE).toLong()
        live.collect { chunk ->
            emit(chunk)
            val before = liveFed
            liveFed += chunk.size
            if (byPulls != null && before < grace && liveFed >= grace) {
                scope.launch { endReplayOverlap(run) }
            }
        }
    }

    /**
     * Only the replay of the current run may end the overlap check: an
     * older replay can't end a newer one. A line open when it ends is
     * finished first (see [finishCrossedOverlap]).
     */
    private fun endReplayOverlap(run: UUID) {
        if (runID != run) return
        untimedReplayOpen = false
        // A replay still owed a finished line is the engine's to write, however late: see `endsReplayOverlapAtLiveSpeech`.
        if (replayOwedUntil != null) return
        if (replayUtterance != null) {
            replayGraceCrossedMidUtterance = true
            return
        }
        replayedLines = emptySet()
        replayDedupe = emptyList()
    }

    /**
     * The replay starts before the home computer's last line, so the
     * phone's first utterance usually begins with the tail of that line
     * and then carries on with new speech. Returns [cleaned] without the
     * words that were already shown, or null when nothing new is left.
     * Every update of that utterance is trimmed again, so the words after
     * the overlap are kept as they arrive. A line that is only the first
     * words of the last one, or that merely starts with its last word, is
     * new speech and stays.
     */
    private fun trimmingReplayedWords(token: TranscriptToken, cleaned: String): String? {
        if (replayDedupe.isEmpty()) return cleaned
        // A disconnect can finish a hidden preview long after the next
        // speaker started. The guest can repeat its words verbatim.
        if (endsReplayOverlapAtLiveSpeech(token) || (replayDedupeHidden && !visibility.enabled)) {
            replayUtterance = null
            replayDedupe = emptyList()
            replayVoiceStart = null
            return cleaned
        }
        val raw = splitWords(cleaned)
        val words = raw.map { trimmingPunctuation(it).lowercase() }
        if (words.isEmpty()) return cleaned
        val known = replayDedupe.map { it.lowercase() }
        val ongoing = replayUtterance == token.utteranceID
        if (replayUtterance != null && !ongoing) {
            replayDedupe = emptyList()
            replayUtterance = null
            return cleaned
        }
        val overlap = (minOf(words.size, known.size) downTo 1).firstOrNull { known.takeLast(it) == words.take(it) } ?: 0
        val wholeLine = overlap == words.size
        val weak = overlap == 1 && known.size > 1
        if (overlap == 0 || (weak && !(wholeLine && !token.isFinal) && !ongoing)) {
            replayDedupe = emptyList()
            replayUtterance = null
            return cleaned
        }
        replayUtterance = token.utteranceID
        if (token.isFinal) {
            replayDedupe = emptyList()
            replayUtterance = null
        }
        if (wholeLine) return null
        if (replayVoiceStart != null) replayVoiceLine = token.utteranceID
        return raw.drop(overlap).joinToString(" ")
    }

    companion object {
        const val IDLE_CHECK_SECONDS = 1.0
        private const val UNEXPECTED_MESSAGE_LIMIT = 200
        private const val HOME_SILENT_SECONDS = 60.0

        /** Watchdog failures of her pick in a row before the phone's own microphone takes over. */
        const val FALLBACK_AFTER_FAILURES = 2
        private val WHITESPACE = Regex("\\s+")
        private const val WINDOWS_TO_CONFIRM_SPEAKER_CHANGE = 2
        private const val MAX_SPLIT_ROUTES = 64
        private const val EMBEDDING_WINDOW_SECONDS = 1.5
        private const val SAMPLE_RATE = 16_000.0
        internal const val REPLAY_MARGIN_SECONDS = 2.0
        private const val REPLAY_PAUSE_STEPS = 7
        internal const val REPLAY_MAX_SECONDS = 20.0
        private const val REPLAY_WORDS_GRACE_SECONDS = 8.0
        private const val MAX_KEYWORD_HITS = 50
        private const val MAX_SOUND_ALERTS = 30
        private const val MINIMUM_SPEECH_FRACTION_FOR_EMBEDDING = 0.4
        private const val MINIMUM_PARTIAL_SPEECH_SAMPLES = 6_400
        private const val PARTIAL_WINDOW_SILENCE_SAMPLES = 4_800
        private const val RECENT_SPEECH_CLUSTER_SECONDS = 4.0
        private const val UTTERANCE_EMBEDDING_LIMIT = 64
        private const val LINE_SPAN_LIMIT = 64
        private const val AWAITED_VOICE_LIMIT = 32

        /** The letters of [text] as a reader counts them, so a niqqud mark is part of its letter, as Swift counts Characters. */
        private fun letters(text: String): List<String> {
            val breaks = BreakIterator.getCharacterInstance(Locale.ROOT)
            breaks.setText(text)
            val found = ArrayList<String>()
            var start = breaks.first()
            var end = breaks.next()
            while (end != BreakIterator.DONE) {
                found.add(text.substring(start, end))
                start = end
                end = breaks.next()
            }
            return found
        }

        private fun editDistance(a: List<String>, b: List<String>): Int {
            val row = IntArray(b.size + 1) { it }
            for (i in a.indices) {
                var diagonal = row[0]
                row[0] = i + 1
                for (j in b.indices) {
                    val above = row[j + 1]
                    row[j + 1] = minOf(above + 1, row[j] + 1, diagonal + if (a[i] == b[j]) 0 else 1)
                    diagonal = above
                }
            }
            return row[b.size]
        }

        /**
         * How long after a sound the classifier may still be reporting it: its
         * window is about a second long.
         */
        internal const val SOUND_REPORT_DELAY_SECONDS: Double = 1.5

        internal const val MICROPHONE_CHANGE_RETRY_SECONDS: Double = 30.0

        /**
         * Sounds alone whose microphone stopped are tried again after each
         * of these waits, about ten minutes in all, then stop and say so.
         * A night of a minute or more of listening starts the count again.
         */
        internal val SOUNDS_ONLY_RETRY_SECONDS = listOf(1.0, 3.0, 10.0, 30.0, 60.0, 120.0, 300.0)
        /** The retries, four seconds in all, before the status stops saying that sounds are listened for. */
        internal const val SOUNDS_ONLY_QUIET_RETRIES = 2
        internal const val SOUNDS_ONLY_HEALTHY_SECONDS = 60.0
        internal const val SOUNDS_ONLY_STALL_CHECK_SECONDS = 2.0
        internal const val SOUNDS_ONLY_STALL_CHECKS = 3

        /**
         * Exact zeros for this long, in sounds-only listening, warn that the
         * microphone sends only silence. Captions stop after 8 s of it; here
         * the wait is longer because only a warning is raised (it clears
         * by itself) and a night should not be flagged by a short dropout.
         */
        internal const val SOUNDS_ONLY_SILENCE_SECONDS = 30.0

        /**
         * Below this likeness to the recording's own average, a window is
         * taken for someone else: the TV, or a relative talking over her.
         */
        internal const val ENROLLMENT_OUTLIER_BELOW: Float = 0.3f

        /**
         * A voice print needs this many windows of speech, about 4.5 seconds
         * of someone talking, to be worth keeping.
         */
        internal const val MINIMUM_ENROLLMENT_WINDOWS = 3

        private fun stepName(phase: PipelinePhase): String = when (phase) {
            PipelinePhase.Idle -> "idle"
            PipelinePhase.RequestingMicrophonePermission -> "asking for the microphone"
            is PipelinePhase.PreparingEngine -> {
                val progress = phase.progress
                val model = progress.detail?.let { " $it" } ?: ""
                "engine: ${progress.stage.rawValue}$model${if (progress.isFirstTime) " (setting up for this phone)" else ""}"
            }
            PipelinePhase.StartingAudio -> "starting audio"
            PipelinePhase.Listening -> "listening"
            PipelinePhase.Paused -> "paused"
            is PipelinePhase.Failed -> "failed"
        }

        private fun isPunctuation(codePoint: Int): Boolean = when (Character.getType(codePoint).toByte()) {
            Character.CONNECTOR_PUNCTUATION, Character.DASH_PUNCTUATION, Character.START_PUNCTUATION,
            Character.END_PUNCTUATION, Character.INITIAL_QUOTE_PUNCTUATION, Character.FINAL_QUOTE_PUNCTUATION,
            Character.OTHER_PUNCTUATION,
            -> true
            else -> false
        }

        private fun trimmingPunctuation(word: String): String {
            val scalars = word.codePoints().toArray()
            var from = 0
            var to = scalars.size
            while (from < to && isPunctuation(scalars[from])) from++
            while (to > from && isPunctuation(scalars[to - 1])) to--
            return String(scalars, from, to - from)
        }

        private fun isBlank(text: String): Boolean {
            val scalars = text.codePoints().toArray()
            return scalars.all { Character.isWhitespace(it) || Character.isSpaceChar(it) || it == 0x85 }
        }

        private fun splitWords(text: String): List<String> {
            val words = ArrayList<String>()
            val current = StringBuilder()
            var index = 0
            while (index < text.length) {
                val codePoint = text.codePointAt(index)
                index += Character.charCount(codePoint)
                if (Character.isWhitespace(codePoint) || Character.isSpaceChar(codePoint) || codePoint == 0x85) {
                    if (current.isNotEmpty()) {
                        words.add(current.toString())
                        current.setLength(0)
                    }
                } else {
                    current.appendCodePoint(codePoint)
                }
            }
            if (current.isNotEmpty()) words.add(current.toString())
            return words
        }

        private fun comparableWords(text: String): List<String> = splitWords(text).map { trimmingPunctuation(it) }

        /**
         * [text] without the words that are the cleared ones said again, or
         * null when nothing else is left.
         *
         * The finished line is often written a little differently from the
         * live one that was cleared (a stronger final pass changes a word's
         * gender or prefix), and cutting only the exactly shared first words
         * brought the rest of the cleared sentence back. The start of [text]
         * is lined up with [cleared] word by word instead, and the cut goes
         * where they match best, as long as no more than a third of the
         * cleared words differ. Rewritten further than that, the line comes
         * back whole: a repeat is better than a loss. Also returns how many of
         * the cleared words [text] accounted for.
         */
        internal fun wordsAfter(text: String, cleared: List<String>): Pair<String?, Int> {
            val matched = wordsAfterOrNull(text, cleared)
            if (matched != null) return matched
            val words = splitWords(text)
            if (words.isEmpty()) return Pair(null, 0)
            // A recognizer can join cleared words. Cut inside a word only for
            // scripts that run words together, never "no" from "north".
            var prefix = cleared.joinToString("")
            for ((index, word) in words.withIndex()) {
                if (prefix.isEmpty()) break
                val part = trimmingPunctuation(word)
                if (prefix.startsWith(part)) {
                    prefix = prefix.drop(part.length)
                    if (prefix.isNotEmpty()) continue
                    if (index + 1 >= cleared.size) break
                    return Pair(words.drop(index + 1).joinToString(" ").ifEmpty { null }, cleared.size)
                }
                if (!word.startsWith(prefix)) break
                val last = prefix.codePointBefore(prefix.length)
                val unspaced = Character.isIdeographic(last) || last in 0x3040..0x30FF ||
                    last in 0x0E00..0x0EFF || last in 0x1000..0x109F || last in 0x1780..0x17FF
                if (!unspaced) break
                val boundary = java.text.BreakIterator.getCharacterInstance()
                boundary.setText(word)
                if (!boundary.isBoundary(prefix.length)) break
                val rest = listOf(word.drop(prefix.length)) + words.drop(index + 1)
                return Pair(rest.joinToString(" "), cleared.size)
            }
            return Pair(words.joinToString(" "), cleared.size)
        }

        /**
         * The rest of a sentence the engine rewrote too much to line up with
         * the [spoken] words: first by the words joined ("can not" said,
         * "Cannot go" sent), else the cut with the fewest edits within two
         * words of the number said, ties going to the one nearest it.
         */
        internal fun wordsAfterUnmatched(text: String, spoken: List<String>): String? {
            val words = splitWords(text)
            if (words.isEmpty()) return null
            val comparable = words.map { trimmingPunctuation(it) }
            val spokenJoined = spoken.joinToString("").lowercase()
            var joined = ""
            for ((index, word) in comparable.withIndex()) {
                joined += word.lowercase()
                if (joined == spokenJoined) {
                    return if (index + 1 < words.size) words.subList(index + 1, words.size).joinToString(" ") else null
                }
                if (joined.length > spokenJoined.length) break
            }
            var previous = IntArray(comparable.size + 1) { it }
            for ((i, word) in spoken.withIndex()) {
                val row = IntArray(comparable.size + 1)
                row[0] = i + 1
                for (k in 1..comparable.size) {
                    row[k] = minOf(previous[k] + 1, row[k - 1] + 1, previous[k - 1] + (if (comparable[k - 1] == word) 0 else 1))
                }
                previous = row
            }
            // A cut that leaves words for the second person wins a tie; one that
            // takes every revised word needs strictly fewer edits.
            var cut = minOf(spoken.size, comparable.size)
            var cost = previous[cut]
            val low = minOf(maxOf(0, spoken.size - 2), comparable.size)
            for (candidate in low..minOf(comparable.size, spoken.size + 2)) {
                val candidateCost = previous[candidate]
                val leaves = candidate < comparable.size
                val cutLeaves = cut < comparable.size
                val nearer = kotlin.math.abs(candidate - spoken.size) < kotlin.math.abs(cut - spoken.size)
                val better = candidateCost < cost ||
                    (candidateCost == cost && ((leaves && !cutLeaves) || (leaves == cutLeaves && nearer)))
                if (better) {
                    cost = candidateCost
                    cut = candidate
                }
            }
            return if (cut < words.size) words.subList(cut, words.size).joinToString(" ") else null
        }

        /** [wordsAfter], or null when [text] does not start like [cleared] closely enough to tell. */
        internal fun wordsAfterOrNull(text: String, cleared: List<String>, speakerBoundary: Boolean = false): Pair<String?, Int>? {
            val words = splitWords(text)
            if (words.isEmpty()) return Pair(null, 0)
            val comparable = words.map { trimmingPunctuation(it) }
            // edits[i][k]: the words to change, add or drop to turn the first
            // i cleared words into the first k words of `text`.
            val edits = ArrayList<IntArray>()
            edits.add(IntArray(comparable.size + 1) { it })
            for ((i, word) in cleared.withIndex()) {
                val row = IntArray(comparable.size + 1)
                row[0] = i + 1
                for (k in 1..comparable.size) {
                    row[k] = minOf(
                        edits[i][k] + 1,
                        row[k - 1] + 1,
                        edits[i][k - 1] + (if (comparable[k - 1] == word) 0 else 1),
                    )
                }
                edits.add(row)
            }
            var bestEdits = -1
            var bestCut = -1
            var bestClearedWords = -1
            fun consider(clearedWords: Int, cut: Int) {
                val cost = edits[clearedWords][cut]
                if (cost > clearedWords / 3) return
                // A tied deletion would hand the replacement to the next speaker.
                val replaces = speakerBoundary && cut == cleared.size
                if (bestEdits >= 0 && (bestEdits < cost || (bestEdits == cost && !replaces && bestCut <= cut))) return
                bestEdits = cost
                bestCut = cut
                bestClearedWords = clearedWords
            }
            // Words after the cut are new only once all of the cleared ones
            // are accounted for; a `text` that is all old may still stop short.
            for (cut in 0 until comparable.size) {
                consider(cleared.size, cut)
            }
            for (clearedWords in 0..cleared.size) {
                consider(clearedWords, comparable.size)
            }
            if (bestEdits < 0) return null
            if (bestCut >= words.size) return Pair(null, bestClearedWords)
            return Pair(words.subList(bestCut, words.size).joinToString(" "), bestClearedWords)
        }

        private fun averagePrint(windows: List<FloatArray>, embedder: SpeakerEmbedding, sampleRate: Double): FloatArray? {
            // Made the way live speech is matched: 1.5 s windows, only those
            // with enough speech in them, averaged. One print of the whole
            // recording mixed the pauses between sentences into the voice,
            // and a recording nobody spoke in still became a "voice".
            val prints = ArrayList<FloatArray>()
            for (window in windows) {
                // A print with a NaN in it can't be compared, and can't be
                // saved either (JSON has no NaN): one would make every later
                // settings save fail.
                val embedding = embedder.embed(window, sampleRate)
                if (embedding == null || embedding.isEmpty() || !embedding.all { it.isFinite() } ||
                    (prints.isNotEmpty() && embedding.size != prints[0].size)
                ) {
                    continue
                }
                prints.add(embedding)
            }
            if (prints.size < MINIMUM_ENROLLMENT_WINDOWS) return null
            return consistentAverage(prints)
        }

        /**
         * The average voice, leaving out the windows that don't sound like
         * the rest. Without it the TV the enrolling screen invites her to
         * leave on was blended into the saved voice. When most windows would
         * go, the whole average is kept: it was the only answer before.
         */
        internal fun consistentAverage(prints: List<FloatArray>): FloatArray {
            fun mean(list: List<FloatArray>): FloatArray {
                val sum = FloatArray(list[0].size)
                for (print in list) for (index in sum.indices) sum[index] += print[index]
                return FloatArray(sum.size) { sum[it] / list.size.toFloat() }
            }
            val all = mean(prints)
            val alike = prints.filter { cosineSimilarity(it, all) >= ENROLLMENT_OUTLIER_BELOW }
            if (alike.size < MINIMUM_ENROLLMENT_WINDOWS || alike.size * 2 <= prints.size) return all
            return mean(alike)
        }

        /**
         * [samples] cut into embedding windows, keeping those that hold as
         * much speech as live matching asks for. Fed through a voice detector
         * in chunks about the size the microphone delivers.
         */
        internal fun speechWindows(samples: FloatArray): List<FloatArray> {
            val chunkSize = 800
            val windowSamples = (EMBEDDING_WINDOW_SECONDS * SAMPLE_RATE).toInt()
            val detector = EnergyVoiceDetector()
            val windows = ArrayList<FloatArray>()
            var buffer = FloatList()
            var speechSamples = 0
            var offset = 0
            while (offset < samples.size) {
                val end = minOf(offset + chunkSize, samples.size)
                val chunk = samples.copyOfRange(offset, end)
                buffer.append(chunk)
                if (detector.isSpeech(chunk)) {
                    speechSamples += chunk.size
                }
                if (buffer.size >= windowSamples) {
                    if (speechSamples.toDouble() / buffer.size.toDouble() >= MINIMUM_SPEECH_FRACTION_FOR_EMBEDDING) {
                        windows.add(buffer.toFloatArray())
                    }
                    buffer = FloatList()
                    speechSamples = 0
                }
                offset = end
            }
            return windows
        }

        /** Swift's `String(describing:)` of the errors the engines throw, for the diagnostics text. */
        private fun describe(error: Throwable): String = when (error) {
            CloudSpeechError.KeyMissing -> "keyMissing"
            CloudSpeechError.KeyRejected -> "keyRejected"
            CloudSpeechError.OutOfCredit -> "outOfCredit"
            CloudSpeechError.RateLimited -> "rateLimited"
            CloudSpeechError.Offline -> "offline"
            CloudSpeechError.SecureLinkFailed -> "secureLinkFailed"
            is CloudSpeechError.ServerTrouble -> "serverTrouble(status: ${error.status})"
            CloudSpeechError.BadReply -> "badReply"
            else -> error.toString()
        }

        /** C's `%g`: six significant digits, no trailing zeros. */
        private fun formatG(value: Double): String {
            if (value == 0.0) return "0"
            if (!value.isFinite()) return value.toString()
            val rounded = BigDecimal(value).round(MathContext(6))
            val exponent = rounded.precision() - rounded.scale() - 1
            if (exponent < -4 || exponent >= 6) {
                val digits = rounded.unscaledValue().abs().toString().trimEnd('0').ifEmpty { "0" }
                val mantissa = if (digits.length > 1) "${digits[0]}.${digits.substring(1)}" else digits
                val sign = if (value < 0) "-" else ""
                val exponentText = (if (exponent < 0) "-" else "+") + Math.abs(exponent).toString().padStart(2, '0')
                return "$sign${mantissa}e$exponentText"
            }
            return rounded.stripTrailingZeros().toPlainString()
        }
    }
}

/** One keyword spotted in one caption line, as shown in the alert strip. */
data class KeywordHit(
    val id: UUID = UUID.randomUUID(),
    val segmentID: UUID,
    val match: KeywordMatch,
    val timestamp: Double,
)

/**
 * Counts live audio the engine has decoded past a replay and the tokens
 * the pipeline has handled, so the grace ends only after the words the
 * decoding found before it. Reports come from the engine's own thread.
 */
private class ReplayCrossing {
    private val lock = Any()
    private var liveDecoded = 0
    private var tokensHandled = 0
    private var crossingAfter: Int? = null
    private var graceEnd = Long.MAX_VALUE
    private var crossed = false

    fun setGraceEnd(position: Long) = synchronized(lock) { graceEnd = position }

    /**
     * True once, for a token whose speech begins after the grace: its words
     * are live speech, so the crossing happens before they are handled, and
     * a report waiting for the tokens before it has nothing left to do.
     * Null (the engine says nothing) never counts.
     */
    fun beginsAfterGrace(start: Int?): Boolean = synchronized(lock) {
        if (start == null || start < graceEnd || crossed) return false
        crossed = true
        crossingAfter = null
        true
    }

    /** True once, on the report that takes decoded live audio past [grace]; the crossing then waits for [tokens] to be handled. */
    fun decodedLive(count: Int, grace: Long, tokens: Int): Boolean = synchronized(lock) {
        val before = liveDecoded
        liveDecoded = maxOf(before, count)
        if (before >= grace || liveDecoded < grace || crossed) return false
        crossingAfter = tokens
        true
    }

    /** Counts one handled token; true when that makes a waiting crossing due. */
    fun tokenHandled(): Boolean {
        synchronized(lock) { tokensHandled += 1 }
        return crossingDue()
    }

    /** True once, when a crossing is waiting and all tokens before it were handled. */
    fun crossingDue(): Boolean = synchronized(lock) {
        val after = crossingAfter ?: return false
        if (tokensHandled < after) return false
        crossingAfter = null
        crossed = true
        true
    }
}
