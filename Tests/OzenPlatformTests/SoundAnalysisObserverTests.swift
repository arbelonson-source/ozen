import Foundation
import Testing
import SoundAnalysis
import OzenKit
@testable import OzenPlatform

@Suite("Sound classifier results forwarded by the iPhone detector")
struct SoundAnalysisObserverTests {
    private func run(minimum: Double = 0.3, _ windows: [[(identifier: String, confidence: Double)]]) async -> [SoundObservation] {
        let (stream, continuation) = AsyncStream<SoundObservation>.makeStream()
        let observer = ClassificationObserver(continuation: continuation, minimumConfidence: minimum)
        for (index, window) in windows.enumerated() {
            observer.forward(window, timestamp: Double(index) * 1.5)
        }
        continuation.finish()
        var seen: [SoundObservation] = []
        for await observation in stream { seen.append(observation) }
        return seen
    }

    @Test("each catalog sound is forwarded under its own identifier with its confidence and the window's time")
    func mappedSounds() async {
        for event in SoundEventCatalog.events {
            let seen = await run([[(event.identifier, 0.8)]])
            #expect(seen == [SoundObservation(identifier: event.identifier, confidence: 0.8, timestamp: 0)], Comment(rawValue: event.identifier))
        }
    }

    @Test("a reading below the forwarding floor gives nothing, and one exactly at it is kept")
    func floor() async {
        #expect(await run(minimum: 0.3, [[("door_bell", 0.29)]]).isEmpty)
        #expect(await run(minimum: 0.3, [[("door_bell", 0.3)]]).map(\.identifier) == ["door_bell"])
        #expect(await run(minimum: 0.7, [[("door_bell", 0.69)]]).isEmpty)
    }

    @Test("sounds the app does not track give nothing, however sure the classifier is")
    func unmapped() async {
        let seen = await run([[("speech", 0.99), ("music", 0.98), ("cat", 0.9), ("not_a_label", 1.0)]])
        #expect(seen.isEmpty)
    }

    @Test("a tracked sound buried under speech and chatter is still forwarded, most important first")
    func buried() async {
        let seen = await run([[("speech", 0.95), ("chatter", 0.9), ("door_bell", 0.5), ("fire", 0.4), ("cat", 0.8)]])
        #expect(seen.map(\.identifier) == ["fire", "door_bell"])
    }

    @Test("every window is forwarded on its own, in order")
    func windowsInOrder() async {
        let seen = await run([[("door_bell", 0.9)], [("speech", 0.9)], [("knock", 0.7)]])
        #expect(seen.map(\.identifier) == ["door_bell", "knock"])
        #expect(seen.map(\.timestamp) == [0, 3])
    }

    @Test("a repeated ring within the cooldown gives one alert once the readings go through the policy")
    func cooldown() async {
        let seen = await run([[("door_bell", 0.9)], [("door_bell", 0.9)], [("door_bell", 0.9)]])
        #expect(seen.count == 3)
        var policy = SoundEventPolicy()
        let alerts = seen.compactMap { policy.evaluate($0) }
        #expect(alerts.map(\.event.identifier) == ["door_bell"])
    }

    @Test("a failed request is noted and the stream carries on")
    func failure() throws {
        let (_, continuation) = AsyncStream<SoundObservation>.makeStream()
        let observer = ClassificationObserver(continuation: continuation, minimumConfidence: 0.3)
        #expect(!observer.hasFailed)
        let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
        observer.request(request, didFailWithError: NSError(domain: "test", code: 1))
        #expect(observer.hasFailed)
    }
}
