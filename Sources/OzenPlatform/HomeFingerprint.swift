import Foundation
import Network

public final class HomeFingerprint: NSObject, URLSessionDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var found: String?

    public static func checkPort(_ url: URL) async throws {
        guard let host = url.host(percentEncoded: false), let raw = UInt16(exactly: url.port ?? 80),
              let port = NWEndpoint.Port(rawValue: raw) else { throw URLError(.badURL) }
        let connection = NWConnection(host: .init(host), port: port, using: .tcp)
        let (states, events) = AsyncStream.makeStream(of: NWConnection.State.self)
        connection.stateUpdateHandler = { events.yield($0) }
        defer { connection.cancel() }
        connection.start(queue: .global())
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { events.finish() }
        for await state in states {
            switch state {
            case .ready: return
            case .failed, .cancelled: throw URLError(.cannotConnectToHost)
            default: continue
            }
        }
        throw URLError(.timedOut)
    }

    public static func discover(_ url: URL) async -> String? {
        guard url.scheme == "wss", var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = "https"
        guard let address = parts.url else { return nil }
        let reader = HomeFingerprint()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 2
        let session = URLSession(configuration: configuration, delegate: reader, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        _ = try? await session.data(from: address)
        return reader.lock.withLock { reader.found }
    }

    public func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust,
           let leaf = CertificateFingerprint.chainDER(of: trust).first {
            lock.withLock { found = CertificateFingerprint.pin(ofDER: leaf) }
        }
        completionHandler(.cancelAuthenticationChallenge, nil)
    }
}
