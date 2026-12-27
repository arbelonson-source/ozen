public enum CaptionWelcome: Equatable, Sendable {
    case preparing, listening, paused, idle, other

    public init(phase: PipelinePhase, interrupted: Bool, heldForSpeech: Bool, heldForRecording: Bool, soundsOnly: Bool) {
        guard !interrupted, !heldForSpeech, !heldForRecording, !soundsOnly else {
            self = .other
            return
        }
        switch phase {
        case .preparingEngine(let progress) where progress.stage != .checkingSupport && progress.stage != .requestingPermission:
            self = .preparing
        case .listening: self = .listening
        case .paused: self = .paused
        case .idle: self = .idle
        default: self = .other
        }
    }

    public var allowsNameOffer: Bool { self == .idle || self == .listening }

    public var title: String {
        switch self {
        case .preparing: tr("מכינים את הכתוביות", "Preparing captions")
        case .listening: tr("מאזינה.", "Listening.")
        case .paused: tr("הכתוביות מושהות", "Captions paused")
        default: tr("הכתוביות יופיעו כאן.", "Captions will appear here.")
        }
    }

    public var hint: String? {
        switch self {
        case .preparing: tr("כשהמודל יהיה מוכן, ההאזנה תתחיל אוטומטית.", "Listening starts automatically when the model is ready.")
        case .listening: tr("כשמישהו ידבר, המילים יופיעו כאן בזמן אמת.", "When someone talks, the words will appear here in real time.")
        case .paused: nil
        default: tr("אפשר לבחור מיקרופון בכפתור המיקרופון שבתחתית המסך, ולהחליף את מנוע התמלול בהגדרות.", "You can choose a microphone with the microphone button at the bottom, and change the transcription engine in Settings.")
        }
    }
}
