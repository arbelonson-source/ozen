import Foundation
import Testing
@testable import OzenKit

private struct Gone: Error {}

private actor Connection: HomeServerSocket {
    private var queue = [#"{"type":"ready","model":"ivrit","version":1}"#]
    private var waiters: [CheckedContinuation<String, Error>] = []
    private var isClosed = false

    func deliver(_ frame: String) {
        if waiters.isEmpty { queue.append(frame) } else { waiters.removeFirst().resume(returning: frame) }
    }

    func receive() async throws -> String {
        if !queue.isEmpty { return queue.removeFirst() }
        if isClosed { throw Gone() }
        return try await withCheckedThrowingContinuation { waiters.append($0) }
    }

    func send(text: String) async throws { if isClosed { throw Gone() } }
    func send(data: Data) async throws { if isClosed { throw Gone() } }
    func ping() async throws { if isClosed { throw Gone() } }

    func close() async {
        isClosed = true
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume(throwing: Gone()) }
    }
}

/// The real engine against a home computer that can be killed and started again.
final class KillableComputer: HomeServerConnecting, @unchecked Sendable {
    private let lock = NSLock()
    private var up = true
    private var latest: Connection?
    private var opens = 0

    var asked: Int { lock.withLock { opens } }

    func open(_ url: URL) async throws -> any HomeServerSocket {
        try lock.withLock {
            opens += 1
            guard up else { throw Gone() }
            let connection = Connection()
            latest = connection
            return connection
        }
    }

    func start() { lock.withLock { up = true } }

    func dropConnection() async {
        let connection = lock.withLock { latest }
        await connection?.close()
    }

    func kill() async {
        lock.withLock { up = false }
        await dropConnection()
    }

    func says(_ utterance: Int, _ words: String, final: Bool) async {
        let connection = lock.withLock { latest }
        await connection?.deliver(#"{"type":"text","utterance":\#(utterance),"text":"\#(words)","final":\#(final),"confidence":0.9}"#)
    }
}

@MainActor
@Suite("A home computer killed mid-sentence and started again")
struct HomeServerKilledTests {
    private let computer = KillableComputer()
    private let phone = FakeEngine(kind: .whisperKit)
    private let audio = FakeAudioCapturer()

    private func captionsAtHome() async -> CaptionPipeline {
        let (computer, phone) = (computer, phone)
        let captions = CaptionPipeline(
            audio: audio,
            engineFactory: { settings -> any TranscriptionEngine in
                if settings.engine != .homeServer { return phone }
                return HomeServerEngine(address: settings.homeServerAddress, token: { "code" }, connector: computer)
            },
            embedder: FakeEmbedder(),
            recovery: .disabled
        )
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerSwitchBackQuietSeconds = 0
        var settings = AppSettings.default
        settings.engine = .homeServer
        settings.homeServerAddress = "10.0.0.5"
        await captions.start(settings: settings)
        return captions
    }

    private func hears(_ captions: CaptionPipeline, _ seconds: Double, _ level: Float) async {
        let before = captions.stats.audioSecondsReceived
        for _ in 0..<Int(seconds * 10) {
            audio.push((0..<1_600).map { $0 % 2 == 0 ? level : -level })
        }
        #expect(await eventually { captions.stats.audioSecondsReceived >= before + seconds - 0.01 })
    }

    private func shows(_ captions: CaptionPipeline, _ lines: [String]) async {
        #expect(await eventually { captions.segments.map(\.text) == lines }, "\(captions.segments.map(\.text))")
    }

    private func killAndWaitForThePhone(_ captions: CaptionPipeline) async {
        await computer.kill()
        #expect(await eventually { captions.activeEngineKind == .whisperKit && captions.phase == .listening })
        audio.push([Float](repeating: 0.5, count: 1_600))
        #expect(await eventually { phone.samplesSeen.contains(0.5) })
    }

    private func phoneSays(_ words: String) {
        phone.emit(TranscriptToken(utteranceID: UUID(), text: words, isFinal: true, timestamp: Date().timeIntervalSince1970))
    }

    @Test("every sentence shows once: the unfinished one is rewritten and the one before the last is not heard again")
    func everySentenceOnce() async {
        let captions = await captionsAtHome()
        await hears(captions, 3, 0.3)
        await computer.says(0, "one two", final: true)
        await shows(captions, ["one two"])
        await hears(captions, 1, 0)
        await hears(captions, 0.5, 0.2)
        await computer.says(1, "three", final: false)
        await shows(captions, ["one two", "three"])
        await hears(captions, 2, 0.2)
        await computer.says(1, "three four", final: true)
        await shows(captions, ["one two", "three four"])
        await hears(captions, 1, 0)
        await hears(captions, 1, 0.1)
        await computer.says(2, "five six", final: false)
        await shows(captions, ["one two", "three four", "five six"])

        await killAndWaitForThePhone(captions)
        #expect(!phone.samplesSeen.contains { abs($0) == 0.3 }, "the sentence before the last finished one is heard again")
        phoneSays("three four")
        phoneSays("five six seven")
        await shows(captions, ["one two", "three four", "five six seven"])

        computer.start()
        #expect(await eventually { captions.activeEngineKind == .homeServer && captions.phase == .listening })
        await computer.says(0, "eight", final: true)
        await shows(captions, ["one two", "three four", "five six seven", "eight"])
        captions.stop()
    }

    @Test("an unfinished sentence longer than the replay keeps its words, and the replay's overlap is trimmed")
    func longSentenceKeepsItsWords() async {
        let captions = await captionsAtHome()
        await hears(captions, 3, 0.2)
        await computer.says(0, "one two three", final: false)
        await shows(captions, ["one two three"])
        await hears(captions, 30, 0.2)

        await killAndWaitForThePhone(captions)
        phoneSays("two three four")
        await shows(captions, ["one two three" + CaptionStabilizer.cutOffMark, "four"])
        captions.stop()
    }
}
