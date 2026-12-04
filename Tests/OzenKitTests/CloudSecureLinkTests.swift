import Foundation
import Testing
@testable import OzenKit

private struct ThrowingHTTP: CloudHTTP {
    let error: URLError.Code
    func send(_ request: CloudHTTPRequest) async throws -> CloudHTTPResponse { throw URLError(error) }
}

@Suite("Cloud secure link failures")
struct CloudSecureLinkTests {
    @Test("a failed secure handshake or an untrusted certificate is its own failure, other network errors stay as they were")
    func classified() {
        for code in [URLError.Code.secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .serverCertificateHasBadDate, .serverCertificateNotYetValid, .clientCertificateRejected] {
            #expect(CloudSpeechError.classifying(URLError(code)) == .secureLinkFailed)
        }
        #expect(CloudSpeechError.classifying(URLError(.timedOut)) == .timedOut)
        #expect(CloudSpeechError.classifying(URLError(.notConnectedToInternet)) == .offline)
        #expect(CloudSpeechError.classifying(URLError(.cannotFindHost)) == .offline)
    }

    @Test("it still lets the phone's own model take over, and is told apart from a lost internet")
    func unavailability() {
        let blocked = CloudSpeechError.secureLinkFailed.unavailability
        #expect(blocked.kind == .noInternet)
        #expect(blocked.cloudSecureLinkFailed)
        #expect(!blocked.cloudTimedOut)
        #expect(!CloudSpeechError.offline.unavailability.cloudSecureLinkFailed)
        #expect(!CloudSpeechError.secureLinkFailed.needsPerson)
    }

    @Test("a key check that fails on the secure handshake says so")
    func keyCheck() async {
        let engine = CloudSpeechEngine(http: ThrowingHTTP(error: .secureConnectionFailed), apiKey: { "sk-test" })
        let result = await engine.checkAvailability(languageCode: "he")
        #expect(result.unavailability?.cloudSecureLinkFailed == true)
    }

    @Test("the stopped-captions text names the secure connection instead of the internet")
    func notice() {
        let blocked = PipelineFailure(kind: .engineUnavailable, detail: "", engineUnavailability: CloudSpeechError.secureLinkFailed.unavailability)
        Localization.$override.withValue(.english) {
            let body = StoppedCaptionsNotice.content(for: .failed(blocked)).body
            #expect(body.contains("secure connection"))
            #expect(!body.contains("no internet"))
        }
    }
}
