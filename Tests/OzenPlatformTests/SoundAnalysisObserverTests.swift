import Foundation
import Testing
import AVFoundation
import SoundAnalysis
import OzenKit
@testable import OzenPlatform

@Suite("Sound classifier results forwarded by the iPhone detector")
struct SoundAnalysisObserverTests {
    private func run(minimum: Double = 0.3, _ windows: [[(identifier: String, confidence: Double)]]) async -> [SoundObservation] {
        let (stream, continuation) = AsyncStream<[SoundObservation]>.makeStream()
        let observer = ClassificationObserver(continuation: continuation, minimumConfidence: minimum)
        for (index, window) in windows.enumerated() {
            observer.forward(window, timestamp: Double(index) * 1.5)
        }
        continuation.finish()
        var seen: [SoundObservation] = []
        for await reading in stream { seen += reading }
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
        let seen = await run([[("speech", 0.99), ("chatter", 0.98), ("singing", 0.9), ("not_a_label", 1.0)]])
        #expect(seen.isEmpty)
    }

    @Test("a tracked sound buried under speech and chatter is still forwarded, most important first")
    func buried() async {
        let seen = await run([[("speech", 0.95), ("chatter", 0.9), ("door_bell", 0.5), ("fire", 0.4), ("whispering", 0.8)]])
        #expect(seen.map(\.identifier) == ["fire", "door_bell"])
    }

    @Test("an entire reading reaches the alert policy together, still in score order")
    func competingLabels() async {
        let (stream, continuation) = AsyncStream<[SoundObservation]>.makeStream()
        let observer = ClassificationObserver(continuation: continuation, minimumConfidence: 0.3)
        observer.forward([("civil_defense_siren", 0.6), ("siren", 0.8), ("smoke_detector", 0.7)], timestamp: 10)
        continuation.finish()
        var readings: [[String]] = []
        for await reading in stream { readings.append(reading.map(\.identifier)) }
        #expect(readings == [["siren", "smoke_detector", "civil_defense_siren"]])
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
    func failure() {
        let (_, continuation) = AsyncStream<[SoundObservation]>.makeStream()
        let observer = ClassificationObserver(continuation: continuation, minimumConfidence: 0.3)
        #expect(!observer.hasFailed)
        observer.request(StandInRequest(), didFailWithError: NSError(domain: "test", code: 1))
        #expect(observer.hasFailed)
    }

    private func endOfAudio(failing: Bool) -> [Bool] {
        let (_, continuation) = AsyncStream<[SoundObservation]>.makeStream()
        let observer = ClassificationObserver(continuation: continuation, minimumConfidence: 0.3)
        if failing { observer.request(StandInRequest(), didFailWithError: NSError(domain: "test", code: 1)) }
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
        let session = SoundAnalysisDetector.Session(analyzer: SNAudioStreamAnalyzer(format: format), observer: observer)
        let reported = Reports()
        SoundAnalysisDetector.finish(session, availability: { reported.add($0) })
        return reported.values
    }

    @Test("a classifier that failed on the last chunk is reported as unavailable when the audio ends")
    func failureAtEndOfAudio() {
        #expect(endOfAudio(failing: true) == [false])
    }

    @Test("a classifier that kept working reports nothing when the audio ends")
    func quietEndOfAudio() {
        #expect(endOfAudio(failing: false).isEmpty)
    }

    @Test("ending the audio with no classifier at all reports nothing")
    func noClassifierAtEnd() {
        let reported = Reports()
        SoundAnalysisDetector.finish(nil, availability: { reported.add($0) })
        #expect(reported.values.isEmpty)
    }
}

private final class Reports: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [Bool] = []
    func add(_ value: Bool) { lock.withLock { seen.append(value) } }
    var values: [Bool] { lock.withLock { seen } }
}

private final class StandInRequest: NSObject, SNRequest {}
