import Foundation
import Testing
@testable import OzenKit

/// The recognizer still owes the words when hiding is switched off, the
/// voice is deleted, captions are cleared or a call comes in.
@Suite("A hidden reader's speech that has no caption yet", .serialized)
@MainActor
struct HiddenVoiceUncaptionedTests {
    enum Edit: CaseIterable, Sendable { case unhide, delete }
    enum Break: CaseIterable, Sendable { case clear, call }

    private static let words = "Dana is coming tomorrow"
    private static let reply = "Yes Dana"

    @Test("Room noise in a short pause does not undo two matches in a row", arguments: [true, false], Edit.allCases)
    func noisyPause(timed: Bool, edit: Edit) async throws {
        // Recognizers end a line after 0.7 s of quiet, so this is one line.
        for pause in [2, 5] {
            let room = Room("timed \(timed), \(edit), pause \(pause)", timed: timed)
            defer { room.pipeline.stop() }
            await room.start()
            let first = try await room.talk(0.5, 24_000)
            try await room.quiet(pause, noisy: true)
            let last = try await room.talk(0.5, 24_000)
            room.make(edit)
            try await room.quiet(8, noisy: true)
            try await room.write(Self.words, first.lowerBound..<last.upperBound)
            room.expect([])
            try await room.answer(Self.reply)
            room.finish([Self.reply])
        }
    }

    @Test("A guest's short answer between two matches still appears", arguments: Edit.allCases)
    func answerBetweenMatches(edit: Edit) async throws {
        let room = Room("\(edit)", timed: true)
        defer { room.pipeline.stop() }
        await room.start()
        let first = try await room.talk(0.5, 24_000)
        try await room.quiet(8)
        let answer = try await room.talk(-0.5, 4_800)
        try await room.quiet(13)
        let last = try await room.talk(0.5, 24_000)
        room.make(edit)
        try await room.quiet(8)
        try await room.write(Self.words, first)
        try await room.write(Self.reply, answer)
        try await room.write("Dana will bring the cake", last)
        room.finish([Self.reply])
    }

    @Test("A backup cannot caption the unchecked end of the reader's sentence",
          arguments: Edit.allCases, [true, false])
    func backup(edit: Edit, heardFirst: Bool) async throws {
        for noisy in [false, true] {
            let room = Room("\(edit), backup heard it first \(heardFirst), noisy \(noisy)", timed: true, home: true)
            defer { room.pipeline.stop() }
            await room.start()
            _ = try await room.talk(0.5, 24_000)
            try await room.quiet(2, noisy: noisy)
            _ = try await room.talk(0.5, 24_000)
            // Too short to have been checked when the edit comes.
            _ = try await room.talk(0.5, 8_000)
            if !heardFirst { room.make(edit) }
            try await room.loseHome()
            if heardFirst { room.make(edit) }
            try await room.quiet(8, noisy: noisy)
            try await room.writeAllHeard(Self.words)
            room.expect([])
            try await room.answer(Self.reply)
            room.finish([Self.reply])
        }
    }

    @Test("A backup still captions a guest's quick answer to the reader", arguments: Edit.allCases)
    func quickAnswerInReplay(edit: Edit) async throws {
        for pause in [1, 4] {
            let room = Room("\(edit), pause \(pause)", timed: true, home: true)
            defer { room.pipeline.stop() }
            await room.start()
            _ = try await room.talk(0.5, 48_000)
            try await room.quiet(pause)
            _ = try await room.talk(-0.5, 4_800)
            room.make(edit)
            try await room.loseHome()
            try await room.quiet(8)
            try await room.writeAllHeard(Self.reply)
            room.finish([Self.reply])
        }
    }

    @Test("A guest's own caption right after the reader still appears", arguments: Edit.allCases, [0, 1, 2])
    func quickAnswer(edit: Edit, pause: Int) async throws {
        for (windows, length) in [(2, 4_800), (2, 8_000), (1, 8_000)] {
            for noisy in [false, true] {
                let room = Room("\(edit), pause \(pause), windows \(windows), answer \(length), noisy \(noisy)", timed: true)
                defer { room.pipeline.stop() }
                await room.start()
                let read = try await room.talk(0.5, 24_000, times: windows)
                try await room.quiet(pause, noisy: noisy)
                let answer = try await room.talk(-0.5, length)
                room.make(edit)
                try await room.quiet(8, noisy: noisy)
                try await room.write(Self.words, read)
                try await room.write(Self.reply, answer)
                room.finish([Self.reply])
            }
        }
    }

    @Test("A short sentence stays private while its last voice check is waiting", arguments: [true, false], [true, false])
    func shortSentence(timed: Bool, preview: Bool) async throws {
        for edit in Edit.allCases {
            for guest in [false, true] {
                let room = Room("\(edit), timed \(timed), preview \(preview), guest \(guest)", timed: timed)
                defer { room.pipeline.stop() }
                await room.start()
                let level: Float = guest ? -0.5 : 0.5
                let id = UUID()
                _ = try await room.talk(level, 24_000)
                if preview { try await room.write("Dana is", 0..<24_000, id: id, final: false) }
                _ = try await room.talk(level, 8_000)
                room.make(edit)
                if !guest { room.expect([]) }
                try await room.quiet(8)
                try await room.write(Self.words, 0..<32_000, id: id)
                room.wait()
                let earlier = guest ? [Self.words] : []
                room.expect(earlier)
                try await room.answer(Self.reply)
                room.wait()
                room.finish(earlier + [Self.reply], drafts: guest ? ["Dana is"] : [])
            }
        }
    }

    @Test("Clearing captions or a call keeps the reader's match", arguments: Break.allCases, [true, false])
    func matchBeforeBreak(at boundary: Break, timed: Bool) async throws {
        for edit in [nil] + Edit.allCases.map(Optional.some) {
            for guest in [false, true] {
                let room = Room("\(boundary), timed \(timed), then \(String(describing: edit)), guest \(guest)", timed: timed)
                defer { room.pipeline.stop() }
                await room.start()
                let speech = try await room.talk(guest ? -0.5 : 0.5, 24_000, times: 2)
                room.interrupt(boundary)
                if let edit { room.make(edit) }
                try await room.quiet(8)
                try await room.write(Self.words, speech)
                room.wait()
                let earlier = guest ? [Self.words] : []
                room.expect(earlier)
                try await room.answer(Self.reply)
                room.wait()
                room.finish(earlier + [Self.reply])
            }
        }
    }

    @Test("The reader's words cannot join a guest's open line after Clear or a call", arguments: Break.allCases, [true, false])
    func openLine(at boundary: Break, timed: Bool) async throws {
        let question = "When is Dana coming to see us"
        for edit in [nil] + Edit.allCases.map(Optional.some) {
            for guest in [false, true] {
                let room = Room("\(boundary), timed \(timed), then \(String(describing: edit)), guest \(guest)", timed: timed)
                defer { room.pipeline.stop() }
                await room.start()
                let id = UUID()
                let asked = try await room.talk(-0.5, 24_000, times: 2)
                try await room.write(question, asked, id: id, final: false)
                room.wait()
                room.expect([question])
                let next = try await room.talk(guest ? -0.5 : 0.5, 24_000, times: 2)
                room.interrupt(boundary)
                if let edit { room.make(edit) }
                try await room.quiet(8)
                try await room.write("\(question) \(Self.words)", asked.lowerBound..<next.upperBound, id: id)
                room.wait()
                let whole = [question, Self.words].dropFirst(boundary == .clear ? 1 : 0).dropLast(guest ? 0 : 1)
                let line = whole.isEmpty ? [] : [whole.joined(separator: " ")]
                room.expect(line)
                try await room.answer(Self.reply)
                room.wait()
                room.finish(line + [Self.reply], drafts: [question], counted: false)
            }
        }
    }

    @Test("A weak window between two clear ones still belongs to the reader", arguments: Edit.allCases, [true, false])
    func mixedMatch(edit: Edit, preview: Bool) async throws {
        for guest in [false, true] {
            let scores: [Float] = [0.676, 0.345, guest ? 0.25 : 0.627]
            let room = Room("\(edit), preview \(preview), guest \(guest)", timed: true, scores: scores)
            defer { room.pipeline.stop() }
            await room.start()
            for score in scores { _ = try await room.talk(score, 24_000) }
            let id = UUID()
            if preview { try await room.write("Dana is", 0..<72_000, id: id, final: false) }
            room.make(edit)
            try await room.quiet(8)
            if !guest { room.expect([]) }
            try await room.write(Self.words, 0..<72_000, id: id)
            room.expect(guest ? [Self.words] : [])
            try await room.answer(Self.reply)
            room.finish((guest ? [Self.words] : []) + [Self.reply], drafts: guest ? ["Dana is"] : [])
        }
    }

    enum Extra: CaseIterable, Sendable { case none, beforeEdit, afterEdit }

    @Test("A weak window stays with its reader when another person is still hidden", arguments: Edit.allCases, Extra.allCases)
    func oneOfTwoReaders(edit: Edit, extra: Extra) async throws {
        for guest in [false, true] {
            let scores: [Float] = [0.676, 0.345, guest ? 0.25 : 0.627]
            let room = Room("\(edit), extra \(extra), guest \(guest)", timed: true, another: true, scores: scores)
            defer { room.pipeline.stop() }
            await room.start()
            for score in scores { _ = try await room.talk(score, 24_000) }
            let id = UUID()
            try await room.write("Dana is", 0..<72_000, id: id, final: false)
            if extra == .beforeEdit { _ = try await room.talk(scores[2], 24_000) }
            room.make(edit)
            if extra == .afterEdit { _ = try await room.talk(scores[2], 24_000) }
            try await room.quiet(8)
            if !guest { room.expect([]) }
            try await room.write(Self.words, 0..<(extra == .none ? 72_000 : 96_000), id: id)
            room.wait()
            let earlier = guest ? [Self.words] : []
            room.expect(earlier)
            try await room.answer(Self.reply)
            room.wait()
            room.finish(earlier + [Self.reply], drafts: guest ? ["Dana is"] : [])
        }
    }

    @Test("A caption that is behind the reader stays private too", arguments: Edit.allCases, [true, false])
    func captionBehindReader(edit: Edit, weak: Bool) async throws {
        for another in [false, true] {
            for guest in [false, true] {
                let scores: [Float] = weak ? [0.676, 0.345, guest ? 0.25 : 0.627] : Array(repeating: guest ? -0.5 : 0.5, count: 2)
                let room = Room("\(edit), weak \(weak), another \(another), guest \(guest)",
                                timed: true, another: another, scores: weak ? scores : nil)
                defer { room.pipeline.stop() }
                await room.start()
                for score in scores.dropLast() { _ = try await room.talk(score, 24_000) }
                let id = UUID(), whole = scores.count * 24_000
                try await room.write("Dana is", 0..<(whole - 24_000), id: id, final: false)
                _ = try await room.talk(scores.last!, 24_000)
                room.make(edit)
                try await room.quiet(8)
                if !guest { room.expect([]) }
                try await room.write(Self.words, 0..<whole, id: id)
                room.wait()
                let earlier = guest ? [Self.words] : []
                room.expect(earlier)
                try await room.answer(Self.reply)
                room.wait()
                room.finish(earlier + [Self.reply], drafts: guest ? ["Dana is"] : [])
            }
        }
    }

    /// `Tests/Fixtures/logic/hidden-voice-merged-lines.json` says what each
    /// step means. The Android test reads the same cases.
    private struct Merged: Decodable {
        struct Case: Decodable {
            struct Step: Decodable {
                let reader, guest, quiet: Double?
                let `as`, write, from, to, line: String?
                let edit, wait, draft, clear, call: Bool?
            }
            let note: String
            let timed: Bool
            let another: Bool?
            let steps: [Step]
            let shown: [String]
            let drafts: [String]?
        }
        let cases: [Case]
    }

    @Test("A guest's words are never lost with the reader's", arguments: Edit.allCases)
    func mergedLines(edit: Edit) async throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/logic/hidden-voice-merged-lines.json")
        let cases = try JSONDecoder().decode(Merged.self, from: Data(contentsOf: file)).cases
        #expect(cases.count >= 20)
        for item in cases {
            let room = Room("\(edit), timed \(item.timed): \(item.note)", timed: item.timed, another: item.another == true)
            defer { room.pipeline.stop() }
            await room.start()
            var speech: [String: Range<Int>] = [:], lines: [String: UUID] = [:]
            for step in item.steps {
                if let seconds = step.reader ?? step.guest {
                    let name = try #require(step.as)
                    speech[name] = try await room.talk(step.guest == nil ? 0.5 : -0.5, seconds: seconds)
                } else if let seconds = step.quiet {
                    try await room.quiet(Int((seconds * 10).rounded()))
                } else if let text = step.write {
                    let from = try #require(speech[step.from ?? ""])
                    let to = try #require(speech[step.to ?? step.from ?? ""])
                    let id = step.line.flatMap { lines[$0] } ?? UUID()
                    if let name = step.line { lines[name] = id }
                    try await room.write(text, from.lowerBound..<to.upperBound, id: id, final: step.draft != true)
                } else if step.edit == true {
                    room.make(edit)
                } else if step.clear == true || step.call == true {
                    room.interrupt(step.call == true ? .call : .clear)
                } else {
                    try #require(step.wait == true)
                    room.wait()
                }
            }
            room.wait()
            let onScreen = room.pipeline.segments.map(\.text)
            let shown = onScreen.joined(separator: " ") == item.shown.joined(separator: " ") ? onScreen : item.shown
            room.finish(shown, drafts: item.drafts ?? [], counted: item.drafts == nil)
        }
    }

    @Test("Nothing is held back when nobody was ever hidden", arguments: [true, false], Edit.allCases)
    func neverHidden(timed: Bool, edit: Edit) async throws {
        for boundary in [nil] + Break.allCases.map(Optional.some) {
            let room = Room("timed \(timed), \(edit), \(String(describing: boundary))", timed: timed, hidden: false)
            defer { room.pipeline.stop() }
            await room.start()
            let speech = try await room.talk(0.5, 24_000, times: 2)
            if let boundary { room.interrupt(boundary) }
            room.make(edit)
            try await room.quiet(8, noisy: true)
            try await room.write(Self.words, speech)
            room.expect([Self.words])
            try await room.answer(Self.reply)
            room.finish([Self.words, Self.reply])
        }
    }
}

@MainActor
private final class Room {
    let pipeline: CaptionPipeline
    private let scenario: Comment
    private let audio = FakeAudioCapturer()
    private let clock = TestClock()
    private let home = FakeEngine(kind: .homeServer)
    private let phone = FakeEngine(kind: .whisperKit)
    private let timed: Bool
    private var settings = AppSettings.default
    private var engine: FakeEngine
    /// Where the engine's first sample was on the microphone.
    private var origin = 0
    private var position = 0
    private var states: [[String]] = []
    private var alerts: [UUID] = []

    init(_ scenario: String, timed: Bool, home onHome: Bool = false, hidden: Bool = true, another: Bool = false, scores: [Float]? = nil) {
        self.scenario = Comment(rawValue: scenario)
        self.timed = timed
        engine = onHome ? home : phone
        phone.reportsSpeechPositions = timed
        let embedder: any SpeakerEmbedding = scores.map(ScoredVoice.init) ?? FakeEmbedder()
        pipeline = CaptionPipeline(
            audio: audio, engineFactory: { [home, phone] in $0.engine == .homeServer ? home : phone }, embedder: embedder,
            recovery: .disabled, audioWatchdog: .disabled, now: { [clock] in clock.now }
        )
        if onHome { settings.engine = .homeServer }
        let voice: [Float] = [1] + [Float](repeating: 0, count: scores == nil ? 2 : 511)
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: voice, hidden: hidden)]
        if another { settings.speakerProfiles.append(SpeakerProfile(name: "Pat", embedding: voice.reversed(), hidden: true)) }
        settings.keywordAlerts = [KeywordAlert(phrase: "Dana")]
    }

    func start() async {
        pipeline.onCaptionsChanged = { [weak self] in
            guard let self else { return }
            states.append(pipeline.segments.map(\.text))
        }
        pipeline.onKeywordHits = { [weak self] _, line in self?.alerts.append(line.id) }
        await pipeline.start(settings: settings)
    }

    private func hear(_ chunk: [Float], times: Int) async throws {
        let before = pipeline.stats.audioChunksReceived
        for _ in 0..<times { audio.push(chunk) }
        position += chunk.count * times
        try #require(await eventually {
            self.engine.samplesSeen.count == self.position - self.origin && !self.pipeline.isReadingVoice &&
                self.pipeline.stats.audioChunksReceived == before + times
        }, scenario)
    }

    func talk(_ level: Float, _ count: Int, times: Int = 1) async throws -> Range<Int> {
        let start = position
        try await hear(Array(repeating: level, count: count), times: times)
        return start..<position
    }

    /// In windows as long as a voice check, and what is left over.
    func talk(_ level: Float, seconds: Double) async throws -> Range<Int> {
        let count = Int((seconds * 16_000).rounded())
        let start = position
        if count >= 24_000 { _ = try await talk(level, 24_000, times: count / 24_000) }
        if count % 24_000 > 0 { _ = try await talk(level, count % 24_000) }
        return start..<position
    }

    /// The noise has the odd louder sample every real microphone has. It is
    /// below zero because the fake voice model takes the rest for the reader.
    func quiet(_ chunks: Int, noisy: Bool = false) async throws {
        try await hear((0..<1_600).map { !noisy ? 0 : $0 % 10 == 0 ? -0.002 : -0.0003 }, times: chunks)
    }

    func make(_ edit: HiddenVoiceUncaptionedTests.Edit) {
        if edit == .delete {
            settings.speakerProfiles.removeFirst()
            pipeline.forgetSpeakerName("Reader")
        } else {
            settings.speakerProfiles[0].hidden = false
        }
        pipeline.setSpeakerProfiles(settings.speakerProfiles)
    }

    func interrupt(_ boundary: HiddenVoiceUncaptionedTests.Break) {
        guard boundary == .call else {
            pipeline.clearTranscript()
            states.removeAll()
            alerts.removeAll()
            return
        }
        pipeline.systemInterruptionChanged(active: true)
        pipeline.systemInterruptionChanged(active: false)
    }

    func loseHome() async throws {
        home.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "gone"))
        try #require(await eventually { self.pipeline.isCoveringForCloud && self.pipeline.phase.isListening }, scenario)
        // The replay comes first, so this marks its end.
        let before = pipeline.stats.audioChunksReceived
        audio.push(Array(repeating: 0.0001, count: 1_600))
        position += 1_600
        try #require(await eventually {
            self.phone.samplesSeen.last == 0.0001 && !self.pipeline.isReadingVoice &&
                self.pipeline.stats.audioChunksReceived == before + 1
        }, scenario)
        engine = phone
        origin = position - phone.samplesSeen.count
    }

    /// Speech bounds as the phone's recognizer gives them: a line ends
    /// 0.3 s into the quiet after it.
    func write(_ text: String, _ speech: Range<Int>, id: UUID = UUID(), final: Bool = true) async throws {
        let before = pipeline.stats.tokensReceived
        engine.emit(TranscriptToken(
            utteranceID: id, text: text, isFinal: final, timestamp: clock.now,
            speechStartSample: timed ? speech.lowerBound - origin : nil,
            speechEndSample: timed ? min(speech.upperBound + 4_800, position) - origin : nil
        ))
        // A line with a second voice in it is read twice.
        try #require(await eventually { self.pipeline.stats.tokensReceived > before }, scenario)
    }

    /// One line over everything the backup was given. It has none to write
    /// if that was all silence.
    func writeAllHeard(_ text: String) async throws {
        let heard = phone.samplesSeen
        guard let first = heard.firstIndex(where: { abs($0) > 0.01 }),
              let last = heard.lastIndex(where: { abs($0) > 0.01 }) else { return }
        try await write(text, (origin + first)..<(origin + last + 1))
    }

    func answer(_ text: String) async throws {
        let speech = try await talk(-0.5, 4_800)
        try await quiet(8)
        try await write(text, speech)
    }

    func wait() {
        for _ in 0..<2 {
            clock.advance(HiddenVoice.longestWait + 0.1)
            pipeline.commitStaleSegments()
        }
    }

    func expect(_ texts: [String]) {
        #expect(pipeline.segments.map(\.text) == texts, scenario)
        #expect(alerts == mentions, scenario)
    }

    /// One alert for each time the name is on screen.
    private var mentions: [UUID] {
        pipeline.segments.flatMap { line in line.text.split(separator: " ").filter { $0 == "Dana" }.map { _ in line.id } }
    }

    func finish(_ texts: [String], drafts: [String] = [], counted: Bool = true) {
        expect(texts)
        pipeline.pause()
        #expect(states.allSatisfy { texts.starts(with: $0) || drafts.contains($0.last ?? "") }, "\(scenario): \(states)")
        #expect(pipeline.keywordHits.map(\.segmentID) == mentions, scenario)
        let record = TranscriptSessionRecord.make(
            from: pipeline.segments.filter { !pipeline.historyExcludedIDs.contains($0.id) },
            speakerName: { _ in nil }, id: UUID(), startedAt: 1_000, endedAt: 1_010,
            engine: .whisperKit, modelVariant: nil, inputName: nil
        )
        #expect(record.segments.map(\.text) == texts, scenario)
        if counted { #expect(pipeline.committedLineCount == texts.count, scenario) }
    }
}

/// Same speaker direction, shared voice features and independent noise. The
/// first sample of a window says how much it sounds like the saved voice.
private struct ScoredVoice: SpeakerEmbedding {
    let scores: [Float]
    var embeddingLength: Int? { 512 }

    func embed(samples: [Float], sampleRate: Double) -> [Float]? {
        var voice = [Float](repeating: 0, count: 512)
        guard let x = samples.first, let index = scores.firstIndex(of: x) else {
            voice[1] = 1
            return voice
        }
        let y: Float = index == 1 ? 0.45 : 0.50
        voice[0] = x
        voice[1] = y
        voice[index + 2] = (1 - x * x - y * y).squareRoot()
        return voice
    }
}
