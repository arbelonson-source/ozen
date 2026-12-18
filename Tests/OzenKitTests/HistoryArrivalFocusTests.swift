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

    @Test("the wait being replaced by the lines, with VoiceOver moving focus by itself, is not the person moving it")
    func systemMoveInTheDelayIsNotCounted() {
        let counted = HistoryOpening.focusLeftTheWaitByThePerson(stillLoading: false, wasOnTheWait: true, isOnTheWait: false)
        #expect(!counted)
        #expect(HistoryOpening.arrivalFocusStillApplies(focusWhenScheduled: nil, focusNow: nil, personMovesWhileLoading: counted ? 1 : 0))
    }

    @Test("focus that moved from the wait to the search field or a toolbar button while loading is not pulled back")
    func focusOnAControlIsKept() {
        let counted = HistoryOpening.focusLeftTheWaitByThePerson(stillLoading: true, wasOnTheWait: true, isOnTheWait: false)
        #expect(counted)
        #expect(!HistoryOpening.arrivalFocusStillApplies(focusWhenScheduled: nil, focusNow: nil, personMovesWhileLoading: counted ? 1 : 0))
        #expect(!HistoryOpening.arrivalFocusStillApplies(focusWhenScheduled: nil, focusNow: nil, personMovesWhileLoading: 3))
    }

    @Test("focus arriving on the wait while loading is not a move away")
    func focusArrivingOnTheWaitIsNotCounted() {
        #expect(!HistoryOpening.focusLeftTheWaitByThePerson(stillLoading: true, wasOnTheWait: false, isOnTheWait: true))
        #expect(!HistoryOpening.focusLeftTheWaitByThePerson(stillLoading: true, wasOnTheWait: false, isOnTheWait: false))
    }

    @Test("no counted movement still lets the arrival focus land")
    func noMovementIsApplied() {
        #expect(HistoryOpening.arrivalFocusStillApplies(focusWhenScheduled: nil, focusNow: nil, personMovesWhileLoading: 0))
    }
    private static func moves(_ steps: [(was: Bool, now: Bool)], stillLoading: Bool = true) -> Int {
        steps.reduce(0) { count, step in
            HistoryOpening.personMovesWhileLoading(after: count, stillLoading: stillLoading, wasOnTheWait: step.was, isOnTheWait: step.now)
        }
    }

    @Test("focus moved away during loading and back onto the wait before the swap lets the arrival focus land")
    func movedAwayAndBackIsApplied() {
        let count = Self.moves([(true, false), (false, true)])
        #expect(count == 0)
        #expect(HistoryOpening.arrivalFocusStillApplies(focusWhenScheduled: nil, focusNow: nil, personMovesWhileLoading: count))
    }

    @Test("focus moved away during loading and left there is kept")
    func movedAwayAndStayedIsKept() {
        let count = Self.moves([(true, false)])
        #expect(count == 1)
        #expect(!HistoryOpening.arrivalFocusStillApplies(focusWhenScheduled: nil, focusNow: nil, personMovesWhileLoading: count))
    }

    @Test("focus moved away, back, and away again is kept")
    func movedAwayBackAndAwayIsKept() {
        let count = Self.moves([(true, false), (false, true), (true, false)])
        #expect(count == 1)
        #expect(!HistoryOpening.arrivalFocusStillApplies(focusWhenScheduled: nil, focusNow: nil, personMovesWhileLoading: count))
    }

    @Test("the wait being replaced after loading does not change the count")
    func changesAfterLoadingAreIgnored() {
        #expect(Self.moves([(true, false), (false, true)], stillLoading: false) == 0)
        #expect(HistoryOpening.personMovesWhileLoading(after: 1, stillLoading: false, wasOnTheWait: false, isOnTheWait: true) == 1)
    }
}
