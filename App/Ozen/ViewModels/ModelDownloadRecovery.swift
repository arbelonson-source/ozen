import Foundation
import Observation
import OzenKit

@MainActor
enum ModelDownloadRecovery {
    static func run(
        on pipeline: CaptionPipeline, allowCellular: Bool,
        waiting: (Bool) throws -> Void = { _ in },
        transfer: (Bool) async throws -> Void
    ) async throws {
        var cellular = allowCellular
        var retried = false
        while true {
            try Task.checkCancellation()
            if ModelDownloadGate.decide(network: pipeline.networkConditions, allowCellular: cellular) != .proceed {
                try waiting(true)
                try await connectionChanged(on: pipeline)
                retried = false
                continue
            }
            try waiting(false)
            do {
                try await transfer(cellular)
                return
            } catch {
                try Task.checkCancellation()
                let blocked = ModelDownloadGate.decide(network: pipeline.networkConditions, allowCellular: false) != .proceed
                guard ConnectionCutOff.isCutOff(error) || (blocked && FailedModelDownloads.isStop(error)) else { throw error }
                cellular = false
                if retried {
                    try waiting(true)
                    try await connectionChanged(on: pipeline)
                }
                retried = true
            }
        }
    }

    private static func connectionChanged(on pipeline: CaptionPipeline) async throws {
        let (events, signal) = AsyncStream.makeStream(of: Void.self)
        withObservationTracking {
            _ = pipeline.observedNetwork
        } onChange: {
            signal.finish()
        }
        for await _ in events {}
        try Task.checkCancellation()
    }
}
