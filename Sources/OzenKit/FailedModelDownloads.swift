import Foundation

public struct FailedModelDownloads: Sendable, Equatable {
    public private(set) var variants: Set<String> = []

    public init() {}

    public func hasFailed(_ variant: String) -> Bool {
        variants.contains(variant)
    }

    public mutating func started(_ variant: String) {
        variants.remove(variant)
    }

    public mutating func ended(_ variant: String, error: (any Error)?) {
        guard let error else {
            variants.remove(variant)
            return
        }
        guard !Self.isStop(error) else { return }
        variants.insert(variant)
    }

    public static func isStop(_ error: any Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }
}
