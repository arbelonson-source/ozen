import Foundation
import Testing
@testable import OzenKit

@Suite("History keeps the reader's place")
struct HistoryPlaceTests {
    private let first = UUID()
    private let second = UUID()
    private let third = UUID()

    @Test("at the very top, nothing is restored")
    func atTop() {
        let rows = [HistoryPlace(id: first, top: 0, height: 80), HistoryPlace(id: second, top: 80, height: 80)]
        #expect(HistoryPlace.keeping(rows: rows, firstID: first) == nil)
    }

    @Test("a reader inside a tall first line keeps their place")
    func insideTallFirstLine() {
        let rows = [HistoryPlace(id: first, top: -300, height: 900), HistoryPlace(id: second, top: 600, height: 80)]
        #expect(HistoryPlace.keeping(rows: rows, firstID: first)?.id == first)
        #expect(HistoryPlace.keeping(rows: rows, firstID: first)?.top == -300)
    }

    @Test("a first line a few points off the top counts as the top")
    func withinTolerance() {
        let rows = [HistoryPlace(id: first, top: -1.5, height: 80)]
        #expect(HistoryPlace.keeping(rows: rows, firstID: first) == nil)
        #expect(HistoryPlace.keeping(rows: [HistoryPlace(id: first, top: -10, height: 80)], firstID: first) != nil)
    }

    @Test("midway through a later tall line keeps that line and its offset")
    func laterTallLine() {
        let rows = [HistoryPlace(id: second, top: -120, height: 700), HistoryPlace(id: third, top: 580, height: 80)]
        let place = HistoryPlace.keeping(rows: rows, firstID: first)
        #expect(place == rows[0])
    }

    @Test("a line scrolled off the top is not the one being read")
    func skipsGoneLines() {
        let rows = [HistoryPlace(id: first, top: -200, height: 100), HistoryPlace(id: second, top: -100, height: 80), HistoryPlace(id: third, top: -20, height: 80)]
        #expect(HistoryPlace.keeping(rows: rows, firstID: first)?.id == third)
    }

    @Test("nothing on screen means nothing to keep")
    func empty() {
        #expect(HistoryPlace.keeping(rows: [], firstID: first) == nil)
    }

    @Test("the anchor puts a tall line's hidden part back")
    func anchor() {
        let place = HistoryPlace(id: first, top: -300, height: 900)
        let y = place.anchorY(viewportHeight: 600)
        #expect(abs(y - 1.0) < 0.0001)
        let half = HistoryPlace(id: first, top: -150, height: 900).anchorY(viewportHeight: 600)
        #expect(abs(half - 0.5) < 0.0001)
        #expect(HistoryPlace(id: first, top: 40, height: 80).anchorY(viewportHeight: 600) == 0.0 + 40.0 / 520.0)
        #expect(HistoryPlace(id: first, top: -20, height: 80).anchorY(viewportHeight: 600) == 0)
    }
}
