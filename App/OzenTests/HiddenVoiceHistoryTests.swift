import Foundation
import Testing
@testable import Ozen
@testable import OzenKit

@Suite("History while a caption waits for voice identification")
@MainActor
struct HiddenVoiceHistoryTests {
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
