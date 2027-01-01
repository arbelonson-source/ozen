import Testing
@testable import OzenKit
import Foundation
import Observation

@Suite("CaptionPipeline lifecycle: stop, restart, retry, pause")
@MainActor
struct CaptionPipelineLifecycleTests {
    @Test("the engine stream ending on its own while listening is surfaced as a retryable failure")
    func engineStreamEndsUnexpectedly() async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        engine.endStream(throwing: TestError())

        #expect(await eventually { pipeline.phase.failure != nil })
        #expect(pipeline.phase.failure?.kind == .transcriptionStopped)
        #expect(pipeline.phase.failure?.isRetryableInApp == true)
        #expect(audio.calls.last == "stopCapture")
    }

    @Test("a sound choice, the speaker sensitivity or the microphone changed while listening stays after an automatic retry")
    func liveChoicesSurviveAutomaticRetry() async {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        audio.availableInputs.append(AudioInputDescriptor(uid: "usb", portName: "USB Microphone", portType: .usb))
        let (pipeline, _, _) = makePipeline(audio: audio, engines: [.whisperKit: engine], recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []))
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.preferredInputUID = "builtin"
        await pipeline.start(settings: settings)
        #expect(await eventually { pipeline.phase == .listening })

        var sounds = settings.soundAlerts
        sounds.mutedIdentifiers.insert("door_bell")
        pipeline.setSoundAlertPreferences(sounds)
        pipeline.setSpeakerSimilarityThreshold(0.9)
        #expect(pipeline.selectInput(uid: "usb"))
        let prepared = audio.calls.filter { $0 == "prepareSession" }.count

        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.phase == .listening && audio.calls.filter { $0 == "prepareSession" }.count > prepared })
        #expect(pipeline.soundPolicy.preferences == sounds)
        #expect(pipeline.speakerSimilarityThreshold == 0.9)
        #expect(audio.selectedInputUID == "usb")
    }

    @Test("after tapping Retry once the automatic attempts ran out, the next glitch is retried by itself again")
    func retryTapGivesFreshAttempts() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine], recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []))
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(await eventually { pipeline.phase == .listening })
        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.phase == .listening && engine.prepareCount >= 2 })
        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.phase.failure != nil })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(pipeline.scheduledRetry == nil)

        await pipeline.retryAfterTap(settings: .default)
        #expect(await eventually { pipeline.phase == .listening })
        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.phase.failure != nil })
        #expect(await eventually { pipeline.phase == .listening })
    }

    @Test("stop() returns to idle and stops capture")
    func stop() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.stop()

        #expect(pipeline.phase == .idle)
        #expect(audio.calls.last == "stopCapture")
    }

    @Test("switching engines restarts with the new engine and keeps the transcript")
    func restartSwitchesEngine() async {
        let whisper = FakeEngine(kind: .whisperKit)
        let apple = FakeEngine(kind: .appleSpeech)
        let (pipeline, audio, log) = makePipeline(engines: [.whisperKit: whisper, .appleSpeech: apple])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        whisper.emit(token(UUID(), "לפני"))
        #expect(await eventually { pipeline.segments.count == 1 })

        var settings = AppSettings.default
        settings.engine = .appleSpeech
        await pipeline.restart(settings: settings)

        #expect(pipeline.phase == .listening)
        #expect(pipeline.activeEngineKind == .appleSpeech)
        #expect(pipeline.segments.count == 1)
        #expect(pipeline.stats.engineRestarts == 1)
        #expect(audio.calls.filter { $0 == "stopCapture" }.count == 1)
        #expect(audio.calls.filter { $0 == "startCapture" }.count == 2)
        #expect(log.calls == 2)

        apple.emit(token(UUID(), "אחרי"))
        #expect(await eventually { pipeline.segments.count == 2 })
    }

    @Test("restarting with the same engine settings reuses the prepared engine instead of building a new one")
    func restartReusesCachedEngine() async {
        let whisper = FakeEngine(kind: .whisperKit)
        let (pipeline, _, log) = makePipeline(engines: [.whisperKit: whisper])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        await pipeline.restart(settings: .default)

        #expect(log.calls == 1)
        #expect(whisper.prepareCount == 2)
        #expect(pipeline.phase == .listening)
    }

    @Test("a different Whisper model variant is a different engine")
    func modelVariantChangesEngineKey() async {
        let (pipeline, _, log) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        var settings = AppSettings.default
        settings.whisperModelVariant = "large-v3_turbo"
        await pipeline.restart(settings: settings)

        #expect(log.calls == 2)
    }

    @Test("switching to another model lets go of the one before, so two models are never kept loaded")
    func switchingModelReleasesPrevious() async {
        let built = BuiltEngines()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                let engine = FakeEngine(kind: settings.engine)
                built.add(engine)
                return engine
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        var turbo = AppSettings.default
        turbo.whisperModelVariant = "large-v3_turbo"
        await pipeline.restart(settings: turbo)
        #expect(pipeline.phase == .listening)
        #expect(await eventually { built.aliveCount == 1 })

        // Going back builds the first one again rather than having kept it.
        await pipeline.restart(settings: .default)
        #expect(built.count == 3)
        #expect(pipeline.phase == .listening)
    }

    @Test("a new home-computer beam builds a new engine, so the next connection asks for it")
    func homeServerBeamChangeBuildsNewEngine() async {
        let built = BuiltEngines()
        let beams = BeamLog()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                beams.add(settings.homeServerBeam)
                let engine = FakeEngine(kind: settings.engine)
                built.add(engine)
                return engine
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.engine = .homeServer
        settings.homeServerBeam = 5
        await pipeline.start(settings: settings)
        settings.homeServerBeam = 2
        await pipeline.restart(settings: settings)
        #expect(beams.values == [5, 2])
        #expect(pipeline.phase == .listening)
    }

    @Test("a memory warning with captions stopped lets go of the loaded engine; starting again builds it anew")
    func memoryWarningWhileStoppedReleasesEngine() async {
        let built = BuiltEngines()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                let engine = FakeEngine(kind: settings.engine)
                built.add(engine)
                return engine
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.stop()
        pipeline.handleMemoryWarning(footprintBytes: 812_000_000)
        #expect(await eventually { built.aliveCount == 0 })
        #expect(pipeline.eventLog.events.last?.kind == .memoryWarning(footprintMegabytes: 812))

        await pipeline.start(settings: .default)
        #expect(built.count == 2)
        #expect(pipeline.phase == .listening)
    }

    @Test("the memory warning counts a megabyte as a million bytes, like the report's memory line beside it")
    func memoryWarningMegabytes() {
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { FakeEngine(kind: $0.engine) },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        pipeline.handleMemoryWarning(footprintBytes: 851_443_712)
        #expect(pipeline.eventLog.events.last?.kind == .memoryWarning(footprintMegabytes: 851))
    }

    @Test("a memory warning while captions run keeps the engine, so pausing right after is instant")
    func memoryWarningWhileRunningKeepsEngine() async {
        let built = BuiltEngines()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                let engine = FakeEngine(kind: settings.engine)
                built.add(engine)
                return engine
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.handleMemoryWarning()
        #expect(pipeline.phase == .listening)
        #expect(built.count == 1)
        #expect(built.aliveCount == 1)
    }

    @Test("a memory warning while captions run lets go of a spare engine beside the one in use, and the captions carry on")
    func memoryWarningWhileRunningLetsGoOfSpareEngine() async {
        let built = BuiltEngines()
        final class Made { var cloud: FakeEngine? }
        let made = Made()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                let engine = FakeEngine(kind: settings.engine)
                built.add(engine)
                if settings.engine == .cloud { made.cloud = engine }
                return engine
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        var settings = AppSettings.default
        settings.engine = .cloud
        await pipeline.start(settings: settings)
        #expect(await made.cloud?.askPhoneModelCheck() == true)
        #expect(built.count == 2)
        #expect(built.aliveCount == 2)

        pipeline.handleMemoryWarning(footprintBytes: 900_000_000)

        #expect(await eventually { built.aliveCount == 1 })
        #expect(pipeline.phase == .listening)
        #expect(made.cloud?.streamsStarted == 1)
        #expect(pipeline.eventLog.events.contains { $0.kind == .note("memory warning: let go of 1 spare engine, captions carry on") })
        pipeline.stop()
    }

    @Test("a memory warning while captions wait out the phone's own voice lets go of a spare engine but keeps the one they resume with")
    func memoryWarningWhileHeldForSpeechLetsGoOfSpareEngine() async {
        let built = BuiltEngines()
        final class Made { var cloud: FakeEngine? }
        let made = Made()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                let engine = FakeEngine(kind: settings.engine)
                built.add(engine)
                if settings.engine == .cloud { made.cloud = engine }
                return engine
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        var settings = AppSettings.default
        settings.engine = .cloud
        await pipeline.start(settings: settings)
        #expect(await made.cloud?.askPhoneModelCheck() == true)
        #expect(built.aliveCount == 2)
        pipeline.pause()

        pipeline.handleMemoryWarning(pausedForSpeech: true)

        #expect(await eventually { built.aliveCount == 1 })
        await pipeline.resume()
        #expect(pipeline.phase == .listening)
        #expect(built.count == 2)
        pipeline.stop()
    }

    @Test("a memory warning while paused lets go of the engine too; resuming builds it again rather than risk iOS ending the app")
    func memoryWarningWhilePausedReleasesEngine() async {
        let built = BuiltEngines()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                let engine = FakeEngine(kind: settings.engine)
                built.add(engine)
                return engine
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.pause()
        pipeline.handleMemoryWarning()
        #expect(await eventually { built.aliveCount == 0 })

        await pipeline.resume()
        #expect(pipeline.phase == .listening)
        #expect(built.count == 2)
        #expect(built.aliveCount == 1)
    }

    @Test("a memory warning while captions wait out the phone's own voice keeps the engine; they come back without loading the model again")
    func memoryWarningWhileHeldForSpeechKeepsEngine() async {
        let built = BuiltEngines()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                let engine = FakeEngine(kind: settings.engine)
                built.add(engine)
                return engine
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.pause()
        pipeline.handleMemoryWarning(pausedForSpeech: true)

        await pipeline.resume()
        #expect(pipeline.phase == .listening)
        #expect(built.count == 1)
        #expect(built.aliveCount == 1)
    }

    @Test("a memory warning after a failure lets the engine go, unless a retry is on its way")
    func memoryWarningAfterFailure() async throws {
        for retryComing in [false, true] {
            let built = BuiltEngines()
            let audio = FakeAudioCapturer()
            audio.startError = TestError()
            let pipeline = CaptionPipeline(
                audio: audio,
                engineFactory: { settings in
                    let engine = FakeEngine(kind: settings.engine)
                    built.add(engine)
                    return engine
                },
                embedder: FakeEmbedder(),
                recovery: retryComing ? AutoRecoveryPolicy(glitchDelays: [600], downloadDelays: [], microphoneTailDelays: []) : .disabled,
                audioWatchdog: .disabled
            )
            defer { pipeline.stop() }
            await pipeline.start(settings: .default)
            #expect(pipeline.phase.failure?.kind == .audioSessionFailed)
            #expect((pipeline.scheduledRetry != nil) == retryComing)
            #expect(await eventually { built.aliveCount == 1 })

            pipeline.handleMemoryWarning()
            if retryComing {
                try await Task.sleep(for: .milliseconds(200))
                #expect(built.aliveCount == 1)
                pipeline.stop()
            } else {
                #expect(await eventually { built.aliveCount == 0 })
            }
        }
    }

    @Test("retry after a failure starts again with the same settings")
    func retryAfterFailure() async {
        let audio = FakeAudioCapturer()
        audio.startError = TestError()
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(pipeline.phase.failure?.kind == .audioSessionFailed)

        audio.startError = nil
        var phases: [PipelinePhase] = []
        pipeline.onPhaseChange = { phases.append($0) }
        await pipeline.retry()

        #expect(pipeline.phase == .listening)
        #expect(!phases.contains(.idle))
    }

    @Test("pause stops capture and resume starts again")
    func pauseAndResume() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.pause()
        #expect(pipeline.phase == .paused)
        #expect(audio.calls.last == "stopCapture")

        await pipeline.resume()
        #expect(pipeline.phase == .listening)
    }

    @Test("resume picks up settings changed while paused, not the ones from before the pause")
    func resumeWithFreshSettingsPicksUpAChange() async {
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: FakeEngine(kind: .whisperKit), .appleSpeech: FakeEngine(kind: .appleSpeech)])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.pause()

        var changed = AppSettings.default
        changed.engine = .appleSpeech
        await pipeline.resume(settings: changed)

        #expect(pipeline.phase == .listening)
        #expect(pipeline.activeSettings?.engine == .appleSpeech)
    }

    @Test("retry picks up settings changed while failed, not the ones from before the failure")
    func retryWithFreshSettingsPicksUpAChange() async {
        let audio = FakeAudioCapturer()
        audio.startError = TestError()
        let (pipeline, _, _) = makePipeline(audio: audio, engines: [.whisperKit: FakeEngine(kind: .whisperKit), .appleSpeech: FakeEngine(kind: .appleSpeech)])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(pipeline.phase.failure?.kind == .audioSessionFailed)

        audio.startError = nil
        var changed = AppSettings.default
        changed.engine = .appleSpeech
        await pipeline.retry(settings: changed)

        #expect(pipeline.phase == .listening)
        #expect(pipeline.activeSettings?.engine == .appleSpeech)
    }

    @Test("progress from a superseded run cannot clobber the new run's phase")
    func staleProgressIsIgnored() async throws {
        struct Fractions: Decodable { let old, replacement: Double }
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/logic/restarted-download.json")
        let fractions = try JSONDecoder().decode(Fractions.self, from: Data(contentsOf: file))
        let old = FakeEngine()
        let replacement = FakeEngine(kind: .appleSpeech)
        let gate = PrepareGate()
        replacement.prepareGate = gate
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: old, .appleSpeech: replacement])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(old.prepareCount == 1)
        pipeline.stop()
        var settings = AppSettings.default
        settings.engine = .appleSpeech
        let second = Task { await pipeline.start(settings: settings) }
        #expect(await eventually { replacement.heldPrepares == 1 })

        // Record even a brief switch before the replacement's own report arrives.
        var seen: [EnginePreparationProgress] = []
        pipeline.onEvent = { [weak pipeline] event in
            if case .step = event.kind, case .preparingEngine(let update) = pipeline?.phase {
                seen.append(update)
            }
        }
        let current = EnginePreparationProgress(stage: .downloadingModel, fraction: fractions.replacement, detail: "current")
        old.reportLate(EnginePreparationProgress(stage: .downloadingModel, fraction: fractions.old, detail: "old"))
        replacement.reportLate(current)
        #expect(await eventually { pipeline.phase == .preparingEngine(current) })
        #expect(seen == [current])
        await gate.open()
        await second.value
        #expect(pipeline.phase == .listening)
    }

    @Test("a restart while an abandoned preparation still runs waits for it, then starts: never two models loading at once")
    func abandonedPreparationIsNeverDoubled() async {
        let slow = FakeEngine()
        let gate = PrepareGate()
        slow.prepareGate = gate
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: slow])
        defer { pipeline.stop() }
        let first = Task { await pipeline.start(settings: .default) }
        while slow.prepareCount == 0 { await Task.yield() }
        pipeline.stop()
        let second = Task { await pipeline.start(settings: .default) }
        for _ in 0..<50 { await Task.yield() }
        #expect(slow.prepareCount == 1)

        await gate.open()
        await first.value
        await second.value
        #expect(slow.prepareCount == 2)
        #expect(pipeline.phase == .listening)
    }

    @Test("captions stopped while their model loads: a recording waits that load out, and stops a download rather than wait for it", .timeLimit(.minutes(1)))
    func recordingWaitsOutAbandonedLoad() async {
        let slow = FakeEngine()
        let gate = PrepareGate()
        slow.prepareGate = gate
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: slow])
        defer { pipeline.stop() }
        await pipeline.waitOutAbandonedLoad()
        #expect(slow.downloadCancels == 0)

        let captions = Task { await pipeline.start(settings: .default) }
        while slow.heldPrepares == 0 { await Task.yield() }
        pipeline.stop()
        #expect(!pipeline.mayLoadModels)
        pipeline.beginRecordingTranscription()
        let done = TestSwitch(false)
        let waited = Task {
            await pipeline.waitOutAbandonedLoad()
            done.isOn = true
        }
        for _ in 0..<50 { await Task.yield() }
        #expect(slow.downloadCancels == 1)
        #expect(!done.isOn, "the recording went ahead while the captions' model was still loading")

        await gate.open()
        await waited.value
        #expect(done.isOn)
        await captions.value
        #expect(pipeline.phase == .idle)
        pipeline.endRecordingTranscription()
    }

    @Test("a recording stopped while it waits out the captions' load stops waiting at once", .timeLimit(.minutes(1)))
    func waitOutAbandonedLoadStopsWhenCancelled() async {
        let slow = FakeEngine()
        let gate = PrepareGate()
        slow.prepareGate = gate
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: slow])
        defer { pipeline.stop() }
        let captions = Task { await pipeline.start(settings: .default) }
        while slow.heldPrepares == 0 { await Task.yield() }
        pipeline.stop()
        let done = TestSwitch(false)
        let waited = Task {
            await pipeline.waitOutAbandonedLoad()
            done.isOn = true
        }
        for _ in 0..<20 { await Task.yield() }
        #expect(!done.isOn)
        waited.cancel()
        for _ in 0..<200 where !done.isOn { await Task.yield() }
        #expect(done.isOn, "a stopped recording kept waiting for the captions' model")
        #expect(slow.heldPrepares == 1)

        await gate.open()
        await captions.value
    }

    @Test("switching to the home computer while the phone's model still loads starts at once, and a later phone start still waits for that load", .timeLimit(.minutes(1)))
    func homeServerDoesNotWaitForAPhoneModel() async {
        let slow = FakeEngine()
        let gate = PrepareGate()
        slow.prepareGate = gate
        let home = FakeEngine(kind: .homeServer)
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: slow, .homeServer: home])
        defer { pipeline.stop() }
        let first = Task { await pipeline.start(settings: .default) }
        while slow.prepareCount == 0 { await Task.yield() }
        var homeSettings = AppSettings.default
        homeSettings.engine = .homeServer
        await pipeline.restart(settings: homeSettings)
        #expect(pipeline.phase == .listening)
        #expect(home.prepareCount == 1)

        pipeline.stop()
        let phoneAgain = Task { await pipeline.start(settings: .default) }
        for _ in 0..<50 { await Task.yield() }
        #expect(slow.prepareCount == 1)
        await gate.open()
        await first.value
        await phoneAgain.value
        #expect(slow.prepareCount == 2)
        #expect(pipeline.phase == .listening)
    }

    @Test("two model switches while an abandoned load finishes: the last choice starts, not the one in between", .timeLimit(.minutes(1)))
    func lastModelChoiceWins() async {
        let slow = FakeEngine()
        let gate = PrepareGate()
        slow.prepareGate = gate
        let middle = FakeEngine()
        let last = FakeEngine()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                switch settings.whisperModelVariant {
                case "middle": return middle
                case "last": return last
                default: return slow
                }
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        let first = Task { await pipeline.start(settings: .default) }
        while slow.prepareCount == 0 { await Task.yield() }
        var middleSettings = AppSettings.default
        middleSettings.whisperModelVariant = "middle"
        var lastSettings = AppSettings.default
        lastSettings.whisperModelVariant = "last"
        let second = Task { await pipeline.restart(settings: middleSettings) }
        #expect(await eventually { pipeline.preparationWaiters.count == 1 })
        let third = Task { await pipeline.restart(settings: lastSettings) }
        #expect(await eventually { pipeline.preparationWaiters.count == 2 })
        await gate.open()
        await first.value
        await second.value
        await third.value
        #expect(last.prepareCount == 1)
        #expect(middle.prepareCount == 0)
        #expect(pipeline.phase == .listening)
    }

    @Test("a start waiting on an abandoned download shows that download's progress, not \"loading\" throughout, and then starts", .timeLimit(.minutes(1)))
    func waitingStartShowsTheDownload() async {
        let download = EnginePreparationProgress(stage: .downloadingModel, fraction: 0.4, detail: "large-v3")
        let slow = FakeEngine(progressUpdates: [download])
        let gate = PrepareGate()
        slow.prepareGate = gate
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: slow])
        defer { pipeline.stop() }
        let slowness = PrepareGate()
        pipeline.slowLoadWait = { await slowness.wait() }
        var seenWhileWaiting: PipelinePhase?
        slow.duringPrepare = { if seenWhileWaiting == nil { seenWhileWaiting = pipeline.phase } }
        let first = Task { await pipeline.start(settings: .default) }
        while slow.prepareCount == 0 { await Task.yield() }
        pipeline.stop()
        let second = Task { await pipeline.start(settings: .default) }
        for _ in 0..<50 { await Task.yield() }
        #expect(pipeline.phase == .preparingEngine(EnginePreparationProgress(stage: .loadingModel)))

        await gate.open()
        await first.value
        await second.value
        await slowness.open()
        #expect(seenWhileWaiting == .preparingEngine(download))
        #expect(slow.prepareCount == 2)
        #expect(pipeline.phase == .listening)
    }

    @Test("choosing another model while one downloads stops that download instead of waiting it out", .timeLimit(.minutes(1)))
    func modelSwitchStopsAbandonedDownload() async {
        let downloading = EnginePreparationProgress(stage: .downloadingModel, fraction: 0.2, detail: "big")
        let big = FakeEngine(progressUpdates: [downloading])
        let rest = PrepareGate()
        big.afterProgressGate = rest
        let small = FakeEngine()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.whisperModelVariant == "big" ? big : small },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        var bigSettings = AppSettings.default
        bigSettings.whisperModelVariant = "big"
        var smallSettings = AppSettings.default
        smallSettings.whisperModelVariant = "small"

        let first = Task { await pipeline.start(settings: bigSettings) }
        while pipeline.phase != .preparingEngine(downloading) { await Task.yield() }
        await pipeline.restart(settings: smallSettings)
        await first.value
        #expect(big.downloadCancels == 1)
        #expect(small.prepareCount == 1)
        #expect(pipeline.phase == .listening)
    }

    @Test("a restart on the same model while it downloads waits for that download and leaves it going", .timeLimit(.minutes(1)))
    func sameModelRestartKeepsDownload() async {
        let downloading = EnginePreparationProgress(stage: .downloadingModel, fraction: 0.2, detail: "big")
        let big = FakeEngine(progressUpdates: [downloading])
        let rest = PrepareGate()
        big.afterProgressGate = rest
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: big])
        defer { pipeline.stop() }

        let first = Task { await pipeline.start(settings: .default) }
        while pipeline.phase != .preparingEngine(downloading) { await Task.yield() }
        let second = Task { await pipeline.restart(settings: .default) }
        for _ in 0..<50 { await Task.yield() }
        #expect(big.downloadCancels == 0)
        await rest.open()
        await first.value
        await second.value
        #expect(big.downloadCancels == 0)
        #expect(pipeline.phase == .listening)
    }

    @Test("two model switches while an abandoned download shows its progress: the last choice still starts", .timeLimit(.minutes(1)))
    func lastModelChoiceWinsWhileDownloadShows() async {
        let slow = FakeEngine(progressUpdates: [
            EnginePreparationProgress(stage: .downloadingModel, fraction: 0.4, detail: "large-v3"),
            EnginePreparationProgress(stage: .loadingModel, detail: "large-v3", isFirstTime: true),
        ])
        let gate = PrepareGate()
        slow.prepareGate = gate
        let middle = FakeEngine()
        let last = FakeEngine()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                switch settings.whisperModelVariant {
                case "middle": return middle
                case "last": return last
                default: return slow
                }
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        let first = Task { await pipeline.start(settings: .default) }
        while slow.prepareCount == 0 { await Task.yield() }
        var middleSettings = AppSettings.default
        middleSettings.whisperModelVariant = "middle"
        var lastSettings = AppSettings.default
        lastSettings.whisperModelVariant = "last"
        let second = Task { await pipeline.restart(settings: middleSettings) }
        #expect(await eventually { pipeline.preparationWaiters.count == 1 })
        let third = Task { await pipeline.restart(settings: lastSettings) }
        #expect(await eventually { pipeline.preparationWaiters.count == 2 })
        await gate.open()
        await first.value
        await second.value
        await third.value
        #expect(last.prepareCount == 1)
        #expect(middle.prepareCount == 0)
        #expect(pipeline.phase == .listening)
    }

    @Test("a start waiting on an abandoned load says the model is loading, and a stop meanwhile is kept")
    func waitingStartShowsAndCanBeStopped() async {
        let slow = FakeEngine()
        let gate = PrepareGate()
        slow.prepareGate = gate
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: slow])
        defer { pipeline.stop() }
        let slowness = PrepareGate()
        pipeline.slowLoadWait = { await slowness.wait() }
        let first = Task { await pipeline.start(settings: .default) }
        while slow.prepareCount == 0 { await Task.yield() }
        pipeline.stop()
        let second = Task { await pipeline.start(settings: .default) }
        for _ in 0..<50 { await Task.yield() }
        #expect(pipeline.phase == .preparingEngine(EnginePreparationProgress(stage: .loadingModel)))
        pipeline.stop()
        #expect(pipeline.phase == .idle)

        await gate.open()
        await first.value
        await second.value
        await slowness.open()
        #expect(slow.prepareCount == 1)
        #expect(pipeline.phase == .idle)
    }

    @Test("a start that waits long on an earlier load says it can take minutes too", .timeLimit(.minutes(1)))
    func longWaitOnAnEarlierLoadSaysSo() async {
        let slow = FakeEngine()
        let gate = PrepareGate()
        slow.prepareGate = gate
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: slow])
        defer { pipeline.stop() }
        let slowness = PrepareGate()
        pipeline.slowLoadWait = { await slowness.wait() }
        let first = Task { await pipeline.start(settings: .default) }
        while slow.prepareCount == 0 { await Task.yield() }
        pipeline.stop()
        let second = Task { await pipeline.start(settings: .default) }
        #expect(await eventually { pipeline.phase == .preparingEngine(EnginePreparationProgress(stage: .loadingModel)) })
        await slowness.open()
        #expect(await eventually { pipeline.phase == .preparingEngine(EnginePreparationProgress(stage: .loadingModel, isTakingLong: true)) })

        await gate.open()
        await first.value
        await second.value
        #expect(pipeline.phase == .listening)
    }

    @Test("a load that runs long without being a first set-up says it can take minutes, not \"just a moment\"", .timeLimit(.minutes(1)))
    func longLoadSaysSo() async {
        let loading = EnginePreparationProgress(stage: .loadingModel, detail: "large-v3")
        let engine = FakeEngine(progressUpdates: [loading])
        let gate = PrepareGate()
        engine.afterProgressGate = gate
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        let slowness = PrepareGate()
        pipeline.slowLoadWait = { await slowness.wait() }
        let start = Task { await pipeline.start(settings: .default) }
        #expect(await eventually { pipeline.phase == .preparingEngine(loading) })
        await slowness.open()
        var long = loading
        long.isTakingLong = true
        #expect(await eventually { pipeline.phase == .preparingEngine(long) })
        await gate.open()
        await start.value
        #expect(pipeline.phase == .listening)
    }

    @Test("a quick load, a download or a first set-up keeps its own wording")
    func quickLoadKeepsItsWording() async {
        let firstTime = EnginePreparationProgress(stage: .loadingModel, detail: "large-v3", isFirstTime: true)
        let engine = FakeEngine(progressUpdates: [firstTime])
        let gate = PrepareGate()
        engine.afterProgressGate = gate
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        pipeline.slowLoadWait = { try? await Task.sleep(for: .milliseconds(50)) }
        let start = Task { await pipeline.start(settings: .default) }
        #expect(await eventually { pipeline.phase == .preparingEngine(firstTime) })
        try? await Task.sleep(for: .milliseconds(200))
        #expect(pipeline.phase == .preparingEngine(firstTime))
        await gate.open()
        await start.value

        pipeline.stop()
        let quick = FakeEngine(progressUpdates: [EnginePreparationProgress(stage: .loadingModel, detail: "base")])
        let (fast, _, _) = makePipeline(engines: [.whisperKit: quick])
        defer { fast.stop() }
        fast.slowLoadWait = { try? await Task.sleep(for: .milliseconds(50)) }
        await fast.start(settings: .default)
        try? await Task.sleep(for: .milliseconds(150))
        #expect(fast.phase == .listening)
    }
}

@Suite("CaptionPipeline retry only after a failure")
@MainActor
struct CaptionPipelineRetryGuardTests {
    @Test("a retry asked for while starting or listening is ignored, so nothing prepares twice")
    func retryIgnoredUnlessFailed() async {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        var phaseWhenAsked: PipelinePhase?
        engine.duringPrepare = {
            phaseWhenAsked = pipeline.phase
            Task { await pipeline.retry() }
        }
        await pipeline.start(settings: .default)
        try? await Task.sleep(for: .milliseconds(150))
        #expect(phaseWhenAsked?.isTransitioning == true)
        #expect(pipeline.phase.isListening)
        #expect(engine.prepareCount == 1)

        await pipeline.retry()
        #expect(engine.prepareCount == 1)
        #expect(pipeline.phase.isListening)
    }
}
