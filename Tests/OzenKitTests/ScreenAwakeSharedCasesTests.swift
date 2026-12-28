import Foundation
import Testing
@testable import OzenKit

@Suite("Screen awake, shared cases")
struct ScreenAwakeSharedCasesTests {
    private struct Case: Decodable {
        let note: String
        let phase: String
        let switchOn: Bool
        let quietSeconds: Double?
        let onCharger: Bool
        let awake: Bool
    }

    private struct Table: Decodable {
        let quietLockSeconds: Double
        let cases: [Case]
    }

    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/screen-awake.json")

    private func phase(_ name: String) throws -> PipelinePhase {
        let phases: [String: PipelinePhase] = [
            "listening": .listening,
            "idle": .idle,
            "paused": .paused,
            "failed": .failed(PipelineFailure(kind: .audioSessionFailed, detail: "")),
            "preparing": .preparingEngine(EnginePreparationProgress(stage: .loadingModel)),
        ]
        return try #require(phases[name], "unknown phase \(name)")
    }

    @Test("every row keeps the screen on or lets it lock the same on this platform")
    func rows() throws {
        let table = try JSONDecoder().decode(Table.self, from: Data(contentsOf: Self.file))
        #expect(ScreenAwakePolicy.quietLockSeconds == table.quietLockSeconds)
        #expect(table.cases.count >= 13)
        for item in table.cases {
            let now: TimeInterval = 100_000
            let awake = ScreenAwakePolicy.shouldKeepAwake(
                phase: try phase(item.phase), keepAwakeWhileListening: item.switchOn,
                lastActivityAt: item.quietSeconds.map { now - $0 }, now: now, isOnCharger: item.onCharger
            )
            #expect(awake == item.awake, "\(item.note)")
        }
    }
}
