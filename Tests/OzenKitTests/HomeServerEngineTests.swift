import Foundation
import Testing
@testable import OzenKit

private struct Closed: Error {}

/// A server that follows a script: what it says to the hello, and what it
/// says once the phone reports the end of its audio.
private actor ScriptedSocket: HomeServerSocket {
    var helloReply: String?
    var afterEnd: [String] = []
    var reportReply: String?
    private(set) var sentTexts: [String] = []
    private(set) var sentBytes = 0
    private(set) var isClosed = false
    var answersPings = true
    var hangsOnHello = false
    private var helloSends: [CheckedContinuation<Void, Error>] = []
    private(set) var pings = 0
    private var pingWaiters: [CheckedContinuation<Void, Error>] = []
    private var queue: [String] = []
    private var waiters: [CheckedContinuation<String, Error>] = []
    private var changeWaiters: [(id: UUID, check: @Sendable (isolated ScriptedSocket) -> Bool, continuation: CheckedContinuation<Void, Never>)] = []

    init(helloReply: String?, afterEnd: [String] = []) {
        self.helloReply = helloReply
        self.afterEnd = afterEnd
    }

    func deliver(_ frame: String) {
        if waiters.isEmpty { queue.append(frame) } else { waiters.removeFirst().resume(returning: frame) }
    }

    func until(_ check: @escaping @Sendable (isolated ScriptedSocket) -> Bool) async {
        let ends: @Sendable (isolated ScriptedSocket) -> Bool = { check($0) || $0.isClosed }
        if ends(self) { return }
        let id = UUID()
        let watchdog = Task {
            try await Task.sleep(for: .seconds(60))
            self.giveUpWaiting(id)
        }
        defer { watchdog.cancel() }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume() } else { changeWaiters.append((id, ends, continuation)) }
            }
        } onCancel: {
            Task { await self.stopWaiting(id) }
        }
    }

    private func giveUpWaiting(_ id: UUID) {
        guard changeWaiters.contains(where: { $0.id == id }) else { return }
        Issue.record("the scripted socket never reached the state the test waits for")
        stopWaiting(id)
    }

    private func stopWaiting(_ id: UUID) {
        guard let index = changeWaiters.firstIndex(where: { $0.id == id }) else { return }
        changeWaiters.remove(at: index).continuation.resume()
    }

    private func changed() {
        let due = changeWaiters.filter { $0.check(self) }
        changeWaiters.removeAll { $0.check(self) }
        due.forEach { $0.continuation.resume() }
    }

    func drop() {
        isClosed = true
        defer { changed() }
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume(throwing: Closed()) }
        let pingsPending = pingWaiters
        pingWaiters = []
        pingsPending.forEach { $0.resume(throwing: Closed()) }
        let sendsPending = helloSends
        helloSends = []
        sendsPending.forEach { $0.resume(throwing: Closed()) }
    }

    func ping() async throws {
        if isClosed { throw Closed() }
        pings += 1
        if answersPings { return }
        try await withCheckedThrowingContinuation { pingWaiters.append($0) }
    }

    func setAnswersPings(_ answers: Bool) { answersPings = answers }

    func setHangsOnHello(_ hangs: Bool) { hangsOnHello = hangs }

    func send(text: String) async throws {
        if isClosed { throw Closed() }
        if hangsOnHello, text.contains(#""type":"hello""#) {
            // Like a connection that never completes: only closing the
            // socket (or cancelling) ends the wait.
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { helloSends.append($0) }
            } onCancel: {
                Task { await self.drop() }
            }
        }
        sentTexts.append(text)
        defer { changed() }
        if text.contains(#""type":"hello""#), let helloReply { deliver(helloReply) }
        if text.contains(#""type":"report""#), let reportReply { deliver(reportReply) }
        if text == HomeServer.end {
            afterEnd.forEach(deliver)
            drop()
        }
    }

    func send(data: Data) async throws {
        if isClosed { throw Closed() }
        sentBytes += data.count
        changed()
    }

    func receive() async throws -> String {
        if !queue.isEmpty { return queue.removeFirst() }
        if isClosed { throw Closed() }
        return try await withCheckedThrowingContinuation { waiters.append($0) }
    }

    func close() async { drop() }

    func setReportReply(_ reply: String?) { reportReply = reply }
}

private struct Connector: HomeServerConnecting {
    let socket: ScriptedSocket?
    func open(_ url: URL) async throws -> any HomeServerSocket {
        guard let socket else { throw Closed() }
        return socket
    }
}

@MainActor
private final class Answer {
    private(set) var value: EngineAvailability?
    func set(_ answer: EngineAvailability) { value = answer }
}

private let ready = #"{"type":"ready","model":"ivrit","version":1}"#
private let answeredSeconds: Double = 120
private let unansweredSeconds: Double = 1

private struct HeardRelease: Equatable {
    let address: String
    let release: String?
}

private final class HeardReleases: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [HeardRelease] = []

    func add(_ address: String, _ release: String?) {
        lock.withLock { list.append(HeardRelease(address: address, release: release)) }
    }

    var all: [HeardRelease] { lock.withLock { list } }
}

private func text(_ utterance: Int, _ words: String, final: Bool, endSeconds: Double? = nil) -> String {
    let end = endSeconds.map { #","end_s":\#($0)"# } ?? ""
    return #"{"type":"text","utterance":\#(utterance),"text":"\#(words)","final":\#(final),"confidence":0.9\#(end)}"#
}

/// A server that answers is never waited out, so a long handshake limit
/// costs nothing; with every test starting at once, one second ran out
/// before the scripted answer (CI, one core, two cores), and on 2026-12-28
/// thirty did: the machine stood still for most of 43. A test of a server
/// that never answers passes `unansweredSeconds`, so it isn't kept waiting.
private func engine(_ socket: ScriptedSocket?, address: String = "10.0.0.5", token: String? = "1234", beam: Int? = nil, handshakeSeconds: Double = answeredSeconds) -> HomeServerEngine {
    HomeServerEngine(address: address, token: { token }, connector: Connector(socket: socket), handshakeSeconds: handshakeSeconds, client: "Ozen 36, iOS 18.2", beam: beam)
}

/// The engine's clock for its approval and its ping checks, which moves
/// only when the test moves it: however late a busy machine runs the
/// engine or the test, a check is due at the moment set for it and an
/// answer that came back before the test moved on is never late.
private final class SteppedClock: @unchecked Sendable {
    private let lock = NSLock()
    private let start = ContinuousClock.now
    private var elapsed = Duration.zero
    private var sleepers: [UUID: (until: Duration, wake: CheckedContinuation<Void, Never>)] = [:]

    var now: ContinuousClock.Instant { lock.withLock { start + elapsed } }
    var time: Duration { lock.withLock { elapsed } }
    private var nextWake: Duration? { lock.withLock { sleepers.values.map(\.until).min() } }

    func sleep(_ duration: Duration) async throws {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (wake: CheckedContinuation<Void, Never>) in
                let waiting = lock.withLock {
                    guard !Task.isCancelled, duration > .zero else { return false }
                    sleepers[id] = (elapsed + duration, wake)
                    return true
                }
                if !waiting { wake.resume() }
            }
        } onCancel: {
            lock.withLock { sleepers.removeValue(forKey: id) }?.wake.resume()
        }
        try Task.checkCancellation()
    }

    func advance(by duration: Duration) {
        let woken = lock.withLock {
            elapsed += duration
            let due = sleepers.filter { $0.value.until <= elapsed }
            for id in due.keys { sleepers[id] = nil }
            return due.values.map(\.wake)
        }
        woken.forEach { $0.resume() }
    }

    /// Once the engine waits for its next check and `ready` holds, moves
    /// time on to that check and says true; says false, leaving time where
    /// it is, once `stop` holds instead, or after a minute of neither.
    func step(until stop: () async -> Bool, when ready: () async -> Bool = { true }) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(60)
        while ContinuousClock.now < deadline {
            if await stop() { return false }
            if let wake = nextWake, await ready() {
                advance(by: wake - time)
                return true
            }
            try? await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("within a minute the engine neither came to wait, ready, for its next check nor stopped")
        return false
    }
}

private final class ProbingClock: @unchecked Sendable {
    var time: TimeInterval = 1_000
    var probe: (@MainActor () -> Void)?

    func read() -> TimeInterval {
        if let probe {
            self.probe = nil
            MainActor.assumeIsolated { probe() }
            self.probe = probe
        }
        return time
    }
}

@Suite("Home server")
struct HomeServerEngineTests {
    @Test("the setup link in the app is a file every release publishes, and that file fetches the server zip the release makes")
    func setupDownloadIsPublished() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let release = try String(contentsOf: root.appendingPathComponent(".github/workflows/release.yml"), encoding: .utf8)
        let launcher = try String(contentsOf: root.appendingPathComponent("server").appendingPathComponent(HomeServer.setupFileName), encoding: .utf8)
        #expect(HomeServer.setupDownload.lastPathComponent == HomeServer.setupFileName)
        #expect(HomeServer.setupDownload.absoluteString == "https://github.com/arbelonson-source/ozen/releases/latest/download/Ozen-Home-Setup.cmd")
        #expect(release.contains("bash scripts/stamp-home-setup.sh server/\(HomeServer.setupFileName) \"$TAG\" ozen-home-server.zip \(HomeServer.setupFileName)"))
        #expect(release.contains("gh release create \"$TAG\" Ozen.ipa ozen-home-server.zip \(HomeServer.setupFileName)"))
        #expect(release.contains("zip -q ../ozen-home-server.zip") && release.contains("setup-windows.ps1"))
        #expect(launcher.contains("/releases/latest/download/ozen-home-server.zip"))
        #expect(launcher.contains("setup-windows.ps1"))
        // Windows PowerShell 5.1 reads a script without a BOM as the local
        // code page, and cmd reads .cmd files the same way: any Hebrew in
        // them would be garbled on a Hebrew Windows.
        let setup = try String(contentsOf: root.appendingPathComponent("server/setup-windows.ps1"), encoding: .utf8)
        #expect(launcher.unicodeScalars.allSatisfy { $0.isASCII })
        #expect(setup.unicodeScalars.allSatisfy { $0.isASCII })
    }

    @Test("what release the computer says it runs reaches the app at each hello, and an old one saying none too")
    func releaseReported() async {
        for (reply, expected) in [(#"{"type":"ready","model":"ivrit","version":1,"server":"v0.4.130"}"#, "v0.4.130" as String?), (ready, nil)] {
            let heard = HeardReleases()
            let engine = HomeServerEngine(
                address: "10.0.0.5", token: { "1234" }, connector: Connector(socket: ScriptedSocket(helloReply: reply)),
                handshakeSeconds: answeredSeconds, onRelease: { heard.add($0, $1) }
            )
            #expect(await engine.checkAvailability(languageCode: "he") == .available)
            #expect(heard.all == [HeardRelease(address: "10.0.0.5", release: expected)])
        }
    }

    @Test("a computer that refuses the code says nothing about its release")
    func refusedReportsNothing() async {
        let heard = HeardReleases()
        let engine = HomeServerEngine(
            address: "10.0.0.5", token: { "1234" },
            connector: Connector(socket: ScriptedSocket(helloReply: #"{"type":"error","code":"unauthorized","detail":""}"#)),
            handshakeSeconds: answeredSeconds, onRelease: { heard.add($0, $1) }
        )
        _ = await engine.checkAvailability(languageCode: "he")
        #expect(heard.all.isEmpty)
    }

    @Test("a hello that never finishes sending (a computer gone to sleep mid-connect) gives up within the handshake wait, not the system's minute")
    @MainActor
    func helloSendIsTimed() async {
        let socket = ScriptedSocket(helloReply: ready)
        await socket.setHangsOnHello(true)
        let waits = ManualTicks()
        let server = HomeServerEngine(
            address: "10.0.0.5", token: { "1234" }, connector: Connector(socket: socket),
            handshakeSeconds: unansweredSeconds,
            handshakeSleep: {
                await waits.sleep($0 / .seconds(1))
                try Task.checkCancellation()
            }
        )
        let answered = Answer()
        let check = Task { await answered.set(server.checkAvailability(languageCode: "he")) }
        #expect(await eventually { waits.sleepers == 1 })
        #expect(waits.asked == [unansweredSeconds])
        #expect(answered.value == nil)
        waits.releaseOldest()
        #expect(await eventually { answered.value != nil })
        #expect(answered.value?.unavailability?.kind == .homeServerUnreachable)
        await socket.drop()
        await check.value
    }

    @Test("an address without a scheme gets ws and the default port; a given port or wss is kept; nonsense is refused")
    func addresses() {
        #expect(HomeServer.url(from: "10.0.0.5")?.absoluteString == "ws://10.0.0.5:8765")
        #expect(HomeServer.url(from: " grandma-pc:9000 ")?.absoluteString == "ws://grandma-pc:9000")
        #expect(HomeServer.url(from: "wss://captions.example.org/ozen")?.absoluteString == "wss://captions.example.org/ozen")
        #expect(HomeServer.url(from: "http://10.0.0.5") == nil)
        #expect(HomeServer.url(from: "https://desktop.tail0example.ts.net")?.absoluteString == "wss://desktop.tail0example.ts.net")
        #expect(HomeServer.url(from: "HTTPS://captions.example.org/ozen")?.absoluteString == "wss://captions.example.org/ozen")
        #expect(HomeServerPairing(address: "https://captions.example.org", code: "example-code-123") != nil)
        #expect(HomeServer.url(from: "https://wss://desktop.tail0example.ts.net") == nil)
        #expect(HomeServer.url(from: "") == nil)
        #expect(HomeServer.url(from: "two words") == nil)
    }

    @Test("a typed address out on the internet must be wss://: plain ws:// would carry the pairing code, the names and the sound unencrypted")
    func internetAddressNeedsEncryption() async {
        // 192.186… is a slip for 192.168…, and a computer on the internet.
        for typed in ["203.0.113.5", "192.186.1.20", "ws://captions.example.org:8765"] {
            #expect(HomeServer.url(from: typed) == nil, "\(typed)")
            #expect(HomeServer.needsEncryptedAddress(typed), "\(typed)")
            #expect(HomeServer.unsavedAddress(draft: typed, saved: "") == nil, "\(typed)")
        }
        for typed in ["wss://203.0.113.5:8765", "ws://100.64.0.7:8765", "grandma-pc.local", "10.0.0.5", "two words", ""] {
            #expect(!HomeServer.needsEncryptedAddress(typed), "\(typed)")
        }
        #expect(HomeServer.url(from: "wss://203.0.113.5:8765") != nil)
        #expect(HomeServer.url(from: "grandma-pc.local")?.absoluteString == "ws://grandma-pc.local:8765")
        let socket = ScriptedSocket(helloReply: ready)
        let check = await engine(socket, address: "203.0.113.5").checkAvailability(languageCode: "he")
        #expect(HomeServerCheck(availability: check, seconds: 0) == .needsEncryptedAddress)
        #expect(await socket.sentTexts.isEmpty)
    }

    @Test("a failed test with an address only the home Wi-Fi reaches says so, instead of sending her to check the computer")
    func homeWiFiOnlyAddress() {
        Localization.$override.withValue(.english) {
            for typed in ["192.168.1.20", "ws://10.0.0.5:8765", "wss://172.20.1.4:8765", "grandma-pc.local", "169.254.3.4"] {
                #expect(HomeServer.homeWiFiOnly(typed), "\(typed)")
                #expect(HomeServer.unreachableText(address: typed).contains("works only on the home Wi‑Fi"), "\(typed)")
            }
            for typed in ["100.64.0.7", "pc.tail0example.ts.net", "wss://example.org", "grandma-pc", "203.0.113.5", "172.32.0.1", "", "two words"] {
                #expect(!HomeServer.homeWiFiOnly(typed), "\(typed)")
                #expect(HomeServer.unreachableText(address: typed).hasPrefix("No answer from the computer. Check that it’s on"), "\(typed)")
            }
        }
        #expect(HomeServer.unreachableText(address: "192.168.1.20").contains("עובדת רק ב־Wi‑Fi של הבית"))
    }

    @Test("when the computer can't be reached both texts say to scan its QR code again; the iPhone also names the Local Network permission")
    func unreachableNamesQRAndLocalNetwork() {
        Localization.$override.withValue(.english) {
            let moved = "If it moved to a new network, scan its QR code again"
            let local = "Settings › Privacy & Security › Local Network"
            let banner = HomeServer.unreachableDetail()
            #expect(banner.contains(moved))
            #expect(!banner.contains(local))
            #expect(banner.hasSuffix("Tap to try again"))
            let phoneBanner = HomeServer.unreachableDetail(localNetworkHint: true)
            #expect(phoneBanner.contains(moved) && phoneBanner.contains(local))
            #expect(phoneBanner.hasSuffix("Tap to try again"))
            let backup = HomeServer.unreachableBackupDetail()
            #expect(backup.contains(moved) && backup.hasSuffix("Tap to add a backup on the phone") && !backup.contains(local))
            #expect(HomeServer.unreachableBackupDetail(localNetworkHint: true).contains(local))
            for typed in ["192.168.1.20", "203.0.113.5"] {
                #expect(HomeServer.unreachableText(address: typed).contains(moved), "\(typed)")
                #expect(!HomeServer.unreachableText(address: typed).contains(local), "\(typed)")
                #expect(HomeServer.unreachableText(address: typed, localNetworkHint: true).contains(local), "\(typed)")
            }
        }
        #expect(HomeServer.unreachableDetail(localNetworkHint: true).contains("רשת מקומית"))
        #expect(HomeServer.unreachableDetail().contains("קוד ה־QR"))
    }

    @Test("an address pasted into one already there is refused, not saved with the host \"wss\"")
    func doubledScheme() {
        #expect(HomeServer.url(from: "wss://wss://desktop.tail.ts.net") == nil)
        #expect(HomeServer.url(from: "wss://10.0.0.5wss://10.0.0.5") == nil)
        #expect(HomeServer.unsavedAddress(draft: "wss://wss://desktop.tail.ts.net", saved: "") == nil)
        #expect(HomeServer.url(from: "wss://desktop.tail.ts.net") != nil)
    }

    @Test("a pairing link from the QR code gives the address and code; anything else is refused")
    func pairingLinks() throws {
        let link = try #require(URL(string: "ozen://pair?address=wss://desktop.tail.ts.net&code=example-code-123"))
        let pairing = try #require(HomeServerPairing(url: link))
        #expect(pairing.address == "wss://desktop.tail.ts.net")
        #expect(pairing.code == "example-code-123")
        #expect(pairing.computerName == "desktop.tail.ts.net")
        #expect(HomeServerPairing(url: pairing.url) == pairing)

        let encoded = try #require(URL(string: "ozen://pair?address=wss%3A%2F%2Fdesktop.tail.ts.net%3A8765&code=a%2Bb"))
        #expect(HomeServerPairing(url: encoded)?.address == "wss://desktop.tail.ts.net:8765")
        #expect(HomeServerPairing(url: encoded)?.code == "a+b")

        for bad in [
            "https://pair?address=wss://x.net&code=abc",
            "ozen://settings?address=wss://x.net&code=abc",
            "ozen://pair?address=http://x.net&code=abc",
            "ozen://pair?address=wss://x.net",
            "ozen://pair?address=wss://x.net&code=",
            "ozen://pair?code=abc",
        ] {
            #expect(HomeServerPairing(url: try #require(URL(string: bad))) == nil, "\(bad)")
        }
        #expect(HomeServerPairing(address: "10.0.0.5", code: "two words") == nil)

        // Unencrypted audio only to a computer at home or on the tailnet;
        // setup never makes a ws:// link for anything else.
        for home in ["ws://192.168.1.20:8765", "10.0.0.5", "ws://172.20.1.2:8765", "ws://100.64.0.7:8765", "ws://desktop:8765", "ws://grandma-pc.local:8765", "ws://nas.lan:8765", "ws://pc.home.arpa:8765", "ws://desktop.tail0example.ts.net:8765"] {
            #expect(HomeServerPairing(address: home, code: "abc") != nil, "\(home)")
        }
        for away in ["ws://203.0.113.9:8765", "ws://evil.example.com:8765", "8.8.8.8", "ws://172.32.0.1:8765", "ws://100.128.0.1:8765"] {
            #expect(HomeServerPairing(address: away, code: "abc") == nil, "\(away)")
        }
        #expect(HomeServerPairing(address: "wss://captions.example.com", code: "abc") != nil)

        #expect(HomeServerPairing.isPairingLink(link))
        #expect(HomeServerPairing.isPairingLink(try #require(URL(string: "OZEN://Pair?code="))))
        #expect(!HomeServerPairing.isPairingLink(try #require(URL(string: "ozen://settings?address=wss://x.net&code=abc"))))
        #expect(!HomeServerPairing.isPairingLink(try #require(URL(string: "https://pair?address=wss://x.net&code=abc"))))
    }

    @Test("an internet address written as one number or with zero-padded parts is not taken for a computer at home")
    func numericHostsAreNotHome() {
        for away in [
            "ws://3405803785:8765",
            "ws://0xcb007109:8765",
            "ws://0XCB007109:8765",
            "ws://010.010.010.010:8765",
            "ws://0127.0.0.1:8765",
            "3405803785",
        ] {
            #expect(HomeServerPairing(address: away, code: "abc") == nil, "\(away)")
        }
        for home in ["ws://desktop:8765", "ws://pc2:8765", "ws://10.0.0.5:8765", "ws://192.168.0.10:8765"] {
            #expect(HomeServerPairing(address: home, code: "abc") != nil, "\(home)")
        }
    }

    @Test("unencrypted audio goes to this phone, the home network or the tailnet at the edges of each range, and nowhere just past them")
    func homeRangesEndWhereTheyShould() {
        for home in [
            "ws://localhost:8765",
            "ws://127.0.0.1:8765",
            "ws://169.254.10.20:8765",
            "ws://172.16.0.1:8765",
            "ws://172.31.255.255:8765",
            "ws://100.64.0.0:8765",
            "ws://router.lan:8765",
            "ws://pc.home.arpa:8765",
            "ws://DESKTOP.LOCAL:8765",
            "ws://[::1]:8765",
            "ws://[fd7a:115c:a1e0::1]:8765",
            "ws://[fe80::1]:8765",
        ] {
            #expect(HomeServerPairing(address: home, code: "abc") != nil, "\(home)")
        }
        for away in [
            "ws://100.63.255.255:8765",
            "ws://172.15.255.255:8765",
            "ws://192.169.0.1:8765",
            "ws://169.253.1.1:8765",
            "ws://11.0.0.1:8765",
            "ws://128.0.0.1:8765",
            "ws://10.0.0.256:8765",
            "ws://[2001:db8::1]:8765",
            "ws://[::ffff:8.8.8.8]:8765",
            "ws://local.example.com:8765",
            "ws://desktop.local.example.com:8765",
        ] {
            #expect(HomeServerPairing(address: away, code: "abc") == nil, "\(away)")
        }
    }

    @Test("Test connection says connected with the time it took, a refused code, no answer, or nothing set up yet")
    func connectionCheck() async {
        let ok = await engine(ScriptedSocket(helloReply: ready)).checkAvailability(languageCode: "he")
        #expect(HomeServerCheck(availability: ok, seconds: 0.0424) == .connected(milliseconds: 42))
        let refused = await engine(ScriptedSocket(helloReply: #"{"type":"error","code":"unauthorized","detail":""}"#)).checkAvailability(languageCode: "he")
        #expect(HomeServerCheck(availability: refused, seconds: 0.1) == .codeRefused)
        let silent = await engine(ScriptedSocket(helloReply: nil), handshakeSeconds: unansweredSeconds).checkAvailability(languageCode: "he")
        #expect(HomeServerCheck(availability: silent, seconds: 0.3) == .unreachable)
        let noCode = await engine(ScriptedSocket(helloReply: ready), token: nil).checkAvailability(languageCode: "he")
        #expect(HomeServerCheck(availability: noCode, seconds: 0) == .notSetUp)
        let noAddress = await engine(ScriptedSocket(helloReply: ready), address: "").checkAvailability(languageCode: "he")
        #expect(HomeServerCheck(availability: noAddress, seconds: 0) == .notSetUp)
    }

    @Test("Test connection on a saved plain ws:// address out on the internet says to use the wss:// one, not that the address is missing")
    func unencryptedFarAddressCheckNamesWss() async {
        let socket = ScriptedSocket(helloReply: ready)
        let far = await engine(socket, address: "ws://captions.example.org:8765").checkAvailability(languageCode: "he")
        #expect(HomeServerCheck(availability: far, seconds: 0) == .needsEncryptedAddress)
        #expect(await socket.sentTexts.isEmpty)
        for missing in ["", "two words"] {
            let check = await engine(ScriptedSocket(helloReply: ready), address: missing).checkAvailability(languageCode: "he")
            #expect(HomeServerCheck(availability: check, seconds: 0) == .notSetUp, "\(missing)")
        }
    }

    @Test("captions started with no code or no address end at once, saying which, without calling anyone")
    func captionsWithoutPairingEndWithTheReason() async {
        func firstError(token: String?, address: String) async -> (EngineUnavailability.Kind?, [String]) {
            let socket = ScriptedSocket(helloReply: ready)
            let (audio, feed) = AsyncStream<[Float]>.makeStream()
            feed.yield([Float](repeating: 0.1, count: 1600))
            feed.finish()
            let tokens = engine(socket, address: address, token: token).stream(languageCode: "he", audio: audio)
            var kind: EngineUnavailability.Kind?
            do {
                for try await _ in tokens {}
            } catch {
                kind = (error as? EngineUnavailability)?.kind
            }
            return (kind, await socket.sentTexts)
        }
        let (noCode, codeSent) = await firstError(token: nil, address: "10.0.0.5")
        #expect(noCode == .homeServerRejected)
        #expect(codeSent.isEmpty)
        let (blankCode, blankSent) = await firstError(token: "", address: "10.0.0.5")
        #expect(blankCode == .homeServerRejected)
        #expect(blankSent.isEmpty)
        let (noAddress, addressSent) = await firstError(token: "1234", address: "")
        #expect(noAddress == .homeServerUnreachable)
        #expect(addressSent.isEmpty)
    }

    @Test("Test connection says a computer that cannot caption the language answered, and which language, not that there was no answer")
    func testConnectionNamesTheLanguage() async {
        let reply = #"{"type":"error","code":"unsupported_language","detail":""}"#
        let availability = await engine(ScriptedSocket(helloReply: reply)).checkAvailability(languageCode: "xx")
        #expect(HomeServerCheck(availability: availability, seconds: 0.1) == .languageNotCovered)
        let silent = await engine(ScriptedSocket(helloReply: nil), handshakeSeconds: unansweredSeconds).checkAvailability(languageCode: "he")
        #expect(HomeServerCheck(availability: silent, seconds: 0.3) == .unreachable)
    }

    @Test("a computer with every session taken is said to be busy, not to have answered wrongly, and is retried")
    func busyIsSaidPlainly() async {
        let reply = #"{"type":"error","code":"busy","detail":""}"#
        let availability = await engine(ScriptedSocket(helloReply: reply)).checkAvailability(languageCode: "he")
        #expect(HomeServerCheck(availability: availability, seconds: 0.1) == .busy)
        let why = availability.unavailability
        #expect(why?.kind == .homeServerUnreachable)
        #expect(HomeServer.busy(why))
        #expect(!HomeServer.busy(EngineUnavailability(kind: .homeServerUnreachable, detail: "no answer")))
        #expect(AutoRecoveryPolicy.schedule(for: PipelineFailure(kind: .engineUnavailable, detail: "", engineUnavailability: why)) == .glitch)
        Localization.$override.withValue(.english) {
            let text = "The home computer is busy with other phones. Ozen tries again in a moment."
            #expect(HomeServer.answeredWronglyText(detail: why?.detail) == text)
            #expect(HomeServer.busyText() == text)
            #expect(HomeServer.addressCoverDetail(detail: why?.detail) == text + " · Tap to pause")
        }
    }

    @Test("a computer that turns the phone away for any reason but the code, or answers something else, is not answering; only a refused code needs a person")
    func otherRefusalsAreNotACodeProblem() async {
        for reply in [
            #"{"type":"error","code":"bad_request","detail":"hello expected"}"#,
            #"{"type":"text","utterance":0,"text":"שלום","final":false}"#,
            #"{"type":"report_saved","name":"report.txt"}"#,
            "not json",
        ] {
            let availability = await engine(ScriptedSocket(helloReply: reply)).checkAvailability(languageCode: "he")
            #expect(HomeServerCheck(availability: availability, seconds: 0.1) == .answeredWrongly, "\(reply)")
            guard case .unavailable(let why) = availability else {
                Issue.record("\(reply) was taken for a working computer")
                continue
            }
            #expect(why.kind == .homeServerUnreachable, "\(reply)")
        }
    }

    @Test("a computer that answered with an error code or something else is told apart from one that did not answer, and is still retried")
    func answeredWronglyIsNamed() async {
        for reply in [
            #"{"type":"error","code":"bad_request","detail":"hello expected"}"#,
            #"{"type":"report_saved","name":"report.txt"}"#,
            "not json",
        ] {
            let availability = await engine(ScriptedSocket(helloReply: reply)).checkAvailability(languageCode: "he")
            #expect(HomeServer.answeredWrongly(availability.unavailability), "\(reply)")
            #expect(availability.unavailability?.kind == .homeServerUnreachable, "\(reply)")
            #expect(AutoRecoveryPolicy.schedule(for: PipelineFailure(kind: .engineUnavailable, detail: "", engineUnavailability: availability.unavailability)) == .glitch, "\(reply)")
            var chosen = AppSettings.default
            chosen.engine = .homeServer
            let failure = PipelineFailure(kind: .engineUnavailable, detail: "", engineUnavailability: availability.unavailability)
            #expect(CloudCover.phoneSettings(replacing: chosen, after: failure)?.engine == .whisperKit, "\(reply)")
        }
        let silent = await engine(ScriptedSocket(helloReply: nil), handshakeSeconds: unansweredSeconds).checkAvailability(languageCode: "he")
        #expect(!HomeServer.answeredWrongly(silent.unavailability))
        #expect(!HomeServer.answeredWrongly(await engine(nil).checkAvailability(languageCode: "he").unavailability))
        let refused = await engine(ScriptedSocket(helloReply: #"{"type":"error","code":"unauthorized","detail":""}"#)).checkAvailability(languageCode: "he")
        #expect(!HomeServer.answeredWrongly(refused.unavailability))
    }

    @Test("a language the computer cannot caption has its own cause: not answered wrongly, not no answer, and no retry")
    func unsupportedLanguageIsNamed() async {
        let reply = #"{"type":"error","code":"unsupported_language","detail":""}"#
        let availability = await engine(ScriptedSocket(helloReply: reply)).checkAvailability(languageCode: "xx")
        #expect(HomeServer.languageNotCovered(availability.unavailability))
        #expect(!HomeServer.answeredWrongly(availability.unavailability))
        #expect(availability.unavailability?.kind == .homeServerUnreachable)
        let failure = PipelineFailure(kind: .engineUnavailable, detail: "", engineUnavailability: availability.unavailability)
        #expect(AutoRecoveryPolicy.schedule(for: failure) == .never)
        var chosen = AppSettings.default
        chosen.engine = .homeServer
        #expect(CloudCover.phoneSettings(replacing: chosen, after: failure)?.engine == .whisperKit)
        #expect(!HomeServer.languageNotCovered(await engine(ScriptedSocket(helloReply: nil), handshakeSeconds: unansweredSeconds).checkAvailability(languageCode: "he").unavailability))
    }

    @Test("a connection that stops answering pings is given up on within seconds, even in silence; one that answers is kept")
    func deadPathIsDropped() async throws {
        func run(answering: Bool) async throws -> (Error?, Int) {
            let socket = ScriptedSocket(helloReply: ready)
            await socket.setAnswersPings(answering)
            // Pinged every 0.05 s and given 1 s to answer, by a clock that
            // moves only when the test moves it, so a ping answered at once
            // can't be taken for a lost one however late a busy machine
            // hands the answer back (it was given 1 s of real time).
            let clock = SteppedClock()
            let server = HomeServerEngine(
                address: "10.0.0.5", token: { "1234" }, connector: Connector(socket: socket), handshakeSeconds: answeredSeconds,
                pingSeconds: 0.05, pongSeconds: 1, now: { clock.now }, heartbeatSleep: { try await clock.sleep($0) }
            )
            let (audio, feed) = AsyncStream<[Float]>.makeStream()
            let tokens = server.stream(languageCode: "he", audio: audio)
            let ended = Task { () -> Error? in
                do {
                    for try await _ in tokens {}
                    return nil
                } catch {
                    return error
                }
            }
            // Three seconds of quiet sound, a twentieth of a second with
            // each check. Time moves on only once the engine has taken in
            // the answer to its last ping (the computer answers at once),
            // or, from the silent computer, once the first ping has reached
            // it.
            let quiet = [Float](repeating: 0.0005, count: 800)
            while clock.time < .seconds(3) {
                feed.yield(quiet)
                let stepped = await clock.step(until: { await socket.isClosed }, when: {
                    if answering { return await !server.pingOutstanding }
                    return await socket.pings > 0 || clock.time == .zero
                })
                guard stepped else { break }
            }
            feed.finish()
            return (await ended.value, await socket.pings)
        }
        let (dead, deadPings) = try await run(answering: false)
        #expect((dead as? EngineUnavailability)?.kind == .homeServerUnreachable)
        #expect((dead as? EngineUnavailability)?.detail.contains("ping") == true, "\(String(describing: dead))")
        #expect(deadPings == 1)
        let (alive, alivePings) = try await run(answering: true)
        #expect(alive == nil)
        #expect(alivePings >= 10)
    }

    @Test("an unanswered ping gives the connection up once its answer is overdue, not at the next ping after that")
    func overduePongEndsOnTime() async throws {
        let socket = ScriptedSocket(helloReply: ready)
        await socket.setAnswersPings(false)
        // A ping every 2 s, overdue after 2.05 s: given up 2.05 s after the
        // ping, where waiting for the next ping's turn made it 4 s. Timed by
        // a clock that moves only when the test moves it: in real time a
        // busy machine woke the engine, or let the test look, a second and
        // more late (CI, 4 cores).
        let clock = SteppedClock()
        let server = HomeServerEngine(
            address: "10.0.0.5", token: { "1234" }, connector: Connector(socket: socket), handshakeSeconds: answeredSeconds,
            pingSeconds: 2, pongSeconds: 2.05, now: { clock.now }, heartbeatSleep: { try await clock.sleep($0) }
        )
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        defer { feed.finish() }
        let ended = Task { () -> Error? in
            do {
                for try await _ in server.stream(languageCode: "he", audio: audio) {}
                return nil
            } catch {
                return error
            }
        }
        // The first check sends the ping; time moves on only once it is out.
        #expect(await clock.step(until: { await socket.isClosed }))
        let pingedAt = clock.time
        while clock.time < .seconds(60) {
            guard await clock.step(until: { await socket.isClosed }, when: { await socket.pings == 1 }) else { break }
        }
        // An engine that never gave the connection up waits on a clock
        // nobody moves now: without the end of the audio, which closes the
        // connection, the wait below held the whole run for good.
        feed.finish()
        let error = await ended.value
        if error == nil { Issue.record("the connection was kept") }
        #expect((error as? EngineUnavailability)?.kind == .homeServerUnreachable)
        #expect(await socket.isClosed)
        let waited = clock.time - pingedAt
        #expect(waited >= .seconds(2.05) && waited < .seconds(3.3), "\(waited)")
    }

    @Test("a pairing link that lost its slashes on the way is still recognised as one, so the phone can say it's damaged")
    func damagedPairingLink() throws {
        #expect(HomeServerPairing.isPairingLink(try #require(URL(string: "ozen://pair?address=wss://x.net&code=abc"))))
        #expect(HomeServerPairing.isPairingLink(try #require(URL(string: "ozen:pair?address=wss://x.net&code=abc"))))
        #expect(!HomeServerPairing.isPairingLink(try #require(URL(string: "ozen://settings"))))
        #expect(!HomeServerPairing.isPairingLink(try #require(URL(string: "ozen:settings"))))
        #expect(!HomeServerPairing.isPairingLink(try #require(URL(string: "https://example.com/pair"))))
    }

    @Test("a pairing link that lost its slashes on the way still pairs, checked like any other")
    func slashlessPairingLink() throws {
        func pairing(_ link: String) throws -> HomeServerPairing? {
            HomeServerPairing(url: try #require(URL(string: link)))
        }
        let pin = "EqUZTsqNgJ8Ol0fkhpLbMwToY-7X9n7_oEzJ2hZACBk"
        let whole = try #require(try pairing("ozen://pair?address=wss://192.168.1.20:8766&code=example-code-123&pin=\(pin)"))
        for link in [
            "ozen:pair?address=wss://192.168.1.20:8766&code=example-code-123&pin=\(pin)",
            "OZEN:Pair/?address=wss%3A%2F%2F192.168.1.20%3A8766&code=example-code-123&pin=\(pin)",
        ] {
            #expect(try pairing(link) == whole, "\(link)")
        }
        #expect(try pairing("ozen:pair?address=wss://desktop.tail.ts.net&code=example-code-123")?.address == "wss://desktop.tail.ts.net")
        #expect(HomeServerPairing.isRefusedLink(try #require(URL(string: "ozen:pair?address=192.168.1.20&code=example-code-123"))))
        for link in [
            "ozen:pair?address=wss://192.168.1.20:8766&code=",
            "ozen:pair?address=ws://8.8.8.8:8765&code=example-code-123",
            "ozen:pair",
            "ozen:pairing?address=wss://192.168.1.20:8766&code=example-code-123",
            "ozen:settings?address=wss://192.168.1.20:8766&code=example-code-123",
            "ozen:/pair?address=wss://192.168.1.20:8766&code=example-code-123",
        ] {
            #expect(try pairing(link) == nil, "\(link)")
        }
    }

    @Test("a link cut off after its pin's name doesn't pair without the pin it asked for")
    func pinCutOff() throws {
        for link in [
            "ozen://pair?address=wss://192.168.1.20:8766&code=example-code-123&pin",
            "ozen:pair?address=wss://192.168.1.20:8766&code=example-code-123&pin",
            "ozen://pair?address=wss://192.168.1.20:8766&pin&code=example-code-123",
        ] {
            let url = try #require(URL(string: link))
            #expect(HomeServerPairing(url: url) == nil, "\(link)")
            #expect(HomeServerPairing.isPairingLink(url), "\(link)")
        }
        let unpinned = try #require(URL(string: "ozen://pair?address=wss://desktop.tail.ts.net&code=example-code-123"))
        #expect(try #require(HomeServerPairing(url: unpinned)).pin == nil)
    }

    @Test("the address field keeps what was typed when its row comes back, and otherwise shows the saved address")
    func addressFieldOnReturn() {
        #expect(HomeServer.addressField(draft: "", loaded: "", saved: "10.0.0.5") == "10.0.0.5")
        #expect(HomeServer.addressField(draft: "192.168.1.", loaded: "10.0.0.5", saved: "10.0.0.5") == "192.168.1.")
        #expect(HomeServer.addressField(draft: "10.0.0.5", loaded: "10.0.0.5", saved: "wss://pc.example.ts.net") == "wss://pc.example.ts.net")
    }

    @Test("an address typed but never saved is kept as Settings closes, unless it is unchanged, empty or not an address")
    func unsavedAddress() {
        #expect(HomeServer.unsavedAddress(draft: " wss://pc.example.ts.net\n", saved: "10.0.0.5") == "wss://pc.example.ts.net")
        #expect(HomeServer.unsavedAddress(draft: "192.168.1.20", saved: "") == "192.168.1.20")
        #expect(HomeServer.unsavedAddress(draft: "10.0.0.5 ", saved: "10.0.0.5") == nil)
        #expect(HomeServer.unsavedAddress(draft: "", saved: "10.0.0.5") == nil)
        #expect(HomeServer.unsavedAddress(draft: "my computer", saved: "10.0.0.5") == nil)
    }

    @Test("audio goes out as little-endian 16-bit samples, clipped, with a broken sample sent as silence")
    func pcm() {
        let bytes = [UInt8](HomeServer.pcm16([0, 1, -1, 2, .nan]))
        #expect(bytes == [0, 0, 0xFF, 0x7F, 0x01, 0x80, 0xFF, 0x7F, 0, 0])
        // Below -1 too: unclipped, -2 would not fit in 16 bits and stop the app.
        #expect([UInt8](HomeServer.pcm16([-2])) == [0x01, 0x80])
    }

    @Test("a server that stays connected but never answers speech is given up on, so the phone's own model can take over; silence alone never is", .timeLimit(.minutes(1)))
    func stuckServerIsDropped() async throws {
        func run(_ chunk: [Float], replyEvery: Int?, socket: ScriptedSocket = ScriptedSocket(helloReply: ready), reply: @escaping (Int) -> String = { text($0, "", final: true) }) async throws -> Error? {
            let server = HomeServerEngine(address: "10.0.0.5", token: { "1234" }, connector: Connector(socket: socket), handshakeSeconds: answeredSeconds, stallSeconds: 2)
            let (audio, feed) = AsyncStream<[Float]>.makeStream()
            let tokens = server.stream(languageCode: "he", audio: audio)
            let quiet = [Float](repeating: 0.0005, count: 1600)
            for _ in 0..<10 { feed.yield(quiet) }
            for index in 0..<40 {
                feed.yield(chunk)
                if let every = replyEvery, index % every == 0 {
                    await socket.until { $0.sentBytes >= (10 + index + 1) * 3200 }
                    await socket.deliver(reply(index))
                }
            }
            feed.finish()
            do {
                for try await _ in tokens {}
                return nil
            } catch {
                return error
            }
        }
        let loud = (0..<1600).map { Float(0.3 * sin(Double($0) * 0.3)) }
        let quiet = [Float](repeating: 0.0005, count: 1600)
        let stuckSocket = ScriptedSocket(helloReply: ready)
        let stuck = try await run(loud, replyEvery: nil, socket: stuckSocket)
        #expect((stuck as? EngineUnavailability)?.kind == .homeServerUnreachable)
        #expect((stuck as? EngineUnavailability)?.detail.contains("no reply") == true, "\(String(describing: stuck))")
        // Given up on while the speech went on, not once the audio ended:
        // a hung computer still answers pings, and the audio never ends.
        #expect(await !stuckSocket.sentTexts.contains(HomeServer.end))
        // And only once stallSeconds of 16 kHz speech went out after the
        // first speech chunk: the 10 quiet chunks, that one, and 2 s more.
        #expect(await stuckSocket.sentBytes == (10 + 1 + 20) * 3200)
        #expect(try await run(quiet, replyEvery: nil) == nil)
        #expect(try await run(loud, replyEvery: 5) == nil)
        let garbage = try await run(loud, replyEvery: 5) { _ in "<html>502 Bad Gateway</html>" }
        #expect((garbage as? EngineUnavailability)?.kind == .homeServerUnreachable)
    }

    @Test("a fan turning up in a quiet room is not speech the computer failed to answer", .timeLimit(.minutes(1)))
    func louderFanIsNotUnansweredSpeech() async throws {
        let socket = ScriptedSocket(helloReply: ready)
        let server = HomeServerEngine(address: "10.0.0.5", token: { "1234" }, connector: Connector(socket: socket), handshakeSeconds: answeredSeconds, stallSeconds: 2)
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        let tokens = server.stream(languageCode: "he", audio: audio)
        // Six quiet seconds, six in which the fan gets 12 dB louder, four at
        // that level, in pieces the size some Bluetooth microphones give.
        for index in 0..<160 {
            let level = 0.0008 * pow(10, Double(min(max(index - 60, 0), 60)) * 0.2 / 20)
            feed.yield([Float](repeating: Float(level), count: 1600))
        }
        feed.finish()
        for try await _ in tokens {}
        #expect(await socket.sentBytes == 160 * 3200)
    }

    @Test("only voiced blocks on the wire count toward the stall limit", .timeLimit(.minutes(1)))
    func unansweredSpeechOnTheWire() async {
        func send(_ sample: (Int) -> Float) async -> (Error?, Int) {
            let socket = ScriptedSocket(helloReply: ready)
            let server = HomeServerEngine(address: "10.0.0.5", token: { "1234" }, connector: Connector(socket: socket), handshakeSeconds: answeredSeconds, stallSeconds: 2)
            let (audio, feed) = AsyncStream<[Float]>.makeStream()
            let tokens = server.stream(languageCode: "he", audio: audio)
            for index in 0..<45 {
                feed.yield((0..<1600).map { sample(index * 1600 + $0) })
            }
            feed.finish()
            do {
                for try await _ in tokens {}
                return (nil, await socket.sentBytes)
            } catch {
                return (error, await socket.sentBytes)
            }
        }

        let burst = await send { $0 < 688 ? 0.3 : 0 }
        #expect(burst.0 == nil)
        #expect(burst.1 == 45 * 3200)
        let quiet = await send { $0.isMultiple(of: 2) ? 33.0 / 32768 : -33.0 / 32768 }
        #expect(quiet.0 == nil)
        #expect(quiet.1 == 45 * 3200)
        let stuck = await send { ($0 / 688).isMultiple(of: 2) ? 0.3 : 0 }
        #expect((stuck.0 as? EngineUnavailability)?.kind == .homeServerUnreachable)
        #expect(stuck.1 == 40 * 3200)
    }

    @Test("a computer that says why it closed after ready is told apart from one that cannot be reached, and is still retried")
    func closeReasonIsNamed() async {
        for code in ["transcription_failed", "models_unavailable"] {
            let socket = ScriptedSocket(helloReply: ready)
            let server = HomeServerEngine(address: "10.0.0.5", token: { "1234" }, connector: Connector(socket: socket), handshakeSeconds: answeredSeconds)
            let (audio, feed) = AsyncStream<[Float]>.makeStream()
            let tokens = server.stream(languageCode: "he", audio: audio)
            let reading = Task { () -> Error? in
                do {
                    for try await _ in tokens {}
                    return nil
                } catch {
                    return error
                }
            }
            feed.yield([Float](repeating: 0.0005, count: 1600))
            await socket.until { $0.sentBytes > 0 }
            await socket.deliver(#"{"type":"error","code":"\#(code)","detail":""}"#)
            await socket.drop()
            let why = await reading.value as? EngineUnavailability
            feed.finish()
            #expect(why?.kind == .homeServerUnreachable, "\(code)")
            #expect(HomeServer.answeredWrongly(why), "\(code): \(String(describing: why))")
            #expect(why?.detail.contains(code) == true, "\(code)")
        }
    }

    @Test("a connection that closes with no word from the computer still counts as unreachable")
    func silentCloseStaysUnreachable() async {
        let socket = ScriptedSocket(helloReply: ready)
        let server = HomeServerEngine(address: "10.0.0.5", token: { "1234" }, connector: Connector(socket: socket), handshakeSeconds: answeredSeconds)
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        let tokens = server.stream(languageCode: "he", audio: audio)
        let reading = Task { () -> Error? in
            do {
                for try await _ in tokens {}
                return nil
            } catch {
                return error
            }
        }
        try? await Task.sleep(for: .milliseconds(100))
        await socket.drop()
        let why = await reading.value as? EngineUnavailability
        feed.finish()
        #expect(why?.kind == .homeServerUnreachable)
        #expect(!HomeServer.answeredWrongly(why))
    }

    @Test("a diagnostics report goes to the server, which says it kept it; a server that doesn't answer is a failure")
    func sendsReport() async {
        let saving = ScriptedSocket(helloReply: ready)
        await saving.setReportReply(#"{"type":"report_saved","name":"20260926-2100.txt"}"#)
        #expect(await engine(saving).sendReport("levels -40 dB", languageCode: "he"))
        let sent = await saving.sentTexts
        #expect(sent.first?.contains(#""purpose":"report""#) == true)
        #expect(sent.contains(HomeServer.report("levels -40 dB")))

        #expect(await engine(ScriptedSocket(helloReply: ready), handshakeSeconds: unansweredSeconds).sendReport("x", languageCode: "he") == false)
        #expect(await engine(ScriptedSocket(helloReply: ready), token: nil).sendReport("x", languageCode: "he") == false)
    }

    @Test("the Settings beam goes to the server in the hello; without one the hello leaves it to the server")
    func helloCarriesBeam() async {
        let chosen = ScriptedSocket(helloReply: ready)
        _ = await engine(chosen, beam: 2).checkAvailability(languageCode: "he")
        #expect(await chosen.sentTexts.first?.contains(#""beam":2"#) == true)

        let unset = ScriptedSocket(helloReply: ready)
        _ = await engine(unset).checkAvailability(languageCode: "he")
        let hello = await unset.sentTexts.first ?? ""
        #expect(hello.contains(#""type":"hello""#))
        #expect(!hello.contains("beam"))
    }

    @Test("a name added while captions stream reaches the server at once, as a vocabulary frame", .timeLimit(.minutes(1)))
    func vocabularyMidStream() async throws {
        let socket = ScriptedSocket(helloReply: ready)
        let server = engine(socket)
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        let tokens = server.stream(languageCode: "he", audio: audio)
        feed.yield([0.1])
        await socket.until { $0.sentBytes > 0 }
        await server.setVocabulary(["Ruti"])
        #expect(await socket.sentTexts.last == HomeServer.vocabularyUpdate(["Ruti"]))
        #expect(HomeServer.vocabularyUpdate(["Ruti"]) == #"{"terms":["Ruti"],"type":"vocabulary"}"#)
        feed.finish()
        for try await _ in tokens {}
    }

    @Test("a name added while the connection is still being set up reaches the server once it is ready", .timeLimit(.minutes(1)))
    func vocabularyDuringHandshake() async throws {
        let socket = ScriptedSocket(helloReply: nil)
        let server = engine(socket)
        await server.setVocabulary(["Avi"])
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        let tokens = server.stream(languageCode: "he", audio: audio)
        await socket.until { !$0.sentTexts.isEmpty }
        #expect(await socket.sentTexts.first?.contains("Avi") == true)
        await server.setVocabulary(["Avi", "Ruti"])
        await socket.deliver(ready)
        feed.yield([0.1])
        await socket.until { $0.sentTexts.contains(HomeServer.vocabularyUpdate(["Avi", "Ruti"])) }
        #expect(await socket.sentTexts.contains(HomeServer.vocabularyUpdate(["Avi", "Ruti"])))
        feed.finish()
        for try await _ in tokens {}
    }

    @Test("a server that answers ready is available, and the hello carries the code, language and names")
    func pairs() async throws {
        let socket = ScriptedSocket(helloReply: ready)
        let server = engine(socket)
        await server.setVocabulary(["Ruti"])
        #expect(await server.checkAvailability(languageCode: "he") == .available)
        let hello = try #require(await socket.sentTexts.first)
        #expect(hello.contains(#""token":"1234""#))
        #expect(hello.contains(#""language":"he""#))
        #expect(hello.contains("Ruti"))
        #expect(hello.contains(#""purpose":"check""#))
        #expect(hello.contains(#""client":"Ozen 36, iOS 18.2""#))
        #expect(await socket.isClosed)
    }

    @Test("an approval is trusted for a quick restart, but a start long after the computer was last heard checks it again")
    func staleApprovalCheckedAgain() async throws {
        let socket = ScriptedSocket(helloReply: ready)
        // A clock the test moves: in real time a busy machine let more than
        // the 0.3 s pass between the first check and the quick restart.
        let clock = SteppedClock()
        let server = HomeServerEngine(
            address: "10.0.0.5", token: { "1234" }, connector: Connector(socket: socket), handshakeSeconds: answeredSeconds,
            approvalSeconds: 0.3, now: { clock.now }
        )
        #expect(await server.checkAvailability(languageCode: "he") == .available)
        #expect(await socket.isClosed)
        clock.advance(by: .milliseconds(200))
        #expect(await server.checkAvailability(languageCode: "he") == .available)
        clock.advance(by: .milliseconds(200))
        #expect(await server.checkAvailability(languageCode: "he").unavailability?.kind == .homeServerUnreachable)
    }

    @Test("a refused pairing code needs a person; a silent, missing or unparseable server is unreachable")
    func refusals() async {
        let refused = ScriptedSocket(helloReply: #"{"type":"error","code":"unauthorized","detail":""}"#)
        #expect(await engine(refused).checkAvailability(languageCode: "he").unavailability?.kind == .homeServerRejected)
        #expect(await engine(ScriptedSocket(helloReply: ready), token: nil).checkAvailability(languageCode: "he").unavailability?.kind == .homeServerRejected)

        let silent = ScriptedSocket(helloReply: nil)
        #expect(await engine(silent, handshakeSeconds: unansweredSeconds).checkAvailability(languageCode: "he").unavailability?.kind == .homeServerUnreachable)
        #expect(await silent.isClosed)
        #expect(await engine(nil).checkAvailability(languageCode: "he").unavailability?.kind == .homeServerUnreachable)
        #expect(await engine(ScriptedSocket(helloReply: ready), address: "http://x").checkAvailability(languageCode: "he").unavailability?.kind == .homeServerUnreachable)
    }

    @Test("A skip with no preview shows a gap without cutting the next sentence", .timeLimit(.minutes(1)))
    func gapAlone() async throws {
        let socket = ScriptedSocket(helloReply: ready, afterEnd: [
            #"{"type":"skipped","seconds":2,"end_s":2}"#,
            #"{"type":"text","utterance":0,"text":"Please call me","final":true,"start_s":3,"end_s":4}"#,
        ])
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        let tokens = engine(socket).stream(languageCode: "he", audio: audio)
        feed.yield(Array(repeating: 0.1, count: 64_000))
        feed.finish()
        var heard: [TranscriptToken] = []
        for try await token in tokens { heard.append(token) }
        #expect(heard.map(\.text) == ["[…]", "Please call me"])
        #expect(heard.allSatisfy { $0.isFinal && !$0.isCutOff })
        #expect(heard.last?.speechStartSample == 48_000)
    }

    @Test("a skip cuts only the open line and leaves a visible gap", .timeLimit(.minutes(1)))
    func slowComputerGap() async throws {
        let socket = ScriptedSocket(helloReply: ready)
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        var iterator = engine(socket).stream(languageCode: "he", audio: audio).makeAsyncIterator()
        await socket.until { !$0.sentTexts.isEmpty }
        await socket.deliver(text(0, "shalom", final: false))
        await socket.deliver(#"{"type":"behind","seconds":24}"#)
        await socket.deliver(#"{"type":"skipped","seconds":95,"end_s":102.0}"#)
        await socket.deliver(text(0, "shalom", final: true))
        await socket.deliver(text(1, "ma nishma", final: false))
        await socket.deliver(#"{"type":"behind","seconds":0}"#)
        await socket.deliver(text(1, "ma nishma savta", final: true))
        var tokens: [TranscriptToken] = []
        while tokens.last?.text != "ma nishma savta", let token = try await iterator.next() { tokens.append(token) }
        #expect(tokens.map(\.text) == ["shalom", "shalom…", "[…]", "ma nishma", "ma nishma savta"])
        #expect(tokens.map(\.isFinal) == [false, true, true, false, true])
        #expect(tokens.map(\.isCutOff) == [false, true, false, false, false])
        try #require(tokens.count == 5)
        #expect(tokens[0].utteranceID == tokens[1].utteranceID && tokens[3].utteranceID == tokens[4].utteranceID)
        #expect(tokens[1].utteranceID != tokens[3].utteranceID)
        feed.finish()
        await socket.close()
    }

    @Test("replies become tokens: one id per line, a new id for the next, an empty final keeps the words, the end closes cleanly", .timeLimit(.minutes(1)))
    func streams() async throws {
        let socket = ScriptedSocket(helloReply: ready, afterEnd: [text(1, "", final: true)])
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        let tokens = engine(socket).stream(languageCode: "he", audio: audio)
        var iterator = tokens.makeAsyncIterator()
        await socket.until { !$0.sentTexts.isEmpty }

        await socket.deliver(text(0, "shalom", final: false))
        let live = try #require(try await iterator.next())
        await socket.deliver(text(0, "shalom savta", final: true))
        let final = try #require(try await iterator.next())
        #expect(live.utteranceID == final.utteranceID)
        #expect(!live.isFinal && final.isFinal && final.text == "shalom savta")

        await socket.deliver(text(0, "shalom savta", final: false))
        await socket.deliver(text(1, "ma nishma", final: false))
        let next = try #require(try await iterator.next())
        #expect(next.utteranceID != final.utteranceID)
        #expect(next.text == "ma nishma")

        feed.yield([0.1, 0.2, 0.3])
        feed.finish()
        let kept = try #require(try await iterator.next())
        #expect(kept.utteranceID == next.utteranceID && kept.isFinal && kept.text == "ma nishma")
        #expect(try await iterator.next() == nil)
        #expect(await socket.sentBytes == 6)
        #expect(await socket.sentTexts.last == HomeServer.end)
        #expect(await socket.sentTexts.first?.contains(#""purpose":"captions""#) == true)
    }

    @Test("the home computer keeps a preview without counting a lost line", .timeLimit(.minutes(1)))
    func countedPreview() async throws {
        let dropped = DroppedLines()
        let socket = ScriptedSocket(helloReply: ready, afterEnd: [text(0, "תודה שצפיתם", final: true)])
        let engine = HomeServerEngine(address: "10.0.0.5", token: { "1234" }, connector: Connector(socket: socket), droppedLines: dropped)
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        var iterator = engine.stream(languageCode: "he", audio: audio).makeAsyncIterator()
        await socket.until { !$0.sentTexts.isEmpty }
        await socket.deliver(text(0, "שלום", final: false))
        #expect(try await iterator.next()?.text == "שלום")
        feed.finish()
        let kept = try #require(try await iterator.next())
        #expect(kept.isFinal && kept.text == "שלום")
        #expect(try await iterator.next() == nil)
        #expect(dropped.summary == DroppedLines().summary)
    }

    @Test("Only a marked time limit links the next home caption", .timeLimit(.minutes(1)))
    func forcedCut() async throws {
        let socket = ScriptedSocket(helloReply: ready, afterEnd: [
            #"{"type":"text","utterance":0,"text":"show your boarding","final":true,"forced_cut":true}"#,
            text(1, "pass at the gate", final: true),
            text(2, "thank you very much", final: true),
        ])
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        let tokens = engine(socket).stream(languageCode: "en", audio: audio)
        feed.finish()
        var heard: [TranscriptToken] = []
        for try await token in tokens { heard.append(token) }
        try #require(heard.count == 3)
        #expect(heard[1].continuesAfterCut == heard[0].utteranceID)
        #expect(heard[2].continuesAfterCut == nil)
    }

    @Test("Delayed home captions follow final audio boundaries even across empty and filtered lines", .timeLimit(.minutes(1)))
    func delayedSpeechBounds() async throws {
        let socket = ScriptedSocket(helloReply: ready, afterEnd: [
            text(0, "See you tomorrow", final: false, endSeconds: 3.5),
            text(0, "", final: true, endSeconds: 3.3),
            text(1, "", final: true, endSeconds: 4),
            text(2, "תודה שצפיתם", final: true, endSeconds: 5.125),
            text(2, "Too late", final: true, endSeconds: 6),
            text(3, "Please call me", final: false, endSeconds: 7.5),
        ])
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        let tokens = engine(socket).stream(languageCode: "he", audio: audio)
        feed.yield(Array(repeating: 0.1, count: 119_992))
        feed.finish()
        var heard: [TranscriptToken] = []
        for try await token in tokens { heard.append(token) }
        #expect(heard.map(\.text) == ["See you tomorrow", "See you tomorrow", "Please call me", CaptionStabilizer.markingCutOff("Please call me")])
        #expect(heard.map(\.speechStartSample) == [0, 0, 82_000, 82_000])
        #expect(heard.map(\.speechEndSample) == [56_000, 52_800, 119_992, 119_992])
    }

    @Test("An unknown, backwards or future final loses timing until the next valid boundary", .timeLimit(.minutes(1)))
    func unreliableSpeechBounds() async throws {
        let ends: [Double?] = [2, 1, 1.5, 3, 4, nil, 5, 6, 8.001, 7, 8]
        let frames = ends.enumerated().map { text($0.offset, "Please call me", final: true, endSeconds: $0.element) }
        let socket = ScriptedSocket(helloReply: ready, afterEnd: frames)
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        let tokens = engine(socket).stream(languageCode: "he", audio: audio)
        feed.yield(Array(repeating: 0.1, count: 128_000))
        feed.finish()
        var heard: [TranscriptToken] = []
        for try await token in tokens { heard.append(token) }
        #expect(heard.map(\.speechStartSample) == [0, nil, nil, nil, 48_000, nil, nil, 80_000, nil, nil, 112_000])
        #expect(heard.map(\.speechEndSample) == [32_000, nil, nil, nil, 64_000, nil, nil, 96_000, nil, nil, 128_000])
    }

    @Test("Invalid optional home timing never discards the words")
    func invalidEndSeconds() {
        for value in ["null", "true", #""1.2""#, "0", "-1", "1e30", "1e308"] {
            let frame = #"{"type":"text","utterance":0,"text":"Hello","final":true,"end_s":\#(value)}"#
            #expect(HomeServerMessage(json: frame) == .text(utterance: 0, text: "Hello", isFinal: true, confidence: nil, segments: nil))
        }
    }

    @Test("after a long conversation, a late frame for a line just finished still isn't shown again", .timeLimit(.minutes(1)))
    func lateFrameAfterManyLines() async throws {
        let socket = ScriptedSocket(helloReply: ready)
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        let tokens = engine(socket).stream(languageCode: "he", audio: audio)
        var iterator = tokens.makeAsyncIterator()
        await socket.until { !$0.sentTexts.isEmpty }
        // Past 200 finished lines the oldest are forgotten, to keep the
        // memory small; the latest hundred are still recognized.
        for number in 0...200 {
            await socket.deliver(text(number, "shalom \(number)", final: true))
            _ = try #require(try await iterator.next())
        }
        await socket.deliver(text(200, "shalom 200", final: false))
        await socket.deliver(text(150, "shalom 150", final: true))
        await socket.deliver(text(201, "ma nishma", final: false))
        let next = try #require(try await iterator.next())
        #expect(next.text == "ma nishma")
        feed.finish()
        while try await iterator.next() != nil {}
    }

    @Test("a text frame's sureness, which marks an unsure line, and its per-segment numbers are read; a frame without them still parses")
    func segmentsParse() {
        let frame = #"{"type":"text","utterance":2,"text":"כן","final":true,"confidence":0.8,"segments":[{"text":"כן","no_speech":0.1,"logprob":-0.3,"compression":1.2}]}"#
        guard case .text(_, _, _, let confidence, let segments, _, _, _, _)? = HomeServerMessage(json: frame) else {
            Issue.record("not a text frame")
            return
        }
        #expect(confidence == 0.8)
        #expect(segments == [WhisperSegmentSummary(text: "כן", noSpeechProb: 0.1, avgLogprob: -0.3, compressionRatio: 1.2)])
        guard case .text(_, _, _, let unscored, let none, let end, _, _, _)? = HomeServerMessage(json: #"{"type":"text","utterance":0,"text":"כן","final":true}"#) else {
            Issue.record("not a text frame")
            return
        }
        #expect(unscored == nil)
        #expect(none == nil)
        #expect(end == nil)
    }

    @Test("the first frame says hello as the server reads it: version, token, language, the names list, why the phone came and which phone, the beam only when picked")
    func helloAsTheServerReadsIt() throws {
        func fields(_ text: String) throws -> NSDictionary {
            try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? NSDictionary)
        }
        let hello = try fields(HomeServer.hello(token: "t", languageCode: "he", vocabulary: ["Ruti", "אבי"], purpose: "report", client: "Ozen 1 (1), iOS 26", beam: 5))
        #expect(hello == [
            "type": "hello", "version": HomeServer.protocolVersion, "token": "t", "language": "he",
            "vocabulary": ["Ruti", "אבי"], "purpose": "report", "client": "Ozen 1 (1), iOS 26", "beam": 5,
        ] as NSDictionary)
        let plain = try fields(HomeServer.hello(token: "t", languageCode: "en", vocabulary: []))
        #expect(plain["purpose"] as? String == "captions")
        #expect(plain["beam"] == nil)
        #expect(HomeServer.protocolVersion == 1)
    }

    @Test("ready and error messages missing their optional fields fall back to empty strings instead of failing to parse")
    func missingTopLevelFieldsFallBack() {
        #expect(HomeServerMessage(json: #"{"type":"ready"}"#) == .ready(model: ""))
        #expect(HomeServerMessage(json: #"{"type":"error"}"#) == .refused(code: "", detail: ""))
    }

    @Test("a segment missing no_speech, logprob or compression falls back to defaults instead of being dropped")
    func segmentMissingNumbersFallBack() {
        let frame = #"{"type":"text","utterance":0,"text":"כן","final":true,"segments":[{"text":"כן"}]}"#
        guard case .text(_, _, _, _, let segments, _, _, _, _)? = HomeServerMessage(json: frame) else {
            Issue.record("not a text frame")
            return
        }
        #expect(segments == [WhisperSegmentSummary(text: "כן", noSpeechProb: 0, avgLogprob: 0, compressionRatio: 1)])
    }

    @Test("the server's text gets the phone's own checks: the names list read back, a TV sign-off and a thanks the model barely heard are dropped, real words stay", .timeLimit(.minutes(1)))
    func serverTextIsFiltered() async throws {
        let socket = ScriptedSocket(helloReply: ready)
        let server = engine(socket)
        await server.setVocabulary(["רותי", "אבי", "דני"])
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        var iterator = server.stream(languageCode: "he", audio: audio).makeAsyncIterator()
        await socket.until { !$0.sentTexts.isEmpty }
        await socket.deliver(text(0, "רותי, אבי, דני.", final: true))
        await socket.deliver(text(1, "תודה שצפיתם", final: true))
        await socket.deliver(#"{"type":"text","utterance":2,"text":"תודה","final":true,"segments":[{"text":"תודה","no_speech":0.5,"logprob":-0.95,"compression":1.0}]}"#)
        await socket.deliver(#"{"type":"text","utterance":3,"text":"תודה רבה, אבי","final":true,"segments":[{"text":"תודה רבה, אבי","no_speech":0.02,"logprob":-0.2,"compression":1.1}]}"#)
        let kept = try #require(try await iterator.next())
        #expect(kept.text == "תודה רבה, אבי")
        // A server that sends no segments has no numbers to say a thanks
        // was barely heard: only the text is checked, and it stays.
        await socket.deliver(text(4, "תודה", final: true))
        feed.finish()
        #expect(try await iterator.next()?.text == "תודה")
        #expect(try await iterator.next() == nil)
    }

    @Test("two listed words called in the list's order are a line from the home computer too, unless the model was unsure", .timeLimit(.minutes(1)))
    func listedWordsCalled() async throws {
        let socket = ScriptedSocket(helloReply: ready)
        let server = engine(socket)
        await server.setVocabulary(["דנה", "הצילו"])
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        var iterator = server.stream(languageCode: "he", audio: audio).makeAsyncIterator()
        await socket.until { !$0.sentTexts.isEmpty }
        await socket.deliver(#"{"type":"text","utterance":0,"text":"דנה, הצילו.","final":true,"segments":[{"text":"דנה, הצילו.","no_speech":0.0,"logprob":-1.1,"compression":1.0}]}"#)
        await socket.deliver(#"{"type":"text","utterance":1,"text":"דנה, הצילו!","final":true,"segments":[{"text":"דנה, הצילו!","no_speech":0.0,"logprob":-0.2,"compression":1.0}]}"#)
        #expect(try await iterator.next()?.text == "דנה, הצילו!")
        feed.finish()
        #expect(try await iterator.next() == nil)
    }

    @Test("stopping captions mid-sentence closes the connection, even though the server never hangs up", .timeLimit(.minutes(1)))
    func stoppingCloses() async throws {
        let socket = ScriptedSocket(helloReply: ready)
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        let tokens = engine(socket).stream(languageCode: "he", audio: audio)
        let listening = Task {
            for try await _ in tokens {}
        }
        feed.yield([0.1])
        await socket.until { !$0.sentTexts.isEmpty }
        listening.cancel()
        await socket.until { $0.isClosed }
        #expect(await socket.isClosed)
        feed.finish()
    }

    @Test("after the connection drops, the next availability check asks the server again instead of trusting the last answer")
    func dropForgetsTheServer() async {
        let socket = ScriptedSocket(helloReply: ready)
        let server = engine(socket)
        #expect(await server.checkAvailability(languageCode: "he") == .available)
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        let tokens = server.stream(languageCode: "he", audio: audio)
        feed.yield([0.1])
        await socket.drop()
        do { for try await _ in tokens {} } catch {}
        #expect(await server.checkAvailability(languageCode: "he").unavailability?.kind == .homeServerUnreachable)
        feed.finish()
    }

    @Test("a line the connection cut before its final ends with the cut mark; a finished line is left alone", .timeLimit(.minutes(1)))
    func droppedLineMarked() async throws {
        let socket = ScriptedSocket(helloReply: ready)
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        let tokens = engine(socket).stream(languageCode: "he", audio: audio)
        var iterator = tokens.makeAsyncIterator()
        await socket.until { !$0.sentTexts.isEmpty }
        await socket.deliver(text(0, "shalom savta", final: true))
        _ = try #require(try await iterator.next())
        await socket.deliver(text(1, "tavi li et ha", final: false))
        let live = try #require(try await iterator.next())
        await socket.drop()
        let cut = try #require(try await iterator.next())
        #expect(cut.utteranceID == live.utteranceID)
        #expect(cut.isFinal && cut.text == "tavi li et ha" + CaptionStabilizer.cutOffMark)
        var thrown: Error?
        do {
            while try await iterator.next() != nil {}
        } catch {
            thrown = error
        }
        #expect((thrown as? EngineUnavailability)?.kind == .homeServerUnreachable)
        feed.finish()
    }

    @Test("after the end, a line whose final never came ends with the cut mark", .timeLimit(.minutes(1)))
    func lineWithoutFinalAfterEndMarked() async throws {
        let socket = ScriptedSocket(helloReply: ready)
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        let tokens = engine(socket).stream(languageCode: "he", audio: audio)
        var iterator = tokens.makeAsyncIterator()
        await socket.until { !$0.sentTexts.isEmpty }
        await socket.deliver(text(0, "ma nishma", final: false))
        let live = try #require(try await iterator.next())
        feed.finish()
        let cut = try #require(try await iterator.next())
        #expect(cut.utteranceID == live.utteranceID)
        #expect(cut.isFinal && cut.text == "ma nishma" + CaptionStabilizer.cutOffMark)
    }

    @Test("a connection that drops while she is still talking ends the stream as unreachable")
    func drops() async {
        let socket = ScriptedSocket(helloReply: ready)
        let (audio, feed) = AsyncStream<[Float]>.makeStream()
        let tokens = engine(socket).stream(languageCode: "he", audio: audio)
        feed.yield([0.1])
        await socket.drop()
        var thrown: Error?
        do {
            for try await _ in tokens {}
        } catch {
            thrown = error
        }
        #expect((thrown as? EngineUnavailability)?.kind == .homeServerUnreachable)
        feed.finish()
    }
}

@MainActor
@Suite("Home server handing over to the phone's own model")
struct HomeServerCoverTests {
    private var serverSettings: AppSettings {
        var settings = AppSettings.default
        settings.engine = .homeServer
        settings.homeServerAddress = "10.0.0.5"
        return settings
    }

    @Test("an unreachable server or a refused code is covered by the downloaded phone model")
    func coversAtStart() async {
        for kind in [EngineUnavailability.Kind.homeServerUnreachable, .homeServerRejected] {
            let server = FakeEngine(kind: .homeServer, availability: .unavailable(kind, "test"))
            let phone = FakeEngine(kind: .whisperKit)
            let captions = CaptionPipeline(
                audio: FakeAudioCapturer(),
                engineFactory: { $0.engine == .homeServer ? server : phone },
                embedder: FakeEmbedder(),
                recovery: .disabled,
                audioWatchdog: .disabled
            )
            defer { captions.stop() }
            await captions.start(settings: serverSettings)
            #expect(await eventually { captions.phase == .listening }, "\(kind)")
            #expect(captions.isCoveringForCloud)
            #expect(captions.activeEngineKind == .whisperKit)
            #expect(captions.coverReason == kind, "the screen must be able to say which of the two it was")
        }
    }

    @Test("the cover keeps why the computer turned the phone away, so the screen can tell a changed pairing from a wrong code")
    func coverKeepsTheRejectionDetail() async {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerRejected, HomeServer.pairingChanged))
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : FakeEngine(kind: .whisperKit) },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase == .listening })
        #expect(captions.coverDetail == HomeServer.pairingChanged)
    }

    @Test("the server going away mid-conversation hands over to the phone instead of stopping")
    func coversMidStream() async {
        let server = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
        server.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "connection lost"))
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
        #expect(captions.isCoveringForCloud)
    }

    @Test("the computer's answer is remembered for less than the wait between switch-back checks, so every check really asks it")
    func everyRecheckAsksTheComputer() {
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in FakeEngine(kind: .homeServer) },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        #expect(HomeServerEngine.defaultApprovalSeconds < captions.homeServerRecheckSeconds)
    }

    @Test("once the unreachable computer answers again, captions go back to it by themselves")
    func switchesBack() async {
        let server = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        captions.homeServerSwitchBackQuietSeconds = 0
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
        server.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "connection lost"))
        #expect(await eventually { captions.activeEngineKind == .whisperKit })
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
        #expect(!captions.isCoveringForCloud)
        #expect(captions.coverReason == nil)
    }

    @Test("with no backup on the phone, captions start again by themselves once the computer answers, not only after a tap")
    func waitsForTheComputerWithoutABackup() async {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerUnreachable, "asleep"))
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        await captions.start(settings: serverSettings)
        #expect(await eventually { server.prepareCount >= 2 && captions.scheduledRetry == nil })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(captions.phase.failure?.engineUnavailability?.kind == .homeServerUnreachable)
        #expect(phone.prepareCount == 0, "no surprise download of the backup")

        server.availability = .available
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
        #expect(!captions.isCoveringForCloud)
    }

    @Test("a plain ws:// address out on the internet is not asked again on a timer: only a new address in Settings can help")
    func plainAddressNotAskedAgain() async throws {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerUnreachable, HomeServer.needsEncryption))
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase.failure != nil })
        try await Task.sleep(for: .milliseconds(300))
        let asked = server.prepareCount
        #expect(asked == 1)
        #expect(captions.scheduledRetry == nil)
    }

    @Test("no saved address is not asked again on a timer: only an address saved in Settings can help")
    func missingAddressNotAskedAgain() async throws {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerUnreachable, HomeServer.noAddress))
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase.failure != nil })
        try await Task.sleep(for: .milliseconds(300))
        #expect(server.prepareCount == 1)
        #expect(captions.scheduledRetry == nil)
    }

    @Test("with no saved address or a refused plain address, sound alerts keep listening, and switching them off and on reopens the microphone", arguments: [HomeServer.noAddress, HomeServer.needsEncryption])
    func soundsWhileTheAddressNeedsFixing(detail: String) async {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerUnreachable, detail))
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            soundDetector: FakeSoundDetector(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        var settings = serverSettings
        settings.soundAlerts.isEnabled = true
        await captions.start(settings: settings)
        #expect(await eventually { captions.phase.failure != nil && captions.scheduledRetry == nil })
        #expect(await eventually { captions.isListeningForSoundsOnly && captions.stats.soundDetectionRunning })
        captions.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        #expect(!captions.isListeningForSoundsOnly)
        captions.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        #expect(await eventually { captions.isListeningForSoundsOnly })
        captions.stop()
    }

    @Test("a computer that cannot caption the language is not asked again on a timer, yet sound alerts keep listening")
    func unsupportedLanguageNotAskedAgain() async throws {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerUnreachable, HomeServer.unsupportedLanguage))
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            soundDetector: FakeSoundDetector(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase.failure != nil && captions.stats.soundDetectionRunning })
        try await Task.sleep(for: .milliseconds(300))
        #expect(server.prepareCount == 1)
        #expect(captions.scheduledRetry == nil)
        #expect(captions.isListeningForSoundsOnly)
    }

    @Test("stopped captions ask the computer sooner than covered ones look to switch back: nothing is captioned meanwhile")
    func stoppedCaptionsAskSooner() async {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerUnreachable, "asleep"))
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        #expect(captions.homeServerWaitSeconds * 4 <= captions.homeServerRecheckSeconds)
        captions.homeServerRecheckSeconds = 1000
        captions.homeServerWaitSeconds = 0.05
        var notes: [String] = []
        captions.onEvent = { event in notes.append(event.description) }
        await captions.start(settings: serverSettings)
        #expect(await eventually { server.prepareCount >= 2 && captions.scheduledRetry == nil })
        let waitStarted = server.prepareCount
        #expect(await eventually { server.prepareCount >= waitStarted + 3 })
        #expect(notes.filter { $0.hasPrefix("waiting for the home computer") } == ["waiting for the home computer, asking it every 0.05 s"])

        server.availability = .available
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
    }

    /// Captions waiting for a computer that is off, with sound alerts as set.
    private func waitingCaptions(soundAlerts: Bool = true) async -> (CaptionPipeline, FakeEngine, FakeEngine, FakeAudioCapturer, FakeSoundDetector) {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerUnreachable, "asleep"))
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        let audio = FakeAudioCapturer()
        let detector = FakeSoundDetector()
        let captions = CaptionPipeline(
            audio: audio,
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            soundDetector: detector,
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        captions.homeServerRecheckSeconds = 1000
        captions.homeServerWaitSeconds = 0.05
        var settings = serverSettings
        settings.soundAlerts.isEnabled = soundAlerts
        await captions.start(settings: settings)
        #expect(await eventually { server.prepareCount >= 3 && captions.scheduledRetry == nil })
        return (captions, server, phone, audio, detector)
    }

    @Test("while captions wait for the computer a smoke alarm still alerts, and captions take the microphone back once it answers")
    func soundsWhileWaiting() async {
        let (captions, server, _, audio, detector) = await waitingCaptions()
        defer { captions.stop() }
        #expect(await eventually { captions.stats.soundDetectionRunning })
        // What keeps the app's battery warnings on while captions are down.
        #expect(captions.isListeningForSoundsOnly)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.9, timestamp: 100))
        #expect(await eventually { captions.soundAlerts.count == 1 })

        server.availability = .available
        #expect(await eventually { captions.phase == .listening })
        #expect(!captions.isListeningForSoundsOnly)
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.9, timestamp: 200))
        #expect(await eventually { captions.soundAlerts.count == 2 })

        captions.stop()
        #expect(!captions.stats.soundDetectionRunning)
        #expect(audio.calls.last == "stopCapture")
    }

    @Test("a smoke alarm still alerts while captions wait for their next try")
    func soundsWhileARetryIsScheduled() async {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerUnreachable, "asleep"))
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        let detector = FakeSoundDetector()
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            soundDetector: detector,
            recovery: AutoRecoveryPolicy(glitchDelays: [1000], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.scheduledRetry != nil && captions.stats.soundDetectionRunning })
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.9, timestamp: 100))
        #expect(await eventually { captions.soundAlerts.count == 1 })
        captions.stop()
    }

    @Test("with sound alerts off, the microphone stays off while captions wait for the computer")
    func noSoundsNoMicrophoneWhileWaiting() async {
        let (captions, _, _, audio, _) = await waitingCaptions(soundAlerts: false)
        defer { captions.stop() }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(!captions.stats.soundDetectionRunning)
        #expect(!audio.calls.contains("startCapture"))
    }

    @Test("a phone call during the wait takes the microphone from sound alerts, and they listen again after it")
    func callDuringTheWait() async {
        let (captions, _, _, audio, _) = await waitingCaptions()
        defer { captions.stop() }
        #expect(await eventually { captions.stats.soundDetectionRunning })
        captions.systemInterruptionChanged(active: true)
        #expect(!captions.stats.soundDetectionRunning)
        #expect(audio.calls.last == "stopCapture")
        captions.systemInterruptionChanged(active: false)
        #expect(await eventually { captions.stats.soundDetectionRunning })
    }

    @Test("a voice sample recorded during the wait has the microphone to itself, and sound alerts listen again after it", .timeLimit(.minutes(1)))
    func voiceSampleDuringTheWait() async {
        let (captions, _, _, audio, _) = await waitingCaptions()
        defer { captions.stop() }
        #expect(await eventually { captions.stats.soundDetectionRunning })
        let startsBefore = audio.calls.filter { $0 == "startCapture" }.count
        let recording = Task { @MainActor in await captions.captureEnrollmentSamples(seconds: 0.5) }
        #expect(await eventually { audio.calls.filter { $0 == "startCapture" }.count == startsBefore + 1 })
        #expect(!captions.stats.soundDetectionRunning)
        audio.push([Float](repeating: 0.1, count: 8_000))
        #expect(await recording.value.count == 8_000)
        #expect(captions.phase.failure != nil)
        #expect(captions.stats.soundDetectionRunning)
    }

    @Test("a backup that takes over during the wait gets the microphone from sound alerts, never with two captures open")
    func backupTakesTheMicrophoneFromSounds() async {
        let (captions, _, phone, audio, detector) = await waitingCaptions()
        defer { captions.stop() }
        #expect(await eventually { captions.stats.soundDetectionRunning })
        phone.pendingDownload = nil
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
        var open = false
        for call in audio.calls where call == "startCapture" || call == "stopCapture" {
            #expect(!(open && call == "startCapture"), "\(audio.calls)")
            open = call == "startCapture"
        }
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.9, timestamp: 100))
        #expect(await eventually { captions.soundAlerts.count == 1 })
    }

    @Test("a backup that becomes ready while a recording is transcribed takes over only once the recording is done", .timeLimit(.minutes(1)))
    func backupWaitsForRecording() async {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerUnreachable, "asleep"))
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        await captions.start(settings: serverSettings)
        // Settled: the quick retry failed too, no retry or cover is lined
        // up any more, and only the wait is left.
        #expect(await eventually { server.prepareCount >= 2 && captions.phase.failure != nil && !captions.mayLoadModels })

        captions.beginRecordingTranscription()
        phone.pendingDownload = nil
        // Three more asks of the computer: a check started after the
        // recording began has finished, with its look at the backup, before
        // the next one starts.
        let asksBefore = server.prepareCount
        #expect(await eventually { server.prepareCount >= asksBefore + 3 })
        #expect(!captions.mayLoadModels)
        #expect(phone.prepareCount == 0, "the backup model loaded beside the recording's")

        captions.endRecordingTranscription()
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
    }

    @Test("a backup that finishes downloading while captions wait for the computer takes over, as its Settings row promises", .timeLimit(.minutes(1)))
    func backupReadyDuringTheWait() async {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerUnreachable, "asleep"))
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        await captions.start(settings: serverSettings)
        #expect(await eventually { server.prepareCount >= 2 && captions.scheduledRetry == nil })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(captions.phase.failure?.engineUnavailability?.kind == .homeServerUnreachable)

        phone.pendingDownload = nil
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
        #expect(captions.isCoveringForCloud)
    }

    @Test("a backup model picked while captions wait for the computer is the one that takes over once it is downloaded", .timeLimit(.minutes(1)))
    func backupPickedDuringTheWait() async {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerUnreachable, "asleep"))
        let firstPick = FakeEngine(kind: .whisperKit)
        firstPick.pendingDownload = 819
        let secondPick = FakeEngine(kind: .whisperKit)
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                if settings.engine == .homeServer { return server }
                return settings.whisperModelVariant == "second-pick" ? secondPick : firstPick
            },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        await captions.start(settings: serverSettings)
        #expect(await eventually { server.prepareCount >= 2 && captions.scheduledRetry == nil })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(captions.phase.failure?.engineUnavailability?.kind == .homeServerUnreachable)

        captions.setWhisperModelVariant("second-pick")
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
        #expect(secondPick.prepareCount == 1)
        #expect(firstPick.prepareCount == 0)
    }

    @Test("names added while captions wait for the computer reach the backup that takes over", .timeLimit(.minutes(1)))
    func namesAddedDuringTheWait() async {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerUnreachable, "asleep"))
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        await captions.start(settings: serverSettings)
        #expect(await eventually { server.prepareCount >= 2 && captions.scheduledRetry == nil })
        try? await Task.sleep(for: .milliseconds(100))

        await captions.setVocabulary(["Dvora"])
        phone.pendingDownload = nil
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
        #expect(phone.vocabularySeen.last?.contains("Dvora") == true)
    }

    @Test("a name added while the wait is asking the computer reaches the backup that takes over on that same pass")
    func namesAddedDuringACheck() async {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerUnreachable, "asleep"))
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        await captions.start(settings: serverSettings)
        #expect(await eventually { server.prepareCount >= 2 && captions.scheduledRetry == nil })
        let gate = PrepareGate()
        server.prepareGate = gate
        #expect(await eventually { server.heldPrepares > 0 })

        await captions.setVocabulary(["Dvora"])
        phone.pendingDownload = nil
        await gate.open()
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
        #expect(phone.vocabularySeen.last?.contains("Dvora") == true)
    }

    @Test("a microphone picked while the backup's download is checked is the one the backup starts with")
    func microphonePickedDuringTheLastCheck() async {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerUnreachable, "asleep"))
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        await captions.start(settings: serverSettings)
        #expect(await eventually { server.prepareCount >= 2 && captions.scheduledRetry == nil })

        var picked = false
        phone.duringPendingDownloadCheck = {
            guard !picked else { return }
            picked = true
            _ = captions.selectInput(uid: "lapel")
            phone.pendingDownload = nil
        }
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
        #expect(captions.activeSettings?.preferredInputUID == "lapel")
    }

    @Test("a backup that turns out not ready at the last check leaves the wait running, and it takes over once ready")
    func backupNotReadyAtTheLastCheckKeepsWaiting() async {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerUnreachable, "asleep"))
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        await captions.start(settings: serverSettings)
        #expect(await eventually { server.prepareCount >= 2 && captions.scheduledRetry == nil })

        var checks = 0
        phone.duringPendingDownloadCheck = {
            checks += 1
            phone.pendingDownload = checks == 2 ? 819 : nil
        }
        #expect(await eventually { checks >= 2 })
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
    }

    @Test("a computer that answers while a voice sample records starts captions after the recording, without cutting it short")
    func computerAnswersDuringVoiceSample() async {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerUnreachable, "asleep"))
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        let audio = FakeAudioCapturer()
        let captions = CaptionPipeline(
            audio: audio,
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        await captions.start(settings: serverSettings)
        #expect(await eventually { server.prepareCount >= 2 && captions.scheduledRetry == nil })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(captions.phase.failure?.engineUnavailability?.kind == .homeServerUnreachable)

        let recording = Task { await captions.captureEnrollmentSamples(seconds: 1) }
        #expect(await eventually { captions.isRecordingVoice })
        server.availability = .available
        try? await Task.sleep(for: .milliseconds(300))
        audio.push([Float](repeating: 0.1, count: 16_000))
        let sample = await recording.value
        #expect(sample.count == 16_000)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
    }

    @Test("an automatic retry that comes due while a voice sample records waits for it, instead of cutting it short and giving up")
    func retryDueDuringVoiceSample() async {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerUnreachable, "asleep"))
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        let audio = FakeAudioCapturer()
        let captions = CaptionPipeline(
            audio: audio,
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.2], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 60
        captions.homeServerWaitSeconds = 60
        // The test says when the retry comes due: on its own 0.2 s it was
        // often over before a busy machine let the recording start.
        let retries = ManualTicks()
        captions.retrySleep = { await retries.sleep($0) }
        // A recording is cut off 5 s past its length on the real clock.
        captions.enrollmentStallSeconds = 600
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.scheduledRetry != nil && retries.sleepers == 1 })
        #expect(retries.asked == [0.2])

        let recording = Task { await captions.captureEnrollmentSamples(seconds: 1) }
        #expect(await eventually { captions.isRecordingVoice })
        server.availability = .available
        #expect(retries.sleepers == 1)
        retries.releaseOldest()
        #expect(await eventually { captions.scheduledRetry == nil })
        audio.push([Float](repeating: 0.1, count: 16_000))
        let sample = await recording.value
        #expect(sample.count == 16_000)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
    }

    private final class Built: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func add() { lock.withLock { count += 1 } }
        var value: Int { lock.withLock { count } }
    }

    @Test("while the phone covers, looking for the computer again keeps the phone's loaded model, so a pause and resume doesn't load it again")
    func recheckKeepsThePhoneModel() async {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerUnreachable, "asleep"))
        let phone = FakeEngine(kind: .whisperKit)
        let phonesBuilt = Built()
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                if settings.engine == .homeServer { return server }
                phonesBuilt.add()
                return phone
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
        #expect(await eventually { server.prepareCount >= 3 })
        captions.pause()
        await captions.resume(settings: serverSettings)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
        #expect(phonesBuilt.value == 1)
    }

    private final class Variants: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [String] = []
        func add(_ variant: String) { lock.withLock { list.append(variant) } }
        var all: [String] { lock.withLock { list } }
    }

    @Test("a phone model chosen while the home computer captions is the one a later cover loads")
    func coverUsesModelChosenMeanwhile() async {
        let server = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        let variants = Variants()
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                if settings.engine == .homeServer { return server }
                variants.add(settings.whisperModelVariant)
                return phone
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
        captions.setWhisperModelVariant("small")
        server.availability = .unavailable(.homeServerUnreachable, "asleep")
        server.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "asleep"))
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
        #expect(variants.all == ["small"])
    }

    @Test("a refused code is left for a person to fix, not asked again and again")
    func refusedCodeIsNotPolled() async {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerRejected, "wrong code"))
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase.failure != nil && captions.scheduledRetry == nil })
        try? await Task.sleep(for: .milliseconds(150))
        let asked = server.prepareCount
        try? await Task.sleep(for: .milliseconds(300))
        #expect(server.prepareCount == asked)
    }

    @Test("the switch back waits while someone is mid-sentence")
    func waitsForTheSentenceToEnd() async throws {
        let server = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.3
        captions.homeServerWaitSeconds = 0.3
        captions.homeServerSwitchBackQuietSeconds = 0
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
        server.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "connection lost"))
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
        let line = UUID()
        phone.emit(TranscriptToken(utteranceID: line, text: "סבתא, את", isFinal: false, timestamp: Date().timeIntervalSince1970))
        #expect(await eventually { captions.segments.last?.text == "סבתא, את" })
        try await Task.sleep(for: .milliseconds(700))
        #expect(captions.activeEngineKind == .whisperKit)
        phone.emit(TranscriptToken(utteranceID: line, text: "סבתא, את באה?", isFinal: true, timestamp: Date().timeIntervalSince1970))
        #expect(await eventually { captions.activeEngineKind == .homeServer })
    }

    @Test("the switch back waits while someone is talking, even before the phone's model has written a word")
    func waitsForSpeechWithoutWords() async throws {
        let audio = FakeAudioCapturer()
        let server = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        let clock = TestClock()
        let captions = CaptionPipeline(
            audio: audio,
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            now: { clock.now }
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        captions.homeServerSwitchBackQuietSeconds = 1
        captions.switchBackAfterAnsweredChecks = 1000
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
        let quiet = [Float](repeating: 0.0002, count: 800)
        let voice = (0..<800).map { Float(sin(Double($0) * 0.3) * 0.2) }
        // The pipeline's clock moves only between words that have been
        // heard, so a stalled machine cannot open a gap that counts as quiet.
        func talk() async -> Bool {
            let chunks = captions.stats.audioChunksReceived
            let speech = captions.stats.speechChunks
            audio.push(quiet)
            audio.push(voice)
            return await eventually { captions.stats.audioChunksReceived >= chunks + 2 && captions.stats.speechChunks > speech }
        }
        for _ in 0..<5 {
            #expect(await talk())
        }
        server.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "connection lost"))
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
        // Three seconds of talk in all, longer than the quiet asked for.
        for _ in 0..<5 {
            clock.advance(0.6)
            #expect(await talk())
            // The checks run one after the other: a second one starting
            // means one was decided after these words were heard.
            let asked = server.prepareCount
            #expect(await eventually { server.prepareCount >= asked + 2 || captions.activeEngineKind != .whisperKit })
            #expect(captions.activeEngineKind == .whisperKit)
        }
        clock.advance(2)
        #expect(await eventually { captions.activeEngineKind == .homeServer })
    }

    @Test("the switch back waits while a slow voice analysis leaves the talk unheard")
    @MainActor
    func waitsWhileVoiceAnalysisRuns() async throws {
        let audio = FakeAudioCapturer()
        let server = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        let embedder = GatedEmbedder()
        let clock = TestClock()
        let captions = CaptionPipeline(
            audio: audio,
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: embedder,
            recovery: .disabled,
            audioWatchdog: .disabled,
            now: { clock.now }
        )
        defer { captions.stop() }
        defer {
            for _ in 0..<20 { embedder.release() }
        }
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        captions.homeServerSwitchBackQuietSeconds = 1
        captions.switchBackAfterAnsweredChecks = 1000
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
        server.availability = .unavailable(.homeServerUnreachable, "asleep")
        server.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "connection lost"))
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
        let quiet = [Float](repeating: 0.0002, count: 800)
        let voice = (0..<800).map { Float(sin(Double($0) * 0.3) * 0.2) }
        for _ in 0..<20 {
            audio.push(quiet)
            audio.push(voice)
        }
        #expect(await eventually { embedder.callsStarted == 1 })
        // The talk goes on, but nothing hears it until the analysis ends.
        for _ in 0..<5 {
            audio.push(quiet)
            audio.push(voice)
        }
        clock.advance(5)
        server.availability = .available
        let asked = server.prepareCount
        #expect(await eventually { server.prepareCount >= asked + 3 || captions.activeEngineKind != .whisperKit })
        #expect(captions.activeEngineKind == .whisperKit)
        for _ in 0..<20 { embedder.release() }
        #expect(await eventually { captions.stats.audioChunksReceived >= 50 })
        clock.advance(2)
        #expect(await eventually { captions.activeEngineKind == .homeServer })
        embedder.expectNoHoldTimedOut()
    }

    @Test("talk queued behind a voice analysis counts as unheard until it has been read")
    @MainActor
    func queuedTalkIsNotSilence() async {
        let audio = FakeAudioCapturer()
        let server = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        let embedder = GatedEmbedder()
        let clock = ProbingClock()
        let captions = CaptionPipeline(
            audio: audio,
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: embedder,
            recovery: .disabled,
            audioWatchdog: .disabled,
            now: { clock.read() }
        )
        defer { captions.stop() }
        defer {
            for _ in 0..<20 { embedder.release() }
        }
        captions.homeServerRecheckSeconds = 1000
        captions.homeServerWaitSeconds = 1000
        captions.homeServerSwitchBackQuietSeconds = 1
        captions.switchBackAfterAnsweredChecks = 1000
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
        let quiet = [Float](repeating: 0.0002, count: 800)
        let voice = (0..<800).map { Float(sin(Double($0) * 0.3) * 0.2) }
        for _ in 0..<20 {
            audio.push(quiet)
            audio.push(voice)
        }
        #expect(await eventually { embedder.callsStarted == 1 })
        for _ in 0..<5 {
            audio.push(quiet)
            audio.push(voice)
        }
        #expect(await eventually { captions.audioChunksHandedOut >= 50 })
        clock.time += 5
        var allowed: [Bool] = []
        clock.probe = { allowed.append(captions.canSwitchBack(answeredChecks: 0)) }
        for _ in 0..<20 { embedder.release() }
        #expect(await eventually { captions.stats.audioChunksReceived >= 50 })
        clock.probe = nil
        #expect(!allowed.isEmpty)
        #expect(!allowed.contains(true))
        clock.time += 2
        #expect(captions.canSwitchBack(answeredChecks: 0))
        embedder.expectNoHoldTimedOut()
    }

    @Test("talk delivered before a voice analysis began counts as unheard until it has been read")
    @MainActor
    func talkDeliveredBeforeAnalysisIsNotSilence() async {
        let audio = FakeAudioCapturer()
        let server = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        let embedder = GatedEmbedder()
        let clock = ProbingClock()
        let captions = CaptionPipeline(
            audio: audio,
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: embedder,
            recovery: .disabled,
            audioWatchdog: .disabled,
            now: { clock.read() }
        )
        defer { captions.stop() }
        defer {
            for _ in 0..<20 { embedder.release() }
        }
        captions.homeServerRecheckSeconds = 1000
        captions.homeServerWaitSeconds = 1000
        captions.homeServerSwitchBackQuietSeconds = 1
        captions.switchBackAfterAnsweredChecks = 1000
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
        let quiet = [Float](repeating: 0.0002, count: 800)
        let voice = (0..<800).map { Float(sin(Double($0) * 0.3) * 0.2) }
        var held = false
        clock.probe = {
            guard !held else { return }
            held = true
            Thread.sleep(forTimeInterval: 0.2)
        }
        for _ in 0..<20 {
            audio.push(quiet)
            audio.push(voice)
        }
        #expect(await eventually { embedder.callsStarted == 1 })
        clock.time += 5
        var allowed: [Bool] = []
        clock.probe = { allowed.append(captions.canSwitchBack(answeredChecks: 0)) }
        for _ in 0..<20 { embedder.release() }
        #expect(await eventually { captions.stats.audioChunksReceived >= 40 })
        clock.probe = nil
        #expect(!allowed.isEmpty)
        #expect(!allowed.contains(true))
        clock.time += 2
        #expect(captions.canSwitchBack(answeredChecks: 0))
        embedder.expectNoHoldTimedOut()
    }

    @Test("a name added while the computer is asked whether it is back goes with the switch back")
    func nameAddedDuringTheSwitchBackCheck() async {
        let server = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        captions.homeServerSwitchBackQuietSeconds = 0
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
        let gate = PrepareGate()
        server.prepareGate = gate
        let asked = server.prepareCount
        server.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "connection lost"))
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
        #expect(await eventually { server.prepareCount > asked })

        await captions.setVocabulary(["Dvora"])
        server.prepareGate = nil
        await gate.open()
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
        #expect(server.vocabularySeen.last?.contains("Dvora") == true)
    }

    @Test("after enough answered checks, going back still waits for a breath in the talk, and looks for one without waiting for the next check")
    func switchBackWaitsForABreath() async throws {
        let audio = FakeAudioCapturer()
        let server = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        let clock = TestClock()
        let captions = CaptionPipeline(
            audio: audio,
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            now: { clock.now }
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 2
        captions.homeServerWaitSeconds = 2
        captions.homeServerSwitchBackQuietSeconds = 1000
        captions.switchBackAfterAnsweredChecks = 1
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
        let quiet = [Float](repeating: 0.0002, count: 800)
        let voice = (0..<800).map { Float(sin(Double($0) * 0.3) * 0.2) }
        for _ in 0..<5 {
            audio.push(quiet)
            audio.push(voice)
            try await Task.sleep(for: .milliseconds(10))
        }
        server.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "connection lost"))
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
        let asked = server.prepareCount
        while server.prepareCount == asked {
            audio.push(quiet)
            audio.push(voice)
            try await Task.sleep(for: .milliseconds(20))
        }
        let firstCheck = ContinuousClock.now
        let talkUntil = firstCheck + .milliseconds(500)
        while ContinuousClock.now < talkUntil {
            audio.push(quiet)
            audio.push(voice)
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(captions.activeEngineKind == .whisperKit)
        #expect(await eventually(within: .seconds(30)) {
            clock.advance(1)
            return captions.activeEngineKind == .homeServer
        })
        // The first check, then the switch itself: no second check was needed.
        #expect(server.prepareCount - asked <= 2)
    }

    @Test("talk with no breath through a whole search stays on the phone's model until a later check finds one")
    func noBreathKeepsThePhone() async throws {
        let audio = FakeAudioCapturer()
        let server = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        let clock = TestClock()
        let captions = CaptionPipeline(
            audio: audio,
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            now: { clock.now }
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.2
        captions.homeServerWaitSeconds = 0.2
        captions.homeServerSwitchBackQuietSeconds = 1000
        captions.switchBackAfterAnsweredChecks = 1
        captions.switchBackBreathWaitSeconds = 0.3
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
        let quiet = [Float](repeating: 0.0002, count: 800)
        let voice = (0..<800).map { Float(sin(Double($0) * 0.3) * 0.2) }
        for _ in 0..<5 {
            audio.push(quiet)
            audio.push(voice)
            try await Task.sleep(for: .milliseconds(10))
        }
        // The pipeline has to have heard the talk before the computer goes:
        // a check that comes before any of it was read finds a quiet room.
        #expect(await eventually { captions.stats.speechChunks > 0 })
        server.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "connection lost"))
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
        let asked = server.prepareCount
        // The checks run one after the other, so a second one means the
        // first search ended with no breath. Talk until it comes, not for a
        // fixed time: a slow machine stretches the waits between checks.
        // The pipeline's clock stands still while the talk goes on, so a
        // stalled machine cannot open a gap that counts as a breath.
        let talkUntil = ContinuousClock.now + .seconds(30)
        while server.prepareCount - asked < 2, ContinuousClock.now < talkUntil {
            audio.push(quiet)
            audio.push(voice)
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(server.prepareCount - asked >= 2)
        #expect(captions.activeEngineKind == .whisperKit)
        // Chunks still waiting to be heard stamp the clock when they are
        // reached, so it keeps moving until the breath is seen.
        #expect(await eventually(within: .seconds(30)) {
            clock.advance(1)
            return captions.activeEngineKind == .homeServer
        })
    }

    @Test("with talk that never goes quiet, captions still go back after a few answered checks, between two lines")
    func switchesBackWithoutSilence() async throws {
        let server = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        captions.homeServerSwitchBackQuietSeconds = 1000
        captions.switchBackAfterAnsweredChecks = 3
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
        server.availability = .unavailable(.homeServerUnreachable, "asleep")
        server.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "connection lost"))
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
        // Checks come every 50 ms, so one could land before the count is
        // read: they go unanswered until one is held, and the count starts
        // just before that one, the first to be answered. A line is said
        // first, or with nothing said yet it is already between sentences.
        let gate = PrepareGate()
        server.prepareGate = gate
        #expect(await eventually { server.heldPrepares == 1 })
        let before = server.prepareCount - 1
        server.availability = .available
        phone.emit(TranscriptToken(utteranceID: UUID(), text: "הטלוויזיה מדברת", isFinal: true, timestamp: Date().timeIntervalSince1970))
        #expect(await eventually { captions.segments.last?.text == "הטלוויזיה מדברת" })
        await gate.open()
        var spoken = 0
        while captions.activeEngineKind == .whisperKit, spoken < 60 {
            phone.emit(TranscriptToken(utteranceID: UUID(), text: "הטלוויזיה מדברת \(spoken)", isFinal: true, timestamp: Date().timeIntervalSince1970))
            spoken += 1
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(captions.activeEngineKind == .homeServer)
        // The engine kind changes as the switch starts, before it asks the
        // computer; listening again, the switch has asked.
        #expect(await eventually { captions.phase == .listening })
        // Exactly the answered checks asked for, then the switch itself.
        #expect(server.prepareCount - before == captions.switchBackAfterAnsweredChecks + 1)
    }

    @Test("those answered checks must come in a row: a computer that answers every other time keeps the phone's model on")
    func answeredChecksMustBeInARow() async throws {
        let server = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        captions.homeServerRecheckSeconds = 0.05
        captions.homeServerWaitSeconds = 0.05
        captions.homeServerSwitchBackQuietSeconds = 1000
        captions.switchBackAfterAnsweredChecks = 2
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
        server.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "connection lost"))
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
        var switchesBack = 0
        captions.onEvent = { event in
            if event.description == "the home computer answers again, switching back to it" { switchesBack += 1 }
        }
        let flaky = TestSwitch(true)
        server.duringPrepare = { [server] in
            guard flaky.isOn else { return }
            server.availability = server.availability == .available ? .unavailable(.homeServerUnreachable, "flaky") : .available
        }
        let before = server.prepareCount
        var spoken = 0
        while server.prepareCount - before < 8, spoken < 200 {
            phone.emit(TranscriptToken(utteranceID: UUID(), text: "הטלוויזיה מדברת \(spoken)", isFinal: true, timestamp: Date().timeIntervalSince1970))
            spoken += 1
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(server.prepareCount - before >= 8)
        #expect(switchesBack == 0)
        #expect(captions.activeEngineKind == .whisperKit)

        flaky.isOn = false
        server.availability = .available
        while captions.activeEngineKind == .whisperKit, spoken < 400 {
            phone.emit(TranscriptToken(utteranceID: UUID(), text: "הטלוויזיה מדברת \(spoken)", isFinal: true, timestamp: Date().timeIntervalSince1970))
            spoken += 1
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(captions.activeEngineKind == .homeServer)
        #expect(switchesBack == 1)
    }

    @Test("pausing and resuming with her home-computer settings keeps the phone's model on while the computer is down")
    func resumeKeepsCover() async {
        let server = FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerUnreachable, "test"))
        let built = BuiltEngines()
        let phone = FakeEngine(kind: .whisperKit)
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                built.add(settings.engine == .homeServer ? server : phone)
                return settings.engine == .homeServer ? server : phone
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.isCoveringForCloud && captions.phase == .listening })
        let tries = server.prepareCount
        let builtBefore = built.count
        captions.pause()
        await captions.resume(settings: serverSettings)
        #expect(captions.phase == .listening)
        #expect(captions.isCoveringForCloud)
        #expect(captions.activeEngineKind == .whisperKit)
        #expect(server.prepareCount == tries)
        #expect(built.count == builtBefore)
        captions.stop()
    }

    @Test("a computer that keeps dropping right after captions go back to it is tried less and less often; a drop after a good stretch starts over")
    func flappingServerBacksOff() async throws {
        let server = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .homeServer ? server : phone },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        // Long enough that the phone's turn outlasts a busy one-core
        // runner's scheduling delay: at 0.02 s the switch back could
        // happen between two polls, and the test missed the phone's turn.
        captions.homeServerRecheckSeconds = 0.1
        captions.homeServerWaitSeconds = 0.1
        captions.homeServerSwitchBackQuietSeconds = 0
        await captions.start(settings: serverSettings)
        // The wait is set just after the switch to the phone; read it once
        // it has settled. It doubles up to 16 times, then stays there.
        for wait in [0.1, 0.2, 0.4, 0.8, 1.6, 1.6] {
            #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
            server.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "no reply for 35 s of speech"))
            #expect(await eventually { captions.activeEngineKind == .whisperKit && captions.currentHomeServerRecheckSeconds == wait })
        }

        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
        captions.homeServerFlapWindowSeconds = 0
        server.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "connection lost"))
        #expect(await eventually { captions.activeEngineKind == .whisperKit && captions.currentHomeServerRecheckSeconds == 0.1 })
        captions.stop()
    }

    @Test("a computer still out of reach is asked again and again; a refused code is left for a person")
    func keepsAskingOnlyWhenUnreachable() async throws {
        func covered(_ kind: EngineUnavailability.Kind) async -> (CaptionPipeline, FakeEngine, FakeEngine) {
            let server = FakeEngine(kind: .homeServer, availability: .unavailable(kind, "test"))
            let phone = FakeEngine(kind: .whisperKit)
            let captions = CaptionPipeline(
                audio: FakeAudioCapturer(),
                engineFactory: { $0.engine == .homeServer ? server : phone },
                embedder: FakeEmbedder(),
                recovery: .disabled,
                audioWatchdog: .disabled
            )
            captions.homeServerRecheckSeconds = 0.05
            captions.homeServerWaitSeconds = 0.05
            captions.homeServerSwitchBackQuietSeconds = 0
            await captions.start(settings: serverSettings)
            #expect(await eventually { captions.phase == .listening && captions.isCoveringForCloud })
            return (captions, server, phone)
        }
        // Both run side by side on the same clock: the unreachable one asking
        // again several times shows the refused one had its chances too.
        let (refused, refusedServer, _) = await covered(.homeServerRejected)
        let (unreachable, unreachableServer, _) = await covered(.homeServerUnreachable)
        defer { unreachable.stop() }
        let refusedBefore = refusedServer.prepareCount
        let before = unreachableServer.prepareCount
        #expect(await eventually { unreachableServer.prepareCount >= before + 5 }, "homeServerUnreachable")
        #expect(refusedServer.prepareCount == refusedBefore, "homeServerRejected")
        #expect(unreachable.activeEngineKind == .whisperKit)
        #expect(refused.activeEngineKind == .whisperKit)
        unreachable.stop()
        refused.stop()
    }

    @Test("a new server address builds a new engine instead of reusing the one for the old address")
    func newAddressNewEngine() async {
        var addresses: [String] = []
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                addresses.append(settings.homeServerAddress)
                return FakeEngine(kind: .homeServer)
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { captions.stop() }
        await captions.start(settings: serverSettings)
        #expect(await eventually { captions.phase == .listening })
        var moved = serverSettings
        moved.homeServerAddress = "10.0.0.9"
        await captions.restart(settings: moved)
        #expect(await eventually { captions.phase == .listening })
        #expect(addresses == ["10.0.0.5", "10.0.0.9"])
    }

    @Test("the address survives a save, and settings saved before it existed load with none")
    func settingsRoundTrip() throws {
        var settings = AppSettings.default
        settings.homeServerAddress = "grandma-pc:8765"
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data).homeServerAddress == "grandma-pc:8765")
        var old = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        old.removeValue(forKey: "homeServerAddress")
        let oldData = try JSONSerialization.data(withJSONObject: old)
        #expect(try JSONDecoder().decode(AppSettings.self, from: oldData).homeServerAddress == "")
    }
}

actor HistoryConnector: HomeServerConnecting {
    private var socket = ScriptedSocket(helloReply: ready)

    /// The check before captions start leaves a closed connection behind,
    /// which ends its own wait at once. Only the audio itself counts here.
    func waitForAudio(_ samples: Int) async {
        for _ in 0..<12_000 where !Task.isCancelled {
            if await socket.sentBytes == samples * 2 { return }
            await socket.until { $0.sentBytes == samples * 2 }
            try? await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("the home computer never got \(samples) samples")
    }

    func deliver(_ frame: String) async {
        await socket.deliver(frame)
    }

    func open(_ url: URL) async throws -> any HomeServerSocket {
        socket = ScriptedSocket(helloReply: ready)
        return socket
    }
}

@Suite("Home captions reaching History")
struct HomeHistoryStreamTests {
    @MainActor
    @Test("Late words are judged by the audio sent before and after five seconds", .timeLimit(.minutes(2)))
    func lateWords() async throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/logic/home-history.json")
        let cases = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [[String: Any]]
        for item in cases {
            let name = item["name"] as! String
            let computer = HistoryConnector()
            let audio = FakeAudioCapturer()
            let server = HomeServerEngine(address: "10.0.0.5", token: { "code" }, connector: computer)
            let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in server }, embedder: FakeEmbedder(),
                                           recovery: .disabled, audioWatchdog: .disabled)
            defer { pipeline.stop() }
            var settings = AppSettings.default
            settings.engine = .homeServer
            settings.homeServerAddress = "10.0.0.5"
            if item["hide"] as? Bool == true {
                let reader = SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)
                settings.speakerProfiles = [reader]
                pipeline.enroll(profile: reader)
            }
            await pipeline.start(settings: settings)
            try #require(await eventually { pipeline.phase == .listening })
            for tick in 0..<90 {
                if tick == 50 {
                    if item["clear"] as? Bool == true { pipeline.clearTranscript() }
                    else if item["new"] as? Bool == true { pipeline.startNewConversation() }
                    else { pipeline.excludePendingFromHistory() }
                }
                audio.push([Float](repeating: tick >= 70 ? -0.5 : 0, count: 1600))
                try #require(await eventually { pipeline.stats.audioChunksReceived == tick + 1 })
            }
            await computer.waitForAudio(144_000)
            let words = "The train leaves tomorrow morning"
            for (i, frame) in (item["frames"] as! [[String: Any]]).enumerated() {
                var message: [String: Any] = ["type": "text", "utterance": 0, "text": words, "final": true]
                message.merge(frame) { _, value in value }
                await computer.deliver(String(decoding: try JSONSerialization.data(withJSONObject: message), as: UTF8.self))
                try #require(await eventually { pipeline.stats.tokensReceived == i + 1 })
            }
            #expect(await eventually { pipeline.segments.map(\.text) == [words] }, "\(name)")
            let eligible = pipeline.segments.filter { !pipeline.historyExcludedIDs.contains($0.id) }
            #expect(eligible.map(\.text) == (item["save"] as! Bool ? [words] : []), "\(name)")
        }
    }
}

private actor PauseConnector: HomeServerConnecting {
    let live: ScriptedSocket
    var checked = false

    init(_ live: ScriptedSocket) { self.live = live }

    func open(_ url: URL) async throws -> any HomeServerSocket {
        defer { checked = true }
        return checked ? live : ScriptedSocket(helloReply: ready)
    }
}

@MainActor
struct PauseAnswerTests {
    @Test(arguments: ["live", "pause", "streaming", "older first", "timeout"])
    func switchRequests(mode: String) async throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/logic/pause-answer.json")
        let words = try JSONDecoder().decode([String].self, from: Data(contentsOf: file))
        let kind: TranscriptionEngineKind = mode == "streaming" ? .cloud : .appleSpeech
        let engine = FakeEngine(kind: kind)
        let (pipeline, audio, _) = makePipeline(engines: [kind: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.engine = kind
        settings.saveHistory = false
        var finished = 0
        pipeline.onPauseFinished = { finished += 1 }
        await pipeline.start(settings: settings)
        audio.push([Float](repeating: 0.2, count: 16_000))
        try #require(await eventually { engine.samplesSeen.count == 16_000 })
        let old = try #require(engine.request)
        pipeline.excludePendingFromHistory()
        audio.push([Float](repeating: 0, count: 1_600))
        try #require(await eventually { engine.samplesSeen.count == 17_600 && engine.streamsStarted == 2 })
        if mode != "live" {
            pipeline.pause()
            if mode != "older first" { engine.endStream() }
            try await Task.sleep(for: .milliseconds(300))
            #expect(finished == 0)
        }
        if mode == "timeout" {
            #expect(await eventually { finished == 1 })
        }
        let id = UUID()
        old.yield(TranscriptToken(utteranceID: id, text: words[0], isFinal: true, timestamp: 1_000))
        old.finish()
        if mode == "timeout" {
            await Task.yield()
            #expect(pipeline.segments.map(\.text) == [CaptionStabilizer.cutOffMark])
            return
        }
        #expect(await eventually { pipeline.segments.map(\.text) == [words[0]] })
        #expect(pipeline.historyExcludedIDs == [id])
        if mode == "live" || mode == "older first" {
            #expect(finished == 0)
            engine.emit(TranscriptToken(utteranceID: UUID(), text: words[1], isFinal: true, timestamp: 1_001))
            if mode == "older first" { engine.endStream() }
            #expect(await eventually {
                pipeline.segments.filter { !pipeline.historyExcludedIDs.contains($0.id) }.map(\.text) == [words[1]]
            })
        }
        if mode != "live" {
            #expect(await eventually { finished == 1 })
        }
    }

    @Test func pauseKeepsBothReplies() async throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/logic/pause-answer.json")
        let words = try JSONDecoder().decode([String].self, from: Data(contentsOf: file))
        let socket = ScriptedSocket(helloReply: ready, afterEnd: words.enumerated().map { text($0.offset, $0.element, final: true) })
        let home = HomeServerEngine(address: "10.0.0.5", token: { "1234" }, connector: PauseConnector(socket))
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in home }, embedder: FakeEmbedder())
        var settings = AppSettings.default
        settings.engine = .homeServer
        await pipeline.start(settings: settings)
        for _ in 0..<2 { audio.push([Float](repeating: 0.2, count: 16_000)) }
        await socket.until { $0.sentBytes == 64_000 }
        try #require(await socket.sentBytes == 64_000)
        pipeline.pause()
        #expect(!audio.isCapturing)
        #expect(pipeline.phase == .paused)
        audio.push([Float](repeating: 0.3, count: 16_000))
        await socket.until { $0.isClosed }
        _ = await eventually(within: .seconds(60)) { pipeline.segments.count == 2 }
        #expect(pipeline.segments.filter(\.isSettled).map(\.text) == words)
        #expect(await socket.sentBytes == 64_000)
        #expect(pipeline.phase == .paused)
    }

    @Test(arguments: [true, false])
    func clearAndResumeRejectAnOldReply(clear: Bool) async throws {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.2, count: 16_000))
        try #require(await eventually { !engine.samplesSeen.isEmpty })
        pipeline.pause(releasingAudio: true)
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "Old answer", isFinal: true, timestamp: 1_000))
        if clear { pipeline.clearTranscript() } else { await pipeline.resume() }
        await Task.yield()
        #expect(pipeline.segments.isEmpty)
    }

    @Test(arguments: [TranscriptionEngineKind.cloud, .whisperKit, .appleSpeech])
    func lastPassUpdatesTheQuestionInPlace(kind: TranscriptionEngineKind) async throws {
        let engine = FakeEngine(kind: kind)
        let (pipeline, audio, _) = makePipeline(engines: [kind: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.engine = kind
        await pipeline.start(settings: settings)
        let question = UUID()
        audio.push([Float](repeating: 0.2, count: 16_000))
        engine.emit(TranscriptToken(utteranceID: question, text: "Is it", isFinal: false, timestamp: 1_000))
        try #require(await eventually { pipeline.segments.count == 1 && !engine.samplesSeen.isEmpty })
        pipeline.pause(releasingAudio: true)
        engine.emit(TranscriptToken(utteranceID: question, text: "Is it Monday?", isFinal: true, timestamp: 1_000))
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "No, Tuesday.", isFinal: true, timestamp: 1_001))
        engine.endStream()
        #expect(await eventually(within: .seconds(60)) { pipeline.segments.count == 2 })
        #expect(pipeline.segments.map(\.text) == ["Is it Monday?", "No, Tuesday."])
    }

    @Test func slowReplyLeavesOneGap() async throws {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push((0..<16_000).map { $0 % 2 == 0 ? 0.2 : -0.2 })
        try #require(await eventually { !engine.samplesSeen.isEmpty })
        pipeline.pause(releasingAudio: true)
        #expect(await eventually(within: .seconds(60)) { !pipeline.segments.isEmpty })
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "Too late", isFinal: true, timestamp: 1_000))
        await Task.yield()
        #expect(pipeline.segments.map(\.text) == [CaptionStabilizer.cutOffMark])
        #expect(pipeline.phase == .paused)
    }
}
