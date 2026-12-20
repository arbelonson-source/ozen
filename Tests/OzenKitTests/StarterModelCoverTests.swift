import Foundation
import Testing
@testable import OzenKit

@MainActor
@Suite("Where the built-in recognition can't caption, a small starter model does while the chosen one downloads")
struct StarterModelCoverTests {
    private func chosen(_ language: UILanguage = .english) -> AppSettings {
        var settings = AppSettings.default
        settings.engine = .whisperKit
        settings.spokenLanguage = language
        settings.whisperModelVariant = "large-v3-v20240930_626MB"
        return settings
    }

    private struct Rig {
        let pipeline: CaptionPipeline
        let model: FakeEngine
        let starter: FakeEngine
        let builtIn: FakeEngine
        let modelGate: PrepareGate
        let starterGate: PrepareGate
    }

    private func rig(
        network: NetworkConditions = .wifi,
        builtIn: FakeEngine = FakeEngine(kind: .appleSpeech, availability: .unavailable(.languageNotSupportedOnDevice, "no on-device language")),
        starterOn: Bool = true,
        holdStarter: Bool = false
    ) -> Rig {
        let modelGate = PrepareGate()
        let starterGate = PrepareGate()
        let model = FakeEngine(kind: .whisperKit)
        model.pendingDownload = 626
        model.duringPrepare = { model.pendingDownload = nil }
        model.prepareGate = modelGate
        let starter = FakeEngine(kind: .whisperKit)
        starter.pendingDownload = 146
        starter.duringPrepare = { starter.pendingDownload = nil }
        if holdStarter { starter.prepareGate = starterGate }
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                if settings.engine == .appleSpeech { return builtIn }
                return settings.whisperModelVariant == StarterModel.variant ? starter : model
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: FakeNetworkMonitor(network)
        )
        pipeline.networkFirstReportWaitSeconds = 0.3
        pipeline.handOverCheckSeconds = 0.02
        pipeline.switchBackBreathWaitSeconds = 0.3
        pipeline.builtInCoversFirstDownload = true
        pipeline.starterCoversFirstDownload = starterOn
        return Rig(pipeline: pipeline, model: model, starter: starter, builtIn: builtIn, modelGate: modelGate, starterGate: starterGate)
    }

    private func line(_ text: String) -> TranscriptToken {
        TranscriptToken(utteranceID: UUID(), text: text, isFinal: true, timestamp: Date().timeIntervalSince1970)
    }

    @Test("the starter writes the first captions and the chosen model downloads behind it, then takes over", .timeLimit(.minutes(1)))
    func starterFirstThenHandOver() async {
        let r = rig()
        let started = Task { await r.pipeline.start(settings: chosen()) }
        #expect(await eventually { r.pipeline.phase == .listening }, "no captions while the model downloads: \(r.pipeline.phase)")
        #expect(r.pipeline.coversWithStarter)
        #expect(r.pipeline.activeSettings?.whisperModelVariant == "base")
        #expect(await eventually { r.model.heldPrepares == 1 }, "the chosen model was not downloading behind the starter")
        r.starter.emit(line("first words"))
        #expect(await eventually { r.pipeline.segments.count == 1 })

        await r.modelGate.open()
        await started.value
        #expect(await eventually { r.pipeline.activeSettings?.whisperModelVariant == chosen().whisperModelVariant && r.pipeline.phase == .listening })
        #expect(!r.pipeline.coversWithStarter)
        #expect(r.pipeline.builtInHandOvers == 1)
        #expect(r.pipeline.segments.map(\.text) == ["first words"])
        #expect(r.starter.downloadCancels == 0)
    }

    @Test("the built-in recognition still goes first where it works, and no starter downloads", .timeLimit(.minutes(1)))
    func builtInStillFirst() async {
        let r = rig(builtIn: FakeEngine(kind: .appleSpeech))
        let started = Task { await r.pipeline.start(settings: chosen()) }
        #expect(await eventually { r.pipeline.phase == .listening && r.pipeline.activeEngineKind == .appleSpeech })
        #expect(!r.pipeline.coversWithStarter)
        #expect(r.starter.prepareCount == 0)
        await r.modelGate.open()
        await started.value
    }

    @Test("Hebrew gets no starter: the download screen comes first, as before", .timeLimit(.minutes(1)))
    func hebrewUnchanged() async {
        let r = rig()
        let started = Task { await r.pipeline.start(settings: chosen(.hebrew)) }
        #expect(await eventually { if case .preparingEngine = r.pipeline.phase { true } else { false } })
        #expect(await eventually { r.model.heldPrepares == 1 })
        #expect(!r.pipeline.isCoveringForCloud && r.starter.prepareCount == 0)
        await r.modelGate.open()
        await started.value
    }

    @Test("with the starter switched off the download comes first", .timeLimit(.minutes(1)))
    func switchedOff() async {
        let r = rig(starterOn: false)
        let started = Task { await r.pipeline.start(settings: chosen()) }
        #expect(await eventually { r.model.heldPrepares == 1 })
        #expect(!r.pipeline.isCoveringForCloud && r.starter.prepareCount == 0)
        await r.modelGate.open()
        await started.value
    }

    @Test("a starter that can't get ready leaves the chosen model's own download first", .timeLimit(.minutes(1)))
    func starterFails() async {
        let r = rig()
        r.starter.duringPrepare = nil
        r.starter.availability = .unavailable(.modelDownloadFailed, "no connection to the model host")
        let started = Task { await r.pipeline.start(settings: chosen()) }
        #expect(await eventually { r.model.heldPrepares == 1 }, "the chosen model never started downloading: \(r.pipeline.phase)")
        #expect(!r.pipeline.coversWithStarter)
        if case .preparingEngine = r.pipeline.phase {} else { Issue.record("not on the download screen: \(r.pipeline.phase)") }
        await r.modelGate.open()
        await started.value
        #expect(await eventually { r.pipeline.phase == .listening && r.pipeline.activeSettings?.whisperModelVariant == chosen().whisperModelVariant })
    }

    @Test("on cellular data with the setting off nothing downloads, starter or model", .timeLimit(.minutes(1)))
    func noMobileData() async {
        let r = rig(network: .cellular)
        await r.pipeline.start(settings: chosen())
        #expect(r.pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)
        #expect(r.starter.prepareCount == 0 && r.model.prepareCount == 0)
    }

    @Test("Stop while the starter downloads ends that download", .timeLimit(.minutes(1)))
    func stopEndsStarterDownload() async {
        let r = rig(holdStarter: true)
        let started = Task { await r.pipeline.start(settings: chosen()) }
        #expect(await eventually { r.starter.heldPrepares == 1 })
        r.pipeline.stop()
        #expect(await eventually { r.starter.downloadCancels == 1 }, "the starter kept downloading after Stop")
        #expect(r.model.prepareCount == 0)
        await r.starterGate.open()
        await started.value
        #expect(r.pipeline.phase == .idle)
        #expect(r.model.prepareCount == 0)
    }

    @Test("Stop while the chosen model downloads behind the starter ends that download too", .timeLimit(.minutes(1)))
    func stopEndsModelDownload() async {
        let r = rig()
        let started = Task { await r.pipeline.start(settings: chosen()) }
        #expect(await eventually { r.pipeline.phase == .listening && r.model.heldPrepares == 1 })
        r.pipeline.stop()
        #expect(await eventually { r.model.downloadCancels == 1 })
        await r.modelGate.open()
        await started.value
        #expect(r.pipeline.phase == .idle)
    }

    @Test("a pause and a resume while the model downloads go on with the starter", .timeLimit(.minutes(1)))
    func pauseAndResume() async {
        let r = rig()
        let started = Task { await r.pipeline.start(settings: chosen()) }
        #expect(await eventually { r.pipeline.phase == .listening && r.model.heldPrepares == 1 })
        r.pipeline.pause()
        await r.pipeline.resume()
        #expect(await eventually { r.pipeline.phase == .listening })
        #expect(r.pipeline.coversWithStarter)
        #expect(r.pipeline.activeSettings?.whisperModelVariant == "base")
        #expect(r.model.prepareCount == 1)
        await r.modelGate.open()
        await started.value
    }
}
