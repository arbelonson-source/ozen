import Foundation

public enum DropReason: String, Sendable, CaseIterable {
    case namesList = "names list"
    case stockPhrase = "stock phrase"
    case unsurePhrase = "unsure thanks"
    case unsureLine = "unsure line"
    case loop
    case cameBack = "came back"
}

public final class DroppedLines: @unchecked Sendable {
    public static let shared = DroppedLines()

    private let lock = NSLock()
    private var counts: [DropReason: Int] = [:]

    public init() {}

    public func add(_ reasons: [DropReason]) {
        guard !reasons.isEmpty else { return }
        lock.withLock {
            for reason in reasons { counts[reason, default: 0] += 1 }
        }
    }

    public func count(_ reason: DropReason) -> Int {
        lock.withLock { counts[reason] ?? 0 }
    }

    public var summary: String {
        let counts = lock.withLock { self.counts }
        return DropReason.allCases.map { "\($0.rawValue) \(counts[$0] ?? 0)" }.joined(separator: ", ")
    }
}
