import Foundation
import Testing
@testable import OzenKit

private let testCertificatePin = "EqUZTsqNgJ8Ol0fkhpLbMwToY-7X9n7_oEzJ2hZACBk"
private let testCertificateDigest = Data([
    0x12, 0xa5, 0x19, 0x4e, 0xca, 0x8d, 0x80, 0x9f, 0x0e, 0x97, 0x47, 0xe4, 0x86, 0x92, 0xdb, 0x33,
    0x04, 0xe8, 0x63, 0xee, 0xd7, 0xf6, 0x7e, 0xff, 0xa0, 0x4c, 0xc9, 0xda, 0x16, 0x40, 0x08, 0x19,
])
private let otherDigest = Data(repeating: 7, count: 32)
private struct Closed: Error {}

private actor PinSocket: HomeServerSocket {
    func send(text: String) async throws {}
    func send(data: Data) async throws {}
    func receive() async throws -> String { throw Closed() }
    func ping() async throws {}
    func close() async {}
}

private final class PinConnector: HomeServerConnecting, @unchecked Sendable {
    private let lock = NSLock()
    private var pins: [String?] = []
    var error: (any Error)?
    var seen: [String?] { lock.withLock { pins } }
    func open(_ url: URL) async throws -> any HomeServerSocket {
        try await open(url, pinnedTo: nil)
    }
    func open(_ url: URL, pinnedTo pin: String?) async throws -> any HomeServerSocket {
        lock.withLock { pins.append(pin) }
        if let error { throw error }
        return PinSocket()
    }
}

@Suite("Home link certificate pin")
struct HomeServerPinTests {
    @Test("the shared test certificate's fingerprint is written as base64url without padding")
    func encoding() {
        #expect(CertificatePin.encode(digest: testCertificateDigest) == testCertificatePin)
        #expect(!CertificatePin.encode(digest: testCertificateDigest).contains("="))
        #expect(CertificatePin.isWellFormed(testCertificatePin))
        for bad in ["", "short", testCertificatePin + "=", String(testCertificatePin.dropLast()) + "+", testCertificatePin + "A", String(testCertificatePin.dropLast()) + "l"] {
            #expect(!CertificatePin.isWellFormed(bad), "\(bad)")
        }
    }

    @Test("the certificate is accepted only when its own fingerprint is the saved pin")
    func trustDecision() {
        #expect(CertificatePin.accepts(savedPin: testCertificatePin, chainDigests: [testCertificateDigest]))
        #expect(CertificatePin.accepts(savedPin: testCertificatePin, chainDigests: [testCertificateDigest, otherDigest]))
        #expect(!CertificatePin.accepts(savedPin: testCertificatePin, chainDigests: [otherDigest]))
        #expect(!CertificatePin.accepts(savedPin: testCertificatePin, chainDigests: [otherDigest, testCertificateDigest]), "only the leaf counts")
        #expect(!CertificatePin.accepts(savedPin: testCertificatePin, chainDigests: []))
        #expect(!CertificatePin.accepts(savedPin: "", chainDigests: [testCertificateDigest]))
    }

    @Test("a pairing link carries the pin when it has one, and a malformed pin refuses the whole link")
    func pairingLinkPin() throws {
        let withPin = try #require(URL(string: "ozen://pair?address=wss%3A%2F%2F192.168.1.20%3A8766&code=example-code-123&pin=\(testCertificatePin)"))
        let pairing = try #require(HomeServerPairing(url: withPin))
        #expect(pairing.address == "wss://192.168.1.20:8766")
        #expect(pairing.pin == testCertificatePin)
        #expect(HomeServerPairing(url: pairing.url) == pairing)
        let plainLink = try #require(URL(string: "ozen://pair?address=wss://desktop.tail.ts.net&code=example-code-123"))
        let plain = try #require(HomeServerPairing(url: plainLink))
        #expect(plain.pin == nil)
        #expect(!plain.url.absoluteString.contains("pin="))
        let badLink = try #require(URL(string: "ozen://pair?address=wss://192.168.1.20:8766&code=example-code-123&pin=nonsense"))
        #expect(HomeServerPairing(url: badLink) == nil)
    }

    @Test("a pin with an address that isn't encrypted refuses the whole link")
    func pinNeedsAnEncryptedAddress() throws {
        for address in ["192.168.1.20", "ws%3A%2F%2F192.168.1.20%3A8765", "grandma-pc"] {
            let link = try #require(URL(string: "ozen://pair?address=\(address)&code=example-code-123&pin=\(testCertificatePin)"))
            #expect(HomeServerPairing(url: link) == nil, "\(address)")
        }
        #expect(HomeServerPairing(address: "ws://192.168.1.20:8765", code: "example-code-123", pin: testCertificatePin) == nil)
    }

    @Test("a paired pin is saved with the address, a pairing without one clears the old pin, a typed address clears it too")
    func settingsKeepThePin() throws {
        var settings = AppSettings.default
        let pinned = try #require(HomeServerPairing(address: "wss://192.168.1.20:8766", code: "example-code-123", pin: testCertificatePin))
        settings.usePairing(pinned)
        #expect(settings.homeServerAddress == "wss://192.168.1.20:8766")
        #expect(settings.homeServerCertificatePin == testCertificatePin)
        settings.typeHomeServerAddress("wss://192.168.1.20:8766")
        #expect(settings.homeServerCertificatePin == testCertificatePin, "the same address typed again changes nothing")
        settings.typeHomeServerAddress("192.168.1.21")
        #expect(settings.homeServerAddress == "192.168.1.21")
        #expect(settings.homeServerCertificatePin == nil)
        settings.usePairing(pinned)
        let unpinned = try #require(HomeServerPairing(address: "wss://desktop.tail.ts.net", code: "example-code-123"))
        settings.usePairing(unpinned)
        #expect(settings.homeServerCertificatePin == nil)
    }

    @Test("a settings file from before the pin existed has none, and a damaged one is ignored; a saved pin round-trips")
    func settingsDecoding() throws {
        func decoded(_ json: String) throws -> AppSettings {
            try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        }
        #expect(AppSettings.default.homeServerCertificatePin == nil)
        #expect(try decoded(#"{"homeServerAddress":"10.0.0.5"}"#).homeServerCertificatePin == nil)
        #expect(try decoded(#"{"homeServerCertificatePin":12}"#).homeServerCertificatePin == nil)
        #expect(try decoded(#"{"homeServerCertificatePin":"nonsense"}"#).homeServerCertificatePin == nil)
        var settings = AppSettings.default
        settings.homeServerCertificatePin = testCertificatePin
        let again = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(again.homeServerCertificatePin == testCertificatePin)
    }

    @Test("the not-encrypted note shows for a plain home address without a pin and for nothing else")
    func note() {
        #expect(HomeServer.linkIsNotEncrypted(address: "192.168.1.20", pin: nil))
        #expect(HomeServer.linkIsNotEncrypted(address: "ws://grandma-pc.local:8765", pin: nil))
        #expect(!HomeServer.linkIsNotEncrypted(address: "192.168.1.20", pin: testCertificatePin))
        #expect(!HomeServer.linkIsNotEncrypted(address: "wss://192.168.1.20:8766", pin: testCertificatePin))
        #expect(!HomeServer.linkIsNotEncrypted(address: "wss://desktop.tail.ts.net", pin: nil))
        #expect(!HomeServer.linkIsNotEncrypted(address: "", pin: nil))
        #expect(!HomeServer.linkIsNotEncrypted(address: "203.0.113.5", pin: nil))
    }

    @Test("the saved pin reaches the connector, and none is sent without one")
    func enginePassesThePin() async {
        let pinned = PinConnector()
        pinned.error = Closed()
        let withPin = HomeServerEngine(address: "wss://192.168.1.20:8766", token: { "1234" }, connector: pinned, handshakeSeconds: 1, certificatePin: testCertificatePin)
        _ = await withPin.checkAvailability(languageCode: "he")
        #expect(pinned.seen == [testCertificatePin])
        let unpinned = PinConnector()
        unpinned.error = Closed()
        let without = HomeServerEngine(address: "10.0.0.5", token: { "1234" }, connector: unpinned, handshakeSeconds: 1)
        _ = await without.checkAvailability(languageCode: "he")
        #expect(unpinned.seen == [nil])
    }

    @Test("a certificate that does not match is reported as such and needs the QR code scanned again, not a retry")
    func mismatchIsNamed() async {
        let connector = PinConnector()
        connector.error = CertificateMismatch()
        let engine = HomeServerEngine(address: "wss://192.168.1.20:8766", token: { "1234" }, connector: connector, handshakeSeconds: 1, certificatePin: testCertificatePin)
        let availability = await engine.checkAvailability(languageCode: "he")
        #expect(availability.unavailability?.kind == .homeServerRejected)
        #expect(availability.unavailability?.detail == "certificate did not match")
        #expect(HomeServerCheck(availability: availability, seconds: 0) == .pairingChanged)
    }

    @Test("Test connection words a changed pairing as such, and a refused code as before")
    func pairingChangedWords() {
        Localization.$override.withValue(.english) {
            #expect(HomeServer.pairingChangedText() == "The computer’s pairing changed. Scan its QR code again.")
        }
        let refused = EngineAvailability.unavailable(.homeServerRejected, "unauthorized")
        #expect(HomeServerCheck(availability: refused, seconds: 0) == .codeRefused)
    }

    @Test("the caption screen words a changed pairing, a missing code and a refused code apart")
    func captionScreenRejectionWords() {
        Localization.$override.withValue(.english) {
            #expect(HomeServer.rejectionTitle(detail: HomeServer.pairingChanged) == HomeServer.pairingChangedText())
            #expect(HomeServer.rejectionTitle(detail: HomeServer.noCode) == "The address or code is missing")
            #expect(HomeServer.rejectionTitle(detail: "pairing code refused bad") == "The home computer didn’t accept the pairing code")
            #expect(HomeServer.rejectionTitle(detail: nil) == "The home computer didn’t accept the pairing code")
            let changed = HomeServer.rejectedCoverDetail(detail: HomeServer.pairingChanged)
            #expect(changed == HomeServer.pairingChangedText() + " · Tap to pause")
            #expect(!changed.contains("didn’t accept"))
            #expect(HomeServer.rejectedCoverDetail(detail: HomeServer.noCode) == "The address or code is missing · Tap to pause")
            #expect(HomeServer.rejectedCoverDetail(detail: "pairing code refused bad").contains("didn’t accept the pairing code"))
        }
    }

    @Test("no saved address and a refused plain address each have their own words, never \"check that it is on\"")
    func addressProblemsHaveTheirOwnWords() {
        let none = EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.noAddress)
        let plain = EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.needsEncryption)
        let down = EngineUnavailability(kind: .homeServerUnreachable, detail: "no answer")
        #expect(HomeServer.missingAddress(none))
        #expect(!HomeServer.missingAddress(plain) && !HomeServer.missingAddress(down) && !HomeServer.missingAddress(nil))
        Localization.$override.withValue(.english) {
            #expect(HomeServer.rejectionTitle(detail: HomeServer.noAddress) == "The address or code is missing")
            #expect(HomeServer.addressCoverDetail(detail: HomeServer.noAddress) == "The address or code is missing · Tap to pause")
            #expect(HomeServer.addressCoverDetail(detail: HomeServer.needsEncryption) == "Outside the home network, use the address that starts with wss:// · Tap to pause")
            #expect(HomeServer.addressCoverDetail(detail: "no answer") == nil)
            #expect(HomeServer.addressCoverDetail(detail: nil) == nil)
        }
    }

    @Test("a computer that answered wrongly has one plain message, never \"check that it is on\"")
    func answeredWronglyWords() {
        let wrong = EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.answeredWronglyPrefix + "server said bad_request hello expected")
        let down = EngineUnavailability(kind: .homeServerUnreachable, detail: "no answer")
        #expect(HomeServer.answeredWrongly(wrong))
        #expect(!HomeServer.answeredWrongly(down) && !HomeServer.answeredWrongly(nil))
        #expect(!HomeServer.answeredWrongly(EngineUnavailability(kind: .homeServerRejected, detail: wrong.detail)))
        Localization.$override.withValue(.english) {
            let text = "The computer answered, but not as Ozen expected. Restart Ozen on the computer, or scan its QR code again."
            #expect(HomeServer.answeredWronglyText() == text)
            #expect(HomeServer.addressCoverDetail(detail: wrong.detail) == text + " · Tap to pause")
            #expect(HomeServer.addressCoverDetail(detail: "no answer") == nil)
        }
    }

    @Test("Russian and Ukrainian set the language's own name apart instead of declining it")
    func languageNameStandsAlone() {
        let why = EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.unsupportedLanguage)
        let name = UILanguage.spanish.spokenName
        Localization.$override.withValue(.russian) {
            #expect(HomeServer.languageNotCoveredTitle(language: .spanish) == "Домашний компьютер не может создавать субтитры на языке «\(name)»")
            #expect(HomeServer.languageCoverDetail(detail: why.detail, language: .spanish)?.contains("«\(name)»") == true)
        }
        Localization.$override.withValue(.ukrainian) {
            #expect(HomeServer.languageNotCoveredTitle(language: .spanish) == "Домашній комп’ютер не може створювати субтитри мовою «\(name)»")
            #expect(HomeServer.languageCoverDetail(detail: why.detail, language: .spanish)?.contains("«\(name)»") == true)
        }
    }

    @Test("a computer that cannot caption the language says so, naming the language, and not that it did not answer")
    func languageNotCoveredWords() {
        let why = EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.unsupportedLanguage)
        #expect(HomeServer.languageNotCovered(why))
        #expect(!HomeServer.languageNotCovered(EngineUnavailability(kind: .homeServerUnreachable, detail: "no answer")) && !HomeServer.languageNotCovered(nil))
        #expect(!HomeServer.answeredWrongly(why))
        Localization.$override.withValue(.english) {
            #expect(HomeServer.languageNotCoveredTitle(language: .spanish) == "The home computer can’t caption \(UILanguage.spanish.spokenName)")
            #expect(HomeServer.languageCoverDetail(detail: why.detail, language: .spanish) == "The home computer can’t caption \(UILanguage.spanish.spokenName), so the phone carries on by itself · Tap to pause")
            #expect(HomeServer.languageCoverDetail(detail: "no answer", language: .spanish) == nil)
            #expect(HomeServer.addressCoverDetail(detail: why.detail) == nil)
            #expect(HomeServer.languageNotCoveredNoticeText() == "The home computer can’t caption this language. Open Ozen to continue.")
        }
    }

    @Test("saving the address or the pairing code has words to announce")
    func savedWords() {
        Localization.$override.withValue(.english) {
            #expect(HomeServer.addressSavedText(address: "wss://home.example") == "Computer address saved")
            #expect(HomeServer.addressSavedText(address: "  ") == "Computer address removed")
            #expect(HomeServer.addressSavedText(address: "") == "Computer address removed")
            #expect(HomeServer.codeSavedText() == "Pairing code saved on the phone")
        }
    }

    @Test("saving an address that shows a caution says the caution after the saved words")
    func savedWordsWithCaution() {
        Localization.$override.withValue(.english) {
            #expect(HomeServer.addressSavedAnnouncement(address: "wss://home.example", pin: nil) == "Computer address saved")
            #expect(HomeServer.addressSavedAnnouncement(address: "wss://192.168.1.20:8766", pin: nil) == "Computer address saved")
            #expect(HomeServer.addressSavedAnnouncement(address: "", pin: nil) == "Computer address removed")
            #expect(HomeServer.addressSavedAnnouncement(address: "ws://203.0.113.9:8765", pin: nil)
                == "Computer address saved. Outside the home network, use the address that starts with wss://")
            #expect(HomeServer.addressSavedAnnouncement(address: "ws://192.168.1.20:8765", pin: nil)
                == "Computer address saved. The link to the computer isn’t encrypted on the home Wi‑Fi. To encrypt it, scan the code from the computer again.")
            #expect(HomeServer.addressSavedAnnouncement(address: "ws://192.168.1.20:8765", pin: "abc") == "Computer address saved")
            #expect(HomeServer.addressSavedAnnouncement(address: " not an address ", pin: nil)
                == "Computer address saved. That address doesn’t look right")
        }
    }

    @Test("a failed write is said as a failure, never as saved")
    func failedWriteIsNotSaidAsSaved() {
        Localization.$override.withValue(.english) {
            #expect(HomeServer.addressSaveOutcome(address: "wss://home.example", pin: nil, writeFailed: true) == "Saving on the phone failed")
            #expect(HomeServer.addressSaveOutcome(address: "", pin: nil, writeFailed: true) == "Saving on the phone failed")
            #expect(HomeServer.addressSaveOutcome(address: "wss://home.example", pin: nil, writeFailed: false) == "Computer address saved")
            #expect(HomeServer.addressSaveOutcome(address: "ws://203.0.113.9:8765", pin: nil, writeFailed: false)
                == HomeServer.addressSavedAnnouncement(address: "ws://203.0.113.9:8765", pin: nil))
        }
    }
}

@Suite("The pin an address announcement uses")
struct AnnouncementPinTests {
    @Test("the saved pin counts only while the typed address is the saved one")
    func pinOnlyForSavedAddress() {
        #expect(HomeServer.announcementPin(typed: "wss://home.example", saved: "wss://home.example", pin: "abc") == "abc")
        #expect(HomeServer.announcementPin(typed: " wss://home.example ", saved: "wss://home.example", pin: "abc") == "abc")
        #expect(HomeServer.announcementPin(typed: "ws://192.168.1.20:8765", saved: "wss://home.example", pin: "abc") == nil)
        #expect(HomeServer.announcementPin(typed: "wss://home.example", saved: "wss://home.example", pin: nil) == nil)
    }
}
