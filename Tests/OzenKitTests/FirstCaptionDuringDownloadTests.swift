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

    @Test("stopping the captions during the covered download stops the download too", .timeLimit(.minutes(1)))
    func stopEndsTheCoveredDownload() async {
        let gate = PrepareGate()
        let model = downloadingModel(gate)
        let pipeline = makePipeline(model: model, builtIn: FakeEngine(kind: .appleSpeech))

        let started = Task { await pipeline.start(settings: chosen) }
        #expect(await eventually { pipeline.phase == .listening && model.heldPrepares == 1 })
        pipeline.stop()
        #expect(await eventually { model.downloadCancels == 1 }, "the model kept downloading after stop: \(model.downloadCancels) cancels")
        await gate.open()
        await started.value
    }

    @Test("cellular downloads turned off while the built-in recognition is being asked keep the download from starting", .timeLimit(.minutes(1)))
    func cellularTurnedOffDuringTheProbe() async {
        let gate = PrepareGate()
        let probeGate = PrepareGate()
        let model = downloadingModel(gate)
        let builtIn = FakeEngine(kind: .appleSpeech)
        builtIn.prepareGate = probeGate
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in settings.engine == .appleSpeech ? builtIn : model },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: FakeNetworkMonitor(.cellular)
        )
        pipeline.builtInCoversFirstDownload = true
        var settings = chosen
        settings.allowCellularModelDownload = true

        let started = Task { await pipeline.start(settings: settings) }
        #expect(await eventually { builtIn.heldPrepares == 1 }, "the built-in recognition was never asked")
        await pipeline.setAllowCellularModelDownload(false)
        await probeGate.open()
        #expect(await eventually { pipeline.phase == .listening }, "captions did not start: \(pipeline.phase)")
        try? await Task.sleep(for: .seconds(1))
        #expect(model.prepareCount == 0, "the model started downloading on cellular after it was turned off")
        await gate.open()
        await started.value
    }

    @Test("a built-in recognition held by an unanswered permission question doesn't hold the model's download", .timeLimit(.minutes(1)))
    func unansweredPermissionDoesNotHoldTheDownload() async {
        let gate = PrepareGate()
        let probeGate = PrepareGate()
        let model = downloadingModel(gate)
        let builtIn = FakeEngine(kind: .appleSpeech)
        builtIn.prepareGate = probeGate
        let pipeline = makePipeline(model: model, builtIn: builtIn)
        pipeline.builtInCoverProbeWaitSeconds = 0.2

        let started = Task { await pipeline.start(settings: chosen) }
        #expect(await eventually { model.heldPrepares == 1 }, "the model never started downloading: \(pipeline.phase)")
        #expect(!pipeline.isCoveringForCloud)
        await probeGate.open()
        await gate.open()
        await started.value
    }
}
