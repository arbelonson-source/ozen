public enum FirstRunNote: Sendable, Equatable {
    case modelDownload
    case speechPermission
    case homeComputer
    case none
}

public struct OnboardingSummary: Sendable {
    public enum Heading: Sendable, Equatable { case microphoneDenied, pending, ready }
    public let heading: Heading
    public let needsDownload: Bool

    public init(microphone: Bool?, note: FirstRunNote, modelInstalled: Bool?) {
        needsDownload = note == .modelDownload && modelInstalled == false
        if microphone == false {
            heading = .microphoneDenied
        } else if microphone == nil || (note == .modelDownload && modelInstalled != true) || note == .speechPermission {
            heading = .pending
        } else {
            heading = .ready
        }
    }
}

extension TranscriptionEngineKind {
    public var firstRunNote: FirstRunNote {
        switch self {
        case .whisperKit: return .modelDownload
        case .appleSpeech: return .speechPermission
        case .homeServer: return .homeComputer
        case .cloud: return .none
        }
    }
}

extension AppSettings {
    public var audioLeavesPhone: Bool {
        switch engine {
        case .homeServer, .cloud: return true
        case .appleSpeech: return allowServerFallbackForAppleSpeech
        case .whisperKit: return false
        }
    }
}
