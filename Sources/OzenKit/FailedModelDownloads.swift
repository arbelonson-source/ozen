import Foundation

public struct FailedModelDownloads: Sendable, Equatable {
    public private(set) var variants: Set<String> = []
    private var running: [String: Int] = [:]
    private var stopped: Set<Int> = []
    private var lastRun = 0

    public init() {}

    public func hasFailed(_ variant: String) -> Bool {
        variants.contains(variant)
    }

    @discardableResult
    public mutating func started(_ variant: String) -> Int {
        variants.remove(variant)
        lastRun += 1
        running[variant] = lastRun
        return lastRun
    }

    public mutating func appStopping(_ variant: String) {
        if let run = running[variant] { stopped.insert(run) }
    }

    public mutating func ended(_ variant: String, run: Int? = nil, error: (any Error)?) {
        let current = running[variant]
        if let run, run != current { return }
        running[variant] = nil
        if let token = run ?? current, stopped.remove(token) != nil { return }
        guard let error else {
            variants.remove(variant)
            return
        }
        guard !Self.isStop(error) else { return }
        variants.insert(variant)
    }

    public mutating func forget(_ variant: String) {
        variants.remove(variant)
    }

    public mutating func forget(installed: Set<String>) {
        variants.subtract(installed)
    }

    public static func isStop(_ error: any Error) -> Bool {
        error is CancellationError || error is CellularDownloadStopped || (error as? URLError)?.code == .cancelled
    }
}
