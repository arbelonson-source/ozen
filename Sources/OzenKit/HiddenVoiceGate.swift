import Foundation

struct HiddenVoiceGate: Sendable {
    private var hiddenUntil: [UUID: Int] = [:]
    private var lastHiddenSample = 0

    func checks(_ start: Int) -> Bool { isEnabled && start < lastHiddenSample }

    private var profiles: [SpeakerProfile] = []
    private var compatible: [Int: [SpeakerProfile]] = [:]
    private var evidence: [UUID: Evidence] = [:]
    private var embeddingLength: Int?
    private var minimumSimilarity = HiddenVoice.hiddenFrom

    var isEnabled: Bool { !compatible.isEmpty }

    var hiddenProfileIDs: Set<UUID> {
        Set(compatible.values.joined().filter(\.hidden).map(\.id))
    }

    mutating func configure(
        _ saved: [SpeakerProfile],
        embeddingLength: Int? = nil,
        minimumSimilarity: Float = HiddenVoice.hiddenFrom,
        hiddenUntil: [UUID: Int] = [:]
    ) {
        guard !profiles.isEmpty || !hiddenUntil.isEmpty || saved.contains(where: \.hidden) else { return }
        let threshold = max(HiddenVoice.hiddenFrom, minimumSimilarity)
        guard saved != profiles || self.hiddenUntil != hiddenUntil || self.embeddingLength != embeddingLength || self.minimumSimilarity != threshold else { return }
        reset()
        compatible.removeAll()
        self.embeddingLength = embeddingLength
        self.minimumSimilarity = threshold
        let hiddenNames = Set(SavedSpeaker.grouping(saved).filter(\.isHidden).map(\.name))
        self.hiddenUntil = hiddenUntil
        lastHiddenSample = hiddenNames.isEmpty ? (hiddenUntil.values.max() ?? 0) : .max
        profiles = hiddenNames.isEmpty && hiddenUntil.isEmpty ? [] : saved
        for var profile in profiles where Self.valid(profile.embedding) {
            if let embeddingLength, profile.embedding.count != embeddingLength { continue }
            profile.hidden = hiddenNames.contains(profile.name) || hiddenUntil[profile.id] != nil
            compatible[profile.embedding.count, default: []].append(profile)
        }
        compatible = compatible.filter { $0.value.contains(where: \.hidden) }
    }

    private static let camDimensions = 512
    // Only a small dip below the guest cutoff is eligible. Other
    // weak syllables can fall between the guest and reader thresholds.
    private static let margin: Float = 0.05
    private static let weakest = HiddenVoice.someoneElseBelow - margin
    static let competingFrom = weakest - HiddenVoice.lead

    private struct Observation: Sendable {
        let window: HiddenVoice.Window
        let embedding: [Float]
        let hidden: Float
        let other: Float? // Strongest visible or unnamed competitor.

        func favorsReader(_ score: Float) -> Bool {
            guard score >= weakest else { return false }
            guard let other else { return true }
            return other < HiddenVoice.someoneElseBelow && score - other >= HiddenVoice.lead
        }
    }

    private struct Evidence: Sendable {
        var windows: [HiddenVoice.Window] = []
        var samples: [Observation]? = []

        mutating func append(_ sample: Observation) {
            // A long or mixed-model line cannot be judged by just its first windows.
            if sample.embedding.count != camDimensions || samples?.count == 8 || !sample.favorsReader(sample.hidden) {
                samples = nil
            }
            samples?.append(sample)
            if windows.first == .someoneElse { return }
            if sample.window == .someoneElse {
                windows = [.someoneElse]
            } else {
                windows.append(sample.window)
            }
        }
    }

    private func classify(_ embedding: [Float], unnamedScore: Float? = nil, at start: Int = 0) -> Observation? {
        guard let saved = compatible[embedding.count], Self.valid(embedding) else { return nil }
        var hidden: Float?
        var other = unnamedScore.flatMap { $0.isFinite ? $0 : nil }
        for profile in saved {
            let score = cosineSimilarity(embedding, profile.embedding)
            guard score.isFinite else { continue }
            if profile.hidden && start < (hiddenUntil[profile.id] ?? .max) {
                hidden = max(hidden ?? score, score)
            } else {
                other = max(other ?? score, score)
            }
        }
        guard let hidden else { return nil }
        var window = HiddenVoice.window(hidden: hidden, other: other)
        if window == .hidden && hidden < minimumSimilarity { window = .unsure }
        return Observation(window: window, embedding: embedding, hidden: hidden, other: other)
    }

    /// False once nobody is hidden from this position on.
    func canJudge(_ embedding: [Float], at start: Int) -> Bool {
        classify(embedding, at: start) != nil
    }

    func isReader(_ embedding: [Float], unnamedScore: Float?, at start: Int) -> Bool {
        classify(embedding, unnamedScore: unnamedScore, at: start)?.window == .hidden
    }

    func isGuest(_ embedding: [Float]) -> Bool {
        classify(embedding)?.window == .someoneElse
    }

    mutating func observe(_ embedding: [Float], for id: UUID, unnamedScore: Float? = nil, at start: Int = 0) {
        guard isEnabled, let sample = classify(embedding, unnamedScore: unnamedScore, at: start) else { return }
        evidence[id, default: Evidence()].append(sample)
    }

    func hasReaderEvidence(_ id: UUID) -> Bool {
        evidence[id]?.windows.contains(.hidden) == true
    }

    /// One weak syllable within a turn is not a guest.
    func heardGuest(_ id: UUID) -> Bool {
        guard let turn = evidence[id] else { return false }
        return turn.samples == nil && turn.windows.contains(.someoneElse)
    }

    func mayMatchReader(_ id: UUID) -> Bool {
        evidence[id]?.samples?.contains { $0.window == .hidden } == true
    }

    func decision(for id: UUID, ended: Bool, waited: TimeInterval) -> HiddenVoice.Line {
        guard isEnabled else { return .show }
        let line = HiddenVoice.line(evidence[id]?.windows ?? [], ended: ended, waited: waited)
        if line != .hide, let samples = evidence[id]?.samples {
            if ended, samples.count >= 3, let saved = compatible[Self.camDimensions],
               saved.contains(where: { $0.hidden && matches($0.embedding, samples: samples) }) {
                return .hide
            }
            // A marginal syllable may still be followed by a second clear
            // match or a guest. Keep the partial private until we know.
            if !ended, waited >= HiddenVoice.longestWait, mayMatchReader(id) {
                return .unsure
            }
        }
        if line == .show, !ended { return waited >= HiddenVoice.longestWait ? .show : .wait }
        return line
    }

    /// A short CAM++ line may have a weak syllable. Compare every window
    /// with the same print, then check the weak ones against the strong ones.
    private func matches(_ print: [Float], samples: [Observation]) -> Bool {
        let scores = samples.map { cosineSimilarity($0.embedding, print) }
        let floor = HiddenVoice.someoneElseBelow
        var strongCount = 0
        var hasDip = false
        for i in scores.indices {
            let score = scores[i]
            guard score.isFinite, samples[i].favorsReader(score) else { return false }
            if score >= minimumSimilarity { strongCount += 1 }
            if score < floor {
                guard !hasDip, i > 0, i + 1 < scores.count,
                      scores[i - 1] >= minimumSimilarity, scores[i + 1] >= minimumSimilarity else { return false }
                hasDip = true
            }
        }
        guard strongCount >= 2, strongCount * 2 >= samples.count else { return false }

        var all = [Float](repeating: 0, count: print.count)
        var strong = all
        for i in samples.indices {
            let vector = samples[i].embedding
            let length = vector.reduce(Float.zero) { $0 + $1 * $1 }.squareRoot()
            for j in vector.indices {
                let unit = vector[j] / length
                all[j] += unit
                if scores[i] >= minimumSimilarity { strong[j] += unit }
            }
        }
        guard cosineSimilarity(all, print) >= minimumSimilarity + HiddenVoice.lead else { return false }
        for i in scores.indices where scores[i] < minimumSimilarity {
            let likeness = cosineSimilarity(samples[i].embedding, strong)
            guard likeness >= floor + Self.margin, likeness > scores[i] else { return false }
        }
        return true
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
