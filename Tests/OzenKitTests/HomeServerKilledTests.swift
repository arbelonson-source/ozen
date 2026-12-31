import Foundation
import Testing
@testable import OzenKit

private struct Gone: Error {}

private actor Connection: HomeServerSocket {
    nonisolated let audioBytes = ArrivalCounter()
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

    var isBeingRead: Bool { !isClosed && !waiters.isEmpty }

    func send(text: String) async throws { if isClosed { throw Gone() } }
    func send(data: Data) async throws {
        if isClosed { throw Gone() }
        audioBytes.increment(by: data.count)
    }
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
    private var openDelay = Duration.zero

    var asked: Int { lock.withLock { opens } }
    var audioBytes: Int { lock.withLock { latest?.audioBytes.value ?? 0 } }

    /// How long each connection takes to open, like a computer on a slow Wi-Fi or a busy test machine.
    func opening(takes delay: Duration) { lock.withLock { openDelay = delay } }

    func open(_ url: URL) async throws -> any HomeServerSocket {
        let delay = lock.withLock { openDelay }
        if delay > .zero { try? await Task.sleep(for: delay) }
        return try lock.withLock {
            opens += 1
            guard up else { throw Gone() }
            let connection = Connection()
            latest = connection
            return connection
        }
    }

    func start() { lock.withLock { up = true } }

    /// Cuts the connection the engine is reading. One still being opened is waited for: with none read yet, the latest is a check's, already closed, and cutting it left the engine's connection alive and the captions at home.
    func dropConnection() async {
        await connectionBeingRead()?.close()
    }

    private func connectionBeingRead() async -> Connection? {
        let deadline = ContinuousClock.now + .seconds(60)
        while ContinuousClock.now < deadline {
            if let connection = lock.withLock({ latest }), await connection.isBeingRead { return connection }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return lock.withLock { latest }
    }

    func kill() async {
        let connection = lock.withLock {
            up = false
            return latest
        }
        await connection?.close()
    }

    func says(_ utterance: Int, _ words: String, final: Bool, endSeconds: Double? = nil) async {
        let connection = await connectionBeingRead()
        let timing = endSeconds.map { ",\"end_s\":\($0)" } ?? ""
        await connection?.deliver(#"{"type":"text","utterance":\#(utterance),"text":"\#(words)","final":\#(final),"confidence":0.9\#(timing)}"#)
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
            recovery: .disabled,
            audioWatchdog: .disabled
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
        audio.push([Float](repeating: 0.7, count: 1_600))
        #expect(await eventually { phone.samplesSeen.contains(0.7) })
    }

    private func phoneSays(_ words: String) {
        phone.emit(TranscriptToken(utteranceID: UUID(), text: words, isFinal: true, timestamp: Date().timeIntervalSince1970))
    }

    @Test("Delayed home captions use the voice in each sentence even when both speakers have finished", arguments: [true, false])
    func delayedHomeCaptions(readerFirst: Bool) async throws {
        let captions = await captionsAtHome()
        defer { captions.stop() }
        try #require(captions.activeEngineKind == .homeServer && captions.phase.isListening)
        let profile = SpeakerProfile(name: "Dana", embedding: [1, 0, 0], hidden: true)
        captions.enroll(profile: profile)
        captions.setSpeakerProfiles([profile])
        captions.setKeywordAlerts([KeywordAlert(phrase: "Avi")])
        var snapshots: [[String]] = []
        var alerts: [String] = []
        captions.onCaptionsChanged = { [weak captions] in
            snapshots.append(captions?.segments.map(\.text) ?? [])
        }
        captions.onKeywordHits = { _, segment in alerts.append(segment.text) }

        let first: Float = readerFirst ? 0.5 : -0.5
        let stretches: [(Int, Float)] = [(30, first), (10, 0), (35, -first), (5, 0)]
        for (chunks, level) in stretches {
            let chunk = [Float](repeating: level, count: 1_600)
            for _ in 0..<chunks { audio.push(chunk) }
        }
        try #require(await eventually {
            computer.audioBytes == 256_000 && captions.stats.audioChunksReceived == 80
        })

        let guest = "The train leaves tomorrow morning"
        let reader = "Avi has the tickets for tonight"
        await computer.says(0, readerFirst ? reader : guest, final: true, endSeconds: 3.3)
        try #require(await eventually { captions.stats.tokensReceived == 1 })
        #expect(captions.segments.map(\.text) == (readerFirst ? [] : [guest]))
        await computer.says(1, readerFirst ? guest : reader, final: true, endSeconds: 7.8)
        try #require(await eventually { captions.stats.tokensReceived == 2 })
        captions.commitStaleSegments(now: Date().timeIntervalSince1970 + HiddenVoice.longestWait + 0.1)
        #expect(captions.segments.map(\.text) == [guest])
        #expect(captions.segments.first?.isSettled == true)
        #expect(captions.committedLineCount == 1)
        #expect(snapshots.last == [guest])
        #expect(snapshots.allSatisfy { $0.isEmpty || $0 == [guest] })
        #expect(alerts.isEmpty)
        #expect(captions.keywordHits.isEmpty)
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

    @Test("a cut-off sentence split between two speakers is rewritten as a whole")
    func splitSentenceIsRewritten() async throws {
        let captions = await captionsAtHome()
        defer { captions.stop() }
        try #require(await eventually { captions.activeEngineKind == .homeServer && captions.phase == .listening })
        audio.push([Float](repeating: 0.5, count: 1_600))
        try #require(await eventually { captions.stats.audioSecondsReceived >= 0.09 })
        await computer.says(0, "are you coming tonight", final: false)
        try #require(await eventually { captions.segments.first?.text == "are you coming tonight" })
        audio.push([Float](repeating: 0.5, count: 24_000))
        try #require(await eventually { captions.segments.first?.speakerClusterID != nil })

        let fullPreview = "are you coming tonight yes I will be there at eight"
        await computer.says(0, fullPreview, final: false)
        try #require(await eventually { captions.segments.first?.text == fullPreview })
        let secondVoice = [Float](repeating: -0.5, count: 24_000)
        audio.push(secondVoice)
        audio.push(secondVoice)
        try #require(await eventually {
            captions.segments.map(\.text) == ["are you coming tonight", "yes I will be there at eight"]
        }, "The home server preview must split before its connection is closed")

        await killAndWaitForThePhone(captions)
        phoneSays("are you coming tonight yes I will be there at eight")
        await shows(captions, ["are you coming tonight yes I will be there at eight"])
    }

    @Test("a first preview that comes after a short pause inside the sentence does not start the replay there")
    func latePreviewAfterAShortPause() async {
        let captions = await captionsAtHome()
        await hears(captions, 3, 0.3)
        await hears(captions, 0.5, 0)
        await hears(captions, 0.5, 0.2)
        await computer.says(0, "alpha beta gamma", final: true)
        await shows(captions, ["alpha beta gamma"])
        await hears(captions, 1, 0)
        await hears(captions, 2, 0.1)

        await killAndWaitForThePhone(captions)
        #expect(phone.samplesSeen.contains { abs($0) == 0.3 }, "the start of the last finished sentence is not replayed")
        captions.stop()
    }

    @Test("a sentence first previewed long after it began keeps its words when the replay cannot show where it began")
    func lateFirstPreviewKeepsTheWords() async {
        let captions = await captionsAtHome()
        await hears(captions, 33, 0.2)
        await computer.says(0, "one two three", final: false)
        await shows(captions, ["one two three"])
        await hears(captions, 5, 0.2)

        await killAndWaitForThePhone(captions)
        phoneSays("two three four")
        await shows(captions, ["one two three" + CaptionStabilizer.cutOffMark, "four"])
        captions.stop()
    }

    @Test("a cut-off sentence the phone's model writes late is replaced, not shown twice")
    func lateReplayReplacesTheHalfLine() async {
        phone.reportsSpeechPositions = true
        let captions = await captionsAtHome()
        await hears(captions, 3, 0.3)
        await computer.says(0, "one two", final: true)
        await shows(captions, ["one two"])
        await hears(captions, 1, 0)
        await hears(captions, 0.5, 0.2)
        await computer.says(1, "three", final: false)
        await shows(captions, ["one two", "three"])
        await hears(captions, 1, 0.2)

        await killAndWaitForThePhone(captions)
        await hears(captions, 12, 0.2)
        phone.emit(TranscriptToken(
            utteranceID: UUID(), text: "three four", isFinal: true, timestamp: Date().timeIntervalSince1970,
            speechStartSample: 0, speechEndSample: phone.samplesSeen.count
        ))
        await shows(captions, ["one two", "three four"])
        captions.stop()
    }
}
