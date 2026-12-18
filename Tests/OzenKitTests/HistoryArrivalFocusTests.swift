import Foundation
import Testing
@testable import OzenKit

struct HistoryArrivalFocusTests {
    @Test("focus that was on the wait moves to the first line when the conversation arrives")
    func movesToTheFirstLine() {
        let record = HistoryOpeningTests.conversation(lines: 120)
        #expect(HistoryOpening.lineToFocusOnArrival(in: record, focusWasOnTheWait: true, opensAtALine: false) == record.segments[0].id)
    }

    @Test("focus that was somewhere else stays where the person put it")
    func staysPut() {
        let record = HistoryOpeningTests.conversation(lines: 120)
        #expect(HistoryOpening.lineToFocusOnArrival(in: record, focusWasOnTheWait: false, opensAtALine: false) == nil)
    }

    @Test("a conversation opened at a search match or starred line keeps its own jump")
    func keepsTheJump() {
        let record = HistoryOpeningTests.conversation(lines: 120)
        #expect(HistoryOpening.lineToFocusOnArrival(in: record, focusWasOnTheWait: true, opensAtALine: true) == nil)
    }

    @Test("an empty conversation has no line to land on")
    func emptyConversation() {
        let record = HistoryOpeningTests.conversation(lines: 0)
        #expect(HistoryOpening.lineToFocusOnArrival(in: record, focusWasOnTheWait: true, opensAtALine: false) == nil)
    }
}
