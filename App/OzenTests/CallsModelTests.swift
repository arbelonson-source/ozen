import Foundation
import Testing
@testable import Ozen
@testable import OzenKit

private final class HandClock: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [UUID: (seconds: TimeInterval, wake: CheckedContinuation<Void, any Error>)] = [:]

    var asked: [TimeInterval] { lock.withLock { waiting.values.map(\.seconds) } }

    func sleep(_ seconds: TimeInterval) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { wake in
                lock.withLock { waiting[id] = (seconds, wake) }
                if Task.isCancelled { cancel(id) }
            }
        } onCancel: { cancel(id) }
    }

    private func cancel(_ id: UUID) {
        lock.withLock { waiting.removeValue(forKey: id) }?.wake.resume(throwing: CancellationError())
    }

    func pass(_ seconds: TimeInterval) {
        let due = lock.withLock {
            let due = waiting.filter { $0.value.seconds == seconds }
            for id in due.keys { waiting[id] = nil }
            return due.values.map(\.wake)
        }
        due.forEach { $0.resume() }
    }
}

@Suite("Calls as the screens show them", .timeLimit(.minutes(2)))
@MainActor
struct CallsModelTests {
    @MainActor
    private final class World {
        let line = FakeCallLine()
        let clock = HandClock()
        /// For the moment after a call in which nothing typed is said.
        let replies = HandClock()
        var settings = CallSettings(takesCalls: true)
        var interrupted = false
        var captionsRun = true
        var quietHour = false
        var silent = false
        var silentSince: [TimeInterval] = []
        var callerHears = true
        var screenReader = false
        var posted: [AlertNotificationContent] = []
        var withdrawn: [String] = []
        var notes: [String] = []
        var now: TimeInterval = 1_000
        private(set) var model: CallsModel!

        init() {
            let clock = clock, replies = replies
            model = CallsModel(line: line, around: CallsModel.Surroundings(
                settings: { [unowned self] in self.settings },
                isInterrupted: { [unowned self] in self.interrupted },
                captionsRun: { [unowned self] in self.captionsRun },
                isQuietHour: { [unowned self] in self.quietHour },
                screenReaderRuns: { [unowned self] in self.screenReader },
                postNotification: { [unowned self] in self.posted.append($0) },
                withdrawNotification: { [unowned self] in self.withdrawn.append($0) },
                isSilent: { [unowned self] in
                    self.silentSince.append($0)
                    return self.silent
                },
                callerHears: { [unowned self] in self.callerHears },
                now: { [unowned self] in self.now },
                sleep: { try await ($0 == CallsModel.repliesWaitSeconds ? replies : clock).sleep($0) },
                note: { [unowned self] in self.notes.append($0) }
            ))
        }

        func talk(name: String = "Dana", source: CallSource = .link, from: String? = nil, id: String = "a", for seconds: TimeInterval = 65) {
            line.connectsAtOnce = false
            line.ring(name: name, from: from, source: source, id: id)
            model.answer()
            line.connect(at: now)
            now += seconds
        }

        func until(_ what: () -> Bool) async -> Bool {
            for _ in 0..<400 {
                if what() { return true }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return what()
        }
    }

    @Test("a call by link rings again and again on the screen until it is answered")
    func ringsUntilAnswered() async {
        let world = World()
        world.line.connectsAtOnce = false
        world.line.ring(name: "Dana", id: "a")
        #expect(world.model.ringingCall?.name == "Dana")
        #expect(await world.until { world.model.ringCue != nil && world.clock.asked == [3] })
        let first = world.model.ringCue
        world.clock.pass(3)
        #expect(await world.until { world.model.ringCue != first && world.clock.asked == [3] })
        #expect(world.posted.isEmpty, "on the screen the card is enough")

        world.model.answer()
        #expect(world.model.ringingCall == nil)
        #expect(world.model.currentCall?.id == "a")
        #expect(!world.model.isConnected, "nothing is open before the line says so")
        #expect(world.model.connectedSince == nil)
        let last = world.model.ringCue
        #expect(await world.until { world.clock.asked.isEmpty })
        world.clock.pass(3)
        #expect(world.model.ringCue == last)

        world.line.connect(at: 1_000)
        #expect(world.model.connectedSince == 1_000)
    }

    @Test("an ordinary phone call rings on the iPhone's own screen: no card, buzz, flash or notification here")
    func ordinaryCallRingsOutside() async {
        let world = World()
        world.model.appActivityChanged(isActive: false)
        world.line.ring(from: "+972501234567", source: .line, id: "a")
        try? await Task.sleep(for: .milliseconds(60))
        #expect(world.model.ringingCall == nil)
        #expect(world.model.ringCue == nil)
        #expect(world.posted.isEmpty)
        world.line.end(.callerLeft)
        #expect(world.model.endedCard == nil, "the iPhone lists it with its other missed calls")
        #expect(!world.model.showsSimpleScreen)
        #expect(world.posted.isEmpty)
    }

    @Test("away from the screen it notifies, repeats, and hands over to the card on return")
    func notifiesWhileAway() async {
        let world = World()
        world.model.appActivityChanged(isActive: false)
        world.line.ring(name: "Dana", id: "a")
        #expect(await world.until { world.posted.count == 1 })
        #expect(world.model.ringCue == nil)
        for _ in 0..<CallsModel.ringsPerNotification {
            #expect(await world.until { world.clock.asked == [3] })
            world.clock.pass(3)
        }
        #expect(await world.until { world.posted.count == 2 })
        #expect(Set(world.posted.map(\.identifier)) == ["call-a"], "one notification, again, not two")

        world.model.appActivityChanged(isActive: true)
        #expect(world.withdrawn == ["call-a"])
        #expect(await world.until { world.model.ringCue != nil })
        #expect(world.posted.count == 2)
    }

    @Test("quiet hours keep the notification back, not the card")
    func quietHours() async {
        let world = World()
        world.quietHour = true
        world.model.appActivityChanged(isActive: false)
        world.line.ring(name: "Dana", id: "a")
        #expect(await world.until { world.clock.asked == [3] })
        #expect(world.posted.isEmpty)
        world.model.appActivityChanged(isActive: true)
        #expect(await world.until { world.model.ringCue != nil })
    }

    @Test("a call missed while away changes its notification in place and stays on the screen until it is closed")
    func missedWhileAway() async throws {
        let world = World()
        world.model.appActivityChanged(isActive: false)
        world.line.ring(name: "Dana", id: "a")
        #expect(await world.until { world.posted.count == 1 })
        world.line.end(.callerLeft)
        let missed = try #require(world.posted.last)
        #expect(world.posted.count == 2)
        #expect(missed.identifier == "call-a" && missed.isQuiet)
        #expect(world.model.endedCard?.ending == .missed)
        #expect(world.model.endedCard?.seconds == nil)
        #expect(world.model.endCue == nil, "it was felt already, while it rang")
        #expect(await world.until { world.clock.asked.isEmpty }, "nothing puts it away by itself")
        world.model.closeEnded()
        #expect(world.model.endedCard == nil)
        #expect(world.line.phase == .idle)
    }

    @Test("Answer on the notification answers that call, and one left from an earlier call does nothing")
    func notificationActions() {
        let world = World()
        world.line.ring(name: "Dana", id: "old")
        world.line.end(.callerLeft)
        world.line.ring(name: "Noa", id: "new")
        world.model.notificationAction(.answer, notice: "call-old")
        world.model.notificationAction(.decline, notice: "call-old")
        #expect(world.model.ringingCall?.id == "new")
        world.model.notificationAction(.answer, notice: "call-new")
        #expect(world.model.isConnected)
        world.model.notificationAction(.decline, notice: "call-new")
        #expect(world.model.isConnected, "Decline no longer means anything once answered")
    }

    @Test("it says why a call ended, and only what the person did goes away by itself")
    func endings() async {
        let cases: [(CallEndReason, CallEnding, TimeInterval?)] = [
            (.callerLeft, .callerLeft, nil), (.lineLost, .lineLost, nil), (.answeredElsewhere, .answeredElsewhere, 6),
        ]
        for (reason, ending, hides) in cases {
            let world = World()
            world.talk()
            world.line.end(reason)
            #expect(world.model.endedCard?.ending == ending)
            #expect(world.model.endedCard?.seconds == 65)
            #expect((world.model.endCue != nil) == ending.buzzes)
            guard let hides else { continue }
            #expect(await world.until { world.clock.asked == [hides] })
            world.clock.pass(hides)
            #expect(await world.until { world.model.endedCard == nil && world.line.phase == .idle })
        }
    }

    @Test("hanging up is told apart from a phone call coming in and from captions stopping")
    func whoHungUp() {
        let person = World()
        person.captionsRun = false
        person.talk()
        person.model.hangUp()
        #expect(person.model.endedCard?.ending == .hungUp)

        let phone = World()
        phone.talk()
        phone.interrupted = true
        phone.line.hangUp()
        #expect(phone.model.endedCard?.ending == .phoneCall)
        #expect(phone.model.endCue != nil)

        let captions = World()
        captions.talk()
        captions.captionsRun = false
        captions.line.hangUp()
        #expect(captions.model.endedCard?.ending == .captionsStopped)

        let elsewhere = World()
        elsewhere.talk()
        elsewhere.line.hangUp()
        #expect(elsewhere.model.endedCard?.ending == .hungUp, "from the iPhone's own call screen")
    }

    @Test("with VoiceOver on, how the call ended stays until it is closed")
    func staysForVoiceOver() async {
        let world = World()
        world.screenReader = true
        world.talk()
        world.model.hangUp()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(world.clock.asked.isEmpty)
        #expect(world.model.endedCard?.ending == .hungUp)
    }

    @Test("a new call takes the place of what was said about the last one, and the old timer can't touch it")
    func nextCallReplacesTheCard() async {
        let world = World()
        world.talk()
        world.model.hangUp()
        #expect(await world.until { world.clock.asked == [6] })
        world.line.ring(name: "Noa", id: "b")
        #expect(world.model.endedCard == nil)
        #expect(await world.until { world.clock.asked == [3] })
        world.clock.pass(6)
        #expect(world.model.ringingCall?.id == "b")
    }

    @Test("taps that come too late do nothing")
    func lateTaps() {
        let world = World()
        world.line.ring(name: "Dana", id: "a")
        world.line.end(.callerLeft)
        world.model.answer()
        world.model.decline()
        world.model.hangUp()
        #expect(world.model.endedCard?.ending == .missed)
        #expect(world.model.currentCall == nil)
        world.model.answer()
        #expect(!world.model.isConnected)
    }

    @Test("another phone answering first closes the card and says so")
    func answeredElsewhere() {
        let world = World()
        world.line.connectsAtOnce = false
        world.line.ring(name: "Dana", id: "a")
        world.model.answer()
        world.line.end(.answeredElsewhere)
        #expect(world.model.currentCall == nil)
        #expect(world.model.endedCard?.ending == .answeredElsewhere)
        #expect(world.model.endedCard?.seconds == nil)
    }

    @Test("declining a link offers a new one, which replaces the old and then waits to be shared")
    func newLinkAfterDecline() async {
        let world = World()
        let old = world.line.link
        world.line.ring(name: "Dana", id: "a")
        world.model.decline()
        #expect(world.model.endedCard?.ending == .declined)
        #expect(await world.until { world.clock.asked == [30] })
        world.model.makeNewLink()
        #expect(await world.until { world.model.newLink == .ready })
        #expect(world.line.link != old)
        #expect(world.line.linksMade == 1)
        world.clock.pass(30)
        try? await Task.sleep(for: .milliseconds(40))
        #expect(world.model.endedCard != nil, "the new link is still to be shared")
        world.model.closeEnded()
        #expect(world.model.newLink == .idle)
    }

    @Test("a second tap doesn't make a second link, and no answer is said as it is")
    func newLinkFails() async {
        let world = World()
        world.line.change(to: .unreachable, link: nil)
        #expect(world.line.link == nil)
        world.model.makeNewLink()
        world.model.makeNewLink()
        #expect(world.line.linksMade == 1)
    }

    @Test("a new link the computer is slow to confirm is said to be unconfirmed, not unchanged, and a late answer corrects it")
    func lateNewLink() async {
        let world = World()
        world.line.change(to: .ready, link: FakeCallLine.exampleLink)
        world.line.confirmsNewLinks = false
        world.model.makeNewLink()
        #expect(world.model.newLink == .making)
        #expect(await world.until {
            world.clock.pass(0.2)
            return world.model.newLink == .unconfirmed
        })
        #expect(CallLinkView.newLinkText(.unconfirmed)?.contains(CallText.newLinkUnconfirmed) == true)
        world.line.change(to: .ready, link: URL(string: "https://example.com/call/late"))
        #expect(await world.until {
            world.clock.pass(1)
            return world.model.newLink == .ready
        })
    }

    @Test("typed words go to a link's caller only, and are kept when the call ended or they are too long")
    func sending() throws {
        let world = World()
        #expect(!world.model.send("hello", to: "a"))
        world.talk()
        let call = try #require(world.model.currentCall?.id)
        #expect(world.model.sendsTypedText)
        #expect(world.model.send("  hello \n", to: call))
        #expect(!world.model.send("   ", to: call))
        #expect(world.model.send(String(repeating: "a", count: 500), to: call))
        #expect(!world.model.send(String(repeating: "a", count: 501), to: call))
        world.line.end(.callerLeft)
        #expect(!world.model.send("are you there?", to: call))
        #expect(world.line.said.count == 2)

        world.talk(id: "next")
        #expect(world.model.sendsTypedText && world.model.currentCall?.id == "next" && call != "next")
        #expect(!world.model.send("take the pills now", to: call), "the next caller must not get it")
        #expect(world.line.said.count == 2 && world.line.cameTooLate.isEmpty)

        let phone = World()
        phone.talk(name: "", source: .line, from: "0501234567")
        #expect(!phone.model.sendsTypedText)
        #expect(!phone.model.send("hello", to: try #require(phone.model.currentCall?.id)))
        #expect(phone.line.said.isEmpty)
    }

    @Test("nobody speaking shows, whether the caller is quiet or the line has no sound, and goes with the next word and with the call")
    func nobodySpeaks() async {
        let world = World()
        world.silent = true
        world.line.connectsAtOnce = false
        world.line.ring(name: "Dana", id: "a")
        #expect(!world.model.nobodySpeaks)
        world.model.answer()
        #expect(!world.model.nobodySpeaks, "not while it connects")
        world.line.connect(at: 1_000)
        #expect(await world.until { world.model.nobodySpeaks })
        #expect(world.silentSince.allSatisfy { $0 == 1_000 }, "what the room said before the call doesn't count")
        world.silent = false
        #expect(await world.until {
            world.clock.pass(CallsModel.silenceCheckSeconds)
            return !world.model.nobodySpeaks
        })
        world.line.goQuiet()
        #expect(await world.until {
            world.clock.pass(CallsModel.silenceCheckSeconds)
            return world.model.nobodySpeaks
        })
        world.line.end(.callerLeft)
        #expect(!world.model.nobodySpeaks)
    }

    @Test("the microphone starts on for each call and turns off and on again")
    func microphone() {
        let world = World()
        world.talk()
        #expect(world.line.sendsMicrophone)
        world.model.toggleMicrophone()
        #expect(!world.line.sendsMicrophone)
        world.model.toggleMicrophone()
        #expect(world.line.sendsMicrophone)
        world.model.toggleMicrophone()
        world.line.end(.callerLeft)
        world.talk()
        #expect(world.line.sendsMicrophone)
    }

    @Test("the simple screen is there from the moment of answering until a few seconds after the end, and leaves by itself")
    func simpleScreen() async {
        let world = World()
        world.settings.usesSimpleScreen = true
        world.line.connectsAtOnce = false
        world.line.ring(from: "0501234567", source: .line, id: "a")
        #expect(!world.model.showsSimpleScreen, "the iPhone's own screen rings")
        world.model.answer()
        #expect(world.model.showsSimpleScreen, "from the first second")
        world.line.connect(at: world.now)
        world.now += 30
        world.line.end(.callerLeft)
        #expect(world.model.showsSimpleScreen)
        #expect(world.model.ended?.ending == .callerLeft)
        #expect(world.model.endedCard == nil, "nothing is left on the screen underneath")
        #expect(await world.until { world.clock.asked == [5] })
        world.clock.pass(5)
        #expect(await world.until { !world.model.showsSimpleScreen && world.model.ended == nil })
        #expect(world.line.phase == .idle)
        #expect(world.model.endedCard == nil)
    }

    @Test("a call that is lost while it connects says so on the simple screen, and leaves by itself too")
    func simpleScreenWhenLost() async {
        let world = World()
        world.settings.usesSimpleScreen = true
        world.screenReader = true
        world.line.connectsAtOnce = false
        world.line.ring(from: nil, source: .line, id: "a")
        world.model.answer()
        world.line.end(.lineLost)
        #expect(world.model.showsSimpleScreen)
        #expect(world.model.ended?.ending == .lineLost)
        #expect(await world.until { world.clock.asked == [5] })
        world.clock.pass(5)
        #expect(await world.until { !world.model.showsSimpleScreen })
    }

    @Test("turning the switch during a call changes the next one, and a missed call never brings the simple screen")
    func simpleScreenSwitch() {
        let world = World()
        world.talk()
        world.settings.usesSimpleScreen = true
        #expect(!world.model.showsSimpleScreen)
        world.line.end(.callerLeft)
        #expect(!world.model.showsSimpleScreen)
        world.line.ring(name: "Dana", id: "b")
        world.line.end(.callerLeft)
        #expect(!world.model.showsSimpleScreen)
        #expect(world.model.endedCard?.ending == .missed)
        world.talk()
        #expect(world.model.showsSimpleScreen)
    }

    @Test("the journal says only that a call began, ended and how long it was")
    func journal() {
        let world = World()
        world.talk(name: "Dana", for: 65.4)
        world.line.end(.callerLeft)
        world.line.ring(name: "Noa", id: "b")
        world.model.decline()
        #expect(world.notes == ["call began", "call ended after 65 s"])
    }

    @Test("a microphone that doesn't reach the caller is said after two seconds, not while it starts, and is gone at once when it does")
    func callerUnheard() async {
        let world = World()
        world.callerHears = false
        world.talk(for: 0)
        func check(_ expected: Bool) async -> Bool {
            await eventually {
                world.clock.pass(CallsModel.silenceCheckSeconds)
                return world.model.callerUnheard == expected
            }
        }
        #expect(await eventually { !world.clock.asked.isEmpty }, "it has looked once")
        world.now += 1.5
        try? await Task.sleep(for: .milliseconds(50))
        world.clock.pass(CallsModel.silenceCheckSeconds)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(!world.model.callerUnheard)
        world.now += 1
        #expect(await check(true))
        world.callerHears = true
        #expect(await check(false))
        world.callerHears = false
        for _ in 0..<3 {
            world.clock.pass(CallsModel.silenceCheckSeconds)
            try? await Task.sleep(for: .milliseconds(50))
        }
        #expect(!world.model.callerUnheard, "it may only be starting again")
        world.now += 5
        #expect(await check(true))
        world.line.end(.callerLeft)
        #expect(!world.model.callerUnheard)
    }

    @Test("for two seconds after a call by link nothing typed is said aloud, and only after such a call")
    func repliesWait() async {
        let world = World()
        world.talk()
        #expect(!world.model.repliesWait)
        world.line.end(.callerLeft)
        #expect(world.model.repliesWait)
        #expect(await eventually {
            world.replies.pass(CallsModel.repliesWaitSeconds)
            return !world.model.repliesWait
        })
        world.talk(source: .line, from: "0501234567")
        world.line.end(.callerLeft)
        #expect(!world.model.repliesWait, "its replies were always said aloud")
        world.line.ring(name: "Dana", id: "c")
        world.line.end(.callerLeft)
        #expect(!world.model.repliesWait, "never answered")
    }

    @Test("a call answered before the first unlock takes up the person's screen once the settings can be read; the switch alone changes only the next call")
    func afterTheFirstUnlock() {
        let world = World()
        world.settings = CallSettings()
        world.talk()
        #expect(!world.model.showsSimpleScreen)
        world.settings = CallSettings(takesCalls: true, usesSimpleScreen: true)
        #expect(!world.model.showsSimpleScreen)
        world.model.settingsWereRead()
        #expect(world.model.showsSimpleScreen)
        world.line.end(.callerLeft)
        #expect(world.model.showsSimpleScreen, "and it says there that the call is over")
        world.model.closeEnded()
        world.model.settingsWereRead()
        #expect(!world.model.showsSimpleScreen)
    }
}

@Suite("Words and sizes on the call screens")
@MainActor
struct CallScreenWordsTests {
    private func moment(
        connected: Bool = true, captions: Bool = true, failure: PipelineFailure? = nil, words: Bool = false, ended: CallsModel.Ended? = nil
    ) -> SimpleCallScreen.Moment {
        .now(isConnected: connected, captionsRun: captions, failure: failure, hasWords: words, ended: ended)
    }

    @Test("the simple screen always has something calm to say until there are words")
    func moments() {
        Localization.$override.withValue(.english) {
            #expect(moment(connected: false).line == "Connecting the call…")
            #expect(moment(captions: false).line == "Connected. One moment, the words are coming.")
            #expect(moment().line == "Connected. Words will appear here.")
            #expect(moment(words: true).line == nil)
            #expect(moment(captions: false, words: true) == .reading)
            let ended = CallsModel.Ended(call: IncomingCall(id: "a"), ending: .callerLeft, at: 0, seconds: 3, wasAnswered: true)
            #expect(moment(connected: false, words: true, ended: ended) == .ended(title: "Call ended", detail: "The caller hung up."))
            let lost = CallsModel.Ended(call: IncomingCall(id: "a"), ending: .lineLost, at: 0, seconds: 3, wasAnswered: true)
            #expect(moment(connected: false, ended: lost) == .ended(title: "Call ended", detail: "The connection was lost."))
        }
    }

    @Test("when captions can't run it says so and why, also over words that are already there, and the call goes on")
    func noWords() {
        func why(_ kind: PipelineFailure.Kind, _ engine: EngineUnavailability.Kind? = nil) -> SimpleCallScreen.Moment {
            moment(captions: false, failure: PipelineFailure(kind: kind, detail: "", engineUnavailability: engine.map { EngineUnavailability(kind: $0, detail: "") }), words: true)
        }
        Localization.$override.withValue(.english) {
            #expect(why(.microphonePermissionDenied) == .noWords(why: "Ozen isn’t allowed to use the microphone."))
            #expect(why(.engineUnavailable, .noInternet) == .noWords(why: "There’s no internet."))
            #expect(why(.engineUnavailable, .homeServerUnreachable) == .noWords(why: "The home computer isn’t answering."))
            #expect(why(.transcriptionStopped) == .noWords(why: "Captions aren’t working."))
            #expect(why(.transcriptionStopped).line == "Connected, but there are no words right now.")
        }
        let failed = PipelineFailure(kind: .audioSessionFailed, detail: "")
        #expect(moment(connected: false, failure: failed) == .connecting)
        let ended = CallsModel.Ended(call: IncomingCall(id: "a"), ending: .callerLeft, at: 0, seconds: 3, wasAnswered: true)
        #expect(moment(failure: failed, ended: ended).line == ended.ending.title)
    }

    @Test("a caller who can't hear is said in every moment of a call, before the last minute and a silence and next to missing words, and not outside a call")
    func callerUnheardLine() {
        func details(_ moment: SimpleCallScreen.Moment, silent: Bool = true, unheard: Bool = true, soon: Bool = true) -> [String] {
            SimpleCallScreen.details(moment, nobodySpeaks: silent, callerUnheard: unheard, endsSoon: soon)
        }
        Localization.$override.withValue(.english) {
            let unheard = "The caller can’t hear you right now."
            #expect(details(.reading) == [unheard])
            #expect(details(.waitingForWords) == [unheard])
            #expect(details(.gettingReady) == [unheard])
            #expect(details(.noWords(why: "why")) == ["why", unheard])
            #expect(details(.reading, unheard: false) == ["The call ends in a minute, after four hours."])
            #expect(details(.reading, unheard: false, soon: false) == ["Nobody is speaking right now."])
            #expect(details(.reading, silent: false, unheard: false, soon: false).isEmpty)
            #expect(details(.connecting).isEmpty)
            #expect(details(.ended(title: "Call ended", detail: "why")) == ["why"])
        }
    }

    @Test("nothing the simple screen says is a question or an order, in any language")
    func onlyStatements() {
        let engines: [EngineUnavailability.Kind?] = [nil, .noInternet, .homeServerUnreachable]
        for language in UILanguage.allCases {
            Localization.$override.withValue(language) {
                var said = [CallText.connecting, CallText.wordsOnTheirWay, CallText.wordsWillAppear, CallText.noWords, CallText.nobodySpeaks, CallText.callerUnheard, CallText.endsSoon, CallText.connectionLost, CallText.hangUp, CallText.noWordsMicrophone]
                said += engines.map { SimpleCallScreen.Moment.why(PipelineFailure(kind: .engineUnavailable, detail: "", engineUnavailability: $0.map { EngineUnavailability(kind: $0, detail: "") })) }
                for ending in CallEnding.allCases where ending != .missed {
                    let ended = CallsModel.Ended(call: IncomingCall(id: "a"), ending: ending, at: 0, seconds: 3, wasAnswered: true)
                    let shown = moment(ended: ended)
                    said += [shown.line ?? "", shown.detail ?? ""]
                }
                for line in said { #expect(!line.contains { "?？؟;".contains($0) }, "\(language): \(line)") }
            }
        }
    }

    @Test("its words are far larger than ordinary captions on every screen, and never smaller than the size chosen")
    func sizes() {
        #expect(SimpleCallScreen.fontSize(for: CGSize(width: 375, height: 667), chosen: 30) == 53)
        #expect(SimpleCallScreen.fontSize(for: CGSize(width: 402, height: 874), chosen: 30) == 57)
        #expect(SimpleCallScreen.fontSize(for: CGSize(width: 874, height: 402), chosen: 30) == 57)
        #expect(SimpleCallScreen.fontSize(for: CGSize(width: 320, height: 568), chosen: 30) == 50)
        #expect(SimpleCallScreen.fontSize(for: CGSize(width: 1_032, height: 1_376), chosen: 30) == 96)
        #expect(SimpleCallScreen.fontSize(for: CGSize(width: 375, height: 667), chosen: 64) == 64)
    }

    @Test("every state of the line has its own plain words, and help only where a person has to act")
    func lineWords() {
        let states: [CallLineState] = [.connecting, .ready, .unreachable] + CallLineProblem.allCases.map { .needsAttention($0) }
        let words = states.map(CallLineStatus.words)
        #expect(Set(words.map(\.text)).count == states.count)
        #expect(CallLineStatus.words(for: .needsAttention(.notSetUp)).help == .setUp)
        #expect(CallLineStatus.words(for: .needsAttention(.needsUpdate)).help == .update)
        #expect(CallLineStatus.words(for: .ready).help == .none)
    }

    @Test("the last reply knows where it went, and starts out empty")
    func lastReply() {
        var last = LastReply()
        #expect(last.text == nil && last.destination == nil && !last.wentToCaller)
        last.gave("on my way", to: .caller(call: "a"))
        #expect(last.text == "on my way" && last.wentToCaller)
        last.gave("tea?", to: .aloud)
        #expect(last.text == "tea?" && !last.wentToCaller)
    }

    @Test("typing in an ordinary call promises that the caller hears it only while the microphone is on")
    func typingNote() {
        #expect(TypeToSpeakView.callNote(sendsToCaller: false, microphoneIsOn: true) == CallText.sayNoteLine)
        #expect(TypeToSpeakView.callNote(sendsToCaller: false, microphoneIsOn: false) == CallText.sayNoteLineMuted)
        #expect(TypeToSpeakView.callNote(sendsToCaller: true, microphoneIsOn: false) == CallText.sayNote, "the caller's page shows it")
        Localization.$override.withValue(.english) {
            #expect(!CallText.connected.contains("hear"))
        }
    }

    @Test("answering closes what covers the call, written big letters too, but not a recording being written or the question after pairing")
    func closesForACall() {
        let open: Set<CaptionCover> = [.settings, .bigLetters, .namingSpeaker, .backupQuestion]
        #expect(CaptionCover.closingForCall(open, recordingKeepsItsScreen: false) == [.settings, .bigLetters, .namingSpeaker])
        #expect(CaptionCover.closingForCall([.recording], recordingKeepsItsScreen: true).isEmpty)
    }

    @Test("what was typed is kept once, only when a call closed the form, and for that form")
    func keepsTyping() {
        var now: TimeInterval = 100
        let kept = KeptTyping(now: { now })
        kept.left("Dan", in: "name")
        #expect(kept.take(from: "name") == nil, "closed by the person")
        kept.closingForCall()
        now = 101
        kept.left("Dan", in: "name")
        kept.left("", in: "other")
        #expect(kept.take(from: "other") == nil)
        #expect(kept.take(from: "name") == "Dan")
        #expect(kept.take(from: "name") == nil)
        now = 103
        kept.left("Dana", in: "name")
        #expect(kept.take(from: "name") == nil)
    }

    @Test("during a call the big button gives way to a line that can't be pressed, since pausing would end the call")
    func noPauseDuringACall() {
        let shown = PhasePresentation.duringCall
        #expect(shown.action == .none)
        #expect(shown.actionLabel == nil)
        #expect(shown.title == CallText.listeningToCall)
    }
}
