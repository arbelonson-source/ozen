import Foundation

public actor DownloadCoordinator {
    public static let shared = DownloadCoordinator()

    private typealias Operation = @Sendable (@escaping @Sendable (Double) -> Void, @escaping @Sendable () -> Void) async throws -> URL

    private struct Running {
        let id = UUID()
        let task: Task<URL, any Error>
        let listeners: ProgressFanOut
        /// Whether this transfer may use mobile data, as of now.
        let permitted: @Sendable () -> Bool
        /// Ended for want of a permitted caller; those left start again.
        var handedOver = false
    }

    private struct Caller {
        let owner: AnyHashable?
        let permitted: @Sendable () -> Bool
        let progress: @Sendable (Double) -> Void
        let checking: @Sendable () -> Void
        let operation: Operation
        let continuation: CheckedContinuation<URL, any Error>
    }

    private var inFlight: [URL: Running] = [:]
    private var waiting: [UUID: [UUID: Caller]] = [:]
    private(set) var joinCount = 0

    public init() {}

    public func run(
        for url: URL,
        progress: @escaping @Sendable (Double) -> Void,
        _ operation: @escaping @Sendable (@escaping @Sendable (Double) -> Void) async throws -> URL
    ) async throws -> URL {
        try await run(for: url, progress: progress, checking: {}) { report, _ in try await operation(report) }
    }

    /// `checking` hears when the operation has every byte and starts
    /// verifying the files; a caller that joins during the check hears it
    /// at once. The next progress report ends the check.
    ///
    /// A caller whose task is already cancelled starts nothing and joins
    /// nothing. A caller that names itself with `owner` can leave later
    /// with `withdraw`, which ends the download only when no other caller
    /// still wants it.
    ///
    /// `permitted` says whether this caller's `operation` may use mobile
    /// data now. A transfer may use mobile data while at least one caller
    /// allows it. When the last such caller leaves, it ends and those
    /// left start again with their own operation. A permitted caller that
    /// joined a restricted transfer does the same when that one is stopped.
    public func run(
        for url: URL,
        owner: (any Hashable & Sendable)? = nil,
        permitted: @escaping @Sendable () -> Bool = { true },
        progress: @escaping @Sendable (Double) -> Void,
        checking: @escaping @Sendable () -> Void,
        _ operation: @escaping @Sendable (@escaping @Sendable (Double) -> Void, @escaping @Sendable () -> Void) async throws -> URL
    ) async throws -> URL {
        try Task.checkCancellation()
        let owner = owner.map { AnyHashable($0) }
        return try await withCheckedThrowingContinuation { continuation in
            let caller = Caller(
                owner: owner, permitted: permitted, progress: progress,
                checking: checking, operation: operation, continuation: continuation
            )
            if let existing = inFlight[url] {
                joinCount += 1
                waiting[existing.id, default: [:]][UUID()] = caller
                existing.listeners.add(progress, checking: checking)
            } else {
                start([UUID(): caller], for: url)
            }
        }
    }

    /// Runs one transfer for `callers`, with a permitted caller's operation
    /// when there is one.
    private func start(_ callers: [UUID: Caller], for url: URL) {
        guard let lead = callers.first(where: { $0.value.permitted() }) ?? callers.first else { return }
        let listeners = ProgressFanOut(lead.value.progress, checking: lead.value.checking)
        for (key, caller) in callers where key != lead.key {
            listeners.add(caller.progress, checking: caller.checking)
        }
        let operation = lead.value.operation
        let task = Task { try await operation({ listeners.report($0) }, { listeners.reportChecking() }) }
        let created = Running(task: task, listeners: listeners, permitted: lead.value.permitted)
        inFlight[url] = created
        waiting[created.id] = callers
        Task { [id = created.id] in self.finished(id, url: url, result: await task.result) }
    }

    private func finished(_ id: UUID, url: URL, result: Result<URL, any Error>) {
        var callers = waiting.removeValue(forKey: id) ?? [:]
        // An explicit cancel has already forgotten its run, so nothing of it
        // starts again.
        if let running = inFlight[url], running.id == id {
            inFlight[url] = nil
            if case .failure(let error) = result {
                let refused = Self.isRefusal(error) && !running.permitted()
                let again = callers.filter { running.handedOver || (refused && $0.value.permitted()) }
                again.keys.forEach { callers[$0] = nil }
                start(again, for: url)
            }
        }
        callers.values.forEach { $0.continuation.resume(with: result) }
    }

    private static func isRefusal(_ error: any Error) -> Bool {
        if error is CellularDownloadStopped { return true }
        let code = (error as? URLError)?.code
        return code == .notConnectedToInternet || code == .dataNotAllowed
    }

    /// The owner stops wanting this download. Its own wait ends at once
    /// with a cancellation; the download goes on for any caller that still
    /// wants it, including one that never named itself, and ends when the
    /// last one leaves. See `run` for a transfer left with no caller that
    /// allows what it may spend.
    public func withdraw(for url: URL, owner: some Hashable & Sendable) async {
        guard let running = inFlight[url] else { return }
        let owner = AnyHashable(owner)
        for (key, caller) in waiting[running.id] ?? [:] where caller.owner == owner {
            waiting[running.id]?[key] = nil
            caller.continuation.resume(throwing: CancellationError())
        }
        let left = waiting[running.id] ?? [:]
        if left.isEmpty {
            await cancel(for: url)
        } else if running.permitted(), !left.values.contains(where: { $0.permitted() }) {
            // Kept in flight until it has ended, so the next transfer does
            // not write the same files beside it.
            inFlight[url]?.handedOver = true
            running.task.cancel()
            _ = await running.task.result
        }
    }

    public func isChecking(for url: URL) -> Bool {
        inFlight[url]?.listeners.isChecking ?? false
    }

    public func run(for url: URL, _ operation: @escaping @Sendable () async throws -> URL) async throws -> URL {
        try await run(for: url, progress: { _ in }) { _ in try await operation() }
    }

    public func progress(for url: URL) -> Double? {
        guard let running = inFlight[url] else { return nil }
        return running.listeners.current ?? 0
    }

    public func cancel(for url: URL) async {
        guard let running = inFlight[url] else { return }
        // Forgotten at once: a download asked for again right after this
        // (the model deleted and fetched anew) joined the stopped one until
        // its caller got round to clearing it, and failed with it.
        inFlight[url] = nil
        running.task.cancel()
        _ = await running.task.result
    }
}

final class ProgressFanOut: @unchecked Sendable {
    private let lock = NSLock()
    private var listeners: [@Sendable (Double) -> Void]
    private var checkers: [@Sendable () -> Void]
    private var latest: Double?
    private var checkingStarted = false

    init(_ first: @escaping @Sendable (Double) -> Void, checking: @escaping @Sendable () -> Void) {
        listeners = [first]
        checkers = [checking]
    }

    var current: Double? { lock.withLock { latest } }

    var isChecking: Bool { lock.withLock { checkingStarted } }

    func add(_ listener: @escaping @Sendable (Double) -> Void, checking: @escaping @Sendable () -> Void) {
        let (current, isChecking) = lock.withLock { () -> (Double?, Bool) in
            listeners.append(listener)
            checkers.append(checking)
            return (latest, checkingStarted)
        }
        if let current { listener(current) }
        if isChecking { checking() }
    }

    func report(_ fraction: Double) {
        let current = lock.withLock { () -> [@Sendable (Double) -> Void] in
            latest = fraction
            checkingStarted = false
            return listeners
        }
        current.forEach { $0(fraction) }
    }

    func reportChecking() {
        let current = lock.withLock { () -> [@Sendable () -> Void] in
            checkingStarted = true
            return checkers
        }
        current.forEach { $0() }
    }
}
