import Foundation
import Observation

public struct CallComputer: Sendable, Equatable {
    public var address: String
    public var certificatePin: String?
    public var pairingCode: String
    public var shownName: String

    public init(address: String, certificatePin: String? = nil, pairingCode: String, shownName: String = "") {
        self.address = address
        self.certificatePin = certificatePin
        self.pairingCode = pairingCode
        self.shownName = shownName
    }
}

@MainActor
@Observable
public final class HomeCallLine: CallLine {
    public private(set) var state: CallLineState = .off
    public private(set) var link: URL?
    public private(set) var needsAwayAddress = false
    public private(set) var phase: CallPhase = .idle {
        didSet { if phase != oldValue { onPhaseChange?(phase) } }
    }
    public var isMuted = false
    public private(set) var isQuiet = false
    public private(set) var endsSoon = false
    @ObservationIgnored public private(set) var sound: CallSound?
    @ObservationIgnored public var onPhaseChange: (@MainActor (CallPhase) -> Void)?
    @ObservationIgnored public var mayRing: @MainActor (IncomingCall) -> Bool = { _ in true }

    @ObservationIgnored private let connector: any HomeServerConnecting
    @ObservationIgnored private let computer: @MainActor () async -> CallComputer?
    @ObservationIgnored private let client: String
    @ObservationIgnored private let now: @Sendable () -> TimeInterval
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void

    public init(
        connector: any HomeServerConnecting,
        client: String = "",
        now: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        computer: @escaping @MainActor () async -> CallComputer?
    ) {
        self.connector = connector
        self.client = client
        self.now = now
        self.sleep = sleep
        self.computer = computer
    }

    public func open() { if state == .off { state = .connecting } }
    public func open(for call: IncomingCall) {
        open()
        if !phase.isBusy { phase = .ringing(call) }
    }
    public func registerDevice(pushToken: String?, sandbox: Bool) {}
    public func close() { state = .off }
    public func answer() {}
    public func decline() {}
    public func hangUp() {}
    public func say(_ text: String) {}
    public func heard(_ text: String) {}
    public func makeNewLink() {}
    public func clearEnded() { if case .ended = phase { phase = .idle } }
}
