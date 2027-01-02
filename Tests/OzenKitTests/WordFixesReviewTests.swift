import Dispatch
import Foundation
import Testing
@testable import OzenKit

@Suite("Word fixes: review follow-ups")
@MainActor
struct WordFixesReviewTests {
    private func fix(_ heard: String, _ written: String) -> WordFix { WordFix(heard: heard, written: written) }

    @Test("correcting a word an earlier fix wrote also moves that earlier fix")
    func correctingTheWrittenWord() {
        let list = WordFixes.adding(fix("Avi", "Avy"), to: [fix("aval", "Avi"), fix("x", "y")])
        #expect(list == [fix("Avi", "Avy"), fix("aval", "Avy"), fix("x", "y")])
        #expect(WordFixes.adding(fix("q", "r"), to: [fix("aval", "Avi")]) == [fix("q", "r"), fix("aval", "Avi")])
    }

    @Test("a phrase with punctuation inside it is refused, one with punctuation at its ends is kept")
    func punctuationInsidePhrase() {
        #expect(WordFixes.normalized([fix("St. Mary", "Saint Mary")]).isEmpty)
        #expect(WordFixes.normalized([fix("bat, sheva", "Batsheva")]).isEmpty)
        #expect(WordFixes.normalized([fix("bat sheva", "Batsheva")]).count == 1)
        #expect(WordFixes.normalized([fix("bat sheva.", "Batsheva")]).count == 1)
        #expect(WordFixes.normalized([fix("St.", "Saint")]).count == 1)
    }

    @Test("Chinese words are fixed inside an unspaced sentence, once, without chaining")
    func chineseInsideSentence() {
        let list = [fix("奶奶", "外婆"), fix("外婆", "爷爷")]
        #expect(WordFixes.apply(list, to: "奶奶来了") == "外婆来了")
        #expect(WordFixes.apply(list, to: "我们去看奶奶吧，奶奶好") == "我们去看外婆吧，外婆好")
        #expect(WordFixes.apply(list, to: "爷爷来了") == "爷爷来了")
        #expect(WordFixes.apply([fix("医生", "大夫")], to: "doctor 医生 ok") == "doctor 大夫 ok")
    }

    @Test("one unreadable saved fix does not drop the readable ones")
    func lenientFixList() throws {
        let json = #"{"wordFixes":[{"heard":"aval"},{"heard":"bat","written":"Batia"},{"heard":"a","written":3}]}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.wordFixes == [fix("bat", "Batia")])
    }

    @Test("a saved fix cannot turn a repeated invented thanks into text the quiet-room guard lets through")
    func guardSeesTheHeardText() async {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.wordFixes = [fix("תודה", "Thanks")]
        await pipeline.start(settings: settings)
        for _ in 0..<4 {
            engine.emit(TranscriptToken(utteranceID: UUID(), text: "תודה.", isFinal: true, timestamp: 1))
        }
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "מה שלומך היום?", isFinal: true, timestamp: 3))
        #expect(await eventually { pipeline.segments.map(\.text) == ["Thanks.", "מה שלומך היום?"] })
    }

    @Test("a listed name that is also the word for singing shows each time it is called once it is listed mid-conversation")
    func listedSingingNameIsSomeone() async {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = []
        await pipeline.start(settings: settings)
        func call(_ text: String) { engine.emit(TranscriptToken(utteranceID: UUID(), text: text, isFinal: true, timestamp: 1, voicedChunks: 6)) }
        call("שירה, שירה!")
        call("מישהו בבית?")
        #expect(await eventually { pipeline.segments.map(\.text) == ["מישהו בבית?"] })
        await pipeline.setVocabulary(["שירה"])
        call("שירה, שירה!")
        call("שירה!")
        #expect(await eventually { pipeline.segments.map(\.text) == ["מישהו בבית?", "שירה, שירה!", "שירה!"] })
    }

    @Test("a listed name that is also the word for singing sets off its alert when it is called twice")
    func listedSingingNameAlerts() async {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "שירה")]
        await pipeline.start(settings: settings)
        let id = UUID()
        engine.emit(TranscriptToken(utteranceID: id, text: "שירה, שירה!", isFinal: true, timestamp: 1, voicedChunks: 6))
        #expect(await eventually { !pipeline.keywordHits.isEmpty })
        #expect(pipeline.keywordHits.first?.segmentID == id)
    }

    @Test("a saved fix that rewrites a clearly voiced repeated thanks keeps its voice count, so the line still shows")
    func fixKeepsTheVoiceCount() async {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled, now: { 1 })
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.wordFixes = [fix("תודה", "Thanks")]
        await pipeline.start(settings: settings)
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "תודה, תודה!", isFinal: true, timestamp: 1, voicedChunks: 5))
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "מה שלומך היום?", isFinal: true, timestamp: 2))
        #expect(await eventually { pipeline.segments.map(\.text) == ["Thanks, Thanks!", "מה שלומך היום?"] })
    }

    @Test("a hand correction reads the line as it is now, survives the engine's later text, and moves the keyword highlight")
    func handCorrection() async throws {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled, now: { 1_001 })
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "Avi")]
        await pipeline.start(settings: settings)
        let id = UUID()
        let open = UUID()
        engine.emit(TranscriptToken(utteranceID: id, text: "I saw aval", isFinal: false, timestamp: 1_000))
        engine.emit(TranscriptToken(utteranceID: open, text: "and aval again", isFinal: false, timestamp: 1_001))
        try #require(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.correctWord(inSegment: open, with: fix("aval", "Avi")) == nil)
        pipeline.commitStaleSegments(now: 1_000_000)
        #expect(pipeline.segments[0].isCommitted)
        #expect(!pipeline.keywordHitSegmentIDs.contains(id))
        #expect(pipeline.correctWord(inSegment: id, with: fix("aval", "Avi")) == "I saw Avi")
        #expect(pipeline.segments[0].text == "I saw Avi")
        #expect(pipeline.keywordHitSegmentIDs.contains(id))
        engine.emit(TranscriptToken(utteranceID: id, text: "I saw aval today", isFinal: true, timestamp: 1_002))
        #expect(await eventually { pipeline.segments[safe: 0]?.text == "I saw Avi today" })
    }

    @Test func tappedDosesSurviveRereading() async throws {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled, now: { 1_001 })
        defer { pipeline.stop() }
        await pipeline.start(settings: AppSettings.default)
        let id = UUID()
        engine.emit(TranscriptToken(utteranceID: id, text: "Take 2 then 2", isFinal: false, timestamp: 1_000))
        try #require(await eventually { pipeline.segments.count == 1 })
        pipeline.commitStaleSegments(now: 1_000_000)
        #expect(pipeline.correctWord(inSegment: id, with: WordFix(heard: "2", written: "1", picked: 3...3)) == "Take 2 then 1")
        #expect(pipeline.correctWord(inSegment: id, with: WordFix(heard: "2", written: "4", picked: 1...1)) == "Take 4 then 1")
        engine.emit(TranscriptToken(utteranceID: id, text: "Take 2 then 2 today", isFinal: true, timestamp: 1_002))
        #expect(await eventually { pipeline.segments[safe: 0]?.text == "Take 4 then 1 today" })
    }

    @Test func newestWordsAfterPause() async throws {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled, now: { 1_001 })
        defer { pipeline.stop() }
        await pipeline.start(settings: AppSettings.default)
        let id = UUID()
        engine.emit(TranscriptToken(utteranceID: id, text: "take 2 now", isFinal: false, timestamp: 1_000))
        try #require(await eventually { pipeline.segments.count == 1 })
        pipeline.commitStaleSegments(now: 1_000_000)
        let fix = WordFix(heard: "2", written: "5", picked: 1...1)
        #expect(pipeline.correctWord(inSegment: id, with: fix) == "take 5 now")
        let final = "do not take any now"
        engine.emit(TranscriptToken(utteranceID: id, text: final, isFinal: true, timestamp: 1_002))
        #expect(await eventually { pipeline.segments.first?.text == "do not take any now" })
        let lines = pipeline.segments
        let texts = ["do not take any now"]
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
    }

    @Test func nestedDoseLeavesTimeAlone() async throws {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled, now: { 1_001 })
        defer { pipeline.stop() }
        await pipeline.start(settings: AppSettings.default)
        let id = UUID()
        engine.emit(TranscriptToken(utteranceID: id, text: "take 2 now", isFinal: false, timestamp: 1_000))
        try #require(await eventually { pipeline.segments.count == 1 })
        pipeline.commitStaleSegments(now: 1_000_000)
        #expect(pipeline.correctWord(inSegment: id, with: WordFix(heard: "2", written: "5 mg", picked: 1...1)) == "take 5 mg now")
        #expect(pipeline.correctWord(inSegment: id, with: WordFix(heard: "5", written: "7", picked: 1...1)) == "take 7 mg now")
        engine.emit(TranscriptToken(utteranceID: id, text: "take 2 at 5 now", isFinal: true, timestamp: 1_002))
        #expect(await eventually { pipeline.segments[safe: 0]?.text == "take 2 at 5 now" })
    }

    @Test func tappedDosesMoveWithTheWords() async throws {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled, now: { 1_001 })
        defer { pipeline.stop() }
        await pipeline.start(settings: AppSettings.default)
        let id = UUID()
        engine.emit(TranscriptToken(utteranceID: id, text: "Take 2 then 2", isFinal: false, timestamp: 1_000))
        try #require(await eventually { pipeline.segments.count == 1 })
        pipeline.commitStaleSegments(now: 1_000_000)
        #expect(pipeline.correctWord(inSegment: id, with: WordFix(heard: "2", written: "1", picked: 3...3)) == "Take 2 then 1")
        #expect(pipeline.correctWord(inSegment: id, with: WordFix(heard: "2", written: "4", picked: 1...1)) == "Take 4 then 1")
        engine.emit(TranscriptToken(utteranceID: id, text: "Please Take 2 then 2 today", isFinal: true, timestamp: 1_002))
        #expect(await eventually { pipeline.segments[safe: 0]?.text == "Please Take 4 then 1 today" })
    }

    @Test("a second correction of the same word stays when the engine rewrites the line")
    func secondCorrectionOfSameWordStays() async throws {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled, now: { 1_001 })
        defer { pipeline.stop() }
        await pipeline.start(settings: AppSettings.default)
        let id = UUID()
        engine.emit(TranscriptToken(utteranceID: id, text: "I saw aval", isFinal: false, timestamp: 1_000))
        try #require(await eventually { pipeline.segments.count == 1 })
        pipeline.commitStaleSegments(now: 1_000_000)
        #expect(pipeline.correctWord(inSegment: id, with: fix("aval", "Avi")) == "I saw Avi")
        #expect(pipeline.correctWord(inSegment: id, with: fix("Avi", "Avy")) == "I saw Avy")
        engine.emit(TranscriptToken(utteranceID: id, text: "I saw aval today", isFinal: true, timestamp: 1_002))
        #expect(await eventually { pipeline.segments[safe: 0]?.text == "I saw Avy today" })
    }

    @Test("a hand correction of a word the line no longer has comes back nil, so it is not taken as done or kept for the line")
    func handCorrectionOfAWordNoLongerThere() async throws {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled, now: { 1_001 })
        defer { pipeline.stop() }
        await pipeline.start(settings: AppSettings.default)
        let id = UUID()
        engine.emit(TranscriptToken(utteranceID: id, text: "I saw aval", isFinal: false, timestamp: 1_000))
        try #require(await eventually { pipeline.segments.count == 1 })
        pipeline.commitStaleSegments(now: 1_000_000)
        #expect(pipeline.correctWord(inSegment: id, with: fix("aval", "Avi")) == "I saw Avi")
        #expect(pipeline.correctWord(inSegment: id, with: fix("aval", "Avital")) == nil)
        #expect(pipeline.segments[0].text == "I saw Avi")
        engine.emit(TranscriptToken(utteranceID: id, text: "I saw aval today", isFinal: true, timestamp: 1_002))
        #expect(await eventually { pipeline.segments[safe: 0]?.text == "I saw Avi today" })
    }

    @Test("a later fix for a word doesn't take over an earlier fix of the same word with a prefix letter")
    func laterFixKeepsEarlierPrefixedFix() async throws {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled, now: { 1_001 })
        defer { pipeline.stop() }
        await pipeline.start(settings: AppSettings.default)
        let id = UUID()
        engine.emit(TranscriptToken(utteranceID: id, text: "לנועה נועה", isFinal: false, timestamp: 1_000))
        try #require(await eventually { pipeline.segments.count == 1 })
        pipeline.commitStaleSegments(now: 1_000_000)
        #expect(pipeline.correctWord(inSegment: id, with: fix("לנועה", "לדנה")) == "לדנה נועה")
        #expect(pipeline.correctWord(inSegment: id, with: fix("נועה", "נעמי")) == "לדנה נעמי")
        engine.emit(TranscriptToken(utteranceID: id, text: "לנועה נועה היום", isFinal: true, timestamp: 1_002))
        #expect(await eventually { pipeline.segments[safe: 0]?.text == "לדנה נעמי היום" })
    }

    @Test("a text fix the disk refused on an old conversation is written by the next save, and reported until then")
    func refusedTextFixCatchesUp() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-wf-\(UUID())", isDirectory: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let writer = TranscriptHistoryWriter(store: store, queue: DispatchQueue(label: "test.textfix"))
        let line = UUID()
        let old = TranscriptSessionRecord(
            id: UUID(), startedAt: 100, endedAt: 200, engine: .whisperKit, modelVariant: nil, inputName: nil,
            segments: [SavedSegment(id: line, text: "I saw aval", speakerName: nil, speakerClusterID: nil, startTimestamp: 100, isCommitted: true)]
        )
        writer.saveNow(old)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        writer.replaceTextNow(sessionID: old.id, segmentID: line, text: "I saw Avi")
        #expect(writer.lastFailure != nil)

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        let other = TranscriptSessionRecord(
            id: UUID(), startedAt: 300, endedAt: nil, engine: .whisperKit, modelVariant: nil, inputName: nil,
            segments: [SavedSegment(id: UUID(), text: "hi", speakerName: nil, speakerClusterID: nil, startTimestamp: 300, isCommitted: true)]
        )
        writer.saveNow(other)
        #expect(store.load(id: old.id)?.segments.first?.text == "I saw Avi")
        #expect(writer.lastFailure == nil)
    }

    @Test("at the limit a fix may replace one with the same heard word but not add another")
    func limitAllowsReplacing() {
        let full = (1...WordFixes.maximumFixes).map { WordFix(heard: "heard\($0)", written: "written\($0)") }
        #expect(WordFixes.canAdd(WordFix(heard: "Heard5", written: "other"), to: full))
        #expect(!WordFixes.canAdd(WordFix(heard: "fresh", written: "other"), to: full))
        #expect(WordFixes.canAdd(WordFix(heard: "fresh", written: "other"), to: Array(full.dropFirst())))
        #expect(!WordFixes.canAdd(WordFix(heard: "", written: "other"), to: Array(full.dropFirst())))
        let replaced = WordFixes.adding(WordFix(heard: "heard5", written: "other"), to: full)
        #expect(replaced.count == WordFixes.maximumFixes)
        #expect(replaced.first == WordFix(heard: "heard5", written: "other"))
    }

    @Test("a fix longer than the limit cannot be added, so nothing is cut short when it is saved")
    func tooLongCannotBeAdded() {
        let longest = String(repeating: "a", count: WordFixes.maximumLength)
        #expect(WordFixes.canAdd(WordFix(heard: longest, written: String(repeating: "b", count: WordFixes.maximumLength)), to: []))
        #expect(!WordFixes.canAdd(WordFix(heard: longest + "b", written: "other"), to: []))
        #expect(!WordFixes.canAdd(WordFix(heard: "fresh", written: longest + "b"), to: []))
    }

    @Test("a doubtful word stays marked after a fix to capitals or after a prefix and a maqaf")
    func doubtStaysOnTheFixedWord() {
        let phone = [fix("אייפון", "iPhone")]
        let shown = WordFixes.apply(phone, to: "קניתי באייפון חדש")
        let marked = UncertainWords.ranges(in: shown, words: WordFixes.applyToUncertain(phone, text: "קניתי באייפון חדש", ["באייפון"]))
        #expect(marked.map { String(shown[$0]) } == ["ב\u{05BE}iPhone"])
        let plain = WordFixes.apply(phone, to: "אייפון חדש")
        #expect(UncertainWords.ranges(in: plain, words: WordFixes.applyToUncertain(phone, text: "אייפון חדש", ["אייפון"])).map { String(plain[$0]) } == ["iPhone"])
        #expect(WordFixes.applyToUncertain(phone, text: "שום דבר", ["~אייפון", "חדש"]) == ["~iphone", "חדש"])
        #expect(WordFixes.applyToUncertain([], text: "אייפון", ["~אייפון"]) == ["~אייפון"])
    }

    @Test("doubtful words follow a phrase fix, each to its own word")
    func doubtFollowsAPhraseFix() {
        let nyc = [fix("New York", "NYC")]
        let text = "I love New York and York"
        #expect(WordFixes.applyToUncertain(nyc, text: text, ["york"]) == ["nyc"])
        #expect(WordFixes.applyToUncertain(nyc, text: text, ["new", "york"]) == ["nyc"])
        #expect(WordFixes.applyToUncertain(nyc, text: text, ["york", "york"]) == ["nyc", "york"])
        #expect(WordFixes.applyToUncertain(nyc, text: text, ["love"]) == ["love"])
        let line = "I love New York"
        let shown = WordFixes.apply(nyc, to: line)
        #expect(UncertainWords.ranges(in: shown, words: WordFixes.applyToUncertain(nyc, text: line, ["york"])).map { String(shown[$0]) } == ["NYC"])
    }

    @Test
    func aSureCopyKeepsTheDoubtOnItsOwnCopy() {
        let nyc = [fix("New York", "NYC")]
        let line = "I love New York and York"
        let shown = WordFixes.apply(nyc, to: line)
        let marked = { (entries: [String]) in
            UncertainWords.ranges(in: shown, words: WordFixes.applyToUncertain(nyc, text: line, entries)).map { String(shown[$0]) }
        }
        #expect(marked(["~york", "york"]) == ["York"])
        #expect(marked(["york", "~york"]) == ["NYC"])
        let lala = [fix("la la", "lala")]
        let doubt = WordFixes.applyToUncertain(lala, text: "la la", ["~la", "la"])
        #expect(UncertainWords.ranges(in: "lala", words: doubt).count == 1)
    }
}
