import Foundation
import Testing
@testable import OzenKit

@MainActor
@Suite("Captions start again on the same model while it is not ready yet: what covers for it goes on captioning")
struct CoverThroughRestartTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/cover-through-restart.json")
    private static let variant = "large-v3-v20240930_626MB"

    private func chosen(_ language: UILanguage) -> AppSettings {
        var settings = AppSettings.default
        settings.engine = .whisperKit
        settings.spokenLanguage = language
        settings.whisperModelVariant = Self.variant
        return settings
    }

    @Test("every shared case of captions starting again behind the cover", .timeLimit(.minutes(3)))
    func sharedCases() async throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        for entry in table["cases"] as! [[String: Any]] {
            await run(entry)
        }
    }

    @Test("every shared case of something happening while the restart asks the built-in recognition", .timeLimit(.minutes(3)))
    func sharedCasesDuringTheCheck() async throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        let cases = table["duringTheCheck"] as! [[String: Any]]
        #expect(cases.count >= 6)
        for entry in cases {
            await runDuringTheCheck(entry)
        }
    }

    private func runDuringTheCheck(_ entry: [String: Any]) async {
        let name = entry["name"] as! String
        let language = UILanguage(rawValue: entry["language"] as! String)!
        let meanwhile = entry["meanwhile"] as! String
        let expect = entry["expect"] as! [String: Any]
        let builtIn = FakeEngine(kind: .appleSpeech)
        let modelGate = PrepareGate()
        let model = FakeEngine(kind: .whisperKit)
        model.pendingDownload = 626
        model.duringPrepare = { model.pendingDownload = nil }
        model.prepareGate = modelGate
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(
            audio: audio,
            engineFactory: { settings in settings.engine == .appleSpeech ? builtIn : model },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: FakeNetworkMonitor(.wifi)
        )
        pipeline.networkFirstReportWaitSeconds = 0.3
        pipeline.handOverCheckSeconds = 0.02
        pipeline.switchBackBreathWaitSeconds = 0.3
        pipeline.builtInCoversFirstDownload = true

        await pipeline.start(settings: chosen(.english))
        let covered = await eventually { pipeline.phase == .listening && pipeline.isCoveringForCloud && model.heldPrepares == 1 }
        #expect(covered, "\(name): the built-in recognition never covered")
        let checkGate = PrepareGate()
        builtIn.prepareGate = checkGate
        var request = chosen(language)
        if meanwhile == "soundAlertsOn" { request.soundAlerts = SoundAlertPreferences(isEnabled: false) }
        if meanwhile == "cellularDownloadsOff" { request.allowCellularModelDownload = true }
        let restarting = Task { await pipeline.restart(settings: request) }
        #expect(await eventually { builtIn.heldPrepares == 1 }, "\(name): the restart never asked the built-in recognition")
        builtIn.prepareGate = nil
        var recording: Task<[Float], Never>?
        var restartsAtResume = -1
        var resuming: Task<Void, Never>?
        switch meanwhile {
        case "pause":
            pipeline.pause(releasingAudio: true)
        case "voiceSample", "pauseThenVoiceSample", "voiceSampleThenChangedWhilePaused":
            if meanwhile == "pauseThenVoiceSample" { pipeline.pause(releasingAudio: true) }
            let captures = audio.calls.filter { $0 == "startCapture" }.count
            recording = Task { await pipeline.captureEnrollmentSamples(seconds: 0.5) }
            let started = await eventually { pipeline.isRecordingVoice && audio.calls.filter { $0 == "startCapture" }.count > captures }
            #expect(started, "\(name): the recording never started")
        case "pauseGermanResume":
            pipeline.pause(releasingAudio: true)
            pipeline.settingsChangedWhilePaused()
            restartsAtResume = pipeline.stats.engineRestarts
            resuming = Task { await pipeline.resume(settings: chosen(.german)) }
            #expect(await eventually { pipeline.phase != .paused }, "\(name): the resume never began")
        case "modelReady", "builtInStopsThenModelReady":
            if meanwhile == "builtInStopsThenModelReady" {
                builtIn.endStream(throwing: NSError(domain: "kAFAssistantErrorDomain", code: 1101))
                #expect(await eventually { pipeline.phase.failure != nil }, "\(name): the built-in recognition never stopped")
            }
            await modelGate.open()
            let handedOver = await eventually { pipeline.phase == .listening && !pipeline.isCoveringForCloud && pipeline.activeEngineKind == .whisperKit }
            #expect(handedOver, "\(name): the model never took over while the check was held")
        case "soundAlertsOn":
            pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        case "cellularDownloadsOff":
            await pipeline.setAllowCellularModelDownload(false)
        default:
            await pipeline.restart(settings: chosen(.german))
            #expect(pipeline.activeSettings?.spokenLanguage == .german, "\(name): the newer change never ran")
        }
        await checkGate.open()
        if let resuming {
            if expect["resumedKept"] as? Bool == true {
                let startedOver = await eventually(within: .milliseconds(500)) { pipeline.stats.engineRestarts != restartsAtResume }
                #expect(!startedOver, "\(name): the resumed captions started over")
            }
            await modelGate.open()
            await resuming.value
        }
        await restarting.value
        if meanwhile == "voiceSampleThenChangedWhilePaused" {
            pipeline.settingsChangedWhilePaused()
            await modelGate.open()
        }
        if let recording {
            audio.push([Float](repeating: 0.1, count: 8_000))
            _ = await recording.value
        }

        let after = expect["after"] as! String
        if after == "paused" {
            #expect(pipeline.phase == .paused, "\(name): the pause was undone: \(pipeline.phase)")
        } else if after == "model" {
            let wanted = UILanguage(rawValue: expect["language"] as! String)!
            let onModel = await eventually {
                pipeline.phase == .listening && !pipeline.isCoveringForCloud && pipeline.activeEngineKind == .whisperKit &&
                    pipeline.activeSettings?.whisperModelVariant == Self.variant && pipeline.activeSettings?.spokenLanguage == wanted
            }
            #expect(onModel, "\(name): \(pipeline.phase), \(String(describing: pipeline.activeSettings?.spokenLanguage))")
            if let starts = expect["modelStarts"] as? Int {
                #expect(model.streamsStarted == starts, "\(name): the model started \(model.streamsStarted) times")
            }
        } else if after == "listening" {
            let wanted = (expect["language"] as? String).flatMap(UILanguage.init(rawValue:))
            let captions = await eventually {
                pipeline.phase == .listening && (wanted == nil || pipeline.activeSettings?.spokenLanguage == wanted)
            }
            #expect(captions, "\(name): \(pipeline.phase), \(String(describing: pipeline.activeSettings?.spokenLanguage))")
            if let unwanted = (expect["notLanguage"] as? String).flatMap(UILanguage.init(rawValue:)) {
                #expect(pipeline.activeSettings?.spokenLanguage != unwanted, "\(name): captions came back in \(unwanted.rawValue)")
            }
        } else {
            let wanted = UILanguage(rawValue: expect["language"] as! String)!
            let captions = await eventually {
                pipeline.phase == .listening && pipeline.isCoveringForCloud && pipeline.activeEngineKind == .appleSpeech &&
                    pipeline.activeSettings?.spokenLanguage == wanted
            }
            #expect(captions, "\(name): \(pipeline.phase), \(String(describing: pipeline.activeSettings?.spokenLanguage))")
        }
        #expect(model.heldPrepares <= 1, "\(name): the same model was prepared twice at once")
        expectLiveChangesKept(expect, in: pipeline, "\(name), on the built-in recognition")
        await modelGate.open()
        if expect["soundAlerts"] != nil || expect["cellularDownloads"] != nil {
            let handedOver = await eventually { pipeline.phase == .listening && !pipeline.isCoveringForCloud && pipeline.activeEngineKind == .whisperKit }
            #expect(handedOver, "\(name): the model never took over")
            expectLiveChangesKept(expect, in: pipeline, "\(name), on the chosen model")
        }
        pipeline.stop()
    }

    private func expectLiveChangesKept(_ expect: [String: Any], in pipeline: CaptionPipeline, _ name: String) {
        if let on = expect["soundAlerts"] as? Bool {
            #expect(pipeline.activeSettings?.soundAlerts.isEnabled == on, "\(name): the sound alerts switch went back")
        }
        if let allowed = expect["cellularDownloads"] as? Bool {
            #expect(pipeline.activeSettings?.allowCellularModelDownload == allowed, "\(name): the mobile data download switch went back")
        }
    }

    @Test("the starter starting again for a new language holds off the chosen model's retry until it is done", .timeLimit(.minutes(1)))
    func starterRestartHoldsOffTheModel() async throws {
        let model = FakeEngine(kind: .whisperKit, availability: .unavailable(.modelDownloadFailed, "the connection dropped"))
        model.pendingDownload = 626
        let starter = FakeEngine(kind: .whisperKit)
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(
            audio: audio,
            engineFactory: { settings in
                if settings.engine == .appleSpeech { return FakeEngine(kind: .appleSpeech, availability: .unavailable(.languageNotSupportedOnDevice, "not here")) }
                return settings.whisperModelVariant == StarterModel.variant ? starter : model
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: FakeNetworkMonitor(.wifi)
        )
        defer { pipeline.stop() }
        pipeline.networkFirstReportWaitSeconds = 0.3
        pipeline.starterCoversFirstDownload = true
        pipeline.builtInCoversFirstDownload = true

        await pipeline.start(settings: chosen(.english))
        let failed = await eventually {
            pipeline.phase == .listening && pipeline.coversWithStarter &&
                pipeline.eventLog.events.contains { $0.description.contains("the waiting model didn't get ready") }
        }
        #expect(failed, "the starter never covered a failed download: \(pipeline.phase)")
        #expect(model.prepareCount == 1)
        model.availability = .available
        let gate = PrepareGate()
        model.prepareGate = gate
        audio.holdPrepare = true
        let restarting = Task { await pipeline.restart(settings: chosen(.french)) }
        #expect(await eventually { audio.isHoldingPrepare }, "the starter never started again")
        await pipeline.setAllowCellularModelDownload(false)
        let early = await eventually(within: .milliseconds(500)) { model.prepareCount > 1 }
        #expect(!early, "the chosen model began loading while the starter was still starting")
        audio.holdPrepare = false
        audio.releasePrepare()
        #expect(await eventually { model.heldPrepares == 1 }, "the chosen model never got ready after the starter started")
        #expect(await eventually { pipeline.phase == .listening && pipeline.coversWithStarter && pipeline.activeSettings?.spokenLanguage == .french })
        await gate.open()
        await restarting.value
    }

    private func run(_ entry: [String: Any]) async {
        let name = entry["name"] as! String
        let cover = entry["cover"] as! String
        let onWiFi = entry["network"] as! String == "wifi"
        let language = UILanguage(rawValue: entry["language"] as! String)!
        let expect = entry["expect"] as! [String: Any]
        let during = expect["during"] as! String
        let refusal = EngineAvailability.unavailable(.languageNotSupportedOnDevice, "not on this phone")
        let builtIn = FakeEngine(kind: .appleSpeech, availability: cover == "starter" ? refusal : .available)
        let gate = PrepareGate()
        let model = FakeEngine(kind: .whisperKit)
        model.pendingDownload = 626
        model.duringPrepare = { model.pendingDownload = nil }
        model.prepareGate = gate
        let starter = FakeEngine(kind: .whisperKit)
        let network = FakeNetworkMonitor(onWiFi ? .wifi : .cellular)
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                if settings.engine == .appleSpeech { return builtIn }
                return settings.whisperModelVariant == StarterModel.variant ? starter : model
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: network
        )
        pipeline.networkFirstReportWaitSeconds = 0.3
        pipeline.handOverCheckSeconds = 0.02
        pipeline.switchBackBreathWaitSeconds = 0.3
        pipeline.builtInCoversFirstDownload = true
        pipeline.starterCoversFirstDownload = true

        await pipeline.start(settings: chosen(.english))
        if !onWiFi { await pipeline.captionWithBuiltInWhileWaiting(settings: chosen(.english)) }
        let covered = await eventually { pipeline.phase == .listening && pipeline.isCoveringForCloud && model.heldPrepares == (onWiFi ? 1 : 0) }
        #expect(covered, "\(name): the cover never captioned")
        #expect(pipeline.coversWithStarter == (cover == "starter"), "\(name): the wrong cover")
        if entry["builtInRefuses"] as? Bool == true { builtIn.availability = refusal }

        let restartsBefore = pipeline.stats.engineRestarts
        let restarting = Task { await pipeline.restart(settings: chosen(language)) }
        #expect(await eventually { pipeline.stats.engineRestarts > restartsBefore }, "\(name): captions never started again")
        // Captions that must come may take long on a busy computer. Only their absence needs a limit.
        let mustCome = during == "builtIn" || during == "starter"
        let captions = await eventually(within: mustCome ? .seconds(60) : .seconds(3)) {
            pipeline.phase == .listening && pipeline.isCoveringForCloud && pipeline.activeSettings?.spokenLanguage == language
        }
        switch during {
        case "builtIn":
            #expect(captions, "\(name): captions went off until the download ends: \(pipeline.phase)")
            #expect(pipeline.activeEngineKind == .appleSpeech && !pipeline.coversWithStarter, "\(name): not the built-in recognition")
        case "starter":
            #expect(captions, "\(name): captions went off until the download ends: \(pipeline.phase)")
            #expect(pipeline.coversWithStarter && pipeline.activeSettings?.whisperModelVariant == StarterModel.variant, "\(name): not the starter model")
        default:
            #expect(!captions && !pipeline.phase.isListening, "\(name): expected captions to wait for the download: \(pipeline.phase)")
        }
        #expect(model.prepareCount == expect["modelPrepares"] as! Int, "\(name): the model was prepared \(model.prepareCount) times")
        #expect(model.heldPrepares <= 1, "\(name): the same model was prepared twice at once")

        if !onWiFi { network.change(to: .wifi) }
        #expect(await eventually { model.heldPrepares == 1 }, "\(name): the model never began to get ready")
        #expect(model.heldPrepares == 1, "\(name): the same model was prepared twice at once")
        await gate.open()
        await restarting.value
        let handedOver = await eventually {
            pipeline.phase == .listening && !pipeline.isCoveringForCloud && pipeline.activeEngineKind == .whisperKit &&
                pipeline.activeSettings?.whisperModelVariant == Self.variant && pipeline.activeSettings?.spokenLanguage == language
        }
        #expect(handedOver, "\(name): the chosen model never took over in the new language: \(pipeline.phase)")
        pipeline.stop()
    }
}
