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

    enum News { case guess(String), finished(String) }

    mutating func hear(_ samples: [Float]) -> [News] {
        var news: [News] = []
        for sample in samples {
            if sample == 0 {
                last = 0
                quiet += 1
                if quiet == Self.silence { news += end() }
            } else if sample != last {
                last = sample
                quiet = 0
                words.append(Words.at(sample))
                if words.count > 1 { news.append(.guess(words.dropLast().joined(separator: " "))) }
            }
        }
        return news
    }

    mutating func end() -> [News] {
        defer { words = [] }
        return words.isEmpty ? [] : [.finished(words.joined(separator: " "))]
    }
}

enum Words {
    private static let all = ["", "see", "you", "tomorrow", "good", "evening", "hello", "savta"]
    /// Anything louder is the room, which says nothing.
    static func at(_ level: Float) -> String { all.dropFirst(Int((level * 64).rounded())).first ?? "noise" }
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
    private let lock = NSLock()
    private var heard: [Float] = []
    private var ends = 0
    private var report: (@Sendable (EnginePreparationProgress) -> Void)?

    /// How far the loading is, as a download says again and again.
    func showsAgain() { lock.withLock { report }?(EnginePreparationProgress(stage: loadingShows)) }

    init(
        _ kind: TranscriptionEngineKind = .whisperKit, afterTheEnd: AfterTheEnd = .finishes,
        loading: PrepareGate? = nil, loadingShows: EnginePreparationProgress.Stage = .loadingModel,
        isMissing: Bool = false, reading: PrepareGate? = nil, lastPass: PrepareGate? = nil
    ) {
        self.kind = kind
        self.afterTheEnd = afterTheEnd
        self.loading = loading
        self.loadingShows = loadingShows
        self.isMissing = isMissing
        self.reading = reading
        self.lastPass = lastPass
    }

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
        AsyncThrowingStream { tokens in
            let task = Task {
                var line = Line(), id = UUID()
                func write(_ news: [Line.News]) {
                    for one in news {
                        switch one {
                        case .guess(let text): tokens.yield(TranscriptToken(utteranceID: id, text: text, isFinal: false, timestamp: 1_000))
                        case .finished(let text):
                            tokens.yield(TranscriptToken(utteranceID: id, text: text, isFinal: true, timestamp: 1_000))
                            id = UUID()
                        }
                    }
                }
                await self.reading?.wait()
                for await chunk in audio {
                    self.lock.withLock { self.heard += chunk }
                    write(line.hear(chunk))
                }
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
    enum AtTheEnd: CaseIterable, Sendable { case answers, breaks, goesAway }

    private let atTheEnd: AtTheEnd
    private let lock = NSLock()
    private var opened: [Socket] = []
    private var isGone = false
    private var hasBeenGone = false

    init(atTheEnd: AtTheEnd = .answers) { self.atTheEnd = atTheEnd }

    func open(_ url: URL) async throws -> any HomeServerSocket {
        let socket = Socket(atTheEnd: lock.withLock { hasBeenGone } ? .answers : atTheEnd) { [weak self] in self?.isGoneNow() }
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
        private var queue: [String] = []
        private var reader: CheckedContinuation<String, any Error>?
        private var isClosed = false
        private var closing: any Error = Closed()
        private let atTheEnd: AtTheEnd
        private let gone: @Sendable () -> Void

        init(atTheEnd: AtTheEnd, gone: @escaping @Sendable () -> Void) {
            self.atTheEnd = atTheEnd
            self.gone = gone
        }

        func send(text: String) async throws {
            if isClosed { throw Closed() }
            if text.contains(#""type":"hello""#) { say(#"{"type":"ready","model":"ivrit","version":1}"#) }
            if text == HomeServer.end {
                switch atTheEnd {
                case .answers:
                    write(line.end())
                    closing = SocketClosed(code: 1_000, reason: "")
                case .breaks: gone()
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

        private func write(_ news: [Line.News]) {
            for one in news {
                switch one {
                case .guess(let text): say(#"{"type":"text","utterance":\#(number),"text":"\#(text)","final":false,"confidence":0.9}"#)
                case .finished(let text):
                    say(#"{"type":"text","utterance":\#(number),"text":"\#(text)","final":true,"confidence":0.9}"#)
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
