import Foundation

public struct SilencePhraseGuard: Sendable {
    public static let quietSeconds: TimeInterval = 15
    static let minimumVoicedChunksPerPhrase = 2

    static let soundTags: Set<String> = Set(["מוזיקה", "שירה", "צחוק"].map(WhisperResultFilter.normalize))

    private let phrases: [[Substring]]
    private var lastPhraseAt: TimeInterval?
    private var shownPhraseLine: UUID?
    private var waitingForVoice: UUID?
    private var listedTags: Set<String> = []
    private let dropped: DroppedLines

    public init(phrases: Set<String> = WhisperResultFilter.defaultAmbiguousHallucinations, dropped: DroppedLines = .shared) {
        self.dropped = dropped
        self.phrases = phrases
            .map { WhisperResultFilter.normalize($0).split(separator: " ") }
            .filter { !$0.isEmpty }
            .sorted { $0.count > $1.count }
    }

    public mutating func setListedWords(_ words: [String]) {
        listedTags = Self.soundTags.intersection(words.map(WhisperResultFilter.normalize))
    }

    public mutating func admits(_ token: TranscriptToken, at time: TimeInterval, hasPreview: Bool = false) -> Bool {
        guard let reason = rejection(token, at: time) else { return true }
        if token.isFinal, !hasPreview { dropped.add([reason]) }
        return false
    }

    private mutating func rejection(_ token: TranscriptToken, at time: TimeInterval) -> DropReason? {
        var words = WhisperResultFilter.NormalizedWords(token.text)
        guard words.has(0) else { return nil }
        guard let matched = phrases(in: &words), Set(matched.map(Self.soundTags.contains)).count == 1, !namesSomeone(matched, in: token.text) else {
            lastPhraseAt = nil
            shownPhraseLine = nil
            waitingForVoice = nil
            return nil
        }
        let plausible = matched.count == 1 || Self.isVoicedRepeat(matched, voicedChunks: token.voicedChunks)
        if token.utteranceID == shownPhraseLine, plausible {
            lastPhraseAt = time
            return nil
        }
        let stillThisLine = token.utteranceID == waitingForVoice
        let cameBack = !stillThisLine && (lastPhraseAt.map { time - $0 < Self.quietSeconds } ?? false)
        lastPhraseAt = time
        if cameBack {
            waitingForVoice = nil
            return .cameBack
        }
        guard plausible else {
            waitingForVoice = token.utteranceID
            return .unsurePhrase
        }
        waitingForVoice = nil
        shownPhraseLine = token.utteranceID
        return nil
    }

    private func namesSomeone(_ matched: [String], in text: String) -> Bool {
        !listedTags.isEmpty && matched.allSatisfy(listedTags.contains)
            && !WhisperResultFilter.isBracketed(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func isVoicedRepeat(_ matched: [String], voicedChunks: Int?) -> Bool {
        guard let voicedChunks, let phrase = matched.first, !soundTags.contains(phrase) else { return false }
        guard Set(matched.map { $0.split(separator: " ").first.map(String.init) ?? $0 }).count == 1 else { return false }
        return voicedChunks >= minimumVoicedChunksPerPhrase * matched.count
    }

    private func phrases(in words: inout WhisperResultFilter.NormalizedWords) -> [String]? {
        var index = 0
        var matched: [String] = []
        while words.has(index) {
            guard let phrase = phrases.first(where: { Self.starts(&words, at: index, with: $0) }) else { return nil }
            index += phrase.count
            matched.append(phrase.joined(separator: " "))
        }
        return matched
    }

    private static func starts(_ words: inout WhisperResultFilter.NormalizedWords, at start: Int, with phrase: [Substring]) -> Bool {
        phrase.indices.allSatisfy { words.has(start + $0) && words[start + $0] == phrase[$0] }
    }
}
