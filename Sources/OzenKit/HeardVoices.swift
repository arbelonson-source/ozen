struct AudioSpan: Equatable {
    let start: Int
    let end: Int

    func holds(_ speech: AudioSpan) -> Bool {
        let shared = min(end, speech.end) - max(start, speech.start)
        return shared > 0 && shared * 2 >= speech.end - speech.start
    }
}

struct HeardVoices {
    private static let limit = 128
    private var heard: [(cluster: Int, speech: AudioSpan)] = []

    mutating func add(_ cluster: Int, speech: AudioSpan) {
        heard.append((cluster, speech))
        if heard.count > Self.limit { heard.removeFirst() }
    }

    func voice(during span: AudioSpan) -> Int? {
        let inside = heard.filter { span.holds($0.speech) }
        var samples: [Int: Int] = [:]
        for one in inside { samples[one.cluster, default: 0] += one.speech.end - one.speech.start }
        var best: Int?
        for one in inside.reversed() where best.map({ samples[one.cluster, default: 0] > samples[$0, default: 0] }) ?? true {
            best = one.cluster
        }
        return best
    }
}
