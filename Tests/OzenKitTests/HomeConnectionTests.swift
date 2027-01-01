import Foundation
import Testing
@testable import OzenKit

struct HomeConnectionTests {
    private actor Probe: HomeServerConnecting {
        var attempts: [String] = []
        func record(_ url: URL) { attempts.append(url.absoluteString) }

        func open(_ url: URL) async throws -> any HomeServerSocket {
            attempts.append(url.absoluteString)
            throw URLError(.cannotConnectToHost)
        }
    }

    @Test func prefersEncryption() async throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/logic/home-connection.json")
        let cases = try JSONDecoder().decode([[String]].self, from: Data(contentsOf: file))
        for row in cases {
            let probe = Probe()
            let connector = HomeConnection(
                base: probe,
                discover: { await probe.record($0); return nil },
                allowPlain: { false },
                remember: { _, _ in false }
            )
            let engine = HomeServerEngine(address: row[0], token: { "example" }, connector: connector)
            _ = await engine.checkAvailability(languageCode: "en")
            let attempts = await probe.attempts
            #expect(attempts == [row[1]], "\(row[0])")
        }
    }

    @Test func internetWarning() throws {
        let address = "wss://desktop.tail1234.ts.net"
        let pairing = try #require(HomeServerPairing(address: address, code: "example", pin: String(repeating: "A", count: 43)))
        let link = try #require(HomeServerPairing(url: pairing.url))
        #expect(link.confirmationText(in: .english).contains("over the internet"))
    }

    private actor Script: HomeServerConnecting, HomeServerSocket {
        let answer: String
        var attempts: [String] = []
        var kept = false

        init(_ answer: String) { self.answer = answer }

        func open(_ url: URL) async throws -> any HomeServerSocket {
            attempts.append("plain")
            return self
        }

        func open(_ url: URL, pinnedTo pin: String?) async throws -> any HomeServerSocket {
            if pin == nil { return try await open(url) }
            #expect(pin == String(repeating: "A", count: 43))
            #expect(url.absoluteString == "wss://desktop.local:8766")
            attempts.append("pinned")
            return self
        }

        func remember(_ url: URL, _ pin: String) -> Bool {
            kept = url.absoluteString == "wss://desktop.local:8766" && pin == String(repeating: "A", count: 43)
            return kept
        }

        func send(text: String) async throws {}
        func send(data: Data) async throws {}
        func ping() async throws {}
        func close() async {}
        func receive() async throws -> String {
            switch answer {
            case "ready": return #"{"type":"ready"}"#
            case "changed": throw CertificateMismatch()
            default: return #"{"type":"error","code":"unauthorized"}"#
            }
        }
    }

    @Test func remembersVerifiedComputer() async throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/logic/home-decisions.json")
        let pin = String(repeating: "A", count: 43)
        for row in try JSONDecoder().decode([[String]].self, from: Data(contentsOf: file)) {
            let saved = row[0] == "saved"
            let address = saved ? "wss://desktop.local:8766" : "desktop.local"
            let script = Script(row[1])
            let connector = HomeConnection(
                base: script,
                discover: { _ in row[0] == "offline" ? nil : pin },
                allowPlain: { row[2] == "yes" },
                remember: { await script.remember($0, $1) }
            )
            let engine = HomeServerEngine(address: address, token: { "example" }, connector: connector, certificatePin: saved ? pin : nil)
            let result = await engine.checkAvailability(languageCode: "en")
            #expect(await script.attempts == (row[3] == "stop" ? [] : [row[3]]))
            #expect(await script.kept == (row[4] == "save"))
            #expect((result == .available) == (row[1] == "ready"))
        }
    }
}
