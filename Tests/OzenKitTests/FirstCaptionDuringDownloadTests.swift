import Foundation
import Testing
@testable import OzenKit

@MainActor
@Suite("The first captions on a fresh install come while the model downloads")
struct FirstCaptionDuringDownloadTests {
    private var chosen: AppSettings {
        var settings = AppSettings.default
        settings.engine = .whisperKit
        return settings
    }

    private func makePipeline(model: FakeEngine, builtIn: FakeEngine, covers: Bool = true) -> CaptionPipeline {
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in settings.engine == .appleSpeech ? builtIn : model },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: FakeNetworkMonitor(.wifi)
        )
        pipeline.networkFirstReportWaitSeconds = 0.3
        pipeline.handOverCheckSeconds = 0.02
        pipeline.switchBackBreathWaitSeconds = 0.3
        pipeline.builtInCoversFirstDownload = covers
        return pipeline
    }

    private func downloadingModel(_ gate: PrepareGate) -> FakeEngine {
        let model = FakeEngine(kind: .whisperKit)
        model.pendingDownload = 626
        model.duringPrepare = { model.pendingDownload = nil }
        model.prepareGate = gate
        return model
    }

    private func line(_ text: String) -> TranscriptToken {
        TranscriptToken(utteranceID: UUID(), text: text, isFinal: true, timestamp: Date().timeIntervalSince1970)
    }

    @Test("on Wi-Fi with no model yet, the first words come from the built-in recognition while the model downloads", .timeLimit(.minutes(1)))
    func firstWordsDuringTheDownload() async {
        let gate = PrepareGate()
        let model = downloadingModel(gate)
        let builtIn = FakeEngine(kind: .appleSpeech)
        let pipeline = makePipeline(model: model, builtIn: builtIn)

        let started = Task { await pipeline.start(settings: chosen) }
        let listening = await eventually { pipeline.phase == .listening }
        #expect(listening, "captions waited for the download: \(pipeline.phase)")
        #expect(pipeline.activeEngineKind == .appleSpeech)
        builtIn.emit(line("first words"))
        #expect(await eventually { pipeline.segments.count == 1 }, "no caption while the model downloads")
        #expect(await eventually { model.heldPrepares == 1 }, "the model was not downloading behind the captions")

        await gate.open()
        await started.value
        #expect(await eventually { pipeline.activeEngineKind == .whisperKit && pipeline.phase == .listening })
        #expect(pipeline.builtInHandOvers == 1)
        #expect(pipeline.segments.map(\.text) == ["first words"])
    }

    @Test("a phone whose built-in recognition lacks the language still downloads first, as before", .timeLimit(.minutes(1)))
    func lackingLanguageDownloadsFirst() async {
        let gate = PrepareGate()
        let builtIn = FakeEngine(kind: .appleSpeech, availability: .unavailable(.languageNotSupportedOnDevice, "no on-device Hebrew"))
        let pipeline = makePipeline(model: downloadingModel(gate), builtIn: builtIn)

        let started = Task { await pipeline.start(settings: chosen) }
        #expect(await eventually { if case .preparingEngine = pipeline.phase { true } else { false } })
        #expect(!pipeline.isCoveringForCloud)
        #expect(pipeline.activeEngineKind == .whisperKit)
        await gate.open()
        await started.value
    }

    @Test("a model already on the phone starts at once with no built-in recognition", .timeLimit(.minutes(1)))
    func readyModelStartsAtOnce() async {
        let pipeline = makePipeline(model: FakeEngine(kind: .whisperKit), builtIn: FakeEngine(kind: .appleSpeech))
        await pipeline.start(settings: chosen)
        #expect(pipeline.phase == .listening)
        #expect(pipeline.activeEngineKind == .whisperKit)
        #expect(!pipeline.isCoveringForCloud)
    }

    @Test("with the switch off the download comes first", .timeLimit(.minutes(1)))
    func switchOff() async {
        let gate = PrepareGate()
        let pipeline = makePipeline(model: downloadingModel(gate), builtIn: FakeEngine(kind: .appleSpeech), covers: false)
        let started = Task { await pipeline.start(settings: chosen) }
        #expect(await eventually { if case .preparingEngine = pipeline.phase { true } else { false } })
        #expect(pipeline.activeEngineKind == .whisperKit)
        await gate.open()
        await started.value
    }

    @Test("the cover never shows the captions as stopped on the way, so a long wait for the microphone still ends with captions are ready", .timeLimit(.minutes(1)))
    func coverShowsNoIdleOnTheWay() async {
        let gate = PrepareGate()
        let pipeline = makePipeline(model: downloadingModel(gate), builtIn: FakeEngine(kind: .appleSpeech))
        var shown: [PipelinePhase] = []
        pipeline.onPhaseChange = { shown.append($0) }

        let started = Task { await pipeline.start(settings: chosen) }
        #expect(await eventually { pipeline.phase == .listening }, "captions waited for the download: \(pipeline.phase)")
        #expect(!shown.contains(.idle), "the phases shown on the way: \(shown)")
        await gate.open()
        await started.value
    }
}
