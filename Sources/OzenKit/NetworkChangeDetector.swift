public struct NetworkChangeDetector: Sendable {
    private var conditions: NetworkConditions?
    private var route: String?

    public init() {}

    public mutating func observe(_ reported: NetworkConditions, route reportedRoute: String, isNewPath: Bool) -> Bool {
        let same = !isNewPath && reported == conditions && reportedRoute == route
        conditions = reported
        route = reportedRoute
        return !same
    }
}

public enum NetworkRoute {
    public static func describe(interfaces: [String], gateways: [String], addresses: [String]) -> String {
        [interfaces, gateways, addresses].map { $0.sorted().joined(separator: ",") }.joined(separator: "|")
    }
}
