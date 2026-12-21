import Foundation

public final class UndecodedSpeechFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting = false
    private var accepted = 0
    private var finished = false

    public init() {}

    public var isWaiting: Bool { lock.withLock { waiting } }

    public var samples: Int { lock.withLock { accepted } }

    public func finish() {
        lock.withLock {
            finished = true
            waiting = false
        }
    }

    func update(waiting: Bool, adding samples: Int = 0) {
        lock.withLock {
            guard !finished else { return }
            self.waiting = waiting
            accepted += samples
        }
    }
}
