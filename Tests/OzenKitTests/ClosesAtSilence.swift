import Foundation
@testable import OzenKit

/// What a recognizer does with speech, as the real ones do: a guess while
/// someone talks, with the newest word still missing, and the finished line
/// only at 0.7 s of silence or at the end of the sound. A word is a chunk of
/// one loudness (`Words.sound`).
private struct Line {
    static let silence = 11_200
    private var words: [String] = []
    private var last: Float = 0
    private var quiet = 0
    private(set) var heard = 0
    private var spokenTo = 0

    /// With where its last word ended.
    enum News { case guess(String, end: Int), finished(String, end: Int) }

    mutating func hear(_ samples: [Float]) -> [News] {
        var news: [News] = []
        for sample in samples {
            heard += 1
            if sample != 0 { spokenTo = heard }
            if sample == 0 {
                last = 0
                quiet += 1
                if quiet == Self.silence { news += end() }
            } else if sample != last {
                last = sample
                quiet = 0
                words.append(Words.at(sample))
                if words.count > 1 { news.append(.guess(words.dropLast().joined(separator: " "), end: heard - 1)) }
            }
        }
        return news
    }

    mutating func end() -> [News] {
        defer { words = [] }
        return words.isEmpty ? [] : [.finished(words.joined(separator: " "), end: spokenTo)]
    }
}

enum Words {
    private static let all = ["", "see", "you", "tomorrow", "good", "evening", "hello", "savta"]
    static let cough = "noise"
    /// Anything louder is the room, which says nothing, or a cough.
    static func at(_ level: Float) -> String { all.dropFirst(Int((level * 64).rounded())).first ?? cough }
    static func sound(_ words: String) -> [[Float]] {
        words.split(separator: " ").map { [Float](repeating: Float(all.firstIndex(of: String($0))!) / 64, count: 1_600) }
    }
}

/// A recognizer on the phone or in the cloud that closes a line that way.
final class ClosesAtSilence: TranscriptionEngine, @unchecked Sendable {
    enum AfterTheEnd: Sendable { case finishes, staysOpen, saysNothing }

    let kind: TranscriptionEngineKind
    let afterTheEnd: AfterTheEnd
    let loading: PrepareGate?
    let loadingShows: EnginePreparationProgress.Stage
    /// Its model isn't on the phone.
    let isMissing: Bool
    /// Holds the first look at the sound it was given.
    let reading: PrepareGate?
    /// Holds what the end of the sound brings: the last pass takes a while.
    let lastPass: PrepareGate?
    /// How many samples its first streams read before they hang, one after
    /// the other, and whether it says where its lines end.
    let readsOnly: [Int]
    let reportsSpeechPositions: Bool
    private let lock = NSLock()
    private var heard: [Float] = []
    private var ends = 0
    private var streams = 0
    private var report: (@Sendable (EnginePreparationProgress) -> Void)?

    /// How far the loading is, as a download says again and again.
    func showsAgain() { lock.withLock { report }?(EnginePreparationProgress(stage: loadingShows)) }

    init(
        _ kind: TranscriptionEngineKind = .whisperKit, afterTheEnd: AfterTheEnd = .finishes,
        loading: PrepareGate? = nil, loadingShows: EnginePreparationProgress.Stage = .loadingModel,
        isMissing: Bool = false, reading: PrepareGate? = nil, lastPass: PrepareGate? = nil,
        readsOnly: [Int] = [], reportsSpeechPositions: Bool = false
    ) {
        self.kind = kind
        self.afterTheEnd = afterTheEnd
        self.loading = loading
        self.loadingShows = loadingShows
        self.isMissing = isMissing
        self.reading = reading
        self.lastPass = lastPass
        self.readsOnly = readsOnly
        self.reportsSpeechPositions = reportsSpeechPositions
    }

    var streamsStarted: Int { lock.withLock { streams } }
    var samplesSeen: [Float] { lock.withLock { heard } }
    /// How many streams were told that no more sound comes.
    var toldTheEnd: Int { lock.withLock { ends } }

    func setVocabulary(_ terms: [String]) async {}
    func pendingDownloadMegabytes() async -> Int? { isMissing ? 500 : nil }
    func prepare(languageCode: String, progress: @escaping @Sendable (EnginePreparationProgress) -> Void) async -> EngineAvailability {
        lock.withLock { report = progress }
        showsAgain()
        await loading?.wait()
        return .available
    }

    func stream(languageCode: String, audio: AsyncStream<[Float]>) -> AsyncThrowingStream<TranscriptToken, Error> {
        let most = lock.withLock {
            defer { streams += 1 }
            return streams < readsOnly.count ? readsOnly[streams] : Int.max
        }
        return AsyncThrowingStream { tokens in
            let task = Task {
                var line = Line(), id = UUID()
                func write(_ news: [Line.News]) {
                    for one in news {
                        switch one {
                        case .guess(let text, _): tokens.yield(TranscriptToken(utteranceID: id, text: text, isFinal: false, timestamp: 1_000))
                        case .finished(let text, let end):
                            tokens.yield(TranscriptToken(
                                utteranceID: id, text: text, isFinal: true, timestamp: 1_000,
                                speechEndSample: self.reportsSpeechPositions ? end : nil
                            ))
                            id = UUID()
                        }
                    }
                }
                await self.reading?.wait()
                var sound = audio.makeAsyncIterator()
                while line.heard < most, let chunk = await sound.next() {
                    self.lock.withLock { self.heard += chunk }
                    write(line.hear(chunk))
                }
                if line.heard >= most { try? await Task.sleep(for: .seconds(3_600)) }
                if Task.isCancelled { return tokens.finish() }
                self.lock.withLock { self.ends += 1 }
                await self.lastPass?.wait()
                if self.afterTheEnd == .saysNothing { return }
                write(line.end())
                if self.afterTheEnd == .finishes { tokens.finish() }
            }
            tokens.onTermination = { _ in task.cancel() }
        }
    }
}

/// The home computer's end of the captions' own connection, for the real
/// `HomeServerEngine`: it too writes a line down at a silence, or when it is
/// told `end`, and then closes. A connection that is just gone finishes
/// nothing.
final class ListeningComputer: HomeServerConnecting, @unchecked Sendable {
    /// What becomes of the connection once it is told `end`.
    enum AtTheEnd: CaseIterable, Sendable {
        case answers, breaks, goesAway
        /// It is slow, has said nothing by then, and breaks after its first
        /// answer.
        case answersOnce
        /// It has answered everything, and then the connection breaks.
        case answersAndBreaks
        /// It answers and doesn't close. When it is slow, it has said nothing
        /// by then, and the last answer waits for `lastPass`.
        case staysConnected, staysConnectedAndIsSlow
        var isSlow: Bool { self == .answersOnce || self == .staysConnectedAndIsSlow }
    }

    private let atTheEnd: AtTheEnd
    private let lock = NSLock()
    private var opened: [Socket] = []
    private var isGone = false
    private var hasBeenGone = false
    private var hasBeenReadOut = false

    /// Whether its answers say how far in the sound they reach, as those of
    /// every computer since 0.2.31 do.
    private let tellsHowFar: Bool
    private let lastPass: PrepareGate?

    init(atTheEnd: AtTheEnd = .answers, tellsHowFar: Bool = true, lastPass: PrepareGate? = nil) {
        self.atTheEnd = atTheEnd
        self.tellsHowFar = tellsHowFar
        self.lastPass = lastPass
    }

    /// The phone has read all it was answered after `end`, and waits for more.
    var isReadOut: Bool { lock.withLock { hasBeenReadOut } }

    func open(_ url: URL) async throws -> any HomeServerSocket {
        let socket = Socket(atTheEnd: lock.withLock { hasBeenGone } ? .answers : atTheEnd, tellsHowFar: tellsHowFar, lastPass: lastPass) { [weak self] in
            self?.isGoneNow()
        } readOut: { [weak self] in
            self?.lock.withLock { self?.hasBeenReadOut = true }
        }
        let isGone = lock.withLock {
            opened.append(socket)
            return self.isGone
        }
        if isGone { throw Socket.Closed() }
        return socket
    }

    private func isGoneNow() {
        lock.withLock {
            isGone = true
            hasBeenGone = true
        }
    }

    func comesBack() { lock.withLock { isGone = false } }

    /// The Wi-Fi drops: every connection is gone, and none can be made.
    func vanish() async {
        let all = lock.withLock {
            isGone = true
            return opened
        }
        for socket in all { await socket.close() }
    }

    actor Socket: HomeServerSocket {
        struct Closed: Error {}
        private var line = Line()
        private var number = 0
        private var late: [String] = []
        private var queue: [String] = []
        private var reader: CheckedContinuation<String, any Error>?
        private var isClosed = false
        private var closing: any Error = Closed()
        private let atTheEnd: AtTheEnd
        private let tellsHowFar: Bool
        private let lastPass: PrepareGate?
        private let gone: @Sendable () -> Void
        private let readOut: @Sendable () -> Void
        private var hasEnded = false

        init(
            atTheEnd: AtTheEnd, tellsHowFar: Bool, lastPass: PrepareGate?,
            gone: @escaping @Sendable () -> Void, readOut: @escaping @Sendable () -> Void
        ) {
            self.atTheEnd = atTheEnd
            self.tellsHowFar = tellsHowFar
            self.lastPass = lastPass
            self.gone = gone
            self.readOut = readOut
        }

        func send(text: String) async throws {
            if isClosed { throw Closed() }
            if text.contains(#""type":"hello""#) { say(#"{"type":"ready","model":"ivrit","version":1}"#) }
            if text == HomeServer.end {
                hasEnded = true
                switch atTheEnd {
                case .staysConnected: return write(line.end())
                case .staysConnectedAndIsSlow:
                    write(line.end())
                    late.dropLast().forEach(say)
                    await lastPass?.wait()
                    if let last = late.last { say(last) }
                    return
                case .answers:
                    write(line.end())
                    closing = SocketClosed(code: 1_000, reason: "")
                case .breaks: gone()
                case .answersAndBreaks:
                    write(line.end())
                    gone()
                case .answersOnce:
                    write(line.end())
                    if let first = late.first { say(first) }
                    gone()
                case .goesAway:
                    gone()
                    closing = SocketClosed(code: 1_001, reason: "going away")
                }
                await close()
            }
        }

        func send(data: Data) async throws {
            if isClosed { throw Closed() }
            write(line.hear(CallPCM.samples(data) ?? []))
        }

        private func reach(_ end: Int) -> String { tellsHowFar ? #","end_s":\#(Double(end) / 16_000)"# : "" }

        /// It finds no words in a cough, and says so.
        private func write(_ news: [Line.News]) {
            for one in news {
                switch one {
                case .guess(let text, let end):
                    guard !atTheEnd.isSlow else { continue }
                    say(#"{"type":"text","utterance":\#(number),"text":"\#(text)","final":false,"confidence":0.9\#(reach(end))}"#)
                case .finished(let text, let end):
                    let answer = #"{"type":"text","utterance":\#(number),"text":"\#(text == Words.cough ? "" : text)","final":true,"confidence":0.9\#(reach(end))}"#
                    if atTheEnd.isSlow { late.append(answer) } else { say(answer) }
                    number += 1
                }
            }
        }

        private func say(_ frame: String) {
            guard let reader else { return queue.append(frame) }
            self.reader = nil
            reader.resume(returning: frame)
        }

        func receive() async throws -> String {
            if !queue.isEmpty { return queue.removeFirst() }
            if isClosed { throw closing }
            if hasEnded { readOut() }
            return try await withCheckedThrowingContinuation { reader = $0 }
        }

        func ping() async throws { if isClosed { throw Closed() } }

        func close() async {
            isClosed = true
            reader?.resume(throwing: closing)
            reader = nil
        }
    }
}
