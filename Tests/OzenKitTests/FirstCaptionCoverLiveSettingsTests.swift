import Foundation
import Testing
@testable import OzenKit

@MainActor
@Suite("The cover during a first download follows what the person changes meanwhile")
struct FirstCaptionCoverLiveSettingsTests {
    private var chosen: AppSettings {
        var settings = AppSettings.default
        settings.engine = .whisperKit
        settings.allowCellularModelDownload = true
        settings.soundAlerts = SoundAlertPreferences(isEnabled: false)
        return settings
    }

    private func makePipeline(model: FakeEngine, builtIn: FakeEngine) -> CaptionPipeline {
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in settings.engine == .appleSpeech ? builtIn : model },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: FakeNetworkMonitor(.cellular)
        )
        pipeline.networkFirstReportWaitSeconds = 0.3
        pipeline.handOverCheckSeconds = 0.02
        pipeline.switchBackBreathWaitSeconds = 0.3
        pipeline.builtInCoversFirstDownload = true
        return pipeline
    }

    private func downloadingModel(_ gate: PrepareGate) -> FakeEngine {
        let model = FakeEngine(kind: .whisperKit)
        model.pendingDownload = 626
        model.duringPrepare = { model.pendingDownload = nil }
        model.prepareGate = gate
        return model
    }

    @Test("cellular downloads turned off while an unavailable built-in recognition is asked keep the download from starting", .timeLimit(.minutes(1)))
    func revokedDuringAnUnavailableProbe() async {
        let probeGate = PrepareGate()
        let model = downloadingModel(PrepareGate())
        let builtIn = FakeEngine(kind: .appleSpeech, availability: .unavailable(.languageNotSupportedOnDevice, "no on-device Hebrew"))
        builtIn.prepareGate = probeGate
        let pipeline = makePipeline(model: model, builtIn: builtIn)

        let started = Task { await pipeline.start(settings: chosen) }
        #expect(await eventually { builtIn.heldPrepares == 1 }, "the built-in recognition was never asked")
        await pipeline.setAllowCellularModelDownload(false)
        await probeGate.open()
        await started.value
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi, "captions did not wait for Wi-Fi: \(pipeline.phase)")
        #expect(model.prepareCount == 0, "the model started downloading on cellular after it was turned off")
    }

    @Test("cellular downloads turned off while the built-in recognition's answer is awaited keep the download from starting after a timeout", .timeLimit(.minutes(1)))
    func revokedDuringATimedOutProbe() async {
        let model = downloadingModel(PrepareGate())
        let builtIn = FakeEngine(kind: .appleSpeech)
        builtIn.prepareGate = PrepareGate()
        let pipeline = makePipeline(model: model, builtIn: builtIn)
        pipeline.builtInCoverProbeWaitSeconds = 0.3

        let started = Task { await pipeline.start(settings: chosen) }
        #expect(await eventually { builtIn.heldPrepares == 1 }, "the built-in recognition was never asked")
        await pipeline.setAllowCellularModelDownload(false)
        await started.value
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi, "captions did not wait for Wi-Fi: \(pipeline.phase)")
        #expect(model.prepareCount == 0, "the model started downloading on cellular after it was turned off")
    }

    @Test("sound alerts turned on while the built-in recognition is asked are on when the cover starts", .timeLimit(.minutes(1)))
    func soundAlertsEnabledDuringTheProbe() async {
        let probeGate = PrepareGate()
        let gate = PrepareGate()
        let builtIn = FakeEngine(kind: .appleSpeech)
        builtIn.prepareGate = probeGate
        let pipeline = makePipeline(model: downloadingModel(gate), builtIn: builtIn)

        let started = Task { await pipeline.start(settings: chosen) }
        #expect(await eventually { builtIn.heldPrepares == 1 }, "the built-in recognition was never asked")
        let alerts = SoundAlertPreferences(isEnabled: true, minimumImportance: .high)
        pipeline.setSoundAlertPreferences(alerts)
        await probeGate.open()
        #expect(await eventually { pipeline.isCoveringForCloud && pipeline.phase == .listening }, "no cover: \(pipeline.phase)")
        #expect(pipeline.activeSettings?.soundAlerts == alerts, "the cover started with the sound alerts as they were")
        #expect(pipeline.activeSettings?.engine == .appleSpeech)
        #expect(pipeline.activeSettings?.allowServerFallbackForAppleSpeech == false)
        await gate.open()
        await started.value
    }

    @Test("stopping while the covered model's room is checked keeps its download from starting", .timeLimit(.minutes(1)))
    func stopBeforeTheDownloadRegisters() async {
        let model = downloadingModel(PrepareGate())
        model.checksBeforePendingGate = 1
        let checkGate = PrepareGate()
        model.pendingCheckGate = checkGate
        let pipeline = makePipeline(model: model, builtIn: FakeEngine(kind: .appleSpeech))

        let started = Task { await pipeline.start(settings: chosen) }
        #expect(await eventually { model.heldChecks == 1 }, "the covered model never reached its room check")
        pipeline.stop()
        await checkGate.open()
        await started.value
        try? await Task.sleep(for: .milliseconds(500))
        #expect(model.prepareCount == 0, "the model's download started after Stop")
    }

    @Test("cellular downloads turned off while the covered model's room is checked are not written back", .timeLimit(.minutes(1)))
    func revokedDuringTheRoomCheck() async {
        let model = downloadingModel(PrepareGate())
        model.checksBeforePendingGate = 1
        let checkGate = PrepareGate()
        model.pendingCheckGate = checkGate
        let pipeline = makePipeline(model: model, builtIn: FakeEngine(kind: .appleSpeech))

        let started = Task { await pipeline.start(settings: chosen) }
        #expect(await eventually { model.heldChecks == 1 }, "the covered model never reached its room check")
        await pipeline.setAllowCellularModelDownload(false)
        await checkGate.open()
        await started.value
        try? await Task.sleep(for: .milliseconds(500))
        #expect(model.prepareCount == 0 || model.cellularAllowedSeen.last == false, "the model went on with cellular allowed: \(model.cellularAllowedSeen)")
        #expect(model.prepareCount == 0, "the model started downloading on cellular after it was turned off")
        pipeline.stop()
    }
}
