import Foundation
import Testing
@testable import OzenKit

/// A clock that only moves when a test moves it: a sleep ends once the
/// test has moved time past its end, or when its task is cancelled.
private final class SteppedClock: @unchecked Sendable {
    private let lock = NSLock()
    private var time: TimeInterval = 1_000
    private var nextID = 0
    private var waiting: [Int: (end: TimeInterval, resume: CheckedContinuation<Void, Never>)] = [:]

    var now: TimeInterval { lock.withLock { time } }
    var sleepers: Int { lock.withLock { waiting.count } }

    func sleep(_ seconds: TimeInterval) async {
        let id = lock.withLock { () -> Int in
            nextID += 1
            return nextID
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let cancelled = lock.withLock { () -> Bool in
                    if Task.isCancelled { return true }
                    waiting[id] = (time + seconds, continuation)
                    return false
                }
                if cancelled { continuation.resume() }
            }
        } onCancel: {
            lock.withLock { waiting.removeValue(forKey: id) }?.resume.resume()
        }
    }

    /// Says whether a sleep ended.
    func advance(_ seconds: TimeInterval) -> Bool {
        let due = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            time += seconds
            let ids = waiting.filter { $0.value.end <= time + 0.001 }.map(\.key)
            return ids.compactMap { waiting.removeValue(forKey: $0)?.resume }
        }
        due.forEach { $0.resume() }
        return !due.isEmpty
    }
}

private final class CountingDialer: CloudSocketConnecting, @unchecked Sendable {
    private let lock = NSLock()
    private let sockets: [StreamSocket]
    private var opened = 0

    init(_ sockets: [StreamSocket]) { self.sockets = sockets }

    var dialed: Int { lock.withLock { opened } }

    func open(_ url: URL, headers: [String: String]) async throws -> any HomeServerSocket {
        try lock.withLock {
            guard opened < sockets.count else { throw StreamGone() }
            opened += 1
            return sockets[opened - 1]
        }
    }
}

/// The network drops in the middle of a cloud line and comes back: the real
/// streaming engine and pipeline, a scripted connection and a scripted phone
/// model. Times are on the test's clock, a tenth of a second per piece of
/// audio.
@MainActor
private final class DropRig {
    let first = StreamSocket()
    let second = StreamSocket()
    let third = StreamSocket()
    let dialer: CountingDialer
    let http = FakeCloudHTTP()
    let phone = FakeEngine(kind: .whisperKit)
    let network = FakeNetworkMonitor(.wifi)
    let audio = FakeAudioCapturer()
    let clock = SteppedClock()
    let captions: CaptionPipeline
    var level: Float = 0
    var pausesEveryTwoSeconds = false
    private var pieces = 0

    init(pingSeconds: Double = 5, pongSeconds: Double = 8) {
        let dialer = CountingDialer([first, second, third])
        self.dialer = dialer
        let cloud = SonioxEngine(http: http, connector: dialer, pingSeconds: pingSeconds, pongSeconds: pongSeconds, apiKey: { "sx-test" })
        let phone = self.phone
        let clock = self.clock
        captions = CaptionPipeline(
            audio: audio,
            engineFactory: { settings -> any TranscriptionEngine in
                if settings.engine == .cloud { return cloud }
                return phone
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: network,
            now: { clock.now }
        )
        captions.cloudRecheckSleep = { await clock.sleep($0) }
    }

    func start() async {
        var settings = AppSettings.default
        settings.engine = .cloud
        await captions.start(settings: settings)
        #expect(captions.phase == .listening)
    }

    var seconds: Double { clock.now }
    var onPhone: Bool { captions.phase == .listening && captions.activeEngineKind == .whisperKit }
    var onCloud: Bool { captions.phase == .listening && captions.activeEngineKind == .cloud }
    var lines: [String] { captions.segments.map(\.text) }

    /// One tenth of a second: a piece of audio, and whatever was waiting
    /// for this moment.
    func step() async {
        let now = pausesEveryTwoSeconds && pieces % 25 >= 20 ? 0 : level
        pieces += 1
        audio.push((0..<1_600).map { $0 % 2 == 0 ? now : -now })
        let woke = clock.advance(0.1)
        try? await Task.sleep(for: .milliseconds(2))
        if woke { await settle() }
    }

    /// Lets a check that is under way finish, so that it costs no time on
    /// the test's clock.
    func settle() async {
        await eventually(within: .seconds(2)) { clock.sleepers > 0 || onCloud }
    }

    func run(_ duration: Double) async {
        for _ in 0..<Int((duration * 10).rounded()) { await step() }
    }

    /// Time passes until `condition` holds, at most `limit` of it.
    func run(upTo limit: Double, until condition: () -> Bool) async -> Bool {
        for _ in 0..<Int(limit * 10) {
            if condition() { return true }
            await step()
        }
        return condition()
    }

    func finalLine(_ socket: StreamSocket, _ text: String) async {
        await socket.deliver(#"{"tokens":[{"text":"\#(text)","is_final":true,"speaker":"1"},{"text":"<end>","is_final":true}]}"#)
    }

    func halfLine(_ socket: StreamSocket, _ text: String) async {
        await socket.deliver(#"{"tokens":[{"text":"\#(text)","is_final":false,"speaker":"1"}]}"#)
    }

    func phoneLine(_ text: String) {
        phone.emit(TranscriptToken(utteranceID: UUID(), text: text, isFinal: true, timestamp: clock.now))
    }

    func loseNetwork() {
        http.blackHole = true
        network.change(to: NetworkConditions(isConnected: false, isExpensive: false, isConstrained: false))
    }

    func regainNetwork() async {
        http.blackHole = false
        network.change(to: .wifi)
        await settle()
    }

    func speakLineAThenHalfOfLineB() async {
        level = 0.1
        await run(3)
        await finalLine(first, "apples are red")
        #expect(await eventually { lines == ["apples are red"] })
        level = 0.2
        await run(1.5)
        await halfLine(first, "bananas grow")
        #expect(await eventually { lines == ["apples are red", "bananas grow"] })
        await run(1.5)
    }

    func samplesOnPhone(_ level: Float) -> Int { phone.samplesSeen.count { abs($0) == level } }
}

@Suite("Cloud captions when the network drops and comes back", .serialized)
@MainActor
struct CloudNetworkDropTests {
    private func dropAndReturn(silent: Bool, talkingAtReturn: Bool) async {
        let rig = silent ? DropRig(pingSeconds: 0.5, pongSeconds: 1.5) : DropRig()
        defer { rig.captions.stop() }
        await rig.start()
        await rig.speakLineAThenHalfOfLineB()
        if silent {
            await rig.first.stopAnsweringPings()
        }
        let dropped = rig.seconds
        rig.loseNetwork()
        if silent {
            // The pings run on real time, so audio does too while they miss.
            for _ in 0..<100 where !rig.onPhone {
                await rig.step()
                try? await Task.sleep(for: .milliseconds(98))
            }
        } else {
            await rig.first.drop(with: URLError(.networkConnectionLost))
        }
        #expect(await eventually { rig.onPhone }, "no handover")
        let handover = rig.seconds - dropped
        #expect(await eventually { rig.samplesOnPhone(0.2) >= 3 * 16_000 }, "the phone heard \(rig.samplesOnPhone(0.2)) samples of line B")

        await rig.run(2)
        rig.phoneLine("bananas grow yellow")
        let soFar = ["apples are red", "bananas grow…", "yellow"]
        #expect(await eventually { rig.lines == soFar }, "\(rig.lines)")
        rig.level = 0.3
        await rig.run(3)
        rig.phoneLine("cherries taste sweet")
        #expect(await eventually { rig.lines == soFar + ["cherries taste sweet"] }, "\(rig.lines)")
        if talkingAtReturn {
            rig.pausesEveryTwoSeconds = true
        } else {
            rig.level = 0
        }
        await rig.run(30)

        let back = rig.seconds
        await rig.regainNetwork()
        #expect(await rig.run(upTo: 400) { rig.onCloud }, "never back on the cloud")
        let returned = rig.seconds - back
        rig.level = 0.4
        await rig.run(3)
        await rig.finalLine(rig.second, "dates keep long")
        #expect(await eventually { rig.lines.last == "dates keep long" }, "\(rig.lines)")
        await rig.run(5)

        print("silent=\(silent) talking=\(talkingAtReturn): to the phone \(handover) s, back to the cloud \(returned) s, lines \(rig.lines)")
        #expect(rig.lines == soFar + ["cherries taste sweet", "dates keep long"])
        #expect(handover <= (silent ? 5 : 1), "handover took \(handover) s")
        #expect(returned <= (talkingAtReturn ? 20 : 3), "back on the cloud after \(returned) s")
    }

    @Test("a connection that breaks mid-line goes to the phone at once and returns as soon as the network does", .timeLimit(.minutes(2)))
    func breaksWithAnError() async {
        await dropAndReturn(silent: false, talkingAtReturn: false)
    }

    @Test("a connection that goes silent mid-line goes to the phone within the ping limit with nothing lost", .timeLimit(.minutes(2)))
    func goesSilent() async {
        await dropAndReturn(silent: true, talkingAtReturn: false)
    }

    @Test("talk with only short breaths still goes back to the cloud soon after the network returns", .timeLimit(.minutes(2)))
    func talkAtReturn() async {
        await dropAndReturn(silent: false, talkingAtReturn: true)
    }

    @Test("a network return does not replace a cloud stream that keeps captioning")
    func networkReturnsWhileCloudStaysHealthy() async {
        let rig = DropRig()
        defer { rig.captions.stop() }
        await rig.start()
        await rig.speakLineAThenHalfOfLineB()
        rig.loseNetwork()
        await rig.run(1)
        await rig.regainNetwork()
        await rig.finalLine(rig.first, "bananas grow slowly")
        #expect(await eventually { rig.lines == ["apples are red", "bananas grow slowly"] })

        await rig.run(5)
        #expect(rig.onCloud)
        #expect(rig.phone.samplesSeen.isEmpty)
        #expect(rig.dialer.dialed == 1)
    }

    @Test("a network return before the old cloud stream reports failure still triggers a quick retry", .timeLimit(.minutes(2)))
    func backBeforeStreamFails() async {
        let rig = DropRig()
        defer { rig.captions.stop() }
        await rig.start()
        await rig.speakLineAThenHalfOfLineB()
        rig.loseNetwork()
        await rig.run(1)
        rig.level = 0
        await rig.regainNetwork()
        #expect(rig.onCloud)

        await rig.first.drop(with: URLError(.networkConnectionLost))
        #expect(await eventually { rig.onPhone })
        #expect(await rig.run(upTo: 15) { rig.onCloud && rig.dialer.dialed == 2 })
    }

    @Test("a brief network return does not hurry a cloud retry if the connection is lost again")
    func briefNetworkReturnDoesNotRetryWhileOffline() async {
        let rig = DropRig()
        defer { rig.captions.stop() }
        await rig.start()
        await rig.speakLineAThenHalfOfLineB()
        rig.loseNetwork()
        await rig.run(1)
        rig.level = 0
        await rig.regainNetwork()
        await rig.run(1)
        rig.loseNetwork()
        await rig.run(1)
        #expect(rig.onCloud)
        let checksBeforeDrop = rig.http.requests.count

        await rig.first.drop(with: URLError(.networkConnectionLost))
        #expect(await eventually { rig.onPhone })
        await rig.run(rig.captions.cloudReturnCheckSeconds + 1)
        #expect(rig.onPhone)
        #expect(rig.http.requests.count == checksBeforeDrop)

        await rig.regainNetwork()
        #expect(await rig.run(upTo: 15) { rig.onCloud && rig.dialer.dialed == 2 })
    }

    @Test("an expired network return does not hurry the next cloud retry", .timeLimit(.minutes(2)))
    func expiredNetworkReturnWaitsForNormalRetry() async {
        let rig = DropRig()
        defer { rig.captions.stop() }
        await rig.start()
        await rig.speakLineAThenHalfOfLineB()
        rig.loseNetwork()
        await rig.run(1)
        rig.level = 0
        await rig.regainNetwork()
        await rig.run(rig.captions.cloudRecheckSeconds + 1)
        #expect(rig.onCloud)
        let requestsBeforeDrop = rig.http.requests.count

        await rig.first.drop(with: URLError(.networkConnectionLost))
        #expect(await eventually { rig.onPhone })
        await rig.run(rig.captions.cloudReturnCheckSeconds + 1)
        #expect(rig.onPhone)
        #expect(rig.http.requests.count == requestsBeforeDrop)
        #expect(await rig.run(upTo: rig.captions.cloudRecheckSeconds + 5) { rig.onCloud && rig.dialer.dialed == 2 })
    }

    @Test("a network back while the phone's model is still getting ready is not forgotten", .timeLimit(.minutes(2)))
    func backWhileLoading() async {
        let rig = DropRig()
        defer { rig.captions.stop() }
        await rig.start()
        await rig.speakLineAThenHalfOfLineB()
        let gate = PrepareGate()
        rig.phone.prepareGate = gate
        rig.loseNetwork()
        await rig.first.drop(with: URLError(.networkConnectionLost))
        #expect(await eventually { rig.phone.heldPrepares == 1 })
        rig.level = 0
        await rig.run(1)
        await rig.regainNetwork()
        await rig.run(1)
        let ready = rig.seconds
        await gate.open()
        #expect(await eventually { rig.captions.phase == .listening })
        #expect(await rig.run(upTo: 400) { rig.onCloud && rig.dialer.dialed == 2 }, "never back on the cloud")
        print("network back while loading: on the cloud \(rig.seconds - ready) s after the phone's model was ready")
        #expect(rig.seconds - ready <= rig.captions.cloudReturnCheckSeconds + 1, "back on the cloud after \(rig.seconds - ready) s")
    }

    @Test("one answered check followed by a service out of reach leaves the phone captioning through the next breath", .timeLimit(.minutes(2)))
    func answersOnceThenNot() async {
        let rig = DropRig()
        defer { rig.captions.stop() }
        await rig.start()
        await rig.speakLineAThenHalfOfLineB()
        rig.loseNetwork()
        await rig.first.drop(with: URLError(.networkConnectionLost))
        #expect(await eventually { rig.onPhone }, "no handover")
        await rig.run(2)
        rig.phoneLine("bananas grow yellow")
        let soFar = ["apples are red", "bananas grow…", "yellow"]
        #expect(await eventually { rig.lines == soFar }, "\(rig.lines)")
        rig.level = 0.3
        rig.pausesEveryTwoSeconds = true
        await rig.run(10)

        let asked = rig.http.requests.count
        await rig.regainNetwork()
        #expect(await eventually { rig.http.requests.count == asked + 1 }, "the first check did not ask the service")
        rig.http.blackHole = true
        await rig.run(30)
        rig.phoneLine("cherries taste sweet")

        #expect(await eventually { rig.lines == soFar + ["cherries taste sweet"] }, "\(rig.lines)")
        #expect(rig.onPhone)
        #expect(rig.dialer.dialed == 1, "switched back to a service out of reach")
        #expect(rig.http.requests.count > asked + 1, "the later checks did not ask the service")
    }

    @Test("a connection that keeps dropping is not hurried back by the network returning", .timeLimit(.minutes(2)))
    func keepsDropping() async {
        let rig = DropRig()
        defer { rig.captions.stop() }
        await rig.start()
        await rig.speakLineAThenHalfOfLineB()
        rig.level = 0
        for (socket, wait) in [(rig.first, 3.0), (rig.second, 121.0)] {
            rig.loseNetwork()
            await socket.drop(with: URLError(.networkConnectionLost))
            #expect(await eventually { rig.onPhone }, "no handover")
            await rig.settle()
            await rig.run(5)
            let back = rig.seconds
            await rig.regainNetwork()
            #expect(await rig.run(upTo: 400) { rig.onCloud }, "never back on the cloud")
            let returned = rig.seconds - back
            print("drop answered with \(returned) s")
            #expect(returned <= wait && returned >= wait - 21, "back on the cloud after \(returned) s")
        }
    }
}
