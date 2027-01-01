import Foundation
import Testing
@testable import Ozen
@testable import OzenKit

@MainActor
struct PauseHistoryTests {
    @Test(arguments: [false, true])
    func replyAfterPause(delete: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SettingsStore(fileURL: root.appendingPathComponent("settings.json"))
        let history = TranscriptHistoryStore(directoryURL: root.appendingPathComponent("history"))
        var settings = AppSettings.default
        settings.saveHistory = true
        try store.save(settings)
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        let model = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history)
        await model.start()
        defer { pipeline.stop() }
        audio.push([Float](repeating: 0.2, count: 16_000))
        let now = Date().timeIntervalSince1970
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "Is it Monday?", isFinal: true, timestamp: now))
        try #require(await eventually { model.segments.count == 1 && !engine.samplesSeen.isEmpty })
        await model.togglePause()
        let id = try #require(model.savedConversationID(holdingLineAt: 0))
        if delete { try await model.deleteConversation(id: id) }
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "No, Tuesday.", isFinal: true, timestamp: now))
        engine.endStream()
        if delete {
            await Task.yield()
            #expect(model.segments.map(\.text) == ["Is it Monday?"])
            model.waitForHistorySaves()
            #expect(history.listSummaries().isEmpty)
        } else {
            #expect(await eventually(within: .seconds(3)) {
                model.waitForHistorySaves()
                return history.load(id: id)?.segments.map(\.text) == ["Is it Monday?", "No, Tuesday."]
            })
            #expect(history.listSummaries().map(\.id) == [id])
        }
    }
}
