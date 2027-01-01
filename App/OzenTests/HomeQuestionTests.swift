import Foundation
import Testing
@testable import Ozen
@testable import OzenKit

@MainActor
struct HomeQuestionTests {
    private actor Computer: HomeServerConnecting {
        var opened = false
        let offline: Bool
        init(offline: Bool = false) { self.offline = offline }
        func open(_ url: URL) async throws -> any HomeServerSocket {
            opened = true
            if offline { throw URLError(.cannotConnectToHost) }
            return Socket()
        }
    }

    private actor Socket: HomeServerSocket {
        var first = true
        func send(text: String) async throws {}
        func send(data: Data) async throws {}
        func receive() async throws -> String {
            if !first { try await Task.sleep(for: .seconds(20)) }
            first = false
            return #"{"type":"ready"}"#
        }
        func ping() async throws {}
        func close() async {}
    }

    @Test(arguments: ["yes", "cancel", "stop", "offline"], [true, false])
    func captionsDuringQuestion(choice: String, installed: Bool) async throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        defer { try? FileManager.default.removeItem(at: file) }
        let access = HomeAccess(defaults: defaults)
        let computer = Computer(offline: choice == "offline")
        var settings = AppSettings.default
        settings.engine = .homeServer
        settings.homeServerAddress = "desktop.local"
        let home = HomeServerEngine(address: settings.homeServerAddress, token: { "example" },
            connector: access.connector(settings, base: computer, checkPlain: { _ in }, discover: { _ in nil }))
        let phone = FakeEngine(kind: .whisperKit)
        if !installed { phone.pendingDownload = 400 }
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { selected in
            if selected.engine == .homeServer { return home }
            return phone
        }, embedder: FakeEmbedder())
        let store = SettingsStore(fileURL: file)
        try store.save(settings)
        let model = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline)
        access.owner = model
        let initial = settings
        let start = Task { await pipeline.start(settings: initial) }
        defer { access.answer(false); pipeline.stop(); start.cancel() }
        let asked = await eventually(within: .seconds(5)) { access.question != nil }
        try #require(asked)
        #expect(await !computer.opened)
        if choice == "stop" {
            pipeline.stop()
            #expect(await eventually(within: .seconds(2)) { access.question == nil })
            phone.pendingDownload = nil
            settings.engine = .whisperKit
            await pipeline.start(settings: settings)
            #expect(pipeline.phase.isListening && pipeline.activeEngineKind == .whisperKit)
            return
        }
        func reason() -> String? { pipeline.coverDetail ?? pipeline.phase.failure?.engineUnavailability?.detail }
        #expect(reason() == "waiting for home connection approval")
        #expect(pipeline.phase.isListening == installed)
        if installed { #expect(pipeline.activeEngineKind == .whisperKit) }
        access.answer(choice != "cancel")
        if choice == "offline" {
            #expect(await eventually(within: .seconds(3)) { reason()?.contains("could not connect") == true })
            #expect(pipeline.phase.isListening == installed)
        } else if choice == "yes" {
            #expect(await eventually(within: .seconds(5)) { pipeline.phase.isListening && pipeline.activeEngineKind == .homeServer })
        } else {
            #expect(await eventually(within: .seconds(3)) { reason() == "unencrypted home connection declined" })
            #expect(pipeline.phase.isListening == installed)
            #expect(await !computer.opened)
        }
    }

    @Test func cancellingOneCheckKeepsTheOtherQuestion() async throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        defer { try? FileManager.default.removeItem(at: file) }
        let store = SettingsStore(fileURL: file)
        let model = LiveCaptionViewModel(settingsStore: store, pipeline: CaptionPipeline(
            audio: FakeAudioCapturer(), engineFactory: { FakeEngine(kind: $0.engine) }, embedder: FakeEmbedder()
        ))
        _ = model.storeHomeServerAddress("desktop.local")
        let access = HomeAccess(defaults: defaults)
        access.owner = model
        let connector = access.connector(model.settings, explicit: true, base: Computer(), checkPlain: { _ in }, discover: { _ in nil })
        let url = try #require(HomeServer.url(from: "desktop.local"))
        var finished = false
        let first = Task { _ = try? await connector.open(url); finished = true }
        defer { access.answer(false) }
        let shown = await eventually(within: .seconds(3)) { access.question != nil }
        try #require(shown)
        let engine = HomeServerEngine(address: "desktop.local", token: { "example" }, connector: connector)
        let other = Task { await engine.checkAvailability(languageCode: "en") }
        let bothWaiting = await eventually(within: .seconds(3)) { access.waiterCount == 2 }
        try #require(bothWaiting)
        first.cancel()
        #expect(await eventually(within: .seconds(2)) { finished })
        #expect(access.question != nil)
        access.answer(false)
        let check = HomeServerCheck(availability: await other.value, seconds: 0)
        let text = Localization.$override.withValue(.english) {
            SettingsView.homeServerCheckText(check, address: "desktop.local", language: .english)
        }
        #expect(text.contains("isn’t encrypted"))
        #expect(text.contains("QR"))
    }
}
