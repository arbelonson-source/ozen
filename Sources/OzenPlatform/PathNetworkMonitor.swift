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
        let lastPath = LastPath()
        // Called on the monitor's own queue: @Sendable so it can't be taken
        // to belong to the main actor (which Swift 6 checks at run time for
        // framework callbacks). It hops to the main actor itself.
        monitor.pathUpdateHandler = { @Sendable [weak self] path in
            let conditions = NetworkConditions(path: path)
            let route = Self.route(of: path)
            let isNewPath = lastPath.replace(with: path)
            Task { @MainActor [weak self] in
                self?.update(conditions, route: route, isNewPath: isNewPath)
            }
        }
        monitor.start(queue: DispatchQueue(label: "ozen.network-monitor", qos: .utility))
    }

    nonisolated private static func route(of path: NWPath) -> String {
        let names = path.availableInterfaces.map(\.name)
        return NetworkRoute.describe(
            interfaces: names,
            gateways: path.gateways.map { "\($0)" },
            addresses: localAddresses(of: Set(names))
        )
    }

    nonisolated private static func localAddresses(of names: Set<String>) -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        var found: [String] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            let name = String(cString: entry.pointee.ifa_name)
            guard names.contains(name), let address = entry.pointee.ifa_addr else { continue }
            let family = Int32(address.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let size = socklen_t(address.pointee.sa_len)
            guard getnameinfo(address, size, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            found.append("\(name)=\(String(cString: host))")
        }
        return found
    }

    private func update(_ conditions: NetworkConditions, route: String, isNewPath: Bool) {
        guard detector.observe(conditions, route: route, isNewPath: isNewPath) else { return }
        current = conditions
        onChange?(conditions)
    }
}

private final class LastPath: @unchecked Sendable {
    private var path: NWPath?

    func replace(with new: NWPath) -> Bool {
        defer { path = new }
        return path != new
    }
}
