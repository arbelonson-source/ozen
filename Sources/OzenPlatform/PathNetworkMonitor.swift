import Foundation
import Network
import OzenKit

/// The phone's connection, from `NWPathMonitor`, reported on the main
/// actor and only when something the download rules care about changed.
@MainActor
public final class PathNetworkMonitor: NetworkMonitoring {
    public private(set) var current: NetworkConditions?
    public var onChange: (@MainActor (NetworkConditions) -> Void)?
    private let monitor = NWPathMonitor()
    private var detector = NetworkChangeDetector()

    public init() {
        // Called on the monitor's own queue: @Sendable so it can't be taken
        // to belong to the main actor (which Swift 6 checks at run time for
        // framework callbacks). It hops to the main actor itself.
        monitor.pathUpdateHandler = { @Sendable [weak self] path in
            let conditions = NetworkConditions(path: path)
            let route = Self.route(of: path)
            Task { @MainActor [weak self] in
                self?.update(conditions, route: route)
            }
        }
        monitor.start(queue: DispatchQueue(label: "ozen.network-monitor", qos: .utility))
    }

    nonisolated private static func route(of path: NWPath) -> String {
        let interfaces = path.availableInterfaces.map(\.name).sorted().joined(separator: ",")
        let gateways = path.gateways.map { "\($0)" }.sorted().joined(separator: ",")
        return "\(interfaces)|\(gateways)"
    }

    private func update(_ conditions: NetworkConditions, route: String) {
        guard detector.observe(conditions, route: route) else { return }
        current = conditions
        onChange?(conditions)
    }
}
