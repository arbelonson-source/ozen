#if DEBUG
import Foundation
import Observation
import OzenKit

@MainActor
@Observable
final class SilentVoice: SpeechSynthesizing {
    static func asked() -> SilentVoice? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-uiTestSilentVoice"), flag + 1 < arguments.count,
              let seconds = Double(arguments[flag + 1])
        else { return nil }
        return SilentVoice(seconds: seconds)
    }

    private let seconds: Double
    @ObservationIgnored private var speaking: Task<Void, Never>?
    private(set) var isSpeaking = false
    var isBusy: Bool { speaking != nil }
    let hasHebrewVoice = true
    @ObservationIgnored var onSpeakingChanged: (@MainActor (Bool, Int) -> Void)?

    private init(seconds: Double) { self.seconds = seconds }

    func refreshVoice() {}
    func hasVoice(for language: UILanguage) -> Bool { true }

    func speak(_ text: String, rate: Float, generation: Int) {
        if let path = ProcessInfo.processInfo.environment["OZEN_SAID_LOG"], let log = OutputStream(toFileAtPath: path, append: true) {
            let line = Array((text.replacingOccurrences(of: "\n", with: "⏎") + "\n").utf8)
            log.open()
            log.write(line, maxLength: line.count)
            log.close()
        }
        speaking?.cancel()
        speaking = Task { [seconds] in
            isSpeaking = true
            onSpeakingChanged?(true, generation)
            try? await Task.sleep(for: .seconds(seconds))
            isSpeaking = false
            if !Task.isCancelled { speaking = nil }
            onSpeakingChanged?(false, generation)
        }
    }

    func stop() {
        speaking?.cancel()
        speaking = nil
    }
}
#endif
