import Foundation

public struct VoiceEvidence {
    public static let chunkSamples = 4096
    public static let contextSamples = 64
    public static let voiceThreshold: Float = 0.5
    public static let silentRMS: Float = 0.0005
    public static let quietBlockSamples = 512
    public static let silentChunksBeforeForgetting = 3

    public typealias Scorer = ([Float]) -> Float?

    private let score: Scorer
    private var pending: [Float] = []
    private var context = [Float](repeating: 0, count: VoiceEvidence.contextSamples)
    private var chunks: [(end: Int, voiced: Bool?)] = []
    private var start = 0
    private var silentRun = 0
    private var received = 0

    private let forget: () -> Void

    public init(score: @escaping Scorer, forget: @escaping () -> Void = {}) {
        self.score = score
        self.forget = forget
    }

    public mutating func append(_ samples: [Float]) {
        received += samples.count
        pending.append(contentsOf: samples)
        while pending.count >= Self.chunkSamples {
            let chunk = Array(pending.prefix(Self.chunkSamples))
            pending.removeFirst(Self.chunkSamples)
            let silent = Self.isSilent(chunk)
            silentRun = silent ? silentRun + 1 : 0
            if silentRun == Self.silentChunksBeforeForgetting { forget() }
            let probability = silent ? 0 : score(context + chunk)
            context = Array(chunk.suffix(Self.contextSamples))
            chunks.append((end: received - pending.count, voiced: probability.map { $0 >= Self.voiceThreshold }))
        }
    }

    static func isSilent(_ chunk: [Float]) -> Bool {
        stride(from: 0, to: chunk.count, by: quietBlockSamples).allSatisfy { offset in
            EnergyVoiceDetector.rms(Array(chunk[offset..<min(offset + quietBlockSamples, chunk.count)])) < silentRMS
        }
    }

    private var tailKey = -1
    private var tailVoice: Bool?

    private mutating func unscoredTailVoice(inFirst count: Int) -> Bool? {
        let missing = min(pending.count, start + count - (received - pending.count))
        guard missing > 0 else { return false }
        let tail = Array(pending.prefix(missing))
        if Self.isSilent(tail) { return false }
        let key = received * 31 + missing
        if key != tailKey {
            tailKey = key
            let padded = tail + [Float](repeating: 0, count: Self.chunkSamples - missing)
            tailVoice = score(context + padded).map { $0 >= Self.voiceThreshold }
        }
        return tailVoice
    }

    public mutating func hasVoice(inFirst count: Int, countUnscoredSound: Bool = false) -> Bool? {
        let end = start + count
        let overlapping = chunks.filter { $0.end > start && $0.end - Self.chunkSamples < end }
        guard !overlapping.isEmpty else { return nil }
        if overlapping.contains(where: { $0.voiced == true }) { return true }
        if countUnscoredSound {
            let tail = unscoredTailVoice(inFirst: count)
            if tail != false { return tail }
        }
        return overlapping.contains { $0.voiced == nil } ? nil : false
    }

    public func voicedChunks(inFirst count: Int) -> Int? {
        let end = start + count
        let overlapping = chunks.filter { $0.end > start && $0.end - Self.chunkSamples < end }
        guard !overlapping.isEmpty, !overlapping.contains(where: { $0.voiced == nil }) else { return nil }
        return overlapping.filter { $0.voiced == true }.count
    }

    public mutating func drop(prefix count: Int) {
        start += count
        chunks.removeAll { $0.end <= start }
        let stale = min(pending.count, start - (received - pending.count))
        if stale > 0 {
            context = Array((context + pending.prefix(stale)).suffix(Self.contextSamples))
            pending.removeFirst(stale)
        }
    }
}
