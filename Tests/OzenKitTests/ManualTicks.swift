import Foundation

final class ManualTicks: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [(id: Int, resume: () -> Void)] = []
    private var nextID = 0
    private var requested: [TimeInterval] = []

    var sleepers: Int { lock.withLock { waiting.count } }
    var asked: [TimeInterval] { lock.withLock { requested } }

    func sleep(_ seconds: TimeInterval) async {
        let id = lock.withLock { () -> Int in
            nextID += 1
            requested.append(seconds)
            return nextID
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let cancelled = lock.withLock { () -> Bool in
                    if Task.isCancelled { return true }
                    waiting.append((id, { continuation.resume() }))
                    return false
                }
                if cancelled { continuation.resume() }
            }
        } onCancel: {
            release(id)
        }
    }

    @discardableResult
    private func release(_ id: Int) -> Bool {
        let found = lock.withLock { () -> (() -> Void)? in
            guard let index = waiting.firstIndex(where: { $0.id == id }) else { return nil }
            return waiting.remove(at: index).resume
        }
        found?()
        return found != nil
    }

    func releaseOldest() {
        let first = lock.withLock { waiting.first?.id }
        if let first { release(first) }
    }

    @MainActor
    @discardableResult
    func tick(_ count: Int = 1) async -> Int {
        var ended = 0
        for _ in 0..<count {
            guard await eventually({ sleepers > 0 }) else { break }
            let first = lock.withLock { waiting.first?.id }
            if let first, release(first) { ended += 1 }
            _ = await eventually(within: .seconds(3), { sleepers > 0 })
        }
        return ended
    }
}
