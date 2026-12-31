import Foundation
import Testing
@testable import OzenKit

@MainActor
struct HomeCallLineTests {
    static let away = CallComputer(address: "wss://home.tail0example.ts.net", pairingCode: "secret", shownName: "Savta")
    static let link = URL(string: "https://home.tail0example.ts.net" + CallSocket.path)!

    @MainActor
    final class Setup {
        let clock = StepClock()
        let connector: CallConnector
        var computer: CallComputer? = HomeCallLineTests.away
        var phases: [CallPhase] = []
        private(set) var line: HomeCallLine!

        init(_ connector: CallConnector) {
            self.connector = connector
            line = HomeCallLine(connector: connector, client: "Ozen test", now: { 1_000 }, sleep: { [clock] in try await clock.sleep($0) }) { [weak self] in
                self?.computer
            }
            line.onPhaseChange = { [weak self] in self?.phases.append($0) }
        }

        /// Seconds the line counts one by one. While it also waits a second
        /// to connect again, time must not pass before both have begun. A
        /// line just replaced can wait a second too, to say goodbye.
        func seconds(_ count: Int, whileReconnecting: Bool = false) async {
            let waiting = { [clock] in clock.waits.filter { $0 == 1 }.count >= (whileReconnecting ? 2 : 1) }
            for _ in 0..<count {
                await soon("the line's clock") { waiting() }
                clock.pass(1)
                await soon("the next second") { waiting() || !line.phase.isBusy }
            }
        }

        func connected(to socket: CallSocket, id: String = "a") async {
            line.open()
            await soon("ready") { line.state == .ready }
            socket.call(id, "ringing", #","name":"Dana","source":"link""#)
            await soon("the ring") { line.phase == .ringing(IncomingCall(id: id, name: "Dana")) }
            line.answer()
            await soon("the answer") { socket.said.contains("answer \(id)") }
            socket.call(id, "connected")
            await soon("connected") { line.phase.isConnected }
        }
    }

    private static func pcm(_ value: Float, _ samples: Int) -> Data { HomeServer.pcm16([Float](repeating: value, count: samples)) }

    // MARK: - The line

    @Test func offAsksNobodyAndOpenSaysHelloAndGivesTheLink() async throws {
        let socket = CallSocket()
        let setup = Setup(CallConnector(socket))
        #expect(setup.line.state == .off && setup.connector.urls.isEmpty)
        setup.line.open()
        #expect(setup.line.state == .connecting)
        await soon("ready") { setup.line.state == .ready }
        #expect(setup.line.link == Self.link && !setup.line.needsAwayAddress)
        #expect(setup.connector.urls == ["wss://home.tail0example.ts.net"])
        let hello = try #require(try JSONSerialization.jsonObject(with: Data(socket.sentTexts[0].utf8)) as? [String: Any])
        #expect(hello["purpose"] as? String == "calls" && hello["token"] as? String == "secret")
        #expect(hello["name"] as? String == "Savta" && hello["client"] as? String == "Ozen test")
    }

    @Test func anAddressThatOnlyWorksAtHomeRingsButGivesNoLink() async {
        let socket = CallSocket()
        let setup = Setup(CallConnector(socket))
        setup.computer = CallComputer(address: "wss://192.168.1.20:8765", certificatePin: "pin", pairingCode: "secret")
        setup.line.open()
        await soon("ready") { setup.line.state == .ready }
        #expect(setup.line.link == nil && setup.line.needsAwayAddress)
        #expect(setup.connector.pins == ["pin"])
        socket.call("a", "ringing", #","source":"line","from":"0501234567""#)
        await soon("the ring") { setup.line.phase == .ringing(IncomingCall(id: "a", source: .line, from: "0501234567")) }
    }

    @Test func whatOnlyAPersonCanFixIsNotTriedAgainAndAgain() async {
        let cases: [(CallComputer?, [Result<CallSocket, any Error>], CallLineProblem)] = [
            (nil, [], .notSetUp),
            (CallComputer(address: "wss://home.tail0example.ts.net", pairingCode: ""), [], .notSetUp),
            (CallComputer(address: "not an address", pairingCode: "secret"), [], .notSetUp),
            (Self.away, [.success(CallSocket(helloReply: #"{"type":"error","code":"unauthorized","detail":""}"#))], .refused),
            (Self.away, [.failure(CertificateMismatch())], .refused),
            (Self.away, [.success(CallSocket(helloReply: #"{"type":"ready","version":1,"model":"large"}"#))], .needsUpdate),
        ]
        for (computer, answers, problem) in cases {
            let setup = Setup(CallConnector(answers + [.success(CallSocket())]))
            setup.computer = computer
            setup.line.open()
            await soon("\(problem)") { setup.line.state == .needsAttention(problem) }
            await soon("nothing waits to try again") { setup.clock.waits.allSatisfy { $0 != 1 } }
            setup.computer = Self.away
            setup.line.open()
            #expect(setup.line.state == .needsAttention(problem))
            await soon("ready once it is fixed") { setup.line.state == .ready }
        }
    }

    @Test func aComputerThatIsOffIsAskedLessAndLessOftenAndAtOnceWhenTheAppComesBack() async {
        let setup = Setup(CallConnector([]))
        setup.line.open()
        for (tries, wait) in [1.0, 2, 5, 10, 20, 40, 60, 60].enumerated() {
            await soon("a wait of \(wait) s") { setup.line.state == .unreachable && setup.clock.waits == [wait] }
            #expect(setup.connector.urls.count == tries + 1)
            setup.clock.pass(wait)
        }
        await soon("the next wait") { setup.clock.waits == [60] }
        let tries = setup.connector.urls.count
        setup.line.open()
        await soon("a try at once") { setup.connector.urls.count == tries + 1 }
        await soon("short waits again") { setup.clock.waits == [1] }
    }

    @Test func aComputerThatNeverAnswersTheHelloIsGivenUpOn() async {
        let silent = CallSocket(helloReply: nil)
        let setup = Setup(CallConnector(silent, CallSocket()))
        setup.line.open()
        await soon("the hello's own limit") { setup.clock.waits == [10] }
        setup.clock.pass(10)
        await soon("given up") { silent.isClosed && setup.line.state == .unreachable }
        await soon("the wait") { setup.clock.waits == [1] }
        setup.clock.pass(1)
        await soon("ready") { setup.line.state == .ready }
    }

    @Test func aConnectionThatDiedWithoutAWordIsNoticedAndMadeAgain() async {
        let dead = CallSocket(), next = CallSocket()
        let setup = Setup(CallConnector(dead, next))
        setup.line.open()
        await soon("the first ping's wait") { setup.clock.waits == [20] }
        setup.clock.pass(20)
        await soon("a ping") { dead.pings == 1 && setup.clock.waits == [8] }
        setup.clock.pass(8)
        await soon("the next wait: it answered") { setup.clock.waits == [20] }
        dead.answersPings = false
        setup.clock.pass(20)
        await soon("another ping") { dead.pings == 2 && setup.clock.waits == [8] }
        setup.clock.pass(8)
        await soon("closed") { dead.isClosed && setup.line.state == .unreachable }
        #expect(setup.line.link == nil)
        await soon("the wait") { setup.clock.waits.contains(1) }
        setup.clock.pass(1)
        await soon("ready again") { setup.line.state == .ready && setup.line.link == Self.link }
    }

    @Test func aLineThatDiedWhileTheAppSleptIsNoticedAsSoonAsTheAppIsBack() async {
        let dead = CallSocket(), next = CallSocket()
        let setup = Setup(CallConnector(dead, next))
        setup.line.open()
        await soon("ready") { setup.line.state == .ready && setup.clock.waits == [20] }
        setup.line.open()
        await soon("proved") { dead.pings == 1 && setup.clock.waits == [2, 20] }
        setup.clock.pass(2)
        await soon("alive, so kept") { setup.clock.waits == [20] }
        #expect(!dead.isClosed)
        dead.answersPings = false
        setup.line.open()
        await soon("asked again") { dead.pings == 2 && setup.clock.waits == [2, 20] }
        setup.clock.pass(2)
        await soon("a new one") { dead.isClosed && setup.clock.waits == [1] }
        setup.clock.pass(1)
        await soon("ready again") { setup.line.state == .ready && !next.sentTexts.isEmpty }
    }

    @Test func aNewLinkReplacesTheOld() async {
        let socket = CallSocket()
        let setup = Setup(CallConnector(socket))
        setup.line.open()
        await soon("ready") { setup.line.state == .ready }
        setup.line.makeNewLink()
        await soon("asked") { socket.said == ["new_link"] }
        socket.deliver(.text(#"{"type":"link","path":"/call/ZZZZZZZZZZZZZZZZZZZZZZ"}"#))
        await soon("the new link") { setup.line.link?.path == "/call/ZZZZZZZZZZZZZZZZZZZZZZ" }
    }

    @Test func changedSettingsConnectAgainButNotInTheMiddleOfACall() async {
        let first = CallSocket(), second = CallSocket(), third = CallSocket()
        let setup = Setup(CallConnector(first, second, third))
        setup.line.open()
        await soon("ready") { setup.line.state == .ready }
        setup.line.open()
        setup.computer?.shownName = "Saba"
        setup.line.open()
        await soon("connected again") { second.sentTexts.first?.contains("Saba") == true && setup.line.state == .ready }
        await setup.connected(to: second)
        setup.computer?.pairingCode = "other"
        setup.line.open()
        await setup.seconds(2)
        #expect(setup.line.phase.isConnected && setup.connector.urls.count == 2)
        setup.line.hangUp()
        await soon("connected again after it") { third.sentTexts.first?.contains("other") == true }
        await soon("the goodbye went out first") { second.said.last == "hang_up a" }
    }

    @Test func closingEndsTheCallTellsTheComputerAndStaysOff() async {
        let socket = CallSocket()
        let setup = Setup(CallConnector(socket))
        await setup.connected(to: socket)
        setup.line.close()
        #expect(setup.line.state == .off && setup.line.link == nil && setup.line.sound == nil)
        #expect(setup.phases.last == .ended(IncomingCall(id: "a", name: "Dana"), .hungUp))
        await soon("told, then closed") { socket.said.last == "hang_up a" && socket.isClosed }
        #expect(setup.connector.urls.count == 1)
    }

    @Test func theDeviceIsToldAtEveryConnection() async {
        let first = CallSocket(), second = CallSocket()
        let setup = Setup(CallConnector(first, second))
        setup.line.registerDevice(pushToken: "abc", sandbox: true)
        setup.line.open()
        await soon("told") { first.sentTexts.last == #"{"push":"abc","sandbox":true,"type":"device"}"# }
        first.drop()
        await soon("the wait") { setup.clock.waits.contains(1) }
        setup.clock.pass(1)
        await soon("told again") { second.sentTexts.last == first.sentTexts.last }
        setup.line.registerDevice(pushToken: nil, sandbox: true)
        await soon("forgotten") { second.sentTexts.last == #"{"push":null,"type":"device"}"# }
    }

    // MARK: - A call

    @Test func theMicrophoneOpensOnlyOnceConnectedAndClosesWithMuteAndTheEnd() async throws {
        let socket = CallSocket()
        let setup = Setup(CallConnector(socket))
        setup.line.open()
        await soon("ready") { setup.line.state == .ready }
        socket.call("a", "ringing", #","name":"Dana""#)
        await soon("the ring") { setup.line.phase.isBusy }
        #expect(setup.line.sound == nil)
        setup.line.answer()
        await soon("the answer") { socket.said == ["answer a"] }
        #expect(setup.line.sound == nil && !setup.line.sendsMicrophone)
        socket.call("a", "connected")
        await soon("connected") { setup.line.phase == .connected(IncomingCall(id: "a", name: "Dana"), since: 1_000) }
        let sound = try #require(setup.line.sound)
        sound.sendRoom([Float](repeating: 0.5, count: 1_600))
        await soon("the microphone's sound") { socket.sentSound == [Self.pcm(0.5, 1_600)] }
        setup.line.isMuted = true
        sound.sendRoom([Float](repeating: 0.25, count: 1_600))
        setup.line.isMuted = false
        sound.sendRoom([Float](repeating: 0.125, count: 1_600))
        await soon("sound again") { socket.sentSound.count == 2 }
        #expect(socket.sentSound[1] == Self.pcm(0.125, 1_600))
        setup.line.hangUp()
        sound.sendRoom([Float](repeating: 0.75, count: 1_600))
        await soon("hung up") { socket.said == ["answer a", "hang_up a"] }
        #expect(socket.sentSound.count == 2 && setup.line.sound == nil && !sound.sendsRoom)
    }

    @Test func soundCountsAsGoingOutOnlyOnceTheConnectionTookAWholeFrame() async throws {
        let socket = CallSocket()
        let setup = Setup(CallConnector(socket))
        await setup.connected(to: socket)
        let sound = try #require(setup.line.sound)
        func hear(_ value: Float, _ count: Int) -> Bool {
            sound.sendRoom(RecordedChunk(samples: [Float](repeating: value, count: count), began: ProcessInfo.processInfo.systemUptime))
        }
        #expect(!hear(0.5, 160), "half a frame reaches nobody")
        #expect(!hear(0.5, 160), "a whole one that only waits in line doesn't either")
        await soon("the frame") { socket.sentSound == [Self.pcm(0.5, 320)] }
        await soon("counted") { hear(0.25, 320) }
        setup.line.isMuted = true
        #expect(!hear(0.125, 320))
        setup.line.isMuted = false
        #expect(!hear(0.75, 320), "each opening of the microphone starts from nothing")
        await soon("counted again") { hear(0.75, 320) }
        socket.takesSound = false
        await soon("a connection that takes nothing any more") { !hear(0.75, 1_600) }
        socket.takesSound = true
    }

    @Test func whatBelongsToAnotherCallNeverGoesOut() async throws {
        let socket = CallSocket()
        let setup = Setup(CallConnector(socket))
        await setup.connected(to: socket, id: "dana")
        setup.line.heard("hello", of: "dana")
        setup.line.say("wait", to: "dana")
        await soon("both") { socket.said.suffix(2) == ["heard dana", "say dana"] }
        socket.call("dana", "ended", #","reason":"caller_left""#)
        await soon("the end") { !setup.line.phase.isBusy }
        setup.line.heard("late", of: "dana")
        await setup.connected(to: socket, id: "noa")
        let before = socket.sentTexts.count
        setup.line.heard("see you tomorrow", of: "dana")
        setup.line.say("yes, at eight", to: "dana")
        setup.line.heard("good evening", of: "noa")
        await soon("the newest call's own") { socket.sentTexts.count > before }
        #expect(socket.said.dropFirst(before - 1) == ["heard noa"])
        #expect(!socket.sentTexts.contains { $0.contains("late") || $0.contains("tomorrow") || $0.contains("eight") })
    }

    @Test(arguments: [false, true])
    func whatOneComputerSaidIsForgottenWithItsAddressOrItsCode(inACall: Bool) async {
        for change in [CallComputer(address: "wss://other.tail0example.ts.net", pairingCode: "secret", shownName: "Savta"),
                       CallComputer(address: "wss://home.tail0example.ts.net", pairingCode: "other", shownName: "Savta")] {
            let first = CallSocket(), second = CallSocket(helloReply: nil)
            let setup = Setup(CallConnector(first, second))
            if inACall {
                await setup.connected(to: first)
            } else {
                setup.line.open()
                await soon("ready") { setup.line.state == .ready }
            }
            first.deliver(.text(#"{"type":"call_status","line":true,"push":true}"#))
            await soon("known") { setup.line.reach == CallReach(line: true, push: true) }
            setup.line.open()
            for _ in 0..<20 { await Task.yield() }
            #expect(setup.line.reach != nil && setup.line.link == Self.link)
            setup.computer = change
            setup.line.open()
            await soon("forgotten, though the other has said nothing yet") { setup.line.reach == nil && setup.line.link == nil }
            #expect(setup.line.phase.isConnected == inACall)
            if inACall {
                first.deliver(.text(#"{"type":"call_status","line":true,"push":true}"#))
                first.deliver(.text(#"{"type":"link","path":"/call/ZZZZZZZZZZZZZZZZZZZZZZ"}"#))
                first.call("a", "ended", #","reason":"caller_left""#)
                await soon("the other computer") { setup.connector.urls.count == 2 }
                #expect(setup.line.reach == nil && setup.line.link == nil, "said by the one before")
            }
            setup.line.close()
        }
    }

    @Test func aMuteFromBeforeTheConnectionStaysAndEndsWithTheCall() async throws {
        let socket = CallSocket()
        let setup = Setup(CallConnector(socket))
        setup.line.open()
        await soon("ready") { setup.line.state == .ready }
        socket.call("a", "ringing")
        await soon("the ring") { setup.line.phase.isBusy }
        setup.line.answer()
        setup.line.isMuted = true
        socket.call("a", "connected")
        await soon("connected") { setup.line.phase.isConnected }
        let sound = try #require(setup.line.sound)
        #expect(setup.line.isMuted && !sound.sendsRoom, "the person muted it, and the iPhone shows mute")
        setup.line.isMuted = false
        #expect(sound.sendsRoom)
        setup.line.isMuted = true
        // The next one rings before the end of this one was said.
        socket.call("b", "ringing")
        socket.call("a", "ended", #","reason":"caller_left""#)
        await soon("the end") { !setup.line.phase.isConnected }
        #expect(!setup.line.isMuted, "the next call begins with an open microphone")
    }

    @Test func aCallNobodyAnsweredHereNeverConnects() async {
        let socket = CallSocket()
        let setup = Setup(CallConnector(socket))
        setup.line.open()
        await soon("ready") { setup.line.state == .ready }
        socket.call("a", "ringing")
        socket.call("a", "connected")
        socket.deliver(.data(Self.pcm(0.5, 320)))
        await setup.seconds(5)
        #expect(setup.line.phase == .ringing(IncomingCall(id: "a")) && setup.line.sound == nil)
        #expect(socket.said.isEmpty && socket.sentSound.isEmpty)
    }

    @Test func theCallersSoundReachesOnlyItsOwnCall() async throws {
        let socket = CallSocket()
        let setup = Setup(CallConnector(socket))
        await setup.connected(to: socket)
        socket.deliver(.data(Self.pcm(0.5, 320)))
        let first = try #require(setup.line.sound)
        socket.call("a", "ended", #","reason":"caller_left""#)
        socket.deliver(.data(Self.pcm(0.25, 320)))
        socket.call("b", "ringing", #","name":"Noa""#)
        await soon("the next ring") { setup.line.phase == .ringing(IncomingCall(id: "b", name: "Noa")) }
        socket.deliver(.data(Self.pcm(0.25, 320)))
        setup.line.answer()
        socket.call("b", "connected")
        socket.deliver(.data(Self.pcm(0.75, 320)))
        socket.deliver(.data(Data([1, 2, 3])))
        await soon("connected") { setup.line.phase.isConnected }
        let second = try #require(setup.line.sound)
        socket.call("b", "ended", #","reason":"caller_left""#)
        await soon("ended") { !setup.line.phase.isBusy }
        var heard: [[Float]] = []
        for await chunk in first.listen() { heard.append(chunk) }
        #expect(heard.count == 1 && abs(heard[0][0] - 0.5) < 0.001)
        heard = []
        for await chunk in second.listen() { heard.append(chunk) }
        #expect(heard.count == 1 && abs(heard[0][0] - 0.75) < 0.001)
        #expect(setup.phases.count == 8)
    }

    @Test func aQuietLineIsShownAfterFiveSecondsAndOverWithTheFirstSound() async {
        let socket = CallSocket()
        let setup = Setup(CallConnector(socket))
        await setup.connected(to: socket)
        await setup.seconds(4)
        #expect(!setup.line.isQuiet)
        await setup.seconds(1)
        #expect(setup.line.isQuiet)
        let sound = setup.line.sound?.listen()
        socket.deliver(.data(Self.pcm(0, 320)))
        var frames = sound?.makeAsyncIterator()
        _ = await frames?.next()
        await setup.seconds(1)
        #expect(!setup.line.isQuiet)
        socket.call("a", "ending", #","seconds":60"#)
        await soon("the last minute") { setup.line.endsSoon }
    }

    @Test func aLineLostInACallEndsItAndTheLineComesBack() async {
        let first = CallSocket(), second = CallSocket()
        let setup = Setup(CallConnector(first, second))
        await setup.connected(to: first)
        first.drop()
        await soon("lost") { setup.line.phase == .ended(IncomingCall(id: "a", name: "Dana"), .lineLost) && setup.line.state == .unreachable }
        #expect(setup.line.sound == nil)
        await soon("the wait") { setup.clock.waits.contains(1) }
        setup.clock.pass(1)
        await soon("ready again") { setup.line.state == .ready }
        #expect(setup.line.phase == .ended(IncomingCall(id: "a", name: "Dana"), .lineLost))
        setup.line.clearEnded()
        #expect(setup.line.phase == .idle)
    }

    @Test func whatTheComputerSaysAboutOrdinaryCallsIsKnownWhileItIsThereAndNoFrameDisturbsACall() async throws {
        let first = CallSocket(), second = CallSocket()
        let setup = Setup(CallConnector(first, second))
        await setup.connected(to: first)
        #expect(setup.line.reach == nil)
        first.deliver(.text(#"{"type":"call_status","line":true,"push":false,"message":"x","phones":2,"checked":null}"#))
        await soon("known") { setup.line.reach == CallReach(line: true, push: false) }
        for broken in ["", "{", "[]", "null", #"{"type":7}"#, #"{"type":"call_status"}"#, #"{"type":"call_status","line":1,"push":true}"#, #"{"type":"call","id":"a"}"#, #"{"type":"call","id":"a","state":"dancing"}"#, #"{"type":"weather","line":false}"#] {
            first.deliver(.text(broken))
        }
        first.deliver(.data(Data([1])))
        first.deliver(.data(Data()))
        first.call("a", "ending")
        await soon("all read") { setup.line.endsSoon }
        #expect(setup.line.phase.isConnected && setup.line.state == .ready && !first.isClosed)
        #expect(setup.line.reach == CallReach(line: true, push: false))
        first.drop()
        await soon("not known") { setup.line.reach == nil && setup.line.state == .unreachable }
    }

    @Test func anAnswerWhoseLineDropsGoesOutAgainByItselfAndTheCallConnects() async {
        let first = CallSocket(), second = CallSocket()
        let setup = Setup(CallConnector(first, second))
        setup.line.open()
        await soon("ready") { setup.line.state == .ready }
        first.call("a", "ringing", #","name":"Dana""#)
        await soon("the ring") { setup.line.phase.isBusy }
        setup.line.answer()
        await soon("the answer") { first.said == ["answer a"] }
        first.drop()
        await soon("the wait") { setup.line.state == .unreachable && setup.clock.waits == [1, 1] }
        #expect(setup.line.phase == .connecting(IncomingCall(id: "a", name: "Dana")))
        setup.clock.pass(1)
        await soon("ready again") { setup.line.state == .ready }
        second.call("a", "ringing", #","name":"Dana""#)
        await soon("the answer again") { second.said == ["answer a"] }
        second.call("a", "connected")
        await soon("connected") { setup.line.phase.isConnected }
        #expect(setup.phases.count == 3)
    }

    @Test func aComputerThatStopsSayingItIsThereEndsTheCallAndIsConnectedToAgain() async throws {
        let first = CallSocket(), second = CallSocket()
        let setup = Setup(CallConnector(first, second))
        await setup.connected(to: first)
        first.deliver(.text(#"{"type":"alive"}"#))
        first.call("a", "ending")
        await soon("read") { setup.line.endsSoon }
        await setup.seconds(14)
        var heard = try #require(setup.line.sound).listen().makeAsyncIterator()
        first.deliver(.data(Self.pcm(0.5, 320)))
        #expect(await heard.next()?.count == 320)
        await setup.seconds(14)
        #expect(setup.line.phase.isConnected && !first.isClosed)
        await setup.seconds(1)
        #expect(setup.line.phase == .ended(IncomingCall(id: "a", name: "Dana"), .lineLost) && setup.line.sound == nil)
        await soon("closed, and the wait") { first.isClosed && setup.line.state == .unreachable && setup.clock.waits.contains(1) }
        setup.clock.pass(1)
        await soon("ready again") { setup.line.state == .ready && !second.sentTexts.isEmpty }
    }

    @Test func theComputerHearsWhichPhoneThisIsBeforeAnythingElseAndAKeptAnswerAfterItsRing() async {
        let socket = CallSocket()
        let setup = Setup(CallConnector(socket))
        setup.line.registerDevice(pushToken: "abc", sandbox: false)
        setup.line.open(for: IncomingCall(id: "p", source: .line))
        setup.line.answer()
        await soon("told") { socket.said.count == 1 && setup.line.state == .ready }
        socket.call("p", "ringing", #","source":"line""#)
        await soon("answered") { socket.said == ["device", "answer p"] }
    }

    @Test func aCallThatMayNotRingIsTurnedAwayAndTextGoesOnlyInACall() async {
        let socket = CallSocket()
        let setup = Setup(CallConnector(socket))
        setup.line.mayRing = { $0.source == .line }
        setup.line.open()
        await soon("ready") { setup.line.state == .ready }
        setup.line.say("too early", to: "a")
        socket.call("a", "ringing", #","source":"link""#)
        await soon("turned away") { socket.said == ["decline a"] }
        #expect(setup.phases.isEmpty)
        socket.call("b", "ringing", #","source":"line""#)
        await soon("the ring") { setup.line.phase.isBusy }
        setup.line.answer()
        socket.call("b", "connected")
        await soon("connected") { setup.line.phase.isConnected }
        setup.line.say("hello", to: "b")
        setup.line.heard("what you said", of: "b")
        await soon("both") { socket.said == ["decline a", "answer b", "say b", "heard b"] }
    }

    // MARK: - A call a push announced

    @Test func aPushRingsBeforeThereIsALineAndAnEarlyAnswerIsKept() async {
        let socket = CallSocket()
        let setup = Setup(CallConnector([.failure(URLError(.notConnectedToInternet)), .success(socket)]))
        let call = IncomingCall(id: "p", source: .line, from: "0501234567")
        setup.line.open(for: call)
        #expect(setup.line.phase == .ringing(call))
        setup.line.answer()
        #expect(setup.line.phase == .connecting(call) && setup.line.sound == nil)
        await soon("the failed try") { setup.line.state == .unreachable && setup.clock.waits == [1, 1] }
        #expect(setup.line.phase == .connecting(call))
        setup.clock.pass(1)
        await soon("ready") { setup.line.state == .ready }
        #expect(socket.said.isEmpty)
        socket.call("p", "ringing", #","source":"line","from":"0501234567""#)
        await soon("the kept answer") { socket.said == ["answer p"] }
        socket.call("p", "connected")
        await soon("connected") { setup.line.phase.isConnected && setup.line.sendsMicrophone }
    }

    @Test func aPushWithNoLineInTimeEndsTheCallTenSecondsAfterTheAnswer() async {
        let setup = Setup(CallConnector([]))
        let call = IncomingCall(id: "p", source: .line)
        setup.line.open(for: call)
        setup.line.answer()
        await setup.seconds(9, whileReconnecting: true)
        #expect(setup.line.phase == .connecting(call))
        await setup.seconds(1, whileReconnecting: true)
        #expect(setup.line.phase == .ended(call, .lineLost))
    }

    @Test func aPushWhoseCallerGaveUpEndsCleanlyOnceTheLineIsUp() async {
        let socket = CallSocket()
        let setup = Setup(CallConnector(socket))
        let call = IncomingCall(id: "p", source: .line)
        setup.line.open(for: call)
        setup.line.answer()
        await soon("ready") { setup.line.state == .ready }
        await setup.seconds(3)
        #expect(setup.line.phase == .ended(call, .callerLeft))
        #expect(setup.line.state == .ready && socket.sentSound.isEmpty)
    }

    @Test func aPushOverALineThatDiedWhileTheAppSleptMakesANewOne() async {
        let dead = CallSocket(), next = CallSocket()
        let setup = Setup(CallConnector(dead, next))
        setup.line.open()
        await soon("ready") { setup.line.state == .ready && setup.clock.waits == [20] }
        dead.answersPings = false
        let call = IncomingCall(id: "p", source: .line)
        setup.line.open(for: call)
        setup.line.answer()
        await soon("the proof's limit") { dead.pings == 1 && setup.clock.waits == [1, 2, 20] }
        setup.clock.pass(2)
        await soon("the dead line is closed") { dead.isClosed && setup.line.state == .unreachable }
        await soon("a short wait") { setup.clock.waits == [1, 1] }
        setup.clock.pass(1)
        await soon("ready again") { setup.line.state == .ready }
        next.call("p", "ringing", #","source":"line""#)
        await soon("the kept answer") { next.said == ["answer p"] }
    }

    @Test func aPushOverALiveLineKeepsIt() async {
        let socket = CallSocket()
        let setup = Setup(CallConnector(socket))
        setup.line.open()
        await soon("ready") { setup.line.state == .ready }
        let call = IncomingCall(id: "p", source: .line)
        setup.line.open(for: call)
        await soon("proved") { socket.pings == 1 }
        socket.call("p", "ringing", #","source":"line""#)
        await setup.seconds(4)
        #expect(setup.line.phase == .ringing(call) && !socket.isClosed)
        setup.line.answer()
        await soon("the answer") { socket.said == ["answer p"] }
        #expect(setup.connector.urls.count == 1)
    }

    // MARK: - What waits to be sent

    @Test func onASlowConnectionOldSoundIsDroppedAndTextNever() {
        let outbox = CallOutbox()
        for step in 0..<12 { outbox.put(sound: [Float](repeating: Float(step) / 16, count: 1_600)) }
        outbox.put("one")
        outbox.put("two")
        #expect(outbox.next() == .text("one"))
        #expect(outbox.next() == .text("two"))
        #expect(outbox.next() == .sound(Self.pcm(2.0 / 16, 1_600)))
        outbox.dropSound()
        #expect(outbox.next() == nil)
    }
}
