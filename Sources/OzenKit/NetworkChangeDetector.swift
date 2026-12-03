public struct NetworkChangeDetector: Sendable {
    private var conditions: NetworkConditions?
    private var route: String?

    public init() {}

    public mutating func observe(_ reported: NetworkConditions, route reportedRoute: String) -> Bool {
        let same = reported == conditions && reportedRoute == route
        conditions = reported
        route = reportedRoute
        return !same
    }
}
