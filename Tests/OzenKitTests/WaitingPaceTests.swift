import Testing
@testable import OzenKit

@Suite("How often a waiting phone asks again")
struct WaitingPaceTests {
    private func take(_ count: Int, from pace: inout WaitingPace, watched: Bool = false) -> [Double] {
        (0..<count).map { _ in pace.next(watched: watched) }
    }

    @Test("the home computer is asked every 15 s for two minutes, then less and less often, and at least every five minutes")
    func homeComputer() {
        var pace = WaitingPace(firstSeconds: 15)
        #expect(take(16, from: &pace) == Array(repeating: 15.0, count: 8) + [30, 60, 120, 240] + Array(repeating: 300.0, count: 4))
    }

    @Test("the cloud is asked every 30 s for two minutes, then less and less often, and at least every five minutes")
    func cloud() {
        var pace = WaitingPace(firstSeconds: 30)
        #expect(take(10, from: &pace) == Array(repeating: 30.0, count: 4) + [60, 120, 240] + Array(repeating: 300.0, count: 3))
    }

    @Test("starting over goes back to the first, quick pace for two minutes")
    func startsOver() {
        var pace = WaitingPace(firstSeconds: 15)
        #expect(take(14, from: &pace).last == 300)
        pace.startOver()
        #expect(take(9, from: &pace) == Array(repeating: 15.0, count: 8) + [30])
    }

    @Test("a first wait of ten minutes is not cut down")
    func longFirstWait() {
        var pace = WaitingPace(firstSeconds: 600)
        #expect(take(5, from: &pace) == Array(repeating: 600.0, count: 5))
    }

    @Test("watched, the pace stays at the first and uses up nothing, and out of sight it goes on from where it was")
    func watched() {
        var pace = WaitingPace(firstSeconds: 15)
        #expect(take(300, from: &pace, watched: true) == Array(repeating: 15.0, count: 300))
        #expect(take(13, from: &pace) == Array(repeating: 15.0, count: 8) + [30, 60, 120, 240, 300])
    }
}
