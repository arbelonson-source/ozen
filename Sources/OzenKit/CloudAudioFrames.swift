struct CloudAudioFrames {
    static let shortest = CloudSpeechEngine.sampleRate / 20
    static let longest = CloudSpeechEngine.sampleRate
    static let loudness: Float = 0.0005
    static let window = CloudSpeechEngine.sampleRate / 50
    static let leadIn = CloudSpeechEngine.sampleRate * 4 / 10
    static let hangover = CloudSpeechEngine.sampleRate * 2
    static let keepAlive = CloudSpeechEngine.sampleRate * 5

    private var held: [Float] = []
    private var leadInPieces: [[Float]] = []
    private var leadInSamples = 0
    private var open = false
    private var quietSamples = 0
    private var unsentSamples = 0

    mutating func add(_ samples: [Float]) -> [[Float]] {
        held += samples
        var frames: [[Float]] = []
        while held.count >= Self.shortest {
            let size = min(held.count, Self.longest)
            gate(Array(held.prefix(size)), into: &frames)
            held.removeFirst(size)
        }
        return frames
    }

    mutating func finish() -> [Float]? {
        guard !held.isEmpty else { return nil }
        let worthSending = open || Self.isLoud(held)
        let last = held + [Float](repeating: 0, count: max(0, Self.shortest - held.count))
        let before = open ? [] : leadInPieces.flatMap { $0 }
        held = []
        leadInPieces = []
        leadInSamples = 0
        guard worthSending else { return nil }
        return Array(before.suffix(Self.longest - last.count)) + last
    }

    private mutating func gate(_ piece: [Float], into frames: inout [[Float]]) {
        if Self.isLoud(piece) {
            frames += leadInPieces
            leadInPieces = []
            leadInSamples = 0
            frames.append(piece)
            open = true
            quietSamples = 0
            unsentSamples = 0
            return
        }
        if open {
            frames.append(piece)
            quietSamples += piece.count
            if quietSamples >= Self.hangover {
                open = false
                unsentSamples = 0
            }
            return
        }
        unsentSamples += piece.count
        leadInPieces.append(piece)
        leadInSamples += piece.count
        if unsentSamples >= Self.keepAlive {
            let oldest = leadInPieces.removeFirst()
            leadInSamples -= oldest.count
            frames.append(oldest)
            unsentSamples = 0
        }
        while leadInPieces.count > 1, leadInSamples - leadInPieces[0].count >= Self.leadIn {
            leadInSamples -= leadInPieces.removeFirst().count
        }
    }

    private static func isLoud(_ samples: [Float]) -> Bool {
        var from = 0
        while from < samples.count {
            let to = min(from + window, samples.count)
            var sum: Float = 0
            for index in from..<to { sum += samples[index] * samples[index] }
            if (sum / Float(to - from)).squareRoot() >= loudness { return true }
            from = to
        }
        return false
    }
}
