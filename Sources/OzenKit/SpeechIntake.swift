import Foundation

public final class SpeechIntake: @unchecked Sendable {
    public struct Status: Sendable, Equatable {
        public var count: Int
        public var firstSpeechStart: Int?
        public var lastSpeechEnd: Int?
        public var finished: Bool
        public var pauses: [Int] = []
    }

    private let lock = NSLock()
    private let progress: UndecodedSpeechFlag?
    private var samples: [Float] = []
    private var speechChunks: [Range<Int>] = []
    private var lastSpeechEnd: Int?
    private var lastLoudEnd: Int?
    private var pauses: [(end: Int, resume: Int)] = []
    private var held: (from: Int, to: Int)?
    private var finished = false
    private var detector: EnergyVoiceDetector
    private let pauseSamples: Int?
    private var evidence: VoiceEvidence?

    public init(progress: UndecodedSpeechFlag? = nil, detector: EnergyVoiceDetector = EnergyVoiceDetector(), pauseSamples: Int? = nil, voiceScorer: VoiceEvidence.Scorer? = nil, forgetVoice: @escaping () -> Void = {}) {
        self.progress = progress
        self.detector = detector
        self.pauseSamples = pauseSamples
        evidence = voiceScorer.map { VoiceEvidence(score: $0, forget: forgetVoice) }
    }

    public func append(_ chunk: [Float]) {
        lock.withLock {
            let start = samples.count
            samples.append(contentsOf: chunk)
            if detector.isSpeech(chunk) {
                // A held line ends at the voice model's chunk, up to a chunk
                // after the voice really stopped, so the pause is measured
                // from the last loud sound and `holdForQuietVoice` decides
                // whether the voice carried on through it.
                if let pauseSamples, let end = lastSpeechEnd, start - (lastLoudEnd ?? end) >= pauseSamples,
                   start - end >= pauseSamples - VoiceEvidence.chunkSamples {
                    pauses.append((end, start))
                }
                speechChunks.append(start..<samples.count)
                lastSpeechEnd = samples.count
                lastLoudEnd = samples.count
            }
            progress?.update(waiting: lastSpeechEnd != nil, adding: chunk.count)
            evidence?.append(chunk)
        }
    }

    public func hasVoice(upTo end: Int, countUnscoredSound: Bool = false) -> Bool? {
        lock.withLock { evidence?.hasVoice(inFirst: end, countUnscoredSound: countUnscoredSound) }
    }

    public func voicedChunks(upTo end: Int) -> Int? {
        lock.withLock { evidence?.voicedChunks(inFirst: end) }
    }

    /// Whether the voice model still hears the voice past `lineEnd`, where
    /// the loudness detector stopped. Soft words at the end of a sentence
    /// fall under that detector, and audio after a line's end is never
    /// transcribed. The line's end moves to where the voice stops, at most
    /// `most` samples past the loudness cut, so a quiet TV cannot hold it.
    /// Also true while the model has yet to read far enough to tell.
    public func holdForQuietVoice(lineEnd: Int, pad: Int, most: Int) -> Bool {
        lock.withLock {
            guard let pauseSamples, let evidence else { return false }
            let again = held.flatMap { $0.to == lineEnd ? $0.from : nil }
            let loudEnd = again ?? lineEnd
            let voice = evidence.voiceEnd(from: loudEnd, pause: pauseSamples)
            let end = min(voice, loudEnd + most, samples.count)
            guard end - lineEnd > (again == nil ? pad : 0) else {
                return !finished && voice < loudEnd + most && evidence.mayStillHear(after: voice, pause: pauseSamples)
            }
            let resume = pauses.last { $0.end <= end }?.resume
            pauses.removeAll { $0.end <= end }
            if let resume, voice <= resume { pauses.insert((end, resume), at: 0) }
            lastSpeechEnd = max(lastSpeechEnd ?? end, end)
            progress?.update(waiting: true)
            held = (loudEnd, end)
            return true
        }
    }

    public func markFinished() {
        lock.withLock { finished = true }
    }

    public func status() -> Status {
        lock.withLock {
            Status(count: samples.count, firstSpeechStart: speechChunks.first?.lowerBound, lastSpeechEnd: lastSpeechEnd, finished: finished, pauses: pauses.map(\.end))
        }
    }

    public func copySamples(upTo end: Int) -> [Float] {
        lock.withLock {
            Array(samples[0..<min(max(end, 0), samples.count)])
        }
    }

    public func drop(prefix count: Int) {
        lock.withLock {
            let dropped = min(max(count, 0), samples.count)
            samples.removeFirst(dropped)
            evidence?.drop(prefix: dropped)
            // A cut can leave private speech before the next whole chunk.
            speechChunks = speechChunks.compactMap { chunk in
                guard chunk.upperBound > dropped else { return nil }
                return max(0, chunk.lowerBound - dropped)..<(chunk.upperBound - dropped)
            }
            pauses = pauses.compactMap { $0.end > dropped ? ($0.end - dropped, $0.resume - dropped) : nil }
            held = nil
            if let end = lastSpeechEnd {
                lastSpeechEnd = end > dropped ? end - dropped : nil
            }
            progress?.update(waiting: lastSpeechEnd != nil)
            if let end = lastLoudEnd {
                lastLoudEnd = end > dropped ? end - dropped : nil
            }
        }
    }
}
