import Foundation
import Testing
@testable import Ozen
@testable import OzenKit

@MainActor
struct HomeAccessTests {
    private actor Computer: HomeServerConnecting, HomeServerSocket {
        var attempts: [String] = []
        func open(_ url: URL) async throws -> any HomeServerSocket {
            attempts.append("plain")
            return self
        }
        func open(_ url: URL, pinnedTo pin: String?) async throws -> any HomeServerSocket {
            attempts.append(pin ?? "plain")
            return self
        }
        func send(text: String) async throws {}
        func send(data: Data) async throws {}
        func receive() async throws -> String { #"{"type":"ready"}"# }
        func ping() async throws {}
        func close() async {}
    }

    @Test(arguments: [true, false])
    func remembersOnlyConfirmedChoices(encrypted: Bool) async throws {
        let name = "home-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        defer { try? FileManager.default.removeItem(at: file) }
        let store = SettingsStore(fileURL: file)
        let model = LiveCaptionViewModel(
            settingsStore: store,
            pipeline: CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { FakeEngine(kind: $0.engine) }, embedder: FakeEmbedder())
        )
        _ = model.storeHomeServerAddress("desktop.local")
        let access = HomeAccess(defaults: defaults)
        access.owner = model
        let computer = Computer()
        let pin = String(repeating: "A", count: 43)
        let connector = access.connector(model.settings, base: computer, discover: { _ in encrypted ? pin : nil })
        let address = try #require(HomeServer.url(from: "desktop.local"))
        let opening = Task { try await connector.open(address) }
        if !encrypted {
            for _ in 0..<100 where access.question == nil { try await Task.sleep(for: .milliseconds(10)) }
            #expect(access.question == "desktop.local")
            #expect(await computer.attempts.isEmpty)
            access.answer(true)
        }
        let socket = try await opening.value
        _ = try await socket.receive()
        await socket.close()
        #expect(store.load().homeServerCertificatePin == (encrypted ? pin : nil))
        #expect(store.load().homeServerAddress == (encrypted ? "wss://desktop.local:8766" : "desktop.local"))
        try await connector.open(address).close()
        #expect(await computer.attempts == (encrypted ? [pin, pin] : ["plain", "plain"]))
    }
}
