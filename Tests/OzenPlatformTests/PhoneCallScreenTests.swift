#if os(iOS)
import CallKit
import Foundation
import Testing
import OzenKit
@testable import OzenPlatform

@MainActor
private final class Listener: SystemCallListener {
    var log: [String] = []
    var answer: (any SystemCallAnswer)?
    func systemAnswered(_ id: UUID, _ answer: any SystemCallAnswer) { self.answer = answer; log.append("answered") }
    func systemEnded(_ id: UUID) { log.append("ended") }
    func systemMuted(_ id: UUID, _ isMuted: Bool) { log.append("muted \(isMuted)") }
    func systemStoppedWaiting(_ id: UUID) { log.append("stopped waiting") }
    func systemReset() { log.append("reset") }
    func systemAudio(isActive: Bool) { log.append("audio \(isActive)") }
}

/// CallKit's own actions don't say what became of them outside a real call.
/// The last two keep it apart: CallKit makes those without giving a
/// subclass's own properties their first values.
private final class WatchedAnswer: CXAnswerCallAction {
    nonisolated(unsafe) var results: [String] = []
    override func fulfill(withDateConnected date: Date) { results.append("connected") }
    override func fail() { results.append("failed") }
}

private final class WatchedEnd: CXEndCallAction {
    nonisolated(unsafe) var results: [String] = []
    override func fulfill() { results.append("done") }
    override func fail() { results.append("failed") }
}

private final class WatchedMute: CXSetMutedCallAction {
    nonisolated(unsafe) static var results: [String] = []
    override func fulfill() { Self.results.append("done") }
    override func fail() { Self.results.append("failed") }
}

private final class WatchedHold: CXSetHeldCallAction {
    nonisolated(unsafe) static var results: [String] = []
    override func fulfill() { Self.results.append("done") }
    override func fail() { Self.results.append("failed") }
}

@MainActor
struct PhoneCallScreenTests {
    private let screen = PhoneCallScreen()
    private let listener = Listener()
    private let provider = CXProvider(configuration: CXProviderConfiguration())

    init() { screen.listener = listener }

    @Test func aNumberIsGivenAsOneSoTheContactsNameShows() {
        let update = PhoneCallScreen.update(for: SystemCaller(number: "+972501234567"))
        #expect(update.remoteHandle?.type == .phoneNumber && update.remoteHandle?.value == "+972501234567")
        #expect(update.localizedCallerName == nil, "a name of Ozen's would hide the one in the contacts")
        #expect(!update.supportsHolding && !update.supportsGrouping && !update.supportsUngrouping && !update.supportsDTMF)
        #expect(update.hasVideo == PhoneCallScreen.showsWords)
        let hidden = PhoneCallScreen.update(for: SystemCaller(number: nil, text: "Unknown number"))
        #expect(hidden.remoteHandle?.type == .generic && hidden.localizedCallerName == "Unknown number")
    }

    @Test func oneCallAtATimeAndMissedOnesInRecents() {
        let configuration = PhoneCallScreen.configuration(icon: nil)
        #expect(configuration.maximumCallGroups == 1 && configuration.maximumCallsPerCallGroup == 1)
        #expect(configuration.includesCallsInRecents && configuration.supportsVideo == PhoneCallScreen.showsWords)
        #expect(configuration.ringtoneSound == nil, "the ringtone the person knows")
    }

    @Test func anAnswerStaysOpenUntilTheCallConnects() {
        let action = WatchedAnswer(call: UUID())
        screen.provider(provider, perform: action)
        #expect(listener.log == ["answered"] && action.results.isEmpty)
        listener.answer?.isConnected()
        listener.answer?.hasFailed()
        listener.answer?.isConnected()
        #expect(action.results == ["connected"], "CallKit takes one answer")
        let lost = WatchedAnswer(call: UUID())
        screen.provider(provider, perform: lost)
        listener.answer?.hasFailed()
        #expect(lost.results == ["failed"])
    }

    @Test func whatThePersonDoesIsPassedOn() {
        let (end, mute) = (WatchedEnd(call: UUID()), WatchedMute(call: UUID(), muted: true))
        screen.provider(provider, perform: end)
        screen.provider(provider, perform: mute)
        screen.provider(provider, timedOutPerforming: CXAnswerCallAction(call: UUID()))
        screen.provider(provider, timedOutPerforming: CXSetMutedCallAction(call: UUID(), muted: true))
        screen.provider(provider, didActivate: .sharedInstance())
        screen.provider(provider, didDeactivate: .sharedInstance())
        screen.providerDidReset(provider)
        #expect(end.results == ["done"] && WatchedMute.results == ["done"])
        #expect(listener.log == ["ended", "muted true", "stopped waiting", "audio true", "audio false", "reset"])
    }

    @Test func whatOzenCannotDoIsRefusedAndNotLeftWaiting() {
        let hold = WatchedHold(call: UUID(), onHold: true)
        screen.provider(provider, perform: hold)
        #expect(WatchedHold.results == ["failed"] && listener.log.isEmpty)
    }

    @Test func refusalsAndEndsAreTranslated() {
        func refusal(_ code: CXErrorCodeIncomingCallError.Code) -> SystemCallRefusal { PhoneCallScreen.refusal(for: CXErrorCodeIncomingCallError(code)) }
        #expect(refusal(.callUUIDAlreadyExists) == .alreadyThere)
        #expect(refusal(.filteredByDoNotDisturb) == .silenced && refusal(.filteredByBlockList) == .blocked)
        #expect(refusal(.unentitled) == .unavailable && refusal(.unknown) == .unavailable)
        #expect(PhoneCallScreen.refusal(for: NSError(domain: "other", code: 3)) == .unavailable)
        #expect(SystemCallEnd.allCases.map(PhoneCallScreen.reason) == [.failed, .remoteEnded, .unanswered, .answeredElsewhere])
    }

    @Test func aTokenIsWrittenAsTheComputerSendsItToApple() {
        #expect(PhoneCallPushes.text(Data([0x00, 0xAB, 0x7F])) == "00ab7f")
    }

    @Test(arguments: [("development", true), ("production", false)]) func theSignatureSaysWhichAddressToUse(environment: String, isDevelopment: Bool) {
        let list = """
        <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Entitlements</key><dict>\
        <key>aps-environment</key><string>\(environment)</string></dict></dict></plist>
        """
        let profile = Data([0x30, 0x82, 0xFF]) + Data(list.utf8) + Data([0xA0, 0x82])
        #expect(PhoneCallPushes.isDevelopment(profile: profile) == isDevelopment)
        #expect(!PhoneCallPushes.isDevelopment(profile: Data([1, 2, 3])))
    }

    @Test func callsThatAreOffHaveNoAddress() {
        let pushes = PhoneCallPushes(isSandbox: true)
        var told = 0
        pushes.onToken = { _, _ in told += 1 }
        pushes.stop()
        #expect(told == 0)
    }
}
#endif
