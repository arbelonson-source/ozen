import AVFoundation
import Foundation
import Observation
import OzenKit
import OzenPlatform
import UIKit

/// What the screens talk to. Owns the persisted settings, the
/// `CaptionPipeline`, and the transcript history store, and is the one
/// place that knows which settings changes need a pipeline restart
/// (engine, model, language, server fallback) and which don't (font size,
/// input, speaker names, keywords, sound alerts). All the real sequencing
/// lives in `CaptionPipeline` (OzenKit, unit tested with fakes); this class
/// is deliberately thin wiring.
@MainActor
@Observable
public final class LiveCaptionViewModel {
    public let pipeline: CaptionPipeline
    public let historyStore: TranscriptHistoryStore
    /// Autosaves off the main thread, final saves in order behind them.
    private let historyWriter: TranscriptHistoryWriter
    /// Labels this device's sound classifier actually supports, or nil
    /// when unknown (tests, a device without the classifier, or the first
    /// moment after launch while they're still being read).
    public private(set) var knownSoundIdentifiers: Set<String>?
    public private(set) var settings: AppSettings
    /// Set while the system has the audio session (an incoming call), so
    /// the screen can say why captions stopped instead of looking broken.
    public private(set) var isInterruptedBySystem = false
    /// A Shortcut or the Action button asked for the big-letters pad (see
    /// `BigTextView`). The caption screen opens it and clears this.
    public var isShowingBigText = false
    /// "Start captions" came from outside the app: the caption screen closes
    /// what covers the captions (see `CaptionCover`) and clears this.
    public var captionsAskedToFront = false
    /// Why the last settings save failed, for the diagnostics screen; nil
    /// when the last save worked.
    public private(set) var settingsSaveError: String?
    /// Whether the caption screen says saving is failing (a full phone, or
    /// settings that can't be read right now). The second is said from
    /// launch on, before anything is saved: the captions then run on the
    /// standard settings, maybe in another language or with another engine
    /// than the person chose, and nothing else would explain why. Its text
    /// doesn't send anyone off to free space (`SettingsStore.isUnreadable`).
    public private(set) var savingTrouble = SavingTroubleNotice()
    #if DEBUG
    /// A screenshot fixture's full phone: every save counts as failed, so
    /// the banner stays up whatever is saved after it.
    @ObservationIgnored var savesFailForScreenshots = false {
        didSet { refreshSavingTrouble() }
    }
    /// A screenshot fixture's measurement of the running model on this
    /// phone, so the lighter-model card has something to stand on.
    func seedDeviceModelCheckForScreenshots(averageSeconds: Double, supported: [String]) {
        let measurement = LivePassMeasurement(variant: settings.whisperModelVariant, averageSeconds: averageSeconds, passes: ModelFitWatch.passesToSave + 5, fitEligible: true)
        settings.deviceModelCheck = DeviceModelCheck(deviceName: DeviceModelTable.currentDeviceName, supported: supported, measurement: measurement)
        persist()
    }
    @ObservationIgnored var homeServerCheckForScreenshots: HomeServerCheck?
    func seedHomeComputerProblemForScreenshots(_ check: HomeServerCheck) {
        settings.engine = .homeServer
        settings.homeServerAddress = "192.168.1.20:8765"
        homeServerCheckForScreenshots = check
    }
    func seedRepeatNotHeardForScreenshots() {
        repeatNotHeard = SpeakingVolume.notice(outputVolume: 0)
    }
    func seedOutOfDateHomeServerForScreenshots() {
        settings.engine = .homeServer
        settings.homeServerAddress = "192.168.1.20:8765"
        homeServerAnswered(address: settings.homeServerAddress, release: "v0.1.0")
    }
    func seedSavedVoicesForScreenshots(_ names: [String]) {
        settings.speakerProfiles = names.enumerated().map { pipeline.speakerForScreenshots($0.element, index: $0.offset) }
        speakerProfilesChanged()
    }
    func seedSpokenLanguageForScreenshots(_ language: UILanguage, model: String? = nil) {
        settings.spokenLanguage = language
        if let model { settings.whisperModelVariant = model }
        persist()
    }
    /// A screenshot fixture's doorbell, heard while the app was away.
    func seedAwaySoundForScreenshots(_ alert: SoundAlert, heardAt: TimeInterval) {
        awaySound.heard(alert, at: heardAt, appIsActive: false)
        awaySound.screenReturned { _ in false }
    }
    #endif
    /// Where the lines said while the screen was away begin.
    var awayCatchUp = AwayCatchUp()
    /// The sounds heard while the screen was away, each shown when the
    /// person is back.
    private var awaySound = AwaySound()
    /// Where those sounds are kept meanwhile: the system may end the app
    /// before the person is back, and coming back takes their
    /// notifications away.
    @ObservationIgnored private let awaySoundStore: (any AwaySoundRecordStore)?
    public var awaySoundsShown: [AwaySound.Heard] { awaySound.shownSounds }

    public func closeAwaySound(id: UUID) {
        awaySound.close(id: id)
    }

    private func keepAwaySound() {
        awaySoundStore?.write(awaySound.waitingRecord)
    }

    /// What the first opening after iOS ended the app in the background
    /// starts (`FirstAppearanceStart`): captions paused by hand stay
    /// paused for a while, and a night of sounds only comes back as sounds
    /// only. Kept on this phone alone, out of iCloud and computer backups.
    @ObservationIgnored private let openingChoice: OpeningChoiceStore?

    /// The Pause button, or Siri's "stop captions": a private talk must not
    /// be captioned and saved because iOS ended the app meanwhile. A pause
    /// the phone could not save still holds while Ozen stays open, and is
    /// written again when the app comes to the front or leaves it.
    private func pauseByHand() {
        openingChoice?.savePause(at: Date().timeIntervalSince1970)
    }

    /// Only for the person's own start (a tap, "Start captions" from Siri
    /// or the Control Center button, the walkthrough shown again). Anything
    /// Ozen starts by itself asks `handPauseHolds` first and leaves the
    /// pause where it is.
    private func forgetHandPause() {
        openingChoice?.savePause(at: nil)
    }

    private var handPauseHolds: Bool {
        openingChoice?.pauseHolds(now: Date().timeIntervalSince1970) ?? false
    }

    /// Follows sounds-only into the saved choice. Not before the caption
    /// screen's first appearance, which is what reads it. Sounds that
    /// stopped by themselves or wait for a call to end leave the saved
    /// choice as it was, and sounds refused the microphone permission are
    /// still the choice (`CaptionPipeline.soundsOnlyChoiceToSave`): the
    /// person did not end them.
    private func keepOpeningChoice() {
        guard let openingChoice, hasHandledLaunch else { return }
        guard let chosen = pipeline.soundsOnlyChoiceToSave(handedOver: captionsHeldForRecording) else {
            openingChoice.saveAgain()
            return
        }
        openingChoice.saveSoundsOnly(chosen)
    }
    @ObservationIgnored private var keywordAttention = KeywordAttentionPolicy()
    @ObservationIgnored private var handledKeywordHitIDs: Set<UUID> = []
    @ObservationIgnored private var batteryNoticePosted = false
    /// Where a spoken request's outcome goes, so Siri can answer; tests
    /// swap it for their own.
    @ObservationIgnored var reportSpeak: (Bool) -> Void = { PendingAppAction.shared.reportSpeak($0) }
    /// Alerts whose word went out as a notification since the app last
    /// left the screen.
    @ObservationIgnored private var keywordsNotifiedWhileAway: Set<UUID> = []
    @ObservationIgnored private var postedAlertNotificationIDs: Set<String> = []
    /// Kept here, not in the caption screen: switching the app's language
    /// rebuilds that screen, and a flag of its own would take the next
    /// Siri request (or nothing at all) for the launch again, restarting
    /// captions paused by hand or ignoring "stop".
    @ObservationIgnored private var hasHandledLaunch = false
    /// A load that ended the previous run holds only that phone model.
    /// A remote engine can keep captioning and retrying, with recovery
    /// offered if the service fails and the phone would take over.
    private var usesRemoteCaptions: Bool { settings.engine == .homeServer || settings.engine == .cloud }

    private var modelLoadCrash: (running: String, lighter: String?)? {
        didSet {
            pipeline.heldBackupVariant = modelLoadCrash?.running
            if modelLoadCrash == nil { modelLoadingMarker.release() }
        }
    }

    var visibleModelLoadCrash: String? {
        guard let crash = modelLoadCrash, crash.running == settings.whisperModelVariant else { return nil }
        if settings.engine == .whisperKit { return crash.running }
        guard let failure = phase.failure,
              CloudCover.phoneSettings(replacing: settings, after: failure) != nil ||
              (settings.engine == .cloud && failure.engineUnavailability?.kind == .temporarilyUnavailable)
        else { return nil }
        return crash.running
    }

    public var modelLoadCrashOffer: String? {
        guard visibleModelLoadCrash != nil, let lighter = modelLoadCrash?.lighter else { return nil }
        return settings.engine == .whisperKit || modelStore.isBackupReady(lighter) ? lighter : nil
    }
    @ObservationIgnored private let modelLoadingMarker: ModelLoadingMarker
    @ObservationIgnored private let modelStore: WhisperModelStore
    /// The latest keyword hit that got her attention, for screens covering
    /// the captions to show its pill too.
    public private(set) var attentionKeywordHit: KeywordHit?
    /// The latest buzz this device couldn't give, for whichever screen is
    /// up to flash its edge instead (see `buzzed`).
    public private(set) var flashInsteadOfBuzz: BuzzStandIn?
    /// Lines marked as important in the conversation on screen.
    public private(set) var starredSegmentIDs: Set<UUID> = []

    private let settingsStore: SettingsStore
    private let audioManager: AVAudioInputManager?
    private let readMicrophoneAccess: @MainActor () -> MicrophoneAccess
    /// Whether the iPhone lets Ozen use the microphone. It is changed in the
    /// phone's own settings, so it is read again on coming back from there.
    public private(set) var microphoneAccess: MicrophoneAccess
    private let synthesizer: (any SpeechSynthesizing)?
    /// Pauses captions while the phone talks, and decides when they may
    /// come back (see `SpeechPauseCoordinator`).
    private var speechPause = SpeechPauseCoordinator()
    /// Whether the app is on screen; alerts become notifications when not.
    public private(set) var isAppActive = true
    private var backgroundAlerts = BackgroundAlertPolicy()
    /// What the phone's speech model reads before each live preview: the
    /// engine runs off the main thread, so the answer is kept here (see
    /// `LivePreviews`).
    @ObservationIgnored private let previewDemand: PreviewDemandBox
    private let postNotification: ((AlertNotificationContent) -> Void)?
    /// Removes a delivered notification by its identifier.
    private let withdrawNotification: ((String) -> Void)?
    /// Hands the system a notification to deliver after a delay, so it
    /// still arrives if iOS suspends the app meanwhile.
    private let scheduleNotification: ((AlertNotificationContent, TimeInterval) -> Void)?
    /// Cancels a scheduled notification and removes it if it was delivered.
    private let cancelScheduledNotification: ((String) -> Void)?
    /// Removes every delivered sound and word alert, also ones a previous
    /// run of the app posted.
    private let withdrawDeliveredAlerts: (() -> Void)?
    private let readNotificationReach: (@MainActor () async -> NotificationReach)?
    public private(set) var notificationReach: NotificationReach?
    private var notificationsBlocked: Bool {
        notificationReach.map { $0.allowed != true } ?? false
    }
    /// Only the newest look at the permission may set the answer.
    @ObservationIgnored private var notificationsRefreshGeneration = 0

    /// Away alerts are on, but they cannot appear on the lock screen or as banners.
    public var awayAlertsBlocked: Bool {
        AwayAlertsNotice.blocked(awayAlertsOn: notifyWhenInBackground, notificationsAllowed: !notificationsBlocked)
    }

    public var showsAwayAlertsWarning: Bool {
        awayAlertsBlocked || (notifyWhenInBackground && notificationReach?.limitedDelivery == true)
    }

    /// Which home computers last said they run an Ozen older than this app needs.
    public private(set) var homeServerUpdate = HomeServerUpdateNotice()

    public func homeServerAnswered(address: String, release: String?) {
        homeServerUpdate.heard(address: address, release: release)
    }

    public var homeServerOutOfDate: Bool {
        homeServerUpdate.isOutOfDate(address: settings.homeServerAddress)
    }

    public var showsHomeServerUpdateBanner: Bool {
        homeServerUpdate.showsBanner(engine: settings.engine, address: settings.homeServerAddress)
    }

    public func claimHomeServerUpdateAnnouncement(behindSettings: Bool = false) -> Bool {
        homeServerUpdate.claimAnnouncement(address: settings.homeServerAddress, behindSettings: behindSettings)
    }

    public func dismissHomeServerUpdate() {
        homeServerUpdate.dismiss(address: settings.homeServerAddress)
    }

    @ObservationIgnored private var soundAlertsWarning = ProblemAnnouncement()
    @ObservationIgnored private var awayAlertsWarning = ProblemAnnouncement()

    /// True once per problem: a banner shown again for the same ongoing
    /// problem is not read out again, one that clears and returns is.
    public func claimSoundAlertsWarningAnnouncement() -> Bool {
        soundAlertsWarning.claim(present: pipeline.soundAlertsNotWorking)
    }

    public func claimAwayAlertsWarningAnnouncement() -> Bool {
        awayAlertsWarning.claim(present: showsAwayAlertsWarning)
    }

    private func observeWarnings() {
        soundAlertsWarning.observe(present: pipeline.soundAlertsNotWorking)
        awayAlertsWarning.observe(present: showsAwayAlertsWarning)
    }

    /// Looks again at whether iOS shows Ozen's notifications.
    public func refreshNotificationsAllowed() {
        guard let readNotificationReach else { return }
        notificationsRefreshGeneration += 1
        let generation = notificationsRefreshGeneration
        Task {
            let reach = await readNotificationReach()
            guard generation == notificationsRefreshGeneration else { return }
            notificationReach = reach
            observeWarnings()
        }
    }
    /// Tells her when captions stop while the phone is put away.
    private var stoppedCaptions = StoppedCaptionsNotice()
    /// Once this run owns the identifier, only its notice policy may clear it.
    @ObservationIgnored private var handledStopNotice = false
    /// Keeps a small record on disk while captions listen, so a launch
    /// after iOS ended the app can say that listening was cut off. Nil in
    /// tests that don't look at it.
    @ObservationIgnored private let listeningRecorder: ListeningRecorder?
    @ObservationIgnored private var listeningKeepAliveTask: Task<Void, Never>?
    /// Listening that was cut off while the app was closed, found at this
    /// launch and not yet seen; the caption screen shows it until dismissed.
    public private(set) var listeningCut: ListeningCut.Notice?
    /// Tells her when the first-time model download pauses because the
    /// phone was put away.
    private var downloadBackgrounded = DownloadBackgroundedNotice()
    private let phoneCalls: PhoneCallMonitor?
    /// A call ended while iOS still holds the microphone for it.
    private var callEndedDuringInterruption = false
    /// A call is, or was, part of the interruption going on; one that began
    /// with no call is another app holding the microphone.
    private var interruptedByCall = false
    /// A phone call is going on now. Unlike the end of an interruption, iOS
    /// always announces the end of a call.
    private var isCallInProgress = false
    /// When the last call ended with no interruption going on. iOS may
    /// report the interruption it caused a moment after the call's end.
    private var callEndedWithoutInterruptionAt: ContinuousClock.Instant?
    /// How long after a call ended an interruption is still the call's.
    var lateInterruptionWindow: Duration = .seconds(10)
    private var reclaimAfterCallTask: Task<Void, Never>?
    /// How long after a call ends iOS gets to hand the microphone back by
    /// itself before the app asks for it.
    var callEndGrace: Duration = .seconds(2)
    /// Further tries after a call when the first one finds the microphone
    /// still held: a locked phone has nobody to open the app and take it.
    var reclaimRetryDelays: [Duration] = [.seconds(5), .seconds(15), .seconds(45)]
    /// Tries to take the audio session back after an interruption whose
    /// end was never announced; true when it worked.
    private let reclaimAudioSession: (@MainActor () async -> Bool)?
    private var historySessionID = UUID() {
        // Cleared, or saving turned off and on, during a call: what follows
        // is still the call.
        didSet {
            guard let call = callConversation, call.id == oldValue else { return }
            callConversation = CallConversation(id: historySessionID, title: call.title, startedAt: Date().timeIntervalSince1970)
        }
    }
    private var historySessionStartedAt: TimeInterval?
    /// When the last stop ended the saved conversation, for the saves that
    /// come after it.
    @ObservationIgnored private var historySessionEnd: (id: UUID, at: TimeInterval)?
    /// Lines before this index in `pipeline.segments` belong to an earlier
    /// saved conversation (see `ConversationBreak`); the screen still
    /// shows them.
    private var historySegmentOffset = 0
    /// Conversations a quiet break closed while their lines are still on
    /// screen, so a star added to one of those lines goes to the right
    /// saved conversation.
    private var closedHistorySessions: [ClosedHistorySession] = []

    private struct ClosedHistorySession {
        let id: UUID
        let lines: Range<Int>
        // A line still changing when saving stopped may now contain private
        // words. A later star or rename can only save its public prefix.
        var publicPrefixes: [UUID: TranscriptSegment]
        let startedAt: TimeInterval
        let endedAt: TimeInterval?
        let engine: TranscriptionEngineKind
        let modelVariant: String?
        let inputName: String?
        let languageCode: String
    }
    private var autosaveTask: Task<Void, Never>?
    /// Whether captions were listening the last time history looked.
    @ObservationIgnored private var historySawListening = false
    private var lastRetentionCheck: TimeInterval = 0
    /// The clock the retention check reads; a test moves it on hours.
    @ObservationIgnored var retentionNow: () -> TimeInterval = { Date().timeIntervalSince1970 }
    /// Whether Apple's recognizer captions a spoken language on this phone
    /// alone (see `BuiltInWhileWaiting`); a test says yes or no itself.
    @ObservationIgnored var builtInWorksOnDevice: (String) -> Bool = { _ in false }
    private var launchHousekeeping: Task<Void, Never>?
    private var soundIdentifiersLoad: Task<Void, Never>?
    @ObservationIgnored private var announcer = CaptionAnnouncer()
    /// Each step captions reached, in order, for the caption screen to say
    /// they are ready, back or stopped. The screen read the phase only when
    /// it next drew, and captions that came on during a quick phrase were
    /// paused again by `holdCaptionsIfStillSpeaking` before that: "Captions
    /// are ready" was never said. Recorded as the pipeline reports each
    /// step, before the hold, as Android does since 6128eab4.
    @ObservationIgnored private var stepsReached = CaptionStepsReached()
    /// Moves with every step recorded, for the screen to read them.
    public private(set) var stepsReachedCount = 0
    /// The clock a step is recorded at; the screen measured a long
    /// preparation with the same one.
    @ObservationIgnored var stepClock: () -> Double = { ProcessInfo.processInfo.systemUptime }
    @ObservationIgnored private var lockScreen: LockScreenCaptionsCoordinator?
    private static let retentionCheckIntervalSeconds: TimeInterval = 6 * 60 * 60

    private static let autosaveIntervalSeconds: UInt64 = 20

    /// Production wiring: real microphone, real engines, MFCC embedder,
    /// Apple's sound classifier, history under Application Support.
    public convenience init(
        settingsStore: SettingsStore,
        openingChoiceFile: URL? = nil,
        synthesizer: (any SpeechSynthesizing)? = nil,
        callLine: (any CallLine)? = nil
    ) {
        // Made here, on the main thread, so it reads whether the app
        // started in the background (see InferencePlacementPlan).
        let backgroundState = AppBackgroundState.shared
        let loadingMarker = WhisperModelStore().loadingMarker
        backgroundState.whenEnteringBackground { loadingMarker.setAside() }
        let audio = AVAudioInputManager()
        var microphone: any AudioCapturing = audio
        #if DEBUG
        if let streamed = StreamedMicrophone.asked() { microphone = streamed }
        let synthesizer = synthesizer ?? SilentVoice.asked()
        #endif
        // Passes the microphone through untouched until a call connects.
        let callAudio = CallAudioSwitch(microphone)
        let previewDemand = PreviewDemandBox()
        let (releases, heardRelease) = AsyncStream.makeStream(of: (String, String?).self)
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let journal = SessionJournal(fileURL: support.appendingPathComponent("ozen-journal.log"))
        let pipeline = CaptionPipeline(
            audio: callAudio,
            engineFactory: { settings in
                switch settings.engine {
                case .whisperKit:
                    return WhisperKitEngine(modelVariant: settings.whisperModelVariant, previewDemand: previewDemand, backgroundState: backgroundState)
                case .appleSpeech:
                    return AppleSpeechEngine(allowServerFallback: settings.allowServerFallbackForAppleSpeech)
                case .cloud:
                    let provider = settings.cloudProvider
                    return provider.engine(
                        model: settings.chosenCloudModel,
                        connector: URLSessionHomeServerConnector(),
                        apiKey: { CloudKeyStore.read(for: provider) }
                    )
                case .homeServer:
                    return HomeServerEngine(
                        address: settings.homeServerAddress,
                        token: { HomeServerCodeStore.read() },
                        connector: URLSessionHomeServerConnector(),
                        client: LiveCaptionViewModel.homeServerClient,
                        beam: settings.homeServerBeam,
                        certificatePin: settings.homeServerCertificatePin,
                        onRelease: { heardRelease.yield(($0, $1)) }
                    )
                }
            },
            // CAM++ needs its bundled CoreML model to actually load; a
            // corrupt install falls back to the older, always-available
            // MFCC embedder rather than failing to launch.
            embedder: CAMPlusPlusSpeakerEmbedder(journal: journal) ?? MFCCSpeakerEmbedder(),
            soundDetector: SoundAnalysisDetector(),
            network: PathNetworkMonitor(),
            availableStorageBytes: { DeviceStorage.availableBytes() }
        )
        pipeline.builtInCoversFirstDownload = true
        pipeline.starterCoversFirstDownload = true
        self.init(
            settingsStore: settingsStore,
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: support.appendingPathComponent("ozen-history", isDirectory: true)),
            // Reading them loads the classifier's model: not on the main
            // thread while the app is trying to draw its first screen.
            loadKnownSoundIdentifiers: { SoundAnalysisDetector.knownIdentifiers() },
            audioManager: audio,
            synthesizer: synthesizer ?? SpeechSynthesizer(),
            postNotification: { AlertNotifier.shared.post($0) },
            withdrawNotification: { AlertNotifier.shared.withdraw(identifier: $0) },
            scheduleNotification: { AlertNotifier.shared.schedule($0, after: $1) },
            cancelScheduledNotification: {
                AlertNotifier.shared.cancelScheduled(identifier: $0)
                AlertNotifier.shared.withdraw(identifier: $0)
            },
            withdrawDeliveredAlerts: { AlertNotifier.shared.withdrawDeliveredAlerts() },
            readNotificationReach: { await AlertNotifier.shared.reach() },
            phoneCalls: PhoneCallMonitor(),
            lockScreen: LockScreenCaptionsActivity(),
            journal: journal,
            problemAudio: ProblemAudioStore(directory: support.appendingPathComponent("problem-audio", isDirectory: true)),
            listeningRecorder: ListeningRecords.makeRecorder(),
            awaySoundStore: UserDefaultsAwaySoundStore(),
            openingChoice: OpeningChoiceStore(fileURL: openingChoiceFile ?? support.appendingPathComponent("ozen-opening-choice.json")),
            previewDemand: previewDemand,
            modelStore: WhisperModelStore(),
            modelLoadingMarker: loadingMarker,
            callAudio: callAudio,
            makeCallLine: { computer in
                callLine ?? HomeCallLine(connector: URLSessionHomeServerConnector(), client: LiveCaptionViewModel.homeServerClient, computer: computer)
            },
            readMicrophoneAccess: { MicrophoneAccess.now(for: audio) }
        )
        builtInWorksOnDevice = { AppleSpeechEngine.worksOnDevice(languageCode: $0) }
        if callLine == nil {
            ringOnThePhone { [phoneCalls] in PhoneRinging(line: $0, audio: audio, phoneCalls: phoneCalls, around: $1) }
        }
        Task { @MainActor [weak self] in
            for await (address, release) in releases {
                self?.homeServerAnswered(address: address, release: release)
            }
        }
    }

    /// Test wiring: any pipeline (typically one built on fakes).
    public init(
        settingsStore: SettingsStore,
        pipeline: CaptionPipeline,
        historyStore: TranscriptHistoryStore? = nil,
        knownSoundIdentifiers: Set<String>? = nil,
        loadKnownSoundIdentifiers: (@Sendable () -> Set<String>?)? = nil,
        audioManager: AVAudioInputManager? = nil,
        synthesizer: (any SpeechSynthesizing)? = nil,
        postNotification: ((AlertNotificationContent) -> Void)? = nil,
        withdrawNotification: ((String) -> Void)? = nil,
        scheduleNotification: ((AlertNotificationContent, TimeInterval) -> Void)? = nil,
        cancelScheduledNotification: ((String) -> Void)? = nil,
        withdrawDeliveredAlerts: (() -> Void)? = nil,
        readNotificationReach: (@MainActor () async -> NotificationReach)? = nil,
        phoneCalls: PhoneCallMonitor? = nil,
        reclaimAudioSession: (@MainActor () async -> Bool)? = nil,
        lockScreen: (any LockScreenCaptionsDisplaying)? = nil,
        journal: SessionJournal? = nil,
        problemAudio: ProblemAudioStore? = nil,
        listeningRecorder: ListeningRecorder? = nil,
        awaySoundStore: (any AwaySoundRecordStore)? = nil,
        openingChoice: OpeningChoiceStore? = nil,
        previewDemand: PreviewDemandBox = PreviewDemandBox(),
        modelStore: WhisperModelStore? = nil,
        modelLoadingMarker: ModelLoadingMarker? = nil,
        callAudio: CallAudioSwitch? = nil,
        callSleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        makeCallLine: ((@escaping @MainActor () async -> CallComputer?) -> any CallLine)? = nil,
        readMicrophoneAccess: @escaping @MainActor () -> MicrophoneAccess = { .allowed },
        callsAround: CallsModel.Surroundings? = nil
    ) {
        let modelStore = modelStore ?? WhisperModelStore(
            downloadBase: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-models-\(UUID())", isDirectory: true)
        )
        self.modelStore = modelStore
        self.modelLoadingMarker = modelLoadingMarker ?? modelStore.loadingMarker
        self.previewDemand = previewDemand
        self.settingsStore = settingsStore
        self.listeningRecorder = listeningRecorder
        self.awaySoundStore = awaySoundStore
        self.openingChoice = openingChoice
        self.pipeline = pipeline
        self.journal = journal
        self.problemAudio = problemAudio
        self.historyStore = historyStore ?? TranscriptHistoryStore(
            directoryURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-history-\(UUID())")
        )
        self.historyWriter = TranscriptHistoryWriter(store: self.historyStore, log: { text in
            journal?.append(text, at: Date().timeIntervalSince1970)
        })
        self.knownSoundIdentifiers = knownSoundIdentifiers
        self.audioManager = audioManager
        self.readMicrophoneAccess = readMicrophoneAccess
        microphoneAccess = readMicrophoneAccess()
        self.synthesizer = synthesizer
        self.postNotification = postNotification
        self.withdrawNotification = withdrawNotification
        self.scheduleNotification = scheduleNotification
        self.cancelScheduledNotification = cancelScheduledNotification
        self.withdrawDeliveredAlerts = withdrawDeliveredAlerts
        self.readNotificationReach = readNotificationReach
        self.phoneCalls = phoneCalls
        if let reclaimAudioSession {
            self.reclaimAudioSession = reclaimAudioSession
        } else if let audioManager {
            self.reclaimAudioSession = { @MainActor in await audioManager.reclaimSessionAfterInterruption() }
        } else {
            self.reclaimAudioSession = nil
        }
        self.settings = settingsStore.load()
        // The line's own closures reach this class through the box: it is
        // made here, before there is a whole object to point at.
        let owner = CallsOwner()
        let line = makeCallLine?({ await owner.viewModel?.callComputer() }) ?? FakeCallLine(state: .off)
        callCaptions = callAudio.map { audio in
            CallCaptions(
                line: line, audio: audio, pipeline: pipeline,
                settings: { owner.viewModel?.settings ?? .default },
                speaker: CallPresentation.speaker,
                sleep: callSleep,
                newConversation: { owner.viewModel?.startConversation(for: $0) }
            )
        }
        calls = CallsModel(line: line, around: callsAround ?? CallsModel.Surroundings(
            settings: { owner.viewModel?.settings.calls ?? CallSettings() },
            isInterrupted: { owner.viewModel?.isInterruptedBySystem ?? false },
            captionsRun: { [pipeline] in pipeline.phase.isListening || pipeline.phase.isTransitioning },
            isQuietHour: {
                let now = Date().timeIntervalSince1970
                return owner.viewModel?.settings.quietHours.isQuiet(now: now, utcOffsetSeconds: TimeZone.current.secondsFromGMT()) ?? false
            },
            screenReaderRuns: { UIAccessibility.isVoiceOverRunning },
            postNotification: { owner.viewModel?.postAwayAlert($0) },
            withdrawNotification: { withdrawNotification?($0) },
            isSilent: { [pipeline] in
                // Words still coming are someone speaking, however faintly.
                let lastWord = pipeline.segments.last?.lastUpdateTimestamp ?? 0
                return pipeline.nobodySpoke(for: CallsModel.silentAfter, since: $0)
                    && Date().timeIntervalSince1970 - lastWord >= CallsModel.silentAfter
            },
            callerHears: { owner.viewModel?.callHearsMicrophone ?? true },
            microphoneIsRefused: { owner.viewModel?.microphoneAccess == .refused },
            note: { owner.viewModel?.note($0) }
        ))
        owner.viewModel = self
        preparePhone()
        refreshPreviewDemand()
        refreshSavingTrouble()
        backgroundAlerts.isEnabled = settings.notifyWhenInBackground
        backgroundAlerts.quietHours = settings.quietHours
        for profile in settings.speakerProfiles {
            pipeline.enroll(profile: profile)
        }
        pipeline.setSpeakerProfiles(settings.speakerProfiles)
        audioManager?.onInterruption = { [weak self] began in
            self?.systemInterruptionChanged(began: began)
        }
        pipeline.isSpeechBusy = { [weak self] in self?.synthesizer?.isBusy ?? false }
        synthesizer?.onSpeakingChanged = { [weak self] speaking, generation in
            self?.speakingDidChange(speaking, generation: generation)
        }
        pipeline.onEvent = { [weak self] event in
            self?.journal?.append(event.description, at: event.at)
        }
        startJournal()
        // Before captions can start again: this launch's own listening
        // writes the next record.
        if let cut = listeningRecorder?.take() {
            listeningCut = cut
            note("Listening was cut off: last alive \(Date(timeIntervalSince1970: cut.stoppedAt)), off for \(Int(cut.offSeconds)) s")
        }
        openingChoice?.report = { [weak self] in self?.note($0) }
        pipeline.onSoundAlert = { [weak self] alert in
            self?.alertRaised(sound: alert)
        }
        pipeline.onKeywordHits = { [weak self] hits, segment in
            self?.alertRaised(keywords: hits, in: segment)
        }
        pipeline.onSoundAlertsAvailabilityChange = { [weak self] in
            self?.checkCaptionsStillRunning()
        }
        pipeline.onPhaseChange = { [weak self] phase in
            self?.stepReached(phase)
            self?.noteDownloadRunning(in: phase)
            // A failure's automatic retry is lined up right after its phase
            // is set, so look once the pipeline has finished reacting.
            Task { @MainActor [weak self] in
                // Here and not only after this class's own start or pause:
                // captions an automatic retry brought back must be saved
                // too, with or without the caption screen watching. Only
                // when listening began or ended since history last looked,
                // so a start this class already handled isn't handled again
                // a moment later.
                if let self, self.pipeline.phase.isListening != self.historySawListening {
                    self.historySessionDidChangePhase()
                }
                self?.holdCaptionsIfStillSpeaking()
                self?.checkCaptionsStillRunning()
                self?.keepOpeningChoice()
                if self?.settings.calls.takesCalls == true { self?.callsChanged() }
                self?.checkDownloadBackgrounded()
                self?.refreshLockScreen()
            }
        }
        if let lockScreen {
            self.lockScreen = LockScreenCaptionsCoordinator(
                display: lockScreen,
                situation: { [weak self] in
                    guard let self else {
                        return .init(enabled: false, phase: .idle, interruptedByCall: false, pausedForSpeech: false, captionSize: 0)
                    }
                    return .init(
                        enabled: self.settings.display.lockScreenCaptions,
                        phase: self.pipeline.phase,
                        interruptedByCall: self.isInterruptedBySystem,
                        pausedForSpeech: self.captionsHeldForSpeech,
                        captionSize: self.display.fontSize,
                        recoveringByItself: self.pipeline.isRecoveringByItself,
                        largePhoneText: UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory
                    )
                },
                lines: { [weak self] count, textSize in
                    guard let self else { return [] }
                    let pipeline = self.pipeline
                    let namesShown = self.settings.display.showSpeakerNames
                    return LockScreenCaptions.lines(from: pipeline.segments, languageCode: self.settings.languageCode, count: count, textSize: textSize) { segment in
                        namesShown && segment.speakerClusterID != nil ? pipeline.displayName(for: segment) : nil
                    }
                }
            )
            self.lockScreen?.onEndedWhileAway = { [weak self] in
                guard let self, self.settings.notifyWhenInBackground else { return }
                self.postNotification?(LockScreenCaptions.endedNotice)
            }
            self.lockScreen?.onEndedNoticeOutdated = { [weak self] in
                self?.withdrawNotification?(LockScreenCaptions.endedNotice.identifier)
            }
        }
        pipeline.onCaptionsChanged = { [weak self] in
            self?.refreshLockScreen()
        }
        isCallInProgress = phoneCalls?.isCallInProgress == true
        phoneCalls?.onChange = { [weak self] inProgress in
            self?.phoneCallsChanged(inProgress: inProgress)
        }
        if let loadKnownSoundIdentifiers {
            soundIdentifiersLoad = Task { [weak self] in
                let identifiers = await Task.detached(priority: .utility) { loadKnownSoundIdentifiers() }.value
                self?.knownSoundIdentifiers = identifiers
            }
        }
        launchHousekeeping = Task { [weak self] in
            await self?.deleteExpiredHistory()
            await self?.loadRecentConversation()
        }
        awaySound.restore(awaySoundStore?.read(), now: Date().timeIntervalSince1970)
        callsChanged()
    }

    // MARK: - Journal

    /// What happened, kept on disk for the diagnostics report; see
    /// `SessionJournal`. Nil in tests that don't look at it.
    public let journal: SessionJournal?
    /// The last half-minute of sound, saved when a problem is marked, so
    /// what was actually said can be compared with what was shown.
    public let problemAudio: ProblemAudioStore?
    /// When a problem was last marked, for the caption screen to confirm.
    public private(set) var problemMarkedAt: TimeInterval?
    /// Whether the last marked problem also kept the last 30 s of sound,
    /// for the confirmation to say so.
    public private(set) var problemKeptSound = false
    /// Whether the last marked problem kept caption lines: not with saving
    /// conversations off.
    public private(set) var problemKeptCaptions = true
    @ObservationIgnored private var journalObservers: [NSObjectProtocol] = []

    private func note(_ text: String) {
        journal?.append(text, at: Date().timeIntervalSince1970)
    }

    /// A delete the phone refused: the person sees a plain line, and the
    /// system's own wording goes to the journal for a sent report.
    public func noteDeleteFailure(_ error: Error) {
        note("delete failed: \(error.localizedDescription)")
    }

    private static var deviceStateText: String {
        let process = ProcessInfo.processInfo
        let memory = DeviceMemory.footprintBytes().map { " memory \($0 / StorageSpaceGate.bytesPerMegabyte)MB" } ?? ""
        return "thermal \(process.thermalState.rawValue) low power \(process.isLowPowerModeEnabled)\(memory)"
    }

    /// The line a new run of the app opens with, and the slow facts no
    /// pipeline event carries: heat and Low Power Mode, which both slow the
    /// captions down without anything on screen saying so.
    private func startJournal() {
        guard journal != nil else { return }
        let info = Bundle.main.infoDictionary ?? [:]
        let version = "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
        note("APP STARTED: \(version) iOS \(ProcessInfo.processInfo.operatingSystemVersionString) engine \(settings.engine.rawValue) model \(settings.modelDescription ?? "-") \(Self.deviceStateText)")
        let center = NotificationCenter.default
        journalObservers.append(center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.note("heat: \(LiveCaptionViewModel.deviceStateText)") }
        })
        journalObservers.append(center.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.note("power: \(LiveCaptionViewModel.deviceStateText)") }
        })
    }

    /// "Something went wrong" on the caption screen: what was running and
    /// what the captions last said goes into the journal, where the next
    /// diagnostics report finds it even if the app is closed first.
    ///
    /// From a line's hold menu the held line goes in too: she held the line
    /// she had scrolled back to as wrong, and only the newest four went in,
    /// so whoever read the report couldn't find it.
    public func markProblem(heldLine: TranscriptSegment? = nil) {
        let now = Date().timeIntervalSince1970
        // A caller's words and voice are never kept beside the conversation.
        let held = heldLine.flatMap { line in pipeline.isOfCall(line) ? nil : pipeline.segments.last { $0.id == line.id } ?? line }
        var reportSettings = settings
        reportSettings.helperPhone = ""
        let lines = ProblemSnapshot.lines(
            settings: reportSettings,
            activeEngine: pipeline.activeEngineKind,
            input: selectedInput,
            stats: pipeline.stats,
            segments: pipeline.segmentsOutsideCalls,
            held: held,
            device: Self.deviceStateText,
            utcOffsetSeconds: TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: now)),
            includeCaptions: settings.saveHistory,
            conversationID: historySessionID,
            conversationOf: { segment in
                self.pipeline.segments.firstIndex { $0.id == segment.id }.flatMap { self.conversationID(holdingLineAt: $0) }
            }
        )
        problemKeptCaptions = settings.saveHistory && (pipeline.segments.isEmpty || !pipeline.segmentsOutsideCalls.isEmpty)
        for line in lines {
            journal?.append(line, at: now)
        }
        // With saving conversations off, the room's sound isn't kept either.
        problemKeptSound = false
        if settings.saveHistory,
           let clip = problemAudio?.save(pipeline.recentAudioSamples, sampleRate: 16_000, at: Date(timeIntervalSince1970: now)) {
            journal?.append("  sound saved: \(clip.lastPathComponent)", at: now)
            problemKeptSound = true
        }
        problemMarkedAt = now
        Task { [weak self] in
            guard let self, let engine = await self.pipeline.engineDiagnostics() else { return }
            self.journal?.append("  engine: \(engine)", at: now)
        }
    }

    /// Returns once the history tidying started at launch has finished.
    func finishLaunchHousekeeping() async {
        await launchHousekeeping?.value
    }

    /// Returns once the sound classifier's labels, read in the background at
    /// launch, have arrived.
    func finishLoadingSoundIdentifiers() async {
        await soundIdentifiersLoad?.value
    }

    // MARK: - Alerts while the app isn't on screen

    public func sceneActivityChanged(isActive: Bool) {
        if isActive { refreshMicrophoneAccess() }
        if isActive != isAppActive {
            note(isActive ? "app back on screen" : "app left the screen (phase \(pipeline.phase.isListening ? "listening" : "not listening"))")
            if !isActive { journal?.flush() }
        }
        isAppActive = isActive
        calls.appActivityChanged(isActive: isActive)
        if isActive { phoneRinging?.appCameToFront() }
        callsChanged()
        openingChoice?.saveAgain()
        pipeline.watched = isActive
        refreshPreviewDemand()
        let now = Date().timeIntervalSince1970
        if isActive {
            keywordsNotifiedWhileAway.removeAll()
            // Its notification goes below, and its banner time may be over.
            awaySound.screenReturned { pipeline.currentScreenSoundAlert?.id == $0.id }
            keepAwaySound()
            for identifier in postedAlertNotificationIDs { withdrawNotification?(identifier) }
            postedAlertNotificationIDs.removeAll()
            withdrawDeliveredAlerts?()
            awayCatchUp.screenReturned(at: now)
            batteryCleared()
            refreshNotificationsAllowed()
            // Coming back from installing or removing the Hebrew voice in
            // iOS Settings: without this, hasHebrewVoice stays whatever it
            // was at launch until the app relaunches.
            synthesizer?.refreshVoice()
        } else {
            cameraLight.stop()
            awayCatchUp.screenLeft(at: now)
            refreshNotificationsAllowed()
        }
        lockScreen?.appActivityChanged(isActive: isActive)
        // Captions that failed with the app open were on screen for her to
        // see; putting the phone away with them still stopped is when she
        // needs telling, and no pipeline event will come along to say so.
        checkCaptionsStillRunning()
        checkDownloadBackgrounded()
        // After a phone call iOS may never say the interruption ended.
        // Back on screen, try to take the microphone back: if that works
        // the call is over, and captions (and automatic recovery) resume.
        if isActive { deleteExpiredHistoryIfDue() }
        // Sound alerts asked for in the middle of a call wait for its end:
        // with the session handed back there is nothing to take back, which
        // read as the call being over.
        let soundsWait = isCallInProgress && (pipeline.soundsOnlyShown || pipeline.soundsOnlyWaitsForCall)
        if isActive, isInterruptedBySystem, !soundsWait, let reclaimAudioSession {
            Task {
                if await reclaimAudioSession(), isInterruptedBySystem {
                    systemInterruptionChanged(began: false)
                }
            }
        }
        // Back from freeing up room in the Settings app: the model download
        // starts by itself if it fits now.
        if isActive, pipeline.phase.failure?.engineUnavailability?.kind == .notEnoughStorage {
            Task {
                await pipeline.appDidBecomeActive()
                if pipeline.phase.failure?.engineUnavailability?.kind != .notEnoughStorage {
                    historySessionDidChangePhase()
                }
            }
        }
    }

    /// The system took (`true`) or gave back (`false`) the audio session.
    func systemInterruptionChanged(began: Bool) {
        isInterruptedBySystem = began
        callEndedDuringInterruption = false
        let callJustEnded = began && callEndedWithoutInterruptionAt.map { $0.duration(to: .now) <= lateInterruptionWindow } == true
        callEndedWithoutInterruptionAt = nil
        interruptedByCall = began && (interruptedByCall || callJustEnded || phoneCalls?.isCallInProgress == true)
        // A call cuts the phone off mid-phrase, and the voice can be left
        // paused rather than finished: never saying it's done, it would
        // hold captions paused for good. The rest of a phrase said after
        // the call is no use to anyone, so end it; captions then come back
        // the way running captions do after a call.
        if began, speechPause.isHoldingCaptions || synthesizer?.isBusy == true {
            synthesizer?.stop()
        }
        if !began {
            reclaimAfterCallTask?.cancel()
            reclaimAfterCallTask = nil
        }
        pipeline.systemInterruptionChanged(active: began)
        // Captions held for a phrase the call cut short waited it out
        // (resuming mid-call asked for the microphone the call held), and
        // come back now, as the phrase's end would have brought them.
        if !began {
            switch speechPause.actionAfterCall(
                phase: pipeline.phase,
                synthesizerBusy: synthesizer?.isBusy ?? false,
                soundsOnly: pipeline.soundsOnlyNeedsSession
            ) {
            case .resumeCaptions:
                Task { [weak self] in
                    guard let self else { return }
                    await self.pipeline.resume(settings: self.settings)
                    self.historySessionDidChangePhase()
                }
            case .releaseSession:
                pipeline.releaseSessionAfterSpeaking()
            case .none:
                break
            }
        }
        checkCaptionsStillRunning()
        refreshLockScreen()
        if callJustEnded { phoneCallsChanged(inProgress: false) }
    }

    /// A phone call started (`true`) or the last one ended (`false`).
    ///
    /// iOS usually hands the microphone back as a call ends, but doesn't
    /// promise to, and with the phone locked nobody opens the app to take
    /// it back. So a moment after the call, if the microphone is still
    /// held, the app asks for it; if that doesn't work, she gets a
    /// notification instead of silently losing her alerts.
    func phoneCallsChanged(inProgress: Bool) {
        isCallInProgress = inProgress
        reclaimAfterCallTask?.cancel()
        reclaimAfterCallTask = nil
        if inProgress {
            callEndedDuringInterruption = false
            callEndedWithoutInterruptionAt = nil
            interruptedByCall = true
            checkCaptionsStillRunning()
            return
        }
        guard isInterruptedBySystem else {
            interruptedByCall = false
            callEndedWithoutInterruptionAt = .now
            return
        }
        reclaimAfterCallTask = Task { [weak self, callEndGrace, reclaimRetryDelays] in
            try? await Task.sleep(for: callEndGrace)
            for (attempt, delay) in ([Duration.zero] + reclaimRetryDelays).enumerated() {
                if attempt > 0 {
                    try? await Task.sleep(for: delay)
                }
                guard let viewModel = self, !Task.isCancelled else { return }
                await viewModel.reclaimMicrophone()
                guard viewModel.isInterruptedBySystem else { break }
            }
            guard !Task.isCancelled else { return }
            self?.reclaimAfterCallTask = nil
        }
    }

    /// Returns once the check that follows the end of a call has run.
    func finishReclaimAfterCall() async {
        await reclaimAfterCallTask?.value
    }

    /// For the status line's tap while `interruptedBySystem`: iOS doesn't
    /// promise to say when a call ends, so without this she could be stuck
    /// on the paused screen with nothing to do until she force-quits.
    public func reclaimMicrophoneAfterCall() {
        Task { await reclaimMicrophone() }
    }

    /// For "Try again" while the microphone sound alerts need is taken.
    /// During a call nothing changes, so its end still starts them: marked
    /// as over here, a call longer than their retries (about ten minutes)
    /// left them off for good. iOS may never say that another app let go
    /// of the microphone, so there the retries begin now.
    func retryInterruptedSounds() async {
        guard !isCallInProgress else { return }
        await reclaimMicrophone()
    }

    /// Returns once the microphone was taken back or found still held.
    func reclaimMicrophone() async {
        guard isInterruptedBySystem else { return }
        callEndedDuringInterruption = true
        // Only for captions that were running: taking the audio session
        // for paused captions would stop her music for nothing.
        let phase = pipeline.phase
        guard phase.isListening || phase.failure != nil else {
            // Paused captions have nothing to take back, but the call is
            // over: left marked as interrupted, the status kept saying
            // "paused because of a call" with nothing to tap, whenever iOS
            // didn't say the interruption ended and the app never left the
            // screen (a call answered from the banner). Resuming asks for
            // the microphone then, and a microphone still held is a failure
            // automatic recovery handles.
            systemInterruptionChanged(began: false)
            return
        }
        guard let reclaimAudioSession else {
            checkCaptionsStillRunning()
            return
        }
        if await reclaimAudioSession() {
            if isInterruptedBySystem { systemInterruptionChanged(began: false) }
        } else {
            checkCaptionsStillRunning()
        }
    }

    var stoppedCaptionCause: StoppedCaptionsNotice.Cause? {
        StoppedCaptionsNotice.cause(
            phase: pipeline.phase,
            retryScheduled: pipeline.isRecoveringByItself,
            systemInterrupted: isInterruptedBySystem,
            interruptedByCall: interruptedByCall,
            callEndedDuringInterruption: callEndedDuringInterruption,
            soundsOnlyChosen: pipeline.soundsOnlyShown || (pipeline.soundsOnlyWaitsForCall && soundAlertPreferences.isEnabled),
            soundAlertsNotWorking: pipeline.soundAlertsNotWorking,
            soundAlertsMicrophoneSilent: pipeline.soundsOnlyMicrophoneSilent,
            soundsOnlyStopped: pipeline.soundsOnlyStoppedByItself,
            soundAlertsEnabled: settings.soundAlerts.isEnabled,
            listeningForSoundsOnly: pipeline.isListeningForSoundsOnly,
            engine: pipeline.activeEngineKind,
            spokenLanguage: (pipeline.activeSettings ?? settings).spokenLanguage,
            homeServerAddress: (pipeline.activeSettings ?? settings).homeServerAddress
        )
    }

    /// Posts or withdraws the "captions stopped" notification to match what
    /// the pipeline is doing now (see `StoppedCaptionsNotice`).
    private func checkCaptionsStillRunning() {
        observeWarnings()
        if !BatteryAdvisor.watches(pipeline.phase, soundsOnly: pipeline.soundsOnlyShown) { batteryCleared() }
        let cause = stoppedCaptionCause
        if let update = stoppedCaptions.update(
            for: cause, appIsActive: isAppActive, isEnabled: settings.notifyWhenInBackground,
            soundAlertsMeantToRun: pipeline.soundAlertsMeantToRun, starting: pipeline.phase.isTransitioning
        ) {
            handledStopNotice = true
            apply(update)
        } else if hasHandledLaunch, !handledStopNotice, cause == nil, !isInterruptedBySystem,
                  pipeline.phase.isListening || (pipeline.soundsOnlyShown && pipeline.isListeningForSoundsOnly) {
            // A fresh policy cannot see an earlier run's timer or delivered
            // notice. Cancel both only once listening has actually resumed.
            handledStopNotice = true
            apply(.cancelScheduled(identifier: StoppedCaptionsNotice.identifier))
        }
        updateListeningRecord(stopped: cause)
    }

    private func apply(_ update: StoppedCaptionsNotice.Update) {
        switch update {
        case .post(let content):
            postNotification?(content)
        case .schedule(let content, let delay):
            scheduleNotification?(content, delay)
        case .cancelScheduled(let identifier):
            cancelScheduledNotification?(identifier)
        case .withdraw(let identifier):
            withdrawNotification?(identifier)
        case .replace(let old, let new):
            apply(old)
            apply(new)
        case .revise(let content):
            postNotification?(StoppedCaptionsNotice.revised(content, since: stoppedCaptions.stoppedAt).quietly())
        case .realert(let content):
            postNotification?(StoppedCaptionsNotice.revised(content, since: stoppedCaptions.stoppedAt))
        }
    }

    /// Feeds the record of listening what the pipeline is doing now. A
    /// failure that retries by itself, or waits for Wi-Fi, keeps it; one
    /// reported with the stopped-captions notice ends it like a stop.
    private func updateListeningRecord(stopped: StoppedCaptionsNotice.Cause?) {
        guard let listeningRecorder else { return }
        listeningRecorder.phaseChanged(pipeline.phase, stopped: stopped, soundsOnly: pipeline.soundsOnlyShown)
        if listeningRecorder.isRecording {
            guard listeningKeepAliveTask == nil else { return }
            listeningKeepAliveTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: ListeningRecorder.keepAliveInterval)
                    guard !Task.isCancelled, let self else { return }
                    self.listeningRecorder?.keepAlive()
                }
            }
        } else {
            listeningKeepAliveTask?.cancel()
            listeningKeepAliveTask = nil
        }
    }

    public func dismissListeningCut() {
        listeningCut = nil
    }

    /// The longest a closing app waits for its last lines to be saved, in
    /// seconds. iOS gives it about five. A busy phone can need more than
    /// one, and what isn't saved by then is lost.
    var closingSaveWait: TimeInterval = 3

    /// The app is being ended on purpose, not cut off.
    public func appWillTerminate() {
        if calls.currentCall != nil { calls.hangUp() }
        listeningKeepAliveTask?.cancel()
        listeningKeepAliveTask = nil
        autosaveTask?.cancel()
        autosaveTask = nil
        // Listening can continue after the background save. Queue the last
        // lines behind any autosave while the lock screen is being cleared.
        let deadline = DispatchTime.now() + closingSaveWait
        let saved = DispatchGroup()
        if pipeline.phase.isListening, let record = historyRecord(ended: true) {
            saved.enter()
            historyWriter.saveInBackground(making: record) { saved.leave() }
        }
        listeningRecorder?.endNow()
        lockScreen?.appWillTerminate()
        _ = saved.wait(timeout: deadline)
    }

    /// Posts or withdraws the "download paused" notification to match
    /// whether the model download is running now (see
    /// `DownloadBackgroundedNotice`).
    private func checkDownloadBackgrounded() {
        switch downloadBackgrounded.update(
            isDownloading: DownloadBackgroundedNotice.isDownloading(pipeline.phase)
                && DownloadBackgroundedNotice.pausesWhenAway(variant: settings.whisperModelVariant),
            appIsActive: isAppActive,
            isEnabled: settings.notifyWhenInBackground
        ) {
        case .post(let content)?:
            postNotification?(content)
        case .withdraw(let identifier)?:
            withdrawNotification?(identifier)
        case nil:
            break
        }
    }

    /// Speech models may download over cellular data.
    public var allowCellularModelDownload: Bool {
        get { settings.allowCellularModelDownload }
        set {
            revokeCellularDownloads(from: settings.allowCellularModelDownload, to: newValue)
            settings.allowCellularModelDownload = newValue
            persist()
            Task { await pipeline.setAllowCellularModelDownload(newValue) }
        }
    }

    /// Only turning the switch off takes permission back from downloads
    /// already going, one-off approvals included, as in the pipeline.
    private func revokeCellularDownloads(from wasAllowed: Bool, to isAllowed: Bool) {
        if wasAllowed, !isAllowed { modelStore.cellularPolicy.revoke() }
    }

    /// "Download now" while the model waits for Wi-Fi.
    public func approveCellularDownload() async {
        await pipeline.approveCellularDownload()
    }

    /// What the wait for Wi-Fi offers besides a cellular download.
    public var builtInWhileWaitingOffer: BuiltInWhileWaiting.Offer {
        BuiltInWhileWaiting.offer(phase: pipeline.phase, chosen: settings, network: pipeline.networkConditions, worksOnDevice: builtInWorksOnDevice)
    }

    /// "Captions now with the phone's built-in recognition" while the
    /// model waits for Wi-Fi; her chosen model stays chosen.
    public func captionWithBuiltInWhileWaiting() async {
        await pipeline.captionWithBuiltInWhileWaiting(settings: settings)
        historySessionDidChangePhase()
    }

    public var notifyWhenInBackground: Bool {
        get { settings.notifyWhenInBackground }
        set {
            settings.notifyWhenInBackground = newValue
            backgroundAlerts.isEnabled = newValue
            observeWarnings()
            persist()
        }
    }

    public var quietHours: QuietHours {
        get { settings.quietHours }
        set {
            settings.quietHours = newValue
            backgroundAlerts.quietHours = newValue
            persist()
        }
    }

    private func postAwayAlert(_ content: AlertNotificationContent) {
        guard let postNotification else { return }
        postNotification(content)
        // An alert can go out while iOS is still answering the first settings query.
        let awaitingFirstCheck = notificationReach == nil && notificationsRefreshGeneration > 0
        if !content.isQuiet, awaitingFirstCheck || notificationReach == .full || notificationReach == .unlockedOnly {
            pipeline.ignoreNotificationRing()
        }
    }

    /// The battery is running low while captions run. On screen the
    /// banner says so; with the phone put away it becomes a notification.
    public func batteryWarningRaised(_ warning: BatteryWarning) {
        guard !isAppActive, settings.notifyWhenInBackground else { return }
        postAwayAlert(warning.notificationContent)
        batteryNoticePosted = true
    }

    /// The phone is charging (or captions stopped): a posted warning would
    /// otherwise sit on the lock screen for hours.
    public func batteryCleared() {
        guard batteryNoticePosted else { return }
        batteryNoticePosted = false
        withdrawNotification?(BatteryWarning.notificationIdentifier)
    }

    private func alertRaised(sound alert: SoundAlert) {
        let now = Date().timeIntervalSince1970
        awaySound.heard(alert, at: now, appIsActive: isAppActive)
        keepAwaySound()
        guard let content = backgroundAlerts.notification(
            for: alert, appIsActive: isAppActive, now: now, utcOffsetSeconds: TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: now))
        ) else { return }
        postAwayAlert(content)
        postedAlertNotificationIDs.insert(content.identifier)
    }

    private func alertRaised(keywords hits: [KeywordHit], in segment: TranscriptSegment) {
        let now = Date().timeIntervalSince1970
        let utcOffsetSeconds = TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: now))
        for hit in hits {
            if let content = backgroundAlerts.notification(
                for: hit, lineText: segment.text, appIsActive: isAppActive, now: now, utcOffsetSeconds: utcOffsetSeconds
            ) {
                postAwayAlert(content)
                postedAlertNotificationIDs.insert(content.identifier)
                if !isAppActive, !notificationsBlocked { keywordsNotifiedWhileAway.insert(hit.match.alertID) }
            }
            // Heard while the app was away, its word a notification since
            // she left: coming back must not buzz or show its pill as if the
            // name had just been said. One that never went out (alerts with
            // the screen off turned off, quiet hours, Ozen's notifications
            // turned off in iOS) is still news to her, and was marked handled
            // all the same: nothing told her at all.
            if !isAppActive, keywordsNotifiedWhileAway.contains(hit.match.alertID) {
                handledKeywordHitIDs.insert(hit.id)
            }
        }
    }

    // MARK: - Passthroughs the views read constantly

    public var phase: PipelinePhase { pipeline.phase }
    public var segments: [TranscriptSegment] { pipeline.segments }
    public var availableInputs: [AudioInputDescriptor] { pipeline.availableInputs }
    public var selectedInputUID: String? { pipeline.selectedInputUID }
    public var isListening: Bool { pipeline.phase.isListening }
    public var isListeningForSoundsOnly: Bool { pipeline.isListeningForSoundsOnly }
    public var inputLevel: Float { pipeline.inputLevel }
    public var stats: PipelineStats { pipeline.stats }
    /// For views that only need to hear of finished lines (see
    /// `CaptionPipeline.committedLineCount`).
    public var committedLineCount: Int { pipeline.committedLineCount }
    public var keywordHits: [KeywordHit] { pipeline.keywordHits }
    public var keywordHitSegmentIDs: Set<UUID> { pipeline.keywordHitSegmentIDs }
    public var soundAlerts: [SoundAlert] { pipeline.soundAlerts }
    public var screenSoundAlert: SoundAlert? { pipeline.screenSoundAlert }
    public var currentScreenSoundAlert: SoundAlert? { pipeline.currentScreenSoundAlert }
    public var bannerSoundAlert: SoundAlert? { pipeline.bannerSoundAlert }
    public func bannerSecondsLeft(for alert: SoundAlert) -> Double { pipeline.bannerSecondsLeft(for: alert) }
    public var microphoneDrop: MicrophoneDropNotice { pipeline.microphoneDrop }
    /// Whether captions are coming in now: a phone call leaves the phase
    /// on listening while it holds the microphone.
    public var captionsAreRunning: Bool { pipeline.phase.isListening && !isInterruptedBySystem }

    public func dismissMicrophoneDrop() {
        pipeline.dismissMicrophoneDrop()
    }

    public var routedElsewhere: RoutedElsewhere? { pipeline.routedElsewhere }

    public func dismissRoutedElsewhere() {
        pipeline.dismissRoutedElsewhere()
    }

    public var selectedInput: AudioInputDescriptor? {
        availableInputs.first { $0.uid == selectedInputUID }
    }

    // MARK: - Onboarding

    public var hasCompletedOnboarding: Bool { settings.hasCompletedOnboarding }

    /// The language the app's words are in right now: the setting, with
    /// "like the phone" worked out from the phone's languages.
    public private(set) var uiLanguage: UILanguage = Localization.language

    /// Whether the language setting is also handed to iOS, for the words
    /// it draws itself (a swipe's "Delete", "Cancel" beside the search
    /// field): on a phone in Hebrew they stayed Hebrew in an English Ozen.
    /// iOS reads it at launch. Off for screenshots and tests, where each
    /// launch would leave its language to the next.
    public var writesSystemLanguage = false

    /// Puts the language setting into effect. Called at launch, when the
    /// setting changes and when the app comes back (the phone's language
    /// may have changed meanwhile).
    public func applyAppLanguage(preferredLanguages: [String]? = nil) {
        if writesSystemLanguage {
            SystemLanguage.apply(settings.appLanguage, to: .standard)
        }
        let language = settings.appLanguage.resolved(preferredLanguages: preferredLanguages ?? Locale.preferredLanguages)
        Localization.language = language
        guard uiLanguage != language else { return }
        uiLanguage = language
        refreshLockScreen()
        // The expiry reminder is written out when scheduled; a week-long run
        // would otherwise deliver it in the language it was scheduled in.
        InstallExpiryStatus.shared.refreshReminder()
    }

    public func setAppLanguage(_ language: AppLanguage) {
        guard settings.appLanguage != language else { return }
        settings.appLanguage = language
        persist()
        applyAppLanguage()
    }

    private func preparePhone() {
        // A temporary choice made on the stand-in would be merged into
        // the person's saved settings when the file becomes readable.
        guard !settingsStore.isUnreadable else { return }
        let previous = settings.deviceModelCheck
        let device = DeviceModelTable.currentDeviceName
        settings = settings.preparedForLaunch(on: device) { DeviceModelTable.check(measurement: nil) }
        // A check saved before the memory was kept would otherwise go on
        // recommending a model a 3 GB iPad can't hold until it is redone.
        if let filled = DeviceModelAdvisor.withMemory(settings.deviceModelCheck, onDevice: device, memoryBytes: DeviceModelTable.memoryBytes) {
            settings.deviceModelCheck = filled
        }
        if previous != settings.deviceModelCheck { persist() }
    }

    /// The walkthrough's model page checks the phone; Skip jumps past it,
    /// so ending the walkthrough checks a phone nobody checked first, and a
    /// model nobody picked then still follows the phone's own list.
    public func checkPhoneIfNeverChecked(modelPicked: Bool = false) async {
        guard !walkthroughRanBefore else { return }
        let before = settings.whisperModelVariant
        await testThisPhone()
        guard settings.whisperModelVariant == before, let check = settings.deviceModelCheck,
              let fitted = DeviceModelAdvisor.variantAfterFirstCheck(current: before, language: settings.spokenLanguage, check: check, picked: modelPicked)
        else { return }
        await setWhisperModel(fitted)
    }

    public func completeOnboarding(microphoneDenied: Bool = false) {
        if microphoneDenied { hasHandledLaunch = true }
        settings.hasCompletedOnboarding = true
        persist()
    }

    /// The walkthrough has run on this phone before: its model page, or
    /// Skip, checked the phone, and the check is saved. Shown again, the
    /// model in use is one the person settled on, and the model page keeps
    /// it (`WhisperModelCatalog.walkthroughReplaces`). Read from the saved
    /// settings rather than kept in memory, so it still holds when the app
    /// ended halfway through the walkthrough shown again.
    public var walkthroughRanBefore: Bool { settings.deviceModelCheck != nil }

    /// Leaving the caption screen for the walkthrough: captions stop (and
    /// the conversation so far is saved) rather than keep the microphone
    /// open behind a screen that isn't showing them. Its Start button then
    /// starts them again, as on the first run: the caption screen coming
    /// back counts as a first appearance.
    public func showOnboardingAgain() {
        captionsHeldForRecording = false
        if pipeline.phase != .idle {
            speechPause.userTookControl()
            pipeline.stop()
            historySessionDidChangePhase()
            checkCaptionsStillRunning()
        }
        settings.hasCompletedOnboarding = false
        persist()
        keepOpeningChoice()
        forgetHandPause()
        hasHandledLaunch = false
    }

    /// What the caption screen does the first time it appears. A Siri
    /// request that launched the app shapes it: "stop" starts nothing,
    /// "say" talks first and only then opens the microphone, anything
    /// else starts captions as usual.
    /// True once, for the first appearance of the caption screen in this run.
    public func takeFirstAppearance() -> Bool {
        defer { hasHandledLaunch = true }
        return !hasHandledLaunch
    }

    /// Siri and Shortcuts requests that arrived together, in order. On the
    /// first appearance the first one decides how the app starts (see
    /// `launch(pending:)`); the rest follow as ordinary requests.
    public func handle(pending actions: [AppAction], isFirstAppearance: Bool) async {
        var remaining = actions[...]
        if isFirstAppearance {
            await launch(pending: remaining.popFirst())
        }
        for action in remaining {
            await perform(action)
        }
    }

    public func launch(pending: AppAction?) async {
        if takeModelLoadCrash() {
            switch pending {
            case .speak(let text): reportSpeak(speak(text))
            case .showBigText: isShowingBigText = true
            // The recovery card starts nothing, but "stop captions"
            // is still a pause by hand for the openings after this one.
            case .stopCaptions: pauseByHand()
            case .startCaptions, nil: break
            }
            return
        }
        switch pending {
        case .stopCaptions:
            pauseByHand()
            return
        case .speak(let text):
            let spoken = speak(text)
            reportSpeak(spoken)
            if spoken { await waitUntilSpeechEnds() }
            await startAsLeft()
        case .showBigText:
            // Captions run behind the pad, as they would have anyway.
            isShowingBigText = true
            await startAsLeft()
        case .startCaptions, nil:
            await startAsLeft(askedForCaptions: pending == .startCaptions)
        }
    }

    /// After iOS ended the app, what was left decides: captions, sounds
    /// only, or nothing. "Start captions" from Siri or the Control Center
    /// button always starts captions.
    private func startAsLeft(askedForCaptions: Bool = false) async {
        // Opened by an answer on the iPhone's own call screen. The call
        // brings its captions, and afterwards the phone is as quiet as
        // before it: nobody opened Ozen to listen to the room.
        let isHereForACall = phoneRinging?.ringer.ringsOnThePhone == true && (calls.currentCall != nil || !isAppActive)
        guard askedForCaptions || !isHereForACall else { return }
        let now = Date().timeIntervalSince1970
        switch FirstAppearanceStart.decide(
            askedForCaptions: askedForCaptions,
            pausedAt: openingChoice?.pausedAt(now: now),
            now: now,
            soundsOnlyChosen: openingChoice?.soundsOnlyChosen ?? false,
            soundsOnlyListening: pipeline.isListeningForSoundsOnly
        ) {
        case .captions: await start()
        case .soundsOnly: await listenForSoundsOnly(broughtBack: true)
        case .stayStopped: break
        }
    }

    /// Polls rather than listens: the synthesizer's callbacks already
    /// drive the resume logic, and this is only used once, at launch.
    public func waitUntilSpeechEnds(timeoutSeconds: Double = 120) async {
        guard let synthesizer else { return }
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        // Give a just-queued utterance a moment to register as busy.
        try? await Task.sleep(for: .milliseconds(100))
        while synthesizer.isBusy, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(150))
        }
        let generation = speechPause.generation
        try? await Task.sleep(for: .seconds(SpeakingOutputRoute.settleSeconds()))
        if !synthesizer.isBusy { SpeakingOutputRoute.finishSpeaking(generation: generation) }
    }

    public func requestMicrophonePermission() async -> AudioPermission {
        await pipeline.requestMicrophonePermission()
    }

    // MARK: - App actions (Siri, Shortcuts)

    /// Something asked for from outside the UI — a Siri phrase, a
    /// Shortcuts automation — carried out as if the matching button had
    /// been tapped.
    public func perform(_ action: AppAction) async {
        switch action {
        case .startCaptions:
            captionsAskedToFront = true
            captionsHeldForRecording = false
            if !usesRemoteCaptions { modelLoadCrash = nil }
            forgetHandPause()
            // Paused while the phone talks: captions come back by themselves
            // when it's done. Opening the microphone now would caption the
            // phone's own sentence. A phone that has gone quiet without
            // saying so is not talking, and asking is then the way out.
            if captionsHeldForSpeech {
                if synthesizer?.isBusy == true { break }
                speechPause.userTookControl()
            }
            if pipeline.phase == .paused {
                await pipeline.resume(settings: settings)
            } else if !pipeline.phase.isListening && !pipeline.phase.isTransitioning {
                await pipeline.start(settings: settings)
            }
            historySessionDidChangePhase()
        case .stopCaptions:
            await stopCaptions(byHand: true)
        case .speak(let text):
            reportSpeak(speak(text))
        case .showBigText:
            isShowingBigText = true
        }
    }

    /// `byHand`: Siri's or a Shortcut's "stop captions", which counts as a
    /// pause by hand. A stop that only makes room for a recording being
    /// transcribed does not: captions come back when it ends, and after
    /// iOS ended the app meanwhile they start as usual.
    public func stopCaptions(byHand: Bool) async {
        captionsHeldForRecording = false
        speechPause.userTookControl()
        await saveFitMeasurementIfReady()
        pipeline.stop()
        if byHand { pauseByHand() }
        keepOpeningChoice()
        historySessionDidChangePhase()
        checkCaptionsStillRunning()
    }

    // MARK: - Lifecycle

    /// Read once per run, and only for a load of the model in use: a
    /// recording transcribed with another model leaves its own note.
    private func takeModelLoadCrash() -> Bool {
        let current = settings.whisperModelVariant
        let remote = usesRemoteCaptions
        let eligible = remote || settings.engine == .whisperKit
        guard modelLoadingMarker.takeAtLaunch(current: current, keepingMatch: eligible), eligible else { return false }
        let check = DeviceModelTable.check(measurement: DeviceModelAdvisor.timingToKeep(from: settings.deviceModelCheck, onDevice: DeviceModelTable.currentDeviceName))
        let lighter = ModelLoadCrash.lighter(current: current, language: settings.spokenLanguage, check: check)
        guard remote || WhisperModelCatalog.option(for: current) != nil else {
            modelLoadingMarker.release()
            return false
        }
        modelLoadCrash = (current, lighter)
        return !remote
    }

    func retryCrashedModel(_ variant: String) async {
        guard visibleModelLoadCrash == variant else { return }
        if usesRemoteCaptions {
            modelLoadCrash = nil
            await retry()
        } else {
            await start()
        }
    }

    public func acceptModelLoadCrashOffer() async {
        guard let lighter = modelLoadCrashOffer else { return }
        await setWhisperModel(lighter, byHand: true)
        guard settings.whisperModelVariant == lighter else { return }
        if settings.engine == .whisperKit { await start() } else if phase.failure != nil { await retry() }
    }

    public func start() async {
        if !usesRemoteCaptions { modelLoadCrash = nil }
        forgetHandPause()
        await pipeline.start(settings: settings)
        historySessionDidChangePhase()
    }

    /// A failed row retries just the download. A switch offer still selects
    /// the model and returns true if it needs confirmation first.
    public func modelRowTapped(_ variant: String, isInstalled: Bool, explicitSwitch: Bool = false) async -> Bool {
        switch failedModelDownloads.rowAction(
            variant, installed: isInstalled, selected: settings.whisperModelVariant == variant,
            listening: isListening, explicitSwitch: explicitSwitch
        ) {
        case .confirmSwitch: return true
        case .choose: await chooseModel(variant)
        case .retryDownload: downloadPickedModel(variant, retryOnly: true)
        }
        return false
    }

    public func chooseModel(_ variant: String) async {
        let changes = settings.whisperModelVariant != variant
        await setWhisperModel(variant, byHand: true)
        if changes {
            if settings.whisperModelVariant == variant { downloadPickedModel(variant) }
        } else {
            switch ModelRowTap.onSelectedModel(
                failure: pipeline.phase.failure?.engineUnavailability?.kind,
                captionsIdle: pipeline.phase == .idle,
                installed: modelStore.isInstalled(variant)
            ) {
            case .retryCaptions: await retry()
            case .startCaptions: await start()
            case .downloadModel: downloadPickedModel(variant)
            case .nothing: break
            }
        }
    }

    /// Starts the download of a model just picked while captions are
    /// stopped, paused or failed (`ModelDownloadGate.startsOnPick`). It goes through
    /// the store's shared downloads, so captions started meanwhile join it,
    /// and the model screen shows its progress like any running download.
    /// A retry from a failed row leaves the selection and captions alone.
    private func downloadPickedModel(_ variant: String, retryOnly: Bool = false) {
        let store = modelStore
        guard let option = WhisperModelCatalog.option(for: variant),
              ModelDownloadGate.startsOnPick(
                  onPhoneEngine: settings.engine == .whisperKit,
                  phase: pipeline.phase,
                  installed: store.isInstalled(variant),
                  shortfallMegabytes: StorageSpaceGate.shortfallMegabytes(
                      downloadMegabytes: option.remainingInstallMegabytes(onDiskBytes: store.sizeOnDisk(of: variant)),
                      availableBytes: DeviceStorage.availableBytes()
                  ),
                  network: pipeline.networkConditions,
                  allowCellular: settings.allowCellularModelDownload,
                  retryOnly: retryOnly
              )
        else { return }
        let allowCellular = settings.allowCellularModelDownload
        let mark = store.cellularPolicy.mark
        Task { [weak self] in
            _ = await self?.fetchModel(variant, allowCellular: allowCellular, since: mark)
        }
    }

    /// Models whose download from the model screen or a language switch
    /// failed, so their rows say so (`FailedModelDownloads`); a try that was
    /// stopped on purpose is not one.
    public private(set) var failedModelDownloads = FailedModelDownloads()

    public func clearModelDownloadFailure(_ variant: String) {
        failedModelDownloads.forget(variant)
    }

    public func modelBeingDeleted(_ variant: String) {
        failedModelDownloads.appStopping(variant)
    }

    public func modelsInstalled(_ installed: Set<String>) {
        guard !failedModelDownloads.variants.isDisjoint(with: installed) else { return }
        failedModelDownloads.forget(installed: installed)
    }

    private func noteDownloadRunning(in phase: PipelinePhase) {
        guard let progress = phase.preparationProgress, progress.stage == .downloadingModel,
              let variant = progress.detail, failedModelDownloads.hasFailed(variant)
        else { return }
        failedModelDownloads.forget(variant)
    }

    private func fetchModel(_ variant: String, allowCellular: Bool, since mark: Int) async -> Bool {
        let run = failedModelDownloads.started(variant)
        do {
            _ = try await modelStore.download(variant: variant, allowCellular: allowCellular, since: mark) { _ in }
            failedModelDownloads.ended(variant, run: run, error: nil)
            return true
        } catch {
            failedModelDownloads.ended(variant, run: run, error: Task.isCancelled ? CancellationError() : error)
            return false
        }
    }

    public func retry() async {
        forgetHandPause()
        await pipeline.retryAfterTap(settings: settings)
        historySessionDidChangePhase()
    }

    /// The retry Ozen makes by itself when the app comes back to the screen
    /// with captions failed (a permission just granted in the phone's
    /// Settings). Not the person's start: it starts nothing over a pause by
    /// hand, and leaves the pause where it is.
    public func retryComingBack() async {
        guard !handPauseHolds else { return }
        await pipeline.retryAfterTap(settings: settings)
        historySessionDidChangePhase()
    }

    public var soundsOnlyStarts: Int { pipeline.soundsOnlyStarts }

    var canChooseSoundsOnly: Bool {
        soundAlertPreferences.isEnabled && !pipeline.isRecordingVoice &&
            !pipeline.soundsOnlyWaitsForCall &&
            (!pipeline.soundsOnlyChosen || (captionsHeldForRecording && pipeline.isListeningForSoundsOnly))
    }

    /// For the night: captions stop and the speech model is let go, while
    /// sound alerts keep listening (see `CaptionPipeline.listenForSoundsOnly`).
    /// `broughtBack`: the saved night choice coming back at the first
    /// opening after iOS ended the app, not a tap: a microphone that will
    /// not open is tried again and does not end the choice.
    public func listenForSoundsOnly(forRecording: Bool = false, broughtBack: Bool = false) async {
        let manual = !forRecording && !broughtBack
        guard !manual || canChooseSoundsOnly else { return }
        captionsHeldForRecording = forRecording
        if !forRecording { forgetHandPause() }
        speechPause.userTookControl()
        if pipeline.phase.isListening {
            // Checking model speed can span a Stop and a new start.
            let step = stepsReachedCount
            await saveFitMeasurementIfReady()
            if manual, step != stepsReachedCount || !pipeline.phase.isListening || !canChooseSoundsOnly { return }
        }
        await pipeline.listenForSoundsOnly(settings: settings, broughtBack: broughtBack, forRecording: forRecording)
        keepOpeningChoice()
        historySessionDidChangePhase()
        checkCaptionsStillRunning()
    }

    public func togglePause(forRecording: Bool = false) async {
        if !forRecording { captionsHeldForRecording = false }
        // Captions coming back from a recording are not the person's start:
        // over a pause by hand they stay stopped, and the pause is kept.
        if forRecording, !pipeline.phase.isListening, handPauseHolds { return }
        speechPause.userTookControl()
        if pipeline.phase == .paused {
            if !forRecording { forgetHandPause() }
            await pipeline.resume(settings: settings)
        } else if pipeline.phase.isListening {
            await saveFitMeasurementIfReady()
            pipeline.pause(releasingAudio: true)
            if !forRecording { pauseByHand() }
        } else if pipeline.phase == .idle {
            if !forRecording { forgetHandPause() }
            await pipeline.start(settings: settings)
        }
        keepOpeningChoice()
        historySessionDidChangePhase()
    }

    /// Marks a line as important, or unmarks it, and saves right away so
    /// the mark isn't lost if the app is closed before the next autosave.
    public func toggleStar(_ segment: TranscriptSegment) {
        setStar(segment, to: !starredSegmentIDs.contains(segment.id))
    }

    /// Gives a line `starring` and saves it right away, also when it has
    /// that state already, so its file follows the screen.
    private func setStar(_ segment: TranscriptSegment, to starring: Bool) {
        if starring {
            starredSegmentIDs.insert(segment.id)
        } else {
            starredSegmentIDs.remove(segment.id)
        }
        if let index = pipeline.segments.firstIndex(where: { $0.id == segment.id }),
           index < historySegmentOffset,
           let closed = closedHistorySessions.last(where: { $0.lines.contains(index) }) {
            if settings.saveHistory {
                saveClosed(closed)
            } else if let starred = historyWriter.toggleStarNow(sessionID: closed.id, segmentID: segment.id, to: starring) {
                // Saving is off, but this conversation was saved before and
                // nothing rewrites it now: its file takes the star itself.
                // Before, the star showed nowhere in History and a second
                // tap undid it unseen.
                if starred { starredSegmentIDs.insert(segment.id) } else { starredSegmentIDs.remove(segment.id) }
            }
        } else {
            persistHistory(ended: false, inBackground: true)
        }
    }

    private func saveClosed(_ session: ClosedHistorySession) {
        guard settings.saveHistory else { return }
        let segments = pipeline.segments
        let lines = session.lines.clamped(to: segments.indices)
        let record = TranscriptSessionRecord.make(
            from: Self.historyLines(segments, in: lines, excluding: pipeline.historyExcludedIDs, prefixes: session.publicPrefixes),
            speakerName: { [pipeline] in pipeline.displayName(for: $0) },
            id: session.id,
            startedAt: session.startedAt,
            endedAt: session.endedAt,
            engine: session.engine,
            modelVariant: session.modelVariant,
            inputName: session.inputName,
            starred: starredSegmentIDs,
            languageCode: session.languageCode,
            utcOffsetSeconds: HistoryDays.localOffset(at: session.startedAt),
            timeZoneIdentifier: TimeZone.current.identifier
        )
        saveInBackground(record)
    }

    // MARK: - Lock screen

    /// Brings the lock screen captions up to date (see
    /// `LockScreenCaptionsCoordinator`). Called whenever a line changes,
    /// the phase changes, or the display settings change.
    func refreshLockScreen() {
        lockScreen?.refresh()
    }

    /// False when iOS Settings has Live Activities off for Ozen, so the
    /// lock screen captions setting can't show anything. Read when the
    /// settings screen appears; it isn't observed.
    public var lockScreenCaptionsAllowedBySystem: Bool {
        lockScreen?.display.isAllowedBySystem ?? true
    }

    /// Whether the lines are on the lock screen as far as the app knows,
    /// for the diagnostics report.
    public var lockScreenCaptionsShowing: Bool { lockScreen?.isShowing ?? false }

    /// Why iOS last refused to put them there, for the diagnostics report.
    public var lockScreenCaptionsLastStartFailure: String? { lockScreen?.display.lastStartFailure }

    /// She has seen where the lines she missed begin.
    func acknowledgeAwayLines() {
        guard !awayCatchUp.isAcknowledged else { return }
        awayCatchUp.acknowledge()
    }

    /// Clear after a question that said the lines stay saved in History:
    /// they are saved first, and if that save fails nothing is cleared, so
    /// the question can be asked again saying saving isn't working. Without
    /// this the promise held only for saves before the question. Returns
    /// whether it cleared.
    @discardableResult
    public func clearTranscriptKeepingHistory() -> Bool {
        if settings.saveHistory {
            persistHistory(ended: false)
            if historySaveFailure != nil { return false }
        }
        clearTranscript()
        return true
    }

    /// The question before clearing, as it would be asked now: its words,
    /// and whether they promise the lines a place in History. The screens
    /// keep the one they showed from the moment it opened, as on Android:
    /// Delete used to work the promise out again, so a save failing while
    /// the question said "They stay saved" let the lines go unsaved.
    public var clearQuestion: ClearQuestion {
        ClearQuestion.asked(saving: settings.saveHistory, failing: historySaveFailure != nil)
    }

    /// Delete, answering `question`: kept to what it said. Returns whether
    /// it cleared; false when the save it promised failed, so the question
    /// can be asked again.
    @discardableResult
    public func clear(after question: ClearQuestion) -> Bool {
        guard question.keepsHistory else {
            clearTranscript()
            return true
        }
        return clearTranscriptKeepingHistory()
    }

    public func clearTranscript() {
        recentConversation = nil
        awayCatchUp.clear()
        persistHistory(ended: true)
        starredSegmentIDs = []
        closedHistorySessions = []
        pipeline.clearTranscript()
        historySessionID = UUID()
        historySegmentOffset = 0
        historySessionStartedAt = pipeline.phase.isListening ? Date().timeIntervalSince1970 : nil
    }

    // MARK: - Inputs

    /// Switches microphone and remembers the choice, even when the switch
    /// didn't take: a microphone still connecting is used as soon as the
    /// system offers it. Returns whether it is in use now.
    @discardableResult
    public func selectInput(uid: String) -> Bool {
        let switched = pipeline.selectInput(uid: uid)
        settings.preferredInputUID = uid
        persist()
        return switched
    }

    public func refreshInputs() {
        pipeline.refreshInputs()
    }

    // MARK: - Engine & model (restart the pipeline)

    public func setEngine(_ kind: TranscriptionEngineKind) async {
        guard settings.engine != kind else { return }
        // A beam change still settling would otherwise restart the new
        // engine a second time, a second after this switch.
        beamRestart?.cancel()
        settings.engine = kind
        persist()
        if kind == .whisperKit, visibleModelLoadCrash != nil {
            // Switching engines must not implicitly retry the last failed load.
            takenUpRestart?.cancel()
            takenUpRestart = nil
            await stopCaptions(byHand: false)
            return
        }
        await restartIfRunning()
    }

    /// Every engine is told the language, so captions running on any of
    /// them start again in the new one.
    public func setSpokenLanguage(_ language: UILanguage) async {
        guard settings.spokenLanguage != language else { return }
        let dropped = deferredModel.supersede()
        let request = deferredModel.request
        languageModelDownload?.cancel()
        let current = settings.whisperModelVariant
        let follows = settings.followsRecommendation(into: language, kept: dropped.kept)
        var fetch: String?
        // A phone on the old language's recommended model takes the new
        // one's along; a model chosen by hand stays.
        if follows {
            settings.handPickedWhisperVariant = nil
            let fitted = DeviceModelAdvisor.recommendedVariant(for: language, on: settings.deviceModelCheck)
            let store = modelStore
            if PhoneModelLanguage.downloadsFirst(fitted, over: current, language: language, isInstalled: { store.isInstalled($0) }) {
                fetch = fitted
            } else {
                settings.whisperModelVariant = fitted
            }
        }
        settings.spokenLanguage = language
        persist()
        if let fetch { deferredModel.wait(for: fetch, keeping: current) }
        await stopDownload(of: dropped.wanted, besides: fetch)
        await restartIfRunning()
        if let fetch, deferredModel.isCurrent(request) { downloadThenSwitch(to: fetch, request: request) }
    }

    private var deferredModel = DeferredModelSwitch()
    private var languageModelDownload: Task<Void, Never>?

    private func stopDownload(of abandoned: String?, besides fetch: String?) async {
        let needed = [fetch, settings.whisperModelVariant, backupModelVariant]
        guard let variant = DeferredModelSwitch.toStop(abandoned, stillNeeded: needed) else { return }
        failedModelDownloads.appStopping(variant)
        await modelStore.cancelDownload(variant: variant)
    }

    /// The model in use keeps running, with its note, until the one that can
    /// write the new language is on the phone: offline it stays, and the model
    /// screen offers the other.
    private func downloadThenSwitch(to variant: String, request: Int) {
        let allowCellular = settings.allowCellularModelDownload
        let mark = modelStore.cellularPolicy.mark
        languageModelDownload = Task { [weak self] in
            let fetched = await self?.fetchModel(variant, allowCellular: allowCellular, since: mark)
            guard fetched == true, let self, !Task.isCancelled,
                  self.deferredModel.take(request, current: self.settings.whisperModelVariant)
            else { return }
            await self.setWhisperModel(variant)
        }
    }

    public func setWhisperModel(_ variant: String, byHand: Bool = false) async {
        let picked = deferredModel.pickByHand()
        await stopDownload(of: picked.wanted, besides: variant)
        guard deferredModel.isLatestPick(picked.pick) else { return }
        let hand = byHand ? variant : nil
        let remembered = settings.handPickedWhisperVariant != hand
        settings.handPickedWhisperVariant = hand
        guard settings.whisperModelVariant != variant else {
            if remembered { persist() }
            return
        }
        modelLoadCrash = nil
        if let check = settings.deviceModelCheck, check.deviceName == DeviceModelTable.currentDeviceName,
           let chosen = WhisperModelCatalog.option(for: variant),
           DeviceModelAdvisor.warns(about: DeviceModelAdvisor.fit(of: chosen, on: check)) {
            rememberModelFitDismissal(of: variant)
        }
        settings.whisperModelVariant = variant
        persist()
        if settings.engine == .whisperKit {
            await restartIfRunning()
        } else {
            pipeline.setWhisperModelVariant(variant)
        }
    }

    public func setCloudModel(_ model: String) async {
        guard settings.cloudModel != model else { return }
        settings.cloudModel = model
        persist()
        if settings.engine == .cloud {
            await restartIfRunning()
        }
    }

    public func setCloudProvider(_ provider: CloudProvider) async {
        guard settings.cloudProvider != provider else { return }
        settings.cloudProvider = provider
        persist()
        if settings.engine == .cloud {
            await restartIfRunning()
        }
    }

    /// The last check of each service's saved key while the app runs.
    /// Kept in Settings' own state it was gone once Settings closed, and a
    /// refused key then read as a green "Key saved on the phone" alone.
    public var cloudKeyChecks: [CloudProvider: CloudKeyCheck] = [:]

    /// A cloud key was saved or removed in Settings. The engine reads
    /// it at every start, so a running or failed session just starts again.
    public func cloudKeyChanged() async {
        if settings.engine == .cloud {
            await restartIfRunning()
        }
    }

    /// Writes the address at once and says whether it reached the disk and
    /// whether it differs from the one before. Unchanged counts as written
    /// unless the last write failed, then it is written again. Nothing here
    /// waits for a restart, so what is said about the write is not late.
    public func storeHomeServerAddress(_ address: String) -> (written: Bool, changed: Bool) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard settings.homeServerAddress != trimmed else {
            return (settingsSaveError == nil || persist(), false)
        }
        settings.typeHomeServerAddress(trimmed)
        let written = persist()
        // The restart that follows carries the current beam too: one still
        // settling from the slider would only reconnect a second time.
        beamRestart?.cancel()
        return (written, true)
    }

    /// Captions on the home computer start again with a changed address.
    public func restartForHomeServerAddress() async {
        if settings.engine == .homeServer {
            await restartIfRunning()
        }
    }

    /// Whether the setting reached the disk.
    @discardableResult
    public func setHomeServerAddress(_ address: String) async -> Bool {
        let result = storeHomeServerAddress(address)
        if result.changed {
            await restartForHomeServerAddress()
        }
        return result.written
    }

    /// What closing Settings stored: used to start captions again once.
    public struct HomeServerEntriesStored: Equatable {
        public var addressChanged = false
        public var codeSaved = false
        public var codeFailed = false
        /// The phone could not write the address: it would revert after a relaunch.
        public var addressFailed = false
        public var needsRestart: Bool { addressChanged || codeSaved }
    }

    /// Stores a typed address and a typed pairing code without restarting
    /// anything, so closing Settings with both unsaved restarts captions
    /// once (`restartForHomeServerEntries`), not once for each.
    public func storeHomeServerEntries(address: String?, code: String) -> HomeServerEntriesStored {
        var stored = HomeServerEntriesStored()
        if let address {
            let result = storeHomeServerAddress(address)
            stored.addressChanged = result.changed
            stored.addressFailed = !result.written
        } else if settingsSaveError != nil {
            // An address kept only in memory by a failed write is written again, not taken for saved.
            stored.addressFailed = !storeHomeServerAddress(settings.homeServerAddress).written
        }
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            stored.codeSaved = saveHomeServerCode(trimmed)
            stored.codeFailed = !stored.codeSaved
        }
        if stored.codeSaved {
            callsChanged()
            beamRestart?.cancel()
        }
        return stored
    }

    public func restartForHomeServerEntries(_ stored: HomeServerEntriesStored) async {
        if stored.needsRestart, settings.engine == .homeServer {
            await restartIfRunning()
        }
    }

    /// "Test connection" after `storeHomeServerEntries`: captions start
    /// again once for what was stored, then the connection is tried.
    /// Nil when a typed code could not be saved: the code saved before
    /// would be tested instead, and a "Connected" would suggest the new
    /// pairing works, so Settings only says the code wasn't saved.
    public func restartThenCheckHomeServer(
        _ stored: HomeServerEntriesStored,
        check: (() async -> HomeServerCheck)? = nil
    ) async -> HomeServerCheck? {
        await restartForHomeServerEntries(stored)
        if stored.codeFailed { return nil }
        #if DEBUG
        if let forced = homeServerCheckForScreenshots { return forced }
        #endif
        if let check { return await check() }
        return await checkHomeServer()
    }

    /// A pairing link from a home computer's QR code, waiting for someone
    /// to confirm it (see `HomeServerPairing`).
    public var pendingPairing: HomeServerPairing?
    /// The phone refused to keep a confirmed pairing code: without saying
    /// so, the "Connect" she tapped looked like it worked while captions
    /// stayed where they were.
    public var pairingSaveFailed = false
    @ObservationIgnored var saveHomeServerCode: (String) -> Bool = HomeServerCodeStore.save

    /// A pairing link arrived damaged (a copy-paste cut it short, or the
    /// scan misread it): before, nothing at all happened.
    public var pairingLinkBroken = false
    /// A whole pairing link turned down for pointing at a plain or unpinned
    /// home address (see `HomeServerPairing.linkMayPair`).
    public var pairingLinkRefused = false

    public func openURL(_ url: URL) {
        // A pairing already waiting for a yes stays: a newer link would
        // change the computer under the Connect button as she taps it.
        guard pendingPairing == nil else { return }
        pendingPairing = HomeServerPairing(url: url)
        pairingLinkRefused = HomeServerPairing.isRefusedLink(url)
        pairingLinkBroken = pendingPairing == nil && !pairingLinkRefused && HomeServerPairing.isPairingLink(url)
    }

    /// Saves the confirmed pairing and switches captions to that computer.
    /// False when the phone refused to keep the code.
    @discardableResult
    public func acceptPendingPairing() async -> Bool {
        guard let pairing = pendingPairing else { return false }
        return await accept(pairing)
    }

    /// The pairing the confirmation showed, handed over by its button. Read
    /// back from `pendingPairing` instead, "Connect" did nothing: closing
    /// the alert clears it before the button's task runs. And a second code
    /// scanned while the alert was up would have been the one used, under
    /// the first computer's name.
    @discardableResult
    public func accept(_ pairing: HomeServerPairing) async -> Bool {
        pendingPairing = nil
        guard saveHomeServerCode(pairing.code) else {
            pairingSaveFailed = true
            return false
        }
        settings.usePairing(pairing)
        settings.engine = .homeServer
        adoptFittingBackupSelection()
        persist()
        backupOfferedAfterPairing = BackupModel.shouldOfferAfterPairing(
            status: backupModelStatus,
            wantedVariant: settings.whisperModelVariant,
            language: settings.spokenLanguage,
            memoryBytes: DeviceModelTable.memoryBytes
        )
        beamRestart?.cancel()
        await restartIfRunning()
        return true
    }

    /// How the phone introduces itself to the home computer, so its log
    /// shows which build came by.
    nonisolated static var homeServerClient: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
        return "Ozen \(version), iOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
    }

    /// Whether a report can go straight to the home computer: it is set up.
    public var canSendReportToHomeServer: Bool {
        HomeServer.url(from: settings.homeServerAddress) != nil && HomeServerCodeStore.read() != nil
    }

    /// Sends the diagnostics report to the home computer, which keeps it
    /// in its reports folder. True once the computer says it was saved.
    public func sendReportToHomeServer(_ text: String) async -> Bool {
        let engine = HomeServerEngine(
            address: settings.homeServerAddress,
            token: { HomeServerCodeStore.read() },
            connector: URLSessionHomeServerConnector(),
            client: Self.homeServerClient,
            certificatePin: settings.homeServerCertificatePin
        )
        return await engine.sendReport(text, languageCode: settings.languageCode)
    }

    /// "Test connection": says hello to the saved address with the saved
    /// code, the way captions would, and times the answer.
    public func checkHomeServer() async -> HomeServerCheck {
        let (releases, answered) = AsyncStream.makeStream(of: (String, String?).self)
        let engine = HomeServerEngine(
            address: settings.homeServerAddress,
            token: { HomeServerCodeStore.read() },
            connector: URLSessionHomeServerConnector(),
            client: Self.homeServerClient,
            certificatePin: settings.homeServerCertificatePin,
            onRelease: { answered.yield(($0, $1)) }
        )
        let clock = ContinuousClock()
        let start = clock.now
        let availability = await engine.checkAvailability(languageCode: settings.languageCode)
        let elapsed = start.duration(to: clock.now)
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        // Taken in before returning: Settings says "out of date" along
        // with the result it is about to speak.
        answered.finish()
        for await (address, release) in releases {
            homeServerAnswered(address: address, release: release)
        }
        return HomeServerCheck(availability: availability, seconds: seconds)
    }

    // MARK: - Backup model

    /// The phone's own model, fetched while captions come from the home
    /// computer: covering for a computer that doesn't answer is skipped
    /// while that model still needs a download, so without it captions
    /// just stop.
    public private(set) var backupModelProgress: Double?
    /// Set when a new pairing leaves the phone without its own model and
    /// one could be downloaded now: the app asks once whether to fetch it.
    public var backupOfferedAfterPairing = false
    /// Set when the offered download could not start any more (the network or room changed while the offer was open).
    public var backupOfferRefused = false
    /// The model that download is fetching: another can be picked in
    /// Models meanwhile, and the progress must stay on the right row.
    public private(set) var backupModelVariant: String?
    /// The model whose backup download failed: another model picked since
    /// has not failed, and its row must not say so.
    private var backupModelFailedVariant: String?
    /// Bumped after a download ends so the installed check is read again.
    private var backupModelChecks = 0

    private func adoptFittingBackupSelection() {
        guard let fitting = BackupModel.selectionForBackup(
            selected: settings.whisperModelVariant,
            language: settings.spokenLanguage,
            memoryBytes: DeviceModelTable.memoryBytes
        ), fitting != settings.whisperModelVariant else { return }
        settings.whisperModelVariant = fitting
        settings.handPickedWhisperVariant = nil
    }

    public var backupModelOption: WhisperModelOption? {
        BackupModel.variantToOffer(wanted: settings.whisperModelVariant, language: settings.spokenLanguage, memoryBytes: DeviceModelTable.memoryBytes)
    }

    public var backupOfferMegabytes: Int {
        guard let option = backupModelOption else { return 0 }
        return modelStore.isInstalled(option.variant) ? BackupTokenizer.downloadMegabytes : option.sizeMB
    }

    public var backupModelStatus: BackupModelStatus {
        _ = backupModelChecks
        guard let option = backupModelOption else { return .notNeeded }
        let variant = option.variant
        let needsOnlyTokenizer = modelStore.isInstalled(variant)
        if usesRemoteCaptions, variant == pipeline.heldBackupVariant, needsOnlyTokenizer { return .heldAfterCrash }
        return BackupModel.status(
            engine: settings.engine,
            installed: modelStore.isBackupReady(variant),
            sizeMegabytes: needsOnlyTokenizer ? BackupTokenizer.downloadMegabytes : option.sizeMB,
            downloading: backupModelVariant == variant ? backupModelProgress : nil,
            failed: backupModelFailedVariant == variant,
            shortfallMegabytes: StorageSpaceGate.shortfallMegabytes(
                downloadMegabytes: needsOnlyTokenizer ? BackupTokenizer.downloadMegabytes :
                    option.remainingInstallMegabytes(onDiskBytes: modelStore.sizeOnDisk(of: variant)),
                availableBytes: DeviceStorage.availableBytes()
            ),
            network: pipeline.networkConditions,
            allowCellular: settings.allowCellularModelDownload
        )
    }

    /// A backup for a model picked earlier may still be downloading: this
    /// one starts beside it (the tap did nothing for the whole of that
    /// download), and the rows follow the newest.
    ///
    /// `overCellular`: this one download goes over cellular data, which the
    /// backup row asks about first; the setting for every model stays as it is.
    @discardableResult
    public func downloadBackupModel(overCellular: Bool = false) -> Bool {
        guard BackupModel.canStart(backupModelStatus, overCellular: overCellular), let variant = backupModelOption?.variant else { return false }
        if variant != settings.whisperModelVariant {
            adoptFittingBackupSelection()
            persist()
        }
        let allowCellular = overCellular || settings.allowCellularModelDownload
        backupModelFailedVariant = nil
        backupModelProgress = 0
        backupModelVariant = variant
        let modelStore = modelStore
        let mark = modelStore.cellularPolicy.mark
        Task {
            do {
                try await modelStore.prepareBackup(variant: variant, allowCellular: allowCellular, since: mark) { fraction in
                    Task { @MainActor [weak self] in
                        guard let self, self.backupModelVariant == variant, let shown = self.backupModelProgress else { return }
                        // Whole percents only, all any row shows: the caption
                        // screen reads this too (to keep the phone awake), and
                        // every chunk off the network redrew it, captions and
                        // all, while the backup downloaded.
                        guard Int((fraction * 100).rounded()) != Int((shown * 100).rounded()) else { return }
                        self.backupModelProgress = fraction
                    }
                }
            } catch {
                backupModelFailedVariant = variant
            }
            if backupModelVariant == variant {
                backupModelProgress = nil
                backupModelVariant = nil
            }
            backupModelChecks += 1
        }
        return true
    }

    /// The home server's pairing code was saved or removed in Settings.
    public func homeServerCodeChanged() async {
        callsChanged()
        beamRestart?.cancel()
        if settings.engine == .homeServer {
            await restartIfRunning()
        }
    }

    public func setAllowServerFallback(_ allowed: Bool) async {
        guard settings.allowServerFallbackForAppleSpeech != allowed else { return }
        settings.allowServerFallbackForAppleSpeech = allowed
        persist()
        if settings.engine == .appleSpeech {
            await restartIfRunning()
        }
    }

    private func restartIfRunning() async {
        takenUpRestart?.cancel()
        takenUpRestart = nil
        switch pipeline.phase {
        case .idle:
            return
        case .paused:
            pipeline.settingsChangedWhilePaused()
            return
        default:
            await pipeline.restart(settings: settings, latest: { self.settings })
            historySessionDidChangePhase()
        }
    }

    // MARK: - Display & behaviour (no restart needed)

    /// The phone's body text size in points (iOS Settings → Accessibility →
    /// Display & Text Size → Larger Text), which the caption size follows
    /// until one is chosen. The caption screen keeps it up to date.
    public var phoneBodySize: Double {
        get { bodySize }
        set {
            guard newValue != bodySize else { return }
            bodySize = newValue
            refreshLockScreen()
        }
    }
    private var bodySize = Double(UIFont.preferredFont(forTextStyle: .body).pointSize)

    /// The display settings as drawn: `fontSize` is the size on screen, the
    /// one chosen or the one following the phone's text size. A different
    /// size written here is the person's choice from then on (see
    /// `DisplayPreferences.saving(_:drawnAt:)`).
    public var display: DisplayPreferences {
        get { settings.display.drawn(bodySize: phoneBodySize) }
        set {
            settings.display = settings.display.saving(newValue, drawnAt: phoneBodySize)
            refreshPreviewDemand()
            schedulePersist()
            refreshLockScreen()
        }
    }

    public var hapticOnSpeechResume: Bool {
        get { settings.hapticOnSpeechResume }
        set {
            settings.hapticOnSpeechResume = newValue
            persist()
        }
    }

    public var helperPhone: String {
        get { settings.helperPhone }
        set {
            guard newValue != settings.helperPhone else { return }
            settings.helperPhone = newValue
            persist()
        }
    }

    /// Opens a written message to whoever set up the phone, while something
    /// only they can fix has stopped the captions or has the phone covering
    /// for another engine. Nil the rest of the time, and with no number.
    public var helperMessageURL: URL? {
        let covering = pipeline.isCoveringForCloud ? pipeline.coverReason.map { EngineUnavailability(kind: $0, detail: pipeline.coverDetail ?? "") } : nil
        return HelperContact.problem(phase.failure?.engineUnavailability ?? covering).flatMap { HelperContact.messageURL(to: settings.helperPhone, problem: $0) }
    }

    public var flashCameraLight: Bool {
        get { settings.flashCameraLight }
        set {
            settings.flashCameraLight = newValue
            if !newValue { cameraLight.stop() }
            persist()
        }
    }

    @ObservationIgnored private lazy var cameraLight = TorchRunner(light: CameraTorch.shared)

    public func flashCameraLight(for vibration: AlertVibration, importance: SoundEvent.Importance) {
        guard TorchFlash.mayFlash(isOn: settings.flashCameraLight, appIsActive: isAppActive) else { return }
        let lit: SoundEvent.Importance
        if vibration == .keyword {
            lit = .high
        } else if TorchFlash.shouldFlash(isOn: true, importance: importance) {
            lit = importance
        } else {
            return
        }
        guard let steps = TorchFlash.pattern(for: lit, reduceMotion: UIAccessibility.isReduceMotionEnabled) else { return }
        cameraLight.run(steps, importance: lit)
    }

    public var speakerSimilarityThreshold: Float {
        get { settings.speakerSimilarityThreshold }
        set {
            settings.speakerSimilarityThreshold = newValue
            pipeline.setSpeakerSimilarityThreshold(newValue)
            schedulePersist()
        }
    }

    /// The home computer's finished-line beam, as a Double for the
    /// Settings slider. Saved as it moves. Running captions reconnect with
    /// the new value once it has stayed put for a second, so a drag (or a
    /// run of VoiceOver swipes) reconnects once, not on every step.
    public var homeServerBeam: Double {
        get { Double(settings.homeServerBeam) }
        set {
            let range = AppSettings.homeServerBeamRange
            let beam = min(max(Int(newValue.rounded()), range.lowerBound), range.upperBound)
            guard beam != settings.homeServerBeam else { return }
            settings.homeServerBeam = beam
            schedulePersist()
            beamRestart?.cancel()
            guard settings.engine == .homeServer else { return }
            beamRestart = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.beamSettleSeconds))
                guard !Task.isCancelled, self?.settings.engine == .homeServer else { return }
                await self?.restartIfRunning()
            }
        }
    }

    nonisolated static let beamSettleSeconds: Double = 1
    @ObservationIgnored private var beamRestart: Task<Void, Never>?

    public var saveHistory: Bool {
        get { settings.saveHistory }
        set {
            guard newValue != settings.saveHistory else { return }
            // Switched off, what was said until now is kept and nothing
            // after it; switched back on, saving starts with the next line.
            // Without this, the next save after switching it back on wrote
            // every line said while it was off.
            let lines = newValue ? [] : currentHistorySegments
            var prefixes: [UUID: TranscriptSegment] = [:]
            for line in lines where !line.isSettled { prefixes[line.id] = line }
            closeHistorySession(endedAt: lines.map(\.lastUpdateTimestamp).max(), publicPrefixes: prefixes)
            pipeline.excludePendingFromHistory()
            settings.saveHistory = newValue
            persist()
        }
    }

    /// When captions last changed, or listening last began if later: what
    /// "nothing has been said for a while" is measured from.
    public var lastCaptionActivityAt: TimeInterval? {
        [pipeline.segments.last?.lastUpdateTimestamp, pipeline.listeningStartedAt].compactMap { $0 }.max()
    }

    /// What VoiceOver should read out for lines finished since the last
    /// call, or nil. Lines that finish while VoiceOver is off, or the
    /// setting is, are skipped for good, so turning either on later
    /// doesn't read out the backlog.
    public func captionAnnouncement(voiceOverRunning: Bool) -> String? {
        captionAnnouncementPieces(voiceOverRunning: voiceOverRunning)?.map(\.text).joined()
    }

    /// The same announcement in pieces, so the caption words can be spoken
    /// in their own language and the rest in the phone's.
    public func captionAnnouncementPieces(voiceOverRunning: Bool) -> [CaptionAnnouncer.Piece]? {
        let segments = pipeline.segments
        guard voiceOverRunning, settings.display.announceNewLines else {
            announcer.skipLinesSoFar(segments)
            return nil
        }
        let namesShown = settings.display.showSpeakerNames
        let marksUncertain = settings.display.markUncertainLines
        let scoring = transcribingSettings
        let engine = scoring.engine
        let model = scoring.whisperModelVariant
        return announcer.announcementPieces(
            for: segments,
            speakerName: { [pipeline] segment in
                namesShown && segment.speakerClusterID != nil ? pipeline.displayName(for: segment) : nil
            },
            isUncertain: { marksUncertain && CaptionConfidence.isUncertain($0, engine: engine, model: model) }
        )
    }

    /// The saved conversation that was still going moments ago, offered on
    /// the empty screen after iOS closed the app mid-conversation. See
    /// `RecentConversation`.
    public private(set) var recentConversation: TranscriptSessionSummary?

    /// Looks for a conversation cut off moments ago, off the main thread.
    public func loadRecentConversation(now: TimeInterval = Date().timeIntervalSince1970) async {
        let store = historyStore
        let current = historySessionID
        let cutoff = RecentConversation.oldestQualifyingSave(now: now)
        let summaries = await Task.detached(priority: .utility) { store.summaries(modifiedSince: cutoff) }.value
        recentConversation = RecentConversation.resumable(in: summaries, now: now, excluding: current)
    }

    public func dismissRecentConversation() {
        recentConversation = nil
    }

    /// How long saved conversations are kept. Changing it doesn't delete
    /// anything by itself; `deleteExpiredHistory()` does.
    public var historyRetention: HistoryRetention {
        get { settings.historyRetention }
        set {
            settings.historyRetention = newValue
            persist()
        }
    }

    /// Saved conversations open on screen right now (`HistoryDetailView`),
    /// which the retention sweep leaves alone while she reads them.
    @ObservationIgnored private var openedHistoryIDs: Set<UUID> = []

    var protectedHistoryIDs: Set<UUID> {
        Set([historySessionID] + closedHistorySessions.map(\.id)).union(openedHistoryIDs)
    }

    public func historyOpened(_ id: UUID) {
        openedHistoryIDs.insert(id)
    }

    public func historyClosed(_ id: UUID) {
        openedHistoryIDs.remove(id)
    }

    /// The phone may stay on the nightstand with the app open for days, and
    /// while captions run the screen never sleeps: coming back to the app
    /// alone never came, and old conversations outlived their setting. So
    /// a save checks too, at most every `retentionCheckIntervalSeconds`.
    private func deleteExpiredHistoryIfDue() {
        let now = retentionNow()
        guard now - lastRetentionCheck > Self.retentionCheckIntervalSeconds else { return }
        lastRetentionCheck = now
        Task { await deleteExpiredHistory(now: now) }
    }

    /// Deletes saved conversations the retention setting says have expired,
    /// off the main thread and after any save in flight. The conversations
    /// still on screen are never touched. Returns how many were deleted.
    @discardableResult
    public func deleteExpiredHistory(now: TimeInterval = Date().timeIntervalSince1970) async -> Int {
        lastRetentionCheck = now
        let retention = settings.historyRetention
        let onScreen = protectedHistoryIDs
        let writer = historyWriter
        let clips = problemAudio
        let journal = self.journal
        let deleted = await Task.detached(priority: .utility) {
            if let cutoff = retention.cutoff(now: now) {
                clips?.deleteClips(olderThan: cutoff)
            }
            return writer.deleteExpiredIDsNow(retention: retention, now: now, protecting: onScreen, journal: journal)
        }.value
        if !deleted.isEmpty {
            ExportScratchFolder.standard.afterExpirySweep(deleted: deleted, onScreenAtStart: onScreen, openNow: protectedHistoryIDs)
        }
        return deleted.count
    }

    // MARK: - Keyword alerts

    /// The first keyword hit since the last call that should buzz, show its
    /// pill and be announced, or nil when they should only highlight their
    /// lines (see `KeywordAttentionPolicy`). Every new hit is considered,
    /// not just the newest: one line can hold two words from the list
    /// ("grandma, call an ambulance"), and each starts its own quiet period.
    public func claimAttentionForNewKeywordHits() -> KeywordHit? {
        let fresh = keywordHits.filter { !handledKeywordHitIDs.contains($0.id) }
        // keywordHits is capped, so this set stays small.
        handledKeywordHitIDs = Set(keywordHits.map(\.id))
        var claimed: KeywordHit?
        for hit in fresh where keywordAttention.claimAttention(for: hit) {
            claimed = claimed ?? hit
        }
        if let claimed { attentionKeywordHit = claimed }
        return claimed
    }

    /// Told of every buzz the screen gives. An iPad has no vibration
    /// motor: her name heard, or talk starting again after a quiet
    /// stretch, would reach her as a pill she may not be looking at, or as
    /// nothing at all, so the screen's edge flashes instead (a sound alert
    /// flashes by itself).
    public func buzzed(_ vibration: AlertVibration, deviceVibrates: Bool) {
        guard !deviceVibrates, AlertFlash.insteadOfBuzz(for: vibration, reduceMotion: false) != nil else { return }
        flashInsteadOfBuzz = BuzzStandIn(vibration: vibration)
    }

    public var keywordAlerts: [KeywordAlert] { settings.keywordAlerts }

    /// Adds a word to the list; one already there that was switched off is
    /// switched back on instead of being listed twice.
    public func addKeywordAlert(phrase: String) {
        let trimmed = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard AlertSuggestions.canBeFound(trimmed) else { return }
        if let listed = listedKeywordAlert(matching: trimmed) {
            if !listed.isEnabled { setKeywordAlert(id: listed.id, enabled: true) }
            return
        }
        settings.keywordAlerts.append(KeywordAlert(phrase: trimmed))
        keywordAlertsChanged()
    }

    /// The word on the list that `phrase` would duplicate, if any.
    public func listedKeywordAlert(matching phrase: String) -> KeywordAlert? {
        let typed = HebrewText.normalize(phrase)
        guard !typed.isEmpty else { return nil }
        return settings.keywordAlerts.first { HebrewText.normalize($0.phrase) == typed }
    }

    /// A recording is being turned into text and captions were let go for
    /// it; they come back by themselves when it ends.
    public var captionsHeldForRecording = false

    /// Sound alerts are on but not listening meanwhile.
    public var soundAlertsPausedForRecording: Bool {
        settings.soundAlerts.isEnabled && !pipeline.isListeningForSoundsOnly
    }

    /// Captions are paused only while the phone says something aloud, and
    /// come back by themselves after.
    public var captionsHeldForSpeech: Bool {
        speechPause.isHoldingCaptions && pipeline.phase == .paused
    }

    /// "Test this phone": Argmax's list of what runs on this model of
    /// phone, plus the time the running captions' own passes have taken,
    /// once there are enough of them. The pick itself stays hers.
    public func testThisPhone() async {
        let selected = settings.whisperModelVariant
        let counted = await pipeline.engineFitPassMeasurement()
        let live = await pipeline.engineLivePassMeasurement()
        let lowPowerCounted = await pipeline.engineLowPowerFitPassMeasurement()
        // The model was changed while the engine was being asked: the
        // change's own restart measures the new one.
        guard settings.whisperModelVariant == selected else { return }
        let measurement = ModelFitWatch.measurementToKeep(
            saved: DeviceModelAdvisor.timingToKeep(from: settings.deviceModelCheck, onDevice: DeviceModelTable.currentDeviceName),
            counted: counted,
            live: live,
            selected: selected,
            lowPowerCounted: lowPowerCounted
        )
        settings.deviceModelCheck = DeviceModelTable.check(measurement: measurement)
        persist()
    }

    /// Keeps the timing of the running model's counted passes in the phone's
    /// check once there are enough of them, so Settings and the lighter-model
    /// offer follow real use and not only "Test this phone".
    public func saveFitMeasurementIfReady() async {
        let selected = settings.whisperModelVariant
        let counted = await pipeline.engineFitPassMeasurement()
        let lowPowerCounted = await pipeline.engineLowPowerFitPassMeasurement()
        guard settings.whisperModelVariant == selected else { return }
        let saved = DeviceModelAdvisor.timingToKeep(from: settings.deviceModelCheck, onDevice: DeviceModelTable.currentDeviceName)
        guard let keep = ModelFitWatch.measurementToKeep(saved: saved, counted: counted, live: nil, selected: selected, lowPowerCounted: lowPowerCounted),
              keep != saved
        else { return }
        settings.deviceModelCheck = DeviceModelTable.check(measurement: keep)
        persist()
    }

    /// The lighter model to offer on the caption screen because the running
    /// one kept falling behind, when there is one.
    public var modelFitOfferVariant: String? {
        guard settings.hasCompletedOnboarding, settings.engine == .whisperKit, !captionsAreRunning, !isInterruptedBySystem else { return nil }
        return ModelFitWatch.offer(
            check: settings.deviceModelCheck,
            current: settings.whisperModelVariant,
            language: settings.spokenLanguage,
            dismissed: settings.modelFitOfferDismissed,
            device: DeviceModelTable.currentDeviceName
        )
    }

    public func acceptModelFitOffer() async {
        guard let variant = modelFitOfferVariant else { return }
        await setWhisperModel(variant, byHand: true)
    }

    public func dismissModelFitOffer() {
        rememberModelFitDismissal(of: settings.whisperModelVariant)
        persist()
    }

    private func rememberModelFitDismissal(of variant: String) {
        let pair = ModelFitDismissal(variant: variant, deviceName: DeviceModelTable.currentDeviceName)
        if !settings.modelFitOfferDismissed.contains(pair) { settings.modelFitOfferDismissed.append(pair) }
    }

    /// "Not now" on the caption screen's offer to set up her name alert.
    public func dismissNameAlertOffer() {
        settings.nameAlertOfferDismissed = true
        persist()
    }

    /// The caption screen's offer of the recommended Whisper model, taken:
    /// the model switches (and downloads, on Wi-Fi) like a pick in Settings,
    /// and like there, a model not on the phone waits for a yes while
    /// captions are listening: switching stops them until it has
    /// downloaded, and one slip of the thumb on the card at the start of a
    /// lesson stopped them with no warning. Returns true while it waits.
    @discardableResult
    public func acceptBetterModelOffer() async -> Bool {
        let variant = settings.recommendedWhisperVariant
        return await modelRowTapped(variant, isInstalled: modelStore.isInstalled(variant), explicitSwitch: true)
    }

    /// "Not now" on that offer: it comes back later, see
    /// `AppSettings.snoozeBetterModelOffer`.
    public func dismissBetterModelOffer() {
        settings.snoozeBetterModelOffer()
        persist()
    }

    public func setKeywordAlert(id: UUID, enabled: Bool) {
        guard let index = settings.keywordAlerts.firstIndex(where: { $0.id == id }) else { return }
        settings.keywordAlerts[index].isEnabled = enabled
        keywordAlertsChanged()
    }

    public func removeKeywordAlert(id: UUID) {
        settings.keywordAlerts.removeAll { $0.id == id }
        keywordAlertsChanged()
    }

    private func keywordAlertsChanged() {
        pipeline.setKeywordAlerts(settings.keywordAlerts)
        refreshPreviewDemand()
        persist()
    }

    private func refreshPreviewDemand() {
        previewDemand.current = PreviewDemand(
            appInFront: isAppActive,
            lockScreenCaptions: settings.display.lockScreenCaptions,
            alertWordsSet: settings.keywordAlerts.contains { $0.isEnabled }
        )
    }

    // MARK: - Sound alerts

    public var soundAlertPreferences: SoundAlertPreferences {
        get { settings.soundAlerts }
        set {
            settings.soundAlerts = newValue
            pipeline.setSoundAlertPreferences(newValue)
            persist()
        }
    }

    public func setSoundEvent(_ identifier: String, muted: Bool) {
        var preferences = soundAlertPreferences
        preferences.setMuted(identifier, muted)
        soundAlertPreferences = preferences
    }

    public func setSoundEvent(_ identifier: String, sensitive: Bool) {
        var preferences = soundAlertPreferences
        preferences.setSensitive(identifier, sensitive)
        soundAlertPreferences = preferences
    }

    public func isSoundEventSupported(_ identifier: String) -> Bool {
        SoundEventCatalog.isSupported(identifier, byClassifierLabels: knownSoundIdentifiers)
    }

    public func dismissSoundAlert(id: UUID) {
        pipeline.dismissSoundAlert(id: id)
    }

    // MARK: - Vocabulary (names the engines should expect)

    public var vocabulary: [String] { settings.vocabulary }

    /// A new word goes first: the engines read the list from the top and
    /// drop what doesn't fit, and the word just added is the one the family
    /// is waiting to see spelled right.
    public func addVocabularyTerm(_ term: String) {
        // A correction or name alert can promote a saved hint. At the limit,
        // keep the spelling the reader chose and never displace another term.
        var hint = term
        if settings.vocabulary.count >= VocabularyHints.maximumTerms {
            guard let saved = VocabularyHints.listedEntry(matching: term, in: settings.vocabulary) else { return }
            hint = saved
        }
        let cleaned = VocabularyHints.normalized([hint] + settings.vocabulary)
        guard cleaned != settings.vocabulary else { return }
        settings.vocabulary = cleaned
        vocabularyChanged()
    }

    public func removeVocabulary(at offsets: IndexSet) {
        settings.vocabulary.remove(atOffsets: offsets)
        vocabularyChanged()
    }

    public func moveVocabulary(from source: IndexSet, to destination: Int) {
        settings.vocabulary.move(fromOffsets: source, toOffset: destination)
        vocabularyChanged()
    }

    /// Everyone with a saved voice profile is by definition someone whose
    /// name comes up — one tap adds them all.
    public func addSpeakerNamesToVocabulary() {
        let names = settings.speakerProfiles.map(\.name)
        let cleaned = VocabularyHints.normalized(settings.vocabulary + names)
        guard cleaned != settings.vocabulary else { return }
        settings.vocabulary = cleaned
        vocabularyChanged()
    }

    // MARK: - Word fixes (a heard word always written another way)

    public var wordFixes: [WordFix] { settings.wordFixes }

    public func addWordFix(_ fix: WordFix) {
        guard FixWordForm.refusal(fix, to: settings.wordFixes) == nil else { return }
        let cleaned = WordFixes.adding(fix, to: settings.wordFixes)
        guard cleaned != settings.wordFixes else { return }
        settings.wordFixes = cleaned
        wordFixesChanged()
    }

    public func removeWordFixes(at offsets: IndexSet) {
        settings.wordFixes.remove(atOffsets: offsets)
        wordFixesChanged()
    }

    private func wordFixesChanged() {
        persist()
        pipeline.setWordFixes(settings.wordFixes)
    }

    /// One tap of "Fix a word": the line changes now, the written form
    /// joins the names list, and with `always` the fix is kept for later.
    /// Returns whether the line changed: one cleared from the screen while
    /// the sheet was open is no longer there to fix, and the sheet must not
    /// tell VoiceOver it was.
    @discardableResult
    public func applyWordFix(_ fix: WordFix, always: Bool, toLine segment: TranscriptSegment) -> Bool {
        applyWordFix(fix, always: always, lineID: segment.id, sessionID: nil) == .saved
    }

    /// History's sheet keeps the words the line had when it opened, so the
    /// fix goes to the line as it is now: on the caption screen, where a
    /// line being heard again is left alone, or else in its saved
    /// conversation. Only a fix that changed the line is kept, as on
    /// Android: otherwise the sheet says the fix was not saved. So is a fix
    /// of a line of the conversation being captioned that is no longer on
    /// screen (a replay heard that speech again and took the line off):
    /// every save of that conversation is written from the lines on screen,
    /// and the next one dropped a fix written to its file alone, with the
    /// line. The result says which: a conversation whose file couldn't be
    /// read just now is `.unreadable`, and the sheet says to try again (see
    /// `TranscriptHistoryWriter.fixTextNow`).
    @discardableResult
    public func applyWordFix(_ fix: WordFix, always: Bool, lineID: UUID, sessionID: UUID?) -> WordFixResult {
        guard let fixed = WordFixes.normalized([fix]).first else { return .lineChanged }
        defer { refreshSavingTrouble() }
        if pipeline.segments.contains(where: { $0.id == lineID }) {
            guard var text = pipeline.correctWord(inSegment: lineID, with: fixed) else { return .lineChanged }
            if let index = closedHistorySessions.lastIndex(where: { $0.publicPrefixes[lineID] != nil }),
               let prefix = closedHistorySessions[index].publicPrefixes[lineID] {
                text = WordFixes.apply([fixed], to: prefix.text)
                closedHistorySessions[index].publicPrefixes[lineID]?.text = text
            }
            correctedLine(lineID, text: text)
            if let sessionID {
                historyWriter.replaceTextNow(sessionID: sessionID, segmentID: lineID, text: text)
            }
        } else {
            guard let sessionID, sessionID != historySessionID else { return .lineChanged }
            let saved = historyWriter.fixTextNow(sessionID: sessionID, segmentID: lineID, with: fixed)
            guard saved == .saved else { return saved }
        }
        addVocabularyTerm(fixed.written)
        if always { addWordFix(fixed) }
        return .saved
    }

    private func correctedLine(_ id: UUID, text: String) {
        if let index = pipeline.segments.firstIndex(where: { $0.id == id }),
           index < historySegmentOffset,
           let closed = closedHistorySessions.last(where: { $0.lines.contains(index) }) {
            if settings.saveHistory {
                saveClosed(closed)
            } else {
                historyWriter.replaceTextNow(sessionID: closed.id, segmentID: id, text: text)
            }
        } else {
            persistHistory(ended: false, inBackground: true)
        }
    }

    private func vocabularyChanged() {
        persist()
        let terms = settings.vocabulary
        Task { [weak self] in
            await self?.pipeline.setVocabulary(terms)
        }
    }

    // MARK: - Type to speak

    public var isSpeaking: Bool { synthesizer?.isSpeaking ?? false }
    public var hasHebrewVoice: Bool { synthesizer?.hasHebrewVoice ?? false }
    public func canSay(_ text: String) -> Bool { synthesizer?.canSay(text) ?? false }
    /// False when the app is in a language beyond Hebrew and English and
    /// the phone has no voice for it: its ready-made phrases are then held
    /// back, and the Say screen says what to install.
    public var hasVoiceForAppLanguage: Bool {
        synthesizer?.hasVoiceOrOwnHint(for: uiLanguage) ?? true
    }

    public var speechRate: Float {
        get { settings.speechRate }
        set {
            settings.speechRate = newValue
            schedulePersist()
        }
    }

    /// Says `text` aloud. Captions pause while the phone talks so the
    /// microphone doesn't caption the phone's own voice, and resume by
    /// themselves when it's done.
    /// Returns false when nothing was said (no voice for it, or blank).
    @discardableResult
    public func speak(_ text: String) -> Bool {
        guard let synthesizer else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, synthesizer.canSay(trimmed) else { return false }
        // In a call captions come from the caller, not from the microphone:
        // there is nothing to keep the phone's own voice out of, and pausing
        // would end the call.
        if !calls.isConnected, speechPause.willSpeak(captionsListening: pipeline.phase.isListening) {
            pipeline.pause()
        }
        synthesizer.speak(trimmed, rate: settings.speechRate, generation: speechPause.generation)
        return true
    }

    /// What the phone says for "ask them to repeat that" on a caption line.
    public static var repeatRequest: String { tr("סליחה, אפשר לחזור על זה?", "Sorry, could you say that again?") }

    /// Reads the phone's media volume; replaced in tests.
    @ObservationIgnored public var outputVolume: () -> Float? = { AVAudioSession.sharedInstance().outputVolume }

    /// Said on the caption screen when the phrase was spoken into a phone whose media volume is off or very low.
    public private(set) var repeatNotHeard: String?

    public func dismissRepeatNotHeard() {
        repeatNotHeard = nil
    }

    /// Asks the room to say that again, aloud, straight from a caption line.
    public func askToRepeat() {
        if let call = calls.currentCall, calls.send(Self.repeatRequest, to: call.id) { return }
        repeatNotHeard = speak(Self.repeatRequest) ? outputVolume().flatMap { SpeakingVolume.notice(outputVolume: $0) } : nil
    }

    public func stopSpeaking() {
        synthesizer?.stop()
    }

    /// The steps captions reached since the screen last asked, oldest first.
    public func takeStepsReached() -> [CaptionStepsReached.Step] {
        stepsReached.take()
    }

    private func stepReached(_ phase: PipelinePhase) {
        stepsReached.reached(phase, at: stepClock())
        stepsReachedCount += 1
    }

    /// Captions that come on while the phone is still talking (they were
    /// starting up when she tapped a phrase) would caption the phone's own
    /// voice; they pause until it's done, like captions already running.
    private func holdCaptionsIfStillSpeaking() {
        guard !calls.isConnected, pipeline.phase.isListening, synthesizer?.isBusy == true,
              speechPause.captionsCameOnWhileSpeaking()
        else { return }
        pipeline.pause()
        historySessionDidChangePhase()
    }

    private func speakingDidChange(_ speaking: Bool, generation: Int) {
        guard !speaking, generation == speechPause.generation else { return }
        guard speechPause.speechWentQuiet() != nil else {
            releaseSessionAfterSpeaking(generation: generation)
            return
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(SpeakingOutputRoute.settleSeconds()))
            guard let self else { return }
            if self.synthesizer?.isBusy != true { SpeakingOutputRoute.finishSpeaking(generation: generation) }
            let resume = self.speechPause.shouldResume(
                generation: generation,
                synthesizerBusy: self.synthesizer?.isBusy ?? false,
                captionsPaused: self.pipeline.phase == .paused,
                duringCall: self.isInterruptedBySystem
            )
            guard resume else { return }
            await self.pipeline.resume(settings: self.settings)
            self.historySessionDidChangePhase()
        }
    }

    private func releaseSessionAfterSpeaking(generation: Int) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(SpeakingOutputRoute.settleSeconds()))
            guard let self else { return }
            if self.synthesizer?.isBusy != true { SpeakingOutputRoute.finishSpeaking(generation: generation) }
            guard self.speechPause.shouldReleaseSession(
                generation: generation,
                synthesizerBusy: self.synthesizer?.isBusy ?? false,
                phase: self.pipeline.phase,
                duringCall: self.isInterruptedBySystem,
                soundsOnly: self.pipeline.soundsOnlyNeedsSession
            ) else { return }
            self.pipeline.releaseSessionAfterSpeaking()
        }
    }

    /// The phrases the Say screen lists, in the app's language while the list
    /// is still the built-in one (see `AppSettings.displayedQuickPhrases`).
    /// What she has typed on the speaking sheet and not cleared, kept
    /// while the app runs so closing the sheet doesn't lose it.
    public var typeToSpeakDraft = "" {
        didSet {
            let words = typeToSpeakDraft.filter { !$0.isWhitespace }
            guard words != oldValue.filter({ !$0.isWhitespace }) else { return }
            beforeLastChange = (draftCall, ProcessInfo.processInfo.systemUptime)
            draftCall = words.isEmpty ? nil : calls.currentCall?.id ?? draftCall
        }
    }
    /// The call these words were last changed in. A next one has to be
    /// answered by hand, so a change after that is meant for it. A space or a
    /// new line is none: the keyboard's Send key makes one, and pressed for
    /// the last caller it would hand the words to the next. The same on
    /// Android.
    @ObservationIgnored private var draftCall: String?
    @ObservationIgnored private var beforeLastChange: (call: String?, at: TimeInterval) = (nil, 0)
    @ObservationIgnored private var draftBeforeSendKey: String?
    /// Another call is on by now. Its caller must not get them, neither on
    /// the page nor said aloud into the microphone.
    public var draftIsForEndedCall: Bool {
        guard !typeToSpeakDraft.isEmpty, let call = calls.currentCall, let draftCall else { return false }
        return draftCall != call.id
    }

    public enum GivenDraft: Equatable, Sendable {
        /// The caller has it, or it is being said aloud.
        case gave(String)
        /// Another call is on than the one it was typed in.
        case callHasEnded
        /// There is nothing to give, or no way to right now.
        case nothing
    }

    public var draftCanGo: Bool {
        guard !calls.repliesWait, !draftIsForEndedCall, !typeToSpeakDraft.allSatisfy(\.isWhitespace) else { return false }
        return replyDestination == .aloud ? canSay(typeToSpeakDraft) : CallsModel.fits(typeToSpeakDraft)
    }

    /// The button under the field and the keyboard's Send key both end here,
    /// so neither does what the other doesn't. `destination` is the one the
    /// screen was drawn with: if a call began or ended since, nothing goes
    /// out. Sent is sent, and the field empties for the next words.
    public func giveDraft(to destination: ReplyDestination) -> GivenDraft {
        guard !draftIsForEndedCall else { return .callHasEnded }
        let words = typeToSpeakDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard destination == replyDestination, draftCanGo, reply(words, to: destination) else { return .nothing }
        if destination != .aloud { typeToSpeakDraft = "" }
        return .gave(words)
    }

    /// Every single edit in the field above the keyboard. True for the Send
    /// key: `takeBackSendKey()` then removes the line it made.
    public func typed(_ text: String) -> Bool {
        let before = typeToSpeakDraft
        typeToSpeakDraft = text
        guard Self.isSendKey(from: before, to: text) else { return false }
        draftBeforeSendKey = before
        // iOS corrects the last word as Send is pressed. Nobody typed that,
        // so it doesn't make the words of an ended call words for this one.
        if ProcessInfo.processInfo.systemUptime - beforeLastChange.at < Self.correctionSeconds, let call = beforeLastChange.call { draftCall = call }
        return true
    }

    public func takeBackSendKey() {
        guard let before = draftBeforeSendKey else { return }
        draftBeforeSendKey = nil
        typeToSpeakDraft = before
    }

    /// Faster than anybody types a letter and then Send.
    private static let correctionSeconds = 0.1

    /// One new line and nothing else: in a field of several lines iOS makes
    /// that of the Send key. A pasted text has more in it.
    public static func isSendKey(from before: String, to after: String) -> Bool {
        after.indices.contains { after[$0] == "\n" && after[..<$0] + after[after.index(after: $0)...] == before[...] }
    }

    public var quickPhrases: [String] {
        AppSettings.displayedQuickPhrases(stored: settings.quickPhrases, language: uiLanguage)
    }

    /// Keeps the list she sees as her own list before she changes it, so
    /// editing an English built-in list doesn't bring the Hebrew one back.
    private func adoptDisplayedQuickPhrases() {
        settings.quickPhrases = quickPhrases
    }

    public func addQuickPhrase(_ phrase: String) {
        let trimmed = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !quickPhrases.contains(trimmed) else { return }
        adoptDisplayedQuickPhrases()
        settings.quickPhrases.append(trimmed)
        removedQuickPhrases = []
        persist()
    }

    /// The phrases the last delete took off the list, offered back by
    /// "Undo" for a few seconds.
    public private(set) var removedQuickPhrases: [RemovedQuickPhrase] = []

    public func removeQuickPhrases(at offsets: IndexSet) {
        adoptDisplayedQuickPhrases()
        removedQuickPhrases = QuickPhraseUndo.removed(at: offsets, from: settings.quickPhrases)
        settings.quickPhrases.remove(atOffsets: offsets)
        persist()
    }

    public func undoRemovedQuickPhrases() {
        settings.quickPhrases = QuickPhraseUndo.restoring(removedQuickPhrases, into: settings.quickPhrases)
        removedQuickPhrases = []
        persist()
    }

    public func forgetRemovedQuickPhrases() {
        removedQuickPhrases = []
    }

    public func moveQuickPhrases(from source: IndexSet, to destination: Int) {
        adoptDisplayedQuickPhrases()
        removedQuickPhrases = []
        settings.quickPhrases.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    public func resetQuickPhrases() {
        settings.quickPhrases = AppSettings.defaultQuickPhrases(for: uiLanguage)
        removedQuickPhrases = []
        persist()
    }

    // MARK: - Speakers

    public func setSpeakerHidden(_ hidden: Bool, named name: String) {
        guard settings.speakerProfiles.contains(where: { $0.name == name && $0.hidden != hidden }) else { return }
        for index in settings.speakerProfiles.indices where settings.speakerProfiles[index].name == name {
            settings.speakerProfiles[index].hidden = hidden
        }
        speakerProfilesChanged()
    }

    private func speakerProfilesChanged() {
        pipeline.setSpeakerProfiles(settings.speakerProfiles)
        persist()
    }

    /// Records `seconds` of the person talking and saves them as a named
    /// profile. Returns false if the recording was too short/quiet to get
    /// a usable voice print.
    /// Every voice print saved under this name predates the current voice
    /// model, so the person is never recognized until recorded again.
    public func needsNewRecording(_ speaker: SavedSpeaker) -> Bool {
        let prints = settings.speakerProfiles.filter { speaker.profileIDs.contains($0.id) }
        return !prints.isEmpty && !prints.contains(where: pipeline.canRecognize)
    }

    public func enroll(name: String, seconds: Double, onProgress: @MainActor (Double) -> Void) async -> Bool {
        let original = recordingSpeaker(for: name, among: recordingSpeakers)
        var heardItAll = false
        let samples = await pipeline.captureEnrollmentSamples(seconds: seconds) { fraction in
            heardItAll = fraction >= 1
            onProgress(fraction)
        }
        // A stalled microphone can end the stream without cancelling the task.
        // Once the full sample arrived, closing the screen during processing
        // still keeps the finished recording.
        guard heardItAll,
              let embedding = await pipeline.embeddingInBackground(forEnrollmentSamples: samples)
        else { return false }
        return saveRecording(name: name, embedding: embedding, original: original) != nil
    }

    // The file picker can finish after Settings closes. Keep the work and
    // its result with the session until Settings shows the summary.
    private(set) var importingRecordings = false
    var recordingImport: RecordingImport.Result?

    @discardableResult
    func startRecordingImport(
        _ urls: [URL],
        load: @escaping @Sendable (URL) -> [Float]? = { AudioFileSamples.load($0) }
    ) -> Bool {
        guard !urls.isEmpty, !importingRecordings, recordingImport == nil else { return false }
        importingRecordings = true
        Task {
            recordingImport = await enroll(recordings: urls, load: load)
            importingRecordings = false
        }
        return true
    }

    /// Voice memos opened from Files: each recording becomes one more voice
    /// print for the person its file is named after ("Savta 2.m4a" goes to
    /// Savta). Separate prints per recording, not one average: a voice
    /// recorded in two places gives two different prints, and their average
    /// matches neither as well as its own.
    public func enroll(
        recordings urls: [URL],
        load: @escaping @Sendable (URL) -> [Float]? = { AudioFileSamples.load($0) }
    ) async -> RecordingImport.Result {
        var result = RecordingImport.Result()
        var speakers = recordingSpeakers
        var imported = Set<UUID>()
        for url in urls {
            let fileName = url.lastPathComponent
            guard let name = RecordingImport.personName(fromFileName: fileName) else {
                result.unusable.append(fileName)
                continue
            }
            let original = recordingSpeaker(for: name, among: speakers)
            let scoped = url.startAccessingSecurityScopedResource()
            let samples = await Task.detached(priority: .userInitiated) { load(url) }.value
            if scoped { url.stopAccessingSecurityScopedResource() }
            guard let samples,
                  let embedding = await pipeline.embeddingInBackground(forEnrollmentSamples: samples),
                  let saved = saveRecording(name: name, embedding: embedding, original: original, imported: imported)
            else {
                result.unusable.append(fileName)
                continue
            }
            // A rename can free the file's name while it loads. Later
            // files should follow the group that received this recording.
            if saved.name == name {
                speakers.removeAll { $0.name == name }
                speakers += recordingSpeakers.filter { $0.name == name }
            }
            imported.insert(saved.id)
            result.added[saved.name, default: 0] += 1
        }
        return result
    }

    @discardableResult
    public func enroll(name: String, samples: [Float]) -> Bool {
        guard let embedding = pipeline.embedding(forEnrollmentSamples: samples) else { return false }
        let speaker = recordingSpeaker(for: name, among: recordingSpeakers)
        return saveRecording(name: name, embedding: embedding, original: speaker) != nil
    }

    private var recordingSpeakers: [SavedSpeaker] {
        SavedSpeaker.grouping(settings.speakerProfiles)
    }

    // “mom 2.m4a” belongs to saved “Mom” unless the spelling could
    // refer to another saved person. Exact names always keep their choice.
    private func recordingSpeaker(for name: String, among speakers: [SavedSpeaker]) -> SavedSpeaker? {
        if let exact = speakers.first(where: { $0.name == name }) { return exact }
        let matches = speakers.filter { SavedPersonMerge.isSamePerson($0.name, name) }
        return matches.count == 1 ? matches.first : nil
    }

    private func saveRecording(
        name: String, embedding: [Float], original: SavedSpeaker?, imported: Set<UUID> = []
    ) -> SpeakerProfile? {
        let speakers = recordingSpeakers
        let current = original.flatMap { person in
            let ids = Set(person.profileIDs)
            return speakers.first { !ids.isDisjoint(with: $0.profileIDs) }
        }
        // A pending file must not recreate a deleted person or attach
        // their voice to someone who has since taken the same name.
        if original != nil && current == nil { return nil }
        let match = recordingSpeaker(for: name, among: speakers)
        let alreadySaved = match?.profileIDs.contains(where: { !imported.contains($0) }) == true
        // An unassigned recording must not join someone who took the name while it loaded.
        if original == nil && alreadySaved { return nil }
        // Keep distinct visible spellings first introduced together in this import.
        var destination = match.flatMap { $0.isHidden || alreadySaved ? $0.name : nil } ?? name
        if let current {
            // A different spelling saved earlier in this batch isn't another person taking the name.
            let taken = settings.speakerProfiles.contains { profile in
                profile.name == destination || (profile.name != current.name && !imported.contains(profile.id) &&
                    SavedPersonMerge.isSamePerson(profile.name, destination))
            }
            if original?.isHidden == true || current.isHidden || taken { destination = current.name }
        }
        let profile = SpeakerProfile.another(of: destination, embedding: embedding, among: settings.speakerProfiles)
        pipeline.enroll(profile: profile)
        settings.speakerProfiles.append(profile)
        speakerProfilesChanged()
        return profile
    }

    /// The "who is this?" flow: tag an already-inferred cluster by name
    /// using one of its own segments, after the fact.
    /// False when nothing could be saved: the phone no longer has the voice
    /// of a line from before a quiet break or long ago, and leaves it alone.
    /// The sheet then says so instead of closing as if it had worked.
    /// `onlyThisLine`: the person said the name is someone else's, not a
    /// spelling fix, so the saved person keeps their name everywhere.
    @discardableResult
    public func nameSpeaker(of segment: TranscriptSegment, name: String, onlyThisLine: Bool = false) -> Bool {
        // The segment's own cluster may already carry a name (fixing a typo
        // on an earlier tag): rename that saved profile instead of adding a
        // second one for the same voice print.
        let oldName = segment.speakerClusterID.flatMap { id in
            pipeline.speakerClusters.first(where: { $0.id == id })?.name
        }
        // Another saved person typed in another case, or saved with spaces
        // around the name, is that person under the name as saved, as a
        // rename in Settings is.
        let name = SavedPersonMerge.destination(renaming: oldName, to: name, savedNames: settings.speakerProfiles.map(\.name))
        // A name another saved person already has is not a misspelling:
        // the phone took this voice for the wrong person. Renaming would
        // hand all of that person's prints to this name, and they would
        // vanish from the saved speakers; this voice gets a print instead.
        // Only the line moves, even when the phone can't listen for that
        // person (a print from an older voice model): the voice it was
        // taken for keeps its name on its other lines.
        let isAnotherSavedPerson = name != oldName && settings.speakerProfiles.contains(where: { $0.name == name })
        let lineOnly = onlyThisLine || (oldName != nil && isAnotherSavedPerson)
        let isRespelling = !lineOnly && pipeline.isRespelling(name, ofLine: segment)
        let voice: [Float]
        switch pipeline.nameLine(segment, name: name, onlyThisLine: lineOnly) {
        case .voice(let print): voice = print
        case .movedWithoutVoice:
            // The line shows the right person: saying it wasn't saved was
            // wrong, and its conversation kept the old name in History.
            speakerLabelsChanged()
            return true
        case .notNamed: return false
        }
        if let oldName, isRespelling, !isAnotherSavedPerson, settings.speakerProfiles.contains(where: { $0.name == oldName }) {
            // Fixed here, a spelling stayed wrong in the names list and in
            // every earlier saved conversation, which the same fix made in
            // Settings reaches.
            if oldName != name { renamePerson(from: oldName, to: name) }
        } else {
            settings.speakerProfiles.append(.another(of: name, embedding: voice, among: settings.speakerProfiles))
            speakerProfilesChanged()
            speakerLabelsChanged()
        }
        return true
    }

    /// The saved person a Save of `name` on this line would rename
    /// everywhere, saved conversations included: the line's voice carries
    /// their name and `name` looks like a spelling fix of it. One letter
    /// apart is also Noa and Noam, Dana and Dani, Tal and Gal, so the sheet
    /// asks which was meant. Nil when Save only names this voice.
    public func savedPersonRenamed(byNaming segment: TranscriptSegment, as name: String) -> String? {
        guard let oldName = segment.speakerClusterID.flatMap({ id in pipeline.speakerClusters.first(where: { $0.id == id })?.name }) else { return nil }
        let name = SavedPersonMerge.destination(renaming: oldName, to: name, savedNames: settings.speakerProfiles.map(\.name))
        guard oldName != name,
              SavedPersonMerge.asksBeforeRenaming(from: oldName, to: name),
              pipeline.isRespelling(name, ofLine: segment),
              !settings.speakerProfiles.contains(where: { $0.name == name }),
              settings.speakerProfiles.contains(where: { $0.name == oldName })
        else { return nil }
        return oldName
    }

    /// Deletes a person from the saved speakers: every voice print with
    /// that name.
    public func removeSpeaker(named name: String) {
        guard settings.speakerProfiles.contains(where: { $0.name == name }) else { return }
        settings.speakerProfiles.removeAll { $0.name == name }
        pipeline.forgetSpeakerName(name)
        speakerProfilesChanged()
        speakerLabelsChanged()
    }

    public func removeProfile(id: UUID) {
        guard let removed = settings.speakerProfiles.first(where: { $0.id == id }) else { return }
        settings.speakerProfiles.removeAll { $0.id == id }
        // Another saved profile may share the name; only forget it when
        // nobody by that name is left.
        if !settings.speakerProfiles.contains(where: { $0.name == removed.name }) {
            pipeline.forgetSpeakerName(removed.name)
        } else {
            pipeline.forgetProfile(id: removed.id)
        }
        speakerProfilesChanged()
        speakerLabelsChanged()
    }

    /// Fixes a misspelled or changed name: the saved profile, the lines on
    /// screen, and the names list all follow.
    /// Renames the person `id` belongs to: every saved voice print with
    /// that name, like the labels on screen.
    public func renameProfile(id: UUID, to newName: String) {
        guard let index = settings.speakerProfiles.firstIndex(where: { $0.id == id }) else { return }
        let oldName = settings.speakerProfiles[index].name
        let destination = SavedPersonMerge.destination(renaming: oldName, to: newName, savedNames: settings.speakerProfiles.map(\.name))
        guard !destination.isEmpty, oldName != destination else { return }
        renamePerson(from: oldName, to: destination)
    }

    /// The other saved person `newName` already belongs to, in the
    /// spelling they are saved under: renaming onto it joins two people
    /// into one, which the screen asks about first.
    public func mergeTarget(id: UUID, renamingTo newName: String) -> String? {
        guard let old = settings.speakerProfiles.first(where: { $0.id == id })?.name else { return nil }
        return SavedPersonMerge.target(renaming: old, to: newName, savedNames: settings.speakerProfiles.map(\.name))
    }

    private func renamePerson(from oldName: String, to newName: String) {
        for index in settings.speakerProfiles.indices where settings.speakerProfiles[index].name == oldName {
            settings.speakerProfiles[index].name = newName
        }
        if let term = settings.vocabulary.firstIndex(of: oldName) {
            settings.vocabulary[term] = newName
            settings.vocabulary = VocabularyHints.normalized(settings.vocabulary)
            vocabularyChanged()
        } else {
            persist()
        }
        // Each saved print listens as a voice of its own: with only one
        // renamed, lines matched to the person's other prints kept the old
        // spelling while the saved list showed the new one.
        pipeline.renameSpeakers(named: oldName, to: newName)
        pipeline.setSpeakerProfiles(settings.speakerProfiles)
        speakerLabelsChanged()
        historyWriter.renameSpeakerInBackground(from: oldName, to: newName)
    }

    /// A name was given, changed or removed. The lines on screen show the
    /// new labels at once; the saved copies of their conversations have to
    /// be written again to match. The open conversation's autosave would
    /// catch up, but one that a quiet break had already closed and saved
    /// kept the old names in History for good.
    private func speakerLabelsChanged() {
        for closed in closedHistorySessions {
            saveClosed(closed)
        }
        if !currentHistorySegments.isEmpty {
            persistHistory(ended: false, inBackground: true)
        }
        refreshLockScreen()
    }

    public func displayName(for segment: TranscriptSegment) -> String {
        pipeline.displayName(for: segment)
    }

    /// Who said the line a keyword hit matched, respecting the same
    /// show-speaker-names setting the caption rows themselves do -- a
    /// keyword banner shouldn't reveal a name the rest of the screen is
    /// hiding.
    public func speakerName(for hit: KeywordHit) -> String? {
        guard display.showSpeakerNames,
              let segment = segments.first(where: { $0.id == hit.segmentID }),
              segment.speakerClusterID != nil
        else { return nil }
        return displayName(for: segment)
    }

    // MARK: - History

    /// Writes the current transcript to history (if there is anything and
    /// history is on). Called by the autosave loop, on every phase change,
    /// and when the app goes to the background — so a conversation is never
    /// lost to a crash or a force-quit.
    ///
    /// `inBackground` is for the periodic autosave: the conversation is
    /// encoded and written off the main thread so a long one doesn't
    /// stutter the captions. Every other save waits until it is on disk.
    /// What is actually writing the captions: her settings, or the phone's
    /// own model while it covers for the cloud (see `isCoveringForCloud`).
    /// A saved conversation says which engine wrote it, and a line is
    /// judged sure or not by that engine's cutoffs, on screen as in History.
    var transcribingSettings: AppSettings {
        pipeline.isCoveringForCloud ? (pipeline.activeSettings ?? settings) : settings
    }

    /// The language the captions on screen were started in, read when the
    /// conversation is first looked at (its listening starts) and then kept
    /// for it. A change of the setting lands before the captions restart,
    /// and a save in between must not label the old words with the new one.
    @ObservationIgnored private var historyLanguage: (id: UUID, code: String)?

    private var spokenLanguageCode: String {
        if let kept = historyLanguage, kept.id == historySessionID { return kept.code }
        let code = pipeline.activeSettings?.languageCode ?? settings.languageCode
        historyLanguage = (historySessionID, code)
        return code
    }

    private var historyConversationStart: TimeInterval? {
        callBeingSaved?.startedAt ?? ConversationBreak.start(listeningSince: historySessionStartedAt, firstLineAt: currentHistorySegments.first?.startTimestamp)
    }

    public func persistHistory(ended: Bool, endedAt: TimeInterval? = nil, inBackground: Bool = false) {
        guard let record = historyRecord(ended: ended, endedAt: endedAt) else { return }
        defer { deleteExpiredHistoryIfDue() }
        if inBackground {
            saveInBackground(making: record)
        } else {
            historyWriter.saveNow(record())
            refreshSavingTrouble()
        }
    }

    private func historyRecord(ended: Bool, endedAt: TimeInterval? = nil) -> (@Sendable () -> TranscriptSessionRecord)? {
        guard settings.saveHistory else { return nil }
        let lines = pipeline.segments
        let offset = min(historySegmentOffset, lines.count)
        let excluded = pipeline.historyExcludedIDs
        // After a conversation break the next conversation starts at its
        // first line, not at the moment the break was noticed.
        let first = lines[offset...].first { !excluded.contains($0.id) }
        guard let startedAt = callBeingSaved?.startedAt
            ?? ConversationBreak.start(listeningSince: historySessionStartedAt, firstLineAt: first?.startTimestamp)
        else { return nil }
        // A save after captions stopped (going to the background, a star,
        // a name, Clear, a start that failed) keeps the end the stop wrote.
        // Without it the saved conversation turned open again, or ended at
        // the time of that save: cleared a day later, it lasted a day.
        let kept = historySessionEnd.flatMap { $0.id == historySessionID && !pipeline.phase.isListening ? $0.at : nil }
        let end: TimeInterval?
        if ended {
            let at = endedAt ?? kept ?? Date().timeIntervalSince1970
            historySessionEnd = (historySessionID, at)
            end = at
        } else {
            end = kept
        }
        // What the record is made of is read here; the record itself is
        // made from it later, on the writer's queue for an autosave. Made
        // here, a whole day's lines held up the captions every twenty
        // seconds on a slower phone.
        let names = pipeline.speakerNames()
        let id = historySessionID
        let using = transcribingSettings
        let engine = using.engine
        let model = using.modelDescription
        let input = selectedInput?.portName
        let starred = starredSegmentIDs
        let language = spokenLanguageCode
        let utcOffset = HistoryDays.localOffset(at: startedAt)
        let zone = TimeZone.current.identifier
        let callTitle = callBeingSaved?.title
        let record: @Sendable () -> TranscriptSessionRecord = {
            var made = TranscriptSessionRecord.make(
                from: Self.historyLines(lines, in: offset..<lines.count, excluding: excluded),
                speakerName: { names($0) },
                id: id,
                startedAt: startedAt,
                endedAt: end,
                engine: engine,
                modelVariant: model,
                inputName: input,
                starred: starred,
                languageCode: language,
                utcOffsetSeconds: utcOffset,
                timeZoneIdentifier: zone
            )
            if let callTitle {
                made.title = callTitle
                made.titleIsAutomatic = true
            }
            return made
        }
        return record
    }

    /// Saves without holding up the captions, and has the saving-failed
    /// banner reflect this save as soon as it lands, not at the next one.
    private func saveInBackground(_ record: TranscriptSessionRecord) {
        saveInBackground(making: { record })
    }

    private func saveInBackground(making record: @escaping @Sendable () -> TranscriptSessionRecord) {
        historyWriter.saveInBackground(making: record) { [weak self] in
            Task { @MainActor [weak self] in self?.refreshSavingTrouble() }
        }
    }

    /// Returns once every history save already asked for has finished.
    func waitForHistorySaves() {
        historyWriter.waitUntilIdle()
    }

    /// Why the latest history save didn't reach the disk, or nil when it
    /// did. Read when a screen draws; it isn't observed.
    public var historySaveFailure: String? { historyWriter.lastFailure }

    /// Reads a saved conversation as History shows it, from any thread: as
    /// it will be saved, with what still waits for room on a full phone
    /// (see `TranscriptHistoryWriter.loadNow(id:)`). Throws when its file is
    /// there but can't be read just now, so History keeps what it shows, or,
    /// opening it, says so and reads it again; nil when the conversation is
    /// gone.
    public var savedConversation: @Sendable (UUID) throws -> TranscriptSessionRecord? {
        let writer = historyWriter
        return { try writer.loadNow(id: $0) }
    }

    /// Stars or unstars a line of a saved conversation. A line still on
    /// the caption screen goes through `toggleStar`, whose starred set the
    /// next autosave writes; one gone from the screen is changed on disk.
    /// False when the star could not be saved and stayed as it was, and for
    /// a line of the conversation being captioned that is no longer on
    /// screen (a replay heard that speech again and took the line off):
    /// the next autosave, written from the lines on screen, dropped a star
    /// written to its file alone, with the line.
    ///
    /// `wanted`, when given, is the state the line takes, on screen or not;
    /// a line on screen that has it already is still saved, so its file
    /// follows. The starred lines list shows the stars of the files, which a
    /// version waiting for room or the caption screen can differ from (a
    /// star taken off there while the phone was full), and its Remove the
    /// star, as a tap, put the star back on such a line.
    @discardableResult
    public func toggleStarInHistory(sessionID: UUID, segmentID: UUID, to wanted: Bool? = nil) -> Bool {
        defer { refreshSavingTrouble() }
        guard let segment = pipeline.segments.first(where: { $0.id == segmentID }) else {
            guard sessionID != historySessionID else { return false }
            return historyWriter.toggleStarNow(sessionID: sessionID, segmentID: segmentID, keepingRefused: false, to: wanted) != nil
        }
        let had = starredSegmentIDs.contains(segmentID)
        setStar(segment, to: wanted ?? !had)
        // The opened conversation reads its file straight back: before
        // the queued save landed, the star looked untouched and a
        // second tap took it off.
        historyWriter.waitUntilIdle()
        let saved = historyStore.load(id: sessionID)?.segments.first { $0.id == segmentID }?.isStarred
        if saved == starredSegmentIDs.contains(segmentID) { return true }
        // The save failed (or the file can't be read back to show it): the
        // line goes back to the star History shows, and is saved that way,
        // so neither the save left waiting nor a second tap brings back a
        // star the person was told didn't change.
        setStar(segment, to: had)
        historyWriter.waitUntilIdle()
        return false
    }

    /// Names a saved conversation, in order with any autosave in flight.
    /// False when the name was lost (the disk refused it), so the screen
    /// can say so instead of showing a name History doesn't have.
    @discardableResult
    public func renameConversation(id: UUID, title: String) -> Bool {
        // The conversation still going may not have reached the disk yet
        // (the first autosave comes after 20 s), and a name given to a
        // conversation that isn't saved would be dropped without a word.
        if id == historySessionID { persistHistory(ended: false) }
        let kept = historyWriter.renameNow(id: id, title: title)
        refreshSavingTrouble()
        return kept
    }

    /// Observable, so Settings looks for a damaged copy again after a reset.
    public private(set) var settingsWereReset = false

    public func hasDamagedSettingsCopy() async -> Bool {
        let store = settingsStore
        return await Task.detached(priority: .utility) { store.hasDamagedCopy }.value
    }

    public func deleteDamagedSettingsCopy() async -> Bool {
        let store = settingsStore
        return await Task.detached(priority: .userInitiated) { store.deleteDamagedCopy() }.value
    }

    /// Hides the saving-failed banner until saving works and fails again.
    public func dismissSavingTrouble() {
        savingTrouble.dismiss()
    }

    private func refreshSavingTrouble() {
        if settingsWereReset != settingsStore.wasReset { settingsWereReset = settingsStore.wasReset }
        var settingsFailed = settingsSaveError != nil
        #if DEBUG
        settingsFailed = settingsFailed || savesFailForScreenshots
        #endif
        var next = savingTrouble
        next.update(
            settingsFailed: settingsFailed,
            historyFailed: settings.saveHistory && historySaveFailure != nil,
            settingsUnreadable: settingsStore.isUnreadable,
            settingsWereReset: settingsStore.wasReset
        )
        // Only a real change redraws the caption screen.
        if next != savingTrouble { savingTrouble = next }
    }

    /// Deletes a saved conversation. If it is the one still being
    /// captioned, the lines already on screen stay there but are no longer
    /// saved: the next words start a new conversation, so the autosave
    /// can't quietly bring the deleted one back.
    public func deleteConversation(id: UUID) throws {
        // Disk first: if the delete fails, the conversation on screen keeps
        // saving to the record that is still there. Nothing can queue an
        // autosave in between, since this runs on the main actor.
        try historyWriter.deleteNow(id: id, journal: journal)
        ExportScratchFolder.standard.withdraw([id])
        ExportScratchFolder.standard.clear(keeping: openedHistoryIDs.subtracting([id]))
        closedHistorySessions.removeAll { $0.id == id }
        if recentConversation?.id == id { recentConversation = nil }
        if id == historySessionID {
            forgetCurrentConversation()
        }
        // Deleting the conversation that couldn't be written ends its
        // warning in the writer; the banner follows now, not at a save that
        // may never come.
        refreshSavingTrouble()
    }

    /// The saved conversation the line at `index` belongs to, so the
    /// caption screen can open it; nil when saving is off or failing (it
    /// might never have reached the disk) or that conversation was deleted.
    public func savedConversationID(holdingLineAt index: Int) -> UUID? {
        guard settings.saveHistory, historySaveFailure == nil else { return nil }
        return conversationID(holdingLineAt: index, includingPublicPrefix: true)
    }

    private func conversationID(holdingLineAt index: Int, includingPublicPrefix: Bool = false) -> UUID? {
        guard pipeline.segments.indices.contains(index) else { return nil }
        let lineID = pipeline.segments[index].id
        let excluded = pipeline.historyExcludedIDs.contains(lineID)
        if index >= historySegmentOffset { return excluded ? nil : historySessionID }
        guard let closed = closedHistorySessions.last(where: { $0.lines.contains(index) }) else { return nil }
        // Navigation opens the saved prefix. A problem report refers to the full line on screen.
        guard !excluded || (includingPublicPrefix && closed.publicPrefixes[lineID] != nil) else { return nil }
        return closed.id
    }

    /// Whether `id` is the conversation still being captioned right now --
    /// its saved copy keeps changing underneath a screen that opened it,
    /// unlike every other (closed) conversation's, which is fixed for good.
    public func isCurrentConversation(_ id: UUID) -> Bool {
        id == historySessionID
    }

    /// Deletes every saved conversation, including the one in progress.
    public func deleteAllConversations() throws {
        let everyConversation = Set(historyStore.listSummaries().map(\.id)).union(openedHistoryIDs).union([historySessionID])
        // Keep History available for a retry if the journal cannot be cleared.
        guard deleteMarkedCaptionLines() else { throw CocoaError(.fileWriteUnknown) }
        try historyWriter.deleteAllNow()
        ExportScratchFolder.standard.withdraw(everyConversation)
        ExportScratchFolder.standard.clear()
        recentConversation = nil
        let audioDeletionFailed = problemAudio?.deleteAll() == false
        closedHistorySessions = []
        forgetCurrentConversation()
        refreshSavingTrouble()
        if audioDeletionFailed { throw CocoaError(.fileWriteUnknown) }
    }

    /// Whether the journal still holds caption lines a marked problem kept.
    public var hasMarkedCaptionLines: Bool {
        journal?.entries().contains { ProblemSnapshot.isCaptionLine($0.text) } ?? false
    }

    /// Deletes the caption lines marked problems kept in the journal, and
    /// nothing else in it. With saving off there may be no conversation
    /// or audio clip to delete in History.
    @discardableResult
    public func deleteMarkedCaptionLines() -> Bool {
        journal?.removeEntries(where: ProblemSnapshot.isCaptionLine) ?? true
    }

    private func forgetCurrentConversation() {
        historySessionID = UUID()
        historySegmentOffset = pipeline.segments.count
        historySessionStartedAt = nil
    }

    // Session boundaries are screen indices. Slice before filtering so a
    // late private caption can't shift a public line into another session.
    private nonisolated static func historyLines(
        _ segments: [TranscriptSegment], in range: Range<Int>, excluding excluded: Set<UUID>,
        prefixes: [UUID: TranscriptSegment] = [:]
    ) -> [TranscriptSegment] {
        if excluded.isEmpty && prefixes.isEmpty { return range == segments.indices ? segments : Array(segments[range]) }
        return segments[range].compactMap { line in
            if let prefix = prefixes[line.id] { return prefix }
            return excluded.contains(line.id) ? nil : line
        }
    }

    private var currentHistorySegments: [TranscriptSegment] {
        let segments = pipeline.segments
        let offset = min(historySegmentOffset, segments.count)
        return Self.historyLines(segments, in: offset..<segments.count, excluding: pipeline.historyExcludedIDs)
    }

    /// Closes the saved conversation after a long quiet stretch, so the
    /// next words start a new one. Returns whether it did.
    ///
    /// Never during a call: it is one conversation however long nobody
    /// speaks, and the call screens show the words of that one alone.
    @discardableResult
    public func checkForConversationBreak(now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        guard calls.currentCall == nil else { return false }
        let lastCaptionAt = currentHistorySegments.map(\.lastUpdateTimestamp).max()
        guard ConversationBreak.shouldStartNew(lastCaptionAt: lastCaptionAt, now: now) else { return false }
        closeHistorySession(endedAt: lastCaptionAt)
        pipeline.startNewConversation()
        return true
    }

    /// Ends the saved conversation and starts the next one at the next
    /// line. Its lines stay on screen, and a star or a name given to one
    /// of them later still reaches its file. A conversation had while
    /// saving was off is never saved, then or later.
    private func closeHistorySession(endedAt: TimeInterval?, publicPrefixes: [UUID: TranscriptSegment] = [:]) {
        if settings.saveHistory {
            persistHistory(ended: true, endedAt: endedAt)
            if let startedAt = historyConversationStart {
                closedHistorySessions.append(ClosedHistorySession(
                    id: historySessionID,
                    lines: historySegmentOffset..<pipeline.segments.count,
                    publicPrefixes: publicPrefixes,
                    startedAt: startedAt,
                    endedAt: endedAt,
                    engine: transcribingSettings.engine,
                    modelVariant: transcribingSettings.modelDescription,
                    inputName: selectedInput?.portName,
                    languageCode: spokenLanguageCode
                ))
            }
        }
        historySessionID = UUID()
        historySegmentOffset = pipeline.segments.count
        historySessionStartedAt = nil
    }

    /// Keeps the autosave loop matched to whether we're listening.
    public func historySessionDidChangePhase() {
        historySawListening = pipeline.phase.isListening
        if pipeline.phase.isListening {
            // Talking again: the next stop writes a new end.
            historySessionEnd = nil
            checkForConversationBreak()
            // A conversation that began after a break, while listening,
            // already has lines: it starts at the first, not at this resume.
            if historySessionStartedAt == nil {
                historySessionStartedAt = currentHistorySegments.first?.startTimestamp ?? Date().timeIntervalSince1970
            }
            if autosaveTask == nil {
                autosaveTask = Task { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: Self.autosaveIntervalSeconds * 1_000_000_000)
                        guard let self, !Task.isCancelled else { return }
                        if !self.checkForConversationBreak() {
                            self.persistHistory(ended: false, inBackground: true)
                        }
                        await self.saveFitMeasurementIfReady()
                    }
                }
            }
        } else {
            autosaveTask?.cancel()
            autosaveTask = nil
            persistHistory(ended: true)
        }
    }

    // MARK: - Calls

    /// What the screens show of a call and what a person can do in one.
    public let calls: CallsModel
    @ObservationIgnored private let callCaptions: CallCaptions?
    /// The conversation a call is saved as, and its name in History.
    @ObservationIgnored private var callConversation: CallConversation?

    private struct CallConversation {
        let id: UUID
        let title: String
        /// When it connected. A call is as long as it was, however late the
        /// first word came and however long nobody spoke at its end.
        let startedAt: TimeInterval
    }

    private var callBeingSaved: CallConversation? {
        callConversation.flatMap { $0.id == historySessionID ? $0 : nil }
    }

    /// Where a typed reply would go now. A button keeps the one it was drawn
    /// with, so a call that ends under the finger can't turn what was meant
    /// for the caller into something said aloud in the room.
    public enum ReplyDestination: Equatable, Sendable {
        case aloud
        case caller(call: String)
    }

    public var replyDestination: ReplyDestination {
        if calls.sendsTypedText, let call = calls.currentCall { .caller(call: call.id) } else { .aloud }
    }

    @discardableResult
    public func reply(_ text: String, to destination: ReplyDestination) -> Bool {
        switch destination {
        case .aloud: !calls.repliesWait && speak(text)
        case .caller(let call): calls.send(text, to: call)
        }
    }

    public var callSettings: CallSettings {
        get { settings.calls }
        set {
            guard newValue != settings.calls else { return }
            settings.calls = newValue
            persist()
        }
    }

    /// The caller hears this phone's microphone right now.
    public var callHearsMicrophone: Bool { callCaptions?.microphoneIsOn ?? calls.line.sendsMicrophone }

    /// During a call the microphone gives only silence: the caller's words
    /// go on, but an alarm in the room would not be noticed.
    public var callRoomIsUnheard: Bool { calls.isConnected && callCaptions?.roomIsSilent == true }

    /// Whether the permission is why the microphone gives nothing in this
    /// call. A microphone that is allowed and broken says `.allowed`.
    public var callMicrophoneAccess: MicrophoneAccess {
        guard calls.isConnected, callCaptions?.microphoneIsNotAllowed == true else { return .allowed }
        return microphoneAccess == .notAsked ? .notAsked : .refused
    }

    /// Not at once: a microphone that is only starting is no fault.
    public var callerCannotHear: Bool { calls.isConnected && !callHearsMicrophone && (calls.callerUnheard || callRoomIsUnheard) }

    /// What the caller said in this call, for the simple screen: nothing the
    /// room said before it, and nobody marked not to be captioned.
    public var callLines: [TranscriptSegment] {
        if let lines = lastCallLines, calls.ended?.id == lines.call { return lines.lines }
        guard callConversation?.id == historySessionID, calls.currentCall != nil || calls.ended != nil else { return [] }
        return currentHistorySegments.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// The next conversation begins a moment after a call is over, and the
    /// screen that says so still shows the call's last words.
    private var lastCallLines: (call: String, lines: [TranscriptSegment])?

    #if DEBUG
    func startCallForScreenshots(_ call: IncomingCall) { startConversation(for: call) }
    #endif

    public func refreshMicrophoneAccess() {
        let access = readMicrophoneAccess()
        if microphoneAccess != access { microphoneAccess = access }
    }

    /// The iPhone's own question. It is asked once ever: later the answer is
    /// changed in the phone's settings.
    public func askForTheMicrophone() async {
        _ = await pipeline.requestMicrophonePermission()
        refreshMicrophoneAccess()
    }

    /// Asks for notifications as calls are turned on: iOS asks once, and a
    /// call that rings while Ozen is away shows nowhere else.
    public func askToNotifyAboutCalls() async {
        _ = await AlertNotifier.shared.requestAuthorization()
        refreshNotificationsAllowed()
    }

    /// Opens or closes the line as the settings say, and connects again when
    /// the home computer's address or code changed.
    func callsChanged() {
        // First: the computer has to forget this phone before the line closes.
        phoneRinging?.settingsChanged()
        // Settings that can't be read don't say that calls are off, and a
        // call may be ringing.
        guard let callCaptions, !settingsStore.isUnreadable else { return }
        if settings.calls.takesCalls, postNotification != nil, callActionsLanguage != uiLanguage {
            callActionsLanguage = uiLanguage
            AlertNotifier.shared.registerCallActions { [weak self] in self?.calls.notificationAction($0, notice: $1) }
        }
        // Away and not listening, iOS stops the app within seconds and the
        // line with it. Closed properly, the computer tells a caller at once
        // that nobody can answer, rather than letting it ring for nobody.
        guard isAppActive || pipeline.phase.isListening || calls.line.phase.isBusy else {
            calls.line.close()
            return
        }
        callCaptions.settingsChanged()
    }

    @ObservationIgnored private var callActionsLanguage: UILanguage?

    /// Calls on the iPhone's own call screen. Nil for a line made for a test
    /// or a picture, which must not ring on a real phone.
    @ObservationIgnored private var phoneRinging: PhoneRinging?
    @ObservationIgnored var isInBackground: @MainActor () -> Bool = { UIApplication.shared.applicationState == .background }

    /// The last step of being made: a push may be what started the app, and
    /// is delivered the moment somebody listens for it.
    func ringOnThePhone(_ make: (any CallLine, PhoneRinging.Surroundings) -> PhoneRinging) {
        let phoneRinging = make(calls.line, .init(
            takesCalls: { [weak self] in self?.mayTakeCalls ?? false },
            callerText: { CallPresentation.who($0) },
            newestWords: { [weak self] in self?.newestCallWords },
            callerVoice: { [weak self] in self?.settings.calls.callerVoice ?? .ear },
            // A push that started Ozen brought no screen, and only a screen
            // says when it goes away. Taken for being on one, an alarm heard
            // during the call would show a banner to nobody.
            callRings: { [weak self] in
                guard let self, self.isAppActive, self.isInBackground() else { return }
                self.sceneActivityChanged(isActive: false)
            },
            isInFront: { [weak self] in self?.isAppActive ?? false },
            computer: { [weak self] in self?.settingsStore.isUnreadable == false ? await self?.callComputer() : nil },
            post: { [weak self] in self?.postAwayAlert($0) },
            withdraw: { [weak self] in self?.withdrawNotification?($0) }
        ))
        self.phoneRinging = phoneRinging
        calls.phoneRings = { [ringer = phoneRinging.ringer] in ringer.phoneRings(for: $0) }
        phoneRinging.ringer.onUnshown = { [weak self] in self?.calls.ringHere() }
        calls.wakes = { [ringer = phoneRinging.ringer] in ringer.canBeWoken }
        calls.mutesOnThePhone = { [ringer = phoneRinging.ringer] in ringer.mute($0) }
        calls.voice = phoneRinging.voice
        guard settingsStore.isUnreadable else { return }
        firstUnlock = NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.takeUpSavedSettings() }
        }
        // Unlocked since the settings were read.
        takeUpSavedSettings()
    }

    @ObservationIgnored private var firstUnlock: (any NSObjectProtocol)?

    /// After a restart iOS keeps the settings locked until the first unlock.
    /// Nobody can say then that calls are off, and a push that comes says
    /// that they are on: only a computer that was given this phone's address
    /// can send one.
    private var mayTakeCalls: Bool { settings.calls.takesCalls || settingsStore.isUnreadable }

    /// The saved settings, once they can be read, without waiting for the
    /// next change to be saved.
    private func takeUpSavedSettings() {
        guard settingsStore.isUnreadable, let held = try? settingsStore.saveTakingUp(settings), !settingsStore.isUnreadable else { return }
        if settingsSaveError != nil { settingsSaveError = nil }
        if let firstUnlock { NotificationCenter.default.removeObserver(firstUnlock) }
        firstUnlock = nil
        if held != settings { takeUp(held) }
        refreshSavingTrouble()
        callsChanged()
        calls.settingsWereRead()
    }

    /// What fits a notice, for a phone that stayed locked. Nil when the
    /// person keeps captions off the lock screen.
    private var newestCallWords: String? {
        settings.display.lockScreenCaptions ? CallWordsOutside.sentence(in: callLines) : nil
    }

    private func callComputer() async -> CallComputer? {
        // A call that rings before the first unlock after a restart waits
        // for it here, for as long as the ring or the answer lasts.
        while settingsStore.isUnreadable {
            guard (try? await Task.sleep(for: .seconds(1))) != nil else { return nil }
            takeUpSavedSettings()
        }
        let settings = settings
        guard let code = await Task.detached(priority: .userInitiated, operation: { HomeServerCodeStore.read() }).value,
              !settings.homeServerAddress.isEmpty else { return nil }
        return CallComputer(
            address: settings.homeServerAddress, certificatePin: settings.homeServerCertificatePin,
            pairingCode: code, shownName: settings.calls.nameShownToCallers
        )
    }

    /// A call is a conversation of its own in History, "Call with Dana",
    /// between what was said in the room before it and after it.
    private func startConversation(for call: IncomingCall?) {
        lastCallLines = calls.ended.map { ($0.call.id, callLines) }
        let now = Date().timeIntervalSince1970
        let end = callBeingSaved == nil ? currentHistorySegments.map(\.lastUpdateTimestamp).max() : calls.ended?.at
        closeHistorySession(endedAt: end ?? now)
        pipeline.startNewConversation()
        callConversation = call.map {
            CallConversation(id: historySessionID, title: CallPresentation.historyTitle($0), startedAt: calls.connectedSince ?? now)
        }
        if pipeline.phase.isListening { historySessionStartedAt = Date().timeIntervalSince1970 }
    }

    // MARK: - Persistence

    private var pendingPersistTask: Task<Void, Never>?

    @discardableResult
    private func persist() -> Bool {
        pendingPersistTask?.cancel()
        pendingPersistTask = nil
        refreshPreviewDemand()
        var written = true
        do {
            let held = try settingsStore.saveTakingUp(settings)
            if settingsSaveError != nil { settingsSaveError = nil }
            if held != settings { takeUp(held) }
        } catch {
            settingsSaveError = String(describing: error)
            written = false
        }
        refreshSavingTrouble()
        callsChanged()
        return written
    }

    /// The saved settings came back with this session's changes once their
    /// file, which couldn't be read at launch, could be read again
    /// (`SettingsStore.saveTakingUp`). As at launch, the away alerts, the
    /// saved voices, the sound alerts (paused or not) and the app's language
    /// follow them, and running captions start again on the person's own
    /// language and engine, unless the change being saved restarts them
    /// anyway.
    private func takeUp(_ held: AppSettings) {
        let before = settings
        settings = held
        revokeCellularDownloads(from: before.allowCellularModelDownload, to: held.allowCellularModelDownload)
        preparePhone()
        refreshPreviewDemand()
        backgroundAlerts.isEnabled = settings.notifyWhenInBackground
        backgroundAlerts.quietHours = settings.quietHours
        observeWarnings()
        pipeline.settingsTakenUp(settings, replacing: before)
        if settings.appLanguage != before.appLanguage { applyAppLanguage() }
        refreshLockScreen()
        takenUpRestart = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            self.takenUpRestart = nil
            await self.restartIfRunning()
        }
    }

    @ObservationIgnored private var takenUpRestart: Task<Void, Never>?

    /// Coalesces rapid-fire settings changes into one write instead of
    /// many: a Slider fires its binding's setter at every step while
    /// dragging, not only on release, so a property driven by one (font
    /// size, speech rate, the speaker-similarity threshold) would
    /// otherwise trigger a full synchronous settings-file write per step.
    /// `flushPendingSettingsSave()` writes immediately if the app leaves
    /// the foreground before the debounce fires, so a change made right
    /// before backgrounding is never lost.
    private func schedulePersist() {
        pendingPersistTask?.cancel()
        pendingPersistTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.persist()
        }
    }

    public func flushPendingSettingsSave() {
        guard pendingPersistTask != nil else { return }
        persist()
    }

    /// iOS is running out of memory and ends the biggest apps next, with no
    /// further warning: what was said since the last autosave (up to 20 s)
    /// is written now, not lost with the app.
    public func handleMemoryWarning(footprintBytes: Int64?) {
        pipeline.handleMemoryWarning(footprintBytes: footprintBytes, pausedForSpeech: speechPause.isHoldingCaptions && !isInterruptedBySystem)
        URLCache.shared.removeAllCachedResponses()
        persistHistory(ended: false)
    }
}

@MainActor
private final class CallsOwner {
    weak var viewModel: LiveCaptionViewModel?
}

/// A buzz the device couldn't give, flashed at the screen's edge instead.
/// Every one is new, so the same buzz twice flashes twice.
public struct BuzzStandIn: Equatable, Identifiable, Sendable {
    public let id = UUID()
    public let vibration: AlertVibration
}

/// What the outside world (Siri, Shortcuts, a URL) can ask the app to do.
public enum AppAction: Equatable, Sendable {
    case startCaptions
    case stopCaptions
    case speak(String)
    /// The full-screen pad in big letters, for someone to type to her.
    case showBigText
}
