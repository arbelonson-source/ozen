import Foundation
import Testing
@testable import OzenKit

@Suite("Cellular download watch")
struct CellularDownloadWatchTests {
    private let lowData = NetworkConditions(isConnected: true, isConstrained: true)

    private func stops(_ reports: [NetworkConditions], allowCellular: Bool = false) -> [Bool] {
        var watch = CellularDownloadWatch(allowCellular: allowCellular)
        return reports.map { watch.shouldStop(on: $0) }
    }

    @Test("it stops once, on the first move onto cellular data, and not again")
    func stopsOnce() {
        let answers = stops([.wifi, .cellular, .cellular, .wifi, .cellular])
        #expect(answers == [false, true, false, false, false])
    }

    @Test("a very first report of cellular data counts")
    func firstReport() {
        #expect(stops([.cellular]) == [true])
    }

    @Test("Low Data Mode counts like cellular data")
    func lowDataMode() {
        #expect(stops([.wifi, lowData]) == [false, true])
    }

    @Test("going offline is not a stop, but cellular data after it is")
    func offlineIsNotAStop() {
        #expect(stops([.wifi, .offline, .cellular]) == [false, false, true])
    }

    @Test("with cellular data allowed nothing stops")
    func allowed() {
        #expect(stops([.cellular, .wifi, lowData, .offline, .cellular], allowCellular: true) == [false, false, false, false, false])
    }

    @Test("Wi-Fi all the way never stops")
    func wifiOnly() {
        #expect(stops([.wifi, .wifi, .wifi]) == [false, false, false])
    }

    private func guarded(
        policy: CellularDownloadPolicy, since mark: Int? = nil,
        on conditions: [NetworkConditions],
        whileWaiting: (AsyncStream<NetworkConditions>.Continuation, AsyncStream<Int>.Continuation) -> Void
    ) async throws -> Int {
        let (network, reports) = AsyncStream.makeStream(of: NetworkConditions.self)
        let (chunks, chunk) = AsyncStream.makeStream(of: Int.self)
        let (started, start) = AsyncStream.makeStream(of: Void.self)
        conditions.forEach { reports.yield($0) }
        let run = Task {
            try await GuardedDownload.run(allowCellular: true, policy: policy, since: mark, network: { network }) {
                start.yield()
                var received = 0
                for await bytes in chunks { received += bytes }
                try Task.checkCancellation()
                return received
            }
        }
        for await _ in started { break }
        whileWaiting(reports, chunk)
        return try await withTaskCancellationHandler {
            try await run.value
        } onCancel: {
            run.cancel()
        }
    }

    private final class Count: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        var value: Int { lock.withLock { count } }
        @discardableResult func add() -> Int {
            lock.withLock {
                count += 1
                return count
            }
        }
    }

    @Test("a finished approved transfer never watches the connection, even if permission is taken back later", .timeLimit(.minutes(1)))
    func completionEndsRevocationWait() async throws {
        let policy = CellularDownloadPolicy()
        let requests = Count()
        let result = try await GuardedDownload.run(
            allowCellular: true, policy: policy,
            network: {
                requests.add()
                return AsyncStream { $0.finish() }
            }
        ) { "folder" }
        #expect(result == "folder")
        #expect(policy.observerCount == 0)
        policy.revoke()
        #expect(requests.value == 0)
    }

    @Test("the watch started by a revocation reads Wi-Fi and ends with the transfer", .timeLimit(.minutes(1)))
    func revocationWatchEnds() async throws {
        let policy = CellularDownloadPolicy()
        let requests = Count()
        let pulls = Count()
        let cancelled = Count()
        let (read, readSignal) = AsyncStream.makeStream(of: Void.self)
        let (finish, finishSignal) = AsyncStream.makeStream(of: Void.self)
        let (started, start) = AsyncStream.makeStream(of: Void.self)
        let run = Task {
            try await GuardedDownload.run(
                allowCellular: true, policy: policy,
                network: {
                    requests.add()
                    return AsyncStream(unfolding: {
                        if pulls.add() == 1 { return .wifi }
                        readSignal.yield()
                        do {
                            try await Task.sleep(for: .seconds(30))
                        } catch {
                            cancelled.add()
                        }
                        return nil
                    })
                }
            ) {
                start.yield()
                for await _ in finish { break }
                try Task.checkCancellation()
                return "folder"
            }
        }
        for await _ in started { break }
        #expect(requests.value == 0)
        policy.revoke()
        for await _ in read { break }
        finishSignal.yield()
        let result = try await run.value
        #expect(result == "folder")
        #expect(requests.value == 1)
        #expect(cancelled.value == 1)
        #expect(policy.observerCount == 0)
    }

    @Test("turning cellular data off cancels a transfer awaiting its next chunk", .timeLimit(.minutes(1)))
    func revocationCancelsWaitingTransfer() async {
        let policy = CellularDownloadPolicy()
        await #expect(throws: CellularDownloadStopped.self) {
            try await guarded(policy: policy, on: [.cellular]) { _, _ in policy.revoke() }
        }
        #expect(policy.observerCount == 0)
    }

    @Test("after turning cellular data off, a transfer on Wi-Fi goes on", .timeLimit(.minutes(1)))
    func revocationKeepsWifiTransfer() async throws {
        let policy = CellularDownloadPolicy()
        let received = try await guarded(policy: policy, on: [.wifi]) { _, chunk in
            policy.revoke()
            chunk.yield(7)
            chunk.finish()
        }
        #expect(received == 7)
    }

    @Test("after turning cellular data off, losing Wi-Fi cancels the transfer", .timeLimit(.minutes(1)))
    func revocationThenCellular() async {
        let policy = CellularDownloadPolicy()
        await #expect(throws: CellularDownloadStopped.self) {
            try await guarded(policy: policy, on: [.wifi]) { reports, _ in
                policy.revoke()
                reports.yield(.cellular)
            }
        }
    }

    @Test("permission taken back before the transfer began still counts", .timeLimit(.minutes(1)))
    func revocationBeforeStart() async {
        let policy = CellularDownloadPolicy()
        let decided = policy.mark
        policy.revoke()
        await #expect(throws: CellularDownloadStopped.self) {
            try await guarded(policy: policy, since: decided, on: [.cellular]) { _, _ in }
        }
    }

    @Test("an approval given after cellular data was turned off is kept", .timeLimit(.minutes(1)))
    func laterApprovalIsKept() async throws {
        let policy = CellularDownloadPolicy()
        policy.revoke()
        let received = try await guarded(policy: policy, on: [.cellular]) { _, chunk in
            chunk.yield(3)
            chunk.finish()
        }
        #expect(received == 3)
    }
}
