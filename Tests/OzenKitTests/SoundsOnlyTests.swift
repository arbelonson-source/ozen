import Testing
@testable import OzenKit
import Foundation

private let pushed = [Float](repeating: 0.1, count: 1_024)

@MainActor
private func makeSoundsPipeline(
    built: BuiltEngines = BuiltEngines(),
    detector: FakeSoundDetector = FakeSoundDetector(),
    audio: FakeAudioCapturer = FakeAudioCapturer(),
    audioWatchdog: AudioStallWatchdog = .disabled,
    now: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }
) -> CaptionPipeline {
    CaptionPipeline(
        audio: audio,
        engineFactory: { settings in
            let engine = FakeEngine(kind: settings.engine)
            built.add(engine)
            return engine
        },
        embedder: FakeEmbedder(),
        soundDetector: detector,
        recovery: .disabled,
        audioWatchdog: audioWatchdog,
        now: now
    )
}

private final class WatchSteps: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [(seconds: TimeInterval, stallsSoFar: Int)] = []
    var values: [(seconds: TimeInterval, stallsSoFar: Int)] { lock.withLock { list } }
    func add(_ seconds: TimeInterval, _ stalls: Int) { lock.withLock { list.append((seconds, stalls)) } }
}

private final class WaitLog: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [TimeInterval] = []
    var values: [TimeInterval] { lock.withLock { list } }
    func add(_ value: TimeInterval) { lock.withLock { list.append(value) } }
}

@Suite("Sound alerts only")
@MainActor
struct SoundsOnlyTests {
    @Test("An explicit sounds-only tap takes over a held caption load and respects Stop", arguments: [true, false], [true, false])
    func manualSoundsTapDuringHeldCaptionLoad(loadFails: Bool, stop: Bool) async throws {
        let engine = FakeEngine(availability: loadFails ? .unavailable(.modelLoadFailed, "load failed") : .available)
        let gate = PrepareGate()
        engine.prepareGate = gate
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine], soundDetector: detector)
        defer { pipeline.stop() }
        audio.requiresPreparedSession = true
        var settings = AppSettings.default
        settings.engine = .whisperKit
        let starting = Task { await pipeline.start(settings: settings) }
        #expect(await eventually { engine.heldPrepares == 1 && pipeline.phase.isTransitioning })
        #expect(!audio.isCapturing && !pipeline.isListeningForSoundsOnly && pipeline.soundsOnlyStarts == 0)

        await pipeline.listenForSoundsOnly(settings: settings)
        #expect(engine.heldPrepares == 1)
        #expect(pipeline.phase == .idle && pipeline.soundsOnlyChosen && pipeline.isListeningForSoundsOnly)
        #expect(audio.isCapturing && pipeline.soundsOnlyStarts == 1)
        if stop { pipeline.stop() }
        await gate.open()
        await starting.value

        #expect(pipeline.phase == .idle && !pipeline.isRecoveringByItself)
        #expect(engine.streamsStarted == 0)
        #expect(pipeline.soundsOnlyStarts == 1)
        #expect(audio.endSessionWhileCapturing == 0)
        if stop {
            #expect(!pipeline.soundsOnlyChosen && !pipeline.isListeningForSoundsOnly && !audio.isCapturing)
        } else {
            try await checkManualSoundCapture(pipeline, audio, detector)
        }
    }

    @Test("A terminal caption failure leaves capture off until an explicit sounds-only tap")
    func manualSoundsTapAfterTerminalCaptionFailure() async throws {
        let cloud = FakeEngine(kind: .cloud, availability: .unavailable(.cloudKeyNeeded, "key refused"))
        let phone = FakeEngine()
        phone.pendingDownload = 800
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(engines: [.cloud: cloud, .whisperKit: phone], soundDetector: detector)
        defer { pipeline.stop() }
        audio.requiresPreparedSession = true
        var settings = AppSettings.default
        settings.engine = .cloud
        await pipeline.start(settings: settings)
        try #require(await eventually { phone.pendingDownloadChecks > 0 && !pipeline.isRecoveringByItself })
        try #require(pipeline.phase.failure?.engineUnavailability?.kind == .cloudKeyNeeded)
        try #require(!audio.calls.contains("startCapture") && !pipeline.isListeningForSoundsOnly)
        #expect(!pipeline.soundsOnlyChosen && pipeline.soundsOnlyStarts == 0)

        await pipeline.listenForSoundsOnly(settings: settings)
        #expect(pipeline.phase == .idle && !pipeline.isRecoveringByItself)
        #expect(cloud.prepareCount == 1 && phone.prepareCount == 0)
        try await checkManualSoundCapture(pipeline, audio, detector)
    }

    private func checkManualSoundCapture(
        _ pipeline: CaptionPipeline, _ audio: FakeAudioCapturer, _ detector: FakeSoundDetector
    ) async throws {
        try #require(pipeline.soundsOnlyChosen && pipeline.isListeningForSoundsOnly && audio.isCapturing)
        #expect(pipeline.soundsOnlyStarts == 1 && pipeline.stats.soundDetectionRunning)
        audio.push(pushed)
        try #require(await eventually { detector.chunksSeen == 1 })
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.9, timestamp: 100))
        #expect(await eventually { pipeline.soundAlerts.map(\.event.identifier) == ["smoke_detector"] })
    }

    @Test("from listening: the engine is let go, sounds keep running and a smoke alarm still raises the alert")
    func fromListening() async {
        let built = BuiltEngines()
        let detector = FakeSoundDetector()
        let audio = FakeAudioCapturer()
        let pipeline = makeSoundsPipeline(built: built, detector: detector, audio: audio)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(built.aliveCount == 1)

        await pipeline.listenForSoundsOnly()
        #expect(await eventually { built.aliveCount == 0 })
        #expect(pipeline.isListeningForSoundsOnly)
        #expect(pipeline.stats.soundDetectionRunning)
        #expect(!pipeline.phase.isListening)

        audio.push(pushed)
        #expect(await eventually { detector.chunksSeen == 1 })
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.9, timestamp: 100))
        #expect(await eventually { pipeline.soundAlerts.count == 1 })
        #expect(pipeline.soundAlerts.first?.event.identifier == "smoke_detector")
    }

    @Test("the phone saying a phrase while sounds alone listen leaves the session and the capture running")
    func speakingKeepsTheSessionForSoundsOnly() async {
        let audio = FakeAudioCapturer()
        let pipeline = makeSoundsPipeline(audio: audio)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        await pipeline.listenForSoundsOnly()
        #expect(pipeline.isListeningForSoundsOnly)
        let before = audio.endSessionCalls

        pipeline.releaseSessionAfterSpeaking()
        #expect(audio.endSessionCalls == before)
        #expect(audio.isCapturing)
        #expect(pipeline.isListeningForSoundsOnly)
    }

    @Test("a phrase gives audio back after sound alerts are switched off")
    func speakingAfterSoundsOnlyDisabled() async throws {
        let audio = FakeAudioCapturer()
        let pipeline = makeSoundsPipeline(audio: audio)
        defer { pipeline.stop() }
        await pipeline.listenForSoundsOnly()
        try #require(pipeline.isListeningForSoundsOnly)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        #expect(pipeline.soundsOnlyChosen)
        #expect(!audio.isCapturing)
        let before = audio.endSessionCalls
        pipeline.releaseSessionAfterSpeaking()
        #expect(audio.endSessionCalls == before + 1)
    }

    @Test("the same from a start that never ran captions, and while the sounds-only run is still opening")
    func speakingKeepsTheSessionFromIdleAndWhileOpening() async {
        let idleAudio = FakeAudioCapturer()
        let idle = makeSoundsPipeline(audio: idleAudio)
        defer { idle.stop() }
        await idle.listenForSoundsOnly()
        #expect(idle.isListeningForSoundsOnly)
        let before = idleAudio.endSessionCalls
        idle.releaseSessionAfterSpeaking()
        #expect(idleAudio.endSessionCalls == before)
        #expect(idleAudio.isCapturing)

        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        audio.holdPrepare = true
        let opening = makeSoundsPipeline(audio: audio)
        defer { opening.stop() }
        let starting = Task { await opening.listenForSoundsOnly() }
        #expect(await eventually { audio.isHoldingPrepare })
        let openingBefore = audio.endSessionCalls
        opening.releaseSessionAfterSpeaking()
        #expect(audio.endSessionCalls == openingBefore)
        audio.releasePrepare()
        await starting.value
        #expect(opening.isListeningForSoundsOnly)
    }

    @Test("sound alerts alone say when the picked microphone drops, and clear when it returns")
    func pickedMicrophoneDropIsShown() async {
        let builtIn = AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic)
        let lapel = AudioInputDescriptor(uid: "usb-lav", portName: "USB Lavalier", portType: .usb)
        let audio = FakeAudioCapturer()
        audio.availableInputs = [builtIn, lapel]
        let pipeline = makeSoundsPipeline(audio: audio)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.preferredInputUID = "usb-lav"
        await pipeline.start(settings: settings)
        pipeline.stop()
        await pipeline.listenForSoundsOnly()
        #expect(pipeline.isListeningForSoundsOnly)
        #expect(pipeline.phase == .idle)
        #expect(pipeline.selectedInputUID == "usb-lav")
        #expect(pipeline.microphoneDrop.lost == nil)

        audio.selectedInputUID = "builtin"
        audio.simulateRouteChange(inputs: [builtIn])
        #expect(pipeline.microphoneDrop.lost == lapel)
        #expect(pipeline.microphoneDrop.title?.contains("USB Lavalier") == true)

        audio.selectedInputUID = "usb-lav"
        audio.simulateRouteChange(inputs: [builtIn, lapel])
        #expect(pipeline.microphoneDrop.lost == nil)
    }

    @Test("from paused and from idle likewise")
    func fromPausedAndIdle() async {
        for pauseFirst in [true, false] {
            let built = BuiltEngines()
            let detector = FakeSoundDetector()
            let pipeline = makeSoundsPipeline(built: built, detector: detector)
            defer { pipeline.stop() }
            await pipeline.start(settings: .default)
            if pauseFirst { pipeline.pause(releasingAudio: true) } else { pipeline.stop() }

            await pipeline.listenForSoundsOnly()
            #expect(await eventually { built.aliveCount == 0 }, Comment(rawValue: "paused \(pauseFirst)"))
            #expect(pipeline.isListeningForSoundsOnly)
            detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.9, timestamp: 100))
            #expect(await eventually { pipeline.soundAlerts.count == 1 }, Comment(rawValue: "paused \(pauseFirst)"))
        }
    }

    @Test("while captions load, the start is stopped for sounds alone and the loaded model is let go", .timeLimit(.minutes(1)))
    func whileCaptionsLoad() async {
        let gate = PrepareGate()
        let built = BuiltEngines()
        let detector = FakeSoundDetector()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                let engine = FakeEngine(kind: settings.engine)
                engine.prepareGate = gate
                built.add(engine)
                return engine
            },
            embedder: FakeEmbedder(),
            soundDetector: detector,
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        let starting = Task { await pipeline.start(settings: .default) }
        #expect(await eventually { if case .preparingEngine = pipeline.phase { true } else { false } })

        await pipeline.listenForSoundsOnly()
        #expect(pipeline.phase == .idle)
        #expect(pipeline.soundsOnlyChosen)
        #expect(pipeline.isListeningForSoundsOnly)
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.9, timestamp: 100))
        #expect(await eventually { pipeline.soundAlerts.count == 1 })

        await gate.open()
        await starting.value
        #expect(await eventually { built.aliveCount == 0 })
        #expect(pipeline.isListeningForSoundsOnly)
        #expect(pipeline.phase == .idle)
    }

    @Test("after a failure the button listens for sounds alone, also when it was pressed during a call", .timeLimit(.minutes(1)))
    func afterAFailure() async {
        for duringCall in [false, true] {
            let detector = FakeSoundDetector()
            let pipeline = CaptionPipeline(
                audio: FakeAudioCapturer(),
                engineFactory: { FakeEngine(kind: $0.engine, availability: .unavailable(.modelLoadFailed, "test")) },
                embedder: FakeEmbedder(),
                soundDetector: detector,
                recovery: .disabled,
                audioWatchdog: .disabled
            )
            defer { pipeline.stop() }
            await pipeline.start(settings: .default)
            #expect(pipeline.phase.failure != nil)
            if duringCall { pipeline.systemInterruptionChanged(active: true) }

            await pipeline.listenForSoundsOnly()
            if duringCall {
                #expect(!pipeline.isListeningForSoundsOnly)
                pipeline.systemInterruptionChanged(active: false)
            }
            #expect(await eventually { pipeline.soundsOnlyChosen && pipeline.isListeningForSoundsOnly }, "during a call: \(duringCall)")
            #expect(pipeline.phase == .idle)
        }
    }

    @Test("during a call nothing starts, and the sounds come back when the call ends")
    func duringACall() async {
        let pipeline = makeSoundsPipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.systemInterruptionChanged(active: true)
        await pipeline.listenForSoundsOnly()
        #expect(!pipeline.isListeningForSoundsOnly)
        #expect(pipeline.phase.isListening)

        pipeline.systemInterruptionChanged(active: false)
        await pipeline.listenForSoundsOnly()
        #expect(pipeline.isListeningForSoundsOnly)

        pipeline.systemInterruptionChanged(active: true)
        #expect(!pipeline.isListeningForSoundsOnly)
        pipeline.systemInterruptionChanged(active: false)
        #expect(await eventually { pipeline.isListeningForSoundsOnly })
    }

    @Test("sounds-only asked for during a call starts when the call ends")
    func askedDuringACall() async {
        let pipeline = makeSoundsPipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.systemInterruptionChanged(active: true)
        await pipeline.listenForSoundsOnly()
        #expect(!pipeline.isListeningForSoundsOnly)
        pipeline.systemInterruptionChanged(active: false)
        #expect(await eventually { pipeline.isListeningForSoundsOnly })
    }

    @Test("Turning off alerts during a call cancels the night request even if alerts come back", arguments: [false, true])
    func askedDuringACallThenAlertsOff(reenable: Bool) async {
        let pipeline = makeSoundsPipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.systemInterruptionChanged(active: true)
        await pipeline.listenForSoundsOnly()
        #expect(pipeline.soundsOnlyWaitsForCall)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        #expect(!pipeline.soundsOnlyWaitsForCall)
        if reenable { pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true)) }
        pipeline.systemInterruptionChanged(active: false)
        #expect(!(await eventually(within: .milliseconds(500)) { pipeline.isListeningForSoundsOnly }))
        #expect(pipeline.phase.isListening)
        if reenable {
            // A recording does not answer a canceled request from Settings.
            await pipeline.listenForSoundsOnly(forRecording: true)
            #expect(pipeline.isListeningForSoundsOnly)
            #expect(pipeline.soundsOnlyStarts == 0)
        }
    }

    @Test("captions stopped during the call: nothing starts when it ends")
    func askedDuringACallThenStopped() async {
        let pipeline = makeSoundsPipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.systemInterruptionChanged(active: true)
        await pipeline.listenForSoundsOnly()
        pipeline.stop()
        pipeline.systemInterruptionChanged(active: false)
        #expect(!(await eventually(within: .milliseconds(500)) { pipeline.isListeningForSoundsOnly }))
    }

    @Test("a Stop pressed just as the call ends keeps sound alerts off, when they were asked for during the call")
    func stopAsTheCallEndsAfterAsking() async {
        let pipeline = makeSoundsPipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.systemInterruptionChanged(active: true)
        await pipeline.listenForSoundsOnly()
        pipeline.systemInterruptionChanged(active: false)
        pipeline.stop()
        #expect(!(await eventually(within: .milliseconds(500)) { pipeline.isListeningForSoundsOnly }))
    }

    @Test("a Stop pressed just as the call ends keeps sound alerts off, when the call had paused them")
    func stopAsTheCallEndsAfterPause() async {
        let pipeline = makeSoundsPipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        await pipeline.listenForSoundsOnly()
        pipeline.systemInterruptionChanged(active: true)
        pipeline.systemInterruptionChanged(active: false)
        pipeline.stop()
        #expect(!(await eventually(within: .milliseconds(500)) { pipeline.isListeningForSoundsOnly }))
    }

    @Test("starting or resuming afterwards brings captions back with the sounds stopped first")
    func captionsComeBack() async {
        let built = BuiltEngines()
        let pipeline = makeSoundsPipeline(built: built)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        await pipeline.listenForSoundsOnly()
        await pipeline.resume(settings: .default)
        #expect(pipeline.phase.isListening)
        #expect(!pipeline.isListeningForSoundsOnly)
        #expect(await eventually { built.aliveCount == 1 })

        pipeline.stop()
        await pipeline.listenForSoundsOnly()
        await pipeline.start(settings: .default)
        #expect(pipeline.phase.isListening)
        #expect(!pipeline.isListeningForSoundsOnly)
    }

    @Test("stopping ends the sounds too")
    func stopEndsSounds() async {
        let pipeline = makeSoundsPipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        await pipeline.listenForSoundsOnly()
        pipeline.stop()
        #expect(!pipeline.isListeningForSoundsOnly)
        #expect(!pipeline.stats.soundDetectionRunning)
    }

    @Test("a memory warning leaves the sounds running")
    func memoryWarning() async {
        let pipeline = makeSoundsPipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        await pipeline.listenForSoundsOnly()
        pipeline.handleMemoryWarning(footprintBytes: 300_000_000)
        #expect(pipeline.isListeningForSoundsOnly)
        #expect(pipeline.stats.soundDetectionRunning)
    }

    @Test("with sound alerts off, nothing changes")
    func alertsOff() async {
        let pipeline = makeSoundsPipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        await pipeline.listenForSoundsOnly()
        #expect(pipeline.phase.isListening)
        #expect(!pipeline.isListeningForSoundsOnly)
    }

    @Test("a microphone that can't be had leaves sounds-only off, not chosen with nothing listening")
    func failedStartIsNotChosen() async {
        for failure in ["permission", "session", "capture"] {
            let audio = FakeAudioCapturer()
            audio.requiresPreparedSession = true
            switch failure {
            case "permission": audio.permissionAnswer = .denied
            case "session": audio.prepareError = NSError(domain: "AVAudioSession", code: 561_017_449)
            default: audio.startError = NSError(domain: "FakeAudio", code: 3)
            }
            let pipeline = makeSoundsPipeline(audio: audio)
            defer { pipeline.stop() }
            await pipeline.listenForSoundsOnly()
            #expect(!pipeline.isListeningForSoundsOnly, Comment(rawValue: failure))
            #expect(!pipeline.soundsOnlyChosen, Comment(rawValue: failure))
            #expect(!BatteryAdvisor.watches(pipeline.phase, soundsOnly: pipeline.soundsOnlyChosen), Comment(rawValue: failure))
        }
    }

    @Test("a session set up for sounds-only after it was given up with Stop is handed back")
    func stoppedDuringSetupReleasesTheSession() async {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        audio.holdPrepare = true
        let pipeline = makeSoundsPipeline(audio: audio)
        defer { pipeline.stop() }
        let starting = Task { await pipeline.listenForSoundsOnly() }
        #expect(await eventually { audio.isHoldingPrepare })
        pipeline.stop()
        let releasedBefore = audio.endSessionCalls
        audio.releasePrepare()
        await starting.value
        #expect(!pipeline.isListeningForSoundsOnly)
        #expect(audio.endSessionCalls == releasedBefore + 1)
    }

    @Test("a microphone lost during sounds-only is started again after a wait, and a second loss soon after is too", .timeLimit(.minutes(1)))
    func captureLostRestartsOnce() async {
        for fromCaptions in [false, true] {
            let clock = TestClock()
            let audio = FakeAudioCapturer()
            let pipeline = makeSoundsPipeline(audio: audio, now: { clock.now })
            defer { pipeline.stop() }
            pipeline.soundsOnlyRetryWait = { _ in }
            if fromCaptions { await pipeline.start(settings: .default) }
            await pipeline.listenForSoundsOnly()
            #expect(pipeline.isListeningForSoundsOnly, Comment(rawValue: "from captions \(fromCaptions)"))
            let starts = audio.calls.filter { $0 == "startCapture" }.count

            audio.onCaptureLost?()
            #expect(pipeline.stats.audioStalls == 1, Comment(rawValue: "from captions \(fromCaptions)"))
            #expect(await eventually { audio.calls.filter { $0 == "startCapture" }.count == starts + 1 && pipeline.isListeningForSoundsOnly },
                    Comment(rawValue: "from captions \(fromCaptions)"))
            #expect(pipeline.stats.soundDetectionRunning)

            clock.advance(5)
            audio.onCaptureLost?()
            #expect(await eventually { audio.calls.filter { $0 == "startCapture" }.count == starts + 2 && pipeline.isListeningForSoundsOnly },
                    Comment(rawValue: "from captions \(fromCaptions)"))
            #expect(pipeline.soundsOnlyChosen)
            #expect(!pipeline.soundsOnlyStoppedByItself)
        }
    }

    @Test("sounds-only counts as listening for the battery watch")
    func batteryWatch() {
        #expect(BatteryAdvisor.watches(.paused, soundsOnly: true))
        #expect(BatteryAdvisor.watches(.idle, soundsOnly: true))
        #expect(!BatteryAdvisor.watches(.paused))
    }

    @Test("a microphone that goes silent in sounds-only is started again and counted, like a lost capture", .timeLimit(.minutes(1)))
    func silentMicrophoneIsRestarted() async {
        let audio = FakeAudioCapturer()
        let pipeline = makeSoundsPipeline(audio: audio, audioWatchdog: AudioStallWatchdog(stallSeconds: 0.5), now: { 1_000 })
        defer { pipeline.stop() }
        pipeline.soundsOnlyWatchSleep = { _ in try? await Task.sleep(for: .milliseconds(2)) }
        await pipeline.start(settings: .default)
        await pipeline.listenForSoundsOnly()
        #expect(pipeline.isListeningForSoundsOnly)
        let before = audio.calls.filter { $0 == "startCapture" }.count

        #expect(await eventually { pipeline.stats.audioStalls == 1 })
        #expect(await eventually { audio.calls.filter { $0 == "startCapture" }.count == before + 1 })
        #expect(await eventually { pipeline.isListeningForSoundsOnly })
    }

    @Test("sounds-only checks the microphone every 2 seconds, and a dead one is still noticed at the same 6 second limit", .timeLimit(.minutes(1)))
    func watchChecksSlowlyButNoticesInTime() async {
        let audio = FakeAudioCapturer()
        let pipeline = makeSoundsPipeline(audio: audio, audioWatchdog: AudioStallWatchdog(stallSeconds: 6), now: { 1_000 })
        defer { pipeline.stop() }
        let steps = WatchSteps()
        pipeline.soundsOnlyWatchSleep = { [weak pipeline] seconds in
            let stalls = await MainActor.run { pipeline?.stats.audioStalls ?? 0 }
            steps.add(seconds, stalls)
            try? await Task.sleep(for: .milliseconds(2))
        }
        await pipeline.start(settings: .default)
        await pipeline.listenForSoundsOnly()

        #expect(await eventually { pipeline.stats.audioStalls == 1 })
        let beforeStall = steps.values.filter { $0.stallsSoFar == 0 }
        #expect(beforeStall.allSatisfy { $0.seconds == 2 })
        let noticedAfter = beforeStall.reduce(0) { $0 + $1.seconds }
        #expect(noticedAfter >= 6)
        #expect(noticedAfter <= 6 + 2)
    }

    private func waitingForRoom(
        audio: FakeAudioCapturer,
        detector: FakeSoundDetector,
        watchdog: AudioStallWatchdog = .disabled
    ) -> CaptionPipeline {
        let engine = FakeEngine()
        engine.pendingDownload = 626
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder(), soundDetector: detector,
            audioWatchdog: watchdog, network: FakeNetworkMonitor(.wifi),
            availableStorageBytes: { 300_000_000 }, now: { 1_000 }
        )
        pipeline.soundsOnlyRetryWait = { _ in }
        return pipeline
    }

    @Test("a stalled microphone while waiting for room is retried and eventually reported", .timeLimit(.minutes(1)))
    func automaticSoundRetries() async throws {
        let audio = FakeAudioCapturer()
        let pipeline = waitingForRoom(audio: audio, detector: FakeSoundDetector(), watchdog: AudioStallWatchdog(stallSeconds: 0.5))
        defer { pipeline.stop() }
        let ticks = ManualTicks()
        pipeline.soundsOnlyWatchSleep = { await ticks.sleep($0) }
        await pipeline.start(settings: .default)
        let waiting = pipeline.phase
        try #require(waiting.failure?.engineUnavailability?.kind == .notEnoughStorage)
        try #require(pipeline.isListeningForSoundsOnly)
        let starts = audio.calls.filter { $0 == "startCapture" }.count

        try await Self.exhaustSoundRetries(pipeline, ticks: ticks)
        #expect(audio.calls.filter { $0 == "startCapture" }.count == starts + CaptionPipeline.soundsOnlyRetrySeconds.count)
        #expect(pipeline.phase == waiting)
    }

    @Test("a lost microphone returns during a storage wait and a stale loss cannot close it", .timeLimit(.minutes(1)))
    func automaticSoundCaptureLost() async throws {
        let audio = FakeAudioCapturer()
        let detector = FakeSoundDetector()
        let pipeline = waitingForRoom(audio: audio, detector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let waiting = pipeline.phase
        try #require(waiting.failure?.engineUnavailability?.kind == .notEnoughStorage)
        try #require(pipeline.isListeningForSoundsOnly)
        let lost = try #require(audio.onCaptureLost)
        let starts = audio.calls.filter { $0 == "startCapture" }.count

        lost()
        #expect(!pipeline.isListeningForSoundsOnly)
        await Self.retriesSettled(pipeline)
        #expect(audio.calls.filter { $0 == "startCapture" }.count == starts + 1)
        lost()
        #expect(!pipeline.soundsOnlyChosen)
        #expect(pipeline.phase == waiting)
        #expect(pipeline.isListeningForSoundsOnly)
        audio.push(pushed)
        #expect(await eventually { detector.chunksSeen == 1 })
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.9, timestamp: 100))
        #expect(await eventually { pipeline.soundAlerts.count == 1 })
    }

    @Test("silences that keep coming end sounds-only after the backed-off retries, so the screen stops saying it is on", .timeLimit(.minutes(1)))
    func keptSilenceEndsIt() async throws {
        let audio = FakeAudioCapturer()
        let pipeline = makeSoundsPipeline(audio: audio, audioWatchdog: AudioStallWatchdog(stallSeconds: 0.5), now: { 1_000 })
        defer { pipeline.stop() }
        pipeline.soundsOnlyRetryWait = { _ in }
        let ticks = ManualTicks()
        pipeline.soundsOnlyWatchSleep = { await ticks.sleep($0) }
        await pipeline.start(settings: .default)
        await pipeline.listenForSoundsOnly()
        try await Self.exhaustSoundRetries(pipeline, ticks: ticks)
    }

    private static func exhaustSoundRetries(_ pipeline: CaptionPipeline, ticks: ManualTicks) async throws {
        for stall in 1...CaptionPipeline.soundsOnlyRetrySeconds.count + 1 {
            try #require(pipeline.isListeningForSoundsOnly, Comment(rawValue: "before stall \(stall)"))
            while pipeline.stats.audioStalls < stall {
                try #require(await eventually { ticks.sleepers == 1 })
                ticks.releaseOldest()
                try #require(await eventually { ticks.sleepers == 1 || pipeline.stats.audioStalls == stall })
            }
            await Self.retriesSettled(pipeline)
        }
        #expect(pipeline.stats.audioStalls == CaptionPipeline.soundsOnlyRetrySeconds.count + 1)
        #expect(pipeline.soundsOnlyStoppedByItself)
        #expect(!pipeline.soundsOnlyChosen)
        #expect(!pipeline.isListeningForSoundsOnly)
    }

    @Test("sound alerts turned back on after the retry found them off start listening again", .timeLimit(.minutes(1)))
    func reenabledAlertsListenAgain() async {
        let audio = FakeAudioCapturer()
        let pipeline = makeSoundsPipeline(audio: audio)
        defer { pipeline.stop() }
        pipeline.soundsOnlyRetryWait = { _ in }
        await pipeline.listenForSoundsOnly()
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        audio.onCaptureLost?()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(!pipeline.isListeningForSoundsOnly)
        #expect(pipeline.soundsOnlyChosen)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        #expect(await eventually { pipeline.isListeningForSoundsOnly })
    }

    @Test("sound alerts switched off while the microphone is still being opened never open it", .timeLimit(.minutes(1)))
    func offWhileOpeningNeverOpens() async {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        audio.holdPrepare = true
        let pipeline = makeSoundsPipeline(audio: audio)
        defer { pipeline.stop() }
        let opening = Task { await pipeline.listenForSoundsOnly() }
        #expect(await eventually { audio.isHoldingPrepare })
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        audio.releasePrepare()
        await opening.value
        #expect(audio.calls.filter { $0 == "startCapture" }.count == 1)
        #expect(!pipeline.isListeningForSoundsOnly)
        #expect(!pipeline.soundsOnlyShown)
    }

    @Test("sound alerts switched on while the microphone is still being opened do not open it a second time", .timeLimit(.minutes(1)))
    func onWhileOpeningDoesNotOpenTwice() async {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        audio.holdPrepare = true
        let pipeline = makeSoundsPipeline(audio: audio)
        defer { pipeline.stop() }
        let opening = Task { await pipeline.listenForSoundsOnly() }
        #expect(await eventually { audio.isHoldingPrepare })
        audio.holdPrepare = false
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        try? await Task.sleep(for: .milliseconds(300))
        audio.holdPrepare = true
        audio.releasePrepare()
        await opening.value
        #expect(audio.calls.filter { $0 == "prepareSession" }.count == 1)
        #expect(pipeline.isListeningForSoundsOnly)
    }

    @Test("with alerts off between two tries the screen does not say sounds are listened for", .timeLimit(.minutes(1)))
    func shownFollowsTheAlerts() async {
        let audio = FakeAudioCapturer()
        let pipeline = makeSoundsPipeline(audio: audio)
        defer { pipeline.stop() }
        pipeline.soundsOnlyRetryWait = { _ in try? await Task.sleep(for: .seconds(3_600)) }
        await pipeline.listenForSoundsOnly()
        #expect(pipeline.soundsOnlyShown)
        audio.startError = NSError(domain: "FakeAudio", code: 5)
        audio.onCaptureLost?()
        var told = 0
        pipeline.onPhaseChange = { _ in told += 1 }
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        #expect(!pipeline.soundsOnlyShown)
        #expect(told >= 1)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        #expect(pipeline.soundsOnlyShown)
    }

    @Test("sound alerts switched off and on again during a retry wait listen again at once", .timeLimit(.minutes(1)))
    func backOnDuringTheWaitResumesAtOnce() async {
        let audio = FakeAudioCapturer()
        let pipeline = makeSoundsPipeline(audio: audio)
        defer { pipeline.stop() }
        pipeline.soundsOnlyRetryWait = { _ in try? await Task.sleep(for: .seconds(3_600)) }
        await pipeline.listenForSoundsOnly()
        audio.onCaptureLost?()
        #expect(!pipeline.isListeningForSoundsOnly)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        #expect(await eventually { pipeline.isListeningForSoundsOnly })
    }

    @Test("sound alerts switched off while sounds are listened for close the microphone, and on again opens it", .timeLimit(.minutes(1)))
    func offClosesTheMicrophone() async {
        let audio = FakeAudioCapturer()
        let pipeline = makeSoundsPipeline(audio: audio)
        defer { pipeline.stop() }
        await pipeline.listenForSoundsOnly()
        #expect(pipeline.isListeningForSoundsOnly)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        #expect(!pipeline.isListeningForSoundsOnly)
        #expect(audio.calls.last == "stopCapture")
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        #expect(await eventually { pipeline.isListeningForSoundsOnly })
    }

    @Test("Stop cancels the microphone restart queued by turning alerts back on", arguments: [false, true])
    func stopAsAlertsAreReenabled(requiresPreparedSession: Bool) async throws {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = requiresPreparedSession
        let pipeline = makeSoundsPipeline(audio: audio)
        defer { pipeline.stop() }
        await pipeline.listenForSoundsOnly()
        try #require(audio.isCapturing)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        try #require(pipeline.soundsOnlyChosen && !audio.isCapturing)

        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        pipeline.stop()
        let afterStop = audio.calls.count
        #expect(!(await eventually(within: .milliseconds(500)) {
            audio.calls.dropFirst(afterStop).contains("startCapture")
        }))
        #expect(!audio.isCapturing)
        #expect(!pipeline.isListeningForSoundsOnly)
        #expect(!pipeline.soundsOnlyChosen)
    }

    @Test("an opening left behind by Stop does not keep the next choice from resuming after a lost microphone", .timeLimit(.minutes(1)))
    func staleOpeningDoesNotBlock() async {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        audio.holdPrepare = true
        let pipeline = makeSoundsPipeline(audio: audio)
        defer { pipeline.stop() }
        pipeline.soundsOnlyRetryWait = { _ in try? await Task.sleep(for: .seconds(3_600)) }
        let stale = Task { await pipeline.listenForSoundsOnly() }
        #expect(await eventually { audio.isHoldingPrepare })
        pipeline.stop()
        audio.holdPrepare = false
        await pipeline.listenForSoundsOnly()
        #expect(pipeline.isListeningForSoundsOnly)
        audio.onCaptureLost?()
        #expect(!pipeline.isListeningForSoundsOnly)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        #expect(await eventually { pipeline.isListeningForSoundsOnly })
        audio.releasePrepare()
        await stale.value
    }

    @Test("a second tap while the microphone is still being opened waits for the first and ends nothing", .timeLimit(.minutes(1)))
    func secondTapWhileOpeningIsIgnored() async {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        audio.holdPrepare = true
        let pipeline = makeSoundsPipeline(audio: audio)
        defer { pipeline.stop() }
        let first = Task { await pipeline.listenForSoundsOnly() }
        #expect(await eventually { audio.isHoldingPrepare })
        audio.holdPrepare = false
        await pipeline.listenForSoundsOnly()
        audio.holdPrepare = true
        audio.releasePrepare()
        await first.value
        #expect(audio.calls.filter { $0 == "prepareSession" }.count == 1)
        #expect(audio.endSessionCalls == 0)
        #expect(pipeline.isListeningForSoundsOnly)
    }

    @Test("starting captions after sound alerts gave up clears the stopped flag", .timeLimit(.minutes(1)))
    func startingClearsStoppedFlag() async {
        let audio = FakeAudioCapturer()
        let pipeline = makeSoundsPipeline(audio: audio)
        defer { pipeline.stop() }
        pipeline.soundsOnlyRetryWait = { _ in }
        await pipeline.listenForSoundsOnly()
        for _ in 0...CaptionPipeline.soundsOnlyRetrySeconds.count {
            #expect(await eventually { pipeline.isListeningForSoundsOnly || pipeline.soundsOnlyStoppedByItself })
            audio.onCaptureLost?()
        }
        #expect(await eventually { pipeline.soundsOnlyStoppedByItself })
        await pipeline.start(settings: .default)
        #expect(!pipeline.soundsOnlyStoppedByItself)
    }

    @Test("a microphone that stalls again and again is retried after the shared waits, then ends with the away-notice cause", .timeLimit(.minutes(1)))
    func stallsBackOffThenSayAlertsStopped() async throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/sounds-only-retry.json"))) as! [String: Any]
        let shared = (table["retrySeconds"] as! [NSNumber]).map(\.doubleValue)
        #expect(CaptionPipeline.soundsOnlyRetrySeconds == shared)
        #expect(CaptionPipeline.soundsOnlyHealthySeconds == (table["healthySeconds"] as! NSNumber).doubleValue)

        let audio = FakeAudioCapturer()
        let pipeline = makeSoundsPipeline(audio: audio, now: { 1_000 })
        defer { pipeline.stop() }
        let waits = WaitLog()
        pipeline.soundsOnlyRetryWait = { waits.add($0) }
        await pipeline.listenForSoundsOnly()
        for attempt in 0...shared.count {
            #expect(await eventually { pipeline.isListeningForSoundsOnly })
            #expect(pipeline.soundsOnlyStoppedByItself == false, Comment(rawValue: "attempt \(attempt)"))
            audio.onCaptureLost?()
            if attempt < shared.count { #expect(await eventually { waits.values.count == attempt + 1 }) }
        }
        #expect(await eventually { pipeline.soundsOnlyStoppedByItself })
        #expect(waits.values == shared)
        #expect(!pipeline.soundsOnlyChosen)
        let cause = StoppedCaptionsNotice.cause(
            phase: pipeline.phase, retryScheduled: false, systemInterrupted: false, interruptedByCall: false,
            callEndedDuringInterruption: false, soundsOnlyChosen: pipeline.soundsOnlyChosen,
            soundsOnlyStopped: pipeline.soundsOnlyStoppedByItself
        )
        #expect(cause == .soundAlertsStopped)
    }

    @Test("sounds alone warn after eight seconds of zeros on one input and clear on sound", .timeLimit(.minutes(1)))
    func soundsOnlyZeros() async throws {
        let audio = FakeAudioCapturer()
        let pipeline = makeSoundsPipeline(audio: audio, audioWatchdog: AudioStallWatchdog(), now: { 1_000 })
        defer { pipeline.stop() }
        let ticks = ManualTicks()
        pipeline.soundsOnlyWatchSleep = { await ticks.sleep($0) }
        await pipeline.start(settings: .default)
        await pipeline.listenForSoundsOnly()
        func send(_ seconds: Int, level: Float = 0) async throws {
            let before = pipeline.soundsOnlyChunksArrived
            audio.push([Float](repeating: level, count: 16_000 * seconds))
            try #require(await eventually { pipeline.soundsOnlyChunksArrived == before + 1 })
            try #require(await ticks.tick() == 1)
            try #require(await eventually { ticks.sleepers == 1 })
        }
        try await send(7)
        #expect(!pipeline.soundAlertsNotWorking)
        audio.inputInUse = "headset"
        audio.onInputsChanged?()
        try await send(7)
        #expect(!pipeline.soundAlertsNotWorking)
        try await send(1)
        #expect(pipeline.soundAlertsNotWorking)
        let cause = StoppedCaptionsNotice.cause(
            phase: pipeline.phase, retryScheduled: false, systemInterrupted: false,
            interruptedByCall: false, callEndedDuringInterruption: false,
            soundsOnlyChosen: pipeline.soundsOnlyShown, soundAlertsNotWorking: pipeline.soundAlertsNotWorking,
            soundAlertsMicrophoneSilent: pipeline.soundsOnlyMicrophoneSilent
        )
        var notice = StoppedCaptionsNotice()
        guard case .schedule(let content, _)? = notice.update(for: cause, appIsActive: false, isEnabled: true) else {
            Issue.record("Missing background sound warning")
            return
        }
        #expect(content.body == StoppedCaptionsNotice.soundAlertsMicrophoneSilentDetail)
        #expect(pipeline.isListeningForSoundsOnly && audio.isCapturing)
        try await send(1, level: 0.00001)
        #expect(!pipeline.soundAlertsNotWorking)
        audio.isRecoveringSession = true
        try await send(8)
        #expect(!pipeline.soundAlertsNotWorking)
        #expect(pipeline.stats.audioStalls == 0)
    }

    @Test("audio that keeps arriving, even quiet, is never a stall", .timeLimit(.minutes(2)))
    func audioArrivingIsFine() async throws {
        let audio = FakeAudioCapturer()
        let pipeline = makeSoundsPipeline(audio: audio, audioWatchdog: AudioStallWatchdog(stallSeconds: 0.5), now: { 1_000 })
        defer { pipeline.stop() }
        let ticks = ManualTicks()
        pipeline.soundsOnlyWatchSleep = { await ticks.sleep($0) }
        await pipeline.start(settings: .default)
        await pipeline.listenForSoundsOnly()
        for sent in 1...30 {
            audio.push([Float](repeating: 0, count: 1_024))
            #expect(await eventually { pipeline.soundsOnlyChunksArrived == sent })
            #expect(await ticks.tick() == 1)
            #expect(await eventually { ticks.sleepers == 1 })
        }
        #expect(pipeline.stats.audioStalls == 0)
        #expect(pipeline.isListeningForSoundsOnly)
    }

    @Test("a call holding the microphone is not a stall in sounds-only", .timeLimit(.minutes(1)))
    func callIsNotAStall() async throws {
        let audio = FakeAudioCapturer()
        let pipeline = makeSoundsPipeline(audio: audio, audioWatchdog: AudioStallWatchdog(stallSeconds: 0.5), now: { 1_000 })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let ticks = ManualTicks()
        pipeline.soundsOnlyWatchSleep = { await ticks.sleep($0) }
        await pipeline.listenForSoundsOnly()
        #expect(await ticks.tick() == 1)
        pipeline.systemInterruptionChanged(active: true)
        #expect(ticks.sleepers == 0)
        #expect(pipeline.stats.audioStalls == 0)
    }

    @Test("a slow recovery of the audio session is not a stall: sounds-only stays on and starts nothing", .timeLimit(.minutes(1)))
    func slowRecoveryIsNotAStall() async throws {
        let audio = FakeAudioCapturer()
        let pipeline = makeSoundsPipeline(audio: audio, audioWatchdog: AudioStallWatchdog(stallSeconds: 0.5), now: { 1_000 })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let ticks = ManualTicks()
        pipeline.soundsOnlyWatchSleep = { await ticks.sleep($0) }
        await pipeline.listenForSoundsOnly()
        let before = audio.calls.filter { $0 == "startCapture" }.count
        audio.isRecoveringSession = true
        #expect(await ticks.tick(5) == 5)
        #expect(pipeline.stats.audioStalls == 0)
        #expect(pipeline.soundsOnlyChosen)
        #expect(audio.calls.filter { $0 == "startCapture" }.count == before)

        audio.isRecoveringSession = false
        for _ in 0..<5 where pipeline.stats.audioStalls == 0 {
            await ticks.tick()
        }
        #expect(await eventually { pipeline.stats.audioStalls == 1 })
    }

    @Test("the same for captions: a recovery under way is not six silent seconds", .timeLimit(.minutes(1)))
    func slowRecoveryIsNotACaptionsStall() async throws {
        let audio = FakeAudioCapturer()
        let pipeline = makeSoundsPipeline(audio: audio, audioWatchdog: AudioStallWatchdog(stallSeconds: 0.5), now: { 1_000 })
        defer { pipeline.stop() }
        let ticks = ManualTicks()
        pipeline.staleCommitSleep = { await ticks.sleep($0) }
        audio.isRecoveringSession = true
        await pipeline.start(settings: .default)
        #expect(await ticks.tick(12) == 12)
        #expect(pipeline.stats.audioStalls == 0)
        #expect(pipeline.phase.isListening)
    }

    private static func refusedMicrophone() -> FakeAudioCapturer {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        audio.prepareError = NSError(domain: "AVAudioSession", code: 561_017_449)
        return audio
    }

    private static func sessionsAsked(_ audio: FakeAudioCapturer) -> Int {
        audio.calls.filter { $0 == "prepareSession" }.count
    }

    /// Waits out every retry already planned, following each one into the
    /// next it plans, so a test learns how the tries ended without a deadline
    /// that a busy machine could run past. A test that runs out of time
    /// cancels the retry it waits on instead of hanging.
    private static func retriesSettled(_ pipeline: CaptionPipeline) async {
        while let retry = pipeline.soundsOnlyRetryTask {
            await withTaskCancellationHandler { await retry.value } onCancel: { retry.cancel() }
            if pipeline.soundsOnlyRetryTask == retry { return }
        }
    }

    @Test("sounds alone brought back after the app was ended, with a microphone that will not open, are tried again and then stop by themselves", .timeLimit(.minutes(1)))
    func broughtBackIsTriedAgainThenStopsByItself() async {
        let audio = Self.refusedMicrophone()
        let pipeline = makeSoundsPipeline(audio: audio)
        defer { pipeline.stop() }
        let waits = WaitLog()
        pipeline.soundsOnlyRetryWait = { waits.add($0) }

        await pipeline.listenForSoundsOnly(broughtBack: true)
        await Self.retriesSettled(pipeline)

        #expect(pipeline.soundsOnlyStoppedByItself)
        #expect(!pipeline.soundsOnlyChosen)
        #expect(!pipeline.isListeningForSoundsOnly)
        #expect(waits.values == CaptionPipeline.soundsOnlyRetrySeconds)
        #expect(Self.sessionsAsked(audio) == 1 + CaptionPipeline.soundsOnlyRetrySeconds.count)
        #expect(pipeline.soundsOnlyChoiceToSave(handedOver: false) == nil)
    }

    @Test("sounds alone brought back stay chosen between two tries, and listen once the microphone opens again", .timeLimit(.minutes(1)))
    func broughtBackListensOnceTheMicrophoneOpens() async {
        let detector = FakeSoundDetector()
        let audio = Self.refusedMicrophone()
        let pipeline = makeSoundsPipeline(detector: detector, audio: audio)
        defer { pipeline.stop() }
        let microphoneFreed = WaitLog()
        pipeline.soundsOnlyRetryWait = { _ in
            while microphoneFreed.values.isEmpty, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(2)) }
        }

        await pipeline.listenForSoundsOnly(broughtBack: true)
        #expect(pipeline.soundsOnlyChosen)
        #expect(!pipeline.soundsOnlyStoppedByItself)
        #expect(!pipeline.isListeningForSoundsOnly)
        audio.prepareError = nil
        microphoneFreed.add(0)
        await Self.retriesSettled(pipeline)

        #expect(pipeline.isListeningForSoundsOnly)
        #expect(pipeline.soundsOnlyChosen)
        audio.push(pushed)
        #expect(await eventually { detector.chunksSeen == 1 })
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.9, timestamp: 100))
        #expect(await eventually { pipeline.soundAlerts.count == 1 })
    }

    @Test("a tap on sounds alone with a microphone that will not open still leaves nothing chosen, and nothing is tried again", .timeLimit(.minutes(1)))
    func tappedWithNoMicrophoneIsNotTriedAgain() async {
        let audio = Self.refusedMicrophone()
        let pipeline = makeSoundsPipeline(audio: audio)
        defer { pipeline.stop() }
        pipeline.soundsOnlyRetryWait = { _ in }

        await pipeline.listenForSoundsOnly()

        #expect(!pipeline.soundsOnlyChosen)
        #expect(!pipeline.soundsOnlyStoppedByItself)
        #expect(Self.sessionsAsked(audio) == 1)
    }

    @Test("sounds alone brought back with the microphone permission taken away say so, and are still the choice to save")
    func broughtBackWithoutPermissionIsStillTheChoice() async {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        audio.permissionAnswer = .denied
        let pipeline = makeSoundsPipeline(audio: audio)
        defer { pipeline.stop() }

        await pipeline.listenForSoundsOnly(broughtBack: true)

        #expect(pipeline.phase.failure?.kind == .microphonePermissionDenied)
        #expect(pipeline.soundsOnlyRefused)
        #expect(!pipeline.isListeningForSoundsOnly)
        #expect(pipeline.soundsOnlyChoiceToSave(handedOver: false) == true)
    }

    @Test("a tap on sounds alone refused the microphone permission is the choice to save, until captions are started or everything is stopped")
    func refusedTapIsTheChoiceUntilEnded() async {
        for ending in ["stop", "captions"] {
            let audio = FakeAudioCapturer()
            audio.requiresPreparedSession = true
            audio.permissionAnswer = .denied
            let pipeline = makeSoundsPipeline(audio: audio)
            defer { pipeline.stop() }

            await pipeline.listenForSoundsOnly()
            #expect(pipeline.soundsOnlyRefused, Comment(rawValue: ending))
            #expect(pipeline.soundsOnlyChoiceToSave(handedOver: false) == true, Comment(rawValue: ending))
            #expect(pipeline.soundsOnlyChoiceToSave(handedOver: true) == false, Comment(rawValue: ending))

            if ending == "stop" {
                pipeline.stop()
            } else {
                audio.permissionAnswer = .granted
                await pipeline.start(settings: .default)
                #expect(pipeline.phase.isListening)
            }
            #expect(!pipeline.soundsOnlyRefused, Comment(rawValue: ending))
            #expect(pipeline.soundsOnlyChoiceToSave(handedOver: false) == false, Comment(rawValue: ending))
        }
    }

    @Test("what to save follows sounds alone: listening is the choice, ended by hand is not")
    func choiceToSaveFollowsTheSounds() async {
        let pipeline = makeSoundsPipeline()
        defer { pipeline.stop() }
        #expect(pipeline.soundsOnlyChoiceToSave(handedOver: false) == false)
        await pipeline.listenForSoundsOnly()
        #expect(pipeline.soundsOnlyChoiceToSave(handedOver: false) == true)
        #expect(pipeline.soundsOnlyChoiceToSave(handedOver: true) == false)
        await pipeline.start(settings: .default)
        #expect(pipeline.soundsOnlyChoiceToSave(handedOver: false) == false)
    }

    @Test("sounds alone brought back before anything started go by the person's sound settings and picked microphone, not the app's defaults", .timeLimit(.minutes(1)))
    func broughtBackGoesByTheSavedSettings() async {
        let detector = FakeSoundDetector()
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        audio.availableInputs.append(AudioInputDescriptor(uid: "airpods", portName: "AirPods", portType: .bluetooth))
        let pipeline = makeSoundsPipeline(detector: detector, audio: audio)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.preferredInputUID = "airpods"
        settings.soundAlerts = SoundAlertPreferences(mutedIdentifiers: ["door_bell"])

        await pipeline.listenForSoundsOnly(settings: settings, broughtBack: true)

        #expect(pipeline.isListeningForSoundsOnly)
        #expect(audio.preparedFor == ["airpods"])
        #expect(pipeline.soundPolicy.preferences == settings.soundAlerts)
        audio.push(pushed)
        #expect(await eventually { detector.chunksSeen == 1 })
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.9, timestamp: 100))
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.9, timestamp: 101))
        #expect(await eventually { !pipeline.soundAlerts.isEmpty })
        #expect(pipeline.soundAlerts.map(\.event.identifier) == ["smoke_detector"])
    }

    @Test("a tap on sounds alone after captions ran keeps the settings captions started with")
    func tappedAfterCaptionsKeepsTheStartedSettings() async {
        let pipeline = makeSoundsPipeline()
        defer { pipeline.stop() }
        var started = AppSettings.default
        started.soundAlerts = SoundAlertPreferences(mutedIdentifiers: ["door_bell"])
        await pipeline.start(settings: started)

        await pipeline.listenForSoundsOnly(settings: .default)

        #expect(pipeline.isListeningForSoundsOnly)
        #expect(pipeline.soundPolicy.preferences == started.soundAlerts)
    }

    @Test("sounds alone brought back during a call wait for it to end, and are then tried again like any coming back", .timeLimit(.minutes(1)))
    func broughtBackDuringACallWaitsForItsEnd() async {
        let audio = Self.refusedMicrophone()
        let pipeline = makeSoundsPipeline(audio: audio)
        defer { pipeline.stop() }
        let waits = WaitLog()
        pipeline.soundsOnlyRetryWait = { seconds in
            waits.add(seconds)
            if waits.values.count >= 2 { try? await Task.sleep(for: .seconds(3_600)) }
        }
        pipeline.systemInterruptionChanged(active: true)

        await pipeline.listenForSoundsOnly(broughtBack: true)
        #expect(pipeline.soundsOnlyWaitsForCall)
        #expect(!pipeline.soundsOnlyChosen)
        #expect(Self.sessionsAsked(audio) == 0)
        #expect(pipeline.soundsOnlyChoiceToSave(handedOver: false) == nil)

        pipeline.systemInterruptionChanged(active: false)
        #expect(await eventually { Self.sessionsAsked(audio) >= 2 })
        #expect(!pipeline.soundsOnlyWaitsForCall)
        #expect(pipeline.soundsOnlyChosen)
    }
}

private final class MemoryStore: ListeningRecordStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?
    var value: String? { lock.withLock { stored } }
    func read() -> String? { value }
    func write(_ value: String) { lock.withLock { stored = value } }
    func clear() { lock.withLock { stored = nil } }
}

private final class DirectExecutor: ListeningExecutor {
    func async(_ job: @escaping @Sendable () -> Void) { job() }
    func sync(_ job: @Sendable () -> Void) { job() }
}

@Suite("Listening record while sounds-only")
struct SoundsOnlyRecordTests {
    @Test("sounds-only keeps the record alive through paused and idle, and stopping by hand clears it")
    func keepsRecord() {
        let store = MemoryStore()
        let recorder = ListeningRecorder(store: store, version: 1, now: { 1_000 }, executor: DirectExecutor())
        recorder.phaseChanged(.listening, recovering: false)
        recorder.phaseChanged(.paused, recovering: false, soundsOnly: true)
        #expect(store.value != nil)
        recorder.keepAlive()
        #expect(store.value != nil)
        recorder.phaseChanged(.idle, recovering: false, soundsOnly: true)
        #expect(store.value != nil)
        recorder.phaseChanged(.idle, recovering: false)
        #expect(store.value == nil)
    }

    @Test("sounds-only started from idle begins a record")
    func beginsFromIdle() {
        let store = MemoryStore()
        let recorder = ListeningRecorder(store: store, version: 1, now: { 1_000 }, executor: DirectExecutor())
        recorder.phaseChanged(.idle, recovering: false, soundsOnly: true)
        #expect(recorder.isRecording)
    }
}
