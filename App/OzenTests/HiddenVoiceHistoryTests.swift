import Foundation
import Testing
@testable import Ozen
@testable import OzenKit

@Suite("History while a caption waits for voice identification")
@MainActor
struct HiddenVoiceHistoryTests {
    @Test func frozenWords() async throws {
        var reported = 0, lostStars = 0, starred = 0
        var changed = 0, leaked = 0, seed = 1453
        func draw(_ n: Int) -> Int {
            seed = seed * 48271 % 2147483647
            return seed % n
        }
        for turn in 0..<2000 {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = SettingsStore(fileURL: root.appendingPathComponent("settings.json"))
            let dir = root.appendingPathComponent("history", isDirectory: true)
            let history = TranscriptHistoryStore(directoryURL: dir)
            let replay = draw(10) == 0
            var settings = AppSettings.default
            settings.engine = replay ? .cloud : .whisperKit
            try store.save(settings)
            let cloud = FakeEngine(kind: .cloud), phone = FakeEngine(kind: .whisperKit)
            let now = Date().timeIntervalSince1970
            let (pipeline, audio, _) = makePipeline(engines: [.cloud: cloud, .whisperKit: phone], now: { now })
            let journal = SessionJournal(fileURL: root.appendingPathComponent("events"))
            let model = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history, journal: journal)
            await model.start()
            defer { pipeline.stop() }
            let id = UUID()
            func say(_ key: UUID, _ text: String, _ final: Bool = false) {
                pipeline.handle(token: token(key, text, final: final, at: now))
            }
            func hear(_ value: Float) async throws {
                let before = pipeline.stats.audioChunksReceived
                audio.push(Array(repeating: value, count: 24_000))
                try #require(await eventually { pipeline.stats.audioChunksReceived > before && !pipeline.isReadingVoice })
            }
            let finished = UUID()
            say(finished, "settled", true)
            if turn % 20 == 0 { say(UUID(), "also settled", true) }
            if replay {
                try await hear(0.2)
                say(id, "first")
                say(UUID(), "second")
            } else {
                say(id, "the PIN is")
                try await hear(0.5)
                say(id, "the PIN is okay")
                try await hear(-0.5)
                try await hear(-0.5)
            }
            let owner = try #require(model.savedConversationID(holdingLineAt: 0))
            let frozen = model.segments
            var expected = model.segments.map(\.text)
            model.saveHistory = false
            if turn % 2 == 0 { _ = pipeline.replaceText(ofSegment: finished, with: "private replacement") }
            if replay {
                cloud.endStream(throwing: EngineUnavailability(kind: .noInternet, detail: "gone"))
                try #require(await eventually { pipeline.isCoveringForCloud && pipeline.phase.isListening })
                try await hear(0.5)
                phone.emit(token(UUID(), "private replay", final: true, at: now + 2))
                try #require(await eventually { pipeline.segments.last?.text == "private replay" })
            } else {
                say(id, draw(2) == 0 ? "the PIN was private" : "the PIN was private okay", true)
            }
            try await hear(0.25)
            say(UUID(), "private speech", true)
            model.saveHistory = true
            if turn % 10 == 0 {
                model.markProblem(heldLine: turn % 20 == 0 ? model.segments.first : nil)
                if journal.entries().contains(where: { ProblemSnapshot.isCaptionLine($0.text) }) { reported += 1 }
                #expect(model.savedConversationID(holdingLineAt: 0) == owner)
            }
            let gone = frozen.first { old in !model.segments.contains { $0.id == old.id } }
            if let gone {
                try #require(model.toggleStarInHistory(sessionID: owner, segmentID: gone.id))
                starred += 1
            }
            if turn % 3 != 2 {
                let shown = model.segments.map(\.text)
                _ = model.applyWordFix(WordFix(heard: "settled", written: "fixed"), always: true, lineID: finished, sessionID: turn % 3 == 0 ? owner : nil)
                expected[0] = "fixed"
                #expect(model.segments.map(\.text) == shown)
                if turn % 20 == 0 && !replay {
                    try await hear(0.3)
                    say(UUID(), "now settled", true)
                    #expect(model.segments.last?.text == "now fixed")
                }
                #expect(model.applyWordFix(WordFix(heard: "private", written: "unsafe"), always: false, lineID: finished, sessionID: owner) == .lineChanged)
            }
            if draw(2) == 0 { model.toggleStar(try #require(model.segments.first)) }
            _ = model.nameSpeaker(of: try #require(model.segments.last), name: "Sam", onlyThisLine: true)
            model.waitForHistorySaves()
            if draw(2) == 0 { model.clearTranscript() }
            model.waitForHistorySaves()
            let reopened = TranscriptHistoryStore(directoryURL: dir)
            if turn % 5 == 0 {
                try reopened.replaceText(segmentID: finished, inSession: owner, with: "private after reopening")
            }
            if turn % 3 == 2 {
                _ = TranscriptHistoryWriter(store: reopened).fixTextNow(sessionID: owner, segmentID: finished, with: WordFix(heard: "settled", written: "fixed"))
                expected[0] = "fixed"
            }
            let record = try #require(reopened.load(id: owner))
            if let gone, !record.segments.contains(where: { $0.id == gone.id && $0.isStarred }) { lostStars += 1 }
            if record.segments.map(\.text) != expected { changed += 1 }
            if turn % 20 == 0 {
                let exported = try #require(TranscriptHistoryStore.exportAllText([record], utcOffsetAt: { _ in 0 }, marksUncertain: false))
                #expect(exported.contains("fixed") && !exported.contains("private"))
            }
            if reopened.listSummaries().contains(where: { file in
                reopened.load(id: file.id)?.segments.contains { $0.text.contains("private") } == true
            }) { leaked += 1 }
        }
        #expect(reported == 0)
        #expect(starred > 0)
        #expect(lostStars == 0)
        #expect(changed == 0)
        #expect(leaked == 0)
    }

    @Test("Turning History on before a guest is identified saves only the next line, even after reopening")
    func heldPrivateLineStaysOutOfHistory() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("settings.json")
        let directory = root.appendingPathComponent("history", isDirectory: true)
        let store = SettingsStore(fileURL: file)
        let history = TranscriptHistoryStore(directoryURL: directory)
        var settings = AppSettings.default
        settings.saveHistory = false
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        try store.save(settings)

        let clock = TestClock()
        clock.advance(Date().timeIntervalSince1970 - clock.now - 2)
        let (pipeline, audio, _) = makePipeline(now: { clock.now })
        let model = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history)
        await model.start()
        defer { if pipeline.phase != .idle { pipeline.stop() } }
        let privateID = UUID()
        let privateText = "This stays between us"
        let guest = [Float](repeating: -0.5, count: 24_000)
        pipeline.handle(token: TranscriptToken(
            utteranceID: privateID, text: privateText, isFinal: true, timestamp: clock.now,
            speechStartSample: 0, speechEndSample: guest.count
        ))
        try #require(!model.saveHistory && model.segments.isEmpty)
        clock.advance(1)
        model.saveHistory = true
        audio.push(guest)
        try #require(await eventually { model.segments.map(\.id) == [privateID] })
        #expect(model.savedConversationID(holdingLineAt: 0) == nil)
        model.toggleStar(try #require(model.segments.first))
        model.waitForHistorySaves()
        #expect(history.listSummaries().isEmpty)

        let publicID = UUID()
        let publicText = "Lunch is ready"
        clock.advance(1)
        pipeline.handle(token: TranscriptToken(
            utteranceID: publicID, text: publicText, isFinal: true, timestamp: clock.now,
            speechStartSample: guest.count, speechEndSample: guest.count * 2
        ))
        audio.push(guest)
        try #require(await eventually { model.segments.map(\.text) == [privateText, publicText] })
        model.persistHistory(ended: true)
        let conversation = try #require(model.savedConversationID(holdingLineAt: 1))
        #expect(history.load(id: conversation)?.segments.map(\.id) == [publicID])

        model.saveHistory = false
        model.saveHistory = true
        model.toggleStar(try #require(model.segments.last))
        model.waitForHistorySaves()
        #expect(model.savedConversationID(holdingLineAt: 0) == nil)
        #expect(model.savedConversationID(holdingLineAt: 1) == conversation)
        pipeline.stop()
        model.historySessionDidChangePhase()

        let reopened = TranscriptHistoryStore(directoryURL: directory)
        let restarted = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: file), pipeline: makePipeline().0, historyStore: reopened
        )
        #expect(restarted.saveHistory)
        #expect(reopened.listSummaries().map(\.id) == [conversation])
        let saved = try #require(try restarted.savedConversation(conversation))
        #expect(saved.segments.map(\.id) == [publicID])
        #expect(saved.segments.map(\.text) == [publicText])
        #expect(saved.segments.first?.isStarred == true)
    }

    @Test("A star keeps both halves of a split as they were when saving stopped", arguments: [true, false])
    func closedSplit(reply: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SettingsStore(fileURL: root.appendingPathComponent("settings.json"))
        let history = TranscriptHistoryStore(directoryURL: root.appendingPathComponent("history", isDirectory: true))
        let now = Date().timeIntervalSince1970
        let (pipeline, audio, _) = makePipeline(now: { now })
        let model = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history)
        await model.start()
        defer { pipeline.stop() }

        let id = UUID()
        pipeline.handle(token: token(id, "the price is 15", at: now))
        audio.push(Array(repeating: 0.5, count: 24_000))
        try #require(await eventually { pipeline.segments.first?.speakerClusterID != nil })
        pipeline.handle(token: token(id, "the price is 15 yes", at: now))
        audio.push(Array(repeating: -0.5, count: 24_000))
        audio.push(Array(repeating: -0.5, count: 24_000))
        try #require(await eventually { pipeline.segments.count == 2 })
        let owner = try #require(model.savedConversationID(holdingLineAt: 0))
        let visible = ["the price is 15", "yes"]
        model.saveHistory = false
        try #require(history.load(id: owner)?.segments.map(\.text) == visible)
        pipeline.handle(token: token(id, reply ? "the price is 50 yes please" : "the price is 50", final: true, at: now))
        model.saveHistory = true
        model.toggleStar(try #require(model.segments.last))
        model.waitForHistorySaves()
        let saved = try #require(history.load(id: owner))
        #expect(saved.segments.map(\.text) == visible)
        #expect(saved.segments[reply ? 1 : 0].isStarred)
    }

    @Test("A private line cannot enter a file after removing split lines", arguments: Array(0..<64))
    func withdrawnPrivacy(seed: Int) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SettingsStore(fileURL: root.appendingPathComponent("settings.json"))
        let history = TranscriptHistoryStore(directoryURL: root.appendingPathComponent("history", isDirectory: true))
        let now = Date().timeIntervalSince1970
        let (pipeline, audio, _) = makePipeline(now: { now })
        let model = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history)
        await model.start()
        defer { pipeline.stop() }

        let id = UUID()
        pipeline.handle(token: token(id, "the price is 15", at: now))
        audio.push(Array(repeating: 0.5, count: 24_000))
        try #require(await eventually { pipeline.segments.first?.speakerClusterID != nil })
        pipeline.handle(token: token(id, "the price is 15 yes", at: now))
        audio.push(Array(repeating: -0.5, count: 24_000))
        audio.push(Array(repeating: -0.5, count: 24_000))
        try #require(await eventually { pipeline.segments.count == 2 })
        if seed % 2 == 0 {
            pipeline.handle(token: token(id, "the price is 15 yes call me", at: now))
            audio.push(Array(repeating: 0.5, count: 24_000))
            audio.push(Array(repeating: 0.5, count: 24_000))
            try #require(await eventually { pipeline.segments.count == 3 })
        }
        let owner = try #require(model.savedConversationID(holdingLineAt: 0))
        let visible = model.segments.map(\.text)
        model.saveHistory = false
        try #require(history.load(id: owner)?.segments.map(\.text) == visible)
        func freshAudio() async throws {
            let count = pipeline.stats.audioChunksReceived
            audio.push(Array(repeating: 0.5, count: 1_600))
            try #require(await eventually { pipeline.stats.audioChunksReceived > count })
        }
        try await freshAudio()
        if seed % 4 < 2 { pipeline.handle(token: token(UUID(), "private", final: true, at: now)) }
        if seed % 8 < 4 { model.saveHistory = true }
        if seed % 16 < 8 { try await model.deleteConversation(id: owner) }
        let remaining = seed < 32 ? "the price is 50" : "yes"
        pipeline.handle(token: token(id, remaining, final: true, at: now))
        #expect(model.segments.filter { !$0.text.contains("private") }.map(\.text) == [remaining])
        if !model.saveHistory { pipeline.handle(token: token(UUID(), "private again", final: true, at: now)) }
        model.saveHistory = true
        try await freshAudio()
        pipeline.handle(token: token(UUID(), "public", final: true, at: now))
        let last = try #require(model.segments.last)
        model.toggleStar(last)
        if seed >= 16 { _ = model.nameSpeaker(of: last, name: "Sam", onlyThisLine: true) }
        model.waitForHistorySaves()
        let files = history.listSummaries().compactMap { history.load(id: $0.id) }
        #expect(!files.flatMap(\.segments).contains { $0.text.contains("private") })
        #expect(files.flatMap(\.segments).filter { $0.text == "public" }.count == 1)
        if seed % 16 < 8 {
            #expect(history.load(id: owner) == nil)
        } else {
            #expect(history.load(id: owner)?.segments.map(\.text) == visible)
        }
    }

    @Test("A line extended while saving is off opens only its saved beginning")
    func openSavedPrefix() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SettingsStore(fileURL: root.appendingPathComponent("settings.json"))
        let history = TranscriptHistoryStore(directoryURL: root.appendingPathComponent("history", isDirectory: true))
        let now = Date().timeIntervalSince1970
        let (pipeline, _, _) = makePipeline(now: { now })
        let model = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history)
        await model.start()
        defer { pipeline.stop() }

        let id = UUID()
        let prefix = "Meet me at the station"
        let full = prefix + " with the spare key"
        pipeline.handle(token: token(id, prefix, at: now))
        let owner = try #require(model.savedConversationID(holdingLineAt: 0))
        model.saveHistory = false
        #expect(model.savedConversationID(holdingLineAt: 0) == nil)
        try #require(history.load(id: owner)?.segments.map(\.text) == [prefix])
        pipeline.handle(token: token(id, full, final: true, at: now))
        try #require(model.segments.map(\.text) == [full])
        model.saveHistory = true

        #expect(model.savedConversationID(holdingLineAt: 0) == owner)
        model.toggleStar(try #require(model.segments.first))
        model.waitForHistorySaves()
        let saved = try #require(try model.savedConversation(owner))
        #expect(saved.segments.map(\.id) == [id])
        #expect(saved.segments.map(\.text) == [prefix])
        #expect(saved.segments.first?.isStarred == true)
        try await model.deleteConversation(id: owner)
        #expect(model.savedConversationID(holdingLineAt: 0) == nil)
    }
}

extension HomeHistoryStreamTests {
    @Test("A delayed home caption stays out when History is reopened", arguments: ["resume", "delete", "delete all"])
    @MainActor
    func reopenedHistory(boundary: String) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SettingsStore(fileURL: root.appendingPathComponent("settings.json"))
        let directory = root.appendingPathComponent("history", isDirectory: true)
        let computer = HistoryConnector()
        let audio = FakeAudioCapturer()
        let server = HomeServerEngine(address: "10.0.0.5", token: { "code" }, connector: computer)
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in server }, embedder: FakeEmbedder(),
                                       recovery: .disabled, audioWatchdog: .disabled)
        var settings = AppSettings.default
        settings.engine = .homeServer
        settings.homeServerAddress = "10.0.0.5"
        settings.saveHistory = boundary != "resume"
        try store.save(settings)
        let model = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline,
                                         historyStore: TranscriptHistoryStore(directoryURL: directory))
        await model.start()
        defer { pipeline.stop() }
        audio.push([Float](repeating: 0.3, count: 52_800))
        await computer.waitForAudio(52_800)
        if boundary == "resume" {
            model.saveHistory = true
        } else if boundary == "delete" {
            await computer.deliver(#"{"type":"text","utterance":0,"text":"Earlier words","final":true,"start_s":0,"end_s":1}"#)
            try #require(await eventually { model.segments.count == 1 })
            model.persistHistory(ended: false)
            let id = try #require(model.savedConversationID(holdingLineAt: 0))
            try await model.deleteConversation(id: id)
        } else {
            try model.deleteAllConversations()
        }
        audio.push([Float](repeating: 0, count: 1_600))
        await computer.waitForAudio(54_400)
        await computer.deliver(#"{"type":"text","utterance":1,"text":"Keep this private","final":true,"start_s":1,"end_s":3.3}"#)
        try #require(await eventually { model.segments.last?.text == "Keep this private" })
        audio.push([Float](repeating: 0.3, count: 32_000))
        await computer.waitForAudio(86_400)
        await computer.deliver(#"{"type":"text","utterance":2,"text":"Lunch is ready","final":true,"start_s":3.4,"end_s":5.4}"#)
        try #require(await eventually { model.segments.last?.text == "Lunch is ready" })
        model.persistHistory(ended: true)
        model.waitForHistorySaves()
        let reopened = TranscriptHistoryStore(directoryURL: directory)
        let saved = reopened.listSummaries().flatMap { reopened.load(id: $0.id)?.segments ?? [] }
        #expect(saved.map(\.text) == ["Lunch is ready"])
    }
}

extension HiddenVoiceHistoryTests {
    @Test("Only words recorded while saving was on survive in History, export and stars",
          arguments: TranscriptionEngineKind.allCases, [false, true])
    func historySwitches(kind: TranscriptionEngineKind, earlierWordsComeLast: Bool) async throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Tests/Fixtures/logic/history-switches.txt")
        for row in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
            if earlierWordsComeLast, row.hasSuffix("before") { continue }
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = SettingsStore(fileURL: root.appendingPathComponent("settings.json"))
            var settings = AppSettings.default
            settings.engine = kind
            settings.homeServerAddress = "10.0.0.5"
            settings.saveHistory = false
            try store.save(settings)
            let timed = kind == .homeServer || kind == .whisperKit
            let engine = FakeEngine(kind: kind)
            engine.reportsSpeechPositions = timed
            let (pipeline, audio, _) = makePipeline(engines: [kind: engine], now: { Date().timeIntervalSince1970 })
            defer { pipeline.stop() }
            let directory = root.appendingPathComponent("history", isDirectory: true)
            let model = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline,
                                             historyStore: TranscriptHistoryStore(directoryURL: directory))
            await model.start()
            func speak(_ count: Int) async throws {
                audio.push([Float](repeating: 0.3, count: 24_000))
                try #require(await eventually { engine.samplesSeen.count == count * 24_000 && pipeline.stats.audioChunksReceived == count })
            }
            func words(_ text: String, _ start: Int) -> TranscriptToken {
                TranscriptToken(utteranceID: UUID(), text: text, isFinal: true, timestamp: Date().timeIntervalSince1970,
                                speechStartSample: timed ? start : nil, speechEndSample: timed ? start + 24_000 : nil)
            }
            try await speak(1)
            let old = try #require(engine.request)
            if row.hasPrefix("before ") { model.clearTranscript() }
            model.saveHistory = true
            if row.hasPrefix("between ") { model.clearTranscript() }
            if row.hasSuffix("after") { try await speak(2) }
            // The two connections answer on their own, so each answer is waited for before the next.
            if earlierWordsComeLast {
                engine.emit(words("Lunch is ready", 24_000))
                try #require(await eventually { pipeline.stats.tokensReceived == 1 })
            }
            old.yield(words("Private appointment", 0))
            try #require(await eventually { pipeline.stats.tokensReceived == (earlierWordsComeLast ? 2 : 1) })
            if row.hasSuffix("before") { try await speak(2) }
            if !earlierWordsComeLast { engine.emit(words("Lunch is ready", 24_000)) }
            try #require(await eventually { model.segments.contains { $0.text == "Lunch is ready" } })
            for line in model.segments { model.toggleStar(line) }
            if row.hasPrefix("after ") { model.clearTranscript() }
            model.saveHistory = false
            try await speak(3)
            engine.emit(words("Private address", 48_000))
            try #require(await eventually { model.segments.last?.text == "Private address" })
            model.persistHistory(ended: true)
            model.waitForHistorySaves()
            let reopened = TranscriptHistoryStore(directoryURL: directory)
            let records = reopened.listSummaries().compactMap { reopened.load(id: $0.id) }
            let export = TranscriptHistoryStore.exportAllText(records, utcOffsetAt: { _ in 0 }, marksUncertain: false)
            #expect(records.flatMap(\.segments).map(\.text) == ["Lunch is ready"], "\(row)")
            #expect(export?.contains("Private") == false && export?.contains("Lunch is ready") == true, "\(row)")
            #expect(reopened.starredLines().map(\.segment.text) == ["Lunch is ready"], "\(row)")
        }
    }
}
