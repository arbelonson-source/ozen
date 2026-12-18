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

    @Test("a search that finds nothing opens at the first line, so focus on the wait still lands somewhere")
    func searchWithNoMatchFallsBackToTheFirstLine() {
        let record = HistoryOpeningTests.conversation(lines: 120)
        let query = "qqqzzz"
        let screen = HistoryOpening.firstScreen(of: record, query: query)
        #expect(screen.firstMatch == nil)
        let opens = HistoryOpening.opensAtALine(query: query, firstMatch: screen.firstMatch, initialLineID: nil)
        #expect(!opens)
        #expect(HistoryOpening.lineToFocusOnArrival(in: record, focusWasOnTheWait: true, opensAtALine: opens) == record.segments[0].id)
        let starredLine = record.segments[5].id
        #expect(!HistoryOpening.opensAtALine(query: query, firstMatch: nil, initialLineID: starredLine))
    }

    @Test("a search with a match, or a starred line, still opens at that line")
    func opensAtTheTargetLine() {
        let record = HistoryOpeningTests.conversation(lines: 120)
        let screen = HistoryOpening.firstScreen(of: record, query: "Sara")
        #expect(screen.firstMatch != nil)
        #expect(HistoryOpening.opensAtALine(query: "Sara", firstMatch: screen.firstMatch, initialLineID: nil))
        #expect(HistoryOpening.opensAtALine(query: "", firstMatch: nil, initialLineID: record.segments[5].id))
        #expect(!HistoryOpening.opensAtALine(query: "  ", firstMatch: nil, initialLineID: nil))
    }

    @Test("focus that moved to another line during the delay is not pulled back")
    func movedFocusIsKept() {
        let record = HistoryOpeningTests.conversation(lines: 120)
        let other = record.segments[7].id
        #expect(!HistoryOpening.arrivalFocusStillApplies(focusWhenScheduled: nil, focusNow: other))
        #expect(!HistoryOpening.arrivalFocusStillApplies(focusWhenScheduled: other, focusNow: nil))
    }

    @Test("focus that has not moved during the delay still lands on the first line")
    func unmovedFocusIsApplied() {
        let record = HistoryOpeningTests.conversation(lines: 120)
        #expect(HistoryOpening.arrivalFocusStillApplies(focusWhenScheduled: nil, focusNow: nil))
        #expect(HistoryOpening.arrivalFocusStillApplies(focusWhenScheduled: record.segments[0].id, focusNow: record.segments[0].id))
    }

    @Test("focus that moved to the search field or a toolbar button during the delay is not pulled back")
    func focusOnAControlIsKept() {
        #expect(!HistoryOpening.arrivalFocusStillApplies(focusWhenScheduled: nil, focusNow: nil, focusMovesSinceScheduled: 1))
        #expect(!HistoryOpening.arrivalFocusStillApplies(focusWhenScheduled: nil, focusNow: nil, focusMovesSinceScheduled: 3))
    }

    @Test("no focus movement during the delay still lets the arrival focus land")
    func noMovementIsApplied() {
        #expect(HistoryOpening.arrivalFocusStillApplies(focusWhenScheduled: nil, focusNow: nil, focusMovesSinceScheduled: 0))
    }
}
