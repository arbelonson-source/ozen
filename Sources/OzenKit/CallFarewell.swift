import Foundation

/// Tells a home computer that this phone doesn't take its calls any more.
///
/// A computer that was replaced, or whose calls were turned off here while
/// it was out of reach, goes on waking the phone. Apple doesn't say that a
/// phone's address stops working when an app stops asking for calls, so the
/// computer has to be told, and what it has to hear is kept until it can.
///
/// Computers are told apart by their pairing code. One computer can have
/// several addresses, and a goodbye under an old one would end the calls of
/// the very computer in use. With a code that isn't in use any more, that
/// can't happen: the computer in use doesn't take it.
@MainActor
public final class CallFarewell {
    struct Known: Codable, Equatable {
        var address: String
        var certificatePin: String?
        var pairingCode: String
        var pushToken: String
        var sandbox: Bool
    }

    struct Kept: Codable, Equatable {
        /// The computer that wakes this phone.
        var known: Known?
        /// The one that still has to be told. Only the latest.
        var owed: Known?
    }

    static let limit = Duration.seconds(10)

    private let connector: any HomeServerConnecting
    private let client: String
    private let load: @MainActor () throws -> Data?
    private let save: @MainActor (Data?) -> Void
    private let sleep: @Sendable (Duration) async throws -> Void
    private var read: Kept?
    private var telling: Task<Void, Never>?

    /// `load` throws while what was kept can't be read, before the first
    /// unlock after a restart. Pairing codes are in it, so it belongs where
    /// the pairing code is.
    public init(
        connector: any HomeServerConnecting,
        client: String = "",
        load: @escaping @MainActor () throws -> Data?,
        save: @escaping @MainActor (Data?) -> Void,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.connector = connector
        self.client = client
        self.load = load
        self.save = save
        self.sleep = sleep
    }

    /// The computer just got this phone's address.
    public func computerKnows(_ computer: CallComputer, pushToken: String, sandbox: Bool) {
        change {
            $0.known = Known(
                address: computer.address, certificatePin: computer.certificatePin, pairingCode: computer.pairingCode,
                pushToken: pushToken, sandbox: sandbox
            )
            if $0.owed?.pairingCode == computer.pairingCode { $0.owed = nil }
        }
        tryNow()
    }

    /// Calls are on, with this computer.
    public func computerIs(_ computer: CallComputer) {
        change {
            if $0.owed?.pairingCode == computer.pairingCode { $0.owed = nil }
            guard let known = $0.known, known.pairingCode != computer.pairingCode else { return }
            ($0.known, $0.owed) = (nil, known)
        }
        tryNow()
    }

    public func callsAreOff() {
        change { if let known = $0.known { ($0.known, $0.owed) = (nil, known) } }
        tryNow()
    }

    /// Whenever the computer may be within reach.
    public func tryNow() {
        guard telling == nil, let owed = kept?.owed else { return }
        telling = Task { [weak self] in
            let isDone = await self?.tell(owed) == true
            guard let self, !Task.isCancelled else { return }
            telling = nil
            if isDone { change { if $0.owed == owed { $0.owed = nil } } }
        }
    }

    // MARK: -

    private var kept: Kept? {
        if let read { return read }
        do { read = try load().flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } ?? Kept() } catch { return nil }
        return read
    }

    private func change(_ edit: (inout Kept) -> Void) {
        guard let before = kept else { return }
        var after = before
        edit(&after)
        guard after != before else { return }
        read = after
        save(after == Kept() ? nil : try? JSONEncoder().encode(after))
        guard after.owed != before.owed else { return }
        telling?.cancel()
        telling = nil
    }

    /// True when there is nothing left to tell.
    private func tell(_ owed: Known) async -> Bool {
        guard let url = HomeServer.url(from: owed.address) else { return true }
        let socket: any HomeServerSocket
        do { socket = try await connector.open(url, pinnedTo: owed.certificatePin) } catch { return error is CertificateMismatch }
        let tooLate = Task { [sleep] in
            guard (try? await sleep(Self.limit)) != nil else { return }
            await socket.close()
        }
        defer { tooLate.cancel() }
        return await withTaskCancellationHandler {
            let isDone = await say(owed, through: socket)
            await socket.close()
            return isDone
        } onCancel: {
            Task { await socket.close() }
        }
    }

    private func say(_ owed: Known, through socket: any HomeServerSocket) async -> Bool {
        do {
            try await socket.send(text: CallMessage.hello(token: owed.pairingCode, client: client, name: ""))
            switch CallMessage(json: try await socket.receive()) {
            case .ready: break
            // The code opens nothing there any more, so this can't be said.
            case .refused(let code): return code == "unauthorized"
            default: return false
            }
            // The computer forgets the phone that this connection said it is.
            try await socket.send(text: CallMessage.device(pushToken: owed.pushToken, sandbox: owed.sandbox))
            try await socket.send(text: CallMessage.device(pushToken: nil, sandbox: owed.sandbox))
            try await socket.ping()
            return true
        } catch {
            return error is CertificateMismatch
        }
    }
}
