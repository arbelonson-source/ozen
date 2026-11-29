import Foundation

public enum InferencePlacement: String, Sendable, Equatable {
    case neuralEngine
    case cpuOnly
}

public struct InferencePlacementPlan: Sendable, Equatable {
    public static let foregroundSettleSeconds: Double = 5

    public static func restrictsBackgroundNeuralEngine(osMajorVersion: Int) -> Bool {
        osMajorVersion >= 27
    }

    public static func countsTowardModelFit(_ placement: InferencePlacement) -> Bool {
        placement == .neuralEngine
    }

    public static func processorSummary(_ cpu: PassTally, moves: Int, loaded: InferencePlacement) -> String? {
        guard moves > 0 || cpu.livePasses > 0 || cpu.finalPasses > 0 || loaded == .cpuOnly else { return nil }
        return "on the processor: \(cpu.summary), moves \(moves)"
    }

    public static func retry(afterFailedLoadOn failed: InferencePlacement, wantedNow: InferencePlacement) -> InferencePlacement? {
        failed == .neuralEngine && wantedNow == .cpuOnly ? .cpuOnly : nil
    }

    public let restricted: Bool
    private var current: InferencePlacement?
    private var onScreenSince: Double?

    public init(osMajorVersion: Int) {
        restricted = Self.restrictsBackgroundNeuralEngine(osMajorVersion: osMajorVersion)
    }

    public mutating func wanted(inBackground: Bool, at now: Double, onScreenSince returned: Double? = nil) -> InferencePlacement {
        let placement = choose(inBackground: inBackground, at: now, returned: returned)
        current = placement
        return placement
    }

    private mutating func choose(inBackground: Bool, at now: Double, returned: Double?) -> InferencePlacement {
        guard restricted else { return .neuralEngine }
        if inBackground {
            onScreenSince = nil
            return .cpuOnly
        }
        guard current == .cpuOnly else { return .neuralEngine }
        let since = returned ?? onScreenSince ?? now
        onScreenSince = since
        return now - since >= Self.foregroundSettleSeconds ? .neuralEngine : .cpuOnly
    }
}
