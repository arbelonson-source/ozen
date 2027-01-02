import Foundation
import Observation

/// The live pipeline: microphone permission → audio session and input list
/// → engine preparation (with progress) → capture → tokens fanned into
/// caption segments and speaker clusters. Every step lands in `phase`, in
/// order, so the screen always reflects what's actually happening.
///
/// Why the order matters: the first build prepared the engine *before*
/// touching audio, which meant the mic picker sat empty and the status
/// said "not checked" for the whole multi-minute Whisper download. Here the
/// audio session (cheap) comes first, so microphones are listed within a
/// second of launch, and the slow engine step reports progress the whole
/// time.
///
/// Portable on purpose: every dependency is a protocol, so this entire
/// sequence — including failure paths and engine hot-swapping — is unit
/// tested on Linux with fakes before it ever meets a real device.
@MainActor
@Observable
public final class CaptionPipeline {
    public private(set) var phase: PipelinePhase = .idle {
        didSet {
            // Download progress moves many times a second; only a change
            // of step is news.
            noteStep(from: oldValue)
            if phase.isListening {
                networkReturnReset.clear()
                deferredNetworkReturn?.cancel()
                deferredNetworkReturn = nil
            }
            reviewRouting()
            guard oldValue.preparationProgress == nil || phase.preparationProgress == nil else { return }
            onPhaseChange?(phase)
        }
    }
    public private(set) var segments: [TranscriptSegment] = []
    public private(set) var availableInputs: [AudioInputDescriptor] = []
    public private(set) var selectedInputUID: String?
    public private(set) var activeEngineKind: TranscriptionEngineKind?
    public private(set) var speakerClusters: [SpeakerCluster] = []
    public private(set) var stats = PipelineStats()
    /// Lines finished since launch, as `stats.segmentsCommitted`, but
    /// observed on its own: `stats` changes with every chunk of audio, and
    /// a caption screen that read it to hear of finished lines was drawn
    /// again ten or more times a second, silence included. It also moves
    /// when a line finished on the stale-commit guess finishes again (see
    /// `noteFinished`), which `segmentsCommitted` counts once.
    public private(set) var committedLineCount = 0
    /// When listening last began, as `stats.sessionStartedAt`, observed on
    /// its own for the same reason.
    public private(set) var listeningStartedAt: TimeInterval?
    /// Alert sounds heard too faintly to alert, for the diagnostics report.
    public private(set) var soundNearMisses = SoundNearMisses()
    /// The classifier confidence a sound needs to raise an alert.
    public var soundAlertConfidence: Double { soundPolicy.minimumConfidence }
    /// Failures, retries and recoveries in order, for the diagnostics report.
    public private(set) var eventLog = PipelineEventLog()
    /// Called with each event as it is kept, for the journal on disk.
    public var onEvent: ((PipelineEvent) -> Void)?
    @ObservationIgnored private var stepBeganAt: TimeInterval?

    /// Keywords the reader asked to be told about, as they're spotted in
    /// captions. Each entry fires once per utterance (partial updates of
    /// the same sentence don't re-fire), newest last, capped so a long
    /// evening never grows this without bound.
    public private(set) var keywordHits: [KeywordHit] = []
    /// Segments that contain at least one keyword hit, for highlighting.
    public private(set) var keywordHitSegmentIDs: Set<UUID> = []
    private var handFixes: [UUID: WordFixes.HandEdits] = [:]
    /// A voice sample for a speaker profile is being recorded.
    public private(set) var isRecordingVoice = false
    /// An external microphone went away mid-conversation and the phone's
    /// own took over: said on screen, since captions get worse quietly.
    public private(set) var microphoneDrop = MicrophoneDropNotice()
    private var lastSelectedInput: AudioInputDescriptor?
    /// Her own pick is listed but the recording comes from another input
    /// for longer than `RoutedElsewhere.settleSeconds`, or captions fell
    /// back to the phone's own microphone after the pick stopped sending
    /// sound. Said on screen, since the captions then come from somewhere
    /// else.
    public private(set) var routedElsewhere: RoutedElsewhere?
    @ObservationIgnored private var routingCandidate: RoutedElsewhere?
    @ObservationIgnored private(set) var routingTask: Task<Void, Never>?
    /// How the settle time of a routing mismatch is waited out, so a test
    /// decides when it has passed.
    @ObservationIgnored var routingSettleWait: @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    /// Her own pick stopped sending sound `fallbackAfterFailures` times in
    /// a row, so captions listen through the phone's own microphone until
    /// she picks one, the pick comes back after going away, or captions
    /// stop. The saved pick is never changed.
    @ObservationIgnored private var fallback: RoutedElsewhere?
    @ObservationIgnored private var failingPick: String?
    @ObservationIgnored private var pickFailures = 0
    @ObservationIgnored private var pickLeftTheList = false
    /// Watchdog failures of her pick in a row before the phone's own
    /// microphone takes over.
    public static let fallbackAfterFailures = 2
    /// Doorbell/siren/kettle alerts that passed `soundPolicy`, newest last.
    public private(set) var soundAlerts: [SoundAlert] = []
    /// The alert the caption screen shows, buzzes for and reads out: the
    /// newest, except that a weaker label from the same classifier reading
    /// (a smoke alarm also scored as an alarm clock) doesn't take the
    /// stronger one's place. Dismissing a banner leaves it as it is, so the
    /// alert before it isn't replayed as if it had just been heard.
    public private(set) var screenSoundAlert: SoundAlert?
    private var screenSoundAlertRaisedAt: TimeInterval?
    /// Alerts delivered to `onSoundAlert` that did not become
    /// `screenSoundAlert` (a doorbell heard with a smoke alarm): each still
    /// needs its own buzz and announcement. `ownCueSerial` changes when one
    /// is added; the screen takes them with `takeOwnCueSoundAlerts()`.
    private var ownCueSoundAlerts: [(alert: SoundAlert, queuedAt: TimeInterval)] = []
    public static let ownCueMaxAge: TimeInterval = 5
    public private(set) var ownCueSerial = 0
    /// The alert whose banner the screen shows. A lesser sound heard while
    /// it lasts is `screenSoundAlert` (it buzzes and is read out) but
    /// doesn't take the banner (`SoundAlert.takesBanner(from:)`): closing a
    /// covering screen handed the banner to the kettle, not the alarm.
    public private(set) var bannerSoundAlert: SoundAlert?
    private var bannerSoundAlertRaisedAt: TimeInterval?

    /// Tunable from Settings without a restart.
    public var soundPolicy: SoundEventPolicy
    private var soundsIgnoredFrom: TimeInterval = 0
    private var soundsIgnoredUntil: TimeInterval = 0
    private var buzzingFrom: TimeInterval = 0
    private var buzzingUntil: TimeInterval = 0

    /// The settings the running (or last-run) session was started with.
    /// Engine/model/language changes need a restart; input changes don't.
    public private(set) var activeSettings: AppSettings?
    /// Cloud captions stopped for something only a person can fix (no
    /// key, no credit) or no internet, and the phone's own model, already
    /// downloaded, took over. Lasts until captions are next started with
    /// the chosen settings; the saved choice itself is never changed.
    public private(set) var isCoveringForCloud = false
    /// The phone model whose last load ended the app. Remote retries can still use another backup.
    public var heldBackupVariant: String?
    /// Why the phone's model took over, while it covers: a refused home
    /// server pairing code needs someone to re-enter it, an unreachable
    /// server doesn't.
    public private(set) var coverReason: EngineUnavailability.Kind?
    /// What the failure that made the phone cover said, so the screen can tell a changed pairing from a wrong or missing code.
    public private(set) var coverDetail: String?
    /// While the phone covers for a home computer it couldn't reach, how
    /// often to look whether the computer is back. Without it a single
    /// dropped connection kept a phone that is never stopped on its own
    /// model for good.
    public var homeServerRecheckSeconds: Double = 60
    /// A computer that restarted is back within seconds, and talk that never
    /// goes quiet needs answers in a row, a minute apart: after the phone's
    /// model takes over, checks start this far apart for
    /// `homeServerReturnSeconds`, however long each one takes to give up.
    /// Once it answers, the answers still missing for a switch at a breath
    /// are asked for this far apart too. Not for a computer that keeps dropping, which
    /// keeps its longer wait.
    public var homeServerReturnCheckSeconds: Double = 5
    public var homeServerReturnSeconds: Double = 60
    var homeClock: () -> ContinuousClock.Instant = { .now }
    var homeServerCheckSleep: @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    /// With no backup on the phone, captions stop when the home computer
    /// can't be reached, and once the quick retries run out it is asked
    /// this often. Shorter than the switch-back minute: here nothing is
    /// being captioned meanwhile, and a computer that woke up just after a
    /// check left her without captions for most of a minute more (44 s in
    /// a drill with the real server). A check is one connection attempt.
    /// After two minutes out of sight the checks come further apart (see
    /// `WaitingPace`).
    public var homeServerWaitSeconds: Double = 15
    /// The cloud counterpart of `homeServerWaitSeconds`: with a cloud engine
    /// chosen, no model on the phone to take over and the quick retries used
    /// up, the cloud is asked this often and captions start once it answers.
    /// Calmer than the home computer's 15 s: the cloud is asked over the
    /// internet, and an outage there rarely ends within seconds. Out of
    /// sight it too is asked less often after two minutes.
    public var cloudWaitSeconds: Double = 30
    var waitingSteadySeconds = WaitingPace.steadySeconds
    var waitingLongestSeconds = WaitingPace.longestSeconds
    /// The captions are on screen, as the app reports it. Waiting captions
    /// then keep asking at their first, quick pace, and coming back in
    /// sight asks at once (see `sleepBeforeNextCheck`).
    public var watched = false {
        didSet {
            if watched, !oldValue { cutWaitShort() }
        }
    }
    private var waitNudges = 0
    private var waitSleep: Task<Void, Never>?

    private static let cloudProblemsForAPerson: Set<EngineUnavailability.Kind> = [.cloudKeyNeeded, .cloudOutOfCredit, .cloudLanguageNotCovered]
    /// While the phone covers for the cloud after losing the internet, how
    /// often to look whether it can be reached again. Without it, a single
    /// dropped connection kept a phone that is never stopped on its own
    /// model for good -- the weaker, more battery-hungry choice -- until
    /// someone restarted the app.
    public var cloudRecheckSeconds: Double = 60
    /// How long a download waits for the system's first word on the network.
    public var networkFirstReportWaitSeconds: Double = 2
    /// Only switch back after this long without new words or speech, so a
    /// sentence isn't cut in half.
    public var homeServerSwitchBackQuietSeconds: Double = 2
    /// What the phone's model waits through while it loads, when it is not
    /// a first set-up, before the screen says it can take a few minutes:
    /// 15 seconds. A test holds it until it has seen the plain "loading",
    /// which a busy machine could otherwise sleep straight through.
    public var slowLoadWait: @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(15)) }
    /// How long a download may send no progress before its time left is
    /// taken off the screen: at least this long, and `downloadQuietGaps`
    /// times its usual gap between reports, so a slow connection that
    /// reports every 20 seconds doesn't make it flicker. At the end of the
    /// recommended model's download the files are checked and compiled
    /// with no progress for a minute or more, and the last estimate, "less
    /// than a minute left", stayed on screen all that time.
    public var downloadQuietSeconds: Double = 30
    public var downloadQuietGaps: Double = 3
    /// How the quiet time above is waited out, so a test decides when it
    /// has passed instead of racing a busy machine's real clock.
    public var downloadQuietWait: @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    /// After this many checks in a row found it back, switch at the next
    /// finished line even without a quiet moment: a TV or a lively table
    /// may never go quiet for long, and every minute on the phone's own
    /// model is a minute of weaker captions.
    public var switchBackAfterAnsweredChecks = 3
    /// That switch still waits for a breath this long since the last
    /// speech: the phone's model writes nothing for the first second or
    /// so of a sentence, and switching then loses its start.
    public var switchBackBreathSeconds: Double = 0.4
    /// How long a breath is looked for after a check that allows that
    /// switch, before waiting for the next check a minute later.
    public var switchBackBreathWaitSeconds: Double = 10
    /// How the cloud checks and that breath are waited for, so a test
    /// decides when the time has passed.
    public var cloudRecheckSleep: @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    /// A computer that answers the check but drops again soon after
    /// captions went back to it (one that hangs on audio stalls for 35 s
    /// first) would otherwise be switched to every minute, each time
    /// costing her half a minute of captions. Every drop within this long
    /// of switching back doubles the wait before the next try, up to 16
    /// times; a drop after a good stretch starts over.
    public var homeServerFlapWindowSeconds: Double = 300
    private var homeServerSwitchedBackAt: ContinuousClock.Instant?
    private var homeServerFlaps = 0
    public var currentHomeServerRecheckSeconds: Double {
        homeServerRecheckSeconds * Double(1 << homeServerFlaps)
    }
    /// The same for the cloud: a connection that answers the check but
    /// drops again soon after switching back doubles the wait, up to 16x.
    public var cloudFlapWindowSeconds: Double = 300
    private var cloudSwitchedBackAt: ContinuousClock.Instant?
    private var cloudFlaps = 0
    /// A phone back online asks the cloud at once instead of at the next
    /// `cloudRecheckSeconds`, and for a few checks after, this far apart:
    /// the first may come before the connection carries anything, and talk
    /// that never goes quiet needs answers in a row. Not for a connection
    /// that keeps dropping, which keeps its longer wait.
    public var cloudReturnCheckSeconds: Double = 5
    private var connectionReports = 0
    private var lastCloudNetworkReturn: TimeInterval?
    private var homeComputerTriedAfterPhoneModel = false
    public var currentCloudRecheckSeconds: Double {
        cloudRecheckSeconds * Double(1 << cloudFlaps)
    }
    private var coveredSettings: AppSettings?
    /// The last half-minute of microphone sound, in memory only, so that
    /// "mark a problem" can keep what was actually heard. Cleared when
    /// captions stop.
    private let recentAudio = SharedRecentAudio(seconds: 30, sampleRate: 16_000)
    public var recentAudioSamples: [Float] { recentAudio.tail(since: markedSoundStart, maxSamples: .max) }
    @ObservationIgnored private var markedSoundStart = 0
    /// The sound so far belongs to the conversation before: a problem marked
    /// in the next one keeps none of it.
    public func forgetRecentSound() { markedSoundStart = recentAudio.totalAppended }
    private var sessionAudioStart = 0
    private var replayFloor = 0
    @ObservationIgnored private var matchedReaderAudio = IndexSet()
    @ObservationIgnored private var excludedReaderAudio = IndexSet()
    @ObservationIgnored private weak var activeReplayReader: ReplayReader?
    @ObservationIgnored private var replaySpeech = IndexSet()
    @ObservationIgnored private var replayDedupeID: UUID?
    @ObservationIgnored private var replayWindow = 0..<0
    private var replayOrigin: Int { replayWindow.lowerBound }
    private var lastFinalHeard: (id: UUID, position: Int, text: String, endedAt: Int, speechEnd: Int?)?
    private var cutOffHeard: (id: UUID, position: Int, text: String)?
    private var pendingReplay: [Float] = []
    private var pendingReplayDedupe: [String] = []
    private var replayDedupe: [String] = []
    private var replayPrefixEnd: Int?
    private var replayUtterance: UUID?
    private var replayGraceCrossedMidUtterance = false
    private var pendingReplayedLines: Set<UUID> = []
    private var replayedLines: Set<UUID> = []
    private var utteranceFirstHeard: [UUID: Int] = [:]
    /// Where a replay begins in `recentAudio`, the last line's words it
    /// leaves out, and when each open line was first heard. A start that
    /// ends before its engine hears the replay (a phone model that fails to
    /// load) leaves its own in `unheardReplayFrom`: the next cover replays
    /// from there, not from the failed start's beginning, which left out
    /// what was said before the cloud was lost.
    private struct ReplayFrom {
        let begin: Int
        let dedupe: [String]
        let dedupeEndedAt: Int?
        let dedupeID: UUID?
        let speechEnd: Int?
        let firstHeard: [UUID: Int]
        let heardAt: Int?
        let cutOff: (id: UUID, position: Int, text: String)?
    }
    private var pendingReplayFrom: ReplayFrom?
    private var unheardReplayFrom: ReplayFrom?
    private var replayTask: Task<Void, Never>?
    static let replayMarginSeconds = 2.0
    static let replayPauseSteps = 7
    nonisolated static let replayMaxSeconds = 20.0
    /// How much live audio the phone's model may hear after the replay
    /// before words it shows can no longer be the replay's.
    static let replayWordsGraceSeconds = 8.0
    private var homeServerRecheck: Task<Void, Never>?
    private var cloudRecheck: Task<Void, Never>?
    private var cloudWaitRestarted = false
    private var connectionPendingRun: UUID?
    private(set) var cloudWaitPace: WaitingPace?
    /// The room the last download refused for want of space needed, so a
    /// return to the app only retries once that much is free.
    private var storageNeededMegabytes: Int?
    private var nextStartCoversCloud = false
    /// Set while a failure is waiting to be retried automatically.
    public private(set) var scheduledRetry: ScheduledRetry?
    /// The failure a model on the phone is getting ready to cover, from
    /// the moment the failure is shown until the cover starts or won't.
    private var pendingCover: PipelineFailure?
    /// Captions stopped, but a retry or the phone's own model is on its
    /// way: no reason to tell her they stopped.
    public var isRecoveringByItself: Bool { scheduledRetry != nil || pendingCover != nil }

    /// Running, starting, or a failure whose retry is lined up: any of
    /// these may load a speech model again on its own.
    public var mayLoadModels: Bool { phase.isListening || phase.isTransitioning || isRecoveringByItself || checkingReplacement }

    /// Gives the kept speech model back for a recording being turned into
    /// text with its own copy, and holds automatic retries until
    /// `endRecordingTranscription()`: Wi-Fi returning for a waiting
    /// download, the home computer answering or the backup becoming ready
    /// would otherwise load a second model beside it, as a voice sample
    /// holds them for the microphone.
    public func beginRecordingTranscription() {
        cancelPausedReply()
        unplugTicket = nil
        recordingTranscriptions += 1
        if !phase.isListening, !phase.isTransitioning { engineCache.removeAll() }
    }

    /// The recording is done or was cancelled: a retry that came due
    /// meanwhile runs now.
    public func endRecordingTranscription() {
        guard recordingTranscriptions > 0 else { return }
        recordingTranscriptions -= 1
        guard recordingTranscriptions == 0 else { return }
        getWaitingModelReadyIfAllowed()
        guard let held = retryAfterTranscription else { return }
        retryAfterTranscription = nil
        let stops = stopCount
        let revision = profileRevision
        Task {
            guard stopCount == stops else { return }
            let settings = held.settings.map { updatingProfiles(in: $0, since: revision) }
            if held.kind == .start {
                if phase == .idle || phase.failure != nil, let settings {
                    await start(settings: settings)
                }
            } else {
                await retry(settings: settings)
            }
        }
    }

    /// Captions stopped while their model was still loading go on loading
    /// it to the end. A recording waits that out before loading its own, so
    /// the two are never in memory at once; a download holds no model, so
    /// it is stopped rather than waited for. A first load can take minutes,
    /// so a recording stopped meanwhile stops waiting at once.
    public func waitOutAbandonedLoad() async {
        if let preparing { await preparing.engine.cancelDownload() }
        while isPreparingEngine, !Task.isCancelled {
            let id = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { preparationWaiters[id] = $0 }
            } onCancel: {
                Task { @MainActor [weak self] in self?.preparationWaiters.removeValue(forKey: id)?.resume() }
            }
        }
    }
    /// How long the model download has left at its current pace, while
    /// one runs and there's enough to go on (see `DownloadEstimator`).
    public private(set) var downloadSecondsRemaining: Double?
    /// When the preparation progress on screen was last replaced.
    @ObservationIgnored private var progressShownAt: TimeInterval = -.infinity
    @ObservationIgnored private var downloadEstimator = DownloadEstimator()
    @ObservationIgnored private var downloadQuiet: Task<Void, Never>?
    /// Called for every new sound alert the screen takes up, e.g. to post a
    /// notification while the app isn't on screen: not for a weaker label
    /// of the same reading, so a smoke alarm also scored as an alarm clock
    /// is one notification, not a second naming the clock.
    public var onSoundAlert: ((SoundAlert) -> Void)?
    /// Called with the fresh keyword hits in a line, and the line itself.
    public var onKeywordHits: (([KeywordHit], TranscriptSegment) -> Void)?
    /// Called when `phase` moves to another step (not for each bit of
    /// download progress). Runs as the phase is set, before the pipeline
    /// has finished reacting to it: a failure's retry, for one, is lined up
    /// just after.
    public var onPhaseChange: ((PipelinePhase) -> Void)?
    /// A caption line was added or changed, or the transcript was cleared.
    /// For what follows the captions outside the app's own screen (the
    /// lock screen), which SwiftUI's observation doesn't reach while the
    /// app is in the background.
    public var onCaptionsChanged: (() -> Void)?

    public var inputLevel: Float { audio.inputLevel }
    /// The connection as last reported, for diagnostics; nil when unknown.
    public var networkConditions: NetworkConditions? { network?.current }
    /// The connection as last reported, tracked by SwiftUI so the status
    /// line follows a change of network without a restart.
    public var observedNetwork: NetworkConditions? { lastNetwork }

    private let audio: any AudioCapturing
    private let engineFactory: @MainActor (AppSettings) -> any TranscriptionEngine
    /// The engine of the current run, so vocabulary edits reach it live.
    private var currentEngine: (any TranscriptionEngine)?
    private var currentEngineKey: String?
    private let embedder: any SpeakerEmbedding
    private let soundDetector: (any SoundEventDetecting)?
    @ObservationIgnored private var keywordLine: UUID?
    @ObservationIgnored private var cutBeforeKeywordLine: UUID?
    private var keywordMatcher = KeywordAlertMatcher(alerts: [])
    /// Reads the line being written for `keywordMatcher` at every word
    /// without working out again the words it already read.
    private let keywordReader = KeywordAlertReader()
    private var keywordDeduplicator = KeywordAlertDeduplicator()
    private let now: @Sendable () -> TimeInterval
    private let returnClock: @Sendable () -> TimeInterval
    private let buzzClock: @Sendable () -> TimeInterval
    private var clusterer: EmbeddingClusterer
    private var stabilizer: CaptionStabilizer
    private var engineCache: [String: any TranscriptionEngine] = [:]
    private var clearedUtterances: [UUID: [String]] = [:]
    /// The cloud finishes a sentence as one line per speaker, each after
    /// the first under a new id. The cleared words the first line did not
    /// use belong to the next speaker's line of the same finished sentence.
    private var clearedTurnCarry: (timestamp: TimeInterval, words: [String])?
    /// Each sentence still being said, as the engine last sent it, before
    /// any cleared words were cut from it.
    private var incomingText: [UUID: String] = [:]
    private var fanOut: AudioFanOut?
    var audioChunksHandedOut: Int { fanOut?.delivered ?? 0 }
    private var streamTask: Task<Void, Never>?
    private var pausedRun: UUID?
    private var pauseDeadline: Task<Void, Never>?
    public var onPauseFinished: (() -> Void)?
    private var embeddingTask: Task<Void, Never>?
    private var soundTask: Task<Void, Never>?
    /// Changes with every start of the sound detector, so a report queued by
    /// one that was stopped is not taken for the report of the next, even in
    /// the same run.
    private var soundDetectorToken: UUID?
    private var soundClassifierUnavailable = false {
        didSet {
            guard oldValue != soundClassifierUnavailable else { return }
            stats.soundDetectionRunning = !soundClassifierUnavailable && soundTask != nil
            onSoundAlertsAvailabilityChange?()
        }
    }
    public private(set) var soundsOnlyMicrophoneSilent = false {
        didSet {
            if oldValue != soundsOnlyMicrophoneSilent { onSoundAlertsAvailabilityChange?() }
        }
    }
    public var soundAlertsNotWorking: Bool {
        (soundClassifierUnavailable || soundsOnlyMicrophoneSilent) && soundPolicy.preferences.isEnabled
    }
    /// Sound alerts are on and something is meant to be listening: captions
    /// are running or on their way back, or sounds alone were chosen. False
    /// once she turned them off or paused or stopped on purpose.
    public var soundAlertsMeantToRun: Bool {
        guard soundPolicy.preferences.isEnabled else { return false }
        return soundsOnlyChosen || (phase != .idle && phase != .paused)
    }
    /// Called when `soundAlertsNotWorking` may have changed.
    public var onSoundAlertsAvailabilityChange: (() -> Void)?
    /// The microphone is on for sound alerts alone, while captions wait to
    /// come back (see `listenForSoundsMeanwhile`). The phone's battery runs
    /// down then too, so its warnings stay on.
    public private(set) var isListeningForSoundsOnly = false
    /// Sounds alone were asked for (see `listenForSoundsOnly`), as opposed
    /// to being the fallback of a failure. A call or a voice sample takes
    /// the microphone for a while; this brings the sounds back after.
    public private(set) var soundsOnlyChosen = false
    /// What the screen and the notices say: chosen, and not switched off
    /// between two tries.
    public var soundsOnlyShown: Bool { soundsOnlyChosen && soundPolicy.preferences.isEnabled }
    public var soundsOnlyNeedsSession: Bool {
        soundsOnlyShown || isListeningForSoundsOnly || !soundsOnlyOpening.isEmpty
    }
    private var soundsOnlyOpening: [UUID] = []
    /// Sounds-only ended by itself: the microphone stopped and did not come
    /// back through every retry (`soundsOnlyRetrySeconds`). The screen and
    /// the away notice say so; cleared when anything starts again or stops.
    public private(set) var soundsOnlyStoppedByItself = false
    /// How long each wait for a stopped microphone is; a test makes it instant.
    public var soundsOnlyRetryWait: @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    /// How the stall watch in sounds-only waits between checks; a test records
    /// the steps and makes them instant.
    public var soundsOnlyWatchSleep: @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    private var staleCommitTask: Task<Void, Never>?
    private var staleCommitNap: Task<Void, Never>?
    public static let idleCheckSeconds = 1.0
    public var staleCommitSleep: @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    /// How the wait between two checks of the home computer or the cloud
    /// is slept, so a test decides when a check is due.
    var waitingSleep: @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    /// The delay before an automatic retry, and before a network return that
    /// was held back; a test ends them itself.
    var retrySleep: @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    var networkReturnSleep: @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    var switchBackSleep: @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    private var soundsOnlyWatchTask: Task<Void, Never>?
    @ObservationIgnored private var soundsOnlyWatchdog = AudioStallWatchdog.disabled
    @ObservationIgnored private(set) var soundsOnlyChunksArrived = 0
    private var utteranceClusterAssignments: [UUID: Int] = [:]
    /// The voice print heard for each recent line, so a line the user says
    /// belongs to someone else can seed that person's cluster (see
    /// `keepPrint`).
    private var utteranceEmbeddings: [UUID: VoicePrint] = [:]
    private var utteranceEmbeddingOrder: [UUID] = []
    private static let utteranceEmbeddingLimit = 64
    /// What the voice analysis has heard over each line being written, to
    /// tell a second person starting inside it (`hear`).
    private struct LineVoice {
        var windows: [Int: Int] = [:]
        var speaker: Int?
        var boundaryWords = 0
        var boundaryText: [String] = []
        var suspectPrefix: [String] = []
        var suspectStart: Int?
        var suspectCluster: Int?
        var suspectWindows = 0
        var confirmed: (cluster: Int, startWords: Int)?
        var suspectEmbedding: [Float]?
        /// The newest clear window of each voice heard on the line.
        var clearPrints: [Int: [Float]] = [:]
        var suspectKnown = false
        var knownReplyPending: Bool {
            guard let cluster = suspectCluster, let speaker else { return false }
            return suspectKnown && cluster != speaker && (suspectStart ?? 0) > 0 && suspectEmbedding != nil
        }
        var claimedLate = false
        /// Windows of other voices that were held, then moved here by a
        /// split with no words of their own past `wordlessFrom`.
        var wordless: [Int: Int] = [:]
        var wordlessFrom = 0
    }
    private var lineVoices: [UUID: LineVoice] = [:]
    /// Where the rest of a line goes once a second speaker split it: every
    /// later update the engine sends for `engineID` carries the whole
    /// sentence, so the words already said (`spoken`) are cut off and the
    /// remainder goes to the line `target`.
    private typealias SplitRoute = (target: UUID, spoken: [String], parts: [UUID], reply: [String], cuts: [Int])
    private var splitRoutes: [UUID: SplitRoute] = [:]

    private var splitRouteOwner: [UUID: UUID] = [:]
    private var splitSuccessors: [UUID: UUID] = [:]
    /// Windows in a row of another known voice before a line is split.
    static let windowsToConfirmSpeakerChange = 2
    private var correctedUtterances: Set<UUID> = []
    private let chunksArrivedCounter = ArrivalCounter()
    var chunksArrived: Int { chunksArrivedCounter.value }
    var microphoneIsSilent: Bool { audioWatchdog.isSilent }
    /// Decides whether an embedding window holds a voice at all. Silence
    /// and background noise must not open phantom speakers or drag a real
    /// person's voice profile toward the fridge hum.
    private var embeddingVoiceDetector = EnergyVoiceDetector()
    /// When the microphone last heard speech, words or not: the phone's
    /// model writes a sentence's first word a second or two after it
    /// began, and a switch back in that gap lost the sentence's start.
    private var lastSpeechAt: TimeInterval?
    /// The run whose voice analysis is going on. Audio waits unheard until
    /// it ends (the first model load can take tens of seconds), so an old
    /// `lastSpeechAt` doesn't mean the room is quiet.
    private var analyzingVoiceRun: UUID?
    var isReadingVoice: Bool { analyzingVoiceRun == runID }
    /// Chunks of this capture the voice reader has taken. Fewer than the
    /// capture delivered means talk may be waiting unheard.
    private var voiceChunksRead = 0
    private var finalsHandled = 0
    private var silencePhraseGuard = SilencePhraseGuard()
    /// The speaker of the most recent window that held speech while no line
    /// was open. A short reply ("ken" — "yes") is often over before its
    /// caption line exists, so a new line with no speaker yet takes this one
    /// if it is recent.
    /// `print` is nil when the window may be the end of that person's own
    /// line: the reply after it can be anybody's.
    private var recentSpeechCluster: (id: Int, at: TimeInterval, print: VoicePrint?)?
    private static let minimumSpeechFractionForEmbedding = 0.4
    private static let recentSpeechClusterSeconds: TimeInterval = 4
    /// Every voice window of this run with where its speech was, and where
    /// each recent line's audio was, both counted in samples of the live
    /// audio. A line that appears late (a slow phone, the app in the
    /// background) takes the voice heard in its own audio, never whoever
    /// spoke last. Engines that don't say where a line's audio was leave it
    /// to `recentSpeechCluster`.
    private var heardVoices = HeardVoices()
    // The stabilizer remains the source of truth, even for a sentence that
    // hasn't reached any reader. Keep only IDs and audio boundaries here.
    private struct VoiceCheck {
        let id: UUID
        let began: TimeInterval
        var start: Int
        var end: Int?
        var splitStart: Int?
        var wasVisible = false
        var matchedBeforeEdit = false
        var cutOff = false
        var matchedPrefix: AudioSpan?
        var readback: (at: TimeInterval, shown: [TranscriptSegment], readerEvidence: Bool)?
    }
    @ObservationIgnored private var voiceGate = HiddenVoiceGate()
    @ObservationIgnored private var profileRevision = 0
    @ObservationIgnored private var editedProfiles: [SpeakerProfile] = []
    @ObservationIgnored private var voiceChecks: [VoiceCheck] = []
    @ObservationIgnored private var possibleReadbacks: [UUID: VoiceCheck] = [:]
    /// Lines already under way when saving changed. They can reach the
    /// screen after the start of the next saved conversation.
    @ObservationIgnored public private(set) var historyExcludedIDs: Set<UUID> = []
    @ObservationIgnored private var historyAudioBoundary = 0
    @ObservationIgnored private var untimedReplayOpen = false
    @ObservationIgnored private var shownThrough: [UUID: Int] = [:]
    @ObservationIgnored private var withheldLines: Set<UUID> = []
    private typealias VoiceSample = (speech: AudioSpan, embedding: [Float], unnamedScore: Float?)
    @ObservationIgnored private var voiceSamples: [VoiceSample] = []
    @ObservationIgnored private var replayVoices: [VoiceSample] = []
    @ObservationIgnored private var voiceCheckedThrough = 0
    @ObservationIgnored private var matchingSpeech: AudioSpan?
    @ObservationIgnored private var bufferedSpeech: AudioSpan?
    @ObservationIgnored private var voiceBoundary = 0
    @ObservationIgnored private var nextVoiceStart = 0
    @ObservationIgnored private var voiceGeneration = 0
    private var lineSpans: [UUID: AudioSpan] = [:]
    private var lineSpanOrder: [UUID] = []
    private static let lineSpanLimit = 64
    /// Voice windows heard past the audio an open line has reported so far.
    /// The line's next words show whether they were said on it.
    private var awaitedVoices: (line: UUID, windows: [VoiceWindow])?
    private static let awaitedVoiceLimit = 32

    private struct VoiceWindow {
        let embedding: [Float]
        let cluster: Int
        let opened: Bool
        let openedByPair: Bool
        let doubtful: Bool
        let speech: AudioSpan
        var place: WordPlace
    }
    /// Where on its line's words a voice window was heard.
    private struct WordPlace {
        var wordsBefore: Int
        var prefixBefore: [String]
        var wordless = false
    }
    /// The open line of the window being read now: a split meanwhile moves
    /// it to the new line, as it moves the windows waiting for the line.
    private var voiceBeingRead: (line: UUID, place: WordPlace)?
    /// Samples of replay the engine hears before the live audio, which the
    /// voice reader never gets.
    private var replayedSamples = 0
    /// Where the speech ends in the audio replayed to the engine, until a
    /// finished line of its own reaches there (within half a second).
    private var replayOwedUntil: Int?
    private var pendingReplayOwed: Int?
    /// Every `start()` gets a fresh run id; async continuations from an
    /// earlier run (a progress callback arriving after a restart, say)
    /// compare against it and drop themselves instead of clobbering state.
    private var runID = UUID()
    /// Set for as long as `engine.prepare()` is actually running, even
    /// after `stop()`/`restart()` abandons that run: `prepare()` has no way
    /// to cancel a model download or load already under way, so it keeps
    /// using memory until it finishes on its own. A new `start()` waits for
    /// it before beginning its own — two multi-hundred-megabyte models
    /// loading at once is exactly the kind of memory pressure iOS kills
    /// apps over — and then goes ahead, so a restart still restarts.
    ///
    /// While it waits the screen says the model is loading (a start that
    /// just sat there looked like a tap that did nothing, for as long as a
    /// stuck download took), and a stop in the meantime is kept: the
    /// waiting start gives up instead of starting captions she stopped.
    private var isPreparingEngine = false
    /// The model the phone is preparing, and its engine, while it does.
    private var preparing: (variant: String, engine: any TranscriptionEngine, id: UUID)?
    /// The preparation the newest waiting start awaits: only its progress
    /// is shown on the waiting screen, not a download that an abandoned
    /// preparation's callback still hears of from another caller.
    private var waitingFor: UUID?
    private(set) var preparationWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    /// The newest start waiting on an abandoned load. Two model switches in
    /// a row both waited, and the older one, a model she had already
    /// switched away from, went ahead while her last choice was dropped.
    private var newestWaitingStart: UUID?
    /// What a start waiting on an abandoned preparation shows: "loading"
    /// at first, then that preparation's own progress (see `start`).
    private var waitingShown: EnginePreparationProgress?
    private var stopCount = 0
    /// Counts `restart` calls and what else replaces one (the model taking
    /// over, settings changed while paused): a restart still asking what
    /// covers for the model gives way to the newer one.
    private var restartCount = 0
    @ObservationIgnored private var pendingModelChange: (run: UUID, revision: Int, settings: () -> AppSettings)?
    /// Counts `pause` calls: one asked while a restart was still asking
    /// what covers for the model wins, also over a voice sample after it.
    private var pauseCount = 0
    private var recovery: AutoRecoveryPolicy
    /// Notices capture that died while the screen still says "listening".
    private var audioWatchdog: AudioStallWatchdog
    private var retryTask: Task<Void, Never>?
    private var retryToken: UUID?
    private var listeningSince: TimeInterval?
    /// A phone call (or another app) holds the audio session. Retrying
    /// then would only use up attempts; recovery waits for it to end.
    private var systemInterrupted = false
    /// Counts each time sounds-only was switched on, or came back with the
    /// microphone-denied failure that the main screen shows, so a screen
    /// that asked for it can see that it was answered and close itself.
    public private(set) var soundsOnlyStarts = 0
    /// A sounds-only request not yet answered: put off by a call, or
    /// refused for a moment and retrying. It counts once, when it listens
    /// or is refused the permission, not when sound alerts resume by
    /// themselves after a voice sample.
    private var soundsOnlyRequestPending = false

    private var soundsOnlyAskedDuringCall = false
    /// Sounds alone were asked for during a call and start when it ends:
    /// not chosen yet, and not given up either.
    public var soundsOnlyWaitsForCall: Bool { soundsOnlyAskedDuringCall }
    /// Sounds alone were asked for and refused the microphone permission:
    /// the screen says so, and Try again brings only the sounds.
    public var soundsOnlyRefused: Bool { phase.failure?.soundsOnlyRetry != nil }

    /// What the saved sounds-only choice becomes now, or nil to leave it as
    /// it was (`SoundsOnlyChoice.toSave`). `handedOver`: sounds kept only
    /// while a recording is transcribed. Sounds refused the microphone
    /// permission are still the choice: the person asked for them, and
    /// saving them as ended started full captions at the first opening
    /// after the permission was given.
    public func soundsOnlyChoiceToSave(handedOver: Bool) -> Bool? {
        SoundsOnlyChoice.toSave(
            chosen: soundsOnlyChosen || soundsOnlyRefused,
            handedOver: handedOver,
            stoppedByItself: soundsOnlyStoppedByItself,
            waitingForCall: soundsOnlyAskedDuringCall
        )
    }
    /// A retry that came due while a voice sample was recording, with the
    /// settings it was asked with; it runs when the recording ends.
    private struct HeldRetry {
        enum Kind { case retry, resume, start }
        var settings: AppSettings?
        var kind: Kind = .retry
    }
    private var retryAfterRecording: HeldRetry?
    private var recordingTranscriptions = 0
    /// Whether any recording is being turned into text: with two running,
    /// the first to end leaves this true.
    public var isTranscribingRecording: Bool { recordingTranscriptions > 0 }
    private var retryAfterTranscription: HeldRetry?
    private var restartAfterRecording: AppSettings?
    /// A new phrase may already be playing or queued when enrollment ends.
    @ObservationIgnored public var isSpeechBusy: () -> Bool = { false }
    /// The audio session was to be handed back while a voice sample was
    /// recording; it is, when the recording ends, unless captions came back.
    private var releaseAfterRecording = false
    private let network: (any NetworkMonitoring)?
    private var approvedCellularVariant: String?

    private func allowsCellularDownload(for settings: AppSettings) -> Bool {
        settings.allowCellularModelDownload ||
            (settings.engine == .whisperKit && settings.whisperModelVariant == approvedCellularVariant)
    }
    private var lastNetwork: NetworkConditions?
    private(set) var networkRetryTask: Task<Void, Never>?
    @ObservationIgnored private var deferredNetworkReturn: Task<Void, Never>?
    @ObservationIgnored var networkReturnReset = NetworkReturnReset()
    private var microphoneRetryTask: Task<Void, Never>?
    /// The run whose microphone opened before its model finished loading
    /// (a takeover), so a microphone the phone gives up on meanwhile ends
    /// it then instead of showing "Listening" on nothing after the load.
    private var earlyCaptureRun: UUID?
    @ObservationIgnored private var hiddenUntil: [UUID: Int] = [:]
    @ObservationIgnored private var bufferedThrough: Int?
    @ObservationIgnored private var discardedThrough = 0
    private var lastMicrophoneChangeRetryAt: TimeInterval?
    private var microphoneChangeRetries = 0

    // The picker can lag the hardware. Only attribute a run of zeros to
    // the same listed external input that actually supplied the samples.
    @ObservationIgnored private var silentRoute: String?
    @ObservationIgnored private var mutedInput: String?
    @ObservationIgnored private var unplugTicket: UUID?
    private var checkingReplacement = false

    private func removedInput(_ uid: String) {
        guard uid == mutedInput, unplugTicket == nil, !isRecordingVoice, !isTranscribingRecording,
              !audio.availableInputs.contains(where: { $0.uid == uid }) else { return }
        unplugTicket = UUID()
        checkReplacement()
    }

    private func checkReplacement() {
        guard let uid = mutedInput, unplugTicket != nil else { return }
        if audio.availableInputs.contains(where: { $0.uid == uid }) {
            unplugTicket = nil
            return
        }
        guard !checkingReplacement, !systemInterrupted, phase.failure?.silentInput == .externalOrUnknown else { return }
        let ticket = UUID()
        unplugTicket = ticket
        let failedRun = runID
        let wait = routingSettleWait
        Task { @MainActor [weak self] in
            await wait(RoutedElsewhere.settleSeconds)
            guard let self, runID == failedRun, unplugTicket == ticket, !systemInterrupted,
                  !checkingReplacement else { return }
            checkingReplacement = true
            var waitingForInput = false
            defer {
                self.checkingReplacement = false
                // A call may have ended while preparation was still suspended.
                if self.unplugTicket == ticket {
                    if !waitingForInput { self.unplugTicket = nil }
                } else if self.unplugTicket != nil {
                    self.checkReplacement()
                }
            }
            guard !isPreparingEngine, !isCoveringForCloud, !nextStartCoversCloud, pendingCover == nil,
                  microphoneRetryTask == nil, scheduledRetry == nil, !isRecordingVoice,
                  !isTranscribingRecording, !audio.isRecoveringSession, let settings = activeSettings else { return }
            audio.refreshInputs()
            // Removal and the replacement list can arrive separately.
            // Keep the confirmation for the next route report without polling.
            waitingForInput = audio.availableInputs.isEmpty
            guard replacementAllowed(ticket, prepared: false) else { return }
            await startSession(settings: settings, changingModel: false, unplug: ticket)
        }
    }

    private func replacementAllowed(_ ticket: UUID, prepared: Bool) -> Bool {
        guard unplugTicket == ticket, let uid = mutedInput, !systemInterrupted,
              !isRecordingVoice, !isTranscribingRecording, !audio.isRecoveringSession,
              !isSpeechBusy(), phase.failure?.silentInput == .externalOrUnknown,
              !audio.availableInputs.contains(where: { $0.uid == uid }),
              microphoneChangeRetries < 2 else { return false }
        let at = now()
        if let last = lastMicrophoneChangeRetryAt, at >= last, at - last < Self.microphoneChangeRetrySeconds { return false }
        if !prepared {
            // An inactive session can have no current input. Only preparation
            // may proceed without one. Capture always needs the actual route.
            return audio.availableInputs.contains { !$0.uid.isEmpty && $0.portType != .other }
        }
        guard let actual = audio.inputInUse, actual == audio.selectedInputUID,
              actual != uid, !actual.isEmpty else { return false }
        return audio.availableInputs.contains { $0.uid == actual && $0.portType != .other }
    }

    private func resetMicrophoneChangeRetries() {
        lastMicrophoneChangeRetryAt = nil
        microphoneChangeRetries = 0
    }
    private var soundsOnlyAttempts = 0
    private var soundsOnlySince: TimeInterval?
    private(set) var soundsOnlyRetryTask: Task<Void, Never>?
    /// Free space on the phone in bytes, or nil when it can't be read.
    private let availableStorageBytes: (@Sendable () -> Int64?)?

    private static let embeddingWindowSeconds = 1.5
    private static let sampleRate = 16_000.0
    private static let maxKeywordHits = 50
    private static let maxSoundAlerts = 30

    public init(
        audio: any AudioCapturing,
        engineFactory: @escaping @MainActor (AppSettings) -> any TranscriptionEngine,
        embedder: any SpeakerEmbedding,
        soundDetector: (any SoundEventDetecting)? = nil,
        soundPolicy: SoundEventPolicy = SoundEventPolicy(),
        clusterer: EmbeddingClusterer = EmbeddingClusterer(),
        stabilizer: CaptionStabilizer = CaptionStabilizer(),
        recovery: AutoRecoveryPolicy = AutoRecoveryPolicy(),
        audioWatchdog: AudioStallWatchdog = AudioStallWatchdog(),
        network: (any NetworkMonitoring)? = nil,
        availableStorageBytes: (@Sendable () -> Int64?)? = nil,
        now: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 },
        returnClock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        buzzClock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.returnClock = returnClock
        self.buzzClock = buzzClock
        self.recovery = recovery
        self.audioWatchdog = audioWatchdog
        self.audio = audio
        self.engineFactory = engineFactory
        self.embedder = embedder
        self.soundDetector = soundDetector
        self.soundPolicy = soundPolicy
        self.clusterer = clusterer
        self.stabilizer = stabilizer
        self.now = now
        self.network = network
        self.availableStorageBytes = availableStorageBytes
        lastNetwork = network?.current
        network?.onChange = { [weak self] conditions in
            self?.networkConditionsChanged(conditions)
        }
    }

    // MARK: - Lifecycle

    /// Asks for the microphone up front (the onboarding walkthrough does
    /// this on its own page, with an explanation, instead of the system
    /// prompt ambushing the user on top of a black screen).
    public func requestMicrophonePermission() async -> AudioPermission {
        await audio.requestPermission()
    }

    public func start(settings: AppSettings) async {
        await startSession(settings: settings, changingModel: false)
    }

    private func startSession(settings: AppSettings, changingModel: Bool, unplug: UUID? = nil) async {
        cancelPausedReply()
        let revision = profileRevision
        let restartedByCover = coverRestartPending
        coverRestartPending = false
        guard restartedByCover || (!phase.isListening && !phase.isTransitioning) else { return }
        if let unplug, !replacementAllowed(unplug, prepared: false) || isPreparingEngine { return }
        guard !isRecordingVoice else {
            if phase == .idle || phase.failure != nil, retryAfterRecording == nil {
                retryAfterRecording = HeldRetry(settings: settings, kind: .start)
            }
            return
        }
        guard !isTranscribingRecording else {
            if phase == .idle || phase.failure != nil, retryAfterTranscription == nil {
                retryAfterTranscription = HeldRetry(settings: settings, kind: .start)
            }
            return
        }
        soundsOnlyAskedDuringCall = false
        soundsOnlyRequestPending = false
        // Only a second model loading on the phone is worth waiting for: the
        // home computer, the cloud and Apple's recognizer load nothing here,
        // and waiting kept captions on "loading model" after the home
        // computer's address was entered during a load, until the app was
        // closed.
        let startsStarterBesideModel = starterCover && nextStartCoversCloud && waitingModelTask != nil
        if isPreparingEngine, settings.engine == .whisperKit, !startsStarterBesideModel {
            let stops = stopCount
            let mine = UUID()
            newestWaitingStart = mine
            let waiting = EnginePreparationProgress(stage: .loadingModel)
            waitingShown = waiting
            phase = .preparingEngine(waiting)
            let slowWait = Task { [weak self] in await self?.sayWaitIsSlow(mine) }
            // A download of a model no longer chosen held this start up for
            // as long as it had left, minutes on a slow connection, before
            // the new choice even began. A download holds no model in
            // memory, so it is stopped; a model already loading is still
            // waited for.
            if let preparing, preparing.variant != settings.whisperModelVariant {
                let abandoned = preparing.engine
                Task { await abandoned.cancelDownload() }
            }
            while isPreparingEngine {
                if newestWaitingStart == mine { waitingFor = preparing?.id }
                await withCheckedContinuation { preparationWaiters[UUID()] = $0 }
            }
            slowWait.cancel()
            let shown = waitingShown ?? waiting
            if newestWaitingStart == mine {
                waitingShown = nil
                waitingFor = nil
            }
            guard stopCount == stops, newestWaitingStart == mine, phase == .preparingEngine(shown) else { return }
            phase = .idle
        }
        cancelScheduledRetry()
        stopListeningForSounds()
        soundsOnlyChosen = false
        soundsOnlyStoppedByItself = false
        soundsOnlyRetryTask?.cancel()
        soundsOnlyRetryTask = nil
        let run = UUID()
        runID = run
        // A removed microphone gets one guarded preparation. Keep the
        // original failure until a verified replacement actually opens.
        if unplug == nil {
            mutedInput = nil
            unplugTicket = nil
        }
        defer {
            if unplug != nil, runID == run, phase.failure?.silentInput == .externalOrUnknown {
                releaseAudioSession()
            }
        }
        resetVoiceChecks()
        sessionAudioStart = recentAudio.totalAppended
        lastFinalHeard = nil
        cutOffHeard = nil
        utteranceFirstHeard = [:]
        let selectedReplay = pendingReplay
        if selectedReplay.isEmpty { replayWindow = 0..<0 }
        unheardReplayFrom = pendingReplayFrom
        pendingReplayFrom = nil
        replayDedupe = pendingReplayDedupe
        replayUtterance = nil
        replayGraceCrossedMidUtterance = false
        replayedLines = selectedReplay.isEmpty ? [] : pendingReplayedLines
        pendingReplay = []
        pendingReplayDedupe = []
        pendingReplayedLines = []
        homeSilentUntil = [:]
        let settings = updatingProfiles(in: settings, since: revision)
        // A temporary recognizer keeps the original choice of model.
        if !nextStartCoversCloud, settings.engine != .whisperKit || settings.whisperModelVariant != approvedCellularVariant {
            approvedCellularVariant = nil
        }
        activeSettings = settings
        configureVoiceGate(settings.speakerProfiles)
        if voiceGate.isEnabled && !selectedReplay.isEmpty {
            // Only the replacement recognizer hears the replay. The voice
            // model already heard these samples in the preceding session.
            voiceBoundary = -selectedReplay.count
            nextVoiceStart = voiceBoundary
            voiceSamples = replayVoices.compactMap { sample in
                let speech = AudioSpan(start: sample.speech.start - sessionAudioStart,
                                       end: sample.speech.end - sessionAudioStart)
                guard speech.start >= voiceBoundary, speech.end <= 0 else { return nil }
                return (speech, sample.embedding, sample.unnamedScore)
            }
        }
        isCoveringForCloud = nextStartCoversCloud
        nextStartCoversCloud = false
        if !isCoveringForCloud {
            starterCover = false
            coverReason = nil
            coverDetail = nil
            coveredSettings = nil
            homeComputerTriedAfterPhoneModel = false
            homeServerRecheck?.cancel()
            homeServerRecheck = nil
            cloudRecheck?.cancel()
            cloudRecheck = nil
            endWaitingModel()
        }
        storageNeededMegabytes = nil
        // The stored threshold is the person's own choice once they've
        // touched it, but at the untouched app default it's specifically
        // calibrated for CAM++; a silent fallback to a different embedder
        // (see SpeakerEmbedding.recommendedSimilarityThreshold) needs its
        // own default instead of inheriting one tuned for a completely
        // different score scale.
        clusterer.similarityThreshold = settings.speakerSimilarityThreshold == AppSettings.default.speakerSimilarityThreshold
            ? embedder.recommendedSimilarityThreshold
            : settings.speakerSimilarityThreshold
        keywordMatcher = KeywordAlertMatcher(alerts: settings.keywordAlerts, captionLanguage: settings.languageCode)
        soundPolicy.preferences = settings.soundAlerts

        if unplug == nil { phase = .requestingMicrophonePermission }
        let permission = await audio.requestPermission()
        guard runID == run else { return }
        if let unplug, permission != .granted || !replacementAllowed(unplug, prepared: false) { return }
        guard permission == .granted else {
            fail(.microphonePermissionDenied, detail: "AVAudioApplication record permission denied")
            return
        }

        // Before the session, not after: a session refused at launch (a
        // hearing aid still connecting) left nothing to hear the aid
        // arrive, and captions stayed stopped until someone tapped Retry.
        audio.onInputsChanged = { [weak self] in self?.inputsChanged() }
        audio.onInputRemoved = { [weak self] in self?.removedInput($0) }
        if let failingPick, failingPick != settings.preferredInputUID { endFallback() }
        do {
            try await audio.prepareSession(preferredInputUID: fallback?.inUse.uid ?? settings.preferredInputUID)
        } catch {
            guard runID == run else {
                releaseSessionOfStoppedStart()
                return
            }
            if unplug == nil { fail(.audioSessionFailed, detail: String(describing: error)) }
            return
        }
        guard runID == run else {
            releaseSessionOfStoppedStart()
            return
        }
        let replacement = unplug == nil ? nil : audio.selectedInputUID
        if let unplug {
            // iOS can accept an input before the route catches up. Refresh
            // once, keeping the requested UID even if the picker moves.
            let actual = audio.inputInUse
            if actual != replacement {
                guard let replacement, !replacement.isEmpty, actual != mutedInput,
                      replacementAllowed(unplug, prepared: false),
                      audio.availableInputs.contains(where: { $0.uid == replacement && $0.portType != .other }) else { return }
                await routingSettleWait(RoutedElsewhere.settleSeconds)
                guard runID == run, activeSettings?.preferredInputUID == settings.preferredInputUID,
                      replacementAllowed(unplug, prepared: false) else { return }
                audio.refreshInputs()
            }
            guard replacementAllowed(unplug, prepared: true), audio.inputInUse == replacement else { return }
        }
        audio.onCaptureLost = { [weak self] in self?.captureLost(run: run) }
        syncInputs()
        guard !availableInputs.isEmpty else {
            fail(.noAudioInputs, detail: "AVAudioSession reported no available inputs")
            return
        }

        let engine = cachedEngine(for: settings)
        activeEngineKind = engine.kind
        if unplug == nil { phase = .preparingEngine(EnginePreparationProgress(stage: .checkingSupport)) }
        // A download that failed earlier and is starting again is timed afresh.
        downloadEstimator.reset()
        downloadQuiet?.cancel()
        downloadSecondsRemaining = nil
        var allowCellular = allowsCellularDownload(for: settings)
        let pendingDownload = await engine.pendingDownloadMegabytes()
        guard runID == run else { return }
        if let unplug, pendingDownload != nil || !replacementAllowed(unplug, prepared: true) { return }
        if let megabytes = pendingDownload {
            // Right after launch the system may not have said yet whether
            // this is Wi-Fi; hundreds of megabytes are worth a short wait
            // for the answer rather than starting on a phone plan.
            if let network, network.current == nil, !allowCellular {
                let deadline = ContinuousClock.now + .seconds(networkFirstReportWaitSeconds)
                while network.current == nil, ContinuousClock.now < deadline {
                    try? await Task.sleep(for: .milliseconds(50))
                }
                guard runID == run else { return }
            }
            if refuseDownload(megabytes: megabytes, allowCellular: allowCellular) { return }
            // The room it needs, not only the download: a model compiled on
            // the phone needs about twice its download for a while, and
            // checking the download alone let one start that couldn't finish.
            let neededMegabytes = await engine.pendingInstallMegabytes() ?? megabytes
            guard runID == run else { return }
            if let missing = storageShortfall(forDownloadOf: neededMegabytes) {
                storageNeededMegabytes = neededMegabytes
                fail(
                    .engineUnavailable,
                    detail: "\(megabytes) MB to download, \(missing) MB more free space needed",
                    engineUnavailability: EngineUnavailability(kind: .notEnoughStorage, detail: "checked before download", downloadMegabytes: megabytes, missingMegabytes: missing)
                )
                return
            }
            // The switch may have been turned off during the file and free-space
            // checks above, which a start covering the chosen model (the
            // starter) doesn't refresh its settings for: asked again, as it is now.
            allowCellular = allowsCellularDownload(for: activeSettings ?? settings)
            if refuseDownload(megabytes: megabytes, allowCellular: allowCellular) { return }
            if builtInCoversFirstDownload, !isCoveringForCloud, settings.engine == .whisperKit,
               await coverDownloadWithBuiltIn(settings, run: run) {
                return
            }
            if starterCoversFirstDownload, !starterGivenUp, !isCoveringForCloud, settings.engine == .whisperKit,
               await coverDownloadWithStarter(settings, chosenLeftMegabytes: megabytes, chosenNeedsMegabytes: neededMegabytes, run: run) {
                return
            }
            // Neither the built-in recognition nor the starter took the first
            // captions: the download goes on as without a cover, on the
            // permission and connection as they are after the wait, not as
            // they were.
            if builtInCoversFirstDownload || starterCoversFirstDownload, settings.engine == .whisperKit, !isCoveringForCloud {
                allowCellular = allowsCellularDownload(for: activeSettings ?? settings)
                if refuseDownload(megabytes: megabytes, allowCellular: allowCellular) { return }
            }
        }
        // A new phone model or a fallback can take seconds to load. The
        // microphone listens from now, and what is said meanwhile waits in
        // its stream for the model instead of being lost.
        guard runID == run else { return }
        let listenDuringLoad = isCoveringForCloud ||
            (changingModel && settings.engine == .whisperKit && pendingDownload == nil)
        let earlySource = listenDuringLoad && unplug == nil ? try? audio.startCapture() : nil
        earlyCaptureRun = earlySource == nil ? nil : run
        // A backup already tracks reader matches in its replay. Only a new
        // phone model has this separate, unclassified microphone buffer.
        bufferedThrough = changingModel && selectedReplay.isEmpty && earlySource != nil ? 0 : nil
        // Kept as it arrives, not once the model is ready: a model that
        // then failed to load took what was said meanwhile with it, and the
        // home computer that took over never heard it.
        let earlyFan = earlySource.map { audioFanOut($0, run: run) }
        if let earlyFan { fanOut = earlyFan }
        let loadsModelOnPhone = settings.engine == .whisperKit && !startsStarterBesideModel
        let preparation = UUID()
        if loadsModelOnPhone {
            isPreparingEngine = true
            preparing = (settings.whisperModelVariant, engine, preparation)
        }
        let slowLoad = loadsModelOnPhone ? Task { [weak self] in await self?.sayLoadIsSlow(run: run) } : nil
        // Checked above only as the download starts: without this, a
        // download that began on Wi-Fi went on over the phone plan when
        // Wi-Fi dropped between two of the model's files.
        await engine.setCellularDownloadAllowed(allowCellular)
        let availability = await engine.prepareForCaptions(languageCode: settings.languageCode) { [weak self] progress in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Abandoned, with a later start waiting for it to finish.
                if self.runID != run, self.showToWaitingStart(progress, from: preparation) { return }
                guard self.runID == run, case .preparingEngine(let shown) = self.phase else { return }
                let time = self.now()
                guard progress.isNews(after: shown, shownAt: self.progressShownAt, now: time) else { return }
                self.progressShownAt = time
                self.phase = .preparingEngine(progress)
                self.trackDownload(progress, at: time)
            }
        }
        slowLoad?.cancel()
        if loadsModelOnPhone {
            isPreparingEngine = false
            preparing = nil
            let waiting = preparationWaiters.values
            preparationWaiters = [:]
            waiting.forEach { $0.resume() }
        }
        guard runID == run else { return abandon(earlyFan) }
        if case .unavailable(var why) = availability {
            if unplug != nil { return }
            // Refused because the only connection left is cellular: the
            // same wait for Wi-Fi as before a download, with its "download
            // now anyway", rather than a failed download. Only while there
            // is still something to download (a failure with the model all
            // there, say fetching its tokenizer, keeps its retry timer), and
            // decided after asking, from the connection and the cellular
            // switch as they are now: Wi-Fi back by then, or cellular
            // downloads switched on meanwhile, is no reason to wait.
            if why.kind == .modelDownloadFailed {
                let megabytes = await engine.pendingDownloadMegabytes()
                guard runID == run else { return abandon(earlyFan) }
                let allowCellularNow = allowsCellularDownload(for: activeSettings ?? settings)
                if let megabytes, ModelDownloadGate.decide(network: network?.current, allowCellular: allowCellularNow) == .waitForWiFi {
                    why = EngineUnavailability(kind: .waitingForWiFi, detail: "cellular or Low Data Mode after: \(why.detail)", downloadMegabytes: megabytes,
                                              modelWasRemoved: why.modelWasRemoved, connectionLost: why.connectionLost)
                }
            }
            fail(.engineUnavailable, detail: why.detail, engineUnavailability: why)
            return
        }
        if settings.engine == .whisperKit, settings.whisperModelVariant == approvedCellularVariant {
            approvedCellularVariant = nil
        }
        await engine.setVocabulary(primedVocabulary(userVocabulary: settings.vocabulary))
        guard runID == run else { return abandon(earlyFan) }
        await engine.setPhoneModelCheck { [weak self] in await self?.phoneModelCanCover(run: run) ?? false }
        guard runID == run else { return abandon(earlyFan) }
        if let unplug {
            // Activation can change the route again. Wait for a stable route
            // and re-read the hardware after all model and audio setup.
            let changes = stats.inputChanges
            await routingSettleWait(RoutedElsewhere.settleSeconds)
            guard runID == run, unplugTicket == unplug, !systemInterrupted, stats.inputChanges == changes else { return }
            audio.refreshInputs()
            guard replacementAllowed(unplug, prepared: true), audio.inputInUse == replacement else { return }
            lastMicrophoneChangeRetryAt = now()
            microphoneChangeRetries += 1
        }
        currentEngine = engine
        currentEngineKey = engineCacheKey(settings)

        if unplug == nil { phase = .startingAudio }
        let fan: AudioFanOut
        if let earlyFan {
            fan = earlyFan
        } else {
            do {
                fan = audioFanOut(try audio.startCapture(), run: run)
            } catch {
                if unplug != nil {
                    currentEngine = nil
                    currentEngineKey = nil
                } else {
                    fail(.audioSessionFailed, detail: String(describing: error))
                }
                return
            }
        }
        if unplug != nil {
            mutedInput = nil
            unplugTicket = nil
            phase = .startingAudio
            guard runID == run else { return abandon(fan) }
        }
        fanOut = fan
        earlyCaptureRun = run
        voiceChunksRead = 0
        var prepared: AsyncStream<[Float]>?
        var replayReader: ReplayReader?
        let reportsDecoding = engine.reportsDecodeProgress
        if unheardReplayFrom == nil || selectedReplay.isEmpty {
            await engine.setDecodeProgress(nil)
            guard runID == run else { return }
        } else {
            let replayed = replaying(selectedReplay, then: fan.outputs[0], engineSamples: fan.engineSamples, byDecoding: reportsDecoding)
            prepared = replayed.audio
            replayReader = replayed.reader
            await engine.setDecodeProgress(replayed.report)
            guard runID == run else { return }
        }
        let awaitsConnection = cloudWaitRestarted && engine.reportsConnection
        if awaitsConnection {
            audioWatchdog.reset()
            connectionPendingRun = run
            await engine.setConnectionReport { [weak self] in
                Task { @MainActor [weak self] in self?.confirmConnection(run: run) }
            }
            guard runID == run else { return }
        } else {
            connectionPendingRun = nil
            await engine.setConnectionReport(nil)
            guard runID == run else { return }
        }
        lastCloudNetworkReturn = nil
        finalsHandled = 0
        // Clear can replace the unopened microphone buffers during either
        // engine call above, even when no new samples have arrived.
        earlyCaptureRun = nil
        // Listening can start before the model returns its first buffered words.
        if bufferedThrough != nil {
            bufferedThrough = engine.reportsSpeechPositions && voiceGate.isEnabled ? fan.engineSamples.value : nil
        }
        if unheardReplayFrom == nil {
            prepared = nil
            replayReader = nil
        }
        activeReplayReader = replayReader
        let crossing = reportsDecoding ? replayReader : nil
        // If the phone model fails to load, the home computer can still
        // hear the same replay. Keep its voice matches until an engine starts.
        replayVoices.removeAll()
        unheardReplayFrom = nil
        sessionAudioStart = max(sessionAudioStart, replayFloor)
        replayedSamples = prepared == nil ? 0 : selectedReplay.count
        untimedReplayOpen = replayedSamples > 0
        replayOwedUntil = replayedSamples == 0 || !engine.reportsSpeechPositions ? nil : pendingReplayOwed
        excludeReaderFromReplay()
        forgetHeardVoices()
        let engineAudio = prepared ?? fan.outputs[0]
        let tokens = historyRequests(engine, language: settings.languageCode, audio: engineAudio)
        let embedderAudio = watchingForSilence(fan.outputs[1], run: run)
        let soundObservations = soundDetector.map { $0.readings(audio: whileSoundAlertsAreOn(fan.outputs[2]), availability: soundAvailabilityReporter()) }

        if !awaitsConnection { publishListening() }

        embeddingTask = Task { [weak self] in
            await self?.consumeEmbeddings(embedderAudio, run: run)
        }

        if let soundObservations {
            stats.soundDetectionRunning = true
            soundTask = Task { [weak self] in
                for await reading in soundObservations {
                    guard let self, self.runID == run else { return }
                    self.handle(soundReading: reading)
                }
                // The classifier's stream can end on its own (the request
                // failed); captions carry on, but diagnostics should say
                // sound alerts are off rather than let them look armed.
                guard let self, self.runID == run, !Task.isCancelled else { return }
                self.stats.soundDetectionRunning = false
            }
        }

        streamTask = Task { [weak self] in
            guard let self else { return }
            var knownFailure: EngineUnavailability?
            var stopReason: String? = nil
            do {
                for try await var token in tokens {
                    guard self.runID == run || self.pausedRun == run else { break }
                    self.confirmConnection(run: run)
                    // History needs the original audio even when voice
                    // matching and replay use the untimed home path.
                    let historyToken = token
                    if self.activeSettings?.engine == .homeServer && !self.voiceGate.isEnabled {
                        token.speechStartSample = nil
                        token.speechEndSample = nil
                    }
                    if let crossing, crossing.beginsAfterGrace(token.speechStartSample) { self.endReplayOverlap(run: run) }
                    self.handle(token: token, historyToken: historyToken)
                    if token.isFinal { self.finalsHandled += 1 }
                    if let crossing, crossing.tokenHandled() { self.endReplayOverlap(run: run) }
                }
            } catch let error as CloudSpeechError {
                knownFailure = error.unavailability
                stopReason = String(describing: error)
            } catch let error as EngineUnavailability {
                knownFailure = error
                stopReason = error.detail
            } catch {
                stopReason = String(describing: error)
            }
            if self.pausedRun == run {
                self.finishPause(missing: stopReason != nil)
                return
            }
            // Reaching here while still "listening" means the engine gave up
            // on its own (recognizer error, model crash) while audio is
            // still flowing. That's a failure the user should see and be
            // able to retry, not a silent stop.
            guard self.runID == run, self.phase.isListening || self.connectionPendingRun == run else { return }
            // A mid-stream failure the engine already named (a rejected
            // key, no credit, the home server gone) -- reporting it
            // generically would show the wrong message, let
            // AutoRecoveryPolicy auto-retry a problem only a person can fix,
            // and keep CloudCover from handing over to the phone.
            if let knownFailure {
                self.fail(.engineUnavailable, detail: stopReason ?? "engine stream ended", engineUnavailability: knownFailure)
            } else {
                self.fail(.transcriptionStopped, detail: stopReason ?? "engine stream ended")
            }
        }

        let sleep = staleCommitSleep
        staleCommitTask = Task { [weak self] in
            var carriedSeconds = 0.0
            while !Task.isCancelled {
                guard let self, self.runID == run else { return }
                let idle = !self.stabilizer.hasOpenLine && self.voiceChecks.isEmpty
                let planned = idle ? Self.idleCheckSeconds : AudioStallWatchdog.tickSeconds
                let started = self.now()
                let nap = Task { await sleep(planned) }
                self.staleCommitNap = idle ? nap : nil
                await withTaskCancellationHandler { await nap.value } onCancel: { nap.cancel() }
                self.staleCommitNap = nil
                guard !Task.isCancelled, self.runID == run else { return }
                let elapsed = nap.isCancelled ? min(planned, self.now() - started) : planned
                self.commitStaleSegments()
                let total = carriedSeconds + elapsed
                let ticks = self.audioWatchdog.ticks(forElapsed: total)
                carriedSeconds = max(0, total - Double(ticks) * AudioStallWatchdog.tickSeconds)
                self.checkAudioIsArriving(elapsedTicks: ticks)
            }
        }
    }

    private func forgetCloudWaitRestart() {
        cloudWaitRestarted = false
        cloudWaitPace = nil
        connectionPendingRun = nil
    }

    private func publishListening() {
        stats.sessionStartedAt = now()
        listeningStartedAt = stats.sessionStartedAt
        phase = .listening
        logEvent(.listening)
        listeningSince = now()
        cloudWaitRestarted = false
        cloudWaitPace = nil
        audioWatchdog.reset()
    }

    private func confirmConnection(run: UUID) {
        guard connectionPendingRun == run, runID == run else { return }
        connectionPendingRun = nil
        publishListening()
    }

    private func audioFanOut(_ source: AsyncStream<[Float]>, run: UUID) -> AudioFanOut {
        AudioFanOut(source: source, count: soundDetector == nil ? 2 : 3) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.runID == run else { return }
                self.stats.glitchedAudioChunks += 1
            }
        } onChunk: { [counter = chunksArrivedCounter, recentAudio, writer = recentAudio.newWriter()] chunk in
            counter.increment()
            recentAudio.append(chunk, writer: writer)
        }
    }

    /// Keep checking the microphone while an embedding is in flight. Forward
    /// chunks in order without waiting for the voice model to finish.
    private func watchingForSilence(_ audio: AsyncStream<[Float]>, run: UUID) -> AsyncStream<[Float]> {
        let (samples, continuation) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .bufferingNewest(AudioFanOut.defaultBufferLimit))
        let task = Task { [weak self] in
            for await chunk in audio {
                guard let self, self.runID == run, !Task.isCancelled else { break }
                let wasQuiet = self.audioWatchdog.countingSilence
                self.audioWatchdog.heard(chunk, systemInterrupted: self.systemInterrupted || self.audio.isRecoveringSession)
                if self.audioWatchdog.countingSilence {
                    let used = self.audio.inputInUse
                    if wasQuiet && self.silentRoute != used { self.audioWatchdog.resetSilence() }
                    self.silentRoute = used
                }
                continuation.yield(chunk)
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return samples
    }

    /// A start overtaken while its model loaded stops keeping the audio
    /// it began early; the capture itself is the newer start's.
    private func abandon(_ earlyFan: AudioFanOut?) {
        earlyFan?.cancel()
    }

    public func stop() {
        approvedCellularVariant = nil
        stopCount += 1
        soundsOnlyRequestPending = false
        forgetCloudWaitRestart()
        starterGivenUp = false
        starterCutOff = false
        connectionBackDuringStarter = false
        if starterCover, waitingModelTask == nil, let starting = preparing?.engine { Task { await starting.cancelDownload() } }
        starterCover = false
        recentAudio.clear()
        historyAudioBoundary = 0
        untimedReplayOpen = false
        discardReplay()
        homeServerRecheck?.cancel()
        homeServerRecheck = nil
        cloudRecheck?.cancel()
        cloudRecheck = nil
        endWaitingModel()
        cancelScheduledRetry()
        // Stopped by hand: nothing held for a voice sample's end may start
        // captions again.
        retryAfterRecording = nil
        restartAfterRecording = nil
        retryAfterTranscription = nil
        recovery.reset()
        resetMicrophoneChangeRetries()
        listeningSince = nil
        endFallback()
        microphoneDrop.dismiss()
        tearDownSession()
        phase = .idle
        releaseAudioSession()
    }

    /// iOS is short of memory and ends the biggest apps first; a loaded
    /// speech model makes this one of the biggest. The warning goes in the
    /// diagnostics timeline, since an app iOS ended leaves no other trace.
    /// With captions not actually running -- idle, paused waiting to be
    /// resumed, or failed with no retry coming -- the engine kept loaded
    /// for a quick start or resume is let go too: the next one spends a
    /// few seconds loading the model again, where iOS ending the app
    /// instead would lose the conversation already on screen. Only while
    /// captions are running does it stay, and while `pausedForSpeech`: the
    /// phone saying a reply holds them for a phrase, and loading the model
    /// again then would miss the first words of the answer. Running, any
    /// other engine kept beside the one in use (a second loaded model, say
    /// the phone's while the cloud captions) goes without a pause in the
    /// captions (`MemoryRelief`).
    public func handleMemoryWarning(footprintBytes: Int64? = nil, pausedForSpeech: Bool = false) {
        cancelPausedReply()
        logEvent(.memoryWarning(footprintMegabytes: footprintBytes.map { Int($0 / StorageSpaceGate.bytesPerMegabyte) }))
        let stopped: Bool
        switch phase {
        case .idle:
            stopped = true
        case .paused where !pausedForSpeech:
            stopped = true
        case .failed where scheduledRetry == nil:
            stopped = true
        default:
            stopped = false
        }
        var inUse: Set<String> = []
        if !stopped {
            guard phase == .listening || phase == .paused, !isPreparingEngine else { return }
            guard let key = currentEngineKey ?? activeSettings.map({ engineCacheKey($0) }) else { return }
            inUse.insert(key)
            if waitingModelTask != nil || waitingModelReady, let covered = coveredSettings { inUse.insert(engineCacheKey(covered)) }
        }
        let relief = MemoryRelief.plan(cachedEngines: Array(engineCache.keys), inUse: inUse, captionsRunning: !stopped)
        relief.enginesToDrop.forEach { engineCache[$0] = nil }
        if let note = relief.journalNote { logEvent(.note(note)) }
    }

    /// `releasingAudio` is for a pause the person asked for: nothing listens
    /// for a while, so the audio session goes back to the system and the
    /// music or podcast that captions interrupted plays again. The default
    /// keeps it, for the pause that lasts a phrase: the phone talking over
    /// captions pauses them and resumes right after, and giving the session
    /// up around every phrase would let whatever else is playing in between
    /// take the speaker.
    public func pause(releasingAudio: Bool = false) {
        guard phase.isListening else { return }
        pauseCount += 1
        listeningSince = nil
        if let fanOut, fanOut.engineSamples.value > 0, streamTask != nil {
            // Only the token reader may outlive capture. The old run no
            // longer owns the microphone, sound alerts or recovery.
            let run = runID
            pausedRun = run
            stopCapture()
            if !releasingAudio { settleOpenLines() }
            pauseDeadline = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled, self?.pausedRun == run else { return }
                self?.finishPause(missing: true)
            }
        } else {
            tearDownSession()
        }
        phase = .paused
        if releasingAudio { releaseAudioSession() }
    }

    public func cancelPausedReply() {
        guard pausedRun != nil else { return }
        finishRecognition()
    }

    private func finishPause(missing: Bool) {
        if missing && !stabilizer.hasOpenLine {
            handle(token: TranscriptToken(utteranceID: UUID(), text: CaptionStabilizer.cutOffMark, isFinal: true, timestamp: now()))
        }
        finishRecognition()
        onPauseFinished?()
    }

    /// `settings` defaults to the snapshot from the last `start(settings:)`,
    /// but a caller that tracks its own live settings (the app's view
    /// model) should pass its current value: any engine, model, keyword
    /// alert, sound preference, or speaker threshold change made while
    /// paused would otherwise vanish on resume, silently restarting with
    /// whatever was in effect before the pause.
    public func resume(settings: AppSettings? = nil) async {
        cancelPausedReply()
        guard phase == .paused, var effective = settings ?? activeSettings else { return }
        // A voice sample holds the microphone: the resume waits for it to
        // end, instead of being dropped with nothing to bring captions back.
        guard !isRecordingVoice else {
            retryAfterRecording = HeldRetry(settings: settings, kind: .resume)
            return
        }
        soundsOnlyAskedDuringCall = false
        soundsOnlyRequestPending = false
        // A pause is not a new start: the phone's model that was covering
        // for the cloud or the home computer (the caller's settings still
        // say so) carries on, rather than trying it again with nothing
        // buffered and then reloading the model. The recheck brings it
        // back once it answers.
        let revision = profileRevision
        let instead = await insteadOfARefusingBuiltIn()
        guard phase == .paused else { return }
        guard !isRecordingVoice else {
            retryAfterRecording = HeldRetry(settings: settings.map { updatingProfiles(in: $0, since: revision) }, kind: .resume)
            return
        }
        if let instead {
            effective = instead
        } else {
            keepCovering(&effective)
        }
        phase = .idle
        await start(settings: updatingProfiles(in: effective, since: revision))
    }

    /// Asked again before the built-in recognition starts anew (a resume,
    /// a retry): one that refuses now (its language left the phone, or it
    /// no longer works on the phone alone) gives way to the model it stood
    /// in for, which waits for Wi-Fi as before or downloads if it can,
    /// instead of a failure about an engine nobody chose. The settings to
    /// start with in its place, or nil to carry on as before.
    private func insteadOfARefusingBuiltIn() async -> AppSettings? {
        guard isCoveringForCloud, coverReason == .waitingForWiFi, !waitingModelReady, !starterCover, let chosen = coveredSettings else { return nil }
        let builtInSettings = BuiltInWhileWaiting.captionSettings(for: chosen)
        guard let why = await probeEngine(for: builtInSettings).checkAvailability(languageCode: builtInSettings.languageCode).unavailability
        else { return nil }
        logEvent(.note("the built-in recognition can't caption any more (\(why.kind.rawValue)), back to the model it stood in for"))
        return chosen
    }

    /// Starting again while the phone's model covers (a resume, or a retry
    /// after the covering model itself failed) goes on covering: the
    /// recheck keeps trying what was chosen. Started from the phone's own
    /// settings, as a retry or a plain resume is, the cover was dropped
    /// and the home computer or the cloud was never tried again.
    /// The phone's built-in recognition standing in for a model that waits
    /// for Wi-Fi goes on likewise, from her settings or its own, until that
    /// model is ready; then the start is the model itself.
    private func keepCovering(_ settings: inout AppSettings) {
        guard isCoveringForCloud else { return }
        if coverReason == .waitingForWiFi {
            let starter = starterCover
            let chosen = starter || settings.engine == .appleSpeech ? (coveredSettings ?? settings) : settings
            let resumed = starter ? StarterModel.resumeSettings(chosen: chosen, modelReady: waitingModelReady) : BuiltInWhileWaiting.resumeSettings(chosen: chosen, modelReady: waitingModelReady)
            settings = resumed.settings
            nextStartCoversCloud = resumed.keepsBuiltIn
            return
        }
        if settings.engine == .cloud || settings.engine == .homeServer {
            let homeCoversCloud = coveredSettings?.engine == .cloud && activeSettings?.engine == .homeServer
            settings.engine = homeCoversCloud ? .homeServer : .whisperKit
        }
        nextStartCoversCloud = true
    }

    /// Her settings changed while captions were paused (the home computer's
    /// address or code, the engine, a model). The phone's model covering
    /// for the computer or the cloud is let go, so resuming tries what she
    /// chose now: kept, the cover carried on and its recheck kept trying
    /// the address from before the change, never switching over. A restart
    /// held for a voice sample's end predates the change and is let go too:
    /// kept, the recording's end started captions in the old language.
    public func settingsChangedWhilePaused() {
        cancelPausedReply()
        guard phase == .paused else { return }
        approvedCellularVariant = nil
        restartCount += 1
        restartAfterRecording = nil
        guard isCoveringForCloud else { return }
        isCoveringForCloud = false
        nextStartCoversCloud = false
        coverReason = nil
        coverDetail = nil
        coveredSettings = nil
        homeServerRecheck?.cancel()
        homeServerRecheck = nil
        cloudRecheck?.cancel()
        cloudRecheck = nil
        endWaitingModel()
    }

    /// Stops and starts again with new settings — the engine, model, or
    /// language changed. The transcript is kept; a switch mid-conversation
    /// shouldn't wipe what was already read.
    public func restart(settings: AppSettings, latest: (() -> AppSettings)? = nil) async {
        // A refused sounds-only start runs no captions to restart, and its
        // retry must not become captions; it reads the settings when tapped.
        if phase.failure?.soundsOnlyRetry != nil { return }
        restartCount += 1
        let mine = restartCount
        let revision = profileRevision
        let current = isCoveringForCloud ? coveredSettings : activeSettings
        let sameLanguage = phase.isListening && current?.engine == .whisperKit && settings.engine == .whisperKit &&
            current?.spokenLanguage == settings.spokenLanguage
        let changingModel = sameLanguage && current?.whisperModelVariant != settings.whisperModelVariant
        let replacingWait = pendingModelChange?.run == runID
        pendingModelChange = nil
        // Reselecting the running model cancels the wait without cutting off its final line.
        if replacingWait && sameLanguage && !changingModel && current?.preferredInputUID == settings.preferredInputUID { return }
        if changingModel {
            let run = runID
            pendingModelChange = (run, revision, latest ?? { settings })
            defer { if restartCount == mine { pendingModelChange = nil } }
            while !canSwitchBack(answeredChecks: switchBackAfterAnsweredChecks) {
                await switchBackSleep(0.05)
                guard !Task.isCancelled, runID == run, restartCount == mine, phase.isListening else { return }
            }
        }
        let updated = changingModel ? (latest?() ?? settings) : settings
        let settings = updatingProfiles(in: updated, since: revision)
        forgetCloudWaitRestart()
        // A voice sample holds the microphone: tearing the session down cut
        // it short, and `start` then refused to run, leaving captions idle
        // with nothing to bring them back. The restart waits for it.
        guard !isRecordingVoice else {
            restartAfterRecording = settings
            return
        }
        cancelScheduledRetry()
        recovery.reset()
        let stops = stopCount
        let pauses = pauseCount
        let pausedBefore = phase == .paused
        // The request is what the cover covers for from now on: the model
        // getting ready while the cover is asked takes over in the new
        // language, and a switch changed meanwhile (sound alerts, mobile
        // data downloads) lands in it instead of being undone afterwards.
        let asks = coversSameModel(as: settings)
        var covers = false
        if asks {
            coveredSettings = settings
            covers = await coverThroughRestart(settings)
        }
        // What happened while the cover was asked wins: a stop, a newer
        // restart (the model taking over and settings changed while paused
        // among them), a pause (the notification's Stop, also when a voice
        // sample follows it), or a voice sample that took the microphone,
        // which runs this restart once it ends.
        guard stopCount == stops, restartCount == mine else { return }
        let requested = asks ? coveredSettings ?? settings : settings
        if phase == .paused, pauseCount != pauses { return }
        guard !isRecordingVoice else {
            restartAfterRecording = requested
            return
        }
        if phase == .paused, !pausedBefore { return }
        tearDownSession()
        phase = .idle
        stats.engineRestarts += 1
        guard covers, coversSameModel(as: requested),
              let cover = starterCover ? StarterModel.settingsFor(requested) : BuiltInWhileWaiting.captionSettings(for: requested)
        else {
            await startSession(settings: requested, changingModel: changingModel)
            return
        }
        logEvent(.note("captions start again on what covers for the model while it gets ready"))
        coveredSettings = requested
        nextStartCoversCloud = true
        // The starter loading again counts as a model getting ready: a
        // retry of the chosen model meanwhile would load both at once.
        let startsStarter = starterCover
        if startsStarter { starterStarting += 1 }
        await start(settings: cover)
        if startsStarter { starterStarting -= 1 }
        getWaitingModelReadyIfAllowed()
    }

    /// A restart on the same model while it gets ready behind the built-in
    /// recognition or the starter (the spoken language changed, say) goes
    /// on with that cover in the new settings: waiting for the model's
    /// preparation instead turned captions off until the download ended,
    /// minutes on a slow connection. False where the cover can't caption
    /// the new settings; the start then waits for the model, as before.
    private func coverThroughRestart(_ settings: AppSettings) async -> Bool {
        if starterCover { return StarterModel.settingsFor(settings) != nil }
        let builtIn = BuiltInWhileWaiting.captionSettings(for: settings)
        let answer = await probeEngine(for: builtIn).checkAvailability(languageCode: builtIn.languageCode)
        return answer.unavailability == nil
    }

    private func coversSameModel(as settings: AppSettings) -> Bool {
        guard isCoveringForCloud, coverReason == .waitingForWiFi, !waitingModelReady, settings.engine == .whisperKit,
              let covered = coveredSettings
        else { return false }
        return engineCacheKey(covered) == engineCacheKey(settings)
    }

    /// For the retry button after a failure.
    /// Starts again after a failure. Anything but a failure is left alone:
    /// retrying in the middle of a start would begin a second model
    /// download or load on the same engine while the first is still going.
    /// See `resume(settings:)`: defaults to the last-started snapshot, but
    /// a caller with its own live settings should pass the current value
    /// so a change made while failed isn't silently dropped on retry.
    public func retry(settings: AppSettings? = nil) async {
        guard case .failed(let failure) = phase else { return }
        if let retry = failure.soundsOnlyRetry {
            guard !isRecordingVoice else { return }
            phase = retry == .paused ? .paused : .idle
            await listenForSoundsOnly()
            return
        }
        guard var effective = settings ?? activeSettings else { return }
        let failedAs = phase
        let revision = profileRevision
        let instead = await insteadOfARefusingBuiltIn()
        guard phase == failedAs else { return }
        let settings = settings.map { updatingProfiles(in: $0, since: revision) }
        // A voice sample holds the microphone. Tearing the session down cut
        // it short, and `start` then refused to run, so captions stayed
        // stopped with no retry left to bring them back.
        guard !isRecordingVoice else {
            retryAfterRecording = HeldRetry(settings: settings)
            return
        }
        guard !isTranscribingRecording else {
            retryAfterTranscription = HeldRetry(settings: settings)
            return
        }
        cancelScheduledRetry()
        tearDownSession()
        if let instead {
            effective = instead
        } else {
            keepCovering(&effective)
        }
        // Straight from the failure to starting, never through .idle, which
        // means stopped on purpose (the "captions came back" announcement
        // forgets the failure there).
        await start(settings: updatingProfiles(in: effective, since: revision))
    }

    /// The Retry button. A person asked, so automatic recovery starts over
    /// too: the attempts were used up (that is why captions stopped), and
    /// a glitch in the first minute after the tap found none left, so
    /// captions stopped again until someone noticed.
    public func retryAfterTap(settings: AppSettings? = nil) async {
        guard case .failed = phase else { return }
        forgetCloudWaitRestart()
        recovery.reset()
        resetMicrophoneChangeRetries()
        letCutOffStarterBack()
        await retry(settings: settings)
    }

    // A streaming recognizer can assign its first ID long after hearing
    // private words. Split its input at the captured sample, even if the
    // reader is behind. A request never receives audio from both sides.
    private func historyRequests(
        _ engine: any TranscriptionEngine, language: String, audio: AsyncStream<[Float]>
    ) -> AsyncThrowingStream<TranscriptToken, Error> {
        guard engine.kind == .appleSpeech || engine.kind == .cloud else {
            return engine.stream(languageCode: language, audio: audio)
        }
        let base = sessionAudioStart - replayedSamples
        let output = AsyncThrowingStream<TranscriptToken, Error>.makeStream()
        let run = runID
        var origin = 0
        var finishing: Task<Void, Never>?
        @MainActor func request(_ start: Int) -> (AsyncStream<[Float]>.Continuation, Task<Void, Never>) {
            let input = AsyncStream<[Float]>.makeStream(bufferingPolicy: .bufferingNewest(AudioFanOut.defaultBufferLimit))
            let tokens = engine.stream(languageCode: language, audio: input.stream)
            let reader = Task { [weak self] in
                var failure: Error?
                do {
                    for try await var token in tokens {
                        guard !Task.isCancelled else { return }
                        token.historyStartSample = start + (token.historyStartSample ?? 0)
                        token.speechStartSample = token.speechStartSample.map { start + $0 }
                        token.speechEndSample = token.speechEndSample.map { start + $0 }
                        output.continuation.yield(token)
                    }
                } catch {
                    failure = error
                }
                guard !Task.isCancelled, start == origin else { return }
                // Silence can finish this request first. Pause's existing
                // deadline cancels both readers if the older one hangs.
                if self?.pausedRun == run, let previous = finishing {
                    await withTaskCancellationHandler { await previous.value } onCancel: { previous.cancel() }
                }
                if !Task.isCancelled { output.continuation.finish(throwing: failure) }
            }
            return (input.continuation, reader)
        }
        let first = request(0)
        let pump = Task { [weak self] in
            var (sink, reader) = first
            var position = 0
            defer { finishing?.cancel() }
            for await chunk in audio {
                guard !Task.isCancelled, let self else { break }
                let boundary = self.historyAudioBoundary - base
                if boundary > origin && position >= boundary {
                    // Closing the audio lets even an untimed recognizer
                    // deliver its last words with their original privacy.
                    finishing?.cancel()
                    finishing = reader
                    sink.finish()
                    origin = position
                    (sink, reader) = request(origin)
                }
                sink.yield(chunk)
                position += chunk.count
            }
            sink.finish()
            let last = reader
            await withTaskCancellationHandler { await last.value } onCancel: { last.cancel() }
        }
        output.continuation.onTermination = { _ in pump.cancel() }
        return output.stream
    }

    /// Called at both ends of a private stretch. A final may still be waiting
    /// for its voice check, and an open line can split into new lines later.
    public func excludePendingFromHistory() {
        historyAudioBoundary = recentAudio.totalAppended
        historyExcludedIDs.formUnion(voiceChecks.map(\.id))
        historyExcludedIDs.formUnion(possibleReadbacks.keys)
        historyExcludedIDs.formUnion(stabilizer.stillChangingIDs)
    }

    /// A late first caption or a replacement recognizer can give private
    /// speech a new ID. Sample zero includes any replay before the live mic.
    private func excludePrivateSpeech(_ token: TranscriptToken, afterPrefix: Int?) {
        guard historyAudioBoundary > 0 else { return }
        let firstPublicSample = historyAudioBoundary - (sessionAudioStart - replayedSamples)
        guard firstPublicSample > 0 else { return }
        if let afterPrefix, afterPrefix + replayedSamples >= firstPublicSample { return }
        if let start = token.historyStartSample ?? token.speechStartSample {
            guard start < firstPublicSample else {
                untimedReplayOpen = false
                return
            }
        } else if activeSettings?.engine != .homeServer && !untimedReplayOpen && recentAudio.totalAppended > historyAudioBoundary {
            // Until new audio arrives, even an untimed result is private.
            guard let end = token.speechEndSample, end <= firstPublicSample else { return }
        }
        historyExcludedIDs.insert(token.utteranceID)
        if token.isFinal, let end = token.speechEndSample, end >= firstPublicSample {
            untimedReplayOpen = false
        }
    }

    public func clearTranscript() {
        cancelPausedReply()
        keywordLine = nil
        cutBeforeKeywordLine = nil
        let stillChanging = stabilizer.stillChangingIDs
        historyExcludedIDs.subtract(segments.lazy.filter(\.isSettled).map(\.id))
        discardReplay()
        if earlyCaptureRun == runID, let fanOut {
            hiddenUntil.removeAll()
            configureVoiceGate(activeSettings?.speakerProfiles ?? [])
            replayTask?.cancel()
            replayTask = nil
            replayFloor = sessionAudioStart + fanOut.discardBeforeListening()
        }
        // The same engine can finish a suppressed line after Clear. Keep
        // its decision, but never count its audio against the next line.
        withheldLines.formIntersection(stillChanging)
        resetVoiceChecks(at: voiceGate.isEnabled ? liveSamples : 0)
        segments = []
        defer { onCaptionsChanged?() }
        // The engine keeps sending the sentence being said, each time with
        // all of its words so far; to a fresh stabilizer it looked new, and
        // the words from before "Delete all captions from the screen" came
        // straight back. The words each such line has sent so far are
        // remembered so only what is said after the tap shows (see
        // `handle(token:)`); a second clear in the same sentence remembers
        // the whole sentence again, which already holds the first one's.
        for segment in stabilizer.segments where stillChanging.contains(segment.id) {
            let sent = Self.comparableWords(incomingText[segment.id] ?? segment.text)
            guard let before = clearedUtterances[segment.id] else {
                clearedUtterances[segment.id] = sent
                continue
            }
            // The engine's last version can be shorter than what the screen
            // shows (it took a word back, and that version, all cleared
            // words, was ignored): then the words cleared before and those
            // shown since are what this clear takes away.
            let shown = Self.comparableWords(segment.text)
            clearedUtterances[segment.id] = sent.suffix(shown.count).elementsEqual(shown) ? sent : before + shown
        }
        incomingText = incomingText.filter { stillChanging.contains($0.key) }
        stabilizer = CaptionStabilizer(silenceCommitThreshold: stabilizer.silenceCommitThreshold)
        startNewConversation()
        clusterer.linesCleared()
        keywordHits = []
        keywordHitSegmentIDs = []
        handFixes = [:]
        keywordDeduplicator.forgetAll()
    }

    // MARK: - Alerts

    /// Replaces the keyword list without a restart; the deduplicator is
    /// reset so a newly added word can fire on a sentence still pending.
    /// Also re-primes the running engine, since a word added, removed or
    /// toggled here changes which alert phrases belong in its hint list.
    public func setKeywordAlerts(_ alerts: [KeywordAlert]) {
        keywordMatcher = KeywordAlertMatcher(alerts: alerts, captionLanguage: keywordMatcher.captionLanguage)
        activeSettings?.keywordAlerts = alerts
        // Switching back from a cover starts again from what was covered:
        // without this, a word added meanwhile stopped firing.
        coveredSettings?.keywordAlerts = alerts
        keywordDeduplicator.forgetAll()
        let userVocabulary = activeSettings?.vocabulary ?? []
        Task { [weak self] in
            guard let self else { return }
            let terms = self.primedVocabulary(userVocabulary: userVocabulary)
            guard let currentEngine = self.currentEngine, self.phase.isListening || self.phase == .paused else { return }
            await currentEngine.setVocabulary(terms)
        }
    }

    public func dismissSoundAlert(id: UUID) {
        soundAlerts.removeAll { $0.id == id }
        // Tapped away, an alarm no longer holds the banner: kept, a sound
        // heard after it never took the banner, and closing a covering
        // screen handed back nothing.
        if bannerSoundAlert?.id == id {
            let latest = screenSoundAlert?.id == id ? nil : screenSoundAlert
            bannerSoundAlert = latest
            bannerSoundAlertRaisedAt = latest == nil ? nil : screenSoundAlertRaisedAt
        }
    }

    public func clearSoundAlerts() {
        soundAlerts = []
        screenSoundAlert = nil
        screenSoundAlertRaisedAt = nil
        bannerSoundAlert = nil
        bannerSoundAlertRaisedAt = nil
    }

    /// How long `alert`'s banner still has: the rest of its time when it is
    /// the screen's alert, its whole time otherwise. A banner shown over a
    /// sheet went with the sheet; shown again on the caption screen, a
    /// siren's keeps the rest of its time to the next alert, and a banner
    /// whose time is up isn't shown again.
    /// `screenSoundAlert` while its banner time lasts, nil after. The
    /// caption screen only sees what changed while the app was away once
    /// she comes back to it: an alert heard then was already a notification,
    /// and buzzing, flashing or reading it out now would pass it off as new.
    public var currentScreenSoundAlert: SoundAlert? {
        guard let alert = screenSoundAlert, bannerSecondsLeft(for: alert) > 0 else { return nil }
        return alert
    }

    /// `bannerSoundAlert` while its banner time lasts, nil after.
    public var currentBannerSoundAlert: SoundAlert? {
        guard let alert = bannerSoundAlert, bannerSecondsLeft(for: alert) > 0 else { return nil }
        return alert
    }

    public func bannerSecondsLeft(for alert: SoundAlert) -> Double {
        let raisedAt = alert.id == screenSoundAlert?.id ? screenSoundAlertRaisedAt
            : alert.id == bannerSoundAlert?.id ? bannerSoundAlertRaisedAt : nil
        guard let raised = raisedAt else { return alert.bannerSeconds }
        // A clock set back since would otherwise add the jump to the time left.
        return min(alert.bannerSeconds, max(0, alert.bannerSeconds - (now() - raised)))
    }

    /// Whether an alert of this importance may buzz now: nothing is
    /// buzzing, or it is more important than the pattern playing, which it
    /// then replaces. Same rule as Android's `AlertBuzzGuard`, timed on the
    /// uptime clock so a wall clock set back cannot let a lower alert in.
    public func mayBuzz(_ importance: SoundEvent.Importance) -> Bool {
        buzzGuard.mayBuzz(importance, at: buzzClock())
    }

    public func mayLight(_ importance: SoundEvent.Importance) -> Bool {
        buzzGuard.mayLight(importance, at: buzzClock())
    }

    private var buzzGuard = AlertBuzzGuard()

    /// The one gate every phone vibration passes: true when the pattern
    /// may play (and is then recorded as the running one), false when a
    /// pattern of the same or a higher rank is still playing. The caller
    /// plays the haptic only on true.
    public func startBuzz(_ vibration: AlertVibration, importance: SoundEvent.Importance = .low) -> Bool {
        guard mayBuzz(importance) else { return false }
        ignoreSounds(whileVibrating: vibration, importance: importance)
        return true
    }

    /// A pattern of the phone's own is still playing (without the tail
    /// the classifier may still report it for).
    public var isBuzzing: Bool { (buzzingFrom..<buzzingUntil).contains(now()) }

    /// iOS decides whether a notification vibrates. Guard only phone labels
    /// for one classifier window without reserving a foreground buzz.
    public func ignoreNotificationRing() {
        soundPolicy.ignoreNotificationRing(at: now(), for: Self.soundReportDelaySeconds)
    }

    /// Stops taking a buzz for a sound while the phone vibrates for an
    /// alert, and for a moment after, since the classifier reports what it
    /// heard a little late. A phone buzzing on a table is, to the
    /// classifier, a phone ringing or an alarm clock: without this the
    /// vibration raises an alert of its own, which vibrates again. Only
    /// `SoundEventCatalog.vibrationLookalikes` are ignored; a siren, a smoke
    /// alarm or the doorbell in the same moment still comes through.
    public func ignoreSounds(whileVibrating vibration: AlertVibration, importance: SoundEvent.Importance = .low) {
        let start = now()
        buzzGuard.started(importance, vibration: vibration, at: buzzClock())
        if (buzzingFrom..<buzzingUntil).contains(start) {
            buzzingUntil = max(buzzingUntil, start + vibration.totalSeconds)
        } else {
            buzzingFrom = start
            buzzingUntil = start + vibration.totalSeconds
        }
        let end = start + vibration.totalSeconds + Self.soundReportDelaySeconds
        // A buzz still going on carries on; otherwise the window starts now.
        // Kept as a range: a clock set back an hour after a buzz otherwise
        // left phones ringing and knocks ignored until it caught up.
        if (soundsIgnoredFrom..<soundsIgnoredUntil).contains(start) {
            soundsIgnoredUntil = max(soundsIgnoredUntil, end)
        } else {
            soundsIgnoredFrom = start
            soundsIgnoredUntil = end
        }
    }

    /// How long after a sound the classifier may still be reporting it: its
    /// window is about a second long.
    static let soundReportDelaySeconds: TimeInterval = 1.5

    private var readingSoundAlerts: [SoundAlert] = []

    func handle(soundReading reading: [SoundObservation]) {
        var alerts = reading.compactMap { evaluate($0) }
        // Only an independently confirmed siren can take a siren's place.
        // Leave a simultaneous smoke alarm or other sound in its own slot.
        if let air = alerts.firstIndex(where: { $0.event.identifier == "civil_defense_siren" }),
           let ordinary = alerts[..<air].firstIndex(where: { SoundEventCatalog.alertKey(for: $0.event) == "siren" }) {
            alerts.swapAt(ordinary, air)
        }
        for alert in alerts { present(alert) }
    }

    private func evaluate(_ observation: SoundObservation) -> SoundAlert? {
        // Judged by when the classifier produced the reading, not when it
        // got here, and dropped before the policy, so the phone's own buzz
        // doesn't start a cooldown that would hide a real ring right after.
        if (soundsIgnoredFrom..<soundsIgnoredUntil).contains(observation.timestamp),
           SoundEventCatalog.vibrationLookalikes.contains(observation.identifier) {
            return nil
        }
        soundNearMisses.record(observation, alertConfidence: soundPolicy.requiredConfidence(for: observation.identifier))
        if let alert = soundPolicy.evaluate(observation) { return alert }
        if let shown = bannerSoundAlert, shown.uncertainBang,
           observation.confidence >= 0.85,
           (0...1.5).contains(observation.timestamp - shown.timestamp),
           observation.identifier == shown.event.identifier,
           soundPolicy.preferences.isEnabled, !soundPolicy.preferences.isMuted(observation.identifier),
           let event = SoundEventCatalog.event(for: observation.identifier) {
            let corrected = SoundAlert(id: shown.id, event: event, confidence: observation.confidence, timestamp: shown.timestamp)
            bannerSoundAlert = corrected
            if screenSoundAlert?.id == shown.id { screenSoundAlert = corrected }
            if let index = soundAlerts.lastIndex(where: { $0.id == shown.id }) { soundAlerts[index] = corrected }
        }
        return nil
    }

    private func present(_ alert: SoundAlert) {
        soundAlerts.append(alert)
        // Announce only the preferred label for one sound. A different
        // sound still gets its own cue without displacing the banner.
        if readingSoundAlerts.first?.timestamp != alert.timestamp { readingSoundAlerts = [] }
        let weakerInSameReading = readingSoundAlerts.contains {
            $0.event.importance >= alert.event.importance
                && SoundEventCatalog.mayBeSameSound($0.event.identifier, alert.event.identifier)
        }
        if !weakerInSameReading {
            let outranked = readingSoundAlerts.contains { $0.event.importance >= alert.event.importance }
            readingSoundAlerts.append(alert)
            if !outranked {
                if alert.takesBanner(from: currentBannerSoundAlert) {
                    bannerSoundAlert = alert
                    bannerSoundAlertRaisedAt = now()
                }
                screenSoundAlert = alert
                screenSoundAlertRaisedAt = now()
            } else {
                ownCueSoundAlerts.append((alert, now()))
                ownCueSerial += 1
            }
            onSoundAlert?(alert)
        }
        if soundAlerts.count > Self.maxSoundAlerts {
            soundAlerts.removeFirst(soundAlerts.count - Self.maxSoundAlerts)
        }
    }

    /// The queued alerts still fresh enough to cue; older ones (heard while
    /// the app was away, already a notification) are dropped.
    public func takeOwnCueSoundAlerts(at time: TimeInterval? = nil) -> [SoundAlert] {
        let current = time ?? now()
        defer { ownCueSoundAlerts = [] }
        return ownCueSoundAlerts.filter { (0...Self.ownCueMaxAge).contains(current - $0.queuedAt) }.map(\.alert)
    }

    private func scanForKeywords(in segment: TranscriptSegment) {
        guard !withheldLines.contains(segment.id) else { return }
        var matches = segment.isCommitted
            ? keywordReader.matches(in: segment.text, with: keywordMatcher)
            : keywordReader.matches(inLiveText: segment.text, with: keywordMatcher)
        if segment.id == keywordLine, let previous = cutBeforeKeywordLine,
           !withheldLines.contains(previous), segments.count >= 2, let current = segments.last, current.id == segment.id {
            let left = segments[segments.count - 2]
            if left.id == previous, left.isSettled, left.languageCode == current.languageCode,
               left.speakerClusterID == current.speakerClusterID {
                let crossing = keywordMatcher.matchesAcrossCut(from: left.text, to: segment.text, live: !segment.isCommitted)
                // A preview can have shown the whole phrase before the engine chose the cut.
                let reported = crossing.filter { match in
                    keywordHits.contains { $0.segmentID == previous && $0.match == match }
                }
                if !reported.isEmpty { keywordDeduplicator.newMatches(utteranceID: segment.id, matches: reported) }
                matches = crossing.map { hit in
                    var moved = hit
                    moved.wordIndex = 0
                    return moved
                } + matches
            }
        }
        guard !matches.isEmpty else {
            // The finished text can take back a word a live guess had: the
            // line's bell and highlight follow what the line says now.
            keywordHitSegmentIDs.remove(segment.id)
            return
        }
        // Marked whenever it says the word, even when that isn't news: a
        // live guess can drop the word and the finished text bring it back.
        keywordHitSegmentIDs.insert(segment.id)
        let fresh = keywordDeduplicator.newMatches(utteranceID: segment.id, matches: matches)
        guard !fresh.isEmpty else { return }
        let timestamp = now()
        let hits = fresh.map { KeywordHit(segmentID: segment.id, match: $0, timestamp: timestamp) }
        keywordHits.append(contentsOf: hits)
        onKeywordHits?(hits, segment)
        if keywordHits.count > Self.maxKeywordHits {
            keywordHits.removeFirst(keywordHits.count - Self.maxKeywordHits)
        }
    }

    // MARK: - Inputs

    /// Switches to the input `uid`. Returns whether that input is the one
    /// in use afterwards: the system can refuse it, or settle on another.
    @discardableResult
    public func selectInput(uid: String) -> Bool {
        unplugTicket = nil
        endFallback()
        activeSettings?.preferredInputUID = uid
        coveredSettings?.preferredInputUID = uid
        restartAfterRecording?.preferredInputUID = uid
        retryAfterRecording?.settings?.preferredInputUID = uid
        do {
            try audio.selectInput(uid: uid)
            stats.inputChanges += 1
            syncInputs()
            // Her own choice in the picker: the microphone she left was
            // not lost, and saying "disconnected" would be untrue.
            if selectedInputUID == uid { microphoneDrop.dismiss() }
        } catch {
            // A failed switch leaves the previous input active, which is
            // strictly better than dropping a live conversation over a mic
            // the system refused. The caller says so on screen.
        }
        return selectedInputUID == uid
    }

    /// Re-reads the input list from the audio layer. Public so the mic
    /// picker can refresh on demand ("I just plugged it in").
    /// For the mic picker's refresh button: asks the system again rather
    /// than re-reading the last list, which is empty if captions never got
    /// as far as setting up the microphone.
    public func refreshInputs() {
        audio.refreshInputs()
        syncInputs()
    }

    private func resetMicrophoneSilence() {
        audioWatchdog.resetSilence()
        soundsOnlyWatchdog.resetSilence()
        soundsOnlyMicrophoneSilent = false
    }

    private func inputsChanged() {
        stats.inputChanges += 1
        syncInputs(routeChanged: true)
        checkReplacement()
        retryWhenMicrophonesChange()
    }

    /// Captions stopped for a microphone problem with no retry left (a
    /// hearing aid at the edge of its range dropping out a few times in a
    /// minute uses them up) stayed stopped after it came back, until
    /// someone tapped: a change of microphones is a new chance, as a
    /// returning network is for a download. At most once in
    /// `microphoneChangeRetrySeconds`, since taking the session down can
    /// itself be reported as a change. Allow two returns per failure
    /// streak, even when those reports are spaced farther apart.
    private func retryWhenMicrophonesChange() {
        guard microphoneRetryTask == nil, scheduledRetry == nil, !systemInterrupted,
              microphoneChangeRetries < 2, phase.failure?.silentInput == nil,
              let kind = phase.failure?.kind, kind == .audioSessionFailed || kind == .noAudioInputs,
              !availableInputs.isEmpty
        else { return }
        let at = now()
        if let last = lastMicrophoneChangeRetryAt, at >= last, at - last < Self.microphoneChangeRetrySeconds { return }
        lastMicrophoneChangeRetryAt = at
        microphoneChangeRetries += 1
        recovery.reset()
        // A voice sample holds the microphone: captions try again when it
        // is done, as a Retry tapped meanwhile would. Dropped here, the
        // change was never answered and captions stayed stopped.
        guard !isRecordingVoice else {
            logEvent(.note("the microphones changed during a voice recording, trying captions again after it"))
            if retryAfterRecording == nil { retryAfterRecording = HeldRetry(settings: nil) }
            return
        }
        logEvent(.note("the microphones changed, trying captions again"))
        let failedRun = runID
        microphoneRetryTask = Task { [weak self] in
            guard let self else { return }
            defer { self.microphoneRetryTask = nil }
            guard runID == failedRun, !systemInterrupted, phase.failure?.silentInput == nil else { return }
            await retry()
        }
    }

    static let microphoneChangeRetrySeconds: TimeInterval = 30
    /// Sounds alone whose microphone stopped are tried again after each of
    /// these waits, about ten minutes in all, then stop and say so. Listening
    /// for `soundsOnlyHealthySeconds` starts the count again. The same
    /// numbers as on Android (Tests/Fixtures/logic/sounds-only-retry.json).
    static let soundsOnlyRetrySeconds: [TimeInterval] = [1, 3, 10, 30, 60, 120, 300]
    static let soundsOnlyHealthySeconds: TimeInterval = 60

    private func syncInputs(routeChanged: Bool = false) {
        availableInputs = audio.availableInputs
        returnToPickIfBack()
        let previous = selectedInputUID
        selectedInputUID = audio.selectedInputUID
        let current = availableInputs.first(where: { $0.uid == selectedInputUID })
        // The route can change even when the picker still shows the same input.
        if routeChanged || selectedInputUID != previous { resetMicrophoneSilence() }
        if selectedInputUID != previous {
            if let current {
                journalOnly(.input(name: current.portName, type: current.portType))
            }
            // Only stopped captions let it go unsaid: paused, starting or
            // waiting to try again, they come back on whatever microphone
            // is left, with nothing saying it changed. Sound alerts alone
            // keep the phase idle but are listening too, so they say it.
            microphoneDrop.inputChanged(from: lastSelectedInput, to: current, isListening: phase != .idle || isListeningForSoundsOnly, preferredUID: activeSettings?.preferredInputUID)
        }
        // Remembered apart from the list: the one that just went away is
        // no longer in it.
        if let current { lastSelectedInput = current }
        reviewRouting()
        // Still listed, the pick was not disconnected: the phone records
        // from another input, which the routing notice says. One event,
        // one notice.
        if let lost = microphoneDrop.lost, lost.uid == activeSettings?.preferredInputUID,
           availableInputs.contains(where: { $0.uid == lost.uid }) {
            microphoneDrop.dismiss()
        }
    }

    /// Her own pick, listed, while the system records from another listed
    /// input (or, after the pick stopped sending sound, the phone's own
    /// microphone took over). Compared with the saved pick, not
    /// `selectedInputUID`, which already follows the route on the iPhone.
    private func routingNow() -> RoutedElsewhere? {
        guard phase == .listening else { return nil }
        if let fallback {
            return availableInputs.contains(where: { $0.uid == fallback.picked.uid }) ? fallback : nil
        }
        guard let preferred = activeSettings?.preferredInputUID,
              let picked = availableInputs.first(where: { $0.uid == preferred }),
              let usedUID = audio.inputInUse,
              let used = availableInputs.first(where: { $0.uid == usedUID })
        else { return nil }
        // Phones list more than one microphone of their own and record
        // from either.
        if picked.portType == .builtInMic, used.portType == .builtInMic { return nil }
        return used.uid != picked.uid ? RoutedElsewhere(picked: picked, inUse: used) : nil
    }

    /// Arms the settle timer for a new mismatch, and takes the notice down
    /// once the mismatch is over.
    private func reviewRouting() {
        let candidate = routingNow()
        guard candidate != routingCandidate else { return }
        routingCandidate = candidate
        routingTask?.cancel()
        routingTask = nil
        routedElsewhere = nil
        guard let candidate else { return }
        let wait = routingSettleWait
        routingTask = Task { [weak self] in
            await wait(RoutedElsewhere.settleSeconds)
            guard !Task.isCancelled, let self, self.routingCandidate == candidate else { return }
            self.routedElsewhere = candidate
        }
    }

    /// Hides the routing notice until the routing changes again: the same
    /// mismatch is not armed twice.
    public func dismissRoutedElsewhere() {
        routedElsewhere = nil
    }

    /// Her own pick, when it is the input listening and not one of the
    /// phone's own microphones. A pick the system accepted while it records
    /// from another input is not listening: a stall there is not the pick's.
    private func pickInUse() -> AudioInputDescriptor? {
        guard fallback == nil, let preferred = activeSettings?.preferredInputUID, selectedInputUID == preferred,
              audio.inputInUse.map({ $0 == preferred }) ?? true else { return nil }
        return availableInputs.first { $0.uid == preferred && $0.portType != .builtInMic }
    }

    /// Counts a failure of the watchdog against her pick. The second in a
    /// row hands the next start to the phone's own microphone: retrying the
    /// same silent pick only failed again until the retries ran out.
    /// Returns the pick's name for the failure, or nil when it was not her
    /// pick.
    private func countPickFailure() -> String? {
        guard let pick = pickInUse() else { return nil }
        if failingPick != pick.uid || listeningSince.map({ now() - $0 >= recovery.healthyListeningSeconds }) == true {
            pickFailures = 0
        }
        failingPick = pick.uid
        pickFailures += 1
        if pickFailures >= Self.fallbackAfterFailures, let builtIn = availableInputs.first(where: { $0.portType == .builtInMic }) {
            fallback = RoutedElsewhere(picked: pick, inUse: builtIn)
            pickLeftTheList = false
            logEvent(.note("the picked microphone sent no sound twice, trying the phone's own"))
        }
        return pick.portName
    }

    private func endFallback() {
        fallback = nil
        failingPick = nil
        pickFailures = 0
        pickLeftTheList = false
    }

    /// The pick went away and came back (reconnected): it is tried again,
    /// at once while listening.
    private func returnToPickIfBack() {
        guard let held = fallback else { return }
        guard availableInputs.contains(where: { $0.uid == held.picked.uid }) else {
            pickLeftTheList = true
            return
        }
        guard pickLeftTheList else { return }
        endFallback()
        guard phase.isListening else { return }
        // Refused: captions carry on through the phone's own microphone.
        try? audio.selectInput(uid: held.picked.uid)
    }

    /// Hides the notice until another microphone drops.
    public func dismissMicrophoneDrop() {
        microphoneDrop.dismiss()
    }

    /// What the running engine says about its own work; see
    /// `TranscriptionEngine.diagnosticsSummary`.
    public func engineDiagnostics() async -> String? {
        await currentEngine?.diagnosticsSummary()
    }

    public func engineLivePassMeasurement() async -> LivePassMeasurement? {
        await currentEngine?.livePassMeasurement()
    }

    public func engineFitPassMeasurement() async -> LivePassMeasurement? {
        await currentEngine?.fitPassMeasurement()
    }

    public func engineLowPowerFitPassMeasurement() async -> LivePassMeasurement? {
        await currentEngine?.lowPowerFitPassMeasurement()
    }

    private func logEvent(_ kind: PipelineEvent.Kind) {
        let count = eventLog.events.count
        let last = eventLog.events.last
        eventLog.record(kind, at: now())
        if let event = eventLog.events.last, eventLog.events.count != count || event != last {
            onEvent?(event)
        }
    }

    /// Steps and microphone changes would crowd the short in-memory log out
    /// of the failures it is there to tell in order; the journal has room.
    private func journalOnly(_ kind: PipelineEvent.Kind) {
        onEvent?(PipelineEvent(at: now(), kind: kind))
    }

    /// A line for each step of getting ready, with how long the one before
    /// took. Download percentages aren't steps.
    private func noteStep(from old: PipelinePhase) {
        let name = Self.stepName(phase)
        guard name != Self.stepName(old) else { return }
        let time = now()
        let took = stepBeganAt.map { time - $0 }
        stepBeganAt = time
        // Listening, failures and pauses have their own, fuller lines.
        guard phase.isTransitioning else { return }
        journalOnly(.step(name, afterSeconds: old.isTransitioning ? took : nil))
    }

    private static func stepName(_ phase: PipelinePhase) -> String {
        switch phase {
        case .idle: return "idle"
        case .requestingMicrophonePermission: return "asking for the microphone"
        case .preparingEngine(let progress):
            let model = progress.detail.map { " \($0)" } ?? ""
            return "engine: \(progress.stage.rawValue)\(model)\(progress.isFirstTime ? " (setting up for this phone)" : "")"
        case .startingAudio: return "starting audio"
        case .listening: return "listening"
        case .paused: return "paused"
        case .failed: return "failed"
        }
    }

    // MARK: - Speakers

    /// What the active embedder's output looks like: what it declares, or
    /// else probed on silence (enrollment is rare, not on the hot audio
    /// path). Declaring it matters: this runs at launch, on the main
    /// thread, and a probe loads the model.
    /// A profile saved by a since-replaced embedder (see
    /// `EmbeddingClusterer.assign`) is a different length and can never be
    /// matched against live speech; seeding it anyway would still count as
    /// a real "speaker identified" in diagnostics forever.
    private var expectedEmbeddingLength: Int? {
        if let length = embedder.embeddingLength { return length }
        return embedder.embed(
            samples: [Float](repeating: 0, count: Int(Self.embeddingWindowSeconds * Self.sampleRate)),
            sampleRate: Self.sampleRate
        )?.count
    }

    /// False for a voice print the current embedder can't compare against
    /// live speech: that person is never named until recorded again.
    public func canRecognize(_ profile: SpeakerProfile) -> Bool {
        guard let expected = expectedEmbeddingLength else { return true }
        return profile.embedding.count == expected
    }

    /// Seeds the clusterer with a saved profile so that person is named
    /// from their first utterance. Does nothing for a profile whose voice
    /// print predates the current embedder — see `expectedEmbeddingLength`.
    public func enroll(profile: SpeakerProfile) {
        guard canRecognize(profile) else { return }
        profileClusters[profile.id] = clusterer.enroll(name: profile.name, embedding: profile.embedding)
        speakerClusters = clusterer.clusters
    }

    /// Which voice each saved profile was seeded as, so deleting one of
    /// several prints under the same name stops that one being listened for.
    private var profileClusters: [UUID: Int] = [:]

    /// A saved voice print was deleted while the person keeps another one:
    /// the deleted print (a recording of the wrong person, say) no longer
    /// puts their name on anyone for the rest of this session.
    public func forgetProfile(id: UUID) {
        guard let clusterID = profileClusters.removeValue(forKey: id) else { return }
        clusterer.forgetName(ofCluster: clusterID)
        speakerClusters = clusterer.clusters
    }

    /// Computes an embedding from an enrollment recording, or nil if the
    /// recording was too short to say anything about the voice.
    public func embedding(forEnrollmentSamples samples: [Float]) -> [Float]? {
        Self.averagePrint(of: Self.speechWindows(in: samples), embedder: embedder, sampleRate: Self.sampleRate)
    }

    /// The same, with the model run off the main thread. Enrolling can be
    /// the first time the speaker model is needed, and its first load can
    /// take seconds: the screen stays responsive meanwhile.
    public func embeddingInBackground(forEnrollmentSamples samples: [Float]) async -> [Float]? {
        let windows = Self.speechWindows(in: samples)
        let embedder = self.embedder
        let sampleRate = Self.sampleRate
        return await Task.detached(priority: .userInitiated) {
            Self.averagePrint(of: windows, embedder: embedder, sampleRate: sampleRate)
        }.value
    }

    nonisolated private static func averagePrint(of windows: [[Float]], embedder: any SpeakerEmbedding, sampleRate: Double) -> [Float]? {
        // Made the way live speech is matched: 1.5 s windows, only those
        // with enough speech in them, averaged. One print of the whole
        // recording mixed the pauses between sentences into the voice,
        // and a recording nobody spoke in still became a "voice".
        var prints: [[Float]] = []
        for window in windows {
            // A print with a NaN in it can't be compared, and can't be
            // saved either (JSON has no NaN): one would make every later
            // settings save fail.
            guard let embedding = embedder.embed(samples: window, sampleRate: sampleRate),
                  !embedding.isEmpty,
                  embedding.allSatisfy(\.isFinite),
                  prints.isEmpty || embedding.count == prints[0].count
            else { continue }
            prints.append(embedding)
        }
        guard prints.count >= minimumEnrollmentWindows else { return nil }
        return consistentAverage(of: prints)
    }

    /// Below this likeness to the recording's own average, a window is
    /// taken for someone else: the TV, or a relative talking over her.
    nonisolated static let enrollmentOutlierBelow: Float = 0.3

    /// The average voice, leaving out the windows that don't sound like
    /// the rest. Without it the TV the enrolling screen invites her to
    /// leave on was blended into the saved voice. When most windows would
    /// go, the whole average is kept: it was the only answer before.
    nonisolated static func consistentAverage(of prints: [[Float]]) -> [Float] {
        func mean(_ list: [[Float]]) -> [Float] {
            var sum = [Float](repeating: 0, count: list[0].count)
            for print in list { for index in sum.indices { sum[index] += print[index] } }
            return sum.map { $0 / Float(list.count) }
        }
        let all = mean(prints)
        let alike = prints.filter { cosineSimilarity($0, all) >= enrollmentOutlierBelow }
        guard alike.count >= minimumEnrollmentWindows, alike.count * 2 > prints.count else { return all }
        return mean(alike)
    }

    /// How far past its length an enrollment recording may run before it
    /// is given up on.
    var enrollmentStallSeconds: Double = 5

    /// A voice print needs this many windows of speech, about 4.5 seconds
    /// of someone talking, to be worth keeping.
    nonisolated static let minimumEnrollmentWindows = 3

    /// `samples` cut into embedding windows, keeping those that hold as
    /// much speech as live matching asks for. Fed through a voice detector
    /// in chunks about the size the microphone delivers.
    static func speechWindows(in samples: [Float]) -> [[Float]] {
        let chunkSize = 800
        let windowSamples = Int(embeddingWindowSeconds * sampleRate)
        var detector = EnergyVoiceDetector()
        var windows: [[Float]] = []
        var buffer: [Float] = []
        var speechSamples = 0
        var offset = 0
        while offset < samples.count {
            let end = min(offset + chunkSize, samples.count)
            let chunk = Array(samples[offset..<end])
            buffer.append(contentsOf: chunk)
            if detector.isSpeech(chunk) {
                speechSamples += chunk.count
            }
            if buffer.count >= windowSamples {
                if Double(speechSamples) / Double(buffer.count) >= minimumSpeechFractionForEmbedding {
                    windows.append(buffer)
                }
                buffer.removeAll(keepingCapacity: true)
                speechSamples = 0
            }
            offset = end
        }
        return windows
    }

    /// Records `seconds` of audio for voice enrollment through the *same*
    /// capture path live captioning uses — same input, same 16 kHz format
    /// the embedder is calibrated for. (The first build used a separate
    /// recorder at the hardware's native rate, so enrolled profiles were
    /// computed on 48 kHz audio and could never match live 16 kHz
    /// embeddings.) Live captioning is paused for the duration and
    /// resumed afterwards if it was running.
    public func captureEnrollmentSamples(
        seconds: Double,
        onProgress: @MainActor (Double) -> Void = { _ in }
    ) async -> [Float] {
        unplugTicket = nil
        // Still starting counts as running: torn down for the recording,
        // a start that was under way was left paused for good.
        let wasRunning = phase.isListening || phase.isTransitioning
        if wasRunning {
            if let pending = pendingModelChange, pending.run == runID {
                restartAfterRecording = updatingProfiles(in: pending.settings(), since: pending.revision)
            }
            tearDownSession()
            phase = .paused
        }

        var collected: [Float] = []
        let target = Int(seconds * Self.sampleRate)
        // A Siri "start captions" meanwhile would take the microphone from
        // the recording; it waits for the recording to end instead.
        isRecordingVoice = true
        stopListeningForSounds()
        if let stream = await enrollmentCapture() {
            // A microphone that stops delivering would keep the recording
            // screen up for good, its cancel button disabled. Stopping
            // capture ends the stream, and a short recording is refused
            // like a quiet one.
            let deadline = Task { @MainActor [audio, enrollmentStallSeconds] in
                try? await Task.sleep(for: .seconds(seconds + enrollmentStallSeconds))
                guard !Task.isCancelled else { return }
                audio.stopCapture()
            }
            for await chunk in stream {
                collected.append(contentsOf: AudioFanOut.withoutGlitches(chunk))
                onProgress(min(Double(collected.count) / Double(target), 1))
                if collected.count >= target { break }
            }
            deadline.cancel()
            audio.stopCapture()
        }

        // Cancelling the sample must not cancel the next engine's preparation.
        // Keep the microphone reserved until the new task sees any intervening Stop.
        await Task { @MainActor in
            await self.finishEnrollment(wasRunning: wasRunning)
        }.value
        return collected
    }

    private func finishEnrollment(wasRunning: Bool) async {
        isRecordingVoice = false
        if let settings = restartAfterRecording {
            restartAfterRecording = nil
            retryAfterRecording = nil
            await restart(settings: settings)
        } else if let held = retryAfterRecording {
            retryAfterRecording = nil
            switch held.kind {
            case .retry: await retry(settings: held.settings)
            case .resume: await resume(settings: held.settings)
            case .start:
                if phase.failure != nil {
                    await retry(settings: held.settings)
                } else if let settings = held.settings ?? activeSettings, phase == .idle {
                    await start(settings: settings)
                }
            }
        } else if wasRunning {
            // Restore automatically only when no later request is waiting.
            // Stop clears earlier requests and leaves nothing paused to resume.
            await resume()
        } else if soundsOnlyChosen {
            await openSoundsOnly(answering: false)
        } else if case .failed(let failure) = phase, retryToken != nil || homeServerRecheck != nil || comesBackWithoutTimer(failure) {
            listenForSoundsMeanwhile(after: failure)
        }
        // A stop or a phrase ending during enrollment had to wait for
        // the recording. Captions or sound alerts may have resumed since.
        if releaseAfterRecording, !isSpeechBusy() { releaseSessionIfUnused() }
    }

    /// Starts capture for enrollment. Captions may never have run since the
    /// app opened (it's done from Settings), and then there is no audio
    /// session to capture from: set one up first, instead of recording
    /// nothing and blaming a quiet room.
    private func enrollmentCapture() async -> AsyncStream<[Float]>? {
        if let stream = try? audio.startCapture() { return stream }
        guard await audio.requestPermission() == .granted else { return nil }
        let preferredInput = activeSettings?.preferredInputUID ?? audio.selectedInputUID
        // Enrollment is setting up its own session. Input selection can
        // throw after activation, so request the hand-back before setup.
        releaseAfterRecording = true
        guard (try? await audio.prepareSession(preferredInputUID: preferredInput)) != nil else { return nil }
        return try? audio.startCapture()
    }

    /// Tags an inferred cluster with a real name after the fact, returning
    /// the voice print the caller should save for it.
    ///
    /// A name typed on a line whose voice already carries a different name
    /// is a spelling fix only when it looks like one. Otherwise the phone
    /// took this line for the wrong person: only this line moves, to the
    /// cluster already named so, or to a new one seeded from the line's
    /// own voice, and the other person's voice keeps their name.
    /// `onlyThisLine` moves the line even when the name looks like a
    /// spelling fix: the person said it was someone else (Noa and Noam).
    @discardableResult
    public func nameSpeaker(of segment: TranscriptSegment, name: String, onlyThisLine: Bool = false) -> [Float]? {
        guard case .voice(let print) = nameLine(segment, name: name, onlyThisLine: onlyThisLine) else { return nil }
        return print
    }

    /// `nameSpeaker`, telling a line moved to a person the phone already
    /// knows, with no voice print of its own to save, from one that couldn't
    /// be named at all.
    public func nameLine(_ segment: TranscriptSegment, name: String, onlyThisLine: Bool = false) -> NamedLine {
        guard let clusterID = segment.speakerClusterID else { return .notNamed }
        let cluster = clusterer.clusters.first(where: { $0.id == clusterID })
        if cluster != nil, onlyThisLine || !isRespelling(name, ofLine: segment) {
            return moveLine(segment, to: name)
        }
        clusterer.nameCluster(id: clusterID, name: name)
        speakerClusters = clusterer.clusters
        return clusterer.clusters.first(where: { $0.id == clusterID }).map { .voice($0.centroid) } ?? .notNamed
    }

    /// Gives back the line's own voice only, never the average of the person
    /// it was taken for. Saved under the new name, that average had the wrong
    /// person called by it from then on, after a restart too.
    private func moveLine(_ segment: TranscriptSegment, to name: String) -> NamedLine {
        let ownVoice = utteranceEmbeddings[segment.id]?.embedding
        let target: Int
        if let existing = clusterer.clusters.first(where: { $0.name == name }) {
            target = existing.id
        } else if let ownVoice {
            target = clusterer.enrollWithoutMerging(name: name, embedding: ownVoice)
        } else {
            return .notNamed
        }
        utteranceClusterAssignments[segment.id] = target
        correctedUtterances.insert(segment.id)
        if let index = segments.lastIndex(where: { $0.id == segment.id }) {
            segments[index].speakerClusterID = target
            onCaptionsChanged?()
        }
        speakerClusters = clusterer.clusters
        return ownVoice.map { .voice($0) } ?? .movedWithoutVoice
    }

    /// Whether `name`, typed on this line, fixes the spelling of the name
    /// its voice already has (or names a voice that has none), rather than
    /// calling someone else.
    public func isRespelling(_ name: String, ofLine segment: TranscriptSegment) -> Bool {
        guard let clusterID = segment.speakerClusterID else { return false }
        guard let cluster = clusterer.clusters.first(where: { $0.id == clusterID }) else { return true }
        guard let old = cluster.name, old != name else { return true }
        if clusterer.clusters.contains(where: { $0.name == name }) { return false }
        let distance = Self.editDistance(Array(old.lowercased()), Array(name.lowercased()))
        return distance <= max(1, min(old.count, name.count) / 4)
    }

    private static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for i in a.indices {
            var diagonal = row[0]
            row[0] = i + 1
            for j in b.indices {
                let above = row[j + 1]
                row[j + 1] = min(above + 1, row[j] + 1, diagonal + (a[i] == b[j] ? 0 : 1))
                diagonal = above
            }
        }
        return row[b.count]
    }

    public func displayName(for segment: TranscriptSegment) -> String {
        clusterer.displayName(forClusterID: segment.speakerClusterID)
    }

    /// `displayName(for:)` as the voices are named now, for a save made on
    /// another thread (see `EmbeddingClusterer.displayNames()`).
    public func speakerNames() -> @Sendable (TranscriptSegment) -> String {
        let names = clusterer.displayNames()
        return { names($0.speakerClusterID) }
    }

    /// A conversation ended: the next one's unnamed voices are numbered
    /// from 1 again (see `EmbeddingClusterer.startNewConversation`), and the
    /// record of which finished line belongs to whom is let go.
    public func startNewConversation() {
        if activeSettings?.engine == .homeServer { excludePendingFromHistory() }
        cancelPausedReply()
        keywordLine = nil
        cutBeforeKeywordLine = nil
        clusterer.startNewConversation()
        speakerClusters = clusterer.clusters
        recentSpeechCluster = nil
        forgetHeardVoices()
        utteranceClusterAssignments = [:]
        utteranceEmbeddings = [:]
        utteranceEmbeddingOrder = []
        correctedUtterances = []
        lineVoices = [:]
    }

    #if DEBUG
    /// Distinct synthetic voices that Settings can compare with the active model.
    public func speakerForScreenshots(_ name: String, index: Int) -> SpeakerProfile {
        var print = [Float](repeating: 0, count: embedder.embeddingLength ?? 3)
        print[index % print.count] = 1
        return SpeakerProfile(name: name, embedding: print)
    }

    /// A canned conversation for UI screenshot tests: one named speaker,
    /// one not yet named, a starred line, a number-emphasis line and a
    /// still-pending one — bypassing audio, the engine and the embedder
    /// entirely. Debug builds only; never reachable from a release build.
    /// Returns the segments, so a caller can star one by id.
    @discardableResult
    public func seedForScreenshots(storeTurns: [String] = []) -> [TranscriptSegment] {
        let namedID = clusterer.enroll(name: tr("דנה", "Dana"), embedding: [1, 0, 0])
        let strangerID = clusterer.assign(embedding: [0, 1, 0])
        speakerClusters = clusterer.clusters

        let now = Date().timeIntervalSince1970
        segments = [
            TranscriptSegment(
                id: UUID(), text: tr("בוקר טוב, איך ישנת הלילה?", "Good morning, how did you sleep?"),
                isCommitted: true, speakerClusterID: namedID,
                startTimestamp: now, lastUpdateTimestamp: now, confidence: 0.95
            ),
            TranscriptSegment(
                id: UUID(),
                text: tr(
                    "די טוב, תודה. יש לי תור לרופא ב־10:30, ואני צריכה לקחת שני כדורים לפני כן.",
                    "Pretty good, thanks. I have a doctor’s appointment at 10:30 and I need to take two pills before."
                ),
                isCommitted: true, speakerClusterID: strangerID,
                startTimestamp: now + 4, lastUpdateTimestamp: now + 4, confidence: 0.3
            ),
            TranscriptSegment(
                id: UUID(), text: tr("אני יכולה לקחת אותך, אין בעיה.", "I can take you, no problem."),
                isCommitted: true, speakerClusterID: namedID,
                startTimestamp: now + 9, lastUpdateTimestamp: now + 9, confidence: 0.9
            ),
            TranscriptSegment(
                id: UUID(), text: tr("עוד לא ברור לי אם", "I’m still not sure if"),
                isCommitted: false, speakerClusterID: strangerID,
                startTimestamp: now + 13, lastUpdateTimestamp: now + 13, confidence: nil
            ),
        ]
        if !storeTurns.isEmpty {
            segments.removeLast()
            for (index, text) in storeTurns.enumerated() {
                let time = now + 13 + Double(index * 4)
                let finished = index < storeTurns.count - 1
                segments.append(TranscriptSegment(
                    id: UUID(), text: text, isCommitted: finished,
                    speakerClusterID: index.isMultiple(of: 2) ? strangerID : namedID,
                    startTimestamp: time, lastUpdateTimestamp: time, confidence: finished ? 0.9 : nil
                ))
            }
        }
        committedLineCount = segments.count - 1
        activeEngineKind = .whisperKit
        listeningStartedAt = now
        phase = .listening
        keywordHits = [
            KeywordHit(
                segmentID: segments[1].id,
                match: KeywordMatch(alertID: UUID(), phrase: tr("תרופות", "medications"), matchedText: tr("שני כדורים", "two pills"), wordIndex: 0),
                timestamp: now + 4
            )
        ]
        // Mirrors what scanForKeywords does for a real match: the caption
        // row's highlight and bell icon key off this set, not off
        // keywordHits itself.
        keywordHitSegmentIDs = [segments[1].id]
        return segments
    }

    /// Shows the phone continuing captions when the cloud cannot caption the chosen language.
    public func seedCloudLanguageFallbackForScreenshots() {
        isCoveringForCloud = true
        coverReason = .cloudLanguageNotCovered
    }

    /// The seeded conversation with captions stopped, as on a phone that
    /// listened and was paused, for screens that only show then.
    public func pauseForScreenshots() {
        phase = .paused
    }

    public func failSecureLinkForScreenshots() {
        let detail = CloudSpeechError.secureLinkFailedDetail
        activeEngineKind = .cloud
        phase = .failed(PipelineFailure(kind: .engineUnavailable, detail: detail, engineUnavailability: EngineUnavailability(kind: .noInternet, detail: detail)))
    }

    public func failHomeBusyForScreenshots() {
        let detail = HomeServer.busyPrefix
        activeEngineKind = .homeServer
        phase = .failed(PipelineFailure(kind: .engineUnavailable, detail: detail, engineUnavailability: EngineUnavailability(kind: .homeServerUnreachable, detail: detail)))
    }

    public func failHomeComputerForScreenshots(busy: Bool) {
        let detail = busy ? HomeServer.busyPrefix + " " : HomeServer.answeredWronglyPrefix + "server said bad_request hello expected"
        activeEngineKind = .homeServer
        phase = .failed(PipelineFailure(kind: .engineUnavailable, detail: detail, engineUnavailability: EngineUnavailability(kind: .homeServerUnreachable, detail: detail)))
    }

    /// One more finished line on a seeded conversation, as if just said:
    /// for the UI test that reads back while lines keep coming.
    public func addLineForScreenshots(_ text: String, newSpeaker: Bool = false) {
        let now = Date().timeIntervalSince1970
        let speaker = newSpeaker ? clusterer.assign(embedding: [0, 0, 1]) : nil
        if newSpeaker { speakerClusters = clusterer.clusters }
        segments.append(TranscriptSegment(
            id: UUID(), text: text,
            isCommitted: true, speakerClusterID: speaker,
            startTimestamp: now, lastUpdateTimestamp: now, confidence: 0.9
        ))
        committedLineCount = segments.count
    }

    public func hearSoundForScreenshots(_ identifier: String) {
        guard let event = SoundEventCatalog.event(for: identifier) else { return }
        let alert = SoundAlert(event: event, confidence: 0.99, timestamp: now())
        soundAlerts.append(alert)
        bannerSoundAlert = alert
        bannerSoundAlertRaisedAt = now()
        screenSoundAlert = alert
        screenSoundAlertRaisedAt = now()
    }

    public func hearKeywordForScreenshots() {
        guard let seeded = keywordHits.first else { return }
        keywordHits.append(KeywordHit(segmentID: seeded.segmentID, match: seeded.match, timestamp: now()))
    }

    public func loseMicrophoneForScreenshots() {
        microphoneDrop.inputChanged(
            from: AudioInputDescriptor(uid: "walk-usb", portName: "USB mic", portType: .usb),
            to: AudioInputDescriptor(uid: "walk-built-in", portName: "iPhone", portType: .builtInMic),
            isListening: true
        )
    }
    #endif

    /// A saved speaker was renamed; lines already on screen follow.
    public func renameSpeakers(named oldName: String, to newName: String) {
        clusterer.renameClusters(named: oldName, to: newName)
        speakerClusters = clusterer.clusters
    }

    /// A saved speaker was deleted; lines stop showing the name.
    public func forgetSpeakerName(_ name: String) {
        clusterer.forgetName(name)
        speakerClusters = clusterer.clusters
    }

    // A choice made while listening also goes into `activeSettings`, as
    // keyword alerts and vocabulary do: every automatic retry starts from
    // that copy, and it used to put back what was chosen at Start - a
    // doorbell switched on mid-evening went quiet again while Settings
    // still showed it on.
    public func setSpeakerSimilarityThreshold(_ threshold: Float) {
        clusterer.similarityThreshold = threshold
        activeSettings?.speakerSimilarityThreshold = threshold
        coveredSettings?.speakerSimilarityThreshold = threshold
    }

    var speakerSimilarityThreshold: Float { clusterer.similarityThreshold }

    /// The phone's model chosen while captions come from the home computer
    /// or the cloud. A cover loads the phone's model from these settings:
    /// it asked for the one set when captions started, which the backup
    /// download may never have fetched, and a model still to download is
    /// never started behind her back, so captions stopped instead.
    public func setWhisperModelVariant(_ variant: String) {
        if variant != approvedCellularVariant { approvedCellularVariant = nil }
        activeSettings?.whisperModelVariant = variant
        coveredSettings?.whisperModelVariant = variant
    }

    /// Saved settings came back in place of the ones captions began with
    /// (`SettingsStore.saveTakingUp`): the voices they hold are listened
    /// for, and their sound alerts apply at once, also while captions are
    /// paused or only sounds are listened for, where no restart reaches.
    /// Captions start again only by the caller's restart, while they run.
    public func settingsTakenUp(_ settings: AppSettings, replacing before: AppSettings) {
        setSpeakerProfiles(settings.speakerProfiles)
        for profile in settings.speakerProfiles where !before.speakerProfiles.contains(where: { $0.id == profile.id }) {
            enroll(profile: profile)
        }
        if soundPolicy.preferences != settings.soundAlerts { setSoundAlertPreferences(settings.soundAlerts) }
    }

    public func setSoundAlertPreferences(_ preferences: SoundAlertPreferences) {
        soundPolicy.preferences = preferences
        activeSettings?.soundAlerts = preferences
        coveredSettings?.soundAlerts = preferences
        onSoundAlertsAvailabilityChange?()
        if !preferences.isEnabled {
            if soundsOnlyAskedDuringCall {
                soundsOnlyAskedDuringCall = false
                soundsOnlyRequestPending = false
            }
            soundsOnlyRetryTask?.cancel()
            soundsOnlyRetryTask = nil
            if soundsOnlyChosen {
                stopListeningForSounds()
                onPhaseChange?(phase)
            } else if isListeningForSoundsOnly, case .failed(let failure) = phase {
                stopListeningForSounds()
                onPhaseChange?(phase)
            }
        } else if soundsOnlyChosen, !isListeningForSoundsOnly, soundsOnlyRetryTask == nil, !soundsOnlyOpening.contains(runID) {
            let run = runID
            Task { [weak self] in
                guard let self, runID == run, soundsOnlyChosen else { return }
                await listenForSoundsOnly(retrying: true)
            }
        } else if case .failed(let failure) = phase, !isListeningForSoundsOnly, soundsOnlyRetryTask == nil,
                  retryToken != nil || homeServerRecheck != nil || cloudRecheck != nil || comesBackWithoutTimer(failure) {
            listenForSoundsMeanwhile(after: failure)
            if isListeningForSoundsOnly { onPhaseChange?(phase) }
        }
    }

    // MARK: - Tokens

    /// Starting an engine can wait for another load or a permission check.
    /// An edit made during that wait wins over its older settings snapshot.
    private func updatingProfiles(in settings: AppSettings, since revision: Int) -> AppSettings {
        guard revision != profileRevision else { return settings }
        var updated = settings
        updated.speakerProfiles = editedProfiles
        return updated
    }

    /// The selection belongs to the saved person, independent of a live
    /// cluster whose name can outlast a change of voice.
    public func setSpeakerProfiles(_ profiles: [SpeakerProfile]) {
        profileRevision &+= 1
        editedProfiles = profiles
        let changed = activeSettings?.speakerProfiles != profiles
        if changed, let bufferedThrough, let fanOut {
            let preparing = earlyCaptureRun == runID
            let boundary = preparing ? fanOut.engineSamples.value : bufferedThrough
            let old = SavedSpeaker.grouping(activeSettings?.speakerProfiles ?? []).filter(\.isHidden).flatMap(\.profileIDs)
            for id in old { hiddenUntil[id] = boundary }
            let removed = Set(hiddenUntil.keys).subtracting(profiles.map(\.id))
            if !removed.isEmpty && preparing {
                // Deleting a print makes the unopened audio impossible to classify.
                hiddenUntil.removeAll()
                replayFloor = sessionAudioStart + fanOut.discardBeforeListening()
            } else if let end = removed.compactMap({ hiddenUntil[$0] }).max() {
                // The running decoder already has this audio. Drop only its private prefix.
                discardedThrough = max(discardedThrough, end)
                replayFloor = max(replayFloor, sessionAudioStart + discardedThrough)
            }
        }
        if !hiddenUntil.isEmpty {
            let visible = Set(SavedSpeaker.grouping(profiles).filter { !$0.isHidden }.flatMap(\.profileIDs))
            hiddenUntil = hiddenUntil.filter { $0.value > 0 && visible.contains($0.key) }
        }
        activeSettings?.speakerProfiles = profiles
        coveredSettings?.speakerProfiles = profiles
        restartAfterRecording?.speakerProfiles = profiles
        retryAfterRecording?.settings?.speakerProfiles = profiles
        retryAfterTranscription?.settings?.speakerProfiles = profiles
        let previousGate = voiceGate
        let wasEnabled = previousGate.isEnabled
        configureVoiceGate(profiles)
        if wasEnabled && (changed || !voiceGate.isEnabled) {
            reconsiderReadbacks(using: previousGate)
            preserveReaderMatches(from: previousGate)
        }
        if voiceGate.isEnabled && (!wasEnabled || changed) {
            // A switch can be turned on in the middle of a sentence.
            // Keep its public prefix, but gate every word still to come.
            let boundary = liveSamples
            if !wasEnabled { nextVoiceStart = boundary }
            let changing = stabilizer.stillChangingIDs
            for line in segments where changing.contains(line.id) && !withheldLines.contains(line.id) {
                let start = shownThrough.removeValue(forKey: line.id) ?? boundary
                withheldLines.insert(line.id)
                voiceChecks.append(VoiceCheck(id: line.id, began: now(), start: start,
                                              splitStart: start, wasVisible: true))
            }
        }
        if !voiceChecks.isEmpty { releaseVoiceChecks(at: now()) }
        if wasEnabled && !previousGate.hiddenProfileIDs.isSubset(of: voiceGate.hiddenProfileIDs) {
            // A backup gives replayed words a new ID. Keep confirmed matches
            // private even when another reader still needs voice checks.
            excludedReaderAudio.formUnion(matchedReaderAudio)
            matchedReaderAudio.removeAll()
            pruneReaderAudio()
            excludeReaderFromReplay()
        }
        if !voiceGate.isEnabled && wasEnabled {
            replayVoices.removeAll()
            resetVoiceChecks()
        }
    }

    // Ranges are on the microphone clock. A guest can speak before,
    // between or after confirmed readers while the connection is down.
    private func pruneReaderAudio() {
        let oldest = max(0, recentAudio.totalAppended - Int(Self.replayMaxSeconds * Self.sampleRate))
        // Live audio advances the rolling window while the backup can
        // still return its first replayed words under a new ID.
        var expired = IndexSet(integersIn: 0..<oldest)
        expired.remove(integersIn: replayWindow)
        matchedReaderAudio.subtract(expired)
        excludedReaderAudio.subtract(expired)
    }

    private func rememberReaderAudio(_ span: AudioSpan) {
        let through = min(span.end, recentAudio.totalAppended - sessionAudioStart)
        guard span.start < through else { return }
        let start = max(replayFloor, sessionAudioStart + span.start)
        let end = sessionAudioStart + through
        if start < end { matchedReaderAudio.insert(integersIn: start..<end) }
        pruneReaderAudio()
    }

    // A recognizer may move a preview to a different speaker before the
    // deadline, or extend an already private preview with more reader audio.
    private func rememberReaderIfConfirmed(
        _ span: AudioSpan, id: UUID, after prefix: Int? = nil, using priorGate: HiddenVoiceGate? = nil
    ) {
        var gate = priorGate ?? voiceGate
        var latest = span.start
        for sample in voiceSamples where span.holds(sample.speech) {
            gate.observe(sample.embedding, for: id, unnamedScore: sample.unnamedScore, at: sample.speech.start)
            latest = max(latest, sample.speech.end)
        }
        guard latest > (prefix ?? span.start), gate.decision(for: id, ended: false, waited: 0) == .hide else { return }
        rememberReaderAudio(AudioSpan(start: span.start, end: min(span.end, latest)))
    }

    private func configureVoiceGate(_ profiles: [SpeakerProfile]) {
        voiceGate.configure(profiles, embeddingLength: embedder.embeddingLength,
                            minimumSimilarity: embedder.recommendedSimilarityThreshold, hiddenUntil: hiddenUntil)
    }

    /// A switch can erase a confirmed match before the recognizer sends
    /// its final. Keep that decision for this ID only, through the final.
    private func preserveReaderMatches(from previous: HiddenVoiceGate) {
        var previous = previous
        for index in voiceChecks.indices where !voiceChecks[index].matchedBeforeEdit {
            let check = voiceChecks[index]
            let span = AudioSpan(start: check.start, end: check.end ?? liveSamples)
            for sample in voiceSamples where span.holds(sample.speech) {
                previous.observe(sample.embedding, for: check.id, unnamedScore: sample.unnamedScore, at: sample.speech.start)
                voiceGate.observe(sample.embedding, for: check.id, unnamedScore: sample.unnamedScore, at: sample.speech.start)
            }
            let ended = stabilizer.segment(id: check.id)?.isSettled == true
            if (check.matchedPrefix != nil || previous.decision(for: check.id, ended: ended, waited: 0) == .hide) &&
                voiceGate.decision(for: check.id, ended: ended, waited: 0) != .hide {
                voiceChecks[index].matchedBeforeEdit = true
            }
            previous.forget(check.id)
            voiceGate.forget(check.id)
        }
    }

    private var liveSamples: Int { fanOut?.engineSamples.value ?? voiceCheckedThrough }

    private func reconsiderReadbacks(using priorGate: HiddenVoiceGate? = nil) {
        guard !possibleReadbacks.isEmpty else { return }
        // The extension's voice window can arrive after its words.
        for check in possibleReadbacks.values {
            if let prefix = check.matchedPrefix, let span = lineSpans[check.id],
               span.start == prefix.start, span.end > prefix.end {
                rememberReaderIfConfirmed(span, id: check.id, after: prefix.end, using: priorGate)
            }
        }
        voiceChecks.append(contentsOf: possibleReadbacks.values)
        voiceChecks.sort { $0.began < $1.began }
        possibleReadbacks.removeAll()
    }

    private func resetVoiceChecks(at boundary: Int = 0) {
        voiceGeneration &+= 1
        voiceChecks.removeAll()
        shownThrough.removeAll()
        possibleReadbacks.removeAll()
        voiceSamples.removeAll()
        voiceGate.reset()
        voiceBoundary = boundary
        voiceCheckedThrough = boundary
        matchingSpeech = nil
        bufferedSpeech = nil
        nextVoiceStart = boundary
    }

    /// Engines with sample positions can finish a line well after its
    /// speaker stopped. For the others, fence off the previous utterance
    /// and take only recent audio, never a cached speaker assignment.
    private func checkVoice(of segment: TranscriptSegment, isNew: Bool, span: AudioSpan?, afterPrefix: Int? = nil, cutOff: Bool = false) {
        if let parked = possibleReadbacks.removeValue(forKey: segment.id) {
            voiceChecks.append(parked)
        } else if let boundary = shownThrough[segment.id], !withheldLines.contains(segment.id) {
            // A guest's words can be on screen before the recognizer
            // notices a change of speaker within the same sentence.
            if segments.last(where: { $0.id == segment.id })?.text != segment.text {
                shownThrough[segment.id] = nil
                withheldLines.insert(segment.id)
                voiceChecks.append(VoiceCheck(id: segment.id, began: now(), start: boundary,
                                              splitStart: boundary, wasVisible: true))
                staleCommitNap?.cancel()
            } else if segment.isSettled {
                shownThrough[segment.id] = nil
            }
        } else if isNew && !withheldLines.contains(segment.id) {
            if let previous = voiceChecks.indices.last, voiceChecks[previous].end == nil {
                let boundary = span?.start ?? liveSamples
                voiceChecks[previous].end = boundary
                nextVoiceStart = max(nextVoiceStart, boundary)
            }
            let latestSpeech = bufferedSpeech?.end ?? matchingSpeech?.end ?? voiceSamples.last?.speech.end ?? liveSamples
            let start = max(nextVoiceStart, latestSpeech - Int(HiddenVoice.longestWait * Self.sampleRate))
            withheldLines.insert(segment.id)
            voiceChecks.append(VoiceCheck(id: segment.id, began: now(), start: start))
            staleCommitNap?.cancel()
        }
        guard let index = voiceChecks.lastIndex(where: { $0.id == segment.id }) else {
            if segment.isSettled { nextVoiceStart = max(nextVoiceStart, span?.end ?? liveSamples) }
            return
        }
        if cutOff { voiceChecks[index].cutOff = true }
        var check = voiceChecks[index]
        // The final can correct these words long after a different
        // person has started talking. Keep the parked audio interval.
        guard check.readback == nil else { return }
        if let span, let priorEnd = check.end, !check.matchedBeforeEdit {
            let previous = AudioSpan(start: check.start, end: priorEnd)
            if check.matchedPrefix == nil && span != previous {
                rememberReaderIfConfirmed(previous, id: check.id)
            } else if let prefix = check.matchedPrefix, !segment.isSettled,
                      span.start == prefix.start, span.end > prefix.end {
                rememberReaderIfConfirmed(span, id: check.id, after: prefix.end)
            }
        }
        if let span, check.matchedPrefix == nil || segment.isSettled {
            // A backup can merge the previous speaker's last words into
            // this line. Keep their audio out of later passes too.
            if let afterPrefix, span.start < afterPrefix, afterPrefix < span.end {
                check.splitStart = max(check.splitStart ?? span.start, afterPrefix)
            }
            check.start = max(voiceBoundary, check.splitStart ?? span.start, span.start)
            check.end = span.end
        } else if segment.isSettled && check.matchedPrefix == nil {
            check.end = max(check.end ?? 0, liveSamples)
        }
        voiceChecks[index] = check
        if segment.isSettled {
            nextVoiceStart = max(nextVoiceStart, check.end ?? liveSamples)
        }
    }

    /// A split can happen after several embeddings came in. Move the
    /// actual windows with the second person's words, rather than taking
    /// the same evidence for both halves of the sentence.
    private func splitVoiceCheck(line: UUID, rest: TranscriptSegment, count: Int) {
        let index = voiceChecks.lastIndex { $0.id == line }
        let start = index.map { voiceChecks[$0].start } ?? nextVoiceStart
        let tail = voiceSamples.filter { $0.speech.start >= start }.suffix(max(1, count))
        let cut = tail.first?.speech.start ?? liveSamples
        if let index {
            voiceChecks[index].end = cut
        }
        nextVoiceStart = cut
        checkVoice(of: rest, isNew: true, span: nil)
        voiceChecks[voiceChecks.count - 1].splitStart = cut
        voiceChecks[voiceChecks.count - 1].start = cut
    }

    /// Drain in speaking order. A finished text can precede the voice
    /// model by several seconds. Neither a callback nor a keyword alert
    /// may get that text before the decision.
    private func releaseVoiceChecks(at time: TimeInterval, ending: Bool = false, unfinished: Set<UUID> = []) {
        while let check = voiceChecks.first, var line = stabilizer.segment(id: check.id) {
            let waited = time - check.began
            let expired = waited >= HiddenVoice.longestWait || waited < 0
            let end = check.end ?? liveSamples
            let span = AudioSpan(start: check.start, end: end)
            let complete = end > check.start && voiceCheckedThrough >= end
            let protected = voiceGate.checks(span.start)
            if protected && !ending && !expired && (!line.isSettled || !complete) { break }
            // A slow first model load can still return the deciding voice.
            // Give work on this line one more interval, never another
            // line's speech. If it stalls, don't flash unverified words.
            let queued = end > max(check.start, voiceCheckedThrough) && (fanOut?.delivered ?? 0) > voiceChunksRead
            let inFlight = queued || matchingSpeech.map { span.holds($0) } == true
            let matching = inFlight || bufferedSpeech.map { span.holds($0) } == true
            let stalled = matching && waited >= HiddenVoice.longestWait * 2
            if protected && matching && !ending && !stalled { break }
            for sample in voiceSamples where span.holds(sample.speech) {
                voiceGate.observe(sample.embedding, for: check.id, unnamedScore: sample.unnamedScore, at: sample.speech.start)
            }
            // A guest can overlap the preview. Only new final bounds
            // can assign that voice to this line.
            let answer: HiddenVoice.Line = check.matchedBeforeEdit || check.matchedPrefix == span ? .hide : !protected ? .show : voiceGate.decision(
                for: check.id, ended: ending || line.isCommitted || waited < 0, waited: waited
            )
            if answer == .hide {
                rememberReaderAudio(check.matchedBeforeEdit ? (check.matchedPrefix ?? span) : span)
            }
            let readerEvidence = answer == .unsure &&
                (voiceGate.hasReaderEvidence(check.id) || check.readback?.readerEvidence == true)
            // A guessed end can precede the next voice window. Keep a
            // timed reader prefix private until the actual final arrives.
            let possibleReader = voiceGate.mayMatchReader(check.id)
            let readerPrefix = (line.isProvisionalCommit || (ending && unfinished.contains(check.id))) &&
                check.end != nil && possibleReader
            voiceGate.forget(check.id)
            // An incomplete readback can't yet match the earlier caption.
            // The stale commit timer also finishes an abandoned partial.
            if answer == .unsure && !line.isCommitted && !ending && !stalled { break }
            voiceChecks.removeFirst()
            nextVoiceStart = max(nextVoiceStart, end)
            // A guessed final may still grow into the full readback or
            // change to an original reply. Let later lines pass it.
            let reference = check.readback?.shown ?? segments
            let comparedAt = check.readback?.at ?? time
            let exactRepeat = answer == .unsure && HiddenVoice.isReadback(
                line, shown: reference, now: comparedAt, hasReaderEvidence: readerEvidence
            )
            let cutOff = check.cutOff || (ending && (!line.isSettled || unfinished.contains(check.id)))
            let possibleRepeat = answer == .unsure && (line.isProvisionalCommit || cutOff) &&
                (exactRepeat || HiddenVoice.isPossiblePrefix(
                    line, shown: reference, now: comparedAt, hasReaderEvidence: readerEvidence
                ))
            if possibleRepeat && !cutOff && !ending && !stalled {
                var parked = check
                // The original caption and its reader's voice window
                // can both age out before the recognizer finishes.
                parked.end = end
                parked.readback = (comparedAt, Array(reference.suffix(4)), readerEvidence)
                possibleReadbacks[check.id] = parked
                continue
            }
            // A slow preview can reach the deadline with just an open
            // audio buffer. Keep its words private, but let a timed final
            // place a guest's reply on different audio under the same ID.
            let bufferedReader = stalled && !inFlight && (possibleReader || readerEvidence)
            let holdPreview = check.end != nil && !line.isSettled && (answer == .hide || bufferedReader)
            if (readerPrefix || holdPreview) && !ending && (!stalled || !inFlight) {
                var parked = check
                if holdPreview && parked.matchedPrefix == nil { parked.matchedPrefix = span }
                possibleReadbacks[check.id] = parked
                continue
            }
            // A short reply can stall in the buffer without a single voice
            // sample. Keep it at the deadline if nothing points to a reader.
            let undecided = answer == .unsure && (inFlight || ending || readerEvidence)
            let interrupted = (stalled || (ending && matching)) && (undecided || possibleReader)
            let repeated = readerPrefix || exactRepeat || (cutOff && possibleRepeat) ||
                (check.matchedPrefix != nil && answer == .unsure)
            let previous = check.wasVisible ? segments.last { $0.id == check.id } : nil
            let discarded = discardedThrough > 0 && span.start < discardedThrough
            guard !discarded, !interrupted, !repeated, answer == .show || answer == .unsure else {
                if var prefix = previous, !prefix.isSettled {
                    prefix.isCommitted = true
                    prefix.isProvisionalCommit = false
                    withheldLines.remove(check.id)
                    noteFinished(prefix, previously: previous)
                    prefix.text = handFixes[prefix.id]?.reading ?? prefix.text
                    upsert(prefix)
                    withheldLines.insert(check.id)
                }
                continue
            }
            withheldLines.remove(check.id)
            if !line.isSettled { shownThrough[check.id] = end }
            line.speakerClusterID = utteranceClusterAssignments[check.id] ?? line.speakerClusterID
            noteFinished(line, previously: previous)
            upsert(line, isNew: !check.wasVisible)
            scanForKeywords(in: withHandFixes(line))
        }
    }

    /// Commits segments the engine never marked final once they've been
    /// quiet long enough. Called on a timer while listening; exposed so
    /// tests can drive it with a controlled clock.
    public func commitStaleSegments(now override: TimeInterval? = nil) {
        // Give a slow pass one extra interval without moving a hidden voice's deadline.
        let awaitingDecode = stabilizer.hasOpenLine && voiceChecks.isEmpty && phase.isListening &&
            currentEngine.map { $0.hasUndecodedSpeech || $0.finalsYielded > finalsHandled } == true
        let committed = stabilizer.commitStale(now: override ?? now(), awaitingDecode: awaitingDecode)
        for segment in committed {
            let previously = segments.last { $0.id == segment.id }
            upsert(segment)
            noteFinished(segment, previously: previously)
        }
        if !committed.isEmpty {
            stats.hasOpenLine = stabilizer.hasOpenLine
        }
        if !voiceChecks.isEmpty { releaseVoiceChecks(at: override ?? now()) }
    }

    private static func comparableWords(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: .punctuationCharacters) }
    }

    /// `text` without the words that are the cleared ones said again, or
    /// nil when nothing else is left.
    ///
    /// The finished line is often written a little differently from the
    /// live one that was cleared (a stronger final pass changes a word's
    /// gender or prefix), and cutting only the exactly shared first words
    /// brought the rest of the cleared sentence back. The start of `text`
    /// is lined up with `cleared` word by word instead, and the cut goes
    /// where they match best, as long as no more than a third of the
    /// cleared words differ. Rewritten further than that, the line comes
    /// back whole: a repeat is better than a loss. With `dropsUnmatched`
    /// (the rest of a line split between two speakers, whose first words are
    /// already on the first person's line) a rewrite drops as many words
    /// from the start as were said instead, so nothing shows twice. The cut
    /// may move up to two words either way where the words line up better
    /// (an old word the engine dropped). Also returns how many of
    /// the cleared words `text` accounted for.
    private static func words(of text: String, after cleared: [String], dropsUnmatched: Bool = false, speakerBoundary: Bool = false) -> (rest: String?, clearedWordsUsed: Int) {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return (nil, 0) }
        let comparable = words.map { $0.trimmingCharacters(in: .punctuationCharacters) }
        // edits[i][k]: the words to change, add or drop to turn the first
        // i cleared words into the first k words of `text`.
        var edits = [Array(0...comparable.count)]
        for (i, word) in cleared.enumerated() {
            var row = [i + 1]
            for k in 1...comparable.count {
                row.append(min(edits[i][k] + 1, row[k - 1] + 1, edits[i][k - 1] + (comparable[k - 1] == word ? 0 : 1)))
            }
            edits.append(row)
        }
        var best: (edits: Int, cut: Int, clearedWords: Int)?
        func consider(clearedWords: Int, cut: Int) {
            let cost = edits[clearedWords][cut]
            guard cost <= clearedWords / 3 else { return }
            if let current = best {
                // At a voice change, a substitution beats an equally good
                // deletion that would hand the replacement to the reply.
                let replaces = speakerBoundary && cut == cleared.count
                if current.edits < cost || (current.edits == cost && !replaces && current.cut <= cut) { return }
            }
            best = (cost, cut, clearedWords)
        }
        // Words after the cut are new only once all of the cleared ones
        // are accounted for; a `text` that is all old may still stop short.
        for cut in 0..<comparable.count {
            consider(clearedWords: cleared.count, cut: cut)
        }
        for clearedWords in 0...cleared.count {
            consider(clearedWords: clearedWords, cut: comparable.count)
        }
        guard let best else {
            if dropsUnmatched {
                let spokenJoined = cleared.joined().lowercased()
                var joined = ""
                for (index, word) in comparable.enumerated() {
                    joined += word.lowercased()
                    if joined == spokenJoined {
                        return (index + 1 < words.count ? words[(index + 1)...].joined(separator: " ") : nil, cleared.count)
                    }
                    if joined.count > spokenJoined.count { break }
                }
                let upper = min(comparable.count, cleared.count + 2)
                let lower = min(max(0, cleared.count - 2), upper)
                var cut = min(cleared.count, upper)
                var cost = edits[cleared.count][cut]
                for candidate in lower...upper {
                    let candidateCost = edits[cleared.count][candidate]
                    let leavesWords = candidate < comparable.count
                    let cutLeavesWords = cut < comparable.count
                    let better = candidateCost < cost
                        || (candidateCost == cost && leavesWords && !cutLeavesWords)
                        || (candidateCost == cost && leavesWords == cutLeavesWords
                            && abs(candidate - cleared.count) < abs(cut - cleared.count))
                    if better {
                        cost = candidateCost
                        cut = candidate
                    }
                }
                return (cut < words.count ? words[cut...].joined(separator: " ") : nil, cleared.count)
            }
            // A recognizer can join cleared words. Cut inside a word only for
            // scripts that run words together, never "no" from "north".
            var prefix = cleared.joined()
            for (index, word) in words.enumerated() {
                guard let last = prefix.unicodeScalars.last else { break }
                let part = comparable[index]
                if prefix.hasPrefix(part) {
                    prefix.removeFirst(part.count)
                    if !prefix.isEmpty { continue }
                    guard index + 1 < cleared.count else { break }
                    return (index + 1 < words.count ? words[(index + 1)...].joined(separator: " ") : nil, cleared.count)
                }
                guard word.hasPrefix(prefix) else { break }
                let unspaced = last.properties.isIdeographic || (0x3040...0x30FF).contains(last.value)
                    || (0x0E00...0x0EFF).contains(last.value) || (0x1000...0x109F).contains(last.value)
                    || (0x1780...0x17FF).contains(last.value)
                guard unspaced else { break }
                let rest = [word.dropFirst(prefix.count)] + Array(words.dropFirst(index + 1))
                return (rest.joined(separator: " "), cleared.count)
            }
            return (words.joined(separator: " "), cleared.count)
        }
        guard best.cut < words.count else { return (nil, best.clearedWords) }
        return (words[best.cut...].joined(separator: " "), best.clearedWords)
    }

    /// Commits the line already shown for `id`, if any, as it stands.
    private func commitWithoutNewWords(_ id: UUID) {
        guard let segment = stabilizer.commit(id: id) else { return }
        if let parked = possibleReadbacks.removeValue(forKey: id) { voiceChecks.append(parked) }
        let previously = segments.last { $0.id == segment.id }
        upsert(segment)
        noteFinished(segment, previously: previously)
        stats.hasOpenLine = stabilizer.hasOpenLine
    }

    // Align the entire draft, including the replies. A cut is a position in
    // the final, never a reason to keep words from an earlier pass.
    private static func finalCuts(_ cuts: [Int], draft: [String], final: [String], raw: [Substring]) -> [Int] {
        let m = draft.count, n = final.count
        guard m <= 1_000_000 / max(1, n) else { return cuts.map { min($0, n) } }
        var cost = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        for j in 0...n { cost[m][j] = n - j }
        for i in (0..<m).reversed() {
            cost[i][n] = m - i
            for j in (0..<n).reversed() {
                cost[i][j] = draft[i] == final[j] ? cost[i + 1][j + 1]
                    : 1 + min(cost[i + 1][j + 1], cost[i + 1][j], cost[i][j + 1])
            }
        }
        var i = 0, j = 0
        return cuts.map { cut in
            let lineStart = j
            while i < cut && j < n {
                // After a shortened, heavily rewritten head, keep the last
                // word for the reply if both placements cost the same.
                if i + 1 == cut, j + 1 == n, j < i, j > 0, cost[0][0] - cost[i][j] > 1,
                   cost[i][j] == 1 + cost[i + 1][j] {
                    i += 1
                } else if draft[i] == final[j] || cost[i][j] == 1 + cost[i + 1][j + 1] {
                    i += 1
                    j += 1
                } else if cost[i][j] == 1 + cost[i + 1][j] {
                    i += 1
                } else {
                    j += 1
                }
            }
            // Keep the aligned division unless the insertion completes
            // a phrase on the left. A period may end a title or list marker.
            guard j > 0, j < n, i == cut, draft[i] != final[j],
                  cost[i][j] == 1 + cost[i][j + 1], cost[i][j] != 1 + cost[i + 1][j + 1] else { return j }
            let left = final[j - 1], added = final[j]
            let period = raw[j - 1].last == "."
            let title = period && ["mr", "mrs", "ms", "dr", "prof"].contains(left)
            let marker = j == lineStart + 1 && period && !left.isEmpty && left.allSatisfy(\.isNumber) && !["yes", "no", "כן", "לא"].contains(added)
            let number = left.contains(where: { $0.isNumber }) || NumberWordProfile.isCountingWordInAnyLanguage(left)
            let unit = number && NumberWordProfile.isUnitInAnyLanguage(added)
            let courtesy = ["yes", "no", "כן", "לא"].contains(left) && ["please", "thanks", "בבקשה", "תודה"].contains(added)
            let ended = raw[j - 1].last.map { ".!?؟。！？".contains($0) } ?? false
            if title || marker || (!ended && (unit || courtesy)) { j += 1 }
            return j
        }
    }

    private func correctedSplitReply(id: UUID, text: String, route: SplitRoute) -> String? {
        let raw = text.split(whereSeparator: \.isWhitespace)
        let ids = [id] + route.parts
        guard !raw.isEmpty, ids.allSatisfy({ !withheldLines.contains($0) && stabilizer.segment(id: $0) != nil }) else { return nil }
        let cuts = Self.finalCuts(route.cuts, draft: (route.spoken + route.reply).map { $0.lowercased() },
                                  final: Self.comparableWords(text.lowercased()), raw: raw)
        var start = 0
        for (line, end) in zip(ids, cuts + [raw.count]) {
            defer { start = end }
            guard let head = stabilizer.segment(id: line), handFixes[line] == nil,
                  let index = segments.lastIndex(where: { $0.id == line }), segments[index].text == head.text else { continue }
            if start == end {
                stabilizer.commit(id: line)
                segments.remove(at: index)
                if let previous = splitSuccessors.first(where: { $0.value == line })?.key {
                    splitSuccessors[previous] = splitSuccessors.removeValue(forKey: line)
                    if keywordLine == line { keywordLine = previous }
                    if cutBeforeKeywordLine == line { cutBeforeKeywordLine = previous }
                }
                keywordHitSegmentIDs.remove(line)
                incomingText[line] = nil
                stats.hasOpenLine = stabilizer.hasOpenLine
                onCaptionsChanged?()
                continue
            }
            let part = raw[start..<end].joined(separator: " ")
            if line == route.target { return part }
            let fixed = WordFixes.apply(activeSettings?.wordFixes ?? [], to: part)
            if head.text != fixed,
               let updated = stabilizer.reviseSplitHead(id: line, text: fixed) {
                upsert(updated)
                committedLineCount += 1
                if !voiceGate.isEnabled { scanForKeywords(in: updated) }
            }
        }
        return ""
    }

    func handle(token incoming: TranscriptToken, historyToken: TranscriptToken? = nil) {
        defer {
            if !voiceChecks.isEmpty { releaseVoiceChecks(at: now()) }
            finishCrossedOverlap()
        }
        stats.tokensReceived += 1
        if discardedThrough > 0, (incoming.speechStartSample ?? 0) < replayedSamples + discardedThrough { return }
        if incoming.isFinal, let owed = replayOwedUntil, let end = incoming.speechEndSample, end >= owed - Int(Self.sampleRate) / 2 {
            replayOwedUntil = nil
        }
        // The backup can have read the audio before hiding was turned
        // off. Only a result wholly inside an excluded interval is private.
        if replayedSamples > 0, !excludedReaderAudio.isEmpty,
           let start = incoming.speechStartSample, let end = incoming.speechEndSample,
           start >= 0, start < end, end <= replayedSamples,
           excludedReaderAudio.contains(integersIn: (replayOrigin + start)..<(replayOrigin + end)) {
            return
        }
        // ivrit.ai's model starts some lines with an invisible direction
        // mark; kept, it would travel into saved conversations and search.
        var cleaned = HebrewText.removingDirectionMarks(incoming.text)
        guard let trimmed = trimmingReplayedWords(incoming, cleaned: cleaned) else { return }
        let afterPrefix = trimmed != cleaned ? replayPrefixEnd : nil
        excludePrivateSpeech(historyToken ?? incoming, afterPrefix: afterPrefix)
        cleaned = trimmed
        if replayDedupe.isEmpty {
            if utteranceFirstHeard.count > 64 { utteranceFirstHeard = [:] }
            let heardAt = utteranceFirstHeard[incoming.utteranceID] ?? recentAudio.totalAppended
            // A line cut off by a lost connection was never finished: the replay hears it again.
            let finished = incoming.isFinal && !incoming.isCutOff
            utteranceFirstHeard[incoming.utteranceID] = finished ? nil : heardAt
            if finished, !cleaned.isEmpty {
                let received = recentAudio.totalAppended
                var speechEnd: Int?
                if voiceGate.isEnabled, activeSettings?.engine == .homeServer,
                   let end = incoming.speechEndSample, end > replayedSamples,
                   end - replayedSamples <= received - sessionAudioStart {
                    speechEnd = sessionAudioStart + (end - replayedSamples)
                }
                // The next person may finish speaking while the first
                // result is in transit. Keep that speech for the backup.
                let endedAt = speechEnd ?? received
                lastFinalHeard = (incoming.utteranceID, min(heardAt, endedAt), cleaned, endedAt, speechEnd)
            }
            if incoming.isCutOff, !cleaned.isEmpty {
                cutOffHeard = (incoming.utteranceID, heardAt, cleaned)
            } else if finished {
                cutOffHeard = nil
            }
        }
        incomingText[incoming.utteranceID] = incoming.isFinal ? nil : cleaned
        let cutOff = incoming.isCutOff
        var incoming = incoming
        hearAwaitedVoices(with: incoming)
        if incoming.isFinal {
            let line = splitRoutes[incoming.utteranceID]?.target ?? incoming.utteranceID
            // Keep a preview that already includes the reply. Otherwise the
            // final is the first chance to put words past the voice change.
            if let voice = lineVoices[line], voice.confirmed != nil ||
                (voice.knownReplyPending && !correctedUtterances.contains(line) &&
                 Self.wordCount(of: stabilizer.segment(id: line)?.text ?? "") <= (voice.suspectStart ?? 0)) {
                stabilizer.prepareFinalSplit(id: line)
                handle(token: TranscriptToken(
                    utteranceID: incoming.utteranceID, text: cleaned, isFinal: false, timestamp: incoming.timestamp,
                    speakerClusterID: incoming.speakerClusterID, confidence: incoming.confidence,
                    startsNewSpeakerTurn: false, uncertainWords: incoming.uncertainWords,
                    voicedChunks: incoming.voicedChunks, speechStartSample: incoming.speechStartSample,
                    speechEndSample: incoming.speechEndSample, reusesPreview: incoming.reusesPreview
                ), historyToken: historyToken)
            }
            splitOnEndOfLine(engineID: incoming.utteranceID)
        }
        if let route = splitRoutes[incoming.utteranceID] {
            if incoming.isFinal {
                splitRoutes[incoming.utteranceID] = nil
                splitRouteOwner[route.target] = nil
                // A cut-off sentence is replayed, and every line it was split into goes with it.
                if !incoming.isCutOff { route.parts.forEach { utteranceFirstHeard[$0] = nil } }
            }
            let reply = incoming.isFinal ? correctedSplitReply(id: incoming.utteranceID, text: cleaned, route: route) : nil
            if reply == "" { return }
            guard let rest = reply ?? Self.words(of: cleaned, after: route.spoken, dropsUnmatched: true).rest else {
                if incoming.isFinal { commitWithoutNewWords(route.target) }
                return
            }
            incoming = TranscriptToken(
                utteranceID: route.target, text: rest, isFinal: incoming.isFinal, timestamp: incoming.timestamp,
                speakerClusterID: incoming.speakerClusterID, confidence: incoming.confidence,
                startsNewSpeakerTurn: false, uncertainWords: incoming.uncertainWords,
                voicedChunks: incoming.voicedChunks, speechStartSample: incoming.speechStartSample,
                speechEndSample: incoming.speechEndSample, reusesPreview: incoming.reusesPreview
            )
            cleaned = rest
            incomingText[route.target] = incoming.isFinal ? nil : rest
        }
        // A sentence cleared from the screen mid-way keeps arriving with all
        // of its words so far. Dropping it whole lost everything said after
        // the tap, on screen and in History; only the words that are the
        // cleared ones again stay gone (see `words(of:after:)`).
        if let carry = clearedTurnCarry, incoming.isFinal, incoming.startsNewSpeakerTurn,
           incoming.timestamp == carry.timestamp, clearedUtterances[incoming.utteranceID] == nil {
            clearedUtterances[incoming.utteranceID] = carry.words
        }
        clearedTurnCarry = nil
        if let cleared = clearedUtterances[incoming.utteranceID] {
            let (rest, clearedWordsUsed) = Self.words(of: cleaned, after: cleared)
            if incoming.isFinal {
                // A first line of only cleared words keeps what it showed
                // after the tap, so the next speaker's line leaves it out too.
                var carried = Array(cleared[clearedWordsUsed...])
                if rest == nil, let shown = stabilizer.segment(id: incoming.utteranceID) {
                    carried += Self.comparableWords(shown.text)
                }
                if !carried.isEmpty { clearedTurnCarry = (incoming.timestamp, carried) }
            }
            guard let rest else {
                // Only cleared words: a final still finishes what was shown
                // after the tap, instead of leaving it "still settling".
                stats.lastTokenAt = now()
                if incoming.isFinal { commitWithoutNewWords(incoming.utteranceID) }
                return
            }
            cleaned = rest
        }
        let fixes = activeSettings?.wordFixes ?? []
        let heardText = cleaned
        cleaned = WordFixes.apply(fixes, to: cleaned)
        let token = cleaned == incoming.text ? incoming : TranscriptToken(
            utteranceID: incoming.utteranceID,
            text: cleaned,
            isFinal: incoming.isFinal,
            timestamp: incoming.timestamp,
            speakerClusterID: incoming.speakerClusterID,
            confidence: incoming.confidence,
            startsNewSpeakerTurn: incoming.startsNewSpeakerTurn,
            uncertainWords: WordFixes.applyToUncertain(fixes, text: heardText, incoming.uncertainWords.map(HebrewText.removingDirectionMarks)),
            voicedChunks: incoming.voicedChunks, speechStartSample: incoming.speechStartSample,
            speechEndSample: incoming.speechEndSample, reusesPreview: incoming.reusesPreview
        )
        stats.lastTokenAt = now()
        // A brand-new utterance with nothing to show yet isn't worth an
        // (empty) row on screen; wait for text before creating it.
        let isKnown = stabilizer.segment(id: token.utteranceID) != nil
        if !isKnown && CaptionStabilizer.isBlank(token.text) {
            return
        }
        // "toda. toda. toda." ("thanks") invented window after window on a
        // quiet room: see `SilencePhraseGuard`. Suppressing this token
        // still must not swallow a true final: the words already shown
        // are good, so commit them now instead of leaving the line
        // "still settling" until the stale-commit safety net catches up.
        var heardToken = token
        heardToken.text = heardText
        guard silencePhraseGuard.admits(heardToken, at: now(), hasPreview: isKnown) else {
            if token.isFinal { commitWithoutNewWords(token.utteranceID) }
            return
        }
        if endsReplayOverlapAtLiveSpeech(token) {
            replayedLines = []
            replayDedupe = []
        }
        dropLinesTheReplayRewrites()
        let span = noteSpan(of: token)
        var enriched = token
        if enriched.speakerClusterID == nil {
            if let assigned = utteranceClusterAssignments[token.utteranceID] {
                enriched.speakerClusterID = assigned
            } else if !token.startsNewSpeakerTurn {
                let voice: (cluster: Int, print: VoicePrint?)? = if let span {
                    stabilizer.segment(id: token.utteranceID)?.speakerClusterID == nil && !correctedUtterances.contains(token.utteranceID)
                        ? heardVoices.voice(during: span).map { ($0.cluster, $0.print) } : nil
                } else if !isKnown {
                    recentSpeechCluster.flatMap { now() - $0.at <= Self.recentSpeechClusterSeconds ? ($0.id, $0.print) : nil }
                } else {
                    nil
                }
                if let voice {
                    enriched.speakerClusterID = voice.cluster
                    if let print = voice.print { keepPrint(print, ofLine: token.utteranceID) }
                    utteranceClusterAssignments[token.utteranceID] = voice.cluster
                }
            }
        }
        enriched.scoredBy = activeSettings.map { CaptionConfidence.Scorer(engine: $0.engine, model: $0.whisperModelVariant) }
        enriched.languageCode = activeSettings?.languageCode
        let previously = stabilizer.segment(id: token.utteranceID)
        if !voiceGate.isEnabled, withheldLines.contains(token.utteranceID), let previously {
            // Keep the hidden draft as the comparison point through later previews.
            guard token.isFinal else { return }
            if !previously.isSettled, !cutOff, let span, hasReplyAfterReader(span) {
                let draft = Self.comparableWords(previously.text).map { $0.lowercased() }
                let words = Self.comparableWords(token.text).map { $0.lowercased() }
                // A revised private prefix needs two unchanged words at its
                // end. A change at the boundary could belong to either voice.
                let revised = draft.count >= 3 && words.count > draft.count &&
                    draft.suffix(2).allSatisfy { !$0.isEmpty } &&
                    words.prefix(draft.count).suffix(2).elementsEqual(draft.suffix(2)) &&
                    draft.indices.filter { draft[$0] != words[$0] }.count == 1
                if !draft.isEmpty, words.count > draft.count, words.starts(with: draft) || revised {
                    enriched.text = token.text.split(whereSeparator: \.isWhitespace).dropFirst(draft.count).joined(separator: " ")
                    enriched.uncertainWords = enriched.uncertainWords.filter { enriched.text.contains($0) }
                    withheldLines.remove(token.utteranceID)
                }
            }
        }
        if previously == nil {
            var previous = incoming.continuesAfterCut
            while let line = previous, !withheldLines.contains(line), let next = splitSuccessors[line] {
                previous = next
            }
            cutBeforeKeywordLine = previous == keywordLine ? keywordLine : nil
            keywordLine = token.utteranceID
        }
        if keywordLine == token.utteranceID && (token.startsNewSpeakerTurn || cutOff) { cutBeforeKeywordLine = nil }
        let segment = stabilizer.ingest(enriched)
        if voiceGate.checks(span?.start ?? nextVoiceStart) || !voiceChecks.isEmpty {
            checkVoice(of: segment, isNew: previously == nil, span: span, afterPrefix: afterPrefix, cutOff: cutOff)
        }
        noteFinished(segment, previously: previously)
        upsert(segment, isNew: previously == nil)
        stats.hasOpenLine = stabilizer.hasOpenLine
        if stats.hasOpenLine { staleCommitNap?.cancel() }
        if !token.isFinal { retryConfirmedSplit(line: token.utteranceID) }
        if let successor = splitSuccessors[token.utteranceID], let kept = stabilizer.segment(id: token.utteranceID),
           kept.isCommitted, let rest = stabilizer.segment(id: successor) {
            scanForKeywords(in: withHandFixes(kept))
            scanForKeywords(in: withHandFixes(rest))
        } else {
            scanForKeywords(in: withHandFixes(segment))
            // A timed recognition request can finish after the next one has started.
            if segment.isSettled, segment.id == cutBeforeKeywordLine, let next = segments.last, next.id == keywordLine {
                scanForKeywords(in: next)
            }
        }
    }

    private func forgetHeardVoices() {
        heardVoices = HeardVoices()
        lineSpans = [:]
        lineSpanOrder = []
        awaitedVoices = nil
    }

    private func hearAwaitedVoices(with token: TranscriptToken) {
        let line = splitRoutes[token.utteranceID]?.target ?? token.utteranceID
        guard awaitedVoices?.line == line else { return }
        if let start = token.speechStartSample, let end = token.speechEndSample {
            let span = AudioSpan(start: start - replayedSamples, end: end - replayedSamples)
            // Read again after each one: a split moves the rest to the new line.
            while let awaited = awaitedVoices, let index = awaited.windows.firstIndex(where: { span.holds($0.speech) }) {
                var rest = awaited.windows
                let window = rest.remove(at: index)
                awaitedVoices = (awaited.line, rest)
                hear(window, on: awaited.line)
            }
        }
        if token.isFinal || awaitedVoices?.windows.isEmpty == true { awaitedVoices = nil }
    }

    private func awaitAudio(of line: UUID, for window: VoiceWindow) {
        var windows = awaitedVoices?.line == line ? awaitedVoices?.windows ?? [] : []
        windows.append(window)
        awaitedVoices = (line, Array(windows.suffix(Self.awaitedVoiceLimit)))
    }

    private func hear(_ window: VoiceWindow, on line: UUID) {
        hear(window.embedding, clusterID: window.cluster, opened: window.opened, openedByPair: window.openedByPair,
             doubtful: window.doubtful, line: line, wordsBefore: window.place.wordsBefore, prefixBefore: window.place.prefixBefore,
             wordless: window.place.wordless)
    }

    // Once hiding ends, a timed final can join a guest's answer to a
    // hidden draft. Only consider new words after speech resumes.
    // A longer timestamp alone can just be silence added by the engine.
    private func hasReplyAfterReader(_ span: AudioSpan) -> Bool {
        guard span.start >= 0, span.end > span.start else { return false }
        let start = sessionAudioStart + span.start
        guard let prefix = excludedReaderAudio.rangeView.first(where: { $0.contains(start) }) else { return false }
        let (audio, end) = recentAudio.tailAndEnd(since: prefix.upperBound, maxSamples: .max)
        let step = Int(Self.sampleRate / 10)
        let limit = min(end, sessionAudioStart + span.end) - (end - audio.count)
        var paused = false
        var speech = 0
        for i in stride(from: 0, through: limit - step, by: step) {
            if EnergyVoiceDetector.rms(Array(audio[i..<(i + step)])) <= embeddingVoiceDetector.threshold {
                paused = true
                speech = 0
            } else if paused {
                speech += 1
                if speech == 2 { return true }
            }
        }
        return false
    }

    private func noteSpan(of token: TranscriptToken) -> AudioSpan? {
        guard let start = token.speechStartSample, let end = token.speechEndSample else { return nil }
        let span = AudioSpan(start: start - replayedSamples, end: end - replayedSamples)
        setSpan(span, of: token.utteranceID)
        return span
    }

    private func setSpan(_ span: AudioSpan, of line: UUID) {
        if lineSpans.updateValue(span, forKey: line) == nil {
            lineSpanOrder.append(line)
            if lineSpanOrder.count > Self.lineSpanLimit { lineSpans[lineSpanOrder.removeFirst()] = nil }
        }
    }

    /// The earliest line still without a speaker whose own audio holds `speech`.
    private func lineAwaiting(_ speech: AudioSpan) -> TranscriptSegment? {
        for id in lineSpanOrder where lineSpans[id]?.holds(speech) == true {
            let candidate = withheldLines.contains(id) ? stabilizer.segment(id: id) : segments.last { $0.id == id }
            if let line = candidate, line.speakerClusterID == nil,
               utteranceClusterAssignments[id] == nil, !correctedUtterances.contains(id) {
                return line
            }
        }
        return nil
    }

    /// Compare before assignment moves the centroids. An unnamed voice
    /// can be the reader too, so only count clearly distinct guests.
    private func competingGuestScore(for embedding: [Float]) -> Float? {
        var best: Float?
        for cluster in clusterer.clusters where cluster.name == nil && cluster.centroid.count == embedding.count {
            let score = cosineSimilarity(embedding, cluster.centroid)
            guard score >= HiddenVoiceGate.competingFrom, score > (best ?? -1),
                  voiceGate.isGuest(cluster.centroid) else { continue }
            best = score
        }
        return best
    }

    private func consumeEmbeddings(_ audioStream: AsyncStream<[Float]>, run: UUID) async {
        var buffer: [Float] = []
        var speechSamples = 0
        var silentSamples = 0
        var heardSamples = 0
        var speechFrom: Int?
        var speechTo = 0
        var bufferGeneration = voiceGeneration
        var leadingQuiet = 0
        var edge: EnergyVoiceDetector.Rise?
        var followsSpeech = false
        let windowSamples = Int(Self.embeddingWindowSeconds * Self.sampleRate)
        let minimumSpeech = Int((Double(windowSamples) * Self.minimumSpeechFractionForEmbedding).rounded(.up))
        for await chunk in audioStream {
            guard runID == run else { return }
            stats.audioChunksReceived += 1
            stats.audioSecondsReceived += Double(chunk.count) / Self.sampleRate
            stats.lastAudioAt = now()

            // Capture can be several windows ahead of the voice model.
            // Clear and interruptions cut through both a partly collected
            // window and complete chunks still waiting in the stream.
            voiceChunksRead = max(voiceChunksRead + 1, (fanOut?.delivered ?? 0) - AudioFanOut.defaultBufferLimit + 1)
            if voiceGate.isEnabled {
                if bufferGeneration != voiceGeneration {
                    bufferGeneration = voiceGeneration
                    leadingQuiet = 0
                    edge = nil
                    followsSpeech = false
                    buffer.removeAll(keepingCapacity: true)
                    speechSamples = 0
                    silentSamples = 0
                    speechFrom = nil
                }
                if heardSamples < voiceBoundary || systemInterrupted {
                    heardSamples += chunk.count
                    continue
                }
            }
            let isSpeech = embeddingVoiceDetector.isSpeech(chunk)
            stats.inputLevels.add(rms: embeddingVoiceDetector.lastLevel)
            if embeddingVoiceDetector.noiseFloor > 0 {
                stats.noiseFloorDecibels = Double(20 * log10(embeddingVoiceDetector.noiseFloor))
            }
            stats.noiseMarginDecibels = Double(20 * log10(embeddingVoiceDetector.currentNoiseFloorRatio))
            let onsetFrame = Int(Self.sampleRate / 100)
            var rise: EnergyVoiceDetector.Rise?
            if voiceGate.isEnabled, isSpeech, buffer.count >= Self.partialWindowSpeechSamples,
               leadingQuiet > 0 || heardSamples == buffer.count {
                rise = embeddingVoiceDetector.roomBeforeRise(samples: buffer.count, chunk: chunk, frame: onsetFrame, edge: edge)
            }
            edge = rise?.pending == true ? rise : nil
            if let rise, !rise.pending {
                leadingQuiet = min(windowSamples, leadingQuiet + buffer.count - rise.keep)
                buffer.removeFirst(buffer.count - rise.keep)
                speechSamples = rise.keep
                speechFrom = rise.keep > 0 ? heardSamples - rise.keep : nil
                bufferedSpeech = nil
                voiceCheckedThrough = heardSamples - rise.keep
            }
            let startsSpeech = voiceGate.isEnabled && isSpeech && speechSamples == 0 && (leadingQuiet > 0 || heardSamples == 0)
            let onset = startsSpeech ? embeddingVoiceDetector.speechOffset(in: chunk, frame: onsetFrame, above: rise?.room) : 0
            if isSpeech {
                lastSpeechAt = now()
                speechSamples += chunk.count - onset
                stats.speechChunks += 1
                speechFrom = speechFrom ?? (heardSamples + onset)
                speechTo = heardSamples + chunk.count
                leadingQuiet = min(windowSamples, leadingQuiet + onset)
            }
            heardSamples += chunk.count
            // Keep the sample clock running through a pause, but start
            // the reader's voice window with the first sound of speech.
            if voiceGate.isEnabled && speechSamples == 0 {
                leadingQuiet = min(windowSamples, leadingQuiet + chunk.count)
                voiceCheckedThrough = heardSamples
                if !voiceChecks.isEmpty { releaseVoiceChecks(at: now()) }
                continue
            }
            buffer.append(contentsOf: chunk.dropFirst(onset))
            if voiceGate.isEnabled, let speechFrom {
                // At Stop, a short reply after a long pause may still
                // have too little speech for a pending match.
                let remaining = max(0, windowSamples - leadingQuiet - buffer.count)
                let eligible = speechSamples >= Self.partialWindowSpeechSamples &&
                    speechSamples + remaining >= minimumSpeech
                bufferedSpeech = eligible ? AudioSpan(start: speechFrom, end: speechTo) : nil
            }
            if isSpeech { silentSamples = 0 } else { silentSamples += chunk.count }
            // Use the full window when it has enough speech. Closing it
            // early can change a match just because the last chunk moved.
            // A short reply still gets a check after 0.3 s of quiet.
            let partialReady = speechSamples >= Self.partialWindowSpeechSamples &&
                silentSamples >= Self.partialWindowSilenceSamples && (!voiceGate.isEnabled || speechSamples < minimumSpeech)
            // A brief pause inside a turn should not push the last
            // syllable into a window of its own. Keep the original
            // timing without feeding the pause to the voice model.
            let afterPause = followsSpeech && leadingQuiet > 0 && leadingQuiet <= minimumSpeech &&
                speechSamples >= minimumSpeech && buffer.count + leadingQuiet >= windowSamples
            // The last 10 ms may be the first sound of the reader. At an
            // exact cut the next buffer can confirm it without losing a tail.
            if edge != nil && buffer.count == windowSamples { continue }
            guard buffer.count >= windowSamples || partialReady || afterPause else { continue }
            // The model takes one fixed window. Keep speech over its
            // right edge for the next match, without moving the clock.
            edge = nil
            let extra = voiceGate.isEnabled && chunk.count <= windowSamples
                ? max(0, buffer.count - windowSamples) : 0
            let window = extra == 0 ? buffer : Array(buffer.dropLast(extra))
            let boundary = heardSamples - extra
            let openLine = stabilizer.segments.last(where: { !$0.isSettled })
            let wordsBefore = openLine.map { lineVoices[$0.id]?.boundaryWords ?? 0 } ?? 0
            let prefixBefore = openLine.map { lineVoices[$0.id]?.boundaryText ?? [] } ?? []
            let wordsNow = openLine.map { Self.wordCount(of: incomingText[$0.id] ?? $0.text) } ?? 0
            if let openLine {
                if lineVoices.count > 64 { lineVoices = lineVoices.filter { $0.key == openLine.id } }
                lineVoices[openLine.id, default: LineVoice()].boundaryWords = wordsNow
                lineVoices[openLine.id]?.boundaryText = Self.comparableWords(incomingText[openLine.id] ?? openLine.text)
            }
            let speechFraction = Double(speechSamples - (isSpeech ? extra : 0)) / Double(window.count)
            buffer.removeAll(keepingCapacity: true)
            silentSamples = 0
            let speech = AudioSpan(start: speechFrom ?? boundary, end: min(speechTo, boundary))
            leadingQuiet = 0
            if isSpeech && extra > 0 {
                let tail = Array(chunk.suffix(extra))
                if EnergyVoiceDetector.rms(tail) > embeddingVoiceDetector.threshold { buffer = tail }
            }
            speechSamples = buffer.count
            speechFrom = speechSamples > 0 ? boundary : nil
            followsSpeech = voiceGate.isEnabled && speechFraction >= Self.minimumSpeechFractionForEmbedding &&
                boundary - speechTo < Self.partialWindowSilenceSamples
            let checkedThrough = heardSamples - speechSamples
            if voiceGate.isEnabled { bufferedSpeech = nil }
            let generation = voiceGeneration
            defer {
                if voiceGate.isEnabled && voiceGeneration == generation && runID == run && !systemInterrupted {
                    voiceCheckedThrough = checkedThrough
                    if !voiceChecks.isEmpty { releaseVoiceChecks(at: now()) }
                }
            }
            guard speechFraction >= Self.minimumSpeechFractionForEmbedding else { continue }

            // A few hundred spectrum frames per window: real work, done off
            // the main thread so the caption screen stays smooth while
            // people talk. Chunks arriving meanwhile wait in the stream.
            let embedder = self.embedder
            let sampleRate = Self.sampleRate
            // The line being written while this audio was heard, taken now:
            // the first embedding loads the model and can take many seconds,
            // and asking afterwards gave the voice to whichever line had
            // started meanwhile, leaving the speaker's own line unnamed.
            let heardDuring = openLine?.id
            // With no line open, the newest line that exists now: lines after
            // it began after this audio was heard.
            let lastBefore = stabilizer.segments.last?.id
            analyzingVoiceRun = run
            if voiceGate.isEnabled { matchingSpeech = speech }
            voiceBeingRead = heardDuring.map { ($0, WordPlace(wordsBefore: wordsBefore, prefixBefore: prefixBefore)) }
            // When quiet fills most of a fixed CAM++ window, it can
            // drown out the last syllable. Pad only the model input
            // with the same speech. It still counts as one vote.
            let voiced = window.count - (boundary - speech.end)
            let pad = voiceGate.isEnabled && embedder.embeddingLength == 512 &&
                window.count == windowSamples && voiced > 0 && voiced * 2 <= window.count
            let computed = await Task.detached(priority: .userInitiated) {
                let input = pad ? window.indices.map { window[$0 % voiced] } : window
                return embedder.embed(samples: input, sampleRate: sampleRate)
            }.value
            if analyzingVoiceRun == run { analyzingVoiceRun = nil }
            guard runID == run else { return }
            matchingSpeech = nil
            if voiceGate.isEnabled && (generation != voiceGeneration || systemInterrupted) { continue }
            // A glitched buffer can make NaNs; one NaN centroid would never
            // match anything again and open a new "speaker" every window.
            guard let embedding = computed, embedding.allSatisfy(\.isFinite) else { continue }
            if voiceGate.isEnabled {
                let unnamedScore = competingGuestScore(for: embedding)
                voiceSamples.append((speech, embedding, unnamedScore))
                if voiceSamples.count > 128 { voiceSamples.removeFirst() }
            }
            let clusterID = clusterer.assign(embedding: embedding)
            let opened = clusterer.lastWindowOpened
            if opened {
                stats.speakerClustersOpened += 1
            }
            speakerClusters = clusterer.clusters
            let print = VoicePrint(embedding: embedding, isClear: !clusterer.lastWindowDoubtful)
            heardVoices.add(clusterID, speech: speech, print: print)

            let read = voiceBeingRead
            voiceBeingRead = nil
            let voice = VoiceWindow(
                embedding: embedding, cluster: clusterID, opened: opened, openedByPair: clusterer.lastWindowOpenedByPair,
                doubtful: clusterer.lastWindowDoubtful, speech: speech,
                place: read?.place ?? WordPlace(wordsBefore: wordsBefore, prefixBefore: prefixBefore)
            )
            // A line takes only a voice heard in its own audio. An open
            // line's audio may not have been reported that far yet.
            var saidOn = read?.line
            if let id = saidOn, let span = lineSpans[id], !span.holds(speech) {
                if speech.end > span.end, stabilizer.segment(id: id)?.isSettled == false {
                    awaitAudio(of: id, for: voice)
                    continue
                }
                saidOn = nil
            }
            guard let currentUtteranceID = saidOn else {
                // Heard before any line was open. A line that opened while
                // the embedding ran, and has no speaker yet, takes this
                // voice (the earliest such line); a slow first embedding
                // used to leave a short first line unnamed. Otherwise the
                // line about to start takes it. A window an open line
                // claimed is that line's speaker, not the next one's;
                // passing it on named a short reply by someone else after
                // the person asking.
                if let openedLine = lineAwaiting(speech) ?? lineOpenedAfter(lastBefore) {
                    hear(embedding, clusterID: clusterID, opened: opened, openedByPair: voice.openedByPair, doubtful: voice.doubtful,
                         line: openedLine.id, wordsBefore: 0, prefixBefore: [])
                    lineVoices[openedLine.id]?.claimedLate = true
                    recentSpeechCluster = nil
                } else {
                    let lineBefore = lastBefore.flatMap { id in segments.last { $0.id == id } }
                    recentSpeechCluster = (clusterID, now(), lineBefore?.speakerClusterID == clusterID ? nil : print)
                }
                continue
            }
            hear(voice, on: currentUtteranceID)
        }
    }

    private func retryConfirmedSplit(line: UUID) {
        guard var voice = lineVoices[line], let confirmed = voice.confirmed, let embedding = voice.suspectEmbedding,
              !correctedUtterances.contains(line) else { return }
        _ = trySplit(line: line, at: confirmed.startWords, toCluster: confirmed.cluster, embedding: embedding, voice: &voice)
    }

    /// The engine is ending the line: one window of another voice already
    /// known, that no window of the first person has answered since, is a
    /// short reply, too short for two windows. Splits on it now, before the
    /// final reaches the line. A voice never heard before still needs two.
    private func splitOnEndOfLine(engineID: UUID) {
        let line = splitRoutes[engineID]?.target ?? engineID
        if let voice = lineVoices[line], let confirmed = voice.confirmed, let embedding = voice.suspectEmbedding,
           !correctedUtterances.contains(line) {
            retryConfirmedSplit(line: line)
            let votes = votes(of: voice, on: line)
            if lineVoices[line] != nil, let top = votes.max(by: { $0.value < $1.value }),
               top.key != voice.speaker, top.value > votes[voice.speaker ?? -1, default: 0] {
                lineVoices[line]?.speaker = top.key
                give(voice.clearPrints[top.key] ?? (top.key == confirmed.cluster ? embedding : nil), clusterID: top.key, toLine: line)
            }
            return
        }
        guard var voice = lineVoices[line], let speaker = voice.speaker, let start = voice.suspectStart,
              let embedding = voice.suspectEmbedding, !correctedUtterances.contains(line), voice.suspectKnown,
              let cluster = voice.suspectCluster, cluster != speaker, start > 0 else { return }
        _ = trySplit(line: line, at: start, toCluster: cluster, embedding: embedding, voice: &voice)
    }

    /// The windows that count toward a line's speaker: a voice with no
    /// words of its own on the line takes none of them.
    private func votes(of voice: LineVoice, on line: UUID) -> [Int: Int] {
        let written = Self.wordCount(of: incomingText[line] ?? stabilizer.segment(id: line)?.text ?? "")
        return written > voice.wordlessFrom
            ? voice.windows : voice.windows.merging(voice.wordless.mapValues { -$0 }, uniquingKeysWith: +)
    }

    private static let partialWindowSpeechSamples = Int(0.4 * sampleRate)
    private static let partialWindowSilenceSamples = Int(0.3 * sampleRate)

    private static func wordCount(of text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }

    /// One window's voice over the line being written. A line's speaker is
    /// the voice heard over most of it, not the last one: a window of
    /// another voice only changes it once that voice has been heard for
    /// longer. When another voice is heard in
    /// `windowsToConfirmSpeakerChange` windows in a row (or the voice
    /// analysis opens a new speaker for it, which already took two windows),
    /// a second person began talking inside the line: the words said before
    /// that voice's first window stay with the first person, and the rest
    /// goes to a new line for the second (`splitLine`).
    private func hear(_ embedding: [Float], clusterID c: Int, opened: Bool, openedByPair: Bool, doubtful: Bool, line: UUID, wordsBefore: Int, prefixBefore: [String], wordless: Bool = false) {
        var voice = lineVoices[line] ?? LineVoice()
        if voice.claimedLate, !doubtful {
            voice.claimedLate = false
            if let heard = voice.speaker, heard != c, !correctedUtterances.contains(line) {
                var fresh = LineVoice()
                fresh.speaker = c
                fresh.windows = [c: 1]
                fresh.boundaryWords = voice.boundaryWords
                fresh.boundaryText = voice.boundaryText
                voice = fresh
                lineVoices[line] = voice
                give(embedding, clusterID: c, toLine: line)
                return
            }
        }
        voice.windows[c, default: 0] += 1
        if !doubtful { voice.clearPrints[c] = embedding }
        if wordless, c != voice.speaker {
            voice.wordless[c, default: 0] += 1
            voice.wordlessFrom = wordsBefore
        }
        if correctedUtterances.contains(line) {
            lineVoices[line] = voice
            give(embedding, clusterID: c, toLine: line, isClear: !doubtful)
            return
        }
        guard let speaker = voice.speaker, speaker != c else {
            if doubtful {
                if voice.suspectStart == nil {
                    voice.suspectStart = wordsBefore
                    voice.suspectPrefix = prefixBefore
                }
                if voice.confirmed == nil {
                    voice.suspectCluster = nil
                    voice.suspectWindows = 0
                }
            } else {
                voice.suspectStart = nil
                voice.suspectCluster = nil
                voice.suspectWindows = 0
                voice.confirmed = nil
                voice.suspectEmbedding = nil
            }
            voice.speaker = voice.speaker ?? c
            lineVoices[line] = voice
            give(embedding, clusterID: c, toLine: line, isClear: !doubtful)
            return
        }
        if let confirmed = voice.confirmed, c != confirmed.cluster {
            lineVoices[line] = voice
            return
        }
        if voice.suspectStart == nil {
                    voice.suspectStart = wordsBefore
                    voice.suspectPrefix = prefixBefore
                }
        if doubtful, voice.confirmed == nil {
            voice.suspectCluster = nil
            voice.suspectWindows = 0
            lineVoices[line] = voice
            return
        }
        voice.suspectEmbedding = embedding
        if voice.suspectCluster == c {
            voice.suspectWindows += 1
        } else {
            if voice.suspectCluster != nil, !openedByPair {
                voice.suspectStart = wordsBefore
                voice.suspectPrefix = prefixBefore
            }
            voice.suspectCluster = c
            voice.suspectWindows = 1
            voice.suspectKnown = !opened
        }
        if openedByPair || voice.suspectWindows >= Self.windowsToConfirmSpeakerChange {
            voice.confirmed = (c, voice.suspectStart ?? wordsBefore)
        }
        if let confirmed = voice.confirmed,
           trySplit(line: line, at: confirmed.startWords, toCluster: confirmed.cluster, embedding: embedding, voice: &voice) {
            return
        }
        lineVoices[line] = voice
        let votes = votes(of: voice, on: line)
        if voice.confirmed == nil, votes[c, default: 0] > votes[speaker, default: 0] {
            voice.speaker = c
            lineVoices[line]?.speaker = c
            give(embedding, clusterID: c, toLine: line)
        }
    }

    /// Moves the words from `startWords` on to a new line of voice
    /// `cluster`. With nothing said before that point the whole line is
    /// that voice's. False when the line can't be split yet: the engine has
    /// not written words past `startWords`, the engine is the cloud (which
    /// finishes a sentence as one line per speaker itself), or the line is
    /// not the newest.
    private func trySplit(line: UUID, at startWords: Int, toCluster cluster: Int, embedding: [Float], voice: inout LineVoice) -> Bool {
        guard activeSettings?.engine != .cloud else { return false }
        if startWords == 0 {
            voice.speaker = cluster
            voice.confirmed = nil
            voice.suspectStart = nil
            voice.suspectCluster = nil
            voice.suspectWindows = 0
            lineVoices[line] = voice
            give(embedding, clusterID: cluster, toLine: line)
            return true
        }
        // A late voice result must not give discarded words a fresh caption ID.
        if discardedThrough > 0, (lineSpans[line]?.start ?? 0) < discardedThrough { return false }
        let engineID = splitRouteOwner[line] ?? line
        guard clearedUtterances[engineID] == nil, clearedUtterances[line] == nil, let before = stabilizer.segment(id: line) else { return false }
        let engineText = incomingText[line]
        let engineWords = (engineText ?? before.text).split(whereSeparator: \.isWhitespace).map(String.init)
        let cut = Self.position(of: startWords, prefix: voice.suspectPrefix, in: engineWords)
        guard cut > 0, engineWords.count > cut else { return false }
        var shownCut = cut
        if engineText != nil, let fixes = activeSettings?.wordFixes, !fixes.isEmpty {
            shownCut = Self.wordCount(of: WordFixes.apply(fixes, to: engineWords.prefix(cut).joined(separator: " ")))
        }
        guard Self.wordCount(of: before.text) > shownCut else { return false }
        let newID = UUID()
        let sent = Self.comparableWords(engineWords.joined(separator: " "))
        guard let cutLine = stabilizer.split(id: line, afterWords: shownCut, newID: newID) else { return false }
        if historyExcludedIDs.contains(line) { historyExcludedIDs.insert(newID) }
        var kept = cutLine.kept
        let rest = cutLine.rest
        splitHandEdit(kept, rest)
        let spoken = (splitRoutes[engineID]?.spoken ?? []) + sent.prefix(cut)
        if splitRoutes.count > 16 { splitRoutes = splitRoutes.filter { $0.key == engineID } }
        let earlier = splitRoutes[engineID]
        splitRoutes[engineID] = (newID, spoken, (earlier?.parts ?? []) + [newID],
                                 Array(sent.dropFirst(cut)), (earlier?.cuts ?? []) + [spoken.count])
        if let heard = utteranceFirstHeard[engineID] { utteranceFirstHeard[newID] = heard }
        splitRouteOwner[line] = nil
        splitRouteOwner[newID] = engineID
        if splitSuccessors.count > 32 { splitSuccessors = [:] }
        splitSuccessors[line] = newID
        if keywordLine == line { keywordLine = newID }
        incomingText[newID] = engineText.map { _ in engineWords.dropFirst(cut).joined(separator: " ") }
        if voiceGate.isEnabled {
            // Opening a cluster by a pair confirms both windows even
            // though only the second was assigned the new cluster ID.
            let windows = voice.confirmed == nil ? voice.suspectWindows : max(Self.windowsToConfirmSpeakerChange, voice.suspectWindows)
            splitVoiceCheck(line: line, rest: rest, count: windows)
        }
        let previously = segments.last { $0.id == line }
        if let shown = previously?.speakerClusterID { kept.speakerClusterID = shown }
        upsert(kept)
        noteFinished(kept, previously: previously)
        upsert(rest, isNew: true)
        stats.hasOpenLine = stabilizer.hasOpenLine
        if !withheldLines.contains(line), !withheldLines.contains(newID) {
            moveKeywordHighlights(from: line, kept: kept, rest: rest, newID: newID, cut: shownCut)
        }
        lineVoices[line] = nil
        var next = LineVoice()
        next.windows[cluster] = max(1, voice.suspectWindows)
        next.clearPrints[cluster] = embedding
        next.speaker = cluster
        next.boundaryWords = engineWords.count - cut
        next.boundaryText = Self.comparableWords(engineWords.dropFirst(cut).joined(separator: " "))
        lineVoices[newID] = next
        give(embedding, clusterID: cluster, toLine: newID)
        if let span = lineSpans[line] { setSpan(span, of: newID) }
        moveAwaitedVoices(from: line, to: newID, cut: cut, in: engineWords, otherwise: next)
        if let read = voiceBeingRead, read.line == line {
            voiceBeingRead = (newID, Self.moved(read.place, cut: cut, in: engineWords, otherwise: next))
        }
        return true
    }

    /// Where the `count` words heard earlier (`prefix`) end in the line's
    /// words now: a revised "can not" / "cannot" moves the count.
    private static func position(of count: Int, prefix: [String], in engineWords: [String]) -> Int {
        guard prefix.count == count, count > 0 else { return count }
        let rest = words(of: engineWords.joined(separator: " "), after: prefix, dropsUnmatched: true, speakerBoundary: true).rest
        return engineWords.count - (rest.map { wordCount(of: $0) } ?? 0)
    }

    /// A window's place on the new line of a split, counted from the cut.
    /// One with no words of its own past the cut counts as heard after the
    /// words there now, as a live window would.
    private static func moved(_ place: WordPlace, cut: Int, in engineWords: [String], otherwise next: LineVoice) -> WordPlace {
        let end = position(of: place.wordsBefore, prefix: place.prefixBefore, in: engineWords)
        let wordless = end <= cut || end >= engineWords.count
        return WordPlace(
            wordsBefore: wordless ? next.boundaryWords : end - cut,
            prefixBefore: wordless ? next.boundaryText : Array(next.boundaryText.prefix(end - cut)),
            wordless: wordless
        )
    }

    /// Voices still waiting for a line that was just split were heard after
    /// the voice that split it, so they wait for the new line.
    private func moveAwaitedVoices(from line: UUID, to newID: UUID, cut: Int, in engineWords: [String], otherwise next: LineVoice) {
        guard let awaited = awaitedVoices, awaited.line == line else { return }
        awaitedVoices = (newID, awaited.windows.map { window in
            var moved = window
            moved.place = Self.moved(window.place, cut: cut, in: engineWords, otherwise: next)
            return moved
        })
    }

    private func moveKeywordHighlights(from line: UUID, kept: TranscriptSegment, rest: TranscriptSegment, newID: UUID, cut: Int) {
        if keywordReader.matches(in: kept.text, with: keywordMatcher).isEmpty {
            keywordHitSegmentIDs.remove(line)
        }
        let matches = keywordReader.matches(inLiveText: rest.text, with: keywordMatcher)
        guard !matches.isEmpty else { return }
        keywordHitSegmentIDs.insert(newID)
        var alreadyAlerted: [KeywordMatch] = []
        keywordHits = keywordHits.map { hit in
            guard hit.segmentID == line, hit.match.wordIndex >= cut else { return hit }
            var moved = hit.match
            moved.wordIndex -= cut
            alreadyAlerted.append(moved)
            return KeywordHit(id: hit.id, segmentID: newID, match: moved, timestamp: hit.timestamp)
        }
        keywordDeduplicator.newMatches(utteranceID: newID, matches: alreadyAlerted)
    }

    /// The earliest line after `lastBefore` with no speaker yet and no word
    /// on where its audio was (see `lineAwaiting` for those). Looks from
    /// the end, where new lines are. When `lastBefore` is no longer in the
    /// list (a replay dropped it), nothing is claimed: the voice then waits
    /// for the line about to start, as before.
    private func lineOpenedAfter(_ lastBefore: UUID?) -> TranscriptSegment? {
        let lines = voiceChecks.isEmpty ? segments : stabilizer.segments
        var start = 0
        if let lastBefore {
            guard let index = lines.lastIndex(where: { $0.id == lastBefore }) else { return nil }
            start = index + 1
        }
        return lines[start...].first {
            $0.speakerClusterID == nil && utteranceClusterAssignments[$0.id] == nil && !correctedUtterances.contains($0.id)
                && lineSpans[$0.id] == nil
        }
    }

    /// Keeps the newest voice print of a line. A doubtful window never
    /// replaces a clear one: it can be the next person starting to talk. Nor
    /// does any window once the user said whose line it is.
    private func keepPrint(_ print: VoicePrint, ofLine line: UUID) {
        if utteranceEmbeddings[line]?.isClear == true, !print.isClear || correctedUtterances.contains(line) { return }
        if utteranceEmbeddings.updateValue(print, forKey: line) == nil {
            utteranceEmbeddingOrder.append(line)
            if utteranceEmbeddingOrder.count > Self.utteranceEmbeddingLimit {
                let evicted = utteranceEmbeddingOrder.removeFirst()
                utteranceEmbeddings[evicted] = nil
                utteranceClusterAssignments[evicted] = nil
            }
        }
    }

    /// `embedding` is nil when none of `clusterID`'s own windows was clear:
    /// the print of the voice the line had before is not theirs either.
    private func give(_ embedding: [Float]?, clusterID: Int, toLine currentUtteranceID: UUID, isClear: Bool = true) {
        if let embedding {
            keepPrint(VoicePrint(embedding: embedding, isClear: isClear), ofLine: currentUtteranceID)
        } else if utteranceEmbeddings.removeValue(forKey: currentUtteranceID) != nil {
            utteranceEmbeddingOrder.removeAll { $0 == currentUtteranceID }
        }
        // A line the user moved to another person stays there.
        if correctedUtterances.contains(currentUtteranceID) { return }
        utteranceClusterAssignments[currentUtteranceID] = clusterID
        // Writing an unchanged value still tells every observer the
        // transcript changed and redraws the caption list, every 1.5 s
        // of speech; only write when the speaker actually changed.
        if let index = segments.lastIndex(where: { $0.id == currentUtteranceID }),
           segments[index].speakerClusterID != clusterID {
            segments[index].speakerClusterID = clusterID
            onCaptionsChanged?()
        }
    }

    /// Counts a line the first time it finishes. One finished on the guess
    /// that the engine went quiet (`CaptionStabilizer.commitStale`) can
    /// finish again, by the engine's own late final or after reopening:
    /// still one line, but its words may have changed since VoiceOver read
    /// them out, so `committedLineCount` moves for `CaptionAnnouncer` to
    /// look at it again. That used to wait for the next line to finish.
    private func noteFinished(_ segment: TranscriptSegment, previously: TranscriptSegment?) {
        guard segment.isCommitted, !withheldLines.contains(segment.id) else { return }
        if let previously, previously.isCommitted, previously.isSettled || !segment.isSettled { return }
        if let previously, previously.isCommitted || previously.isProvisionalCommit {
            committedLineCount += 1
        } else {
            stats.segmentsCommitted += 1
            committedLineCount += 1
        }
    }

    // The old ID now names only the first speaker. Re-anchor a single
    // changed word only if the two readings still reconstruct the edit.
    private func splitHandEdit(_ head: TranscriptSegment, _ tail: TranscriptSegment) {
        guard let edits = handFixes.removeValue(forKey: head.id) else { return }
        let reading = head.text + " " + tail.text
        guard reading.utf8.elementsEqual(edits.reading.utf8) else { return }
        let corrected = edits.replay(on: reading)
        let heard = WordFixes.wordsOf(reading), written = WordFixes.wordsOf(corrected)
        guard heard.count == written.count else { return }
        let changes = heard.indices.filter { !heard[$0].utf8.elementsEqual(written[$0].utf8) }
        guard changes.count == 1, let index = changes.first else { return }
        let cut = WordFixes.wordsOf(head.text).count
        let part = index < cut ? head : tail
        let local = index < cut ? index : index - cut
        var moved = WordFixes.HandEdits(part.text)
        let fix = WordFix(heard: heard[index], written: written[index], picked: local...local)
        let text = moved.apply(fix, to: part.text)
        let joined = index < cut ? text + " " + tail.text : head.text + " " + text
        if joined.utf8.elementsEqual(corrected.utf8) { handFixes[part.id] = moved }
    }

    private func withHandFixes(_ segment: TranscriptSegment, remember: Bool = false) -> TranscriptSegment {
        guard let fixes = handFixes[segment.id] else { return segment }
        var fixed = segment
        if remember { handFixes[segment.id]?.reading = segment.text }
        fixed.text = fixes.replay(on: segment.text)
        return fixed
    }

    /// `isNew`: the stabilizer had no line with this id before. Every line
    /// on screen came from the stabilizer, which forgets none until both
    /// are cleared together (the screenshot lines have ids no engine
    /// sends), so such a line isn't on screen and is added without being
    /// looked for through every line said.
    private func upsert(_ shown: TranscriptSegment, isNew: Bool = false) {
        guard !withheldLines.contains(shown.id) else { return }
        let segment = withHandFixes(shown, remember: true)
        if !isNew, let index = segments.lastIndex(where: { $0.id == segment.id }) {
            // The voice analysis and the user name the speaker on the shown
            // line only; the stabilizer's copy, committed after a pause,
            // has none or the one from before, and put that one back.
            var segment = segment
            segment.speakerClusterID = utteranceClusterAssignments[segment.id] ?? segments[index].speakerClusterID ?? segment.speakerClusterID
            // Every write redraws the whole caption list, and a line being
            // written is read again several times a second (see `give`).
            if !segments[index].readsTheSame(as: segment) { segments[index] = segment }
        } else {
            segments.append(segment)
        }
        onCaptionsChanged?()
    }

    // MARK: - Plumbing

    @discardableResult
    public func replaceText(ofSegment id: UUID, with text: String) -> Bool {
        guard let index = segments.lastIndex(where: { $0.id == id }), segments[index].isCommitted else { return false }
        segments[index].text = text
        onCaptionsChanged?()
        return true
    }

    /// Fixes one word of a finished line by hand. The line is read as it is
    /// now, the fix is kept for it when the engine rewrites the line later,
    /// and the keyword highlight follows the new text. Nil when the line is
    /// gone, still being heard, or no longer has the word: History's sheet
    /// keeps the words the line had when it opened, and a fix that changed
    /// nothing was taken as done and kept for next time.
    @discardableResult
    public func correctWord(inSegment id: UUID, with fix: WordFix) -> String? {
        guard let index = segments.lastIndex(where: { $0.id == id }), segments[index].isCommitted else { return nil }
        let current = segments[index].text
        var edits = handFixes[id] ?? WordFixes.HandEdits(current)
        let text = edits.apply(fix, to: current)
        guard !text.utf8.elementsEqual(current.utf8) else { return nil }
        handFixes[id] = edits.isEmpty ? nil : edits
        segments[index].text = text
        if keywordMatcher.matches(in: text).isEmpty {
            keywordHitSegmentIDs.remove(id)
        } else {
            keywordHitSegmentIDs.insert(id)
        }
        onCaptionsChanged?()
        return text
    }

    public func setWordFixes(_ fixes: [WordFix]) {
        let cleaned = WordFixes.normalized(fixes)
        activeSettings?.wordFixes = cleaned
        coveredSettings?.wordFixes = cleaned
    }

    /// Applies a new hint list to the running engine (and remembers it for
    /// the next start) without restarting — a name added mid-conversation
    /// should help from the next sentence on.
    public func setVocabulary(_ terms: [String]) async {
        let cleaned = VocabularyHints.normalized(terms)
        activeSettings?.vocabulary = cleaned
        coveredSettings?.vocabulary = cleaned
        guard let currentEngine, phase.isListening || phase == .paused else { return }
        await currentEngine.setVocabulary(primedVocabulary(userVocabulary: cleaned))
    }

    /// The engine hint list actually sent, merging in every enabled
    /// keyword alert's phrase (see `VocabularyHints.combining`) — the
    /// alert list changing (a word added, removed or toggled) also needs
    /// this to be resent, not just the plain vocabulary list changing.
    private func primedVocabulary(userVocabulary: [String]) -> [String] {
        let terms = VocabularyHints.combining(vocabulary: userVocabulary, keywordAlerts: keywordMatcher.alerts)
        silencePhraseGuard.setListedWords(terms)
        return terms
    }

    private func trackDownload(_ progress: EnginePreparationProgress, at time: TimeInterval) {
        downloadQuiet?.cancel()
        guard progress.stage == .downloadingModel, let fraction = progress.fraction else {
            downloadEstimator.reset()
            downloadSecondsRemaining = nil
            return
        }
        networkReturnReset.noteDownload(fraction)
        downloadEstimator.record(fraction: fraction, at: time)
        downloadSecondsRemaining = downloadEstimator.secondsRemaining()
        guard downloadSecondsRemaining != nil else { return }
        let quiet = downloadEstimator.quietLimit(floor: downloadQuietSeconds, gaps: downloadQuietGaps)
        let wait = downloadQuietWait
        downloadQuiet = Task { [weak self] in
            await wait(quiet)
            guard !Task.isCancelled else { return }
            self?.downloadSecondsRemaining = nil
        }
    }

    /// A start waiting for a preparation it didn't begin shows what is
    /// really happening (the rest of a download, a first set-up) instead of
    /// "loading" for as long as it takes. False when no start waits on
    /// screen.
    private func showToWaitingStart(_ progress: EnginePreparationProgress, from preparation: UUID) -> Bool {
        guard waitingFor == preparation, let waiting = waitingShown, phase == .preparingEngine(waiting) else { return false }
        let time = now()
        guard progress.isNews(after: waiting, shownAt: progressShownAt, now: time) else { return true }
        progressShownAt = time
        waitingShown = progress
        phase = .preparingEngine(progress)
        trackDownload(progress, at: time)
        return true
    }

    private func cachedEngine(for settings: AppSettings) -> any TranscriptionEngine {
        let key = engineCacheKey(settings)
        // Only the engine in use is kept. A Whisper engine holds its loaded
        // model, hundreds of megabytes to 3 GB; every model tried once in
        // the model list used to stay loaded for as long as the app ran,
        // until iOS ended the app for using too much memory. Going back to
        // an earlier one loads it again, which takes seconds; restarts and
        // retries on the same settings still reuse it.
        if let cached = engineCache[key] {
            engineCache = [key: cached]
            return cached
        }
        engineCache.removeAll()
        let engine = engineFactory(settings)
        engineCache[key] = engine
        return engine
    }

    /// For asking the home computer or the cloud whether it answers again
    /// while the phone covers for it. Their engines are light, so one is
    /// kept beside the phone's loaded model: going through `cachedEngine`
    /// threw that model out at every check, and the next pause or resume
    /// loaded it all over again.
    private func probeEngine(for settings: AppSettings) -> any TranscriptionEngine {
        let key = engineCacheKey(settings)
        if let cached = engineCache[key] { return cached }
        let engine = engineFactory(settings)
        engineCache[key] = engine
        return engine
    }

    private func backupReady(_ settings: AppSettings, on engine: any TranscriptionEngine) async -> Bool {
        guard settings.whisperModelVariant != heldBackupVariant else { return false }
        return await engine.pendingDownloadMegabytes() == nil
    }

    /// Whether the phone's own model is already installed to take over from
    /// the cloud (see `CloudCover`); never while it is the one covering.
    private func phoneModelCanCover(run: UUID) async -> Bool {
        guard runID == run, let settings = activeSettings, settings.engine == .cloud, !isCoveringForCloud else { return false }
        var onPhone = settings
        onPhone.engine = .whisperKit
        if await backupReady(onPhone, on: probeEngine(for: onPhone)) { return runID == run }
        guard runID == run, !settings.homeServerAddress.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        var home = settings
        home.engine = .homeServer
        let key = engineCacheKey(home)
        if let until = homeSilentUntil[key], now() < until { return false }
        let answers = await probeEngine(for: home).checkAvailability(languageCode: home.languageCode) == .available
        guard runID == run else { return false }
        homeSilentUntil[key] = answers ? nil : now() + Self.homeSilentSeconds
        return answers
    }

    /// A home computer that did not answer the hand-over check is not asked
    /// again on every cloud timeout for this long: away from home each
    /// check can wait for its own timeout, on top of the request's.
    static let homeSilentSeconds: TimeInterval = 60
    private var homeSilentUntil: [String: TimeInterval] = [:]

    private func engineCacheKey(_ settings: AppSettings) -> String {
        "\(settings.engine.rawValue)|\(settings.whisperModelVariant)|\(settings.allowServerFallbackForAppleSpeech)|\(settings.cloudProvider.rawValue)|\(settings.chosenCloudModel)|\(settings.homeServerAddress)|\(settings.homeServerCertificatePin ?? "")|\(settings.homeServerBeam)"
    }

    /// A tap that stopped delivering (see `AudioStallWatchdog`) becomes a
    /// visible failure, which automatic recovery answers with a fresh
    /// audio engine: the same thing a manual stop and start would do.
    private func checkAudioIsArriving(elapsedTicks ticks: Int = 1) {
        guard phase.isListening || (connectionPendingRun != nil && connectionPendingRun == runID) else { return }
        let interrupted = systemInterrupted || audio.isRecoveringSession
        let stalled = audioWatchdog.tick(chunksReceived: chunksArrived, systemInterrupted: interrupted, elapsedTicks: ticks)
        guard stalled || (!interrupted && microphoneIsSilent) else { return }
        if microphoneIsSilent, silentRoute != audio.inputInUse {
            audioWatchdog.resetSilence()
            return
        }
        stats.audioStalls += 1
        logEvent(.microphoneStalled)
        if microphoneIsSilent {
            // A hardware mute can send zeros. Never count it toward switching
            // microphones, even when the same pick was already lost once.
            let uid = silentRoute ?? selectedInputUID
            let input = availableInputs.first { $0.uid == uid }
            let builtIn = input?.portType == .builtInMic && selectedInputUID == uid && fallback == nil &&
                (activeSettings?.preferredInputUID == nil || activeSettings?.preferredInputUID == uid)
            fail(.audioSessionFailed, detail: "the microphone delivered only silence for \(Int(audioWatchdog.silenceSeconds)) s",
                 inputName: pickInUse()?.portName, silentInput: builtIn ? .builtIn : .externalOrUnknown)
            if let input, input.uid == silentRoute, input.uid == selectedInputUID, !input.uid.isEmpty,
               input.portType != .builtInMic, input.portType != .other, phase.failure?.silentInput == .externalOrUnknown {
                mutedInput = input.uid
            }
        } else {
            fail(.audioSessionFailed, detail: "no audio from the microphone for \(Int(audioWatchdog.stallSeconds)) s", inputName: countPickFailure())
        }
    }

    /// The failure the audio watchdog would report, as soon as the phone
    /// gives up on the microphone, and held back the same way during a call.
    /// The phone's model says "loading" once and nothing more until it is
    /// ready. A load iOS turned into a set-up of minutes (it had thrown the
    /// compiled copy away) said "just a moment" for all of them.
    /// The same for a start waiting on an earlier load, which says nothing
    /// more either (a model changed during a set-up of minutes).
    private func sayWaitIsSlow(_ waiter: UUID) async {
        await slowLoadWait()
        guard !Task.isCancelled, newestWaitingStart == waiter, var shown = waitingShown,
              phase == .preparingEngine(shown), shown.stage == .loadingModel, !shown.isFirstTime, !shown.isTakingLong
        else { return }
        shown.isTakingLong = true
        waitingShown = shown
        phase = .preparingEngine(shown)
    }

    private func sayLoadIsSlow(run: UUID) async {
        await slowLoadWait()
        guard !Task.isCancelled, runID == run, case .preparingEngine(var shown) = phase,
              shown.stage == .loadingModel, !shown.isFirstTime, !shown.isTakingLong
        else { return }
        shown.isTakingLong = true
        phase = .preparingEngine(shown)
    }

    private func captureLost(run: UUID) {
        guard runID == run, phase.isListening || earlyCaptureRun == run || connectionPendingRun == run, !systemInterrupted else { return }
        stats.audioStalls += 1
        logEvent(.microphoneStalled)
        fail(.audioSessionFailed, detail: "the microphone never settled after it changed", inputName: countPickFailure())
    }

    private func fail(_ kind: PipelineFailure.Kind, detail: String, engineUnavailability: EngineUnavailability? = nil, inputName: String? = nil, silentInput: PipelineFailure.SilentInput? = nil) {
        let networkAlreadyReturned = activeSettings?.engine == .cloud &&
            lastCloudNetworkReturn.map { now() - $0 < currentCloudRecheckSeconds } == true
        lastCloudNetworkReturn = nil
        var failure = PipelineFailure(kind: kind, detail: detail, engineUnavailability: engineUnavailability, inputName: inputName)
        failure.silentInput = silentInput
        if kind == .microphonePermissionDenied, soundsOnlyChosen {
            failure.soundsOnlyRetry = phase == .paused ? .paused : .idle
        }
        if voiceGate.isEnabled && (activeSettings?.engine == .cloud || activeSettings?.engine == .homeServer) {
            let oldest = recentAudio.totalAppended - Int(Self.replayMaxSeconds * Self.sampleRate)
            replayVoices = voiceSamples.compactMap { sample in
                let speech = AudioSpan(start: sessionAudioStart + sample.speech.start,
                                       end: sessionAudioStart + sample.speech.end)
                guard speech.start >= oldest else { return nil }
                return (speech, sample.embedding, sample.unnamedScore)
            }
        }
        tearDownSession()
        let onPhone = activeSettings.flatMap { CloudCover.phoneSettings(replacing: $0, after: failure) }
        // Set before the phase: whoever reacts to the failure looks before
        // the cover has had a turn to start.
        let reportsAtFailure = connectionReports
        pendingCover = onPhone == nil ? nil : failure
        phase = .failed(failure)
        logEvent(.failed(failure))
        releaseSessionAfterFailure()
        if let onPhone {
            Task { [weak self] in
                await self?.coverForCloud(
                    with: onPhone, after: failure, reportsAtFailure: reportsAtFailure, networkAlreadyReturned: networkAlreadyReturned
                )
            }
            return
        }
        scheduleAutoRecovery(for: failure)
    }

    /// The cover for `failure` started or won't: if captions are still
    /// stopped by it, whoever decided they are coming back looks again.
    private func coverSettled(after failure: PipelineFailure) {
        guard pendingCover == failure else { return }
        pendingCover = nil
        if case .failed(let still) = phase, still == failure { onPhaseChange?(phase) }
    }

    /// See `isCoveringForCloud`. Only a model that is already on the phone
    /// takes over: a surprise download of hundreds of megabytes is not a
    /// fair way to find out the cloud stopped.
    private func coverForCloud(
        with settings: AppSettings,
        after failure: PipelineFailure,
        reportsAtFailure: Int,
        networkAlreadyReturned: Bool = false,
        retryIfNotCovered: Bool = true
    ) async {
        defer { coverSettled(after: failure) }
        // Someone may have stopped, retried or restarted captions since
        // the failure; then the engine cache is theirs to fill, not ours.
        guard case .failed(let before) = phase, before == failure else { return }
        var settings = settings
        let engine = cachedEngine(for: settings)
        var needsDownload = !(await backupReady(settings, on: engine))
        guard case .failed(let current) = phase, current == failure else { return }
        if needsDownload {
            let home = await homeComputerCover(replacing: settings, after: failure, chosen: activeSettings)
            guard case .failed(let still) = phase, still == failure else { return }
            // The phone's model may have finished downloading during the
            // check, whatever it answered: it keeps its place first.
            let phoneReady = await backupReady(settings, on: engine)
            guard case .failed(let last) = phase, last == failure else { return }
            if phoneReady {
                needsDownload = false
            } else if let home {
                settings = home
                needsDownload = false
            }
        }
        // Read again after the check: a name added or a microphone picked
        // during it reached `activeSettings`, not the copy made before it.
        // A different model picked meanwhile is not the one checked.
        var onPhone = activeSettings ?? settings
        onPhone.engine = settings.engine
        guard !needsDownload, engineCacheKey(onPhone) == engineCacheKey(settings) else {
            if retryIfNotCovered {
                scheduleAutoRecovery(for: failure)
            } else if !waitForHomeServer(after: failure), waitForCloud(after: failure) {
                listenForSoundsMeanwhile(after: failure)
            }
            return
        }
        // A voice sample that began during the check holds the microphone:
        // `start` refused to run, the cover's flags stayed set for the next
        // start, and nothing brought captions back after the recording.
        guard !isRecordingVoice else {
            if retryAfterRecording == nil { retryAfterRecording = HeldRetry(settings: nil) }
            return
        }
        let source = activeSettings?.engine == .homeServer ? "home computer" : "cloud"
        let destination = onPhone.engine == .homeServer ? "the home computer" : "the phone's own model"
        logEvent(.note("\(source) unavailable, trying \(destination)"))
        prepareReplay()
        nextStartCoversCloud = true
        let homeCoversCloud = isCoveringForCloud && coveredSettings?.engine == .cloud && activeSettings?.engine == .homeServer
        if !homeCoversCloud {
            coverReason = failure.engineUnavailability?.kind
            coverDetail = failure.engineUnavailability?.detail
            coveredSettings = activeSettings
        }
        await start(settings: onPhone)
        await homeComputerAfterPhoneModelFailed(after: failure)
        if coverReason == .homeServerUnreachable, coveredSettings?.engine == .homeServer {
            if let back = homeServerSwitchedBackAt, back.duration(to: .now) < .seconds(homeServerFlapWindowSeconds) {
                homeServerFlaps = min(homeServerFlaps + 1, 4)
            } else {
                homeServerFlaps = 0
            }
            homeServerSwitchedBackAt = nil
            recheckHomeServer()
        }
        if coverReason == .noInternet || coverReason == .temporarilyUnavailable, coveredSettings?.engine == .cloud {
            if let back = cloudSwitchedBackAt, back.duration(to: .now) < .seconds(cloudFlapWindowSeconds) {
                cloudFlaps = min(cloudFlaps + 1, 4)
            } else {
                cloudFlaps = 0
            }
            cloudSwitchedBackAt = nil
            let networkReturned = networkAlreadyReturned || connectionReports != reportsAtFailure
            recheckCloud(connectionBack: cloudFlaps == 0 && networkReturned && lastNetwork?.isConnected == true)
        }
    }

    /// With no phone model to take over from a cloud that can't be reached,
    /// a paired home computer that answers on the local network captions
    /// instead; the cloud is asked again as for the phone's model.
    private func homeComputerCover(replacing phone: AppSettings, after failure: PipelineFailure, chosen: AppSettings?) async -> AppSettings? {
        guard let kind = failure.engineUnavailability?.kind, kind == .noInternet || kind == .temporarilyUnavailable,
              let chosen, chosen.engine == .cloud,
              !chosen.homeServerAddress.trimmingCharacters(in: .whitespaces).isEmpty
        else { return nil }
        var home = phone
        home.engine = .homeServer
        guard await probeEngine(for: home).checkAvailability(languageCode: home.languageCode) == .available else { return nil }
        return home
    }

    /// A phone model that is installed but fails to load while it covers
    /// the cloud: the home computer is tried once as the next cover, with
    /// the same conditions as when no model is installed. Once per cover,
    /// so a computer that then fails does not send captions back and forth.
    private func homeComputerAfterPhoneModelFailed(after failure: PipelineFailure) async {
        guard isCoveringForCloud, !homeComputerTriedAfterPhoneModel,
              case .failed(let loadFailure) = phase, loadFailure.engineUnavailability?.kind == .modelLoadFailed,
              let onPhone = activeSettings, onPhone.engine == .whisperKit
        else { return }
        guard await homeComputerCover(replacing: onPhone, after: failure, chosen: coveredSettings) != nil,
              case .failed(let still) = phase, still == loadFailure, !isRecordingVoice,
              let latest = activeSettings, engineCacheKey(latest) == engineCacheKey(onPhone)
        else { return }
        var home = latest
        home.engine = .homeServer
        homeComputerTriedAfterPhoneModel = true
        cancelScheduledRetry()
        logEvent(.note("the phone's model didn't load, the home computer took over"))
        prepareReplay(from: unheardReplayFrom ?? replayFromNow())
        nextStartCoversCloud = true
        await start(settings: home)
    }

    /// What was said while the home computer or the cloud was already gone,
    /// but before the phone gave up on it, never got a caption: the phone's
    /// model hears it first, then the live audio. Only the speech after the
    /// last line that engine finished, a little before it so a half-heard word is
    /// whole, and never more than `replayMaxSeconds`.
    private func prepareReplay(from: ReplayFrom? = nil) {
        let from = from ?? replayFromNow()
        pendingReplay = []
        pendingReplayedLines = []
        pendingReplayFrom = from
        pendingReplayDedupe = from.dedupe
        replayPrefixEnd = nil
        let rate = Self.sampleRate
        let begin = max(from.begin, replayFloor)
        let (raw, tailEnd) = recentAudio.tailAndEnd(since: begin, maxSamples: Int(Self.replayMaxSeconds * rate))
        let first = tailEnd - raw.count
        let slack = first > begin ? Int(Self.replayMarginSeconds * rate) : 0
        // A hidden prefix can be skipped before the recognizer starts.
        // Interior matches need silence so the two guests stay separate.
        let prefix = excludedReaderAudio.rangeView.first { $0.contains(first) }
        let heardTail = prefix.map { Array(raw.dropFirst($0.upperBound - first)) } ?? raw
        var detector = EnergyVoiceDetector()
        let step = Int(rate / 10)
        let speech = stride(from: 0, to: heardTail.count, by: step).map {
            detector.isSpeech(Array(heardTail[$0..<min($0 + step, heardTail.count)]))
        }
        // The margin can reach back into the line before the last finished one,
        // which would then show again: start at the first pause in it instead.
        var skipped = 0
        if let heardAt = from.heardAt, slack == 0 {
            let pause = Self.firstPause(speech[...])
            if let pause, tailEnd - heardTail.count + pause * step < heardAt { skipped = pause }
        }
        guard speech.dropFirst(skipped).contains(true) else {
            pendingReplayDedupe = []
            return
        }
        let tail = Array(heardTail.dropFirst(skipped * step))
        pendingReplay = tail
        pendingReplayOwed = speech.lastIndex(of: true).map { ($0 - skipped + 1) * step }
        let windowStart = tailEnd - tail.count
        replayWindow = windowStart..<tailEnd
        replayDedupeID = from.dedupeID
        replaySpeech.removeAll()
        for i in speech.indices where i >= skipped && speech[i] {
            let start = windowStart + (i - skipped) * step
            replaySpeech.insert(integersIn: start..<min(start + step, tailEnd))
        }
        // Replayed voice windows use negative offsets from the first live
        // sample. A late final's receipt time is not a speech boundary.
        if let end = from.speechEnd, windowStart < end, end <= tailEnd {
            replayPrefixEnd = end - tailEnd
        }
        // A line that ended before a window the cap cut short isn't in the
        // replay: its words at the start of a new line are the new line's own.
        if windowStart > begin, let ended = from.dedupeEndedAt, windowStart >= ended { pendingReplayDedupe = [] }
        var inside = from.firstHeard.filter { $0.value >= windowStart + slack }
        // An unfinished line that began before the replayed audio stays on screen: trim against its words.
        // Its first preview can come long after it began, so in a window the cap cut
        // short only a pause before that preview shows that the line starts inside.
        if let cut = from.cutOff {
            let before = max((cut.position - windowStart) / step, 0)
            if cut.position < windowStart + slack || slack > 0 && Self.firstPause(speech.prefix(before)) == nil {
                pendingReplayDedupe = Self.comparableWords(cut.text)
                replayDedupeID = cut.id
                replayPrefixEnd = nil
                inside = inside.filter { $0.value != cut.position }
            }
        }
        pendingReplayedLines = Set(segments.filter { $0.isCommitted && inside[$0.id] != nil }.map(\.id))
    }

    /// Where the first quiet as long as the one that ends a line starts, in steps of `speech`.
    private static func firstPause(_ speech: ArraySlice<Bool>) -> Int? {
        guard speech.count >= replayPauseSteps else { return nil }
        return (0...(speech.count - replayPauseSteps)).first { first in
            !speech.dropFirst(first).prefix(replayPauseSteps).contains(true)
        }
    }

    /// Clear leaves the live sample clock running. A later handover must
    /// neither replay earlier speech nor trim a new line against old words.
    private func discardReplay() {
        replayVoices.removeAll()
        replayFloor = recentAudio.totalAppended
        matchedReaderAudio.removeAll()
        excludedReaderAudio.removeAll()
        replayWindow = 0..<0
        activeReplayReader = nil
        replaySpeech.removeAll()
        replayDedupeID = nil
        lastFinalHeard = nil
        cutOffHeard = nil
        utteranceFirstHeard.removeAll()
        pendingReplay = []
        pendingReplayDedupe = []
        pendingReplayedLines = []
        pendingReplayFrom = nil
        unheardReplayFrom = nil
        replayedLines = []
        replayDedupe = []
        replayPrefixEnd = nil
        replayUtterance = nil
        replayOwedUntil = nil
    }

    // The replacement can be loading or waiting to pull its first
    // chunk when hiding is switched off. Update any unconsumed replay.
    private func excludeReaderFromReplay() {
        guard let reader = activeReplayReader, !excludedReaderAudio.isEmpty else { return }
        reader.silence(excludedReaderAudio)
        // A cut-off can arrive after the next guest has started, so its
        // receipt time cannot say which words are safe to trim.
        if let id = replayDedupeID, withheldLines.contains(id) {
            replayDedupe = []
            replayPrefixEnd = nil
        }
        if replayOwedUntil != nil {
            let audible = replaySpeech.subtracting(excludedReaderAudio)
            replayOwedUntil = audible.last.map { $0 + 1 - replayOrigin }
        }
    }

    private func replayFromNow() -> ReplayFrom {
        var begin = max(sessionAudioStart, replayFloor)
        var dedupe: [String] = []
        if let heard = lastFinalHeard {
            begin = max(begin, heard.position - Int(Self.replayMarginSeconds * Self.sampleRate))
            dedupe = Self.comparableWords(heard.text)
        }
        return ReplayFrom(
            begin: begin, dedupe: dedupe, dedupeEndedAt: lastFinalHeard?.endedAt,
            dedupeID: lastFinalHeard?.id, speechEnd: lastFinalHeard?.speechEnd,
            firstHeard: utteranceFirstHeard,
            heardAt: lastFinalHeard?.position, cutOff: cutOffHeard
        )
    }

    /// The lines the engine that failed never finished were kept, cut off,
    /// and the replay hears the same speech again: once the replay shows
    /// words, those lines go, so nothing is on screen or saved twice. Only
    /// lines that began inside the replayed audio go; one that began before
    /// it keeps its earlier words. A replay that shows no words before
    /// `replayWordsGraceSeconds` of live audio has passed (see `replaying`)
    /// keeps the lines for good: words after that are the live speech's.
    private func dropLinesTheReplayRewrites() {
        guard !replayedLines.isEmpty else { return }
        let gone = replayedLines
        replayedLines = []
        segments.removeAll { gone.contains($0.id) }
        onCaptionsChanged?()
    }

    static func replayBufferLimit(replaySamples: Int) -> Int {
        let step = Int(sampleRate / 5)
        return (replaySamples + step - 1) / step + AudioFanOut.defaultBufferLimit
    }

    /// The grace counts live audio the engine has taken, not audio that was
    /// queued for it: a slow or still loading model reads the replay late,
    /// and its words must still replace the cut-off lines then. The count
    /// runs when the engine pulls a chunk from the stream returned here.
    /// An engine that reads ahead of its decoding (`reportsDecodeProgress`)
    /// is counted by what it says it has decoded instead: `report` is for
    /// its `setDecodeProgress`, and the pulls then count nothing.
    private func replaying(
        _ replay: [Float], then live: AsyncStream<[Float]>, engineSamples: ArrivalCounter, byDecoding: Bool
    ) -> (audio: AsyncStream<[Float]>, reader: ReplayReader, report: (@Sendable (Int, Int) -> Void)?) {
        let step = Int(Self.sampleRate / 5)
        let (queue, continuation) = AsyncStream<ReplayChunk>.makeStream(
            bufferingPolicy: .bufferingNewest(Self.replayBufferLimit(replaySamples: replay.count)))
        replayTask?.cancel()
        let task = Task {
            var index = 0
            while index < replay.count, !Task.isCancelled {
                let end = min(index + step, replay.count)
                continuation.yield(ReplayChunk(samples: Array(replay[index..<end]), offset: index))
                index = end
            }
            for await chunk in live {
                if Task.isCancelled { break }
                if case .dropped(let lost) = continuation.yield(ReplayChunk(samples: chunk, offset: nil)) {
                    engineSamples.increment(by: -lost.samples.count)
                }
            }
            continuation.finish()
        }
        replayTask = task
        continuation.onTermination = { _ in task.cancel() }
        let reader = ReplayReader(queue.makeAsyncIterator())
        let origin = replayOrigin
        let run = runID
        let grace = Int(Self.replayWordsGraceSeconds * Self.sampleRate)
        reader.setGraceEnd(replay.count + grace)
        let audio = AsyncStream<[Float]>(unfolding: { [weak self] in
            guard let chunk = await reader.next() else { return nil }
            if let offset = chunk.offset {
                return reader.filtered(chunk.samples, at: origin + offset)
            }
            if !byDecoding, reader.takeLive(chunk.samples.count, grace: grace) {
                await self?.endReplayOverlap(run: run)
            }
            return chunk.samples
        })
        guard byDecoding else { return (audio, reader, nil) }
        let replayCount = replay.count
        let report: @Sendable (Int, Int) -> Void = { [weak self] position, tokens in
            guard reader.decodedLive(position - replayCount, grace: grace, tokens: tokens) else { return }
            Task { @MainActor in
                if reader.crossingDue() { self?.endReplayOverlap(run: run) }
            }
        }
        return (audio, reader, report)
    }

    /// Only the replay of the current run may end the overlap check: an
    /// older engine can still be reading its queue after a newer replay
    /// has armed its own lines. A replay line open at that moment ends it
    /// when the line finishes (see `finishCrossedOverlap`).
    private func endReplayOverlap(run: UUID) {
        guard runID == run else { return }
        untimedReplayOpen = false
        // A replay still owed a finished line is the engine's to write, however late: see `endsReplayOverlapAtLiveSpeech`.
        guard replayOwedUntil == nil else { return }
        guard replayUtterance == nil else {
            replayGraceCrossedMidUtterance = true
            return
        }
        replayedLines = []
        replayDedupe = []
    }

    /// With the replay still owed a finished line the overlap does not end at
    /// `replayWordsGraceSeconds`, since the engine may write it later than
    /// that: words that begin after the replayed audio are the live speech's.
    private func endsReplayOverlapAtLiveSpeech(_ token: TranscriptToken) -> Bool {
        guard replayedSamples > 0, let start = token.speechStartSample else { return false }
        return start >= replayedSamples
    }

    /// The grace passed while a replay line was open: once that line is
    /// over, whatever it did not rewrite is the live speech's to keep.
    private func finishCrossedOverlap() {
        guard replayGraceCrossedMidUtterance, replayUtterance == nil else { return }
        replayGraceCrossedMidUtterance = false
        replayedLines = []
        replayDedupe = []
    }

    /// The replay starts before the home computer's last line, so the
    /// phone's first utterance usually begins with the tail of that line
    /// and then carries on with new speech. Returns `text` without the
    /// words that were already shown, or nil when nothing new is left.
    /// Every update of that utterance is trimmed again, so the words
    /// after the overlap are kept as they arrive.
    private func trimmingReplayedWords(_ token: TranscriptToken, cleaned: String) -> String? {
        guard !replayDedupe.isEmpty else { return cleaned }
        if endsReplayOverlapAtLiveSpeech(token) {
            replayUtterance = nil
            replayDedupe = []
            return cleaned
        }
        let raw = cleaned.split(whereSeparator: \.isWhitespace)
        let words = raw.map { $0.trimmingCharacters(in: .punctuationCharacters).lowercased() }
        guard !words.isEmpty else { return cleaned }
        let known = replayDedupe.map { $0.lowercased() }
        let ongoing = replayUtterance == token.utteranceID
        if replayUtterance != nil, !ongoing {
            replayDedupe = []
            replayUtterance = nil
            return cleaned
        }
        var overlap = 0
        for count in stride(from: min(words.count, known.count), through: 1, by: -1)
        where known.suffix(count).elementsEqual(words.prefix(count)) {
            overlap = count
            break
        }
        let wholeLine = overlap == words.count
        let weak = overlap == 1 && known.count > 1
        if overlap == 0 || (weak && !(wholeLine && !token.isFinal) && !ongoing) {
            replayDedupe = []
            replayUtterance = nil
            return cleaned
        }
        replayUtterance = token.utteranceID
        if token.isFinal {
            replayDedupe = []
            replayUtterance = nil
        }
        guard !wholeLine else { return nil }
        return raw[overlap...].joined(separator: " ")
    }

    /// See `homeServerRecheckSeconds`. Goes back to the chosen settings
    /// once the computer answers and nobody is mid-sentence. The quick checks
    /// count from here, with the phone's model ready. None of them switches back
    /// while `replayOwedUntil` is set, since a restart would lose the sentence;
    /// after 12 answers a model that still hasn't written it is not going to.
    private func recheckHomeServer() {
        let ready = homeClock()
        homeServerRecheck?.cancel()
        homeServerRecheck = Task { [weak self] in
            var answered = 0
            var checkStarted: ContinuousClock.Instant?
            while !Task.isCancelled {
                guard let wait = self?.homeServerCheckWait(
                    sinceFallBack: ready.duration(to: self?.homeClock() ?? .now), sinceLastStart: checkStarted?.duration(to: .now), answered: answered
                ) else { return }
                guard let sleep = self?.homeServerCheckSleep else { return }
                if checkStarted != nil || self?.coverDetail != HomeServer.waitingApproval { await sleep(wait) }
                checkStarted = .now
                guard !Task.isCancelled, let self, self.isCoveringForCloud,
                      let chosen = self.coveredSettings, chosen.engine == .homeServer
                else { return }
                guard self.coverCanBeReplaced else { continue }
                let early = self.isHurryingHome(ready.duration(to: self.homeClock()))
                let server = self.probeEngine(for: chosen)
                // Answers this close together would come from the engine's
                // memory of the last one, not from the computer.
                await server.forgetApproval()
                let answer = await server.checkAvailability(languageCode: chosen.languageCode)
                if self.coverDetail == HomeServer.waitingApproval, !Task.isCancelled, self.isCoveringForCloud,
                   let covered = self.coveredSettings, self.engineCacheKey(covered) == self.engineCacheKey(chosen),
                   answer.unavailability?.kind == .homeServerUnreachable {
                    self.coverDetail = answer.unavailability?.detail
                    self.onCaptionsChanged?()
                }
                let waitingFor = self.coverReason.map { EngineUnavailability(kind: $0, detail: self.coverDetail ?? "") }
                if Self.refusedAfterWaiting(waitingFor, answer: answer), !Task.isCancelled, self.isCoveringForCloud,
                   let covered = self.coveredSettings, self.engineCacheKey(covered) == self.engineCacheKey(chosen) {
                    // As when the computer refuses the pairing from the start: the phone's model
                    // carries on, the screen says the pairing was refused, and nothing asks again.
                    self.logEvent(.note("the home computer answers again but refuses the pairing, the phone's model carries on"))
                    self.coverReason = .homeServerRejected
                    self.coverDetail = answer.unavailability?.detail
                    self.homeServerRecheck = nil
                    self.onCaptionsChanged?()
                    return
                }
                guard answer == .available, !Task.isCancelled, self.isCoveringForCloud, self.coverCanBeReplaced else {
                    answered = 0
                    continue
                }
                answered += 1
                if early, self.replayOwedUntil != nil, answered < 12 { continue }
                guard await self.switchBackMomentCame(answeredChecks: answered) else { continue }
                // Read again after the check and the wait: a name or a
                // microphone chosen meanwhile reached `coveredSettings`, not
                // this copy. Another address or model was not the one asked.
                guard let latest = self.coveredSettings, self.engineCacheKey(latest) == self.engineCacheKey(chosen) else {
                    answered = 0
                    continue
                }
                self.logEvent(.note("the home computer answers again, switching back to it"))
                self.homeServerRecheck = nil
                self.homeServerSwitchedBackAt = .now
                await self.switchBack(to: latest)
                return
            }
        }
    }

    /// Captions waited, stopped or on the phone's model, for a home computer that did not
    /// answer, and a later check found it refusing the pairing (the code, or a changed
    /// certificate): from then on only a person can help, as with a pairing refused from the start.
    private static func refusedAfterWaiting(_ waitingFor: EngineUnavailability?, answer: EngineAvailability) -> Bool {
        waitingFor?.kind == .homeServerUnreachable && answer.unavailability?.kind == .homeServerRejected
    }

    private func isHurryingHome(_ sinceFallBack: Duration) -> Bool {
        homeServerFlaps == 0 && sinceFallBack < .seconds(homeServerReturnSeconds)
    }

    /// The quick checks are timed from the start of the one before, so a
    /// computer that is off and takes seconds to give up on doesn't stretch them.
    func homeServerCheckWait(sinceFallBack: Duration, sinceLastStart: Duration?, answered: Int) -> Duration {
        let confirming = homeServerFlaps == 0 && answered > 0 && answered < switchBackAfterAnsweredChecks
        guard isHurryingHome(sinceFallBack) || confirming else { return .seconds(currentHomeServerRecheckSeconds) }
        let apart = Duration.seconds(min(homeServerReturnCheckSeconds, currentHomeServerRecheckSeconds))
        return max(.zero, apart - (sinceLastStart ?? .zero))
    }

    /// See `cloudRecheckSeconds`. Only for a dropped connection: a key or
    /// credit problem needs a person to fix it, not a periodic retry, and
    /// `PhasePresentation` already gives them a way to Settings for those.
    /// Goes back to the cloud once it can be reached again and nobody is
    /// mid-sentence. The quick checks after a network return wait while
    /// `replayOwedUntil` is set, as for the home computer; they last a few
    /// checks, after which a model that hasn't written it is not waited for.
    private func recheckCloud(connectionBack: Bool = false) {
        cloudRecheck?.cancel()
        let hurried = connectionBack ? switchBackAfterAnsweredChecks + 2 : 0
        cloudRecheck = Task { [weak self] in
            var answered = 0
            var soonChecks = hurried
            var atOnce = connectionBack
            while !Task.isCancelled {
                if !atOnce {
                    guard let seconds = soonChecks > 0 ? self?.cloudReturnCheckSeconds : self?.currentCloudRecheckSeconds,
                          let sleep = self?.cloudRecheckSleep
                    else { return }
                    await sleep(seconds)
                }
                atOnce = false
                guard !Task.isCancelled, let self, self.isCoveringForCloud,
                      let chosen = self.coveredSettings, chosen.engine == .cloud
                else { return }
                guard self.coverCanBeReplaced else { continue }
                let early = soonChecks > 0
                if early { soonChecks -= 1 }
                let cloud = self.probeEngine(for: chosen)
                await cloud.forgetApproval()
                guard await cloud.checkAvailability(languageCode: chosen.languageCode) == .available,
                      !Task.isCancelled, self.isCoveringForCloud, self.coverCanBeReplaced
                else {
                    answered = 0
                    continue
                }
                answered += 1
                if early, self.replayOwedUntil != nil { continue }
                guard await self.switchBackMomentCame(answeredChecks: answered) else { continue }
                // Read again after the check and the wait: a name or a
                // microphone chosen meanwhile reached `coveredSettings`, not
                // this copy. Another address or model was not the one asked.
                guard let latest = self.coveredSettings, self.engineCacheKey(latest) == self.engineCacheKey(chosen) else {
                    answered = 0
                    continue
                }
                self.logEvent(.note("the cloud answers again, switching back to it"))
                self.cloudRecheck = nil
                self.cloudSwitchedBackAt = .now
                await self.switchBack(to: latest)
                return
            }
        }
    }

    /// A cover that is listening, or one whose own model has failed: the
    /// phone's model failing for good (a load that runs out of memory)
    /// left captions stopped with the computer or cloud healthy, because
    /// the checks waited for listening and a retry covers again.
    private var coverCanBeReplaced: Bool {
        if case .failed(let failure) = phase {
            return failure.silentInput != .externalOrUnknown && !isRecordingVoice && !systemInterrupted
        }
        return phase == .listening
    }

    /// From a failure, through `retry` rather than `.idle`, which means
    /// stopped on purpose and would skip "captions came back".
    private func switchBack(to chosen: AppSettings) async {
        guard phase.failure?.silentInput != .externalOrUnknown else { return }
        if case .failed = phase {
            isCoveringForCloud = false
            await retry(settings: chosen)
        } else {
            await restart(settings: chosen)
        }
    }

    func canSwitchBack(answeredChecks: Int) -> Bool {
        if isReadingVoice { return false }
        if let engine = currentEngine {
            // Read downstream in order: queued audio can become speech,
            // then a yielded final, while this check is running.
            if let taken = engine.intakeSamples, let fanOut, taken < fanOut.engineSamples.value + replayedSamples { return false }
            if engine.hasUndecodedSpeech || engine.finalsYielded > finalsHandled { return false }
        }
        if phase == .listening, let fanOut, fanOut.delivered > voiceChunksRead { return false }
        if isBetweenSentences { return true }
        guard answeredChecks >= switchBackAfterAnsweredChecks else { return false }
        let lineOpen = stabilizer.segments.last.map { !$0.isCommitted } ?? false
        let breathing = lastSpeechAt.map { now() - $0 >= switchBackBreathSeconds } ?? true
        return !lineOpen && breathing
    }

    /// Now, or at a breath within `switchBackBreathWaitSeconds` once enough
    /// checks allow switching without a quiet moment. Counted in steps, not
    /// by `now()`, which tests may hold still.
    private func switchBackMomentCame(answeredChecks: Int) async -> Bool {
        if canSwitchBack(answeredChecks: answeredChecks) { return true }
        guard answeredChecks >= switchBackAfterAnsweredChecks else { return false }
        for _ in 0..<Int(switchBackBreathWaitSeconds * 10) {
            await switchBackSleep(0.1)
            guard !Task.isCancelled, isCoveringForCloud, coverCanBeReplaced else { return false }
            if canSwitchBack(answeredChecks: answeredChecks) { return true }
        }
        return false
    }

    private var isBetweenSentences: Bool {
        if stabilizer.segments.last.map({ !$0.isCommitted }) ?? false { return false }
        if let lastSpeechAt, now() - lastSpeechAt < homeServerSwitchBackQuietSeconds { return false }
        guard let lastTokenAt = stats.lastTokenAt else { return true }
        return now() - lastTokenAt >= homeServerSwitchBackQuietSeconds
    }

    // MARK: - Downloads and the network

    /// While the phone's built-in recognition captions for a model that
    /// waits for Wi-Fi: that model is being downloaded or loaded behind it.
    public private(set) var waitingModelGettingReady = false
    /// How many times captions went over from the built-in recognition to
    /// the model once it was ready, for the screen to say so.
    public private(set) var builtInHandOvers = 0
    /// How often a ready model looks for its moment to take over.
    public var handOverCheckSeconds: Double = 1
    /// A model that didn't get ready behind the built-in recognition (a
    /// download cut off on Wi-Fi) is tried again this often, besides at
    /// every change of connection.
    public var waitingModelRetrySeconds: Double = 60
    private var waitingModelTask: Task<Void, Never>?
    private var waitingModelRetry: Task<Void, Never>?
    private var waitingModelReady = false
    private var waitingModelLacksRoom = false

    private var coverRestartPending = false

    /// Whether a start that has to download the model first captions with the phone's built-in recognition meanwhile, not after the download.
    public var builtInCoversFirstDownload = false

    public var starterCoversFirstDownload = false

    private var starterCover = false
    private var starterGivenUp = false
    // The starter was given up only because its download was cut off. It is
    // tried again once the connection returns or the person taps Retry, not
    // at every timed retry: each try that fails uses up one of those.
    private var starterCutOff = false
    // The connection came back while a starter start was still running, so
    // the report could not bring the starter back yet: a cut-off that start
    // ends with uses it, once.
    private var connectionBackDuringStarter = false

    private func letCutOffStarterBack() {
        if starterCutOff { starterGivenUp = false }
    }
    // Counts the starter starts running: a connection report then must not begin the
    // chosen model's download beside them, which a starter start would overwrite.
    // A counter, so an obsolete start finishing can't clear a newer one's hold.
    private var starterStarting = 0

    public var coversWithStarter: Bool { isCoveringForCloud && starterCover }

    /// How long the first captions wait for the built-in recognition to say it can run, which may be held by a permission question the person has not answered; past it the model downloads first, as without the cover.
    public var builtInCoverProbeWaitSeconds: Double = 4

    private func builtInAnswerWithinWait(_ engine: any TranscriptionEngine, languageCode: String) async -> EngineAvailability? {
        let (answers, answered) = AsyncStream.makeStream(of: EngineAvailability?.self)
        let seconds = builtInCoverProbeWaitSeconds
        Task { answered.yield(await engine.checkAvailability(languageCode: languageCode)) }
        let timer = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { answered.yield(nil) }
        }
        var iterator = answers.makeAsyncIterator()
        let first = await iterator.next() ?? nil
        timer.cancel()
        return first
    }

    private func refuseDownload(megabytes: Int, allowCellular: Bool) -> Bool {
        switch ModelDownloadGate.decide(network: network?.current, allowCellular: allowCellular) {
        case .proceed:
            return false
        case .waitForWiFi:
            fail(
                .engineUnavailable,
                detail: "\(megabytes) MB to download, waiting for Wi-Fi",
                engineUnavailability: EngineUnavailability(kind: .waitingForWiFi, detail: "cellular or Low Data Mode", downloadMegabytes: megabytes)
            )
        case .offline:
            fail(
                .engineUnavailable,
                detail: "\(megabytes) MB to download, no internet connection",
                engineUnavailability: EngineUnavailability(kind: .modelDownloadFailed, detail: "offline", downloadMegabytes: megabytes, connectionLost: true)
            )
        }
        return true
    }

    /// Starts the first captions on the built-in recognition while the chosen model's download goes on behind it; false where the recognizer can't run here.
    private func coverDownloadWithBuiltIn(_ settings: AppSettings, run: UUID) async -> Bool {
        let probed = BuiltInWhileWaiting.captionSettings(for: settings)
        let answer = await builtInAnswerWithinWait(probeEngine(for: probed), languageCode: probed.languageCode)
        guard runID == run else { return true }
        guard let answer else {
            logEvent(.note("the built-in recognition didn't answer in time (a permission question open?), the model downloads first"))
            return false
        }
        if let why = answer.unavailability {
            logEvent(.note("the built-in recognition can't caption while the model downloads: \(why.kind.rawValue)"))
            return false
        }
        logEvent(.note("the built-in recognition captions while the model downloads"))
        // Read again after the probe: a switch changed meanwhile (sound
        // alerts, a word, the input) reached `activeSettings`, not the copy
        // this start was handed, and neither the cover nor the model it
        // hands over to may go back to the old one.
        let latest = activeSettings ?? settings
        tearDownSession()
        coverRestartPending = true
        nextStartCoversCloud = true
        coverReason = .waitingForWiFi
        coveredSettings = latest
        await start(settings: BuiltInWhileWaiting.captionSettings(for: latest))
        getWaitingModelReadyIfAllowed()
        return true
    }

    /// Where the built-in recognition can't caption, the small Base model downloads first and writes the first captions through the same cover; the chosen model downloads behind it and takes over at a pause. A Base that can't get ready leaves the chosen model's own download first, as before. False where there is no starter.
    private func coverDownloadWithStarter(_ settings: AppSettings, chosenLeftMegabytes: Int, chosenNeedsMegabytes: Int, run: UUID) async -> Bool {
        guard let probed = StarterModel.settingsFor(activeSettings ?? settings) else { return false }
        let probe = probeEngine(for: probed)
        // Back after a cut-off: the chosen model went on downloading in the
        // starter's place meanwhile, and may now be the nearer of the two.
        if starterCutOff {
            let starterLeft = await probe.pendingDownloadMegabytes()
            guard runID == run else { return true }
            if StarterModel.chosenIsFurtherAlong(chosenLeftMegabytes: chosenLeftMegabytes, starterLeftMegabytes: starterLeft) {
                logEvent(.note("the chosen model has no more left to download than the starter, the chosen model downloads first"))
                return false
            }
        }
        let starterNeeds = await probe.pendingInstallMegabytes()
        guard runID == run else { return true }
        // Read again after the probe: a switch changed meanwhile reached
        // `activeSettings`, not the copy this start was handed.
        let latest = activeSettings ?? settings
        guard let starter = StarterModel.settingsFor(latest) else { return false }
        if starterNeeds != nil, !latest.allowCellularModelDownload, approvedCellularVariant == latest.whisperModelVariant { return false }
        if storageShortfall(forDownloadOf: (starterNeeds ?? 0) + chosenNeedsMegabytes) != nil {
            logEvent(.note("no room for both the starter and the chosen model, the chosen model downloads first"))
            return false
        }
        logEvent(.note("the Base starter model captions while the chosen model downloads"))
        tearDownSession()
        coverRestartPending = true
        nextStartCoversCloud = true
        coverReason = .waitingForWiFi
        coveredSettings = latest
        starterCover = true
        starterStarting += 1
        await start(settings: starter)
        starterStarting -= 1
        guard coversWithStarter else { return true }
        if let why = phase.failure, why.engineUnavailability != nil {
            logEvent(.note("the Base starter model didn't get ready, the chosen model downloads first: \(why.detail)"))
            cancelScheduledRetry()
            let fallback = coveredSettings ?? latest
            let canDownload = ModelDownloadGate.decide(network: network?.current, allowCellular: allowsCellularDownload(for: fallback)) == .proceed
            let connectionBack = connectionBackDuringStarter
            connectionBackDuringStarter = false
            // Only a download refused or stopped for want of a connection
            // waits for one; any other failure gives the starter up. A
            // cut-off is kept while it waits too, so the two downloads'
            // remaining sizes are compared when the connection returns.
            let cutOff = StarterModel.wasOnlyCutOff(why.engineUnavailability)
            if StarterModel.waitsForConnection(why.engineUnavailability, canDownloadNow: canDownload) {
                if cutOff { starterCutOff = true }
            } else {
                starterCutOff = cutOff
                starterGivenUp = !(cutOff && connectionBack)
            }
            starterCover = false
            tearDownSession()
            phase = .idle
            await start(settings: fallback)
            return true
        }
        connectionBackDuringStarter = false
        getWaitingModelReadyIfAllowed()
        return true
    }

    /// "Captions now with the phone's built-in recognition": while her
    /// model waits for Wi-Fi, Apple's recognizer captions on the phone
    /// alone, through the same cover as for the cloud. Her settings stay
    /// the ones covered, and the model takes over once it has downloaded
    /// (see `BuiltInWhileWaiting`). The recognizer is asked first, so one
    /// that can't run here leaves captions waiting as they were, sounds
    /// still listened for, instead of a failure about an engine she never
    /// chose.
    public func captionWithBuiltInWhileWaiting(settings: AppSettings? = nil) async {
        guard isWaitingForWiFi, let waiting = phase.failure, !isRecordingVoice, !isTranscribingRecording,
              let chosen = settings ?? activeSettings, chosen.engine == .whisperKit
        else { return }
        let revision = profileRevision
        let builtInSettings = BuiltInWhileWaiting.captionSettings(for: chosen)
        let answer = await probeEngine(for: builtInSettings).checkAvailability(languageCode: builtInSettings.languageCode)
        guard phase == .failed(waiting) else { return }
        if let why = answer.unavailability {
            logEvent(.note("the built-in recognition can't caption while the model waits: \(why.kind.rawValue)"))
            return
        }
        logEvent(.note("the built-in recognition captions while the model waits for Wi-Fi"))
        nextStartCoversCloud = true
        coverReason = .waitingForWiFi
        coveredSettings = updatingProfiles(in: chosen, since: revision)
        await start(settings: updatingProfiles(in: builtInSettings, since: revision))
        getWaitingModelReadyIfAllowed()
    }

    /// See `captionWithBuiltInWhileWaiting`: the model is downloaded and
    /// loaded behind the built-in recognition as soon as the connection
    /// allows. It counts as the engine being prepared, so a start of the
    /// phone's model meanwhile waits for it instead of preparing the same
    /// engine twice, and a recording being transcribed stops its download.
    private func getWaitingModelReadyIfAllowed(on conditions: NetworkConditions? = nil) {
        guard isCoveringForCloud, coverReason == .waitingForWiFi, phase != .idle,
              waitingModelTask == nil, !waitingModelReady, !isPreparingEngine, starterStarting == 0, !isTranscribingRecording,
              let chosen = coveredSettings
        else { return }
        let allowCellular = allowsCellularDownload(for: chosen)
        guard ModelDownloadGate.decide(network: conditions ?? network?.current, allowCellular: allowCellular) == .proceed else { return }
        waitingModelRetry?.cancel()
        waitingModelRetry = nil
        let engine = probeEngine(for: chosen)
        let key = engineCacheKey(chosen)
        isPreparingEngine = true
        let preparation = UUID()
        preparing = (chosen.whisperModelVariant, engine, preparation)
        waitingModelGettingReady = true
        logEvent(.note("the waiting model gets ready behind the built-in recognition"))
        let report: @Sendable (EnginePreparationProgress) -> Void = { [weak self] progress in
            Task { @MainActor [weak self] in _ = self?.showToWaitingStart(progress, from: preparation) }
        }
        waitingModelTask = Task { [weak self] in
            // The room it needs, checked as a start checks it: a phone too
            // full for the model doesn't begin a download that can't finish.
            if let megabytes = await engine.pendingDownloadMegabytes() {
                let needed = await engine.pendingInstallMegabytes() ?? megabytes
                if let missing = self?.storageShortfall(forDownloadOf: needed) {
                    self?.storageNeededMegabytes = needed
                    let why = EngineUnavailability(kind: .notEnoughStorage, detail: "checked before download", downloadMegabytes: megabytes, missingMegabytes: missing)
                    await self?.waitingModelPrepared(.unavailable(why), engine: engine, key: key)
                    return
                }
            }
            // Asked again after the awaits above: a Stop, or cellular
            // downloads turned off, meanwhile reached the pipeline but not
            // the `allowCellular` this task was started with.
            guard !Task.isCancelled else {
                await self?.waitingModelPrepared(.unavailable(.modelDownloadFailed, "stopped before the download began"), engine: engine, key: key)
                return
            }
            if let self {
                let live = self.liveCellularPermission(fallback: allowCellular)
                guard ModelDownloadGate.decide(network: self.network?.current, allowCellular: live) == .proceed else {
                    await self.waitingModelPrepared(.unavailable(.waitingForWiFi, "cellular downloads were turned off before the download began"), engine: engine, key: key)
                    return
                }
                await engine.setCellularDownloadAllowed(live)
                let latest = self.liveCellularPermission(fallback: live)
                if latest != live { await engine.setCellularDownloadAllowed(latest) }
                guard !Task.isCancelled else {
                    await self.waitingModelPrepared(.unavailable(.modelDownloadFailed, "stopped before the download began"), engine: engine, key: key)
                    return
                }
            }
            let availability = await engine.prepare(languageCode: chosen.languageCode, progress: report)
            await self?.waitingModelPrepared(availability, engine: engine, key: key)
        }
    }

    private func liveCellularPermission(fallback: Bool) -> Bool {
        guard let covered = coveredSettings else { return fallback }
        return allowsCellularDownload(for: covered)
    }

    private func waitingModelPrepared(_ availability: EngineAvailability, engine: any TranscriptionEngine, key: String) async {
        isPreparingEngine = false
        preparing = nil
        let waiters = preparationWaiters.values
        preparationWaiters = [:]
        waiters.forEach { $0.resume() }
        waitingModelGettingReady = false
        guard !Task.isCancelled else { return }
        guard isCoveringForCloud, coverReason == .waitingForWiFi, let chosen = coveredSettings, engineCacheKey(chosen) == key else {
            waitingModelTask = nil
            return
        }
        if let why = availability.unavailability {
            waitingModelTask = nil
            logEvent(.note("the waiting model didn't get ready, the built-in recognition carries on: \(why.detail)"))
            // Retrying on a timer can't free up space: a return to the app
            // tries again once there is room (`appDidBecomeActive`).
            waitingModelLacksRoom = why.kind == .notEnoughStorage
            if !waitingModelLacksRoom { retryWaitingModelLater() }
            return
        }
        approvedCellularVariant = nil
        // A recording being transcribed loads a model of its own and waited
        // for this load to end, so that two are never in memory at once:
        // kept, this one stayed loaded beside it. It loads again, from the
        // phone now, once the recording is done.
        if isTranscribingRecording {
            waitingModelTask = nil
            logEvent(.note("the waiting model is let go while a recording is transcribed"))
            return
        }
        waitingModelReady = true
        engineCache[key] = engine
        logEvent(.note("the waiting model is ready"))
        await handOverWhenTheMomentComes(key: key)
    }

    /// A model ready behind the built-in recognition takes over at the
    /// next pause in the speech, as the home computer does when it answers
    /// again, or at once if the built-in itself stopped. Not while captions
    /// are paused or starting: a resume then starts the model directly.
    private func handOverWhenTheMomentComes(key: String) async {
        while !Task.isCancelled {
            guard isCoveringForCloud, coverReason == .waitingForWiFi, coveredSettings.map({ engineCacheKey($0) }) == key else { return }
            let decision = BuiltInWhileWaiting.handOver(modelReady: waitingModelReady, phase: phase, microphoneHeldElsewhere: isRecordingVoice || systemInterrupted)
            var moment = decision == .now
            if decision == .atNextPause {
                moment = await switchBackMomentCame(answeredChecks: switchBackAfterAnsweredChecks)
            }
            // Read again after the wait: a name or a word added meanwhile
            // reached `coveredSettings`, not a copy taken before it.
            if moment, coverCanBeReplaced, pendingModelChange?.run != runID, !Task.isCancelled, isCoveringForCloud,
               let latest = coveredSettings, engineCacheKey(latest) == key {
                waitingModelTask = nil
                logEvent(.note("the model is ready, captions go over to it from the built-in recognition"))
                restartCount += 1
                await switchBack(to: latest)
                if phase.isListening, activeEngineKind == latest.engine { builtInHandOvers += 1 }
                return
            }
            await switchBackSleep(handOverCheckSeconds)
        }
    }

    private func retryWaitingModelLater() {
        waitingModelRetry?.cancel()
        let seconds = waitingModelRetrySeconds
        waitingModelRetry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.waitingModelRetry = nil
            self.getWaitingModelReadyIfAllowed()
        }
    }

    private func endWaitingModel() {
        if waitingModelTask != nil, waitingModelGettingReady, let preparing {
            let abandoned = preparing.engine
            Task { await abandoned.cancelDownload() }
        }
        waitingModelTask?.cancel()
        waitingModelTask = nil
        waitingModelRetry?.cancel()
        waitingModelRetry = nil
        waitingModelReady = false
        waitingModelLacksRoom = false
    }

    private var downloadingSettings: AppSettings? {
        if starterCover, starterStarting > 0, waitingModelTask == nil { return activeSettings }
        return coveredSettings ?? activeSettings
    }

    public func approveCellularDownload() async {
        let covering = phase != .idle && isCoveringForCloud && coverReason == .waitingForWiFi && !waitingModelReady
        guard isWaitingForWiFi || covering, let chosen = downloadingSettings, chosen.engine == .whisperKit else { return }
        approvedCellularVariant = chosen.whisperModelVariant
        getWaitingModelReadyIfAllowed()
        guard isWaitingForWiFi else { return }
        await retry()
    }

    /// The Settings switch for downloading over cellular changed.
    public func setAllowCellularModelDownload(_ allowed: Bool) async {
        if !allowed { approvedCellularVariant = nil }
        activeSettings?.allowCellularModelDownload = allowed
        coveredSettings?.allowCellularModelDownload = allowed
        if !allowed { await stopDownloadOnMobileData(network?.current, because: "mobile data was turned off") }
        getWaitingModelReadyIfAllowed()
        guard allowed, isWaitingForWiFi else { return }
        await retry()
    }

    private func stopDownloadOnMobileData(_ conditions: NetworkConditions?, because reason: String) async {
        guard isPreparingEngine, let running = preparing?.engine,
              ModelDownloadGate.decide(network: conditions, allowCellular: allowsCellularDownload) == .waitForWiFi else { return }
        logEvent(.note("\(reason), the download in progress stops"))
        await running.cancelDownload()
    }

    /// The app is back on screen. If the model was waiting for room on the
    /// phone and there is room now (she freed some up in the Settings
    /// app), the download starts without anyone having to tap.
    public func appDidBecomeActive() async {
        if waitingModelLacksRoom, isCoveringForCloud, coverReason == .waitingForWiFi {
            if let megabytes = storageNeededMegabytes, storageShortfall(forDownloadOf: megabytes) != nil { return }
            waitingModelLacksRoom = false
            getWaitingModelReadyIfAllowed()
            return
        }
        guard let why = phase.failure?.engineUnavailability,
              why.kind == .notEnoughStorage,
              !phase.isTransitioning
        else { return }
        if let megabytes = storageNeededMegabytes ?? why.downloadMegabytes, storageShortfall(forDownloadOf: megabytes) != nil {
            return
        }
        await retry()
    }

    private func storageShortfall(forDownloadOf megabytes: Int) -> Int? {
        StorageSpaceGate.shortfallMegabytes(downloadMegabytes: megabytes, availableBytes: availableStorageBytes?())
    }

    private var isWaitingForWiFi: Bool {
        phase.failure?.engineUnavailability?.kind == .waitingForWiFi
    }

    /// A download that was waiting for Wi-Fi, or failed for want of a
    /// connection, starts as soon as the connection allows it, without
    /// waiting out the retry timer. So do captions from the cloud or the
    /// home computer that stopped when the internet went: the timer gives
    /// up after about half a minute, and a router takes longer to restart.
    /// Not during a phone call, which holds the microphone: the call's end
    /// starts a fresh set of attempts instead.
    private func networkConditionsChanged(_ conditions: NetworkConditions) {
        let allowCellular = allowsCellularDownload
        let previous = lastNetwork
        lastNetwork = conditions
        let couldDownload = previous.map { ModelDownloadGate.canRetryDownload(on: $0, allowCellular: allowCellular) } ?? false
        if !couldDownload, ModelDownloadGate.canRetryDownload(on: conditions, allowCellular: allowCellular) {
            if starterStarting > 0 { connectionBackDuringStarter = true }
            letCutOffStarterBack()
        }
        if previous != conditions, !allowCellular, isPreparingEngine {
            Task { [weak self] in await self?.stopDownloadOnMobileData(conditions, because: "the connection went to mobile data") }
        }
        getWaitingModelReadyIfAllowed(on: conditions)
        if conditions.isConnected {
            if let previous, previous != conditions, activeEngineKind == .cloud, phase.isListening {
                lastCloudNetworkReturn = now()
            }
            connectionReports += 1
            if cloudRecheck != nil, cloudFlaps == 0 { recheckCloud(connectionBack: true) }
        }
        guard networkRetryTask == nil, !systemInterrupted, let kind = phase.failure?.engineUnavailability?.kind else { return }
        let returned: Bool
        switch kind {
        case .waitingForWiFi, .modelDownloadFailed:
            let wasUsable = previous.map { ModelDownloadGate.canRetryDownload(on: $0, allowCellular: allowCellular) } ?? false
            returned = !wasUsable && ModelDownloadGate.canRetryDownload(on: conditions, allowCellular: allowCellular)
        case .noInternet where homeServerRecheck != nil && activeSettings?.engine == .cloud:
            returned = false
        case .noInternet, .homeServerUnreachable:
            returned = conditions.isConnected
        default:
            returned = false
        }
        guard returned else {
            // The cloud wait has no retry of its own on a connection
            // change, and its checks may be minutes apart by now.
            if conditions.isConnected { cutWaitShort() }
            return
        }
        if isDownloadWait(kind), !networkReturnReset.allows(at: returnClock()) {
            deferNetworkReturn()
            return
        }
        recovery.reset()
        startNetworkRetry()
    }

    private func isDownloadWait(_ kind: EngineUnavailability.Kind) -> Bool {
        kind == .waitingForWiFi || kind == .modelDownloadFailed
    }

    private func deferNetworkReturn() {
        deferredNetworkReturn?.cancel()
        deferredNetworkReturn = Task { [weak self] in
            while let self, !Task.isCancelled {
                let left = networkReturnReset.waitLeft(at: returnClock())
                if left <= 0 { break }
                await networkReturnSleep(left)
            }
            guard !Task.isCancelled, let self else { return }
            deferredNetworkReturn = nil
            guard networkRetryTask == nil, !systemInterrupted,
                  let kind = phase.failure?.engineUnavailability?.kind, isDownloadWait(kind),
                  let network = lastNetwork,
                  ModelDownloadGate.canRetryDownload(on: network, allowCellular: allowsCellularDownload),
                  networkReturnReset.allows(at: returnClock())
            else { return }
            recovery.reset()
            startNetworkRetry()
        }
    }

    private var allowsCellularDownload: Bool {
        guard let downloadingSettings else { return false }
        return allowsCellularDownload(for: downloadingSettings)
    }

    private func startNetworkRetry() {
        let failedRun = runID
        networkRetryTask = Task { [weak self] in
            guard let self else { return }
            defer { self.networkRetryTask = nil }
            guard runID == failedRun, !systemInterrupted, phase.failure?.silentInput == nil else { return }
            await retry()
        }
    }

    // MARK: - Automatic recovery

    /// Tells the pipeline a phone call (or another app) took or released
    /// the audio session. While it's held no retry runs; when it's
    /// released a failed pipeline gets a fresh set of attempts, except
    /// that a silent built-in mic can only resume an already booked retry.
    public func systemInterruptionChanged(active: Bool) {
        if active != systemInterrupted {
            // Even a call that ends between two ticks breaks a run of zeros.
            if active { audioWatchdog.reset() }
            logEvent(.phoneCall(began: active))
        }
        systemInterrupted = active
        if active {
            if unplugTicket != nil { unplugTicket = UUID() }
            if voiceGate.isEnabled {
                if !voiceChecks.isEmpty { releaseVoiceChecks(at: now(), ending: true) }
                let boundary = liveSamples
                // A recognizer may continue the same sentence after a
                // call. Only the words already verified stay public.
                let visible = shownThrough.mapValues { _ in boundary }
                resetVoiceChecks(at: boundary)
                shownThrough = visible
            }
            cancelScheduledRetry(keepAttempt: phase.failure?.silentInput == .builtIn)
            stopListeningForSounds()
        } else if (soundsOnlyChosen || soundsOnlyAskedDuringCall), !isListeningForSoundsOnly {
            Task { [weak self] in
                guard let self, !systemInterrupted, !isListeningForSoundsOnly, !soundsOnlyOpening.contains(runID) else { return }
                if soundsOnlyAskedDuringCall {
                    soundsOnlyAskedDuringCall = false
                    await listenForSoundsOnly(retrying: true)
                } else if soundsOnlyChosen {
                    await listenForSoundsOnly(retrying: true)
                }
            }
        } else if phase.failure?.silentInput == .externalOrUnknown, unplugTicket != nil {
            checkReplacement()
        } else if phase.failure?.silentInput == .builtIn, let pending = scheduledRetry, retryTask == nil {
            startRetryTimer(after: max(0, pending.at - now()))
        } else if let failure = phase.failure, failure.silentInput == nil {
            recovery.reset()
            scheduleAutoRecovery(for: failure)
            // Wi-Fi that came back during the call was passed over, and
            // waiting for Wi-Fi has no timer to try again: captions stayed
            // stopped on a connection that could take the download.
            if isWaitingForWiFi, networkRetryTask == nil, let network = lastNetwork,
               ModelDownloadGate.canRetryDownload(on: network, allowCellular: allowsCellularDownload) {
                startNetworkRetry()
            }
        }
    }

    private func scheduleAutoRecovery(for failure: PipelineFailure) {
        if let since = listeningSince, now() - since >= recovery.healthyListeningSeconds {
            recovery.reset()
            resetMicrophoneChangeRetries()
        }
        listeningSince = nil
        cancelScheduledRetry()
        guard !systemInterrupted, failure.silentInput != .externalOrUnknown else { return }
        guard failure.engineUnavailability?.detail != HomeServer.waitingApproval,
              let delay = recovery.nextDelay(for: failure) else {
            coverOnceRetriesRunOut(after: failure)
            let kind = failure.engineUnavailability?.kind
            let phoneWrites = activeSettings.map { PhoneModelLanguage.anyModelWrites($0.spokenLanguage) } ?? true
            let waitsForCloud = (kind == .noInternet || (kind == .temporarilyUnavailable && !phoneWrites)) && waitForCloud(after: failure)
            if waitForHomeServer(after: failure) || waitsForCloud || comesBackWithoutTimer(failure) {
                listenForSoundsMeanwhile(after: failure)
            }
            return
        }

        scheduledRetry = ScheduledRetry(at: now() + delay, attempt: recovery.attempts)
        logEvent(.retryScheduled(attempt: recovery.attempts, afterSeconds: delay))
        startRetryTimer(after: delay)
        listenForSoundsMeanwhile(after: failure)
    }

    private func startRetryTimer(after delay: TimeInterval) {
        let token = UUID()
        retryToken = token
        let sleep = retrySleep
        retryTask = Task { [weak self] in
            await sleep(delay)
            guard let self, !Task.isCancelled, self.retryToken == token, case .failed = self.phase else { return }
            // Detach from this task before retrying: `retry` cancels any
            // scheduled retry, and cancelling the task it's running on
            // would cancel the model download it's about to start.
            self.retryTask = nil
            self.retryToken = nil
            self.scheduledRetry = nil
            await self.retry()
        }
    }

    /// Sound alerts switched off give the classifier nothing to hear: it
    /// ran all through the captions for nothing but the near-miss count.
    /// The switch is read for every chunk, so turning alerts on in the
    /// middle of a session gives it the sound again (after a gap marker,
    /// see `SoundAlertGate`).
    private func whileSoundAlertsAreOn(_ audio: AsyncStream<[Float]>, soundsRun: UUID? = nil) -> AsyncStream<[Float]> {
        let (filtered, continuation) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .bufferingNewest(AudioFanOut.defaultBufferLimit))
        let task = Task { [weak self] in
            var gate = SoundAlertGate()
            for await chunk in audio {
                guard let self else { break }
                if let soundsRun {
                    guard self.runID == soundsRun, self.isListeningForSoundsOnly, !Task.isCancelled else { break }
                    self.soundsOnlyChunksArrived += 1
                    self.soundsOnlyWatchdog.heard(chunk, systemInterrupted: self.systemInterrupted || self.audio.isRecoveringSession)
                    if self.soundsOnlyMicrophoneSilent != self.soundsOnlyWatchdog.isSilent {
                        self.soundsOnlyMicrophoneSilent = self.soundsOnlyWatchdog.isSilent
                    }
                }
                for passed in gate.pass(chunk, alertsOn: self.soundPolicy.preferences.isEnabled) {
                    continuation.yield(passed)
                }
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return filtered
    }

    /// Captions stopped because their engine can't run for now (the home
    /// computer asleep, the cloud down, a model download being retried)
    /// used to take sound alerts down with them: the microphone stayed off
    /// until captions came back, all night with the computer off, and
    /// nothing said so. While a retry or the wait for the computer is lined
    /// up it stays on for sounds alone. Not for a microphone that failed,
    /// nor during a call, which has it.
    private func listenForSoundsMeanwhile(after failure: PipelineFailure, retrying: Bool = false) {
        stopListeningForSounds()
        guard failure.kind == .engineUnavailable, !systemInterrupted, !isRecordingVoice,
              soundDetector != nil, soundPolicy.preferences.isEnabled
        else { return }
        if !retrying {
            soundsOnlyRetryTask?.cancel()
            soundsOnlyRetryTask = nil
            soundsOnlyAttempts = 0
            soundsOnlySince = nil
        }
        guard let source = try? audio.startCapture() else { return retrySoundsOnly() }
        soundsOnlyStoppedByItself = false
        beginSoundsOnly(from: source)
    }

    private func beginSoundsOnly(from source: AsyncStream<[Float]>) {
        guard let soundDetector else { return }
        let run = runID
        soundsOnlyChunksArrived = 0
        soundsOnlyWatchdog = audioWatchdog.checking(everySeconds: AudioStallWatchdog.soundsOnlyTickSeconds)
        let fan = AudioFanOut(source: source, count: 1)
        fanOut = fan
        isListeningForSoundsOnly = true
        soundsOnlySince = now()
        stats.soundDetectionRunning = true
        watchForSilentMicrophone(run: run)
        let readings = soundDetector.readings(audio: whileSoundAlertsAreOn(fan.outputs[0], soundsRun: run), availability: soundAvailabilityReporter())
        let token = soundDetectorToken
        audio.onCaptureLost = { [weak self] in
            guard let self, self.soundDetectorToken == token else { return }
            self.soundsOnlyCaptureLost(run: run)
        }
        soundTask = Task { [weak self] in
            for await reading in readings {
                guard let self, self.runID == run else { return }
                self.handle(soundReading: reading)
            }
            // Stopped on purpose, the stop already said so; a task stopped
            // for a voice sample woke late enough to call the next one's
            // sounds off.
            guard let self, self.runID == run, !Task.isCancelled else { return }
            self.stats.soundDetectionRunning = false
        }
    }

    /// The same stall watch captions have, checking every two seconds instead
    /// of four times a second (the phone is awake all night for it; the time
    /// to notice a dead microphone stays the same). Nothing else listens in
    /// sounds-only, and the microphone can die without a word (the audio
    /// system starting over, a headset gone): a night of sound alerts then
    /// went on "listening" to nothing. A stall takes the path of a lost
    /// capture (`soundsOnlyCaptureLost`): start once more, and when that
    /// does not hold either, end sounds-only so the screen says so. The
    /// "sound alerts not working" report is about the classifier failing,
    /// not the microphone, so it is not the one to use here.
    private func watchForSilentMicrophone(run: UUID) {
        soundsOnlyWatchTask?.cancel()
        let tick = soundsOnlyWatchdog.tickSeconds
        let sleep = soundsOnlyWatchSleep
        soundsOnlyWatchTask = Task { [weak self] in
            while !Task.isCancelled {
                await sleep(tick)
                guard let self, !Task.isCancelled, self.runID == run, self.isListeningForSoundsOnly else { return }
                let interrupted = self.systemInterrupted || self.audio.isRecoveringSession
                if interrupted { self.soundsOnlyMicrophoneSilent = false }
                if self.soundsOnlyWatchdog.tick(chunksReceived: self.fanOut?.delivered ?? 0, systemInterrupted: interrupted) {
                    self.soundsOnlyCaptureLost(run: run)
                }
            }
        }
    }

    /// For the night: captions stop and the speech model is let go, while
    /// the microphone and the sound classifier go on, so a smoke alarm is
    /// still heard and iOS has a smaller app to end when memory runs short.
    /// A manual choice also stops a pending caption start or a failed attempt.
    /// Starting captions again (or stopping) ends it.
    /// `broughtBack`: the night choice coming back after iOS ended the app,
    /// not a tap. A microphone that will not open is then tried again like
    /// any coming back, and running out of tries stops the sounds by
    /// themselves (`soundsOnlyStoppedByItself`) instead of leaving nothing
    /// chosen. `settings` are the live ones, for a pipeline that never
    /// started in this run: without them the sounds went by the app's
    /// default sound settings and microphone, not the person's.
    /// `forRecording`: nobody asked for it on a screen that should now close.
    public func listenForSoundsOnly(settings: AppSettings? = nil, broughtBack: Bool = false, forRecording: Bool = false) async {
        if activeSettings == nil, let settings {
            activeSettings = settings
            soundPolicy.preferences = settings.soundAlerts
        }
        await openSoundsOnly(answering: !broughtBack && !forRecording, retrying: broughtBack)
    }

    private func openSoundsOnly(answering: Bool, retrying: Bool = false) async {
        guard !soundsOnlyOpening.contains(runID) else { return }
        if answering {
            guard !isRecordingVoice, soundDetector != nil, soundPolicy.preferences.isEnabled else { return }
            if phase.isTransitioning || phase.failure != nil {
                // Stop clears pending requests. Register this tap after retiring the caption run.
                stop()
            } else {
                // Supersede even a caption start already queued by a finished file.
                stopCount += 1
                retryAfterTranscription = nil
            }
        }
        soundsOnlyAttempts = 0
        if answering {
            soundsOnlyRequestPending = true
            // A recording already has the microphone. Keep it running when the person takes over.
            if soundsOnlyChosen && isListeningForSoundsOnly && !systemInterrupted {
                answerPendingSoundsOnlyRequest()
                return
            }
        }
        await listenForSoundsOnly(retrying: retrying, asked: true)
    }

    private func answerPendingSoundsOnlyRequest() {
        guard soundsOnlyRequestPending else { return }
        if isListeningForSoundsOnly || phase.failure?.soundsOnlyRetry != nil {
            soundsOnlyRequestPending = false
            soundsOnlyStarts += 1
        } else if !soundsOnlyChosen, !soundsOnlyAskedDuringCall {
            soundsOnlyRequestPending = false
        }
    }

    /// `retrying` is a start by itself after the microphone stopped or a
    /// call ended: it keeps the count of attempts and, when it still cannot
    /// open the microphone, backs off instead of giving up at once.
    /// `asked`: someone or the first opening asked now, so a call under way
    /// is waited out.
    private func listenForSoundsOnly(retrying: Bool, asked: Bool = false) async {
        defer { answerPendingSoundsOnlyRequest() }
        switch phase {
        case .listening, .paused, .idle: break
        default: return
        }
        guard !isRecordingVoice, soundDetector != nil, soundPolicy.preferences.isEnabled else { return }
        guard !systemInterrupted else {
            if asked { soundsOnlyAskedDuringCall = true }
            return
        }
        audio.onInputsChanged = { [weak self] in self?.inputsChanged() }
        let wasListening = phase.isListening
        stopListeningForSounds()
        cancelScheduledRetry()
        tearDownSession()
        engineCache.removeAll()
        if wasListening {
            listeningSince = nil
            phase = .paused
        }
        soundsOnlyChosen = true
        let run = runID
        soundsOnlyOpening.append(run)
        defer { if let at = soundsOnlyOpening.firstIndex(of: run) { soundsOnlyOpening.remove(at: at) } }
        var source = try? audio.startCapture()
        if source == nil {
            let permission = await audio.requestPermission()
            guard runID == run, soundPolicy.preferences.isEnabled, !systemInterrupted, !isRecordingVoice else { return }
            guard permission == .granted else {
                soundsOnlyFailedToStart(run: run, retrying: retrying, permissionDenied: true)
                return
            }
            let preferredInput = activeSettings?.preferredInputUID ?? audio.selectedInputUID
            let prepared = (try? await audio.prepareSession(preferredInputUID: preferredInput)) != nil
            guard runID == run, soundPolicy.preferences.isEnabled, !systemInterrupted, !isRecordingVoice else {
                if runID == run { releaseAudioSession() } else { releaseSessionOfStoppedStart() }
                return
            }
            guard prepared else {
                // Selecting the microphone can throw after activation. A retry
                // must prepare it again. Giving up already releases the session.
                soundsOnlyFailedToStart(run: run, retrying: retrying)
                if runID == run, !soundsOnlyStoppedByItself { releaseAudioSession() }
                return
            }
            source = try? audio.startCapture()
            if source == nil {
                soundsOnlyFailedToStart(run: run, retrying: retrying)
                if runID == run, !soundsOnlyChosen { releaseSessionOfStoppedStart() }
                return
            }
        }
        guard let source else { return }
        beginSoundsOnly(from: source)
        // An automatic retry has no caller in the view model to recheck
        // stopped notices, and opening the microphone leaves the phase alone.
        if retrying, !asked { onSoundAlertsAvailabilityChange?() }
    }

    /// Sounds-only that could not get the microphone (no permission, a
    /// session the phone refused) is not on: left chosen, the battery watch
    /// and the listening record counted a silent night as listened to. Kept
    /// chosen during a call, whose end starts it again. Coming back by
    /// itself, a refusal that is not a missing permission is tried again
    /// after a wait (`retrySoundsOnly`): the phone app can hold the
    /// microphone a moment after a call.
    private func soundsOnlyFailedToStart(run: UUID, retrying: Bool, permissionDenied: Bool = false) {
        guard runID == run, !systemInterrupted else { return }
        if permissionDenied {
            fail(.microphonePermissionDenied, detail: "AVAudioApplication record permission denied (sounds only)")
            return
        }
        if retrying {
            retrySoundsOnly()
            return
        }
        soundsOnlyChosen = false
        soundsOnlyStoppedByItself = retrying
        onPhaseChange?(phase)
    }

    /// A microphone the phone gave up setting up again took the sound
    /// alerts with it, while the screen still said they were on: nothing
    /// else was listening for the loss, since captions were not running.
    /// Capture starts again after waits that grow (`soundsOnlyRetrySeconds`,
    /// about ten minutes in all); when none holds, sounds-only ends and
    /// `soundsOnlyStoppedByItself` says so, for the screen and the away
    /// notice, instead of a loop of failing starts or a silent night.
    private func soundsOnlyCaptureLost(run: UUID) {
        guard runID == run, isListeningForSoundsOnly, !systemInterrupted else { return }
        stats.audioStalls += 1
        logEvent(.microphoneStalled)
        stopListeningForSounds()
        retrySoundsOnly()
    }

    private func retrySoundsOnly() {
        let chosen = soundsOnlyChosen
        guard !systemInterrupted, soundPolicy.preferences.isEnabled,
              chosen || phase.failure?.kind == .engineUnavailable else { return }
        if let since = soundsOnlySince, now() - since >= Self.soundsOnlyHealthySeconds { soundsOnlyAttempts = 0 }
        soundsOnlySince = nil
        guard soundsOnlyAttempts < Self.soundsOnlyRetrySeconds.count else {
            logEvent(.note("sounds only: the microphone did not come back, sound alerts stopped"))
            soundsOnlyChosen = false
            soundsOnlyStoppedByItself = true
            if phase == .paused { releaseAudioSession() } else { releaseSessionOfStoppedStart() }
            onPhaseChange?(phase)
            return
        }
        let wait = Self.soundsOnlyRetrySeconds[soundsOnlyAttempts]
        soundsOnlyAttempts += 1
        soundsOnlyRetryTask?.cancel()
        let run = runID
        soundsOnlyRetryTask = Task { [weak self] in
            guard let waiter = self?.soundsOnlyRetryWait else { return }
            await waiter(wait)
            guard let self, !Task.isCancelled, self.runID == run else { return }
            self.soundsOnlyRetryTask = nil
            guard self.soundsOnlyChosen == chosen, !self.isListeningForSoundsOnly, self.soundPolicy.preferences.isEnabled else { return }
            if chosen {
                await self.listenForSoundsOnly(retrying: true)
            } else if let failure = self.phase.failure {
                self.listenForSoundsMeanwhile(after: failure, retrying: true)
                if self.isListeningForSoundsOnly { self.onPhaseChange?(self.phase) }
            }
        }
    }

    /// Waiting for Wi-Fi or for room on the phone has no timer, but
    /// captions come back by themselves: on the next change of connection,
    /// or when the app is opened again with room. So do captions stopped by
    /// no saved home-computer address or by a plain ws:// one the phone
    /// refuses: saving an address in Settings restarts them. A computer
    /// that cannot caption the language is the same: no timer asks it
    /// again, and only a change of language or engine brings captions back.
    /// The microphone was off for sounds all that time, and a smoke alarm
    /// went unheard.
    private func comesBackWithoutTimer(_ failure: PipelineFailure) -> Bool {
        if HomeServer.missingAddress(failure.engineUnavailability) || HomeServer.refusedPlainAddress(failure.engineUnavailability) { return true }
        guard let kind = failure.engineUnavailability?.kind else { return false }
        return kind == .waitingForWiFi || kind == .notEnoughStorage || HomeServer.languageNotCovered(failure.engineUnavailability)
    }

    private func soundAvailabilityReporter() -> @Sendable (Bool) -> Void {
        let token = UUID()
        soundDetectorToken = token
        return { [weak self] available in
            Task { @MainActor [weak self] in
                guard let self, self.soundDetectorToken == token, self.soundTask != nil else { return }
                self.soundClassifierUnavailable = !available
            }
        }
    }

    private func stopListeningForSounds() {
        guard isListeningForSoundsOnly else { return }
        isListeningForSoundsOnly = false
        soundsOnlyMicrophoneSilent = false
        soundsOnlyWatchTask?.cancel()
        soundsOnlyWatchTask = nil
        soundTask?.cancel()
        soundTask = nil
        soundClassifierUnavailable = false
        fanOut?.cancel()
        fanOut = nil
        audio.stopCapture()
        stats.soundDetectionRunning = false
    }

    /// A cloud that stays busy or broken through every retry is covered
    /// like a lost connection: captions stopping for good, with a phone
    /// model already downloaded, left her with nothing until someone
    /// tapped retry. A single hiccup is still only retried.
    private func coverOnceRetriesRunOut(after failure: PipelineFailure) {
        guard failure.engineUnavailability?.kind == .temporarilyUnavailable,
              var onPhone = activeSettings, onPhone.engine == .cloud,
              PhoneModelLanguage.anyModelWrites(onPhone.spokenLanguage)
        else { return }
        onPhone.engine = .whisperKit
        let reportsAtFailure = connectionReports
        pendingCover = failure
        Task { [weak self] in
            await self?.coverForCloud(with: onPhone, after: failure, reportsAtFailure: reportsAtFailure, retryIfNotCovered: false)
        }
    }

    /// With no model on the phone to take over, an unreachable home
    /// computer left captions stopped once the quick retries ran out, even
    /// after it woke up: only a tap, or the phone's own network dropping
    /// and coming back, started them again. Asks the computer every
    /// `homeServerWaitSeconds` and starts captions once it answers. A
    /// refused code needs a person, so it isn't asked again, and neither is
    /// a plain ws:// address out on the internet, which the phone itself
    /// refuses before asking, nor no saved address at all.
    @discardableResult
    private func waitForHomeServer(after failure: PipelineFailure) -> Bool {
        guard failure.engineUnavailability?.kind == .homeServerUnreachable,
              !HomeServer.refusedPlainAddress(failure.engineUnavailability),
              !HomeServer.languageNotCovered(failure.engineUnavailability),
              !HomeServer.missingAddress(failure.engineUnavailability),
              activeSettings?.engine == .homeServer
        else { return false }
        homeServerRecheck?.cancel()
        // Once, not per check: a diagnostics report went from the last
        // quick retry straight to "answers again" a minute later, and a
        // computer that never answered left no sign the phone was waiting.
        logEvent(.note("waiting for the home computer, asking it every \(String(format: "%g", homeServerWaitSeconds)) s"))
        let nudgedAtFailure = waitNudges
        homeServerRecheck = Task { [weak self] in
            guard var pace = self?.waitingPace(from: self?.homeServerWaitSeconds) else { return }
            var seen = nudgedAtFailure
            var askNow = failure.engineUnavailability?.detail == HomeServer.waitingApproval
            var heldRefusal: (key: String, answer: EngineAvailability)?
            while !Task.isCancelled {
                if !askNow {
                    guard let sleep = self?.sleepBeforeNextCheck(&pace, since: seen) else { return }
                    await withTaskCancellationHandler { await sleep.value } onCancel: { sleep.cancel() }
                    self?.startOverIfCutShort(&pace, since: seen, asking: "the home computer")
                }
                askNow = false
                seen = self?.waitNudges ?? seen
                guard !Task.isCancelled, let self, case .failed(let current) = self.phase, current == failure else { return }
                // Read again on every pass: a backup model picked, a name
                // added or a microphone chosen during the wait reached
                // `activeSettings`, and a copy from the start of the wait
                // checked the old model (never taking over) or covered
                // with the old names.
                guard let chosen = self.activeSettings, chosen.engine == .homeServer else { return }
                // A voice sample recording holds the microphone: the retry
                // would stop its capture and then not start, and this wait
                // would be over. It waits for the recording instead.
                guard !self.systemInterrupted, !self.isRecordingVoice else { continue }
                let key = self.engineCacheKey(chosen)
                let answer: EngineAvailability
                if let heldRefusal, heldRefusal.key == key {
                    answer = heldRefusal.answer
                } else {
                    heldRefusal = nil
                    answer = await self.cachedEngine(for: chosen).checkAvailability(languageCode: chosen.languageCode)
                }
                let answeredQuestion = failure.engineUnavailability?.detail == HomeServer.waitingApproval && answer.unavailability != nil
                if answeredQuestion || Self.refusedAfterWaiting(failure.engineUnavailability, answer: answer),
                   let refusal = answer.unavailability,
                   !Task.isCancelled, !self.systemInterrupted, !self.isRecordingVoice,
                   case .failed(let still) = self.phase, still == failure {
                    guard let latest = self.activeSettings, self.engineCacheKey(latest) == key else { continue }
                    // Let the recording release its model before the backup starts.
                    // Reconnecting could lose the refusal if the computer goes offline.
                    if self.isTranscribingRecording {
                        heldRefusal = (key, answer)
                        continue
                    }
                    if !answeredQuestion { self.logEvent(.note("the home computer answers again but refuses the pairing, showing it")) }
                    self.homeServerRecheck = nil
                    self.fail(.engineUnavailable, detail: refusal.detail, engineUnavailability: refusal)
                    return
                }
                guard answer == .available, !Task.isCancelled, !self.systemInterrupted, !self.isRecordingVoice,
                      case .failed(let still) = self.phase, still == failure
                else {
                    if await self.coverWithReadyBackup(after: failure) { return }
                    continue
                }
                self.logEvent(.note("the home computer answers again, starting captions"))
                self.homeServerRecheck = nil
                self.recovery.reset()
                await self.retry()
                return
            }
        }
        return true
    }

    /// The cloud counterpart of `waitForHomeServer`, started from the same
    /// place (a failed cover with nothing on the phone to take over): a
    /// cloud that stayed unreachable through every quick retry, on a phone
    /// with no model installed, left captions stopped until a tap. Asks the
    /// cloud every `cloudWaitSeconds` and starts captions once it answers.
    /// Only for a passing problem (busy, unreachable or timed out): a key,
    /// credit or permission problem needs a person, and `PhasePresentation`
    /// already points them to Settings. No change to the status: like the
    /// home computer's wait, it keeps saying what stopped and that a tap tries again.
    private func waitForCloud(after failure: PipelineFailure) -> Bool {
        guard let kind = failure.engineUnavailability?.kind, kind == .temporarilyUnavailable || kind == .noInternet,
              activeSettings?.engine == .cloud
        else { return false }
        homeServerRecheck?.cancel()
        let restartedByTheWait = cloudWaitRestarted
        cloudWaitRestarted = false
        if !restartedByTheWait {
            logEvent(.note("waiting for the cloud, asking it every \(String(format: "%g", cloudWaitSeconds)) s"))
        }
        let nudgedAtFailure = waitNudges
        let carriedPace = restartedByTheWait ? cloudWaitPace : nil
        homeServerRecheck = Task { [weak self] in
            guard var pace = carriedPace ?? self?.waitingPace(from: self?.cloudWaitSeconds) else { return }
            var seen = nudgedAtFailure
            while !Task.isCancelled {
                guard let sleep = self?.sleepBeforeNextCheck(&pace, since: seen) else { return }
                await withTaskCancellationHandler { await sleep.value } onCancel: { sleep.cancel() }
                self?.startOverIfCutShort(&pace, since: seen, asking: "the cloud")
                self?.cloudWaitPace = pace
                seen = self?.waitNudges ?? seen
                guard !Task.isCancelled, let self, case .failed(let current) = self.phase, current == failure else { return }
                guard let chosen = self.activeSettings, chosen.engine == .cloud else { return }
                guard !self.systemInterrupted, !self.isRecordingVoice else { continue }
                let answer = await self.probeEngine(for: chosen).checkAvailability(languageCode: chosen.languageCode)
                guard !Task.isCancelled, !self.systemInterrupted, !self.isRecordingVoice,
                      case .failed(let still) = self.phase, still == failure
                else { continue }
                if answer != .available {
                    guard let kind = answer.unavailability?.kind, Self.cloudProblemsForAPerson.contains(kind) else { continue }
                    // A key or credit problem found while waiting is the
                    // real reason now: a try shows it, with its way to
                    // Settings, instead of the outage message staying up.
                    self.logEvent(.note("the cloud answers with a problem only a person can fix, showing it"))
                    self.homeServerRecheck = nil
                    await self.retry()
                    return
                }
                self.logEvent(.note("the cloud answers again, starting captions"))
                self.homeServerRecheck = nil
                self.cloudWaitRestarted = true
                await self.retry()
                return
            }
        }
        return true
    }

    private func waitingPace(from first: Double?) -> WaitingPace? {
        first.map { WaitingPace(firstSeconds: $0, steadySeconds: waitingSteadySeconds, longestSeconds: waitingLongestSeconds) }
    }

    /// The wait before the next check of `waitForHomeServer` or
    /// `waitForCloud`. Asked every 15 s (or 30 s) for as long as it took,
    /// with the microphone on for sound alerts keeping the app running, a
    /// computer left off at home or a cloud that stayed down kept waking
    /// the radio all day. While someone watches the captions (`watched`)
    /// that pace stays; out of sight it lasts two minutes, then the checks
    /// come further apart, up to five minutes. A new connection or the
    /// captions coming back in sight cut the wait short, so joining home
    /// Wi-Fi or opening the app asks at once, and the pace starts over.
    /// The caller awaits the sleep itself, so a long wait doesn't keep
    /// the pipeline alive.
    private func sleepBeforeNextCheck(_ pace: inout WaitingPace, since seen: Int) -> Task<Void, Never> {
        let seconds = waitNudges == seen ? pace.next(watched: watched) : 0
        let wait = waitingSleep
        let sleep = Task { await wait(seconds) }
        waitSleep = sleep
        return sleep
    }

    private func startOverIfCutShort(_ pace: inout WaitingPace, since seen: Int, asking asked: String) {
        guard waitNudges != seen, !Task.isCancelled else { return }
        pace.startOver()
        logEvent(.note("a new connection or the captions back in sight, asking \(asked) again now"))
    }

    private func cutWaitShort() {
        waitNudges += 1
        waitSleep?.cancel()
    }

    /// The phone's backup can finish downloading while captions wait for
    /// the computer (Settings, Home computer), and its row then says the
    /// phone carries on by itself: it takes over here instead of the wait
    /// going on until the computer answers or someone taps Retry.
    private func coverWithReadyBackup(after failure: PipelineFailure) async -> Bool {
        guard let chosen = activeSettings, chosen.engine == .homeServer,
              let onPhone = CloudCover.phoneSettings(replacing: chosen, after: failure),
              await backupReady(onPhone, on: probeEngine(for: onPhone)),
              !Task.isCancelled, !systemInterrupted, !isRecordingVoice, !isTranscribingRecording,
              case .failed(let still) = phase, still == failure
        else { return false }
        logEvent(.note("the phone's backup is ready, starting captions on it"))
        homeServerRecheck = nil
        recovery.reset()
        await coverForCloud(with: onPhone, after: failure, reportsAtFailure: connectionReports, retryIfNotCovered: false)
        return true
    }

    private func cancelScheduledRetry(keepAttempt: Bool = false) {
        retryTask?.cancel()
        retryTask = nil
        retryToken = nil
        if !keepAttempt { scheduledRetry = nil }
    }

    private func tearDownSession() {
        stopCapture()
        finishRecognition()
    }

    private func stopCapture() {
        mutedInput = nil
        unplugTicket = nil
        pendingModelChange = nil
        runID = UUID()
        stats.soundDetectionRunning = false
        embeddingTask?.cancel()
        embeddingTask = nil
        soundTask?.cancel()
        soundTask = nil
        soundClassifierUnavailable = false
        isListeningForSoundsOnly = false
        soundsOnlyMicrophoneSilent = false
        soundsOnlyChosen = false
        soundsOnlyAskedDuringCall = false
        soundsOnlyStoppedByItself = false
        soundsOnlyRetryTask?.cancel()
        soundsOnlyRetryTask = nil
        soundsOnlyWatchTask?.cancel()
        soundsOnlyWatchTask = nil
        staleCommitTask?.cancel()
        staleCommitTask = nil
        staleCommitNap = nil
        fanOut?.cancel()
        audio.stopCapture()
    }

    private func settleOpenLines() {
        reconsiderReadbacks()
        if !voiceChecks.isEmpty {
            // commitAll settles unfinished lines too. Only those can be
            // interrupted halfway through a readback of an earlier line.
            let unfinished = stabilizer.stillChangingIDs
            finishOpenLines()
            releaseVoiceChecks(at: now(), ending: true, unfinished: unfinished)
        }
        finishOpenLines()
    }

    private func finishRecognition() {
        pausedRun = nil
        pauseDeadline?.cancel()
        pauseDeadline = nil
        settleOpenLines()
        resetVoiceChecks()
        hiddenUntil.removeAll()
        bufferedThrough = nil
        discardedThrough = 0
        homeSilentUntil = [:]
        currentEngine = nil
        currentEngineKey = nil
        recentSpeechCluster = nil
        splitRoutes = [:]
        splitSuccessors = [:]
        splitRouteOwner = [:]
        streamTask?.cancel()
        streamTask = nil
        replayTask?.cancel()
        replayTask = nil
        fanOut = nil
    }

    /// Gives the audio session back once capture has stopped, so music, a
    /// podcast or a video in another app carries on instead of staying
    /// silenced until Ozen is closed. Only after `tearDownSession()`, which
    /// stops capture first: the system refuses to end a session that still
    /// has audio running. Not inside `tearDownSession()` itself, which
    /// `fail()`, `restart()` and `retry()` use too: an engine failure hands
    /// the live session on to `listenForSoundsMeanwhile` or to the phone's
    /// own model covering, and a restart takes it straight back. `fail()`
    /// releases it only for a microphone failure, which uses neither. A
    /// voice sample being recorded holds the session until it is done: the
    /// release waits for the end of the recording.
    private func releaseAudioSession() {
        guard !isRecordingVoice else {
            releaseAfterRecording = true
            return
        }
        // A stop or failed retry while enrollment waits for captions
        // to resume also settles the pending release.
        releaseAfterRecording = false
        audio.endSession()
    }

    private func releaseSessionAfterFailure() {
        // A phase observer may already have stopped and released the session.
        guard let failure = phase.failure else { return }
        // Each microphone retry prepares its own session. An engine
        // failure can hand the current session to sound alerts or a cover.
        switch failure.kind {
        case .microphonePermissionDenied, .audioSessionFailed, .noAudioInputs:
            releaseAudioSession()
        case .engineUnavailable, .transcriptionStopped:
            break
        }
    }

    /// The phone finished saying a phrase while captions are stopped or
    /// paused by hand. Saying it took the audio session, and nothing else
    /// hands it back.
    /// Not while sound alerts listen on their own, or are opening to: they
    /// leave the phase idle or paused and need the session.
    public func releaseSessionAfterSpeaking() {
        releaseSessionIfUnused()
    }

    private func releaseSessionIfUnused() {
        // A spoken reply can outlast the recording that prepared the session.
        let afterRecording = releaseAfterRecording
        releaseAfterRecording = false
        guard !soundsOnlyNeedsSession else { return }
        if phase == .idle || phase == .paused {
            releaseAudioSession()
        } else if afterRecording, pendingCover == nil {
            // A voice sample can reopen the session between microphone retries.
            releaseSessionAfterFailure()
        }
    }

    /// A start stopped while its audio session was being set up. The setup
    /// finished anyway, after `stop()` had handed the session back, and
    /// would leave it active. Not when something else wants it now: a
    /// restart or a retry makes the phase something other than idle. A
    /// voice sample being recorded still holds the session, so the release
    /// waits for its end.
    private func releaseSessionOfStoppedStart() {
        if phase == .idle || soundsOnlyRefused, !soundsOnlyShown, !isListeningForSoundsOnly {
            releaseAudioSession()
        }
    }

    /// The words of a line cut off mid-sentence (paused, stopped, the
    /// microphone failed) are as final as they will get. Left open, the
    /// line stayed dimmed like text still arriving, was saved unfinished,
    /// and was never read out to VoiceOver.
    private func finishOpenLines() {
        let finished = stabilizer.commitAll()
        guard !finished.isEmpty else { return }
        for segment in finished {
            let previously = segments.last { $0.id == segment.id }
            upsert(segment)
            noteFinished(segment, previously: previously)
        }
        stats.hasOpenLine = false
    }
}

/// What naming the speaker of a line did.
public enum NamedLine: Sendable, Equatable {
    /// The line shows the name, and this is the voice print to save for it.
    case voice([Float])
    /// The line now belongs to a person already known; its own voice wasn't
    /// kept, so there is nothing to save but the line.
    case movedWithoutVoice
    /// Nothing changed: the phone has neither the voice nor the person.
    case notNamed
}

/// One keyword spotted in one caption line, as shown in the alert strip.
public struct KeywordHit: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let segmentID: UUID
    public let match: KeywordMatch
    public let timestamp: TimeInterval

    public init(id: UUID = UUID(), segmentID: UUID, match: KeywordMatch, timestamp: TimeInterval) {
        self.id = id
        self.segmentID = segmentID
        self.match = match
        self.timestamp = timestamp
    }
}

final class ArrivalCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment(by amount: Int = 1) { lock.withLock { count += amount } }
}

private struct ReplayChunk: Sendable {
    let samples: [Float]
    let offset: Int?
}

/// Holds the one iterator the engine's pulls go through. The engine reads
/// the stream from a single task, one chunk at a time, so nothing races.
private final class ReplayReader: @unchecked Sendable {
    private var iterator: AsyncStream<ReplayChunk>.Iterator
    private var muted = IndexSet()
    private var liveTaken = 0

    init(_ iterator: AsyncStream<ReplayChunk>.Iterator) { self.iterator = iterator }

    /// True once, on the pull that takes the live audio past the grace.
    func takeLive(_ count: Int, grace: Int) -> Bool {
        let before = liveTaken
        liveTaken += count
        return before < grace && liveTaken >= grace
    }

    func next() async -> ReplayChunk? { await iterator.next() }

    private let decodeLock = NSLock()
    private var liveDecoded = 0

    private var tokensHandled = 0
    private var crossingAfter: Int?
    private var graceEnd = Int.max
    private var crossed = false

    func silence(_ ranges: IndexSet) {
        decodeLock.withLock { muted.formUnion(ranges) }
    }

    func filtered(_ samples: [Float], at start: Int) -> [Float] {
        let ranges = decodeLock.withLock { muted }
        let chunk = start..<(start + samples.count)
        var result = samples
        for range in ranges.rangeView where range.overlaps(chunk) {
            let covered = range.clamped(to: chunk)
            let lower = covered.lowerBound - start
            result.replaceSubrange(lower..<(lower + covered.count), with: repeatElement(0, count: covered.count))
        }
        return result
    }

    func setGraceEnd(_ position: Int) { decodeLock.withLock { graceEnd = position } }

    /// True once, for a token whose speech begins after the grace: its
    /// words are live speech, so the crossing happens before they are
    /// handled, not after, and a report waiting for the tokens before it
    /// has nothing left to do. Nil (the engine says nothing) never counts.
    func beginsAfterGrace(_ start: Int?) -> Bool {
        decodeLock.withLock {
            guard let start, start >= graceEnd, !crossed else { return false }
            crossed = true
            crossingAfter = nil
            return true
        }
    }

    /// True once, on the report that takes the decoded live audio past the
    /// grace; the crossing then waits until the pipeline has handled the
    /// `tokens` the engine had yielded by then (`crossingDue`), so words
    /// found by the pass that got there are applied first. Reports come
    /// from the engine's own task, not the reader's.
    func decodedLive(_ count: Int, grace: Int, tokens: Int) -> Bool {
        decodeLock.withLock {
            let before = liveDecoded
            liveDecoded = max(before, count)
            guard before < grace, liveDecoded >= grace, !crossed else { return false }
            crossingAfter = tokens
            return true
        }
    }

    /// Counts one token the pipeline has handled; true when that makes a
    /// waiting crossing due.
    func tokenHandled() -> Bool {
        decodeLock.withLock { tokensHandled += 1 }
        return crossingDue()
    }

    /// True once, when a crossing is waiting and all the tokens that came
    /// before it have been handled.
    func crossingDue() -> Bool {
        decodeLock.withLock {
            guard let after = crossingAfter, tokensHandled >= after else { return false }
            crossingAfter = nil
            crossed = true
            return true
        }
    }
}
