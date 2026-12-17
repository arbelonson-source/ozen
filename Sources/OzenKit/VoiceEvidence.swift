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
    private var chunks: [(end: Int, voiced: Bool?, levels: [Float])] = []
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
            let levels = Self.blockLevels(chunk)
            let silent = levels.allSatisfy { $0 < Self.silentRMS }
            silentRun = silent ? silentRun + 1 : 0
            if silentRun == Self.silentChunksBeforeForgetting { forget() }
            let probability = silent ? 0 : score(context + chunk)
            if silentRun >= Self.silentChunksBeforeForgetting {
                context = [Float](repeating: 0, count: Self.contextSamples)
            } else {
                context = Array(chunk.suffix(Self.contextSamples))
            }
            chunks.append((end: received - pending.count, voiced: probability.map { $0 >= Self.voiceThreshold }, levels: levels))
        }
    }

    static func isSilent(_ chunk: [Float]) -> Bool {
        blockLevels(chunk).allSatisfy { $0 < silentRMS }
    }

    private static func blockLevels(_ chunk: [Float]) -> [Float] {
        stride(from: 0, to: chunk.count, by: quietBlockSamples).map { offset in
            EnergyVoiceDetector.rms(Array(chunk[offset..<min(offset + quietBlockSamples, chunk.count)]))
        }
    }

    /// Where the voice that runs on from `from` stops, as the end of the last
    /// voiced chunk before a silence of `pause` samples or more. A chunk is
    /// longer than a quarter of a pause, so two voiced chunks can sit close
    /// around a real one: across unvoiced chunks the silence is measured to
    /// the block, from the last one above their own quietest level to the
    /// first one after. Each of those two may be almost all silence, so a
    /// silence two blocks short of `pause` already counts. A voiced chunk
    /// with no block above that level, soft speech under a louder hiss, is
    /// taken as voice from edge to edge. A failed score is unknown, never
    /// silence: one within a pause of the voice leaves the end at `from`.
    public func voiceEnd(from: Int, pause: Int) -> Int {
        var end = from
        var heardIn: (end: Int, levels: [Float])?
        var quietest: Float?
        for chunk in chunks {
            let chunkEnd = chunk.end - start
            guard chunk.voiced == true else {
                if chunk.voiced == nil, chunkEnd > from, chunkEnd - Self.chunkSamples - end < pause { return from }
                if let level = chunk.levels.min() { quietest = min(quietest ?? level, level) }
                continue
            }
            if chunkEnd > from, let quietest {
                let floor = max(Self.silentRMS, 2 * quietest)
                let heard = heardIn.map { voice in
                    voice.levels.lastIndex { $0 > floor }
                        .map { voice.end - Self.chunkSamples + ($0 + 1) * Self.quietBlockSamples } ?? voice.end
                } ?? from
                let next = chunkEnd - Self.chunkSamples + (chunk.levels.firstIndex { $0 > floor } ?? 0) * Self.quietBlockSamples
                if next - max(heard, from) >= pause - 2 * Self.quietBlockSamples { break }
            }
            heardIn = (chunkEnd, chunk.levels)
            quietest = nil
            end = max(end, chunkEnd)
        }
        return end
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

    /// Whether audio not scored yet could still carry on a voice heard up
    /// to `voiceEnd`: the model has not read `pause` samples past it.
    public func mayStillHear(after voiceEnd: Int, pause: Int) -> Bool {
        received - pending.count - start < voiceEnd + pause && !Self.isSilent(pending)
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
