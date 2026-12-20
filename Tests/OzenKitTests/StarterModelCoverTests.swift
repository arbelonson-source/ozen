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
        let starterCheckGate: PrepareGate
        let audio: FakeAudioCapturer
        let monitor: FakeNetworkMonitor
    }

    private func rig(
        network: NetworkConditions = .wifi,
        builtIn: FakeEngine = FakeEngine(kind: .appleSpeech, availability: .unavailable(.languageNotSupportedOnDevice, "no on-device language")),
        starterOn: Bool = true,
        holdStarter: Bool = false,
        holdStarterCheck: Bool = false,
        freeMegabytes: Int64? = nil
    ) -> Rig {
        let modelGate = PrepareGate()
        let starterGate = PrepareGate()
        let starterCheckGate = PrepareGate()
        let audio = FakeAudioCapturer()
        let monitor = FakeNetworkMonitor(network)
        let storage = FakeStorage(megabytes: freeMegabytes)
        let model = FakeEngine(kind: .whisperKit)
        model.pendingDownload = 626
        model.duringPrepare = { model.pendingDownload = nil }
        model.prepareGate = modelGate
        let starter = FakeEngine(kind: .whisperKit)
        starter.pendingDownload = 146
        starter.duringPrepare = { starter.pendingDownload = nil }
        if holdStarter { starter.prepareGate = starterGate }
        if holdStarterCheck { starter.pendingCheckGate = starterCheckGate }
        let pipeline = CaptionPipeline(
            audio: audio,
            engineFactory: { settings in
                if settings.engine == .appleSpeech { return builtIn }
                return settings.whisperModelVariant == StarterModel.variant ? starter : model
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: monitor,
            availableStorageBytes: { storage.available() }
        )
        pipeline.networkFirstReportWaitSeconds = 0.3
        pipeline.handOverCheckSeconds = 0.02
        pipeline.switchBackBreathWaitSeconds = 0.3
        pipeline.builtInCoversFirstDownload = true
        pipeline.starterCoversFirstDownload = starterOn
        return Rig(pipeline: pipeline, model: model, starter: starter, builtIn: builtIn, modelGate: modelGate, starterGate: starterGate, starterCheckGate: starterCheckGate, audio: audio, monitor: monitor)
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

    @Test("a connection report while the starter starts doesn't begin the chosen download beside it, and Stop ends the chosen download", .timeLimit(.minutes(1)))
    func networkReportDuringStarterStartup() async {
        let r = rig(holdStarterCheck: true)
        let started = Task { await r.pipeline.start(settings: chosen()) }
        #expect(await eventually { r.starter.heldChecks == 1 })
        r.monitor.change(to: .wifi)
        try? await Task.sleep(for: .milliseconds(150))
        #expect(r.model.prepareCount == 0, "the chosen download began while the starter was still starting")
        await r.starterCheckGate.open()
        #expect(await eventually { r.pipeline.phase == .listening && r.model.heldPrepares == 1 })
        r.pipeline.stop()
        #expect(await eventually { r.model.downloadCancels == 1 }, "Stop left the chosen download running")
        await r.modelGate.open()
        await started.value
    }

    @Test("a setting changed while the starter downloads is kept when the starter fails and the chosen model downloads first", .timeLimit(.minutes(1)))
    func fallbackKeepsLiveSettings() async {
        let r = rig(holdStarter: true)
        r.starter.duringPrepare = nil
        r.starter.availability = .unavailable(.modelDownloadFailed, "no connection to the model host")
        var settings = chosen()
        settings.soundAlerts = SoundAlertPreferences(isEnabled: false)
        let started = Task { await r.pipeline.start(settings: settings) }
        #expect(await eventually { r.starter.heldPrepares == 1 })
        r.pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        await r.starterGate.open()
        #expect(await eventually { r.model.heldPrepares == 1 }, "the chosen model never started downloading: \(r.pipeline.phase)")
        #expect(r.pipeline.activeSettings?.soundAlerts.isEnabled == true, "the fallback went back to the settings from before the change")
        await r.modelGate.open()
        await started.value
    }

    @Test("a phone too full for both downloads leaves the chosen model's own download first, not a silent stall", .timeLimit(.minutes(1)))
    func roomForBothOrNoStarter() async {
        let r = rig(freeMegabytes: 950)
        let started = Task { await r.pipeline.start(settings: chosen()) }
        #expect(await eventually { r.model.heldPrepares == 1 }, "the chosen model never started downloading: \(r.pipeline.phase)")
        #expect(r.starter.prepareCount == 0, "the starter downloaded and left no room for the chosen model")
        #expect(!r.pipeline.coversWithStarter)
        await r.modelGate.open()
        await started.value
    }

    @Test("room for both downloads still gets the starter", .timeLimit(.minutes(1)))
    func roomForBoth() async {
        let r = rig(freeMegabytes: 4_000)
        let started = Task { await r.pipeline.start(settings: chosen()) }
        #expect(await eventually { r.pipeline.phase == .listening && r.pipeline.coversWithStarter })
        await r.modelGate.open()
        await started.value
    }

    private func onCellular(_ allowed: Bool = true) -> AppSettings {
        var settings = chosen()
        settings.allowCellularModelDownload = allowed
        return settings
    }

    @Test("turning mobile data off stops the starter's download on mobile data", .timeLimit(.minutes(1)))
    func mobileDataOffStopsStarter() async {
        let r = rig(network: .cellular, holdStarter: true)
        let started = Task { await r.pipeline.start(settings: onCellular()) }
        #expect(await eventually { r.starter.heldPrepares == 1 })
        await r.pipeline.setAllowCellularModelDownload(false)
        #expect(await eventually { r.starter.downloadCancels == 1 }, "the starter kept downloading over mobile data")
        await r.starterGate.open()
        await r.modelGate.open()
        await started.value
    }

    @Test("turning mobile data off stops the chosen download behind the starter on mobile data", .timeLimit(.minutes(1)))
    func mobileDataOffStopsChosen() async {
        let r = rig(network: .cellular)
        let started = Task { await r.pipeline.start(settings: onCellular()) }
        #expect(await eventually { r.pipeline.phase == .listening && r.model.heldPrepares == 1 })
        await r.pipeline.setAllowCellularModelDownload(false)
        #expect(await eventually { r.model.downloadCancels == 1 }, "the chosen model kept downloading over mobile data")
        #expect(r.starter.downloadCancels == 0)
        await r.modelGate.open()
        await started.value
    }

    @Test("turning mobile data off leaves a Wi-Fi download alone", .timeLimit(.minutes(1)))
    func mobileDataOffOnWiFi() async {
        let r = rig(network: .wifi, holdStarter: true)
        let started = Task { await r.pipeline.start(settings: onCellular()) }
        #expect(await eventually { r.starter.heldPrepares == 1 })
        await r.pipeline.setAllowCellularModelDownload(false)
        try? await Task.sleep(for: .milliseconds(150))
        #expect(r.starter.downloadCancels == 0)
        await r.starterGate.open()
        await r.modelGate.open()
        await started.value
    }

    @Test("turning mobile data off leaves a download approved for this session alone", .timeLimit(.minutes(1)))
    func mobileDataOffAfterApproval() async {
        let r = rig(network: .cellular, holdStarter: true)
        let started = Task { await r.pipeline.start(settings: onCellular()) }
        #expect(await eventually { r.starter.heldPrepares == 1 })
        await r.pipeline.approveCellularDownload()
        await r.pipeline.setAllowCellularModelDownload(false)
        try? await Task.sleep(for: .milliseconds(150))
        #expect(r.starter.downloadCancels == 0)
        await r.starterGate.open()
        await r.modelGate.open()
        await started.value
    }

    private func speech(seconds: Double, level: Float) -> [[Float]] {
        (0..<Int(seconds * 10)).map { _ in (0..<1_600).map { $0 % 2 == 0 ? level : -level } }
    }

    private func said(_ r: Rig, seconds: Double, level: Float) async {
        let before = r.pipeline.stats.audioSecondsReceived
        for chunk in speech(seconds: seconds, level: level) { r.audio.push(chunk) }
        #expect(await eventually { r.pipeline.stats.audioSecondsReceived >= before + seconds - 0.01 })
    }

    @Test("speech the starter heard but had not written yet goes to the chosen model at the handover", .timeLimit(.minutes(1)))
    func handoverKeepsUndecodedSpeech() async {
        let r = rig()
        r.pipeline.homeServerSwitchBackQuietSeconds = 0.3
        let started = Task { await r.pipeline.start(settings: chosen()) }
        #expect(await eventually { r.pipeline.phase == .listening && r.model.heldPrepares == 1 })
        await said(r, seconds: 3, level: 0.1)
        r.starter.emit(line("line A is done"))
        #expect(await eventually { r.pipeline.segments.count == 1 })
        await said(r, seconds: 2, level: 0.2)
        await r.modelGate.open()
        #expect(await eventually { r.pipeline.activeSettings?.whisperModelVariant == chosen().whisperModelVariant && r.pipeline.phase == .listening })
        r.audio.push([Float](repeating: 0.5, count: 1_600))
        #expect(await eventually { r.model.samplesSeen.contains(0.5) })
        let heard = r.model.samplesSeen
        let live = heard.firstIndex(of: 0.5) ?? 0
        #expect(heard[..<live].filter { abs($0) == 0.2 }.count == 32_000, "the speech the starter had not written was lost at the handover")
        await started.value
    }
}
