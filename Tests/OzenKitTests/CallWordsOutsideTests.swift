import Foundation
import Testing
@testable import OzenKit

@MainActor
struct CallWordsOutsideTests {
    private final class Phone {
        var isInFront = false
        var words: String?
        var posted: [AlertNotificationContent] = []
        var times: [Double] = []
        var now = 0.0
        var withdrawn = 0
    }

    private let phone = Phone()
    private let clock = StepClock()
    private let outside: CallWordsOutside

    init() {
        outside = CallWordsOutside(.init(
            isInFront: { [phone] in phone.isInFront },
            words: { [phone] in phone.words },
            post: { [phone] in
                phone.posted.append($0)
                phone.times.append(phone.now)
            },
            withdraw: { [phone] _ in phone.withdrawn += 1 }
        ), sleep: { [clock] in try await clock.sleep($0) })
    }

    private func pass(_ seconds: Double) async {
        var left = seconds
        while left > 0.001 {
            await soon("it looks again") { !clock.waits.isEmpty }
            phone.now += 0.1
            clock.pass(0.1)
            left -= 0.1
            for _ in 0..<20 { await Task.yield() }
        }
    }

    /// iOS often leaves a locked phone locked, or an unlocked one where it
    /// was. The person has just tapped Accept and sees no words.
    @Test func aCallAnsweredWithoutOzenComingUpHasItsNoticeWithinASecond() async {
        outside.callAnswered()
        #expect(phone.posted.isEmpty, "iOS gets a moment to open Ozen")
        await pass(1)
        #expect(phone.posted.count == 1 && phone.posted.first?.body == "", "also before the call is connected")
        #expect(phone.posted.first?.isQuiet == true && phone.posted.first?.comesUp == true, "the person is looking already")
        outside.callAnswered()
        await pass(1)
        #expect(phone.posted.count == 1)
        outside.callOver()
        #expect(phone.withdrawn == 1)
    }

    @Test func eachSentenceTakesThePlaceOfTheLastOneWhereItIsSeenAndWithoutASound() async {
        outside.callAnswered()
        await pass(5)
        let before = phone.posted.count
        for sentence in ["Hi, it's Dana.", "Are you coming today?", "Bring your keys."] {
            phone.words = sentence
            await pass(2.5)
        }
        let sentences = phone.posted.dropFirst(before)
        #expect(sentences.map(\.body) == ["Hi, it's Dana.", "Are you coming today?", "Bring your keys."])
        #expect(sentences.allSatisfy { $0.isQuiet && $0.comesUp }, "in a list nobody would see them during a call")
        #expect(Set(phone.posted.map(\.identifier)) == [CallWordsOutside.identifier])
        await pass(5)
        #expect(phone.posted.count == before + 3, "nothing new, nothing shown again")
        outside.callOver()
    }

    @Test func howeverFastTheSentencesComeTheNoticeChangesEveryTwoSecondsToTheNewest() async {
        outside.callAnswered()
        for sentence in 0..<60 {
            phone.words = "\(sentence)"
            await pass(0.2)
        }
        let gaps = zip(phone.times.dropFirst(), phone.times).map { $0 - $1 }
        #expect(phone.posted.count >= 5 && gaps.allSatisfy { $0 > 1.95 }, "also the one with the sound: \(phone.times)")
        for (notice, time) in zip(phone.posted, phone.times) {
            #expect(abs((Double(notice.body) ?? -9) - time / 0.2) <= 2, "not one from before: \(notice.body) at \(time)")
        }
        await pass(2.5)
        #expect(phone.posted.last?.body == "59")
        #expect(phone.posted.count { !$0.isQuiet } == 1)
        outside.callOver()
        #expect(phone.withdrawn == 1)
        await pass(0)
        for _ in 0..<50 { await Task.yield() }
        #expect(clock.waits.isEmpty, "nothing comes after the end of the call")
    }

    /// A phone that hides previews hides the words, and iOS alone decides
    /// that. What is left has to say what to do.
    @Test func withHiddenPreviewsTheNoticeStillSaysWhatToDo() async {
        await Localization.$override.withValue(.english) {
            outside.callAnswered()
            phone.words = "Hi, it's Dana."
            await pass(1)
        }
        let notice = phone.posted.first
        #expect(notice?.title == "Tap here to read the call" && notice?.title.contains("Dana") == false)
        #expect(AlertNotificationContent.categories.contains(notice?.categoryIdentifier ?? ""), "these keep their title")
        outside.callOver()
    }

    /// Once, for a phone that was put down or is held the wrong way.
    @Test func aPhoneThatStaysAsideMakesOneSound() async {
        outside.callAnswered()
        await pass(12)
        #expect(phone.posted.map(\.isQuiet) == [true, false] && phone.posted.allSatisfy(\.comesUp))
        outside.callOver()
        phone.posted = []
        outside.callAnswered()
        await pass(2)
        phone.isInFront = true
        await pass(10)
        #expect(phone.posted.map(\.isQuiet) == [true], "Ozen came up: no sound")
        outside.callOver()
    }

    @Test func nothingIsPostedWhileOzenShowsTheWordsAndTheNoticeGoesWhenItComesUp() async {
        phone.isInFront = true
        outside.callAnswered()
        await pass(3)
        #expect(phone.posted.isEmpty && phone.withdrawn == 0)
        phone.isInFront = false
        await pass(1)
        #expect(phone.posted.count == 1, "locked during the call")
        outside.cameToFront()
        #expect(phone.withdrawn == 1)
        phone.isInFront = true
        await pass(3)
        #expect(phone.posted.count == 1 && phone.withdrawn == 1)
        outside.callOver()
    }

    private func line(_ text: String, whole: Bool) -> TranscriptSegment {
        TranscriptSegment(id: UUID(), text: text, isCommitted: whole, startTimestamp: 0, lastUpdateTimestamp: 0)
    }

    @Test func theNewestWholeSentenceIsShown() {
        #expect(CallWordsOutside.sentence(in: []) == nil)
        #expect(CallWordsOutside.sentence(in: [line("Hi, it's", whole: false)]) == "Hi, it's", "better than nothing")
        let said = [line("Hi, it's Dana.", whole: true), line("Are you co", whole: false)]
        #expect(CallWordsOutside.sentence(in: said) == "Hi, it's Dana.")
        #expect(CallWordsOutside.sentence(in: said + [line(" Are you coming today? ", whole: true)]) == "Are you coming today?")
        #expect(CallWordsOutside.sentence(in: [line("  ", whole: true)]) == nil)
    }

    @Test func aLongLineKeepsItsLastWholeSentences() {
        let first = "I was at the doctor this morning and they said that everything is fine with the new pills."
        let text = first + " So I'm coming to you at four. Is that all right?"
        #expect(text.count > CallWordsOutside.roomInANotice)
        #expect(CallWordsOutside.sentence(in: [line(text, whole: true)]) == "So I'm coming to you at four. Is that all right?")
        let endless = String(repeating: "word ", count: 60).trimmingCharacters(in: .whitespaces)
        #expect(CallWordsOutside.sentence(in: [line(endless, whole: true)]) == endless, "one sentence isn't cut")
        #expect(CallWordsOutside.sentence(in: [line("Version 2.5 costs 3.99 today", whole: true)]) == "Version 2.5 costs 3.99 today")
    }
}
