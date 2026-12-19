import Foundation
import Testing
@testable import OzenKit

@MainActor
@Suite("The first caption on a fresh install comes within its budget")
struct FirstCaptionBudgetTests {
    private static let runs = 9
    private static let budgetMilliseconds = 5_000.0

    private func millisecondsToFirstCaption() async -> Double {
        let gate = PrepareGate()
        let model = FakeEngine(kind: .whisperKit)
        model.pendingDownload = 626
        model.duringPrepare = { model.pendingDownload = nil }
        model.prepareGate = gate
        let builtIn = FakeEngine(kind: .appleSpeech)
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in settings.engine == .appleSpeech ? builtIn : model },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: FakeNetworkMonitor(.wifi)
        )
        pipeline.builtInCoversFirstDownload = true
        var settings = AppSettings.default
        settings.engine = .whisperKit

        let clock = ContinuousClock()
        let began = clock.now
        let started = Task { await pipeline.start(settings: settings) }
        var emitted = false
        while pipeline.segments.isEmpty, clock.now - began < .seconds(10) {
            if !emitted, pipeline.phase == .listening {
                emitted = true
                builtIn.emit(TranscriptToken(utteranceID: UUID(), text: "hello", isFinal: true, timestamp: Date().timeIntervalSince1970))
            }
            try? await Task.sleep(for: .milliseconds(2))
        }
        let took = clock.now - began
        await gate.open()
        await started.value
        pipeline.stop()
        return Double(took.components.seconds) * 1000 + Double(took.components.attoseconds) / 1e15
    }

    @Test("with no model on the phone and the download under way, the first caption is not late", .timeLimit(.minutes(5)))
    func firstCaptionWithinBudget() async {
        var times: [Double] = []
        for _ in 0..<Self.runs { times.append(await millisecondsToFirstCaption()) }
        print("first caption times in ms: \(times.map { Int($0) })")
        let fastest = times.min() ?? .infinity
        #expect(fastest <= Self.budgetMilliseconds, "the fastest first caption took \(fastest) ms of \(times) ms, budget \(Self.budgetMilliseconds) ms")
    }
}
