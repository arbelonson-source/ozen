/// What the phone's internet connection looks like right now.
public struct NetworkConditions: Sendable, Equatable {
    public var isConnected: Bool
    /// Cellular data, or a hotspot shared from another phone.
    public var isExpensive: Bool
    /// The person turned on Low Data Mode.
    public var isConstrained: Bool

    public init(isConnected: Bool, isExpensive: Bool = false, isConstrained: Bool = false) {
        self.isConnected = isConnected
        self.isExpensive = isExpensive
        self.isConstrained = isConstrained
    }

    public static let wifi = NetworkConditions(isConnected: true)
    public static let cellular = NetworkConditions(isConnected: true, isExpensive: true)
    public static let offline = NetworkConditions(isConnected: false)
}

/// Watches the connection. The platform layer wraps `NWPathMonitor`;
/// tests drive a fake.
@MainActor
public protocol NetworkMonitoring: AnyObject {
    /// Nil until the system has reported once.
    var current: NetworkConditions? { get }
    var onChange: (@MainActor (NetworkConditions) -> Void)? { get set }
}

/// Decides whether a speech model may be downloaded right now.
///
/// Models are hundreds of megabytes. On a phone plan that can be a real
/// bill, or a month's data gone in an afternoon, and automatic recovery
/// would otherwise keep retrying a download over cellular without anyone
/// having decided that. So a big download waits for Wi-Fi unless the
/// person said otherwise, and Low Data Mode is respected the same way.
public enum ModelDownloadGate {
    public enum Decision: Sendable, Equatable {
        case proceed
        case waitForWiFi
        case offline
    }

    public static func decide(network: NetworkConditions?, allowCellular: Bool) -> Decision {
        // The system hasn't said yet: let the download itself find out.
        guard let network else { return .proceed }
        guard network.isConnected else { return .offline }
        if (network.isExpensive || network.isConstrained) && !allowCellular {
            return .waitForWiFi
        }
        return .proceed
    }

    /// Whether a change of connection is worth retrying a download that
    /// was waiting for it.
    public static func canRetryDownload(on network: NetworkConditions, allowCellular: Bool) -> Bool {
        decide(network: network, allowCellular: allowCellular) == .proceed
    }

    /// Whether picking a model that isn't on the phone starts its download
    /// at once: on the phone's own engine, with captions stopped, paused or
    /// stuck on a failed start (running captions switch over and download
    /// it themselves), with room for it and a connection this allows. As on
    /// Android: on the iPhone the pick only took effect when captions next
    /// started, maybe away from Wi-Fi, while the row said "Downloads when
    /// selected". A start that failed again after the pick, with no
    /// microphone say, leaves captions stopped, so the download goes ahead.
    public static func startsOnPick(
        onPhoneEngine: Bool,
        phase: PipelinePhase,
        installed: Bool,
        shortfallMegabytes: Int?,
        network: NetworkConditions?,
        allowCellular: Bool,
        retryOnly: Bool = false
    ) -> Bool {
        let captionsStopped = phase == .idle || phase == .paused || phase.failure != nil
        return (retryOnly || (onPhoneEngine && captionsStopped)) && !installed && shortfallMegabytes == nil
            && decide(network: network, allowCellular: allowCellular) == .proceed
    }
}
