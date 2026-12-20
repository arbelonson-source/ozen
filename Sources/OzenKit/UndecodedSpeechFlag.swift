import Foundation

public final class UndecodedSpeechFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting = false

    public init() {}

    public var isWaiting: Bool { lock.withLock { waiting } }

    public func set(_ value: Bool) {
        lock.withLock { waiting = value }
    }
}
