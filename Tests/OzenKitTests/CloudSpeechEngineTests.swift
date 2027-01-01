import Foundation
import Testing
@testable import OzenKit

final class FakeCloudHTTP: CloudHTTP, @unchecked Sendable {
    enum Answer {
        case text(String)
        case status(Int, String)
        case delayed(@Sendable () async -> CloudHTTPResponse)
        case offline
        case timeout
    }

    private let lock = NSLock()
    private var answers: [Answer]
    private var keyChecks: [Answer]
    private var sent: [CloudHTTPRequest] = []
    private var transcriptionTimes: [ContinuousClock.Instant] = []
    private var silent = false

    /// While true every request, key checks included, runs out of time
    /// without an answer, as on a network that accepts and passes nothing.
    var blackHole: Bool {
        get { lock.withLock { silent } }
        set { lock.withLock { silent = newValue } }
    }

    init(answers: [Answer] = [], keyChecks: [Answer] = []) {
        self.answers = answers
        self.keyChecks = keyChecks
    }

    var requests: [CloudHTTPRequest] { lock.withLock { sent } }
    var transcriptionRequests: [CloudHTTPRequest] { requests.filter { $0.method == "POST" } }
    var transcriptionSentAt: [ContinuousClock.Instant] { lock.withLock { transcriptionTimes } }

    func send(_ request: CloudHTTPRequest) async throws -> CloudHTTPResponse {
        let answer: Answer = lock.withLock {
            sent.append(request)
            if silent {
                if request.method == "POST" { transcriptionTimes.append(.now) }
                return .timeout
            }
            if request.method == "POST" { transcriptionTimes.append(.now) }
            if request.method == "GET" {
                return keyChecks.isEmpty ? .status(200, #"{"data":{"limit_remaining":null}}"#) : keyChecks.removeFirst()
            }
            return answers.count > 1 ? answers.removeFirst() : (answers.first ?? .text(""))
        }
        switch answer {
        case .text(let text):
            let reply: [String: Any] = ["choices": [["message": ["role": "assistant", "content": text]]]]
            return CloudHTTPResponse(status: 200, body: try JSONSerialization.data(withJSONObject: reply))
        case .status(let status, let body):
            return CloudHTTPResponse(status: status, body: Data(body.utf8))
        case .delayed(let respond):
            return await respond()
        case .offline:
            throw URLError(.notConnectedToInternet)
        case .timeout:
            throw URLError(.timedOut)
        }
    }
}

@Suite("CloudSpeechEngine")
struct CloudSpeechEngineTests {
    @Test func speechWithoutListing() async throws {
        for provider in [CloudProvider.openAI, .groq] {
            let http = FakeCloudHTTP(answers: [.status(200, #"{"text":"Good morning"}"#)],
                                     keyChecks: [.status(403, "{}"), .status(401, "{}")])
            let engine = CloudSpeechEngine(provider: provider, http: http, apiKey: { "example-code-123" })
            let availability = await engine.checkAvailability(languageCode: "he")
            #expect(availability == .available)
            let tokens = try await transcribe(engine, speech(seconds: 1.5) + silence(seconds: 1))
            #expect(tokens.filter(\.isFinal).map(\.text) == ["Good morning"])
            let next = await engine.checkAvailability(languageCode: "he")
            #expect(next == .unavailable(CloudSpeechError.keyRejected.unavailability))
        }
    }

    private let chunk = 1_024

    private func speech(seconds: Double) -> [[Float]] {
        (0..<Int(seconds * 16_000) / chunk).map { _ in (0..<chunk).map { 0.05 * sin(Float($0) * 0.3) } }
    }

    private func silence(seconds: Double) -> [[Float]] {
        (0..<Int(seconds * 16_000) / chunk).map { _ in [Float](repeating: 0, count: chunk) }
    }

    private func engine(_ http: FakeCloudHTTP, key: String? = "sk-test", pause: Double = 0.001) -> CloudSpeechEngine {
        CloudSpeechEngine(http: http, failedSegmentPauseSeconds: pause, apiKey: { key })
    }

    private func transcribe(_ engine: CloudSpeechEngine, _ chunks: [[Float]]) async throws -> [TranscriptToken] {
        let (audio, input) = AsyncStream<[Float]>.makeStream()
        let tokens = engine.stream(languageCode: "he", audio: audio)
        for chunk in chunks { input.yield(chunk) }
        input.finish()
        var received: [TranscriptToken] = []
        for try await token in tokens { received.append(token) }
        return received
    }

    @Test("a sentence and a pause become one finished line")
    func oneSentence() async throws {
        let http = FakeCloudHTTP(answers: [.text("A: שלום לכולם")])
        let tokens = try await transcribe(engine(http), speech(seconds: 1) + silence(seconds: 1))
        let finals = tokens.filter { $0.isFinal }
        #expect(finals.map(\.text) == ["שלום לכולם"])
        let request = try #require(http.transcriptionRequests.last)
        #expect(request.headers["Authorization"] == "Bearer sk-test")
    }

    @Test("a pause finishes the line while the conversation is still going", .timeLimit(.minutes(1)))
    func pauseFinishesTheLineMidStream() async throws {
        let http = FakeCloudHTTP(answers: [.text("שלום לכולם")])
        let (audio, input) = AsyncStream<[Float]>.makeStream()
        let tokens = engine(http).stream(languageCode: "he", audio: audio)
        for chunk in speech(seconds: 1) + silence(seconds: 1) { input.yield(chunk) }
        // The audio ends only if no line came first. The test asks whether
        // it had ended, not how long the line took: a busy machine stretched
        // that past a 5 s bound with nothing wrong.
        let closer = Task {
            try await Task.sleep(for: .seconds(30))
            input.finish()
        }
        var finished: String?
        for try await token in tokens where token.isFinal {
            finished = token.text
            break
        }
        closer.cancel()
        let audioEndedFirst = (try? await closer.value) != nil
        input.finish()
        #expect(finished == "שלום לכולם")
        #expect(!audioEndedFirst, "the line was finished by the end of the audio, not by the pause")
    }

    @Test("the audio sent is the sentence, not the silence around it")
    func audioSent() async throws {
        let http = FakeCloudHTTP(answers: [.text("שלום")])
        _ = try await transcribe(engine(http), silence(seconds: 2) + speech(seconds: 1) + silence(seconds: 2))
        // An engine that looks before all the audio is in sends a live pass
        // first (2.04 s with the pause not yet reached); the line is the last.
        let sent = try http.transcriptionRequests.map(secondsSent)
        let line = try #require(sent.last)
        #expect(line > 1.0)
        #expect(line < 2.0)
        #expect(sent.allSatisfy { $0 < 2.3 }, "\(sent)")
    }

    @Test("the half second before the speech goes with it, so its first syllable isn't clipped", .timeLimit(.minutes(1)))
    func leadInIsKept() async throws {
        let http = FakeCloudHTTP(answers: [.text("שלום")])
        let (audio, input) = AsyncStream<[Float]>.makeStream()
        let tokens = engine(http).stream(languageCode: "he", audio: audio)
        for chunk in silence(seconds: 2) { input.yield(chunk) }
        // Long enough for the engine to look at the quiet several times and
        // trim it, as it does while a room is silent.
        try await Task.sleep(for: .milliseconds(400))
        for chunk in speech(seconds: 1) + silence(seconds: 2) { input.yield(chunk) }
        input.finish()
        for try await _ in tokens {}
        let request = try #require(http.transcriptionRequests.first)
        #expect(try secondsSent(request) > 1.6)
    }

    private func secondsSent(_ request: CloudHTTPRequest) throws -> Double {
        let json = try #require(JSONSerialization.jsonObject(with: request.body ?? Data()) as? [String: Any])
        let content = try #require(((json["messages"] as? [[String: Any]])?.first?["content"]) as? [[String: Any]])
        let audio = try #require(Data(base64Encoded: (content.last?["input_audio"] as? [String: String])?["data"] ?? ""))
        return Double(audio.count - 44) / 2 / 16_000
    }

    @Test("a line never runs past 28 seconds, even when more than that is waiting")
    func backlogIsCutAtTheLimit() async throws {
        let http = FakeCloudHTTP(answers: [.text("שלום")])
        // Talk: syllables with short dips, which a steady tone is not.
        let talk: [[Float]] = (0..<Int(40 * 16_000) / chunk).map { index in
            let level: Float = index % 6 == 5 ? 0.001 : 0.05
            return (0..<chunk).map { level * sin(Float($0) * 0.3) }
        }
        let finals = try await transcribe(engine(http), talk + silence(seconds: 1)).filter(\.isFinal)
        try #require(finals.count >= 2)
        #expect(finals[1].continuesAfterCut == finals[0].utteranceID)
        let sent = try http.transcriptionRequests.map(secondsSent)
        #expect(sent.count >= 2)
        #expect(sent.allSatisfy { $0 <= CloudSpeechEngine.maxUtteranceSeconds }, "\(sent)")
    }

    private func pause(in path: String, after prefix: String) throws -> Double {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(path)
        let source = try String(contentsOf: file, encoding: .utf8)
        let line = try #require(source.split(separator: "\n").first { $0.trimmingCharacters(in: .whitespaces).hasPrefix(prefix) })
        return try #require(Double(line.split(separator: "=")[1].split(separator: "#")[0].trimmingCharacters(in: .whitespaces)))
    }

    @Test("a line ends after the same quiet as on the home computer and the phone's own model")
    func pauseMatchesTheOtherEngines() throws {
        #expect(CloudSpeechEngine.pauseSeconds == (try pause(in: "server/ozen_server.py", after: "pause = ")))
        #expect(CloudSpeechEngine.pauseSeconds == (try pause(in: "Sources/OzenPlatform/WhisperKitEngine.swift", after: "private let pauseSeconds = ")))
    }

    @Test("Both speakers in a late upload stay live and private, and the next upload is saved", arguments: [false, true])
    @MainActor
    func lateUpload(clear: Bool) async throws {
        try await uploadAcrossSwitch(clear: clear, pause: false)
    }

    @Test @MainActor
    func pauseDuringPrivateUpload() async throws {
        try await uploadAcrossSwitch(clear: false, pause: true)
    }

    @MainActor
    private func uploadAcrossSwitch(clear: Bool, pause: Bool) async throws {
        let gate = PrepareGate()
        let http = FakeCloudHTTP(answers: [
            .delayed {
                await gate.wait()
                let body = #"{"choices":[{"message":{"role":"assistant","content":"A: Private number\nB: Private name"}}]}"#
                return CloudHTTPResponse(status: 200, body: Data(body.utf8))
            },
            .text("Lunch is ready")
        ])
        let cloud = engine(http)
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in cloud }, embedder: FakeEmbedder(),
                                       recovery: .disabled, audioWatchdog: .disabled)
        var settings = AppSettings.default
        settings.engine = .cloud
        settings.saveHistory = false
        await pipeline.start(settings: settings)
        defer { pipeline.stop() }
        let phrase = speech(seconds: 1) + silence(seconds: 1)
        for chunk in phrase { audio.push(chunk) }
        try #require(await eventually { http.transcriptionRequests.count == 1 })
        pipeline.excludePendingFromHistory()
        if clear { pipeline.clearTranscript() }
        audio.push([Float](repeating: 0, count: 1_600))
        try #require(await eventually { pipeline.stats.audioChunksReceived == phrase.count + 1 })
        if pause {
            var finished = 0
            pipeline.onPauseFinished = { finished += 1 }
            pipeline.pause()
            try await Task.sleep(for: .seconds(1))
            await gate.open()
            #expect(finished == 0)
            #expect(await eventually(within: .seconds(2)) { finished == 1 })
            #expect(pipeline.segments.map(\.text) == ["Private number", "Private name"])
            #expect(pipeline.historyExcludedIDs == Set(pipeline.segments.map(\.id)))
            return
        }
        await gate.open()
        try #require(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.historyExcludedIDs == Set(pipeline.segments.map(\.id)))
        for chunk in phrase { audio.push(chunk) }
        try #require(await eventually { pipeline.segments.count == 3 })
        #expect(pipeline.segments.filter { !pipeline.historyExcludedIDs.contains($0.id) }.map(\.text) == ["Lunch is ready"])
    }

    @Test("two voices in one reply become two lines")
    func twoSpeakers() async throws {
        let http = FakeCloudHTTP(answers: [.text("A: מה שלומך?\nB: טוב, תודה")])
        let finals = try await transcribe(engine(http), speech(seconds: 1.5) + silence(seconds: 1)).filter { $0.isFinal }
        #expect(finals.map(\.text) == ["מה שלומך?", "טוב, תודה"])
        #expect(finals.map(\.historyStartSample) == [0, 0])
        #expect(Set(finals.map(\.utteranceID)).count == 2)
        #expect(finals.map(\.startsNewSpeakerTurn) == [false, true])
    }

    @Test("the same sentence loop works through Deepgram: its key check, its reply, two voices as two lines")
    func deepgramSentence() async throws {
        let body = try String(contentsOf: DeepgramSpeechTests.fixtures.appendingPathComponent("deepgram-two-speakers.json"), encoding: .utf8)
        let http = FakeCloudHTTP(answers: [.status(200, body)], keyChecks: [.status(200, #"{"projects":[]}"#)])
        let engine = CloudSpeechEngine(provider: .deepgram, http: http, failedSegmentPauseSeconds: 0.001, apiKey: { "dg-test" })
        #expect(engine.model == DeepgramSpeech.model)
        #expect(await engine.checkAvailability(languageCode: "he") == .available)
        #expect(http.requests.first?.url == DeepgramSpeech.keyURL)
        let finals = try await transcribe(engine, speech(seconds: 1.5) + silence(seconds: 1)).filter { $0.isFinal }
        #expect(finals.map(\.text) == ["מה שלומך?", "טוב, תודה. ואתה?"])
        let sent = try #require(http.transcriptionRequests.last)
        #expect(sent.url.host == "api.deepgram.com")
        #expect(sent.headers["Authorization"] == "Token dg-test")
    }

    @Test("Groq gets each sentence once, when it ends, since it bills a request as at least ten seconds; OpenAI gets the live guesses as the others do")
    func groqWaitsForTheEnd() async throws {
        let answer = FakeCloudHTTP.Answer.status(200, #"{"text":"שלום לכולם"}"#)
        let groqHTTP = FakeCloudHTTP(answers: [answer])
        let openAIHTTP = FakeCloudHTTP(answers: [answer])
        let groq = CloudSpeechEngine(provider: .groq, http: groqHTTP, failedSegmentPauseSeconds: 0.001, apiKey: { "gsk-test" })
        let openAI = CloudSpeechEngine(provider: .openAI, http: openAIHTTP, failedSegmentPauseSeconds: 0.001, apiKey: { "sk-test" })
        let (groqAudio, groqInput) = AsyncStream<[Float]>.makeStream()
        let (openAIAudio, openAIInput) = AsyncStream<[Float]>.makeStream()
        let groqTokens = groq.stream(languageCode: "he", audio: groqAudio)
        let openAITokens = openAI.stream(languageCode: "he", audio: openAIAudio)
        let groqHeard = Task {
            var received: [TranscriptToken] = []
            for try await token in groqTokens { received.append(token) }
            return received
        }
        let openAIHeard = Task {
            var received: [TranscriptToken] = []
            for try await token in openAITokens { received.append(token) }
            return received
        }
        for chunk in speech(seconds: 3) {
            groqInput.yield(chunk)
            openAIInput.yield(chunk)
        }
        #expect(await eventually { openAIHTTP.transcriptionRequests.count == 1 })
        try await Task.sleep(for: .milliseconds(200))
        #expect(groqHTTP.transcriptionRequests.isEmpty)
        for chunk in silence(seconds: 1) {
            groqInput.yield(chunk)
            openAIInput.yield(chunk)
        }
        groqInput.finish()
        openAIInput.finish()
        let fromGroq = try await groqHeard.value
        _ = try await openAIHeard.value
        #expect(fromGroq.map(\.text) == ["שלום לכולם"] && fromGroq.allSatisfy { $0.isFinal })
        #expect(groqHTTP.transcriptionRequests.count == 1)
        #expect(groqHTTP.transcriptionRequests.first?.url.host == "api.groq.com")
        #expect(openAIHTTP.transcriptionRequests.count == 2)
        #expect(openAIHTTP.transcriptionRequests.last?.headers["Authorization"] == "Bearer sk-test")
    }

    @Test("a quiet room sends nothing and shows nothing")
    func silenceOnly() async throws {
        let http = FakeCloudHTTP(answers: [.text("תודה")])
        let tokens = try await transcribe(engine(http), silence(seconds: 3))
        #expect(tokens.isEmpty)
        #expect(http.transcriptionRequests.isEmpty)
    }

    @Test("words appear while someone is still talking, then the line is finished")
    func livePreview() async throws {
        let http = FakeCloudHTTP(answers: [.text("שלום"), .text("שלום לכולם")])
        let engine = engine(http)
        let (audio, input) = AsyncStream<[Float]>.makeStream()
        let tokens = engine.stream(languageCode: "he", audio: audio)
        let collected = Task {
            var received: [TranscriptToken] = []
            for try await token in tokens { received.append(token) }
            return received
        }
        for chunk in speech(seconds: 3) { input.yield(chunk) }
        #expect(await eventually { http.transcriptionRequests.count == 1 })
        for chunk in silence(seconds: 1) { input.yield(chunk) }
        input.finish()
        let received = try await collected.value
        #expect(received.map(\.text) == ["שלום", "שלום לכולם"])
        #expect(received.map(\.isFinal) == [false, true])
        #expect(Set(received.map(\.utteranceID)).count == 1)
    }

    @Test("a filtered final keeps the preview without a lost line")
    func countedPreview() async throws {
        let http = FakeCloudHTTP(answers: [.text("שלום"), .text("תודה שצפיתם")])
        let dropped = DroppedLines()
        let engine = CloudSpeechEngine(http: http, droppedLines: dropped, apiKey: { "sk-test" })
        let (audio, input) = AsyncStream<[Float]>.makeStream()
        let tokens = engine.stream(languageCode: "he", audio: audio)
        let collected = Task {
            var received: [TranscriptToken] = []
            for try await token in tokens { received.append(token) }
            return received
        }
        for chunk in speech(seconds: 3) { input.yield(chunk) }
        #expect(await eventually { http.transcriptionRequests.count == 1 })
        for chunk in silence(seconds: 1) { input.yield(chunk) }
        input.finish()
        let received = try await collected.value
        #expect(received.map(\.text) == ["שלום", "שלום"])
        #expect(dropped.summary == DroppedLines().summary)
        #expect(received.map(\.isFinal) == [false, true])
        #expect(Set(received.map(\.utteranceID)).count == 1)
    }

    @Test("a 30 second sentence: live requests carry only its newest seconds, the finished line still carries all of it", .timeLimit(.minutes(1)))
    func longSentenceSendsLess() async throws {
        let http = FakeCloudHTTP(answers: [.text("מילה")])
        let (audio, input) = AsyncStream<[Float]>.makeStream()
        let tokens = engine(http).stream(languageCode: "he", audio: audio)
        let collected = Task {
            var received: [TranscriptToken] = []
            for try await token in tokens { received.append(token) }
            return received
        }
        let talk: [[Float]] = (0..<Int(30 * 16_000) / chunk).map { index in
            let level: Float = index % 6 == 5 ? 0.001 : 0.05
            return (0..<chunk).map { level * sin(Float($0) * 0.3) }
        }
        // 32 chunks are 2.048 s, a live pass each; the 14th crosses 28 s.
        for step in 1...14 {
            for chunk in talk[((step - 1) * 32)..<(step * 32)] { input.yield(chunk) }
            #expect(await eventually { http.transcriptionRequests.count >= step }, "step \(step)")
        }
        for chunk in talk[(14 * 32)...] + silence(seconds: 1) { input.yield(chunk) }
        input.finish()
        let received = try await collected.value
        let sent = try http.transcriptionRequests.map(secondsSent)
        let total = sent.reduce(0, +)
        #expect(sent.filter { $0 >= 26 }.count == 1, "\(sent)")
        #expect(sent.filter { $0 < 26 }.allSatisfy { $0 <= 8.2 }, "\(sent)")
        #expect(total < 100, "\(total) s sent: \(sent)")
        let firstFinal = try #require(received.firstIndex { $0.isFinal })
        let lastLive = try #require(received[..<firstFinal].last)
        #expect(lastLive.text.split(separator: " ").count == 5, "\(lastLive.text)")
        #expect(received.filter(\.isFinal).count == 2)
    }

    @Test("Only a reused preview consumes audio past the 28-second quiet cut", arguments: ["", "שלום לכולם"])
    func previewBeyondQuietCut(finalReply: String) async throws {
        let words = ["שלום", "לכולם", "ניפגש", "מחר"]
        let http = FakeCloudHTTP(answers: (words + [finalReply, "בבוקר"]).map { .text($0) })
        let (audio, input) = AsyncStream<[Float]>.makeStream()
        defer { input.finish() }
        let tokens = engine(http).stream(languageCode: "he", audio: audio)
        let part = [Float](repeating: 0.25, count: 112_000)
        var last = [Float](repeating: 0.25, count: 108_000)
        // The last live pass cuts at 27.5 s. The final can see the quieter dip at 26.5 s.
        for i in -400..<400 {
            last[88_000 + i] = 0
            last[104_000 + i] = 0.125
        }
        for (index, samples) in [part, part, part, last].enumerated() {
            input.yield(samples)
            try #require(await eventually { http.transcriptionRequests.count == index + 1 })
        }
        input.yield([Float](repeating: 0.25, count: 8_000))
        input.finish()
        var received: [TranscriptToken] = []
        for try await token in tokens { received.append(token) }

        let sent = try http.transcriptionRequests.map(secondsSent)
        try #require(sent.count == 6)
        #expect(abs(sent.prefix(4).reduce(0, +) - 27.5) < 0.00001)
        #expect(sent[4] == 26.5)
        #expect(sent[5] == (finalReply.isEmpty ? 0.75 : 1.75))
        let preview = words.joined(separator: " ")
        #expect(received.last { !$0.isFinal }?.text == preview)
        #expect(received.filter(\.isFinal).map(\.text) == [finalReply.isEmpty ? preview : finalReply, "בבוקר"])
    }

    @Test("while two people are still talking their words show as one live line, a space apart; finished, they become two")
    func livePreviewOfTwoVoices() async throws {
        let http = FakeCloudHTTP(answers: [.text("A: מה שלומך?\nB: טוב"), .text("A: מה שלומך?\nB: טוב, תודה")])
        let engine = engine(http)
        let (audio, input) = AsyncStream<[Float]>.makeStream()
        let tokens = engine.stream(languageCode: "he", audio: audio)
        let collected = Task {
            var received: [TranscriptToken] = []
            for try await token in tokens { received.append(token) }
            return received
        }
        for chunk in speech(seconds: 3) { input.yield(chunk) }
        #expect(await eventually { http.transcriptionRequests.count == 1 })
        for chunk in silence(seconds: 1) { input.yield(chunk) }
        input.finish()
        let received = try await collected.value
        #expect(received.map(\.text) == ["מה שלומך? טוב", "מה שלומך?", "טוב, תודה"])
        #expect(received.map(\.isFinal) == [false, true, true])
    }

    @Test("the next sentence coming back empty doesn't bring back the last sentence's live words")
    func emptyNextSentenceShowsNothing() async throws {
        let http = FakeCloudHTTP(answers: [.text("שלום"), .text("שלום לכולם"), .text("")])
        let engine = engine(http)
        let (audio, input) = AsyncStream<[Float]>.makeStream()
        let tokens = engine.stream(languageCode: "he", audio: audio)
        let collected = Task {
            var received: [TranscriptToken] = []
            for try await token in tokens { received.append(token) }
            return received
        }
        for chunk in speech(seconds: 3) { input.yield(chunk) }
        #expect(await eventually { http.transcriptionRequests.count == 1 })
        for chunk in silence(seconds: 1) { input.yield(chunk) }
        #expect(await eventually { http.transcriptionRequests.count == 2 })
        for chunk in speech(seconds: 1) + silence(seconds: 1) { input.yield(chunk) }
        input.finish()
        let received = try await collected.value
        #expect(received.map(\.text) == ["שלום", "שלום לכולם"])
        #expect(http.transcriptionRequests.count >= 3)
    }

    @Test("a full empty reply keeps the preview and moves past the cut, a failed request keeps the audio", arguments: [
        ("", false), ("פעמון, פסנתר, חתול", false), ("", true),
    ])
    func fullLiveReplyWithoutWords(reply: String, failed: Bool) async throws {
        let http = FakeCloudHTTP(answers: [.text("שלום"), failed ? .offline : .text(reply), .text("לכולם"), .text("שלום לכולם שוב")])
        let engine = engine(http)
        await engine.setVocabulary(["פעמון", "פסנתר", "חתול"])
        let (audio, input) = AsyncStream<[Float]>.makeStream()
        defer { input.finish() }
        let tokens = engine.stream(languageCode: "he", audio: audio)
        let part = speech(seconds: 4.1).flatMap { $0 }
        for step in 1...3 {
            input.yield(part)
            try #require(await eventually { http.transcriptionRequests.count == step })
        }
        input.finish()
        var received: [TranscriptToken] = []
        for try await token in tokens { received.append(token) }

        let sent = try http.transcriptionRequests.map(secondsSent)
        try #require(sent.count == 4)
        #expect(sent[1] > 7 && sent[1] <= 8)
        #expect(sent[3] == Double(3 * part.count) / 16_000)
        if failed {
            #expect(sent[2] == sent[1])
        } else {
            #expect(abs(sent[1] + sent[2] - sent[3]) < 0.00001)
        }
        #expect(received.map(\.text) == ["שלום", failed ? "לכולם" : "שלום לכולם", "שלום לכולם שוב"])
        #expect(received.map(\.isFinal) == [false, false, true])
        #expect(Set(received.map(\.utteranceID)).count == 1)
    }

    @Test("a live request that fails is not tried again; only a final one is worth a second request")
    func liveFailureIsNotRetried() async throws {
        let http = FakeCloudHTTP(answers: [.offline, .text("שלום לכולם")])
        let engine = engine(http)
        let (audio, input) = AsyncStream<[Float]>.makeStream()
        let tokens = engine.stream(languageCode: "he", audio: audio)
        let collected = Task {
            var received: [TranscriptToken] = []
            for try await token in tokens { received.append(token) }
            return received
        }
        for chunk in speech(seconds: 3) { input.yield(chunk) }
        #expect(await eventually { http.transcriptionRequests.count == 1 })
        for chunk in silence(seconds: 1) { input.yield(chunk) }
        input.finish()
        let received = try await collected.value
        // A retried live pass would have shown the answer meant for the
        // final one as a live line, and asked a third time.
        #expect(received.map(\.isFinal) == [true])
        #expect(http.transcriptionRequests.count == 2)
    }

    @Test("a final request that fails once is tried again")
    func retriesFinal() async throws {
        let http = FakeCloudHTTP(answers: [.offline, .text("שלום")])
        let finals = try await transcribe(engine(http), speech(seconds: 1) + silence(seconds: 1)).filter { $0.isFinal }
        #expect(finals.map(\.text) == ["שלום"])
        #expect(http.transcriptionRequests.count == 2)
    }

    @Test("when the final request never gets through, the words already shown stay")
    func keepsShownWords() async throws {
        let http = FakeCloudHTTP(answers: [.text("שלום"), .status(503, "{}"), .status(503, "{}"), .text("")])
        let engine = engine(http)
        let (audio, input) = AsyncStream<[Float]>.makeStream()
        let tokens = engine.stream(languageCode: "he", audio: audio)
        let collected = Task {
            var received: [TranscriptToken] = []
            for try await token in tokens { received.append(token) }
            return received
        }
        for chunk in speech(seconds: 3) { input.yield(chunk) }
        #expect(await eventually { http.transcriptionRequests.count == 1 })
        for chunk in silence(seconds: 1) { input.yield(chunk) }
        input.finish()
        let received = try await collected.value
        #expect(received.map(\.text) == ["שלום", "שלום"])
        #expect(received.map(\.isFinal) == [false, true])
    }

    @Test("a final request that fails after words were shown is tried again, so the end of the sentence isn't dropped behind them")
    func failedFinalAfterPreviewRetried() async throws {
        let http = FakeCloudHTTP(answers: [.text("שלום"), .status(503, "{}"), .status(503, "{}"), .text("שלום מה שלומך היום")])
        let engine = engine(http)
        let (audio, input) = AsyncStream<[Float]>.makeStream()
        let tokens = engine.stream(languageCode: "he", audio: audio)
        let collected = Task {
            var received: [TranscriptToken] = []
            for try await token in tokens { received.append(token) }
            return received
        }
        for chunk in speech(seconds: 3) { input.yield(chunk) }
        #expect(await eventually { http.transcriptionRequests.count == 1 })
        for chunk in silence(seconds: 1) { input.yield(chunk) }
        input.finish()
        let received = try await collected.value
        #expect(received.map(\.text) == ["שלום", "שלום מה שלומך היום"])
        #expect(received.map(\.isFinal) == [false, true])
    }

    @Test("giving up after words were shown finishes that line with the cut-off mark, since the rest of the sentence is lost")
    func giveUpMarksShownLine() async throws {
        let http = FakeCloudHTTP(answers: [.text("שלום מה"), .offline])
        let engine = engine(http)
        let (audio, input) = AsyncStream<[Float]>.makeStream()
        let tokens = engine.stream(languageCode: "he", audio: audio)
        let collected = Task {
            var received: [TranscriptToken] = []
            do {
                for try await token in tokens { received.append(token) }
            } catch {}
            return received
        }
        for chunk in speech(seconds: 3) { input.yield(chunk) }
        #expect(await eventually { http.transcriptionRequests.count == 1 })
        for chunk in silence(seconds: 1) { input.yield(chunk) }
        input.finish()
        let received = await collected.value
        #expect(received.map(\.text) == ["שלום מה", "שלום מה" + CaptionStabilizer.cutOffMark])
        #expect(received.map(\.isFinal) == [false, true])
        #expect(Set(received.map(\.utteranceID)).count == 1)
    }

    @Test("a rejected key ends the stream at once")
    func rejectedKey() async {
        let http = FakeCloudHTTP(answers: [.status(401, #"{"error":{"message":"No auth credentials found"}}"#)])
        await #expect(throws: CloudSpeechError.keyRejected) {
            _ = try await transcribe(engine(http), speech(seconds: 1) + silence(seconds: 1))
        }
        #expect(http.transcriptionRequests.count == 1)
    }

    @Test("several failures in a row end the stream")
    func tooManyFailures() async {
        // Nothing ever gets shown for this utterance, so every failed
        // final segment is retried (see shortUtteranceFinalFailureRetried)
        // rather than silently moved past -- eventually the retries
        // themselves are the "several failures in a row" that give up.
        let http = FakeCloudHTTP(answers: [.offline])
        await #expect(throws: CloudSpeechError.offline) {
            _ = try await transcribe(engine(http), speech(seconds: 1) + silence(seconds: 1))
        }
        // Two attempts per retried final segment, until failuresInARow
        // reaches the limit.
        #expect(http.transcriptionRequests.count == CloudSpeechEngine.failuresBeforeStopping * 2)
    }

    @Test("a line that gets through starts the count of failures over", .timeLimit(.minutes(1)))
    func successStartsTheCountOver() async {
        // Three failed tries at the first sentence (two requests each),
        // then it gets through; the next sentence then gets a whole new run
        // of failures before the stream gives up.
        let failedTries = (CloudSpeechEngine.failuresBeforeStopping - 1) * 2
        let http = FakeCloudHTTP(answers: Array(repeating: .offline, count: failedTries) + [.text("שלום"), .offline])
        let (audio, input) = AsyncStream<[Float]>.makeStream()
        let tokens = engine(http).stream(languageCode: "he", audio: audio)
        for chunk in speech(seconds: 1) + silence(seconds: 1) { input.yield(chunk) }
        #expect(await eventually { http.transcriptionRequests.count == failedTries + 1 })
        // Short enough that no live request can go out for it: even with the
        // half second kept ahead of it and all but the end of its pause, it
        // stays under livePassSeconds. With a whole second of speech, a busy
        // machine could let the engine look while the pause was still coming
        // in; that live request failed and counted as one of the four (14
        // requests, not 15). The first sentence, with nothing kept ahead of
        // it, is short enough already.
        for chunk in speech(seconds: 0.5) + silence(seconds: 1) { input.yield(chunk) }
        input.finish()
        await #expect(throws: CloudSpeechError.offline) {
            for try await _ in tokens {}
        }
        #expect(http.transcriptionRequests.count == failedTries + 1 + CloudSpeechEngine.failuresBeforeStopping * 2)
    }

    @Test("the same audio is sent again only after a growing pause, not in a burst")
    func failedSegmentsBackOff() async {
        let http = FakeCloudHTTP(answers: [.offline])
        _ = try? await transcribe(engine(http, pause: 0.25), speech(seconds: 1) + silence(seconds: 1))
        let times = http.transcriptionSentAt
        #expect(times.count == CloudSpeechEngine.failuresBeforeStopping * 2)
        // Each failed segment is two attempts, 0.4 s apart; between one
        // segment's second attempt and the next segment's first, the pause
        // grows: 1, 2, 3 steps.
        guard times.count == 8 else { return }
        #expect(times[0].duration(to: times[1]) >= .seconds(0.35))
        #expect(times[1].duration(to: times[2]) >= .seconds(0.2))
        #expect(times[3].duration(to: times[4]) >= .seconds(0.45))
        #expect(times[5].duration(to: times[6]) >= .seconds(0.7))
    }

    @Test("a short utterance's final request failing outright, with nothing shown yet, is retried rather than lost")
    func shortUtteranceFinalFailureRetried() async {
        let http = FakeCloudHTTP(answers: [.offline, .offline, .text("שלום")])
        let engine = engine(http)
        let tokens = try? await transcribe(engine, speech(seconds: 1) + silence(seconds: 1))
        // Too short for a live pass (under livePassSeconds); the first
        // final attempt-pair fails outright with nothing shown, so it must
        // retry rather than move on with the words lost.
        #expect(tokens?.map(\.text) == ["שלום"])
        #expect(http.transcriptionRequests.count == 3)
    }

    @Test("the names list read back on its own is not a line")
    func namesEcho() async throws {
        let http = FakeCloudHTTP(answers: [.text("דנה, יוסי, מרים")])
        let engine = engine(http)
        await engine.setVocabulary(["דנה", "יוסי", "מרים"])
        let tokens = try await transcribe(engine, speech(seconds: 1) + silence(seconds: 1))
        #expect(tokens.isEmpty)
    }

    @Test("somebody calling two listed words, or three names with a call mark, is a line though it is the list in order, and what was dropped is counted by reason", arguments: [
        (["דנה", "הצילו"], "דנה, הצילו!", true), (["דנה", "הצילו"], "דנה, הצילו.", true),
        (["אבי", "רותי", "דני"], "אבי! רותי! דני!", true), (["אבי", "רותי", "דני"], "אבי, רותי, דני.", false),
    ])
    func listedWordsCalled(names: [String], said: String, shown: Bool) async throws {
        let dropped = DroppedLines()
        let engine = CloudSpeechEngine(http: FakeCloudHTTP(answers: [.text(said)]), droppedLines: dropped, failedSegmentPauseSeconds: 0.001, apiKey: { "sk-test" })
        await engine.setVocabulary(names)
        let finals = try await transcribe(engine, speech(seconds: 1) + silence(seconds: 1)).filter(\.isFinal)
        #expect(finals.map(\.text) == (shown ? [said] : []))
        #expect(dropped.count(.namesList) == (shown ? 0 : 1))
    }

    @Test("a service that takes the names as terms to listen for has no text to read back, so the whole list in order is a line")
    func termsAreNotReadBack() async throws {
        let http = FakeCloudHTTP(answers: [.status(200, #"{"text":"אבי, רותי, דני."}"#)])
        let engine = CloudSpeechEngine(provider: .elevenLabs, http: http, failedSegmentPauseSeconds: 0.001, apiKey: { "k" })
        await engine.setVocabulary(["אבי", "רותי", "דני"])
        let finals = try await transcribe(engine, speech(seconds: 1) + silence(seconds: 1)).filter(\.isFinal)
        #expect(finals.map(\.text) == ["אבי, רותי, דני."])
    }

    @Test("the answer \"You.\" is a line in English, and still the model's filler in Hebrew", arguments: [("en", ["You."]), ("he", [String]())])
    func answerInTheSpokenLanguage(language: String, lines: [String]) async throws {
        let (audio, input) = AsyncStream<[Float]>.makeStream()
        let tokens = engine(FakeCloudHTTP(answers: [.text("You.")])).stream(languageCode: language, audio: audio)
        for chunk in speech(seconds: 1) + silence(seconds: 1) { input.yield(chunk) }
        input.finish()
        var finals: [String] = []
        for try await token in tokens where token.isFinal { finals.append(token.text) }
        #expect(finals == lines)
    }

    @Test("a names list set while a request is out leaves the line that request heard")
    func namesSetDuringRequest() async throws {
        let http = NamesDuringRequest(FakeCloudHTTP(answers: [.text("דנה, יוסי, מרים")]), names: ["דנה", "יוסי", "מרים"])
        let engine = CloudSpeechEngine(http: http, failedSegmentPauseSeconds: 0.001, apiKey: { "sk-test" })
        http.engine = engine
        let tokens = try await transcribe(engine, speech(seconds: 1) + silence(seconds: 1))
        #expect(tokens.map(\.text) == ["דנה, יוסי, מרים"])
    }

    @Test("no key: nothing is sent and the screen asks for one")
    func noKey() async {
        let http = FakeCloudHTTP()
        let availability = await engine(http, key: "  ").checkAvailability(languageCode: "he")
        #expect(availability.unavailability?.kind == .cloudKeyNeeded)
        #expect(http.requests.isEmpty)
    }

    @Test("the key is checked once, and again only when it changes")
    func keyCheckedOnce() async {
        let http = FakeCloudHTTP()
        let key = KeyBox("sk-one")
        let engine = CloudSpeechEngine(http: http, apiKey: { key.value })
        #expect(await engine.checkAvailability(languageCode: "he") == .available)
        #expect(await engine.checkAvailability(languageCode: "he") == .available)
        #expect(http.requests.count == 1)
        key.value = "sk-two"
        #expect(await engine.checkAvailability(languageCode: "he") == .available)
        #expect(http.requests.count == 2)
        #expect(http.requests.last?.headers["Authorization"] == "Bearer sk-two")
    }

    @Test("a key check still in flight cannot restore a cleared approval")
    func clearingApprovalWhileChecking() async {
        let (requestStarted, started) = AsyncStream<Void>.makeStream()
        let (requestCanFinish, finish) = AsyncStream<Void>.makeStream()
        let http = FakeCloudHTTP(keyChecks: [.delayed {
            started.finish()
            for await _ in requestCanFinish {}
            return CloudHTTPResponse(status: 200, body: Data("{}".utf8))
        }, .offline])
        let engine = CloudSpeechEngine(http: http, apiKey: { "sk-test" })

        async let previous = engine.checkAvailability(languageCode: "he")
        for await _ in requestStarted {}
        await engine.forgetApproval()
        finish.finish()
        _ = await previous

        #expect(await engine.checkAvailability(languageCode: "he").unavailability?.kind == .noInternet)
        #expect(http.requests.count == 2)
    }

    @Test("an old approval is not trusted: a check after the internet dropped really asks")
    func approvalRunsOut() async {
        let http = FakeCloudHTTP(keyChecks: [.status(200, "{}"), .offline])
        let clock = TestClock()
        let base = ContinuousClock.now
        let engine = CloudSpeechEngine(http: http, approvalSeconds: 0.05, now: { base + .seconds(clock.now) }, apiKey: { "sk-test" })
        #expect(await engine.checkAvailability(languageCode: "he") == .available)
        clock.advance(0.3)
        #expect(await engine.checkAvailability(languageCode: "he").unavailability?.kind == .noInternet)
    }

    @Test("captions coming back from the cloud keep the approval fresh, so a restart right after doesn't ask again")
    func answeredRequestRenewsApproval() async throws {
        let http = FakeCloudHTTP(answers: [.text("A: שלום")], keyChecks: [.status(200, "{}"), .offline])
        let clock = TestClock()
        let base = ContinuousClock.now
        let engine = CloudSpeechEngine(http: http, failedSegmentPauseSeconds: 0.001, approvalSeconds: 1, now: { base + .seconds(clock.now) }, apiKey: { "sk-test" })
        #expect(await engine.checkAvailability(languageCode: "he") == .available)
        clock.advance(0.7)
        _ = try await transcribe(engine, speech(seconds: 1) + silence(seconds: 1))
        clock.advance(0.5)
        #expect(await engine.checkAvailability(languageCode: "he") == .available)
    }

    @Test("the approval lasts less than the wait between reconnect checks, so every check really asks the cloud")
    @MainActor
    func everyRecheckAsksTheCloud() {
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in FakeEngine(kind: .cloud) },
            embedder: FakeEmbedder(),
            recovery: .disabled
        )
        #expect(CloudSpeechEngine.defaultApprovalSeconds < captions.cloudRecheckSeconds)
    }

    @Test("a key check that fails says why")
    func keyCheckFailures() async {
        let rejected = await engine(FakeCloudHTTP(keyChecks: [.status(401, "{}")])).checkAvailability(languageCode: "he")
        let spent = await engine(FakeCloudHTTP(keyChecks: [.status(200, #"{"data":{"limit_remaining":0}}"#)])).checkAvailability(languageCode: "he")
        let offline = await engine(FakeCloudHTTP(keyChecks: [.offline])).checkAvailability(languageCode: "he")
        let busy = await engine(FakeCloudHTTP(keyChecks: [.status(502, "{}")])).checkAvailability(languageCode: "he")
        #expect(rejected.unavailability?.kind == .cloudKeyNeeded)
        #expect(spent.unavailability?.kind == .cloudOutOfCredit)
        #expect(offline.unavailability?.kind == .noInternet)
        #expect(busy.unavailability?.kind == .temporarilyUnavailable)
    }

    @Test("a key turned down mid-conversation is checked again before the next start")
    func rejectedKeyForgotten() async {
        let http = FakeCloudHTTP(answers: [.status(401, "{}")], keyChecks: [.status(200, "{}"), .status(401, "{}")])
        let engine = engine(http)
        #expect(await engine.checkAvailability(languageCode: "he") == .available)
        await #expect(throws: CloudSpeechError.keyRejected) {
            _ = try await transcribe(engine, speech(seconds: 1) + silence(seconds: 1))
        }
        #expect(await engine.checkAvailability(languageCode: "he").unavailability?.kind == .cloudKeyNeeded)
    }
}

final class KeyBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?

    init(_ value: String?) {
        stored = value
    }

    var value: String? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

@Suite("CloudSpeechEngine language cover")
struct CloudLanguageCoverTests {
    private func prepared(_ engine: any TranscriptionEngine, _ code: String) async -> EngineAvailability {
        await engine.prepare(languageCode: code, progress: { _ in })
    }

    private func expectNotCovered(_ result: EngineAvailability) {
        guard case .unavailable(let why) = result else {
            Issue.record("a language the service lacks was accepted")
            return
        }
        #expect(why.kind == .cloudLanguageNotCovered)
    }

    @Test("Deepgram does not get audio in a language it lacks")
    func deepgram() async {
        let http = FakeCloudHTTP()
        let engine = CloudSpeechEngine(provider: .deepgram, http: http, apiKey: { "k" })
        expectNotCovered(await prepared(engine, "am"))
        #expect(http.requests.isEmpty)
    }

    @Test("Speechmatics does not get audio in a language it lacks")
    func speechmatics() async {
        let http = FakeCloudHTTP()
        let engine = SpeechmaticsEngine(http: http, connector: StreamDialer(nil), apiKey: { "k" })
        expectNotCovered(await prepared(engine, "am"))
        #expect(http.requests.isEmpty)
    }

    @Test("AssemblyAI does not get audio in a language it lacks")
    func assemblyAI() async {
        let http = FakeCloudHTTP()
        let engine = AssemblyAIEngine(http: http, connector: StreamDialer(nil), apiKey: { "k" })
        expectNotCovered(await prepared(engine, "uk"))
        #expect(http.requests.isEmpty)
    }

    @Test("a language the service covers still reaches the key check")
    func coveredReachesKeyCheck() async {
        let noKey = CloudSpeechEngine(provider: .deepgram, http: FakeCloudHTTP(), apiKey: { nil })
        guard case .unavailable(let why) = await prepared(noKey, "he") else {
            Issue.record("expected the key check to fail")
            return
        }
        #expect(why.kind == .cloudKeyNeeded)
    }
}

private final class NamesDuringRequest: CloudHTTP, @unchecked Sendable {
    private let inner: FakeCloudHTTP
    private let names: [String]
    private let lock = NSLock()
    private var target: CloudSpeechEngine?

    init(_ inner: FakeCloudHTTP, names: [String]) {
        self.inner = inner
        self.names = names
    }

    var engine: CloudSpeechEngine? {
        get { lock.withLock { target } }
        set { lock.withLock { target = newValue } }
    }

    func send(_ request: CloudHTTPRequest) async throws -> CloudHTTPResponse {
        if request.method == "POST" { await engine?.setVocabulary(names) }
        return try await inner.send(request)
    }
}
