import Foundation
import Testing
@testable import OzenKit

struct CloudKeyCheckTests {
    private func cases(_ group: String) throws -> [[String: Any]] {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/logic/cloud-checks.json")
        let rows = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: [[String: Any]]]
        return try #require(rows[group])
    }

    @Test func listingPermission() async throws {
        let results: [String: CloudKeyCheck] = ["rejected": .rejected, "unreachable": .unreachable]
        for row in try cases("listing") {
            for provider in [CloudProvider.openAI, .groq] {
                let actual = await check(provider, .status(row["status"] as! Int, "{}"))
                let expected = try #require(results[row["expect"] as! String])
                #expect(actual == expected, "\(provider)")
            }
        }
    }

    @Test func sameCloseCodeDifferentReasons() throws {
        let results: [String: CloudSpeechError] = ["credit": .outOfCredit, "key": .keyRejected, "busy": .rateLimited]
        for row in try cases("close1008") {
            let reason = row["reason"] as! String
            let expected = try #require(results[row["expect"] as! String])
            #expect(AssemblyAISpeech.failure(closedWith: 1008, reason: reason) == expected)
        }
    }

    private func check(_ provider: CloudProvider, _ answer: FakeCloudHTTP.Answer) async -> CloudKeyCheck {
        await CloudKeyCheck.result(for: provider, key: "example-code-123", http: FakeCloudHTTP(keyChecks: [answer]))
    }

    @Test("a refused key or one without credit takes the place of the green saved line; accepted or unchecked doesn't")
    func refusesKey() {
        #expect(CloudKeyCheck.rejected.refusesKey)
        #expect(CloudKeyCheck.noCredit.refusesKey)
        #expect(!CloudKeyCheck.accepted.refusesKey)
        #expect(!CloudKeyCheck.unreachable.refusesKey)
    }

    @Test("every service links to the page in docs/cloud-services.md where its key is made")
    func keyPagesMatchTheGuide() throws {
        let guide = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/cloud-services.md")
        let text = try String(contentsOf: guide, encoding: .utf8)
        for provider in CloudProvider.allCases {
            #expect(provider.keyPage.scheme == "https", "\(provider)")
            #expect(text.contains("(\(provider.keyPage.absoluteString))"), "\(provider): \(provider.keyPage) is not in the guide")
        }
        #expect(Set(CloudProvider.allCases.map(\.keyPage)).count == CloudProvider.allCases.count)
    }

    @Test("Pasted direction marks disappear without changing the key", arguments: CloudProvider.allCases)
    func pastedDirectionMarks(provider: CloudProvider) async {
        let http = FakeCloudHTTP()
        let pasted = "\u{200F} \t\u{2066}De\u{200B}mo\u{2060}\u{061C}-A\u{FEFF}b9\u{200E}._+/=\u{2069} \n\u{202C}"
        _ = await CloudKeyCheck.result(for: provider, key: pasted, http: http)
        #expect(http.requests == [provider.keyCheckRequest(apiKey: "Demo-Ab9._+/=")])
    }

    @Test("Pasting only direction marks and whitespace sends nothing")
    func emptyPaste() async {
        let http = FakeCloudHTTP()
        let result = await CloudKeyCheck.result(for: .openRouter, key: " \u{200F}\t\u{200B}\u{FEFF}\u{2060}\u{E0001}\u{2067}\u{2069}\n", http: http)
        #expect(result == .rejected)
        #expect(http.requests.isEmpty)
    }

    @Test func rejectedKeyIsRejected() async {
        #expect(await check(.openRouter, .status(401, "{}")) == .rejected)
        #expect(await check(.deepgram, .status(401, "{}")) == .rejected)
    }

    @Test func noCreditIsNoCredit() async {
        #expect(await check(.openRouter, .status(402, "{}")) == .noCredit)
    }

    @Test func okIsAccepted() async {
        #expect(await check(.openRouter, .status(200, #"{"data":{"limit_remaining":null}}"#)) == .accepted)
        #expect(await check(.deepgram, .status(200, "{}")) == .accepted)
    }

    @Test func offlineIsUnreachable() async {
        #expect(await check(.openRouter, .offline) == .unreachable)
        #expect(await check(.groq, .offline) == .unreachable)
    }

    @Test func serverTroubleIsUnreachable() async {
        #expect(await check(.deepgram, .status(503, "{}")) == .unreachable)
    }

    @Test func okWithNoCreditLeftIsNoCredit() async {
        #expect(await check(.openRouter, .status(200, #"{"data":{"limit_remaining":0}}"#)) == .noCredit)
    }

    @Test func everyResultHasItsOwnMessage() {
        let all: [CloudKeyCheck] = [.accepted, .rejected, .noCredit, .unreachable]
        let messages = Set(all.map(\.message))
        #expect(messages.count == 4)
        #expect(!messages.contains(""))
    }
}
