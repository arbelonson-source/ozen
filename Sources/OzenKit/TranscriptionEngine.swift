import Foundation

/// Which speech-to-text engine is producing tokens. Kept as a plain enum
/// (rather than inferring it from the concrete type) so it can be stored in
/// `AppSettings`, shown in Settings, and switched by the user at runtime.
public enum TranscriptionEngineKind: String, Codable, Sendable, CaseIterable {
    case whisperKit
    case appleSpeech
    /// A speech model on the internet (see `CloudSpeech`).
    case cloud
    /// The family's own GPU computer (see `HomeServer`).
    case homeServer

    /// The name Settings gives it, in the app's language: a saved
    /// conversation's details showed "Home server" under Hebrew captions.
    public var displayName: String { displayName(in: Localization.language) }

    public func displayName(in language: UILanguage) -> String {
        switch self {
        case .whisperKit: return tr("Whisper (במכשיר)", "Whisper (on device)", in: language)
        case .appleSpeech: return tr("זיהוי הדיבור של אפל", "Apple’s speech recognition", in: language)
        case .cloud: return tr("תמלול בענן", "Cloud transcription", in: language)
        case .homeServer: return tr("המחשב בבית", "Home computer", in: language)
        }
    }
}

/// One update from an engine about a single in-progress or finished
/// utterance. Engines emit many of these per utterance as more audio
/// arrives — the same `utteranceID` with growing/changing `text` — and
/// mark the last one `isFinal` when the utterance is done. `CaptionStabilizer`
/// is what turns this stream into stable, displayable segments.
public struct TranscriptToken: Sendable, Equatable {
    public let utteranceID: UUID
    public var text: String
    public let isFinal: Bool
    public let timestamp: TimeInterval
    /// An empty pass carried the previous words forward to a later audio position.
    public var reusesPreview: Bool
    public var speakerClusterID: Int?
    /// Engine-reported confidence in 0...1 when the engine has one (Apple
    /// Speech reports per-segment confidence; Whisper exposes log-probs that
    /// get mapped into this range). Nil means the engine said nothing.
    public var confidence: Float?
    /// The engine heard a different person start talking here, in the same
    /// stretch of audio as the line before (see `CloudSpeech.turns`). The
    /// voice heard just before belongs to that other line, not this one.
    public var startsNewSpeakerTurn: Bool
    /// The words the engine was least sure of, when it can tell one word
    /// from another (see `UncertainWords`). Empty means nothing to mark.
    public var uncertainWords: [String]
    /// How many of the voice model's 0.256 s chunks heard a voice in the
    /// audio behind this text, when the phone's own Whisper scored it (see
    /// `WhisperResultFilter.isUnvoicedPhrase`). Nil means nothing counted.
    public var voicedChunks: Int?
    /// Where the speech behind this text begins, in samples counted from the
    /// first sample the engine was given on this stream (as
    /// `setDecodeProgress` counts), when the engine can say. The replay's
    /// grace uses it: words that begin after it are live speech. Nil means
    /// nothing is said, and the words count as before the grace.
    public var speechStartSample: Int?
    /// Earliest audio in the request, even when the speaker's individual turn has no times.
    public var historyStartSample: Int?
    /// Where the audio this text was read from ends, counted as
    /// `speechStartSample` is. With both, a line that appears late takes
    /// the voice heard in its own audio.
    public var speechEndSample: Int?
    /// Set by the pipeline, which knows which engine and model are running.
    public var scoredBy: CaptionConfidence.Scorer? = nil
    /// A final for a line the lost connection cut short: shown as it stands, but not finished.
    public var isCutOff = false
    /// The exact preceding line when a duration limit divided continuous speech.
    public let continuesAfterCut: UUID?
    /// Set by the pipeline: the spoken language the engine was listening in.
    public var languageCode: String? = nil

    public init(
        utteranceID: UUID,
        text: String,
        isFinal: Bool,
        timestamp: TimeInterval,
        speakerClusterID: Int? = nil,
        confidence: Float? = nil,
        startsNewSpeakerTurn: Bool = false,
        uncertainWords: [String] = [],
        voicedChunks: Int? = nil,
        speechStartSample: Int? = nil,
        speechEndSample: Int? = nil,
        isCutOff: Bool = false,
        continuesAfterCut: UUID? = nil,
        reusesPreview: Bool = false,
        historyStartSample: Int? = nil
    ) {
        self.utteranceID = utteranceID
        self.text = text
        self.isFinal = isFinal
        self.timestamp = timestamp
        self.speakerClusterID = speakerClusterID
        self.confidence = confidence
        self.startsNewSpeakerTurn = startsNewSpeakerTurn
        self.uncertainWords = uncertainWords
        self.voicedChunks = voicedChunks
        self.speechStartSample = speechStartSample
        self.speechEndSample = speechEndSample
        self.isCutOff = isCutOff
        self.continuesAfterCut = continuesAfterCut
        self.reusesPreview = reusesPreview
        self.historyStartSample = historyStartSample
    }
}

/// What an engine is doing while it gets ready. Whisper has to download
/// hundreds of megabytes of model on first launch and then compile it for
/// the Neural Engine — that can take minutes, and the very first version of
/// the app showed nothing at all during that time, which read as "broken".
/// Every stage is reported so the screen can say exactly what's happening.
public struct EnginePreparationProgress: Sendable, Equatable {
    public enum Stage: String, Sendable, Equatable, CaseIterable {
        case checkingSupport
        case requestingPermission
        case downloadingModel
        /// The last byte is in and the file's checksum is being verified.
        case checkingModel
        case loadingModel
        case warmingUp
    }

    public var stage: Stage
    /// 0...1 when the engine can measure it (downloads), nil when it can't
    /// (CoreML compilation gives no progress at all).
    public var fraction: Double?
    /// Free-form technical detail for the diagnostics screen, e.g. the
    /// model variant being fetched. Not user-facing copy.
    public var detail: String?
    /// The model has not been loaded on this phone since it was downloaded
    /// or since iOS was last updated: the load compiles it for the chip and
    /// takes minutes instead of seconds, and the screen should say so
    /// rather than look stuck.
    public var isFirstTime: Bool
    /// A load that is not a first set-up but has run for a while anyway
    /// (iOS threw the phone's compiled copy away to free space, say): set by
    /// the pipeline, so the screen stops saying "just a moment".
    public var isTakingLong: Bool

    public init(stage: Stage, fraction: Double? = nil, detail: String? = nil, isFirstTime: Bool = false, isTakingLong: Bool = false) {
        self.stage = stage
        self.fraction = fraction
        self.detail = detail
        self.isFirstTime = isFirstTime
        self.isTakingLong = isTakingLong
    }

    /// How often a download's fraction alone is put on screen when it
    /// hasn't reached another whole percent, so the time left stays fresh.
    public static let fractionIntervalSeconds: TimeInterval = 1

    /// Whether this update is worth showing after `shown`, which went on
    /// screen at `shownAt`: another step or model, another whole percent
    /// (what the screen shows), or a second later. A download reports every
    /// chunk off the network, and each report redrew the caption screen.
    public func isNews(after shown: EnginePreparationProgress, shownAt: TimeInterval, now: TimeInterval) -> Bool {
        guard stage == shown.stage, detail == shown.detail, let fraction, let shownFraction = shown.fraction else {
            return self != shown
        }
        return Self.percent(fraction) != Self.percent(shownFraction)
            || now - shownAt >= Self.fractionIntervalSeconds
    }

    private static func percent(_ fraction: Double) -> Int {
        Int((fraction * 100).rounded())
    }
}

/// Why an engine can't be used, structured so the UI can decide what to
/// offer (a retry button, a "open Settings" button, a suggestion to try the
/// other engine) instead of pattern-matching on English error text.
public struct EngineUnavailability: Sendable, Equatable, Error {
    public enum Kind: String, Sendable, Equatable {
        case permissionDenied
        /// iPhone only: Screen Time or whoever manages the phone has turned
        /// speech recognition off for the whole phone. Ozen's page in
        /// Settings has no switch for it then, unlike `permissionDenied`.
        case speechRecognitionRestricted
        case languageNotSupportedOnDevice
        case modelDownloadFailed
        case modelLoadFailed
        /// The model still has to be downloaded, the phone is on cellular
        /// data or Low Data Mode, and nobody said that's fine.
        case waitingForWiFi
        /// The phone doesn't have room for the model (see `StorageSpaceGate`).
        case notEnoughStorage
        /// Cloud captions have no key, or the cloud service turned the key down.
        case cloudKeyNeeded
        /// The cloud key has used up its credit or spending limit.
        case cloudOutOfCredit
        /// The chosen cloud service does not know the spoken language.
        case cloudLanguageNotCovered
        /// Cloud captions can't reach the internet.
        case noInternet
        /// The home server didn't answer, or the connection to it dropped.
        case homeServerUnreachable
        /// The home server turned the pairing code down, or there is none.
        case homeServerRejected
        case temporarilyUnavailable
        case other
    }

    public var kind: Kind
    public var detail: String
    /// For `waitingForWiFi` and `notEnoughStorage`: how big the download
    /// is, so the screen can say.
    public var downloadMegabytes: Int?
    /// For `notEnoughStorage`: how much more room has to be freed, when known.
    public var missingMegabytes: Int?
    /// The model on the phone was found damaged and removed, so the
    /// screen can say why it is downloading again.
    public var modelWasRemoved: Bool
    /// The download lost its connection. Keep this reason if a network
    /// change puts the failed download on hold for Wi-Fi.
    public var connectionLost: Bool

    public init(kind: Kind, detail: String, downloadMegabytes: Int? = nil, missingMegabytes: Int? = nil, modelWasRemoved: Bool = false, connectionLost: Bool = false) {
        self.kind = kind
        self.detail = detail
        self.downloadMegabytes = downloadMegabytes
        self.missingMegabytes = missingMegabytes
        self.modelWasRemoved = modelWasRemoved
        self.connectionLost = connectionLost
    }
}

extension EngineUnavailability {
    public static let speechRecognitionRestricted = EngineUnavailability(
        kind: .speechRecognitionRestricted,
        detail: "Speech recognition authorization status: restricted"
    )
}

/// Whether an engine can actually be used right now, in this language, on
/// this device. Distinct from "engine exists" — e.g. Apple's on-device
/// Hebrew model may simply not be installed on a given iOS version, and the
/// app needs to say so rather than silently falling back to a server-based
/// mode that would break the on-device-only requirement without telling
/// anyone.
public enum EngineAvailability: Sendable, Equatable {
    case available
    case unavailable(EngineUnavailability)

    public static func unavailable(_ kind: EngineUnavailability.Kind, _ detail: String) -> EngineAvailability {
        .unavailable(EngineUnavailability(kind: kind, detail: detail))
    }

    public var unavailability: EngineUnavailability? {
        if case .unavailable(let why) = self { return why }
        return nil
    }
}

/// A live, streaming speech-to-text engine. Implementations that touch
/// Apple-only frameworks (WhisperKit, `SFSpeechRecognizer`) live in
/// `OzenPlatform`; this protocol itself has no platform dependency so the
/// rest of the pipeline (`CaptionStabilizer`, `CaptionPipeline`) can be
/// tested against a fake engine with no audio or CoreML involved.
public protocol TranscriptionEngine: Sendable {
    var kind: TranscriptionEngineKind { get }

    /// Does whatever slow work is needed before `stream` can produce
    /// tokens (permissions, model download, model load), reporting each
    /// stage through `progress`. Must be safe to call again on an engine
    /// that's already prepared — the pipeline caches engine instances
    /// across restarts precisely so a second call is instant.
    func prepare(
        languageCode: String,
        progress: @escaping @Sendable (EnginePreparationProgress) -> Void
    ) async -> EngineAvailability

    /// Makes the next `prepare` ask the service again instead of trusting
    /// an approval from a moment ago, for the checks on whether a service
    /// that failed is back. Engines that keep none ignore it.
    func forgetApproval() async

    /// Consumes rolling PCM float buffers and yields tokens as they become
    /// available. `audio` is expected to be short, sequential chunks (a
    /// couple hundred ms to a couple seconds each) rather than one big
    /// buffer per utterance — that's what makes the result "live".
    func stream(
        languageCode: String,
        audio: AsyncStream<[Float]>
    ) -> AsyncThrowingStream<TranscriptToken, Error>

    /// How much `prepare` would have to download first, in megabytes, or
    /// nil when nothing big is needed (the model is already on the phone,
    /// or the engine doesn't download). Asked before `prepare` so a large
    /// download can wait for Wi-Fi.
    func pendingDownloadMegabytes() async -> Int?

    /// The free space that download needs at its peak, in megabytes: more
    /// than the download when the model is compiled on the phone beside
    /// its packages. Defaults to the download itself.
    func pendingInstallMegabytes() async -> Int?

    /// Whether a download that `prepare` starts may use cellular data or
    /// Low Data Mode. Set before every `prepare`: the check before a
    /// download only sees the connection at that moment, and a download
    /// that began on Wi-Fi must stop, not move to the phone plan, when
    /// Wi-Fi drops. Engines that download nothing ignore it.
    func setCellularDownloadAllowed(_ allowed: Bool) async

    /// Stops a model download `prepare` has running, if any, so that a
    /// preparation nobody wants any more ends soon instead of finishing
    /// the download first. A model already loading is left to finish.
    /// Engines that download nothing ignore it.
    func cancelDownload() async

    /// Names and words to bias recognition towards (see `VocabularyHints`).
    /// Called before every `stream` and again whenever the user edits the
    /// list mid-conversation; engines that can't use hints ignore it.
    func setVocabulary(_ terms: [String]) async

    /// How to ask whether the phone's own model is installed and could take
    /// over if this engine's service stops answering. Set before every
    /// `stream`, and asked only when a request gets no answer, so the
    /// answer is never older than the failure. A cloud engine that hears
    /// nothing back and is told yes hands over at once instead of
    /// retrying for minutes; others ignore it.
    func setPhoneModelCheck(_ check: @escaping @Sendable () async -> Bool) async

    /// Whether this engine reports `setDecodeProgress`. The pipeline counts
    /// the replay's grace by that report when it does, and by the audio the
    /// engine takes from the stream when it does not.
    var reportsDecodeProgress: Bool { get }
    /// Whether its tokens say where in the audio they end (`speechEndSample`).
    var reportsSpeechPositions: Bool { get }

    /// How the engine says how many input samples its decoding has got
    /// through, counted from the first sample of the stream: audio it read
    /// ahead of a slow pass is not counted until a pass has covered it, and
    /// the words that pass found are yielded before the report is made. Set before
    /// every `stream`; nil clears it. Engines that report nothing ignore it.
    /// The report is `(position, tokens)`: `tokens` is how many tokens the
    /// engine had yielded on that stream when it reported, so the pipeline
    /// can act on the position only after it has handled all of them.
    func setDecodeProgress(_ report: (@Sendable (_ position: Int, _ tokens: Int) -> Void)?) async

    /// Whether speech the stream has taken in is still waiting to be decoded
    /// into a finished line: heard, not yet captioned. A model taking over at
    /// a pause waits for this to be false, or restarting cuts that speech off.
    var hasUndecodedSpeech: Bool { get }

    /// Samples classified by this stream, including replay. A starter
    /// cannot give up audio still queued between capture and its intake.
    var intakeSamples: Int? { get }

    /// How many final lines the current stream has yielded so far. The
    /// pipeline handles them on its own actor, a moment after they are
    /// yielded, so a model taking over also waits until it has handled this
    /// many, or the restart drops the last line.
    var finalsYielded: Int { get }

    /// Whether this engine says when its stream is connected (`setConnectionReport`).
    var reportsConnection: Bool { get }

    /// How the engine says its stream is open and the service is ready for
    /// audio, before any caption arrives (a connected stream can stay silent
    /// for as long as nobody speaks). Set before every `stream`; nil clears it.
    /// Engines that report nothing ignore it.
    func setConnectionReport(_ report: (@Sendable () -> Void)?) async

    /// What the engine knows about how its work has gone (how long passes
    /// take, how much it threw away), for the journal when a problem is
    /// marked. Nil from engines that keep no such count.
    func diagnosticsSummary() async -> String?

    /// How long this engine's live passes have taken on this phone, once
    /// it has run enough of them to say; nil from engines that do not time
    /// their own work.
    func livePassMeasurement() async -> LivePassMeasurement?

    /// The same, from the passes that count towards whether this model
    /// suits the phone (`ModelFitWatch.counts`): none taken hot or in Low
    /// Power Mode.
    func fitPassMeasurement() async -> LivePassMeasurement?

    /// The same for passes made with Low Power Mode on throughout, for
    /// phones that stay in it; the measurement says `lowPower`.
    func lowPowerFitPassMeasurement() async -> LivePassMeasurement?
}

public extension TranscriptionEngine {
    var reportsDecodeProgress: Bool { false }
    var reportsSpeechPositions: Bool { false }
    var hasUndecodedSpeech: Bool { false }
    var intakeSamples: Int? { nil }
    var finalsYielded: Int { 0 }

    func forgetApproval() async {}

    func setDecodeProgress(_ report: (@Sendable (_ position: Int, _ tokens: Int) -> Void)?) async {}

    var reportsConnection: Bool { false }

    func setConnectionReport(_ report: (@Sendable () -> Void)?) async {}

    func setVocabulary(_ terms: [String]) async {}

    func setPhoneModelCheck(_ check: @escaping @Sendable () async -> Bool) async {}

    func diagnosticsSummary() async -> String? { nil }

    func livePassMeasurement() async -> LivePassMeasurement? { nil }

    func fitPassMeasurement() async -> LivePassMeasurement? { nil }

    func lowPowerFitPassMeasurement() async -> LivePassMeasurement? { nil }

    func pendingDownloadMegabytes() async -> Int? { nil }

    func pendingInstallMegabytes() async -> Int? { await pendingDownloadMegabytes() }

    func setCellularDownloadAllowed(_ allowed: Bool) async {}

    func cancelDownload() async {}

    /// `prepare` without caring about progress — for callers (and tests)
    /// that only want the yes/no answer.
    func checkAvailability(languageCode: String) async -> EngineAvailability {
        await prepare(languageCode: languageCode, progress: { _ in })
    }
}
