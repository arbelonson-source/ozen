public struct DeferredModelSwitch: Sendable {
    public private(set) var kept: String?
    public private(set) var wanted: String?
    public private(set) var request = 0
    private var picks = 0

    public init() {}

    public mutating func supersede() -> (kept: String?, wanted: String?) {
        let dropped = (kept, wanted)
        request += 1
        kept = nil
        wanted = nil
        return dropped
    }

    public mutating func pickByHand() -> (pick: Int, wanted: String?) {
        picks += 1
        return (picks, supersede().wanted)
    }

    public func isLatestPick(_ pick: Int) -> Bool { pick == picks }

    public mutating func wait(for wanted: String, keeping kept: String) {
        self.wanted = wanted
        self.kept = kept
    }

    public func isCurrent(_ request: Int) -> Bool { request == self.request }

    public mutating func take(_ request: Int, current: String) -> Bool {
        guard isCurrent(request), current == kept else { return false }
        kept = nil
        wanted = nil
        return true
    }

    public static func toStop(_ wanted: String?, stillNeeded: [String?]) -> String? {
        stillNeeded.contains(wanted) ? nil : wanted
    }
}
