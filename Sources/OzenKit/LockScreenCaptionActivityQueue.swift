import Foundation

@MainActor
public final class LockScreenCaptionActivityQueue {
    public var activityID: String?
    private var lastSent: Task<Void, Never>?
    private let terminationWait: DispatchTimeInterval
    private let remove: @Sendable ([String]) async -> Void

    public init(
        terminationWait: DispatchTimeInterval = .seconds(2),
        remove: @escaping @Sendable ([String]) async -> Void
    ) {
        self.terminationWait = terminationWait
        self.remove = remove
    }

    public func enqueue(_ operation: @escaping @Sendable () async -> Void) {
        let previous = lastSent
        lastSent = Task.detached {
            await previous?.value
            await operation()
        }
    }

    public func end() {
        guard let activityID else { return }
        self.activityID = nil
        enqueue { [remove] in await remove([activityID]) }
    }

    public func endForTermination() {
        end()
        guard let lastSent else { return }
        let finished = DispatchSemaphore(value: 0)
        Task.detached {
            await lastSent.value
            finished.signal()
        }
        _ = finished.wait(timeout: .now() + terminationWait)
    }
}
