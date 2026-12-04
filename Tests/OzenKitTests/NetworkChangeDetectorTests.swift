import Foundation
import Testing
@testable import OzenKit

@Suite("Network change detector")
struct NetworkChangeDetectorTests {
    private func reports(_ steps: [(NetworkConditions, String)]) -> [Bool] {
        var detector = NetworkChangeDetector()
        return steps.map { detector.observe($0.0, route: $0.1, isNewPath: false) }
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

    @Test("a new path with the same conditions and the same route is a change, a repeat of the same path is not")
    func newPathSameFingerprint() {
        var detector = NetworkChangeDetector()
        let r1 = detector.observe(.wifi, route: "en0|192.168.1.1|en0=192.168.1.20", isNewPath: true)
        #expect(r1)
        let r2 = detector.observe(.wifi, route: "en0|192.168.1.1|en0=192.168.1.20", isNewPath: true)
        #expect(r2)
        let r3 = detector.observe(.wifi, route: "en0|192.168.1.1|en0=192.168.1.20", isNewPath: false)
        #expect(!r3)
    }

    @Test("a gap with no connection between two identical Wi-Fi routes is a change")
    func gapBetweenIdenticalRoutes() {
        var detector = NetworkChangeDetector()
        let route = "en0|192.168.1.1|en0=192.168.1.20"
        let r4 = detector.observe(.wifi, route: route, isNewPath: true)
        #expect(r4)
        let r5 = detector.observe(.offline, route: "", isNewPath: true)
        #expect(r5)
        let r6 = detector.observe(.wifi, route: route, isNewPath: true)
        #expect(r6)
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

@Suite("Network route")
struct NetworkRouteTests {
    @Test("the same interface and gateway with another local address is another route")
    func otherAddress() {
        let first = NetworkRoute.describe(interfaces: ["en0"], gateways: ["192.168.1.1"], addresses: ["192.168.1.20"])
        let second = NetworkRoute.describe(interfaces: ["en0"], gateways: ["192.168.1.1"], addresses: ["192.168.1.77"])
        #expect(first != second)
    }

    @Test("the order the system lists things in does not matter")
    func order() {
        let first = NetworkRoute.describe(interfaces: ["en0", "pdp_ip0"], gateways: ["b", "a"], addresses: ["y", "x"])
        let second = NetworkRoute.describe(interfaces: ["pdp_ip0", "en0"], gateways: ["a", "b"], addresses: ["x", "y"])
        #expect(first == second)
    }
}
