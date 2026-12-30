import Foundation

public struct CellularDownloadStopped: Error, Equatable {
    public init() {}
}

public struct CellularDownloadWatch: Sendable {
    private let allowCellular: Bool
    private var stopped = false

    public init(allowCellular: Bool) {
        self.allowCellular = allowCellular
    }

    public mutating func shouldStop(on conditions: NetworkConditions) -> Bool {
        guard !stopped, ModelDownloadGate.decide(network: conditions, allowCellular: allowCellular) == .waitForWiFi else {
            return false
        }
        stopped = true
        return true
    }
}

/// Each download keeps the permission it started with until a later switch-off.
/// Observe before waiting so a change during setup cannot be missed.
public final class CellularDownloadPolicy: @unchecked Sendable {
    public static let shared = CellularDownloadPolicy()

    private let lock = NSLock()
    private var revocations = 0
    private var observers: [UUID: @Sendable () -> Void] = [:]

    public init() {}

    public var mark: Int { lock.withLock { revocations } }

    var observerCount: Int { lock.withLock { observers.count } }

    public func isRevoked(since mark: Int) -> Bool {
        self.mark != mark
    }

    public func revoke() {
        let current = lock.withLock { () -> [@Sendable () -> Void] in
            revocations += 1
            return Array(observers.values)
        }
        current.forEach { $0() }
    }

    public func observe(since mark: Int, _ revoked: @escaping @Sendable () -> Void) -> UUID {
        let id = UUID()
        let missed = lock.withLock {
            observers[id] = revoked
            return revocations != mark
        }
        if missed { revoked() }
        return id
    }

    public func stopObserving(_ id: UUID) {
        lock.withLock { observers[id] = nil }
    }
}

final class DownloadRunState: @unchecked Sendable {
    private enum Phase {
        case running
        case stopped
        case cancelled
        case finished
    }

    private let lock = NSLock()
    private var phase = Phase.running

    func stopIfRunning() -> Bool {
        lock.withLock {
            guard phase == .running else { return false }
            phase = .stopped
            return true
        }
    }

    func cancelIfRunning() {
        lock.withLock {
            if phase == .running { phase = .cancelled }
        }
    }

    func finish(cancellationSeen: Bool) {
        lock.withLock {
            if phase == .running || (phase == .stopped && !cancellationSeen) { phase = .finished }
        }
    }

    var wasStopped: Bool {
        lock.withLock { phase == .stopped }
    }
}

public enum GuardedDownload {
    public static func run<T: Sendable>(
        allowCellular: Bool,
        policy: CellularDownloadPolicy = .shared,
        since mark: Int? = nil,
        network: @escaping @Sendable () -> AsyncStream<NetworkConditions>,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let mark = mark ?? policy.mark
        let state = DownloadRunState()
        let restrictedReports = !allowCellular || policy.isRevoked(since: mark) ? network() : nil
        let download = Task { () async throws -> T in
            do {
                let value = try await operation()
                state.finish(cancellationSeen: Task.isCancelled)
                return value
            } catch {
                state.finish(cancellationSeen: true)
                throw error
            }
        }
        let (revocations, revocation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let observer = policy.observe(since: mark) { revocation.yield() }
        defer { policy.stopObserving(observer) }
        let watcher = Task {
            if restrictedReports == nil {
                var waiting = revocations.makeAsyncIterator()
                guard await waiting.next() != nil, !Task.isCancelled else { return }
            }
            var watch = CellularDownloadWatch(allowCellular: false)
            for await conditions in restrictedReports ?? network() {
                if watch.shouldStop(on: conditions), state.stopIfRunning() { download.cancel() }
            }
        }
        let result = await withTaskCancellationHandler {
            await download.result
        } onCancel: {
            state.cancelIfRunning()
            download.cancel()
        }
        watcher.cancel()
        await watcher.value
        if state.wasStopped { throw CellularDownloadStopped() }
        return try result.get()
    }
}
