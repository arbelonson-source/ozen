import Foundation

struct HiddenVoiceGate: Sendable {
    private var profiles: [SpeakerProfile] = []
    private var compatible: [Int: [SpeakerProfile]] = [:]
    private var evidence: [UUID: [HiddenVoice.Window]] = [:]
    private var embeddingLength: Int?
    private var minimumSimilarity = HiddenVoice.hiddenFrom

    var isEnabled: Bool { !compatible.isEmpty }

    mutating func configure(
        _ saved: [SpeakerProfile],
        embeddingLength: Int? = nil,
        minimumSimilarity: Float = HiddenVoice.hiddenFrom
    ) {
        guard !profiles.isEmpty || saved.contains(where: \.hidden) else { return }
        let threshold = max(HiddenVoice.hiddenFrom, minimumSimilarity)
        guard saved != profiles || self.embeddingLength != embeddingLength || self.minimumSimilarity != threshold else { return }
        reset()
        compatible.removeAll()
        self.embeddingLength = embeddingLength
        self.minimumSimilarity = threshold
        let hiddenNames = Set(SavedSpeaker.grouping(saved).filter(\.isHidden).map(\.name))
        profiles = hiddenNames.isEmpty ? [] : saved
        for var profile in profiles where Self.valid(profile.embedding) {
            if let embeddingLength, profile.embedding.count != embeddingLength { continue }
            profile.hidden = hiddenNames.contains(profile.name)
            compatible[profile.embedding.count, default: []].append(profile)
        }
        compatible = compatible.filter { $0.value.contains(where: \.hidden) }
    }

    private func classify(_ embedding: [Float], unnamedScore: Float? = nil) -> HiddenVoice.Window? {
        guard let saved = compatible[embedding.count], Self.valid(embedding) else { return nil }
        var hidden: Float?
        var other = unnamedScore.flatMap { $0.isFinite ? $0 : nil }
        for profile in saved {
            let score = cosineSimilarity(embedding, profile.embedding)
            guard score.isFinite else { continue }
            if profile.hidden {
                hidden = max(hidden ?? score, score)
            } else {
                other = max(other ?? score, score)
            }
        }
        guard let hidden else { return nil }
        let window = HiddenVoice.window(hidden: hidden, other: other)
        return window == .hidden && hidden < minimumSimilarity ? .unsure : window
    }

    func isGuest(_ embedding: [Float]) -> Bool {
        classify(embedding) == .someoneElse
    }

    mutating func observe(_ embedding: [Float], for id: UUID, unnamedScore: Float? = nil) {
        guard isEnabled, evidence[id]?.first != .someoneElse,
              let window = classify(embedding, unnamedScore: unnamedScore) else { return }
        if window == .someoneElse {
            evidence[id] = [window]
        } else {
            evidence[id, default: []].append(window)
        }
    }

    func hasReaderEvidence(_ id: UUID) -> Bool {
        evidence[id]?.contains(.hidden) == true
    }

    func decision(for id: UUID, ended: Bool, waited: TimeInterval) -> HiddenVoice.Line {
        guard isEnabled else { return .show }
        let line = HiddenVoice.line(evidence[id] ?? [], ended: ended, waited: waited)
        if line == .show, !ended { return waited >= HiddenVoice.longestWait ? .show : .wait }
        return line
    }

    mutating func forget(_ id: UUID) {
        evidence.removeValue(forKey: id)
    }

    mutating func reset() {
        evidence.removeAll()
    }

    private static func valid(_ vector: [Float]) -> Bool {
        let squaredLength = vector.reduce(Float.zero) { $0 + $1 * $1 }
        return squaredLength > 0 && squaredLength.isFinite
    }
}
