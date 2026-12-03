import Foundation
import Testing
@testable import OzenKit

@Suite("Network change detector")
struct NetworkChangeDetectorTests {
    private func reports(_ steps: [(NetworkConditions, String)]) -> [Bool] {
        var detector = NetworkChangeDetector()
        return steps.map { detector.observe($0.0, route: $0.1) }
    }

    @Test("the first report is a change")
    func first() {
        #expect(reports([(.wifi, "en0|10.0.0.1")]) == [true])
    }

    @Test("the same route with the same conditions again is not a change")
    func repeated() {
        #expect(reports([(.wifi, "en0|10.0.0.1"), (.wifi, "en0|10.0.0.1")]) == [true, false])
    }

    @Test("a different Wi-Fi route with the same conditions is a change")
    func otherWifi() {
        #expect(reports([(.wifi, "en0|10.0.0.1"), (.wifi, "en0|192.168.1.1"), (.wifi, "en0|192.168.1.1")]) == [true, true, false])
    }

    @Test("new conditions on the same route are a change")
    func conditionsMove() {
        #expect(reports([(.wifi, "en0|10.0.0.1"), (.offline, "en0|10.0.0.1")]) == [true, true])
    }

    @Test("coming back on the same route after being offline is a change")
    func backAgain() {
        #expect(reports([(.wifi, "en0|10.0.0.1"), (.offline, ""), (.wifi, "en0|10.0.0.1")]) == [true, true, true])
    }
}
