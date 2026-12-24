import Foundation
@testable import OzenKit

@MainActor
final class FakeSynthesizer: SpeechSynthesizing {
    var isSpeaking: Bool { current != nil }
    private var current: Int?
    private(set) var requests: [String] = []
    private var queued: [Int] = []
    private var pendingCallbacks: [Int] = []
    var hasHebrewVoice = true
    var missingVoices: Set<UILanguage> = []
    var onSpeakingChanged: (@MainActor (Bool, Int) -> Void)?

    var isBusy: Bool { isSpeaking || !queued.isEmpty }

    func refreshVoice() {}

    func hasVoice(for language: UILanguage) -> Bool {
        language == .hebrew ? hasHebrewVoice : !missingVoices.contains(language)
    }

    func speak(_ text: String, rate: Float, generation: Int) {
        requests.append(text)
        cancelCurrent()
        queued.append(generation)
    }

    func stop() {
        cancelCurrent()
        queued.removeAll()
    }

    private func cancelCurrent() {
        guard let current else { return }
        self.current = nil
        pendingCallbacks.append(current)
    }

    func deliverCallbacks() {
        let callbacks = pendingCallbacks
        pendingCallbacks = []
        for generation in callbacks {
            onSpeakingChanged?(false, generation)
        }
    }

    func startNext() {
        guard !queued.isEmpty else { return }
        let generation = queued.removeFirst()
        current = generation
        onSpeakingChanged?(true, generation)
    }

    func finishCurrent() {
        guard let current else { return }
        self.current = nil
        onSpeakingChanged?(false, current)
    }
}
