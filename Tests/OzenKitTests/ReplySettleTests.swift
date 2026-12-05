import Testing
@testable import OzenKit

@Suite("ReplySettle")
struct ReplySettleTests {
    @Test("a Bluetooth route waits longer than the phone speaker or a wire")
    func bluetoothWaitsLonger() {
        let speaker = ReplySettle.seconds(spoken: true, kind: .phoneSpeaker)
        let wired = ReplySettle.seconds(spoken: true, kind: .wired)
        let bluetooth = ReplySettle.seconds(spoken: true, kind: .bluetooth)
        #expect(bluetooth > speaker)
        #expect(bluetooth > wired)
        #expect(speaker == SpeechPauseCoordinator.settleSeconds)
    }

    @Test("hearing aids and car outputs wait as long as Bluetooth")
    func otherSlowRoutes() {
        let bluetooth = ReplySettle.seconds(spoken: true, kind: .bluetooth)
        #expect(ReplySettle.seconds(spoken: true, kind: .hearingAid) == bluetooth)
        #expect(ReplySettle.seconds(spoken: true, kind: .car) == bluetooth)
    }

    @Test("a reported route latency is added on top of the base settle")
    func latencyAdds() {
        let base = ReplySettle.seconds(spoken: true, kind: .bluetooth, latencyMillis: 0)
        let laggy = ReplySettle.seconds(spoken: true, kind: .bluetooth, latencyMillis: 400)
        #expect(abs((laggy - base) - 0.4) < 1e-9)
    }

    @Test("the wait is capped so captions never stay muted long")
    func capped() {
        for kind in SpeakingOutput.Kind.allCases {
            #expect(ReplySettle.seconds(spoken: true, kind: kind, latencyMillis: 60_000) <= ReplySettle.maxSeconds)
        }
        #expect(ReplySettle.seconds(spoken: true, kind: .bluetooth, latencyMillis: 60_000) == ReplySettle.maxSeconds)
    }

    @Test("nothing is waited for when no reply was spoken")
    func nothingSpoken() {
        for kind in SpeakingOutput.Kind.allCases {
            #expect(ReplySettle.seconds(spoken: false, kind: kind, latencyMillis: 500) == 0)
        }
    }

    @Test("a negative latency never shortens the settle")
    func negativeLatency() {
        #expect(
            ReplySettle.seconds(spoken: true, kind: .wired, latencyMillis: -300)
                == ReplySettle.seconds(spoken: true, kind: .wired, latencyMillis: 0)
        )
    }

    @Test("the phone speaker keeps today's settle even when the system reports a small latency")
    func speakerKeepsToday() {
        #expect(ReplySettle.seconds(spoken: true, kind: .phoneSpeaker, latencyMillis: nil) == 0.35)
    }

    @Test("the device the reply plays on decides the route")
    func playingDecides() {
        #expect(ReplySettle.routeKind(of: [.bluetooth, .wired]) == .bluetooth)
        #expect(ReplySettle.routeKind(of: [.wired, .hearingAid]) == .hearingAid)
        #expect(ReplySettle.routeKind(of: [.phoneSpeaker]) == .phoneSpeaker)
        #expect(ReplySettle.routeKind(of: []) == .phoneSpeaker)
    }
}
