struct WaitingPace {
    static let steadySeconds = 120.0
    static let longestSeconds = 300.0

    let firstSeconds: Double
    let steadySeconds: Double
    let longestSeconds: Double
    private(set) var paced = 0.0
    private var last = 0.0

    init(firstSeconds: Double, steadySeconds: Double = WaitingPace.steadySeconds, longestSeconds: Double = WaitingPace.longestSeconds) {
        self.firstSeconds = firstSeconds
        self.steadySeconds = steadySeconds
        self.longestSeconds = longestSeconds
    }

    mutating func next(watched: Bool = false) -> Double {
        if watched { return firstSeconds }
        let seconds = paced < steadySeconds || last <= 0 ? firstSeconds : min(last * 2, max(longestSeconds, firstSeconds))
        paced += seconds
        last = seconds
        return seconds
    }

    mutating func startOver() {
        paced = 0
        last = 0
    }
}
