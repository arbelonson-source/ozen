import Foundation

public struct MemoryRelief: Equatable, Sendable {
    public let enginesToDrop: [String]
    let captionsRunning: Bool

    public static func plan(cachedEngines: [String], inUse: Set<String>, captionsRunning: Bool) -> MemoryRelief {
        let drop = captionsRunning ? cachedEngines.filter { !inUse.contains($0) } : cachedEngines
        return MemoryRelief(enginesToDrop: drop, captionsRunning: captionsRunning)
    }

    public var journalNote: String? {
        guard captionsRunning, !enginesToDrop.isEmpty else { return nil }
        let count = enginesToDrop.count
        return "memory warning: let go of \(count) spare engine\(count == 1 ? "" : "s"), captions carry on"
    }
}
