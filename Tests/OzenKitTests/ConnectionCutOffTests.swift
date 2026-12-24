import Foundation
import Testing
@testable import OzenKit

@Suite("A download stopped by the connection is told apart from a damaged file or a server's refusal")
struct ConnectionCutOffTests {
    private struct DidNotArriveAsPublished: Error {}

    private enum HubClientError: Error {
        case downloadError(String)
        case httpStatusCode(Int)
        case fileNotFound(String)
    }

    @Test("a connection that dropped, timed out or never came is a cut-off, also beneath another error")
    func cutOffs() {
        #expect(ConnectionCutOff.isCutOff(URLError(.networkConnectionLost)))
        #expect(ConnectionCutOff.isCutOff(URLError(.notConnectedToInternet)))
        #expect(ConnectionCutOff.isCutOff(URLError(.timedOut)))
        #expect(ConnectionCutOff.isCutOff(NSError(domain: NSURLErrorDomain, code: URLError.Code.cannotFindHost.rawValue)))
        let wrapped = NSError(domain: "Hub", code: 1, userInfo: [NSUnderlyingErrorKey: URLError(.networkConnectionLost)])
        #expect(ConnectionCutOff.isCutOff(wrapped))
    }

    @Test("Wi-Fi going with mobile-data downloads off stops the download for want of a connection")
    func mobileDataStop() {
        #expect(ConnectionCutOff.isCutOff(CellularDownloadStopped()))
    }

    @Test("the model hub's file list failing in transit is a cut-off, a refusal from the hub is not")
    func hubFileList() {
        #expect(ConnectionCutOff.isCutOff(HubClientError.downloadError("The request timed out.")))
        #expect(ConnectionCutOff.isCutOff(HubClientError.downloadError("The network connection was lost.")))
        #expect(!ConnectionCutOff.isCutOff(HubClientError.httpStatusCode(503)))
        #expect(!ConnectionCutOff.isCutOff(HubClientError.fileNotFound("whisperkit-coreml")))
    }

    @Test("a damaged file, a server's refusal or a stop is not a cut-off")
    func notCutOffs() {
        #expect(!ConnectionCutOff.isCutOff(DidNotArriveAsPublished()))
        #expect(!ConnectionCutOff.isCutOff(URLError(.badServerResponse)))
        #expect(!ConnectionCutOff.isCutOff(URLError(.cancelled)))
        #expect(!ConnectionCutOff.isCutOff(URLError(.serverCertificateUntrusted)))
        #expect(!ConnectionCutOff.isCutOff(CancellationError()))
    }
}
