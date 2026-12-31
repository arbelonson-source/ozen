import Foundation
import Testing
@testable import OzenKit

@Suite(.timeLimit(.minutes(1)))
@MainActor
struct CallFarewellTests {
    private final class Keychain {
        var data: Data?
        var isLocked = false
        func load() throws -> Data? {
            if isLocked { throw CocoaError(.fileReadNoPermission) }
            return data
        }
    }

    private let keychain = Keychain()
    private let clock = StepClock()
    private let home = CallComputer(address: "wss://home.example", certificatePin: "pin", pairingCode: "1234")
    private let new = CallComputer(address: "wss://new.example", pairingCode: "5678")

    private func farewell(_ connector: CallConnector) -> CallFarewell {
        CallFarewell(connector: connector, load: { [keychain] in try keychain.load() }, save: { [keychain] in keychain.data = $0 }, sleep: { [clock] in try await clock.sleep($0) })
    }

    @Test(arguments: [true, false]) func aComputerThatIsNotUsedAnyMoreForgetsThePhone(replaced: Bool) async {
        let socket = CallSocket()
        let connector = CallConnector(socket)
        let farewell = farewell(connector)
        farewell.computerKnows(home, pushToken: "00ab", sandbox: true)
        farewell.computerIs(home)
        #expect(connector.urls.isEmpty)
        if replaced { farewell.computerIs(new) } else { farewell.callsAreOff() }
        await soon("it is told") { keychain.data == nil && socket.isClosed }
        #expect(connector.pins == ["pin"] && socket.sentTexts.first?.contains("1234") == true)
        // On a new connection the computer doesn't know which phone this is
        // until the phone says its address.
        #expect(socket.said == ["device", "device"])
        #expect(socket.sentTexts.dropFirst().first?.contains("00ab") == true && socket.sentTexts.last?.contains(#""push":null"#) == true)
    }

    @Test func aComputerOutOfReachIsToldLaterEvenAfterARestart() async {
        let first = CallConnector([])
        let before = farewell(first)
        before.computerKnows(home, pushToken: "00ab", sandbox: false)
        before.computerIs(new)
        await soon("it is tried") { first.urls.count == 1 }
        #expect(keychain.data != nil)

        let socket = CallSocket()
        let after = farewell(CallConnector(socket))
        after.tryNow()
        await soon("it is told") { keychain.data == nil }
        #expect(socket.said == ["device", "device"])
    }

    /// Replaced twice while out of reach, both go on waking the phone.
    @Test func everyComputerThatIsNotUsedAnyMoreIsTold() async {
        let away = CallConnector([])
        let before = farewell(away)
        before.computerKnows(home, pushToken: "00ab", sandbox: false)
        before.computerIs(new)
        before.computerKnows(new, pushToken: "00ab", sandbox: false)
        before.callsAreOff()
        await soon("both are tried") { Set(away.urls.map { $0.prefix(14) }) == ["wss://home.exa", "wss://new.exam"] }

        let (one, other) = (CallSocket(), CallSocket())
        let after = farewell(CallConnector(one, other))
        after.tryNow()
        await soon("both are told") { keychain.data == nil }
        #expect(one.said == ["device", "device"] && other.said == ["device", "device"])
        #expect(Set([one, other].compactMap(\.sentTexts.first).map { $0.contains("1234") }) == [true, false], "each with its own code")
    }

    @Test func oneComputerInUseAgainDoesNotKeepTheOthersFromBeingTold() async {
        let away = farewell(CallConnector([]))
        away.computerKnows(home, pushToken: "00ab", sandbox: false)
        away.computerIs(new)
        away.computerKnows(new, pushToken: "00ab", sandbox: false)
        away.computerIs(home)
        for _ in 0..<50 { await Task.yield() }
        let socket = CallSocket()
        let after = farewell(CallConnector(socket))
        after.tryNow()
        await soon("the new one is told") { keychain.data == nil }
        #expect(socket.sentTexts.first?.contains("5678") == true && socket.said == ["device", "device"])
    }

    @Test func theSameComputerUnderAnotherAddressIsNotToldGoodbye() async {
        let connector = CallConnector(CallSocket())
        let farewell = farewell(connector)
        farewell.computerKnows(home, pushToken: "00ab", sandbox: false)
        farewell.computerIs(CallComputer(address: "wss://home.tail.example", pairingCode: "1234"))
        farewell.tryNow()
        for _ in 0..<50 { await Task.yield() }
        #expect(connector.urls.isEmpty, "its calls would stop ringing here")
    }

    @Test func aComputerThatIsUsedAgainIsNotToldGoodbye() async {
        let silent = CallSocket(helloReply: nil)
        let connector = CallConnector(silent, CallSocket())
        let farewell = farewell(connector)
        farewell.computerKnows(home, pushToken: "00ab", sandbox: false)
        farewell.callsAreOff()
        await soon("it is on its way") { silent.sentTexts.count == 1 }
        farewell.computerIs(home)
        await soon("and called off") { silent.isClosed }
        farewell.tryNow()
        for _ in 0..<50 { await Task.yield() }
        #expect(silent.said.isEmpty && connector.urls.count == 1)
    }

    @Test func aComputerThatDoesNotAnswerIsTriedAgainLaterAndOneThatRefusesTheCodeIsNot() async {
        let silent = CallSocket(helloReply: nil)
        let refusing = CallSocket(helloReply: #"{"type":"error","code":"unauthorized"}"#)
        let connector = CallConnector(silent, refusing)
        let farewell = farewell(connector)
        farewell.computerKnows(home, pushToken: "00ab", sandbox: false)
        farewell.computerIs(new)
        await soon("it waits for an answer") { !clock.waits.isEmpty }
        clock.pass(10)
        await soon("and gives up for now") { silent.isClosed }
        await soon("until the next time") {
            farewell.tryNow()
            return connector.urls.count == 2
        }
        await soon("its code opens nothing any more") { keychain.data == nil }
        #expect(refusing.said.isEmpty)
    }

    @Test func whatWasKeptIsNotLostWhileItCannotBeRead() async {
        let away = farewell(CallConnector([]))
        away.computerKnows(home, pushToken: "00ab", sandbox: false)
        away.computerIs(new)
        let kept = keychain.data
        keychain.isLocked = true
        let socket = CallSocket()
        let farewell = farewell(CallConnector(socket))
        farewell.callsAreOff()
        farewell.tryNow()
        #expect(keychain.data == kept && kept != nil)
        keychain.isLocked = false
        farewell.tryNow()
        await soon("it is told after the unlock") { keychain.data == nil }
        #expect(socket.said == ["device", "device"])
    }
}
