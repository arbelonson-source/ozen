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
        let nextConnection: Why?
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
        let waits = ManualTicks()
        captions.waitingSleep = { await waits.sleep($0) }
        defer { captions.stop() }
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase.failure?.engineUnavailability == offline && captions.scheduledRetry == nil }, "\(item.name)")
        #expect(await eventually { waits.sleepers == 1 }, "\(item.name): the wait never paused before a check")
        let refusal = item.answer.unavailability
        var refusedAt: Int?
        server.duringPrepare = {
            if let refusedAt {
                if let next = item.nextConnection, server.prepareCount > refusedAt {
                    server.availability = .unavailable(next.unavailability)
                }
            } else if server.availability.unavailability == refusal {
                refusedAt = server.prepareCount
            }
        }
        server.availability = .unavailable(refusal)
        let wantedBefore = waits.asked.count
        waits.releaseOldest()
        let expected = item.expect.unavailability
        let reached = await eventually {
            captions.phase.failure?.engineUnavailability?.kind == expected.kind && captions.phase.failure?.engineUnavailability?.detail == expected.detail
        }
        #expect(reached, "\(item.name): still \(String(describing: captions.phase.failure?.engineUnavailability))")
        guard reached, let failure = captions.phase.failure else { return }
        #expect(AutoRecoveryPolicy.schedule(for: failure) == .never, "\(item.name)")
        #expect(refusedAt != nil && server.prepareCount == refusedAt, "\(item.name): connected again to show the refusal it already had")
        let waitsOn = await eventually(within: .seconds(2)) { waits.sleepers > 0 || waits.asked.count > wantedBefore }
        #expect(!waitsOn, "\(item.name): the wait goes on after the refusal")
        #expect(server.prepareCount == refusedAt, "\(item.name): the refusal was asked again by itself")
    }

    private func covering(_ item: Case, offline: EngineUnavailability) async throws {
        let server = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        let captions = captions(server: server, phone: phone)
        defer { captions.stop() }
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer }, "\(item.name)")
        server.availability = .unavailable(offline)
        server.endStream(throwing: offline)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit }, "\(item.name)")
        #expect(captions.coverReason == offline.kind, "\(item.name)")
        try await Task.sleep(for: .milliseconds(200))
        server.availability = .unavailable(item.answer.unavailability)
        let expected = item.expect.unavailability
        let reached = await eventually { captions.coverReason == expected.kind }
        #expect(reached, "\(item.name): still covering for \(String(describing: captions.coverReason)) \(String(describing: captions.coverDetail))")
        #expect(captions.coverDetail == expected.detail, "\(item.name)")
        server.availability = .available
        try await Task.sleep(for: .seconds(2))
        #expect(captions.isCoveringForCloud, "\(item.name)")
        #expect(captions.activeEngineKind == .whisperKit, "\(item.name)")
        #expect(captions.phase == .listening, "\(item.name)")
    }

    /// The phone's own model finishes downloading meanwhile, so nothing but the recording keeps it from taking over.
    private func transcribing(_ item: Case, offline: EngineUnavailability) async throws {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(offline))
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        let captions = captions(server: server, phone: phone)
        let waits = ManualTicks()
        captions.waitingSleep = { await waits.sleep($0) }
        defer { captions.stop() }
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase.failure?.engineUnavailability == offline && captions.scheduledRetry == nil }, "\(item.name)")
        #expect(await eventually { waits.sleepers == 1 }, "\(item.name): the wait never paused before a check")
        captions.beginRecordingTranscription()
        phone.pendingDownload = nil
        server.availability = .unavailable(item.answer.unavailability)
        let wantedBefore = waits.asked.count
        waits.releaseOldest()
        let waitsOn = await eventually { waits.asked.count > wantedBefore && waits.sleepers == 1 }
        #expect(waitsOn, "\(item.name): the wait did not go on after a check during the recording")
        #expect(phone.prepareCount == 0, "\(item.name): a second speech model was loaded beside the recording's")
        #expect(captions.phase.failure?.engineUnavailability == offline, "\(item.name): not left waiting: \(captions.phase)")
        let checks = server.prepareCount
        if let next = item.nextConnection { server.availability = .unavailable(next.unavailability) }
        captions.endRecordingTranscription()
        waits.releaseOldest()
        let expected = item.expect.unavailability
        let told = await eventually {
            captions.phase == .listening && captions.activeEngineKind == .whisperKit && captions.coverReason == expected.kind && captions.coverDetail == expected.detail
        }
        #expect(server.prepareCount == checks, "The original refusal should survive the recording")
        #expect(told, "\(item.name): \(captions.phase), covering for \(String(describing: captions.coverReason)) \(String(describing: captions.coverDetail))")
    }

    @Test("a computer that comes back after a wait and refuses the pairing reaches the person")
    func refusalAfterAWait() async throws {
        let table = try Self.table()
        #expect(table.cases.count >= 4)
        for item in table.cases {
            switch item.while {
            case "stopped": try await stopped(item, offline: table.offline.unavailability)
            case "transcribing": try await transcribing(item, offline: table.offline.unavailability)
            case "covering": try await covering(item, offline: table.offline.unavailability)
            default: Issue.record("unknown mode \(item.while)")
            }
        }
    }
}
