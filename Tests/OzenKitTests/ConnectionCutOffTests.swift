import Foundation
import Testing
@testable import OzenKit

@Suite("A download stopped by the connection is told apart from a damaged file or a server's refusal")
struct ConnectionCutOffTests {
    private struct DidNotArriveAsPublished: Error {}

    @Test("a connection that dropped, timed out or never came is a cut-off, also beneath another error")
    func cutOffs() {
        #expect(ConnectionCutOff.isCutOff(URLError(.networkConnectionLost)))
        #expect(ConnectionCutOff.isCutOff(URLError(.notConnectedToInternet)))
        #expect(ConnectionCutOff.isCutOff(URLError(.timedOut)))
        #expect(ConnectionCutOff.isCutOff(NSError(domain: NSURLErrorDomain, code: URLError.Code.cannotFindHost.rawValue)))
        let wrapped = NSError(domain: "Hub", code: 1, userInfo: [NSUnderlyingErrorKey: URLError(.networkConnectionLost)])
        #expect(ConnectionCutOff.isCutOff(wrapped))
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
