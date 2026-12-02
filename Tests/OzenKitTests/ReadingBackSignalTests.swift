import Testing
@testable import OzenKit

@Suite("Telling that the reader scrolled up")
struct ReadingBackSignalTests {
    @Test("slow scrolling up in small steps still counts at each step")
    func slowScrollCounts() {
        #expect(CaptionLayout.movedUp(oldVisibleBottom: 500, newVisibleBottom: 499.75))
    }

    @Test("a view that has not moved is not a move")
    func stationary() {
        #expect(!CaptionLayout.movedUp(oldVisibleBottom: 500, newVisibleBottom: 500))
    }

    @Test("scrolling down is not a move up")
    func down() {
        #expect(!CaptionLayout.movedUp(oldVisibleBottom: 500, newVisibleBottom: 520))
    }

    @Test("a line is on the screen while any part of it is inside the view")
    func onScreen() {
        #expect(CaptionLayout.isOnScreen(top: 100, bottom: 160, viewportHeight: 600))
        #expect(CaptionLayout.isOnScreen(top: -40, bottom: 20, viewportHeight: 600))
        #expect(CaptionLayout.isOnScreen(top: 580, bottom: 640, viewportHeight: 600))
    }

    @Test("a line below or above the view is not on the screen")
    func offScreen() {
        #expect(!CaptionLayout.isOnScreen(top: 600, bottom: 660, viewportHeight: 600))
        #expect(!CaptionLayout.isOnScreen(top: -80, bottom: 0, viewportHeight: 600))
    }

    @Test("before the view is measured nothing counts as on the screen")
    func unmeasured() {
        #expect(!CaptionLayout.isOnScreen(top: 0, bottom: 50, viewportHeight: 0))
    }
}
