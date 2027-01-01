import Foundation

enum HomeQuestion: Error {
    case waiting, declined
    @TaskLocal static var starting = false
}

extension TranscriptionEngine {
    func prepareForCaptions(
        languageCode: String, progress: @escaping @Sendable (EnginePreparationProgress) -> Void
    ) async -> EngineAvailability {
        guard self is HomeServerEngine else { return await prepare(languageCode: languageCode, progress: progress) }
        return await HomeQuestion.$starting.withValue(true) {
            await prepare(languageCode: languageCode, progress: progress)
        }
    }
}

public struct HomeConnection: HomeServerConnecting {
    private let checkPlain: @Sendable (URL) async throws -> Void
    private let approved: @Sendable () async -> Bool
    private let base: any HomeServerConnecting
    private let discover: @Sendable (URL) async -> String?
    private let allowPlain: @Sendable () async -> Bool
    private let remember: @Sendable (URL, String) async -> Bool
    private let savedPin: @Sendable (URL) async throws -> String?

    public init(
        base: any HomeServerConnecting,
        discover: @escaping @Sendable (URL) async -> String?,
        checkPlain: @escaping @Sendable (URL) async throws -> Void = { _ in },
        approved: @escaping @Sendable () async -> Bool = { false },
        allowPlain: @escaping @Sendable () async -> Bool,
        remember: @escaping @Sendable (URL, String) async -> Bool,
        savedPin: @escaping @Sendable (URL) async throws -> String? = { _ in nil }
    ) {
        self.checkPlain = checkPlain
        self.approved = approved
        self.base = base
        self.discover = discover
        self.allowPlain = allowPlain
        self.remember = remember
        self.savedPin = savedPin
    }

    public func open(_ url: URL, pinnedTo pin: String?) async throws -> any HomeServerSocket {
        if let pin { return try await base.open(url, pinnedTo: pin) }
        return try await open(url)
    }

    public func open(_ url: URL) async throws -> any HomeServerSocket {
        guard url.scheme?.lowercased() == "ws" else { return try await base.open(url) }
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw URLError(.badURL) }
        parts.scheme = "wss"
        parts.port = 8766
        parts.user = nil
        parts.password = nil
        parts.path = ""
        parts.query = nil
        parts.fragment = nil
        guard let secure = parts.url, secure.host != nil else { throw URLError(.badURL) }
        if let pin = try await savedPin(secure) { return try await base.open(secure, pinnedTo: pin) }
        let found = await discover(secure)
        try Task.checkCancellation()
        if let pin = try await savedPin(secure) { return try await base.open(secure, pinnedTo: pin) }
        guard let found else {
            if !(await approved()) {
                try await checkPlain(url)
                try Task.checkCancellation()
                if HomeQuestion.starting { throw HomeQuestion.waiting }
            }
            guard await allowPlain() else { throw HomeQuestion.declined }
            try Task.checkCancellation()
            return try await base.open(url)
        }
        let socket = try await base.open(secure, pinnedTo: found)
        return FirstAnswer(socket) { await remember(secure, found) }
    }
}

private actor FirstAnswer: HomeServerSocket {
    let socket: any HomeServerSocket
    var save: (@Sendable () async -> Bool)?

    init(_ socket: any HomeServerSocket, save: @escaping @Sendable () async -> Bool) {
        self.socket = socket
        self.save = save
    }

    func receive() async throws -> String {
        let reply = try await socket.receive()
        if let save {
            self.save = nil
            if case .ready? = HomeServerMessage(json: reply), !(await save()) { throw CertificateMismatch() }
        }
        return reply
    }

    func send(text: String) async throws { try await socket.send(text: text) }
    func send(data: Data) async throws { try await socket.send(data: data) }
    func ping() async throws { try await socket.ping() }
    func close() async { await socket.close() }
}
