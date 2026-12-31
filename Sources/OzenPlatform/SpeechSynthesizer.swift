import Foundation
import AVFoundation
import Observation
import OzenKit

/// Type-to-speak: the reader types (or taps a ready-made phrase) and the
/// phone says it aloud in its own language. Wraps `AVSpeechSynthesizer`, picks the
/// best available Hebrew voice, and reports when speaking starts and stops
/// so the caption pipeline can pause — otherwise the microphone would
/// caption the phone's own voice.
@MainActor
@Observable
public final class SpeechSynthesizer: SpeechSynthesizing {
    public private(set) var isSpeaking = false
    /// `AVSpeechSynthesizer.isSpeaking` is also true while an utterance is
    /// queued but not started, which is exactly the state a cancel
    /// callback needs to see.
    public var isBusy: Bool { synthesizer.isSpeaking }
    /// Whether any Hebrew voice is installed at all; without one iOS
    /// falls back to a voice that mangles Hebrew, and the UI should say so.
    /// Assumed true until the voices are read: Hebrew speech is held back
    /// without one, and a phrase tapped right after launch went silent.
    public private(set) var hasHebrewVoice = true

    public var onSpeakingChanged: (@MainActor (Bool, Int) -> Void)?

    private let synthesizer = AVSpeechSynthesizer()
    private let delegate = SpeakingDelegate()
    @ObservationIgnored private var latestGeneration = 0
    @ObservationIgnored private var voice: AVSpeechSynthesisVoice?
    /// For text with no Hebrew in it: English phrases on the Say screen, or
    /// anything typed in English. Spoken by the Hebrew voice they'd be mangled.
    @ObservationIgnored private var englishVoice: AVSpeechSynthesisVoice?
    @ObservationIgnored private var otherVoices: [UILanguage: AVSpeechSynthesisVoice?] = [:]
    private static let englishLanguageCode = "en-US"
    private let languageCode: String
    /// The voice list is read with a blocking call that must not run on the
    /// shared Swift concurrency threads, so it gets its own queue.
    private nonisolated static let voiceLookupQueue = DispatchQueue(label: "ozen.speech.voice-lookup", qos: .utility)

    public init(languageCode: String = "he-IL") {
        self.languageCode = languageCode
        synthesizer.delegate = delegate
        delegate.onChange = { [weak self] speaking, generation in
            Task { @MainActor [weak self] in
                guard let self, self.latestGeneration == generation else { return }
                self.isSpeaking = speaking
                self.onSpeakingChanged?(speaking, generation)
            }
        }
        refreshVoice()
    }

    /// Re-reads the installed voice list. Called once at launch and again
    /// whenever the app returns to the foreground (`LiveCaptionViewModel
    /// .sceneActivityChanged`), so installing or removing the Hebrew voice
    /// in iOS Settings and coming straight back is picked up without
    /// needing a relaunch.
    public func refreshVoice() {
        // Listing the installed voices reads their metadata from disk: not
        // on the main thread while the app draws its first screen. Captured
        // as a local so the detached task doesn't need to hop back to the
        // main actor just to read this instance's own immutable property.
        otherVoices = [:]
        let languageCode = self.languageCode
        let englishCode = SpeechSynthesizer.englishLanguageCode
        let voiceLookupQueue = SpeechSynthesizer.voiceLookupQueue
        Task { [weak self] in
            let identifiers = await withCheckedContinuation { continuation in
                voiceLookupQueue.async {
                    continuation.resume(returning: (SpeechSynthesizer.bestVoiceIdentifier(for: languageCode),
                                                    SpeechSynthesizer.bestVoiceIdentifier(for: englishCode)))
                }
            }
            guard let self else { return }
            if let english = identifiers.1 { self.englishVoice = AVSpeechSynthesisVoice(identifier: english) }
            guard let identifier = identifiers.0, let voice = AVSpeechSynthesisVoice(identifier: identifier) else {
                self.voice = nil
                self.hasHebrewVoice = false
                return
            }
            self.voice = voice
            self.hasHebrewVoice = voice.language == languageCode
        }
    }

    /// The highest quality voice installed for the language (enhanced and
    /// premium voices are downloaded by the user in iOS Settings).
    private nonisolated static func bestVoiceIdentifier(for languageCode: String) -> String? {
        let candidates = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == languageCode }
        let best = candidates.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: languageCode)
        return best?.identifier
    }

    public func speak(_ text: String, rate: Float, generation: Int) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: trimmed)
        // Spoken before the voice list was read: ask for the language, so
        // Hebrew never falls back to an English voice.
        guard let language = UILanguage.forSpeaking(trimmed, otherwise: Localization.language) else { return }
        switch language {
        case .hebrew:
            utterance.voice = voice ?? AVSpeechSynthesisVoice(language: languageCode)
        case .english:
            utterance.voice = englishVoice ?? AVSpeechSynthesisVoice(language: SpeechSynthesizer.englishLanguageCode)
        case let other:
            utterance.voice = otherVoice(for: other)
        }
        utterance.rate = min(max(rate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        utterance.prefersAssistiveTechnologySettings = false
        SpeakingOutputRoute.prepareToSpeak(generation: generation)
        latestGeneration = generation
        delegate.track(utterance, generation: generation)
        synthesizer.speak(utterance)
    }

    public func stop() {
        if synthesizer.stopSpeaking(at: .immediate) || !synthesizer.isSpeaking {
            SpeakingOutputRoute.finishSpeaking(generation: latestGeneration)
        }
    }

    public func hasVoice(for language: UILanguage) -> Bool {
        switch language {
        case .hebrew: return hasHebrewVoice
        case .english: return true
        default: return otherVoice(for: language) != nil
        }
    }

    /// The interface languages beyond Hebrew and English: iOS's own voice
    /// for each, looked up once. Amharic has none on most phones, and
    /// its phrases are then held back rather than read by a wrong voice.
    private func otherVoice(for language: UILanguage) -> AVSpeechSynthesisVoice? {
        if let known = otherVoices[language] { return known }
        let found = AVSpeechSynthesisVoice(language: language.speechVoiceCode)
            .flatMap { $0.language.hasPrefix(language.speechVoiceCode.prefix(2)) ? $0 : nil }
        otherVoices[language] = .some(found)
        return found
    }
}

/// `AVSpeechSynthesizerDelegate` callbacks arrive on an arbitrary queue;
/// match the utterance before crossing to the main actor, where another
/// phrase might already have replaced it.
private final class SpeakingDelegate: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    var onChange: (@Sendable (Bool, Int) -> Void)?
    private let lock = NSLock()
    private var current: (id: ObjectIdentifier, generation: Int)?

    func track(_ utterance: AVSpeechUtterance, generation: Int) {
        lock.withLock { current = (ObjectIdentifier(utterance), generation) }
    }

    private func report(_ speaking: Bool, for utterance: AVSpeechUtterance) {
        let generation = lock.withLock { () -> Int? in
            guard let current, current.id == ObjectIdentifier(utterance) else { return nil }
            if !speaking { self.current = nil }
            return current.generation
        }
        if let generation { onChange?(speaking, generation) }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        report(true, for: utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        report(false, for: utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        report(false, for: utterance)
    }
}
