import Foundation

public final class YieldedFinals: @unchecked Sendable {
    public final class Stream: @unchecked Sendable {
        private let lock = NSLock()
        private var yielded = 0
        public let intake = UndecodedSpeechFlag()

        public var count: Int { lock.withLock { yielded } }

        public func add() { lock.withLock { yielded += 1 } }
    }

    private let lock = NSLock()
    private var current = Stream()

    public init() {}

    public var count: Int { lock.withLock { current }.count }
    public var intake: UndecodedSpeechFlag { lock.withLock { current }.intake }

    public func begin() -> Stream {
        lock.withLock {
            current = Stream()
            return current
        }
    }
}
