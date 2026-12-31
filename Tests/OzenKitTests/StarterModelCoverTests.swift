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

    @Test("Download now covers the advertised model without downloading an extra starter", .timeLimit(.minutes(1)))
    func approvalDoesNotFetchExtraStarter() async {
        let r = rig(network: .cellular)
        defer { r.pipeline.stop() }
        await r.pipeline.start(settings: chosen())
        #expect(r.pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)
        await r.modelGate.open()
        await r.pipeline.approveCellularDownload()
        #expect(r.starter.prepareCount == 0)
        #expect(r.model.cellularAllowedSeen == [true])
        #expect(r.pipeline.phase.isListening)
    }

    @Test("Download now follows the chosen model behind an installed starter and ends before handover", .timeLimit(.minutes(1)))
    func approvalDuringStarterCover() async {
        let r = rig(network: .cellular)
        defer { r.pipeline.stop() }
        r.starter.pendingDownload = nil
        await r.pipeline.start(settings: chosen())
        await r.modelGate.open()
        await r.pipeline.approveCellularDownload()
        #expect(await eventually { r.pipeline.builtInHandOvers == 1 })
        #expect(r.starter.cellularAllowedSeen == [false])
        #expect(r.model.cellularAllowedSeen == [true, false])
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

    @Test("a starter start cut short by Stop that finishes while a newer one runs doesn't let the chosen model start beside it", .timeLimit(.minutes(1)))
    func obsoleteStarterStartFinishingLate() async {
        let r = rig(holdStarter: true, holdStarterCheck: true)
        let first = Task { await r.pipeline.start(settings: chosen()) }
        #expect(await eventually { r.starter.heldChecks == 1 })
        r.pipeline.stop()
        let second = Task { await r.pipeline.start(settings: chosen()) }
        #expect(await eventually { r.starter.heldChecks == 2 })
        await r.starterCheckGate.open()
        #expect(await eventually { r.starter.heldPrepares == 1 }, "the starter never downloaded: \(r.pipeline.phase)")
        try? await Task.sleep(for: .milliseconds(200))
        #expect(r.model.prepareCount == 0, "the chosen model started beside a starter start that was still running")
        await r.starterGate.open()
        #expect(await eventually { r.pipeline.phase == .listening && r.model.heldPrepares == 1 })
        await r.modelGate.open()
        await first.value
        await second.value
    }

    @Test("turning mobile data off while the starter checks its files starts no download on mobile data", .timeLimit(.minutes(1)))
    func mobileDataOffDuringStarterChecks() async {
        let r = rig(network: .cellular, holdStarterCheck: true)
        let started = Task { await r.pipeline.start(settings: onCellular()) }
        #expect(await eventually { r.starter.heldChecks == 1 })
        await r.pipeline.setAllowCellularModelDownload(false)
        await r.starterCheckGate.open()
        await started.value
        try? await Task.sleep(for: .milliseconds(150))
        #expect(r.starter.prepareCount == 0, "the starter downloaded on mobile data after the switch went off")
        #expect(r.model.prepareCount == 0, "the chosen model downloaded on mobile data after the switch went off")
        #expect(r.pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)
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

    @Test("turning mobile data off while the starter's room is probed, then the starter standing aside for lack of room, starts no download on mobile data", .timeLimit(.minutes(1)))
    func mobileDataOffDuringStarterRoomProbe() async {
        let r = rig(network: .cellular, freeMegabytes: 950)
        r.pipeline.builtInCoversFirstDownload = false
        let probeGate = PrepareGate()
        r.starter.pendingInstallGate = probeGate
        let started = Task { await r.pipeline.start(settings: onCellular()) }
        #expect(await eventually { r.starter.heldInstalls == 1 }, "the starter's room was never probed: \(r.pipeline.phase)")
        await r.pipeline.setAllowCellularModelDownload(false)
        await probeGate.open()
        await started.value
        try? await Task.sleep(for: .milliseconds(150))
        #expect(r.starter.prepareCount == 0, "the starter downloaded on mobile data after the switch went off")
        #expect(r.model.prepareCount == 0, "the chosen model downloaded on mobile data after the switch went off")
        #expect(r.pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)
    }

    @Test("a starter turned away for mobile data is tried again when Wi-Fi returns, not given up for the whole session", .timeLimit(.minutes(1)))
    func starterTurnedAwayIsTriedAgain() async {
        let r = rig(network: .cellular, holdStarter: true)
        r.starter.duringPrepare = nil
        r.starter.availability = .unavailable(.modelDownloadFailed, "cellular downloads were turned off")
        let started = Task { await r.pipeline.start(settings: onCellular()) }
        #expect(await eventually { r.starter.heldPrepares == 1 })
        await r.pipeline.setAllowCellularModelDownload(false)
        await r.starterGate.open()
        #expect(await eventually { r.pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi }, "\(r.pipeline.phase)")
        r.starter.availability = .available
        r.monitor.change(to: .wifi)
        #expect(await eventually { r.pipeline.phase == .listening && r.pipeline.coversWithStarter }, "no captions from the starter after Wi-Fi came back: \(r.pipeline.phase)")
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

    @Test("turning mobile data off revokes Download now for the current download", .timeLimit(.minutes(1)))
    func mobileDataOffAfterApproval() async {
        let r = rig(network: .cellular, holdStarter: true)
        let started = Task { await r.pipeline.start(settings: onCellular()) }
        #expect(await eventually { r.starter.heldPrepares == 1 })
        await r.pipeline.approveCellularDownload()
        await r.pipeline.setAllowCellularModelDownload(false)
        #expect(r.starter.downloadCancels == 1)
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

    @Test("Stop while the starter's room is checked leaves captions stopped and the microphone closed", .timeLimit(.minutes(1)))
    func stopDuringRoomCheck() async {
        let r = rig()
        let gate = PrepareGate()
        r.starter.pendingInstallGate = gate
        let started = Task { await r.pipeline.start(settings: chosen()) }
        #expect(await eventually { r.starter.heldInstalls == 1 })
        r.pipeline.stop()
        await gate.open()
        await started.value
        try? await Task.sleep(for: .milliseconds(150))
        #expect(r.pipeline.phase == .idle, "captions started again after Stop: \(r.pipeline.phase)")
        #expect(!r.audio.isCapturing, "the microphone was reopened after Stop")
        #expect(!r.pipeline.coversWithStarter)
        #expect(r.starter.prepareCount == 0)
        #expect(r.model.prepareCount == 0)
    }

    @Test("a switch changed while the starter's room is checked reaches the starter and the chosen model", .timeLimit(.minutes(1)))
    func settingsChangedDuringRoomCheck() async {
        let r = rig()
        let gate = PrepareGate()
        r.starter.pendingInstallGate = gate
        let started = Task { await r.pipeline.start(settings: onCellular()) }
        #expect(await eventually { r.starter.heldInstalls == 1 })
        await r.pipeline.setAllowCellularModelDownload(false)
        r.pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        await gate.open()
        #expect(await eventually { r.pipeline.phase == .listening && r.model.heldPrepares == 1 }, "\(r.pipeline.phase)")
        #expect(r.pipeline.activeSettings?.allowCellularModelDownload == false, "mobile data was allowed again after the room check")
        #expect(r.pipeline.activeSettings?.soundAlerts.isEnabled == true, "the sound alert switch went back after the room check")
        await r.modelGate.open()
        await started.value
        #expect(r.pipeline.activeSettings?.allowCellularModelDownload == false)
    }

    @Test("turning mobile data off, then losing Wi-Fi, stops the starter's download", .timeLimit(.minutes(1)))
    func mobileDataOffThenWiFiLost() async {
        let r = rig(network: .wifi, holdStarter: true)
        let started = Task { await r.pipeline.start(settings: onCellular()) }
        #expect(await eventually { r.starter.heldPrepares == 1 })
        await r.pipeline.setAllowCellularModelDownload(false)
        #expect(r.starter.downloadCancels == 0)
        r.monitor.change(to: .cellular)
        #expect(await eventually { r.starter.downloadCancels == 1 }, "the starter went on over mobile data")
        await r.starterGate.open()
        await r.modelGate.open()
        await started.value
    }

    @Test("losing Wi-Fi leaves a download approved for this session going", .timeLimit(.minutes(1)))
    func wiFiLostAfterApproval() async {
        let r = rig(network: .wifi, holdStarter: true)
        let started = Task { await r.pipeline.start(settings: onCellular(false)) }
        #expect(await eventually { r.starter.heldPrepares == 1 })
        await r.pipeline.approveCellularDownload()
        r.monitor.change(to: .cellular)
        try? await Task.sleep(for: .milliseconds(150))
        #expect(r.starter.downloadCancels == 0)
        await r.starterGate.open()
        await r.modelGate.open()
        await started.value
    }

    @Test("losing Wi-Fi with mobile data allowed leaves the download going", .timeLimit(.minutes(1)))
    func wiFiLostWithMobileDataAllowed() async {
        let r = rig(network: .wifi, holdStarter: true)
        let started = Task { await r.pipeline.start(settings: onCellular()) }
        #expect(await eventually { r.starter.heldPrepares == 1 })
        r.monitor.change(to: .cellular)
        try? await Task.sleep(for: .milliseconds(150))
        #expect(r.starter.downloadCancels == 0)
        await r.starterGate.open()
        await r.modelGate.open()
        await started.value
    }
    private static let handoverFile = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/starter-handover.json")

    private func handoverCases() throws -> [[String: Any]] {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.handoverFile)) as! [String: Any]
        return table["cases"] as! [[String: Any]]
    }

    private func handoverToken(_ step: [String: Any], final: Bool) -> TranscriptToken {
        TranscriptToken(
            utteranceID: UUID(), text: step["text"] as! String, isFinal: final, timestamp: Date().timeIntervalSince1970,
            speechStartSample: step["start"] as? Int, speechEndSample: step["end"] as? Int
        )
    }

    private func handedOver(_ r: Rig) -> Bool {
        r.pipeline.activeSettings?.whisperModelVariant == chosen().whisperModelVariant && r.pipeline.phase == .listening && !r.pipeline.coversWithStarter
    }

    private func runHandoverCase(_ entry: [String: Any]) async {
        let name = entry["name"] as! String
        let r = rig()
        r.pipeline.homeServerSwitchBackQuietSeconds = 0.3
        let steps = entry["steps"] as! [[String: Any]]
        let progress = UndecodedSpeechFlag()
        let intake = SpeechIntake(progress: progress, detector: .forWhisperLines())
        let intakeGate = PrepareGate()
        if let first = steps.first?["op"] as? String, first == "sleepDecoder" || first == "holdIntake" {
            if first == "holdIntake" { r.starter.streamGate = intakeGate }
            r.starter.intakeProgress = progress
            r.starter.afterChunk = { intake.append($0) }
        }
        await r.pipeline.start(settings: chosen())
        #expect(await eventually(within: .seconds(10)) { r.pipeline.phase == .listening && r.model.heldPrepares == 1 }, "\(name): the starter never captioned")
        for step in steps {
            switch step["op"] as! String {
            case "sleepDecoder", "holdIntake":
                #expect(!r.starter.hasUndecodedSpeech)
            case "releaseIntake":
                await intakeGate.open()
            case "intakeHeardSpeech":
                #expect(await eventually(within: .seconds(10)) { intake.status().lastSpeechEnd != nil })
                #expect(r.pipeline.stats.speechChunks == 0, "only the starter heard the quiet speech")
                #expect(r.starter.hasUndecodedSpeech, "\(name): missing speech before the decoder wakes")
            case "trimSpeech":
                intake.drop(prefix: intake.status().count)
                #expect(!r.starter.hasUndecodedSpeech)
            case "say":
                await said(r, seconds: step["seconds"] as! Double, level: Float(step["level"] as! Double))
            case "final", "preview":
                let text = step["text"] as! String
                r.starter.emit(handoverToken(step, final: step["op"] as! String == "final"))
                #expect(await eventually(within: .seconds(10)) { r.pipeline.segments.contains { $0.text == text } }, "\(name): \(text) never showed")
            case "finalQueued":
                r.starter.countFinalWithoutDelivering()
            case "deliverQueued":
                let text = step["text"] as! String
                r.starter.emit(handoverToken(step, final: true), counted: false)
                #expect(await eventually(within: .seconds(10)) { r.pipeline.segments.contains { $0.text == text } }, "\(name): \(text) never showed")
            case "pending":
                r.starter.hasUndecodedSpeech = step["on"] as! Bool
            case "modelReady":
                await r.modelGate.open()
            case "holdsTheStarter":
                try? await Task.sleep(for: .milliseconds(600))
                #expect(r.pipeline.coversWithStarter && r.model.streamsStarted == 0, "\(name): handed over with speech still in flight")
            case "chosen":
                #expect(await eventually(within: .seconds(10)) { handedOver(r) }, "\(name): never handed over: \(r.pipeline.phase)")
                r.audio.push([Float](repeating: 0.5, count: 1_600))
                #expect(await eventually(within: .seconds(10)) { r.model.samplesSeen.contains(0.5) }, "\(name): the chosen model heard nothing")
            case "chosenFinal":
                let text = step["text"] as! String
                r.model.emit(handoverToken(step, final: true))
                #expect(await eventually(within: .seconds(10)) { r.pipeline.segments.contains { $0.text == text } }, "\(name): \(text) never showed")
            case "stop":
                r.pipeline.stop()
            case "holdsStopped":
                try? await Task.sleep(for: .milliseconds(600))
                #expect(r.pipeline.phase == .idle && r.model.streamsStarted == 0 && !r.audio.isCapturing, "\(name): captions came back after Stop: \(r.pipeline.phase)")
            default:
                Issue.record("\(name): unknown step \(step)")
            }
        }
        try? await Task.sleep(for: .milliseconds(300))
        let expected = entry["expect"] as! [String: Any]
        #expect(r.pipeline.segments.map(\.text) == expected["lines"] as! [String], "\(name): lines")
        let active = r.pipeline.phase == .idle ? "idle" : (handedOver(r) ? "chosen" : "starter")
        #expect(active == expected["active"] as! String, "\(name): active")
        #expect(r.pipeline.builtInHandOvers == expected["handOvers"] as! Int, "\(name): hand-overs")
        let heard = Set(r.model.samplesSeen.filter { $0 != 0 }.map { (abs($0) * 10).rounded() / 10 }).sorted().map(Double.init)
        #expect(heard == (expected["chosenHeard"] as! [NSNumber]).map(\.doubleValue), "\(name): the chosen model heard audio the starter had already taken")
        await r.modelGate.open()
    }

    @Test("the starter hands over to the chosen model the same way in every shared case", .timeLimit(.minutes(3)))
    func sharedHandoverCases() async throws {
        let cases = try handoverCases()
        #expect(cases.count >= 9)
        for entry in cases { await runHandoverCase(entry) }
    }
}
