import Foundation

struct NetworkReturnReset {
    let minimumGapSeconds: TimeInterval
    private var lastResetAt: TimeInterval?
    private var progressed = false
    private var baseline = 0.0

    init(minimumGapSeconds: TimeInterval = 600) {
        self.minimumGapSeconds = minimumGapSeconds
    }

    mutating func noteDownload(_ fraction: Double) {
        if fraction > baseline {
            baseline = fraction
            progressed = true
        } else if fraction < baseline, !progressed {
            baseline = fraction
        }
    }

    func waitLeft(at now: TimeInterval) -> TimeInterval {
        guard let last = lastResetAt, !progressed else { return 0 }
        return max(0, minimumGapSeconds - (now - last))
    }

    mutating func allows(at now: TimeInterval) -> Bool {
        if waitLeft(at: now) > 0 { return false }
        lastResetAt = now
        progressed = false
        return true
    }

    mutating func clear() {
        lastResetAt = nil
        progressed = false
        baseline = 0
    }
}
