import Foundation
import Testing
@testable import OzenKit

@Suite("What the screens say about a call")
struct CallPresentationTests {
    private let dana = IncomingCall(id: "1", name: "Dana")

    private func plain(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.properties.generalCategory != .format }))
    }

    private func phone(_ from: String?) -> IncomingCall { IncomingCall(id: "1", source: .line, from: from) }

    @Test("a typed name always says it was typed, an ordinary call shows its number, and a missing one says so")
    func who() {
        Localization.$override.withValue(.english) {
            #expect(plain(CallPresentation.who(dana)) == "Name they typed: Dana")
            #expect(CallPresentation.who(IncomingCall(id: "1", name: " \n")) == "No name was typed")
            #expect(plain(CallPresentation.title(dana)) == "Call with “Dana”")
            #expect(CallPresentation.title(IncomingCall(id: "1")) == "Call by link")
            #expect(plain(CallPresentation.title(phone("+972501234567"))) == "Call with 050-123-4567")
            #expect(CallPresentation.title(phone(nil)) == "Call from an unknown number")
            #expect(CallPresentation.who(phone("")) == "Unknown number")
            #expect(CallPresentation.historyTitle(dana) == "Call with Dana")
            #expect(CallPresentation.historyTitle(phone("0501234567")) == "Call with 050-123-4567")
            #expect(CallPresentation.speaker(dana) == "Dana (in the call)")
            #expect(CallPresentation.speaker(phone("0501234567")) == "The caller")
        }
    }

    @Test("a name typed into an ordinary call's frame is not shown as if the phone company had sent it")
    func nameOnAnOrdinaryCall() {
        Localization.$override.withValue(.english) {
            let odd = IncomingCall(id: "1", name: "Mom", source: .line, from: nil)
            for text in [CallPresentation.who(odd), CallPresentation.title(odd), CallPresentation.historyTitle(odd), CallPresentation.speaker(odd)] {
                #expect(!text.contains("Mom"), "\(text)")
            }
        }
    }

    @Test("a number is written the way it is dialed at home", arguments: [
        ("+972501234567", "050-123-4567"), ("972501234567", "050-123-4567"), ("00972 50-123-4567", "050-123-4567"),
        ("0501234567", "050-123-4567"), ("+97221234567", "02-123-4567"), ("021234567", "02-123-4567"),
        ("+14155550123", "+14155550123"), ("*2700", "2700"), ("sip:0501234567", "050-123-4567"),
    ])
    func numbers(from: String, shown: String) {
        #expect(CallPresentation.number(from) == shown)
    }

    @Test("no number, or something that isn't one, is an unknown number", arguments: ["", "anonymous", "12", "\u{202E}"])
    func noNumber(from: String) {
        #expect(CallPresentation.number(from) == nil)
        #expect(CallPresentation.number(nil) == nil)
    }

    @Test("a name can't turn the text around it, add lines, or fill the card")
    func hostileName() {
        let name = CallPresentation.cleaned("\u{202E}Mom\u{2067}\n\n  calls\u{0007}" + String(repeating: "x", count: 90))
        #expect(name.hasPrefix("Mom calls"))
        #expect(name.count == 40)
        #expect(!name.unicodeScalars.contains { $0.properties.generalCategory == .format || $0.properties.generalCategory == .control })
    }

    @Test("time in a call reads like a clock")
    func duration() {
        #expect(CallPresentation.duration(-3) == "0:00")
        #expect(CallPresentation.duration(7.9) == "0:07")
        #expect(CallPresentation.duration(724) == "12:04")
        #expect(CallPresentation.duration(3_753) == "1:02:33")
    }

    @Test("a call nobody answered is missed however it stopped, and a hang-up says who did it")
    func endings() {
        for reason in [CallEndReason.callerLeft, .noAnswer, .lineLost, .hungUp] {
            #expect(CallEnding(reason, answered: false) == .missed, "\(reason)")
        }
        #expect(CallEnding(.callerLeft, answered: true) == .callerLeft)
        #expect(CallEnding(.lineLost, answered: true) == .lineLost)
        #expect(CallEnding(.hungUp, answered: true) == .hungUp)
        #expect(CallEnding(.hungUp, answered: true, hungUpBy: .phoneCall) == .phoneCall)
        #expect(CallEnding(.hungUp, answered: true, hungUpBy: .captionsStopping) == .captionsStopped)
        #expect(CallEnding(.declined, answered: false) == .declined)
        #expect(CallEnding(.answeredElsewhere, answered: true) == .answeredElsewhere)
    }

    @Test("only what the person did goes away alone on the full screen; the simple one always goes back by itself")
    func endingCards() {
        for ending in CallEnding.allCases {
            let own = [.hungUp, .declined, .answeredElsewhere].contains(ending)
            #expect((ending.hidesAfter(simple: false) != nil) == own, "\(ending)")
            #expect(ending.hidesAfter(simple: true) == 5, "\(ending)")
            #expect((ending.detail == nil) == (ending == .missed), "\(ending)")
        }
    }

    @Test("the notification keeps the typed name out of its title, and the missed one changes it in place")
    func notices() {
        Localization.$override.withValue(.english) {
            let ringing = CallPresentation.ringingNotice(dana)
            #expect(ringing.title == "Someone is calling")
            #expect(plain(ringing.body) == "Name they typed: Dana. Open Ozen to answer.")
            #expect(ringing.isUrgent && !ringing.isQuiet)
            #expect(AlertNotificationContent.isAlertIdentifier(ringing.identifier))
            let missed = CallPresentation.missedNotice(dana, at: "14:20")
            #expect(missed.identifier == ringing.identifier)
            #expect(missed.title == "Missed call")
            #expect(plain(missed.body) == "Name they typed: Dana · 14:20")
            #expect(missed.isQuiet)
        }
    }

    @Test("one brush of the hand never hangs up, a shaky double tap counts once, and a second tap does")
    func secondTap() {
        var hangUp = SecondTap()
        func tap(_ time: TimeInterval) -> Bool { hangUp.tap(at: time) }
        #expect(!hangUp.isWaiting(at: 10))
        #expect(!tap(10))
        #expect(hangUp.isWaiting(at: 10.1))
        #expect(!tap(10.2), "the same shaky tap")
        #expect(tap(11))
        #expect(!hangUp.isWaiting(at: 11))
        #expect(!tap(20))
        #expect(hangUp.isWaiting(at: 25.5), "a slow hand still has time")
        #expect(!hangUp.isWaiting(at: 26), "it calms down by itself")
        #expect(!tap(26.5), "too late: this is a first tap again")
        #expect(tap(27.5))
        #expect(!tap(30))
        #expect(!tap(29), "a clock set back starts over")
    }
}
