import Testing
@testable import OzenKit
import Foundation
import Observation

// Two minutes, not one: the tests here wait for the main thread at every
// step, and with the whole suite starting at once one ran past a minute with
// nothing wrong. Every wait inside still gives up on its own.
@Suite("CaptionPipeline splits a line when another person starts talking in it", .timeLimit(.minutes(2)))
@MainActor
struct CaptionPipelineSpeakerSplitTests {
    private let voiceA = [Float](repeating: 0.5, count: 24_000)
    private let voiceB = [Float](repeating: -0.5, count: 24_000)

    private func start(settings: AppSettings = .default) async -> (CaptionPipeline, FakeEngine, FakeAudioCapturer) {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        await pipeline.start(settings: settings)
        return (pipeline, engine, audio)
    }

    private func checkSaved(_ pipeline: CaptionPipeline, texts: [String], speakers: [Int?]) throws {
        let lines = pipeline.segments
        #expect(lines.map(\.text) == texts)
        #expect(lines.map(\.speakerClusterID) == speakers)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let record = TranscriptSessionRecord(
            id: UUID(), startedAt: 100, endedAt: 200, engine: .whisperKit, modelVariant: nil, inputName: "Mic",
            segments: lines.map {
                SavedSegment(id: $0.id, text: $0.text, speakerName: nil, speakerClusterID: $0.speakerClusterID,
                             startTimestamp: $0.startTimestamp, isCommitted: $0.isCommitted)
            }
        )
        #expect(try store.save(record))
        let saved = try #require(store.load(id: record.id))
        #expect(saved.segments.map(\.text) == texts)
        #expect(saved.segments.map(\.speakerClusterID) == speakers)
    }

    @Test func handEditBeforeSplit() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/logic/split-hand.json")
        for row in try JSONDecoder().decode([[String]].self, from: Data(contentsOf: url)) {
            let (pipeline, engine, audio) = await start()
            defer { pipeline.stop() }
            let id = await startLine(pipeline, engine, audio, text: row[0], voice: voiceA)
            let full = row[0] + " " + row[1]
            pipeline.handle(token: token(id, full))
            pipeline.commitStaleSegments(now: 1_000 + CaptionStabilizer.defaultSilenceCommitThreshold)
            let fix = WordFix(heard: row[2], written: row[3], picked: 4...4)
            try #require(pipeline.correctWord(inSegment: id, with: fix) == row[4] + " " + row[5])
            audio.push(voiceB)
            audio.push(voiceB)
            try #require(await eventually { pipeline.segments.count == 2 })
            #expect(pipeline.segments.map(\.text) == Array(row.suffix(2)))
            pipeline.handle(token: token(id, full, final: true))
            #expect(pipeline.segments.map(\.text) == Array(row.suffix(2)))
        }
    }

    @Test("a final price wins even after two agreeing previews", arguments: [" dollars", ""])
    func correctedPrice(_ unit: String) async throws {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let (a, b) = await knownSecondPerson(pipeline, engine, audio)
        let draft = "the price is 15" + unit
        let price = "the price is 50" + unit
        let id = await startLine(pipeline, engine, audio, text: draft, voice: voiceA)
        pipeline.handle(token: token(id, draft))
        audio.push(voiceB)
        #expect(await voicesRead(pipeline, audio))
        pipeline.handle(token: token(id, price + " yes", final: true))
        try checkSaved(pipeline, texts: ["hello", "hi", price, "yes"], speakers: [a, b, a, b])
    }

    @Test("a corrected preview held steady at the split cannot override the final")
    func heldPriceAtSplit() async throws {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "the price is 15 dollars", voice: voiceA)
        pipeline.handle(token: token(id, "the price is 15 dollars"))
        pipeline.handle(token: token(id, "the price is 50 dollars yes"))
        audio.push(voiceB)
        audio.push(voiceB)
        try #require(await eventually { pipeline.segments.count == 2 })
        let speakers = pipeline.segments.map(\.speakerClusterID)
        pipeline.handle(token: token(id, "the price is 50 dollars yes", final: true))
        try checkSaved(pipeline, texts: ["the price is 50 dollars", "yes"], speakers: speakers)
    }

    @Test("final words replace the entire split draft", arguments: ["yes please", "yes", "of course", ""])
    func revisedReply(_ reply: String) async throws {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "the price is 15 dollars", voice: voiceA)
        pipeline.handle(token: token(id, "the price is 15 dollars"))
        pipeline.handle(token: token(id, "the price is 50 dollars yes"))
        audio.push(voiceB)
        audio.push(voiceB)
        try #require(await eventually { pipeline.segments.count == 2 })
        let speakers = pipeline.segments.map(\.speakerClusterID)
        let texts = ["the price is 50 dollars"] + (reply.isEmpty ? [] : [reply])
        pipeline.handle(token: token(id, texts.joined(separator: " "), final: true))
        try checkSaved(pipeline, texts: texts, speakers: Array(speakers.prefix(texts.count)))
    }

    @Test func twoCutsWithLongerReply() async throws {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "the price is 15", voice: voiceA)
        pipeline.handle(token: token(id, "the price is 15 yes"))
        audio.push(voiceB)
        audio.push(voiceB)
        try #require(await eventually { pipeline.segments.count == 2 })
        pipeline.handle(token: token(id, "the price is 15 yes call me"))
        audio.push(voiceA)
        audio.push(voiceA)
        try #require(await eventually { pipeline.segments.count == 3 })
        let speakers = pipeline.segments.map(\.speakerClusterID)
        let texts = ["The price is 50.", "Yes please.", "Call me later."]
        pipeline.handle(token: token(id, texts.joined(separator: " "), final: true))
        try checkSaved(pipeline, texts: texts, speakers: speakers)
    }

    @Test func insertedAnswers() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/logic/split-answers.json")
        for row in try JSONDecoder().decode([[String]].self, from: Data(contentsOf: url)) {
            for three in [false, true] {
                let (pipeline, engine, audio) = await start()
                defer { pipeline.stop() }
                let id = await startLine(pipeline, engine, audio, text: three ? "Hello" : row[0], voice: voiceA)
                let first = (three ? "Hello " : "") + row[0]
                if three {
                    pipeline.handle(token: token(id, first))
                    audio.push(voiceB)
                    audio.push(voiceB)
                    try #require(await eventually { pipeline.segments.count == 2 })
                }
                pipeline.handle(token: token(id, first + " " + row[1]))
                let last = three ? [Float](repeating: 0.25, count: 24_000) : voiceB
                audio.push(last)
                audio.push(last)
                let expected = (three ? ["Hello."] : []) + [row[2], row[3]]
                try #require(await eventually { pipeline.segments.count == expected.count })
                let speakers = pipeline.segments.map(\.speakerClusterID)
                #expect(Set(speakers.compactMap { $0 }).count == expected.count)
                pipeline.handle(token: token(id, expected.joined(separator: " "), final: true))
                try checkSaved(pipeline, texts: expected, speakers: speakers)
            }
        }
    }

    @Test func addedReplyWords() async throws {
        for seed in 0..<64 {
            let (pipeline, engine, audio) = await start()
            defer { pipeline.stop() }
            let question = ["Can you come", "Ready", "Need help", "Is the train here", "Can you come on Friday",
                            "Will it rain", "Did Jo call", "Is it 50"][seed / 8]
            let id = await startLine(pipeline, engine, audio, text: question, voice: voiceA)
            pipeline.handle(token: token(id, question + " sorry"))
            audio.push(voiceB)
            audio.push(voiceB)
            try #require(await eventually { pipeline.segments.count == 2 })
            let speakers = pipeline.segments.map(\.speakerClusterID)
            #expect(speakers[0] != speakers[1])
            let head = question + (seed % 2 == 0 ? "?" : "")
            let reply = ["No,", "No thanks,", "Not today,", "Well,"][seed / 2 % 4] + " sorry."
            pipeline.handle(token: token(id, head + " " + reply, final: true))
            try checkSaved(pipeline, texts: [head, reply], speakers: speakers)
        }
    }

    @Test func announceCorrectedPrice() async throws {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "price is 15", voice: voiceA)
        pipeline.handle(token: token(id, "price is 15 yes"))
        audio.push(voiceB)
        audio.push(voiceB)
        try #require(await eventually { pipeline.segments.count == 2 })
        var reader = CaptionAnnouncer()
        func spoken() -> [String]? {
            reader.announcementPieces(for: pipeline.segments, speakerName: { _ in nil })?.filter(\.isCaption).map(\.text)
        }
        #expect(spoken() == ["price is 15"])
        let before = pipeline.committedLineCount
        pipeline.handle(token: token(id, "price is 50", final: true))
        #expect(pipeline.committedLineCount > before)
        #expect(spoken() == ["price is 50"])
        #expect(spoken() == nil)
    }

    @Test(arguments: [false, true]) func splitThenForcedCut(remove: Bool) async throws {
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "boarding pass")]
        let (pipeline, engine, audio) = await start(settings: settings)
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: remove ? "show your boarding" : "at the gate", voice: voiceA)
        let words = remove ? "show your boarding yes" : "at the gate show your boarding"
        pipeline.handle(token: token(id, words))
        audio.push(voiceB)
        audio.push(voiceB)
        try #require(await eventually { pipeline.segments.count == 2 })
        pipeline.handle(token: token(id, remove ? "show your boarding" : words, final: true))
        let next = UUID()
        pipeline.handle(token: TranscriptToken(utteranceID: next, text: "pass please", isFinal: true, timestamp: 1001,
                                               speakerClusterID: pipeline.segments.last?.speakerClusterID, continuesAfterCut: id))
        #expect(pipeline.keywordHits.map(\.segmentID) == [next])
    }

    @Test("a corrected last word is not a reply before any reply words arrive")
    func correctionBeforeReply() async throws {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let (a, b) = await knownSecondPerson(pipeline, engine, audio)
        let id = await startLine(pipeline, engine, audio, text: "the price is 15", voice: voiceA)
        pipeline.handle(token: token(id, "the price is 15"))
        pipeline.handle(token: token(id, "the price is 50"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await voicesRead(pipeline, audio))
        #expect(pipeline.segments.count == 3)
        pipeline.handle(token: token(id, "the price is 50 yes", final: true))
        try checkSaved(pipeline, texts: ["hello", "hi", "the price is 50", "yes"], speakers: [a, b, a, b])
    }

    @Test("a direction mark cannot duplicate the price")
    func markedPrice() async throws {
        let (pipeline, _, _) = await start()
        defer { pipeline.stop() }
        let price = "the ticket costs 50 dollars"
        let result = WhisperSegmentSummary(text: price + " the ticket costs \u{200F}50 dollars",
                                           noSpeechProb: 0, avgLogprob: -0.1, compressionRatio: 3)
        pipeline.handle(token: token(UUID(), WhisperResultFilter().acceptedText(from: [result]), final: true))
        #expect(pipeline.segments.map(\.text) == [price])
    }

    @Test("a known voice answers in one window and the reply first appears in the final")
    func knownReplyFirstInFinal() async throws {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let (a, b) = await knownSecondPerson(pipeline, engine, audio)
        let id = await startLine(pipeline, engine, audio, text: "are you coming tonight", voice: voiceA)
        audio.push(voiceB)
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "are you coming tonight yes sure", final: true))
        #expect(await eventually { pipeline.segments.last?.isCommitted == true })
        try checkSaved(pipeline, texts: ["hello", "hi", "are you coming tonight", "yes sure"], speakers: [a, b, a, b])
    }

    @Test("a corrected word stays with the first speaker after a split")
    func correctedSplit() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/logic/split-replies.json")
        let cases = try JSONDecoder().decode([[String]].self, from: Data(contentsOf: url))
        for row in cases {
            for (finalHead, edit) in [(row[0], false), (row[1], false), (row[1], true)] {
                for reply in [row[2], row[2] + " thanks"] {
                    let (pipeline, engine, audio) = await start()
                    defer { pipeline.stop() }
                    let id = await startLine(pipeline, engine, audio, text: row[0], voice: voiceA)
                    engine.emit(token(id, row[0] + " " + reply))
                    audio.push(voiceB)
                    audio.push(voiceB)
                    #expect(await eventually { pipeline.segments.count == 2 && pipeline.segments.last?.speakerClusterID != nil })
                    let speakers = pipeline.segments.map(\.speakerClusterID)
                    #expect(speakers.first != speakers.last)
                    if edit {
                        let fix = WordFix(heard: row[0], written: "my wording")
                        #expect(pipeline.correctWord(inSegment: id, with: fix) == "my wording")
                    }
                    engine.emit(token(id, finalHead + " " + reply, final: true))
                    #expect(await eventually { pipeline.segments.last?.isCommitted == true })
                    try checkSaved(pipeline, texts: [edit ? "my wording" : finalHead, reply], speakers: speakers)
                }
            }
        }
    }

    @Test("an answer right after the question, with no pause, becomes its own line for the other person")
    func answerWithoutPause() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = UUID()
        engine.emit(token(id, "how are you today"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push(voiceA)
        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })
        let first = pipeline.segments.first?.speakerClusterID

        engine.emit(token(id, "how are you today I am fine thanks"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 2 && pipeline.segments[safe: 1]?.speakerClusterID != nil })
        #expect(pipeline.segments.map(\.text) == ["how are you today", "I am fine thanks"])
        #expect(pipeline.segments[safe: 0]?.speakerClusterID == first)
        #expect(pipeline.segments[safe: 1]?.speakerClusterID != first)
        #expect(pipeline.segments[safe: 0]?.isCommitted == true)
        #expect(pipeline.segments[safe: 1]?.isCommitted == false)

        engine.emit(token(id, "How are you today? I am fine, thanks for asking.", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })
        #expect(pipeline.segments.count == 2)
        #expect(pipeline.segments[safe: 1]?.text == "I am fine, thanks for asking.")
        #expect(pipeline.segments[safe: 1]?.speakerClusterID != first)
    }

    @Test("someone cutting in mid-sentence takes the words said after, once two windows agree")
    func cutOffMidSentence() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let hello = UUID()
        engine.emit(token(hello, "hello"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push(voiceA)
        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })
        let a = pipeline.segments.first?.speakerClusterID
        engine.emit(token(hello, "hello", final: true))
        #expect(await eventually { pipeline.segments[safe: 0]?.isCommitted == true })
        let reply = UUID()
        engine.emit(token(reply, "hi"))
        #expect(await eventually { pipeline.segments.count == 2 })
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments[safe: 1]?.speakerClusterID != nil })
        let b = pipeline.segments[safe: 1]?.speakerClusterID
        engine.emit(token(reply, "hi", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })
        #expect(a != b)

        let long = UUID()
        engine.emit(token(long, "I was going to say"))
        #expect(await eventually { pipeline.segments.count == 3 })
        audio.push(voiceA)
        #expect(await eventually { pipeline.segments[safe: 2]?.speakerClusterID == a })

        engine.emit(token(long, "I was going to say that you never listen"))
        audio.push(voiceB)
        #expect(await voicesRead(pipeline, audio))
        #expect(pipeline.segments.count == 3)
        #expect(pipeline.segments[safe: 2]?.speakerClusterID == a)

        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 4 })
        #expect(pipeline.segments[safe: 2]?.text == "I was going to say")
        #expect(pipeline.segments[safe: 3]?.text == "that you never listen")
        #expect(pipeline.segments[safe: 2]?.speakerClusterID == a)
        #expect(await eventually { pipeline.segments[safe: 3]?.speakerClusterID == b })
    }

    @Test("one stray window of another voice neither splits a line nor renames it")
    func strayWindowChangesNothing() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let hello = UUID()
        engine.emit(token(hello, "hello"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push(voiceA)
        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })
        let a = pipeline.segments.first?.speakerClusterID
        engine.emit(token(hello, "hello", final: true))
        #expect(await eventually { pipeline.segments[safe: 0]?.isCommitted == true })
        let reply = UUID()
        engine.emit(token(reply, "hi"))
        #expect(await eventually { pipeline.segments.count == 2 })
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments[safe: 1]?.speakerClusterID != nil })
        engine.emit(token(reply, "hi", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })

        let long = UUID()
        engine.emit(token(long, "this is a long sentence that one person says"))
        #expect(await eventually { pipeline.segments.count == 3 })
        for window in [voiceA, voiceA, voiceB, voiceA, voiceA] {
            audio.push(window)
            #expect(await voicesRead(pipeline, audio))
        }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 7 })
        #expect(await voicesRead(pipeline, audio))
        #expect(pipeline.segments.count == 3)
        #expect(pipeline.segments[safe: 2]?.speakerClusterID == a)
    }

    /// Every pushed chunk has been taken and no voice is still being read, so
    /// what the voices change has happened. A fixed pause guessed at this and
    /// lost on a loaded machine.
    private func voicesRead(_ pipeline: CaptionPipeline, _ audio: FakeAudioCapturer) async -> Bool {
        await eventually { pipeline.stats.audioChunksReceived == audio.chunksPushed && !pipeline.isReadingVoice }
    }

    private func startLine(_ pipeline: CaptionPipeline, _ engine: FakeEngine, _ audio: FakeAudioCapturer, text: String, voice: [Float]) async -> UUID {
        let id = UUID()
        engine.emit(token(id, text))
        #expect(await eventually { pipeline.segments.last?.text == text })
        audio.push(voice)
        #expect(await eventually { pipeline.segments.last?.speakerClusterID != nil })
        return id
    }

    @Test("a revised sentence after a split does not put the first person's words in the second line")
    func revisedSentenceKeepsWordsOnce() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "how are", voice: voiceA)
        engine.emit(token(id, "how are fine thanks"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.map(\.text) == ["how are", "fine thanks"])
        engine.emit(token(id, "Who are fine thanks a lot", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["Who are", "fine thanks a lot"])
    }

    @Test("a sentence the engine rewrites from the start is not shown twice after a split")
    func rewrittenSentenceNotShownTwice() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "i scream", voice: voiceA)
        engine.emit(token(id, "i scream is cold today"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.map(\.text) == ["i scream", "is cold today"])
        engine.emit(token(id, "Ice cream is cold today, yes it is.", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["Ice cream", "is cold today, yes it is."])
    }

    private func knownSecondPerson(_ pipeline: CaptionPipeline, _ engine: FakeEngine, _ audio: FakeAudioCapturer) async -> (a: Int?, b: Int?) {
        let hello = await startLine(pipeline, engine, audio, text: "hello", voice: voiceA)
        let a = pipeline.segments.first?.speakerClusterID
        engine.emit(token(hello, "hello", final: true))
        #expect(await eventually { pipeline.segments[safe: 0]?.isCommitted == true })
        let reply = await startLine(pipeline, engine, audio, text: "hi", voice: voiceB)
        let b = pipeline.segments[safe: 1]?.speakerClusterID
        engine.emit(token(reply, "hi", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })
        return (a, b)
    }

    @Test("a reply shorter than one window, known voice, mixed with the end of the question, still gets its own line")
    func quickReplyInsideOneWindow() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let (a, b) = await knownSecondPerson(pipeline, engine, audio)
        #expect(a != b)
        let id = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        engine.emit(token(id, "how are you yes sure"))
        audio.push(Array(voiceA.prefix(7_000)) + Array(voiceB.prefix(17_000)))
        audio.push([Float](repeating: 0, count: 8_000))
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 5 })
        #expect(await voicesRead(pipeline, audio))
        #expect(pipeline.segments.count == 3)
        engine.emit(token(id, "How are you? Yes, sure.", final: true))
        #expect(await eventually { pipeline.segments.last?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["hello", "hi", "How are you?", "Yes, sure."])
        #expect(pipeline.segments[safe: 2]?.speakerClusterID == a)
        #expect(pipeline.segments[safe: 3]?.speakerClusterID == b)
    }

    @Test("a reply of one window of the second voice ending the line is split off when the engine finishes it")
    func quickReplyOneWholeWindow() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let (a, b) = await knownSecondPerson(pipeline, engine, audio)
        let id = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        engine.emit(token(id, "how are you yes sure"))
        audio.push(Array(voiceB.prefix(12_000)) + [Float](repeating: 0, count: 12_000))
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 5 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "How are you? Yes, sure.", final: true))
        #expect(await eventually { pipeline.segments.last?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["hello", "hi", "How are you?", "Yes, sure."])
        #expect(pipeline.segments[safe: 2]?.speakerClusterID == a)
        #expect(pipeline.segments[safe: 3]?.speakerClusterID == b)
    }

    @Test("a stray window of another voice right before the engine finishes a line with no words in it changes nothing")
    func strayWindowWithNoWordsBeforeFinal() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let (a, _) = await knownSecondPerson(pipeline, engine, audio)
        let id = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        audio.push(voiceB)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 5 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "How are you?", final: true))
        #expect(await eventually { pipeline.segments.last?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["hello", "hi", "How are you?"])
        #expect(pipeline.segments[safe: 2]?.speakerClusterID == a)
    }

    @Test("one person talking keeps their lines and ids exactly")
    func onePersonUnchanged() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let first = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        engine.emit(token(first, "how are you today my friend"))
        audio.push(voiceA)
        audio.push(voiceA)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 4.5 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(first, "How are you today, my friend?", final: true))
        #expect(await eventually { pipeline.segments[safe: 0]?.isCommitted == true })
        let second = await startLine(pipeline, engine, audio, text: "I am here", voice: voiceA)
        engine.emit(token(second, "I am here", final: true))
        #expect(await eventually { pipeline.segments.last?.isCommitted == true })
        #expect(pipeline.segments.map(\.id) == [first, second])
        #expect(pipeline.segments.map(\.text) == ["How are you today, my friend?", "I am here"])
        #expect(Set(pipeline.segments.map(\.speakerClusterID)).count == 1)
    }

    @Test("one window of a very different sound in the middle of a line does not split it or open a speaker for good")
    func loneNewSoundDoesNotSplit() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "this is a sentence", voice: voiceA)
        let a = pipeline.segments.last?.speakerClusterID
        engine.emit(token(id, "this is a sentence that goes on"))
        audio.push([Float](repeating: 0.25, count: 24_000))
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 3 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "this is a sentence that goes on and on"))
        audio.push(voiceA)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 4.5 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "This is a sentence that goes on and on.", final: true))
        #expect(await eventually { pipeline.segments.last?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["This is a sentence that goes on and on."])
        #expect(pipeline.segments[safe: 0]?.speakerClusterID == a)
    }

    @Test("a short reply that fills only part of a window still names its own line after the person stops")
    func shortReplyLineGetsItsVoice() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let (_, b) = await knownSecondPerson(pipeline, engine, audio)
        let id = UUID()
        engine.emit(token(id, "yes sure"))
        #expect(await eventually { pipeline.segments.count == 3 })
        audio.push(Array(voiceB.prefix(12_800)))
        audio.push([Float](repeating: 0, count: 8_000))
        #expect(await eventually { pipeline.segments.last?.speakerClusterID == b })
        engine.emit(token(id, "Yes, sure.", final: true))
        #expect(await eventually { pipeline.segments.last?.isCommitted == true })
        #expect(pipeline.segments.last?.speakerClusterID == b)
    }

    @Test("a word fix that adds a word to the first line does not eat a word of the second")
    func fixAddingAWordKeepsTheCutRight() async {
        var settings = AppSettings.default
        settings.wordFixes = [WordFix(heard: "cannot", written: "can not")]
        let (pipeline, engine, audio) = await start(settings: settings)
        defer { pipeline.stop() }
        let id = UUID()
        engine.emit(token(id, "I cannot go"))
        #expect(await eventually { pipeline.segments.last?.text == "I can not go" })
        audio.push(voiceA)
        #expect(await eventually { pipeline.segments.last?.speakerClusterID != nil })
        engine.emit(token(id, "I cannot go but he said yes"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.map(\.text) == ["I can not go", "but he said yes"])
        engine.emit(token(id, "I cannot go but he said yes please", final: true))
        #expect(await eventually { pipeline.segments.last?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["I can not go", "but he said yes please"])
    }

    @Test("a confirmed change waits for the engine's words and still splits when they come")
    func confirmedChangeWaitsForWords() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        let a = pipeline.segments.last?.speakerClusterID
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 4.5 })
        #expect(await voicesRead(pipeline, audio))
        #expect(pipeline.segments.count == 1)
        #expect(pipeline.segments[safe: 0]?.speakerClusterID == a)
        engine.emit(token(id, "how are you fine thanks"))
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.map(\.text) == ["how are you", "fine thanks"])
        #expect(pipeline.segments[safe: 0]?.speakerClusterID == a)
        #expect(await eventually { pipeline.segments[safe: 1]?.speakerClusterID != nil })
        #expect(pipeline.segments[safe: 1]?.speakerClusterID != a)
    }

    @Test("a confirmed change whose words never come leaves the line with the voice heard most")
    func confirmedChangeWithoutWords() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        let a = pipeline.segments.last?.speakerClusterID
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 4.5 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "How are you?", final: true))
        #expect(await eventually { pipeline.segments.last?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["How are you?"])
        #expect(pipeline.segments[safe: 0]?.speakerClusterID != a)
    }

    @Test("a line the engine went quiet on still splits when the second voice is heard and the words come")
    func provisionallyFinishedLineStillSplits() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "how are", voice: voiceA)
        let a = pipeline.segments.last?.speakerClusterID
        pipeline.commitStaleSegments(now: 1_000 + CaptionStabilizer.defaultSilenceCommitThreshold + 0.5)
        #expect(pipeline.segments[safe: 0]?.isCommitted == true)
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 4.5 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "how are fine thanks"))
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.map(\.text) == ["how are", "fine thanks"])
        #expect(pipeline.segments[safe: 0]?.speakerClusterID == a)
        engine.emit(token(id, "How are fine thanks a lot", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["How are", "fine thanks a lot"])
    }

    @Test("a final that brings the first words past a confirmed boundary still splits the line")
    func finalBringsTheWords() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        let a = pipeline.segments.last?.speakerClusterID
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 4.5 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "How are you? Fine thanks.", final: true))
        #expect(await eventually { pipeline.segments.last?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["How are you?", "Fine thanks."])
        #expect(pipeline.segments[safe: 0]?.speakerClusterID == a)
        #expect(pipeline.segments[safe: 1]?.speakerClusterID != a)
    }

    @Test("a doubtful window between two windows of another voice breaks the run")
    func doubtfulWindowBreaksTheRun() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let (a, _) = await knownSecondPerson(pipeline, engine, audio)
        let id = await startLine(pipeline, engine, audio, text: "this is a sentence", voice: voiceA)
        engine.emit(token(id, "this is a sentence that goes on"))
        audio.push(voiceB)
        engine.emit(token(id, "this is a sentence that goes on and on"))
        audio.push([Float](repeating: 0.3, count: 24_000))
        engine.emit(token(id, "this is a sentence that goes on and on and on"))
        audio.push(voiceB)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 7.5 })
        #expect(await voicesRead(pipeline, audio))
        #expect(pipeline.segments.count == 3)
        #expect(pipeline.segments[safe: 2]?.speakerClusterID == a)
    }

    @Test("a doubtful window the voices match only loosely does not count as a second window of that voice")
    func doubtfulWindowOfAKnownVoiceIsNotAMatch() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let (a, _) = await knownSecondPerson(pipeline, engine, audio)
        let id = await startLine(pipeline, engine, audio, text: "this is a sentence", voice: voiceA)
        engine.emit(token(id, "this is a sentence that goes on"))
        audio.push(voiceB)
        engine.emit(token(id, "this is a sentence that goes on and on"))
        audio.push([Float](repeating: 0.35, count: 24_000))
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 6 })
        #expect(await voicesRead(pipeline, audio))
        #expect(pipeline.segments.count == 3)
        #expect(pipeline.segments[safe: 2]?.speakerClusterID == a)
    }

    @Test("a revised word count in the first part (can not / cannot) keeps the second person's first words")
    func joinedWordsInTheFirstPart() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "can not", voice: voiceA)
        engine.emit(token(id, "can not go tomorrow"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 2 })
        engine.emit(token(id, "Cannot go tomorrow", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["Cannot", "go tomorrow"])
    }

    @Test("a window embedded after its line was split does not relabel the first part")
    func lateWindowAfterSplit() async {
        let audio = FakeAudioCapturer()
        let engine = FakeEngine()
        let embedder = GatedEmbedder()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: embedder, recovery: .disabled, audioWatchdog: .disabled, now: { 1_000 })
        await pipeline.start(settings: .default)
        for _ in 0..<3 { embedder.release() }
        let id = UUID()
        engine.emit(token(id, "how are you"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push(voiceA)
        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })
        let a = pipeline.segments.first?.speakerClusterID
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 4.5 })
        #expect(await voicesRead(pipeline, audio))
        audio.push(voiceB)
        #expect(await eventually { embedder.callsStarted == 4 })
        engine.emit(token(id, "how are you fine thanks"))
        #expect(await eventually { pipeline.segments.count == 2 })
        embedder.release()
        #expect(await voicesRead(pipeline, audio))
        #expect(pipeline.segments[safe: 0]?.speakerClusterID == a)
        pipeline.stop()
        embedder.expectNoHoldTimedOut()
    }

    @Test("a rewritten final that drops one of the spoken words does not take the second person's first word")
    func finalDroppingASpokenWord() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "we will see you soon", voice: voiceA)
        engine.emit(token(id, "we will see you soon ok bye"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 2 })
        engine.emit(token(id, "We see soon ok bye now", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["We see soon", "ok bye now"])
    }

    @Test("a rewrite of the first speaker's words does not swallow the whole second reply")
    func rewriteDoesNotSwallowTheReply() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "we should go and get food", voice: voiceA)
        engine.emit(token(id, "we should go and get food ok thanks"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 2 })
        engine.emit(token(id, "we go get get water", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })
        #expect(pipeline.segments[safe: 1]?.text == "water")
    }

    @Test("a final much shorter than the words already said does not stop the captions")
    func finalShorterThanSpokenWords() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "one two three four five", voice: voiceA)
        engine.emit(token(id, "one two three four five six seven"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 2 })
        engine.emit(token(id, "Hello", final: true))
        #expect(await eventually { pipeline.segments.count == 1 && pipeline.segments.first?.isSettled == true })
        #expect(pipeline.segments.map(\.text) == ["Hello"])
    }

    @Test("a line whose words were cleared from the screen is not split afterwards")
    func clearedSuccessorIsNotSplit() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        engine.emit(token(id, "how are you fine thanks"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 2 })
        pipeline.clearTranscript()
        engine.emit(token(id, "how are you fine thanks and then"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push(voiceA)
        audio.push(voiceA)
        engine.emit(token(id, "how are you fine thanks and then some more words"))
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 7 })
        #expect(await voicesRead(pipeline, audio))
        #expect(pipeline.segments.count == 1)
    }

    @Test("a revision before the cut moves the cut with it")
    func revisionBeforeTheCut() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "can not", voice: voiceA)
        engine.emit(token(id, "cannot go"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 4.5 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "cannot go tomorrow"))
        #expect(await eventually { pipeline.segments[safe: 1]?.text == "go tomorrow" })
        #expect(pipeline.segments.map(\.text) == ["cannot", "go tomorrow"])
    }

    @Test("a keyword on the second person's part moves its highlight and does not alert again")
    func keywordFollowsTheSplit() async throws {
        var settings = AppSettings.default
        settings.languageCode = "en"
        settings.keywordAlerts = [KeywordAlert(phrase: "medicine")]
        let (pipeline, engine, audio) = await start(settings: settings)
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        engine.emit(token(id, "how are you take medicine"))
        #expect(await eventually { pipeline.keywordHits.count == 1 })
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.map(\.text) == ["how are you", "take medicine"])
        let kept = try #require(pipeline.segments[safe: 0]?.id)
        let rest = try #require(pipeline.segments[safe: 1]?.id)
        #expect(!pipeline.keywordHitSegmentIDs.contains(kept))
        #expect(pipeline.keywordHitSegmentIDs.contains(rest))
        engine.emit(token(id, "how are you take medicine now"))
        #expect(await eventually { pipeline.segments[safe: 1]?.text == "take medicine now" })
        #expect(pipeline.keywordHits.count == 1)
    }

    @Test("a keyword that arrives with the words that complete a waiting split is read on the lines after the split")
    func keywordScanAfterRetriedSplit() async throws {
        var settings = AppSettings.default
        settings.languageCode = "en"
        settings.keywordAlerts = [KeywordAlert(phrase: "medicine")]
        let (pipeline, engine, audio) = await start(settings: settings)
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 4.5 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "how are you take medicine now"))
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(await eventually { pipeline.keywordHits.count == 1 })
        #expect(pipeline.keywordHits.first?.segmentID == pipeline.segments[safe: 1]?.id)
        let kept = try #require(pipeline.segments[safe: 0]?.id)
        let rest = try #require(pipeline.segments[safe: 1]?.id)
        #expect(!pipeline.keywordHitSegmentIDs.contains(kept))
        #expect(pipeline.keywordHitSegmentIDs.contains(rest))
    }

    @Test("a different known voice starting a new run moves the cut to its own start")
    func newRunMovesTheBoundary() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        _ = await knownSecondPerson(pipeline, engine, audio)
        let third = await startLine(pipeline, engine, audio, text: "ok", voice: [Float](repeating: 0.25, count: 24_000))
        engine.emit(token(third, "ok", final: true))
        #expect(await eventually { pipeline.segments[safe: 2]?.isCommitted == true })
        let id = await startLine(pipeline, engine, audio, text: "this is a sentence", voice: voiceA)
        engine.emit(token(id, "this is a sentence that goes on"))
        audio.push(voiceB)
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "this is a sentence that goes on and on"))
        audio.push([Float](repeating: 0.25, count: 24_000))
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "this is a sentence that goes on and on now yes"))
        audio.push([Float](repeating: 0.25, count: 24_000))
        #expect(await eventually { pipeline.segments.count == 5 })
        #expect(pipeline.segments[safe: 3]?.text == "this is a sentence that goes on")
        #expect(pipeline.segments[safe: 4]?.text == "and on now yes")
    }

    @Test("the first part of a split line keeps the speaker the screen shows, not an older one")
    func keptPartKeepsTheShownSpeaker() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let (a, _) = await knownSecondPerson(pipeline, engine, audio)
        let id = UUID()
        engine.emit(TranscriptToken(utteranceID: id, text: "how are you", isFinal: false, timestamp: 1_000, speakerClusterID: 7))
        #expect(await eventually { pipeline.segments.count == 3 })
        audio.push(voiceA)
        #expect(await eventually { pipeline.segments[safe: 2]?.speakerClusterID == a })
        engine.emit(token(id, "how are you fine thanks"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 4 })
        #expect(pipeline.segments[safe: 2]?.speakerClusterID == a)
        #expect(pipeline.segments[safe: 3]?.speakerClusterID != a)
    }

    @Test("a window of a third voice while a change waits for words does not replace the voice stored for the new line")
    func thirdVoiceDuringAWait() async throws {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        _ = await knownSecondPerson(pipeline, engine, audio)
        let id = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        audio.push(voiceB)
        audio.push(voiceB)
        audio.push([Float](repeating: 0.25, count: 24_000))
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 9 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "how are you fine thanks"))
        #expect(await eventually { pipeline.segments.count == 4 })
        let fourth = try #require(pipeline.segments[safe: 3])
        let heard = pipeline.nameSpeaker(of: fourth, name: "Dana", onlyThisLine: true)
        #expect(heard == [0, 1, 0])
    }
}
