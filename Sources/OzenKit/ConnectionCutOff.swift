import Foundation

public enum ConnectionCutOff {
    private static let codes: [URLError.Code] = [
        .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost,
        .cannotFindHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff, .callIsActive,
    ]

    public static func isCutOff(_ error: any Error) -> Bool {
        var current: (any Error)? = error
        for _ in 0..<8 {
            guard let error = current else { return false }
            if error is CellularDownloadStopped || isHubTransferFailure(error) { return true }
            if let urlError = error as? URLError, codes.contains(urlError.code) { return true }
            let bridged = error as NSError
            if bridged.domain == NSURLErrorDomain, codes.contains(where: { $0.rawValue == bridged.code }) { return true }
            current = bridged.userInfo[NSUnderlyingErrorKey] as? any Error
        }
        return false
    }

    private static func isHubTransferFailure(_ error: any Error) -> Bool {
        String(describing: type(of: error)) == "HubClientError" && Mirror(reflecting: error).children.first?.label == "downloadError"
    }
}
