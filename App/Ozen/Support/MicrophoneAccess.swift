import AVFAudio
import OzenPlatform

public enum MicrophoneAccess: Sendable {
    case notAsked, allowed, refused

    @MainActor
    static func now(for microphone: AVAudioInputManager?) -> MicrophoneAccess {
        guard microphone?.standsIn != true else { return .allowed }
        return switch AVAudioApplication.shared.recordPermission {
        case .undetermined: .notAsked
        case .denied: .refused
        case .granted: .allowed
        @unknown default: .allowed
        }
    }
}
