import Foundation
import Observation
import OzenKit
import os

@MainActor
enum ModelDownloadRecovery {
    static func run(
        on pipeline: CaptionPipeline, allowCellular: Bool,
        sleep: @escaping @MainActor (Int) async throws -> Void,
        waiting: (Bool?) throws -> Void = { _ in },
        transfer: (Bool, @escaping @Sendable (Double) -> Void) async throws -> Void
    ) async throws {
        let delays = [5, 15, 30, 60]
        var step = 0
        var cellular = allowCellular
        var furthest = 0.0
        let progress = OSAllocatedUnfairLock(initialState: 0.0)
        while true {
            try Task.checkCancellation()
            if ModelDownloadGate.decide(network: pipeline.networkConditions, allowCellular: cellular) != .proceed {
                try waiting(cellular)
                try await wait(on: pipeline, seconds: 60, sleep: sleep)
                continue
            }
            try waiting(nil)
            do {
                try await transfer(cellular) { fraction in
                    progress.withLock { $0 = max($0, fraction) }
                }
                return
            } catch {
                try Task.checkCancellation()
                if error is CellularDownloadStopped { cellular = false }
                let blocked = ModelDownloadGate.decide(network: pipeline.networkConditions, allowCellular: cellular) != .proceed
                guard ConnectionCutOff.isCutOff(error) || (blocked && FailedModelDownloads.isStop(error)) else { throw error }
                let reached = progress.withLock { $0 }
                if reached > furthest {
                    step = 0
                    furthest = reached
                }
                if blocked { continue }
                try waiting(cellular)
                try await wait(on: pipeline, seconds: delays[step], sleep: sleep)
                step = min(step + 1, delays.count - 1)
            }
        }
    }

    private static func wait(
        on pipeline: CaptionPipeline, seconds: Int,
        sleep: @escaping @MainActor (Int) async throws -> Void
    ) async throws {
        let (events, signal) = AsyncStream.makeStream(of: Void.self)
        withObservationTracking {
            _ = pipeline.observedNetwork
        } onChange: {
            signal.finish()
        }
        let timer = Task {
            try? await sleep(seconds)
            signal.finish()
        }
        for await _ in events {}
        timer.cancel()
        await timer.value
        try Task.checkCancellation()
    }
}
