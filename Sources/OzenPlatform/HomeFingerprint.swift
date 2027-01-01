import Foundation

public final class HomeFingerprint: NSObject, URLSessionDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var found: String?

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
