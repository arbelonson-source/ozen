import Foundation
import Observation
import OzenKit
import OzenPlatform

@MainActor @Observable
final class HomeAccess {
    weak var owner: LiveCaptionViewModel?
    var settingsOpen = false
    private(set) var question: String?
    private var declined = false
    private var generation = UUID()
    private var expiry: Task<Void, Never>?
    private var waiting: [UUID: CheckedContinuation<Bool, Never>] = [:]
    var waiterCount: Int { waiting.count }
    private let preference = "allowedPlainHomeAddress"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func changed() {
        guard owner != nil else { return }
        answer(false)
        generation = UUID()
        declined = false
        defaults.removeObject(forKey: preference)
    }

    func opened() { declined = false }

    func answer(_ yes: Bool) {
        guard let question else { return }
        expiry?.cancel()
        expiry = nil
        self.question = nil
        let allowed = yes && owner?.settings.homeServerAddress == question
        if allowed { defaults.set(question, forKey: preference) }
        declined = !allowed
        let requests = waiting.values
        waiting.removeAll()
        for request in requests { request.resume(returning: allowed) }
    }

    private func allowed(_ address: String, _ id: UUID, explicit: Bool) async -> Bool {
        guard let owner, generation == id, owner.settings.homeServerAddress == address else { return false }
        if defaults.string(forKey: preference) == address { return true }
        guard !declined, explicit || !owner.isListening || owner.pipeline.coverDetail == HomeServer.waitingApproval else { return false }
        let request = UUID()
        let confirmed: Bool = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: false); return }
                waiting[request] = continuation
                guard question == nil else { return }
                question = address
                expiry = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(120)) } catch { return }
                    self?.answer(false)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(request) }
        }
        return confirmed && !Task.isCancelled && generation == id && owner.settings.homeServerAddress == address
    }

    private func cancel(_ request: UUID) {
        guard let continuation = waiting.removeValue(forKey: request) else { return }
        if waiting.isEmpty {
            expiry?.cancel()
            expiry = nil
            question = nil
        }
        continuation.resume(returning: false)
    }

    private func approved(_ address: String, _ id: UUID) -> Bool {
        generation == id && defaults.string(forKey: preference) == address
    }

    func connector(
        _ settings: AppSettings, explicit: Bool = false, reviewing: Bool = false,
        base: any HomeServerConnecting = URLSessionHomeServerConnector(),
        checkPlain: @escaping @Sendable (URL) async throws -> Void = HomeFingerprint.checkPort,
        discover: @escaping @Sendable (URL) async -> String? = HomeFingerprint.discover
    ) -> any HomeServerConnecting {
        let address = settings.homeServerAddress
        guard HomeServer.linkIsNotEncrypted(address: address, pin: settings.homeServerCertificatePin) else { return base }
        return HomeAttempt { [self] in
            let id = generation
            return HomeConnection(
                base: base,
                discover: discover,
                checkPlain: checkPlain,
                approved: { await self.approved(address, id) },
                allowPlain: {
                    if reviewing && !explicit { return false }
                    return await self.allowed(address, id, explicit: explicit) && !reviewing
                },
                remember: { secure, pin in await self.remember(address, id, secure, pin) },
                savedPin: { secure in try await self.saved(address, id, secure) }
            )
        }
    }

    private func saved(_ address: String, _ id: UUID, _ secure: URL) throws -> String? {
        guard let current = owner?.settings, id == generation else { throw CancellationError() }
        if current.homeServerAddress == secure.absoluteString, let pin = current.homeServerCertificatePin { return pin }
        guard current.homeServerAddress == address, current.homeServerCertificatePin == nil else { throw CancellationError() }
        return nil
    }

    private func remember(_ address: String, _ id: UUID, _ secure: URL, _ pin: String) -> Bool {
        guard let owner, generation == id else { return false }
        if owner.settings.homeServerAddress == address {
            answer(false)
            defaults.removeObject(forKey: preference)
            owner.rememberHomeComputer(secure, pin)
        }
        return (try? saved(address, id, secure)) == pin
    }

    func review(explicit: Bool = true) async {
        guard let settings = owner?.settings,
              HomeServer.linkIsNotEncrypted(address: settings.homeServerAddress, pin: settings.homeServerCertificatePin)
        else { return }
        let engine = HomeServerEngine(
            address: settings.homeServerAddress, token: { HomeServerCodeStore.read(for: settings) },
            connector: connector(settings, explicit: explicit, reviewing: true)
        )
        _ = await engine.checkAvailability(languageCode: settings.languageCode)
    }
}

private struct HomeAttempt: HomeServerConnecting {
    let make: @MainActor @Sendable () -> HomeConnection

    func open(_ url: URL) async throws -> any HomeServerSocket {
        try await make().open(url)
    }

    func open(_ url: URL, pinnedTo pin: String?) async throws -> any HomeServerSocket {
        try await make().open(url, pinnedTo: pin)
    }
}
