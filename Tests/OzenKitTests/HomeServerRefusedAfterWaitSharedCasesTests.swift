import Foundation
import Testing
@testable import OzenKit

@MainActor
@Suite("Home computer refusing the pairing after a wait, shared cases", .serialized)
struct HomeServerRefusedAfterWaitSharedCasesTests {
    private struct Why: Decodable {
        let kind: String
        let detail: String

        var unavailability: EngineUnavailability {
            EngineUnavailability(kind: EngineUnavailability.Kind(rawValue: kind)!, detail: detail)
        }
    }

    private struct Case: Decodable {
        let name: String
        let `while`: String
        let answer: Why
        let expect: Why
    }

    private struct Table: Decodable {
        let offline: Why
        let cases: [Case]
    }

    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/home-computer-refused-after-wait.json")

    private static func table() throws -> Table {
        try JSONDecoder().decode(Table.self, from: Data(contentsOf: file))
    }

    private var serverSettings: AppSettings {
        var settings = AppSettings.default
        settings.engine = .homeServer
        settings.homeServerAddress = "10.0.0.5"
        return settings
    }

    private func captions(server: FakeEngine, phone: FakeEngine) -> CaptionPipeline {
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        return captions
    }

    private func stopped(_ item: Case, offline: EngineUnavailability) async throws {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(offline))
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        let captions = captions(server: server, phone: phone)
        defer { captions.stop() }
        await captions.start(settings: serverSettings)
        #expect(await eventually(within: .seconds(10)) { captions.phase.failure?.engineUnavailability == offline && captions.scheduledRetry == nil }, "\(item.name)")
        try await Task.sleep(for: .milliseconds(200))
        server.availability = .unavailable(item.answer.unavailability)
        let expected = item.expect.unavailability
        let reached = await eventually(within: .seconds(5)) {
            captions.phase.failure?.engineUnavailability?.kind == expected.kind && captions.phase.failure?.engineUnavailability?.detail == expected.detail
        }
        #expect(reached, "\(item.name): still \(String(describing: captions.phase.failure?.engineUnavailability))")
        guard reached, let failure = captions.phase.failure else { return }
        #expect(AutoRecoveryPolicy.schedule(for: failure) == .never, "\(item.name)")
        let asked = server.prepareCount
        try await Task.sleep(for: .milliseconds(500))
        #expect(server.prepareCount == asked, "\(item.name): the refusal was asked again by itself")
    }

    private func covering(_ item: Case, offline: EngineUnavailability) async throws {
        let server = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        let captions = captions(server: server, phone: phone)
        defer { captions.stop() }
        await captions.start(settings: serverSettings)
        #expect(await eventually(within: .seconds(10)) { captions.phase == .listening && captions.activeEngineKind == .homeServer }, "\(item.name)")
        server.availability = .unavailable(offline)
        server.endStream(throwing: offline)
        #expect(await eventually(within: .seconds(10)) { captions.phase == .listening && captions.activeEngineKind == .whisperKit }, "\(item.name)")
        #expect(captions.coverReason == offline.kind, "\(item.name)")
        try await Task.sleep(for: .milliseconds(200))
        server.availability = .unavailable(item.answer.unavailability)
        let expected = item.expect.unavailability
        let reached = await eventually(within: .seconds(5)) { captions.coverReason == expected.kind }
        #expect(reached, "\(item.name): still covering for \(String(describing: captions.coverReason)) \(String(describing: captions.coverDetail))")
        #expect(captions.coverDetail == expected.detail, "\(item.name)")
        server.availability = .available
        try await Task.sleep(for: .seconds(2))
        #expect(captions.isCoveringForCloud, "\(item.name)")
        #expect(captions.activeEngineKind == .whisperKit, "\(item.name)")
        #expect(captions.phase == .listening, "\(item.name)")
    }

    @Test("a computer that comes back after a wait and refuses the pairing reaches the person")
    func refusalAfterAWait() async throws {
        let table = try Self.table()
        #expect(table.cases.count >= 4)
        for item in table.cases {
            switch item.while {
            case "stopped": try await stopped(item, offline: table.offline.unavailability)
            case "covering": try await covering(item, offline: table.offline.unavailability)
            default: Issue.record("unknown mode \(item.while)")
            }
        }
    }
}
