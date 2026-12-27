import Foundation
import Testing
@testable import OzenKit

@MainActor
@Suite("Cloud captions waiting for the cloud when no phone model can take over")
struct CloudWaitTests {
    private func pipeline(cloud: FakeEngine, detector: FakeSoundDetector? = nil, audio: FakeAudioCapturer = FakeAudioCapturer(), network: FakeNetworkMonitor? = nil) -> CaptionPipeline {
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        let captions = CaptionPipeline(
            audio: audio,
            engineFactory: { $0.engine == .cloud ? cloud : phone },
            embedder: FakeEmbedder(),
            soundDetector: detector,
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled,
            network: network
        )
        captions.cloudWaitSeconds = 0.05
        return captions
    }

    private var cloudSettings: AppSettings {
        var settings = AppSettings.default
        settings.engine = .cloud
        return settings
    }

    @Test("with no phone model, captions start again by themselves once the cloud answers")
    func comesBackByItself() async {
        let cloud = FakeEngine(kind: .cloud, availability: .unavailable(.temporarilyUnavailable, "test"))
        let captions = pipeline(cloud: cloud)
        defer { captions.stop() }
        var notes: [String] = []
        captions.onEvent = { event in notes.append(event.description) }
        await captions.start(settings: cloudSettings)
        #expect(await eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == nil })
        #expect(!captions.isCoveringForCloud)
        #expect(notes.filter { $0.hasPrefix("waiting for the cloud") } == ["waiting for the cloud, asking it every 0.05 s"])
        cloud.availability = .available
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .cloud })
    }

    @Test("a key problem is not asked again on a timer")
    func keyProblemNotAskedAgain() async throws {
        let cloud = FakeEngine(kind: .cloud, availability: .unavailable(.cloudKeyNeeded, "test"))
        let captions = pipeline(cloud: cloud)
        defer { captions.stop() }
        await captions.start(settings: cloudSettings)
        #expect(await eventually { captions.phase.failure != nil })
        let asked = cloud.prepareCount
        try await Task.sleep(for: .milliseconds(300))
        cloud.availability = .available
        try await Task.sleep(for: .milliseconds(300))
        #expect(cloud.prepareCount == asked)
        #expect(captions.phase.failure != nil)
    }

    @Test("a key problem that turns up during the wait ends it and is shown")
    func keyProblemDuringTheWaitIsShown() async throws {
        let cloud = FakeEngine(kind: .cloud, availability: .unavailable(.temporarilyUnavailable, "test"))
        let captions = pipeline(cloud: cloud)
        defer { captions.stop() }
        await captions.start(settings: cloudSettings)
        #expect(await eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == nil })
        cloud.availability = .unavailable(.cloudKeyNeeded, "test")
        #expect(await eventually { captions.phase.failure?.engineUnavailability?.kind == .cloudKeyNeeded })
        cloud.availability = .available
        try await Task.sleep(for: .milliseconds(300))
        #expect(captions.phase.failure != nil)
    }

    @Test("stopping during the wait means nothing restarts when the cloud answers")
    func stopDuringTheWait() async throws {
        let cloud = FakeEngine(kind: .cloud, availability: .unavailable(.temporarilyUnavailable, "test"))
        let captions = pipeline(cloud: cloud)
        defer { captions.stop() }
        await captions.start(settings: cloudSettings)
        #expect(await eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == nil })
        captions.stop()
        let asked = cloud.prepareCount
        cloud.availability = .available
        try await Task.sleep(for: .milliseconds(300))
        #expect(cloud.prepareCount == asked)
        #expect(!captions.phase.isListening)
    }

    @Test("a smoke alarm still alerts while captions wait for the cloud")
    func soundsWhileWaiting() async {
        let cloud = FakeEngine(kind: .cloud, availability: .unavailable(.temporarilyUnavailable, "test"))
        let detector = FakeSoundDetector()
        let captions = pipeline(cloud: cloud, detector: detector)
        await captions.start(settings: cloudSettings)
        #expect(await eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == nil })
        #expect(await eventually { captions.isListeningForSoundsOnly && captions.stats.soundDetectionRunning })
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.9, timestamp: 100))
        #expect(await eventually { captions.soundAlerts.count == 1 })
        captions.stop()
    }

    @Test("no internet past the quick retries: captions start again by themselves when the cloud answers, with no network change")
    func noInternetComesBackByItself() async {
        let cloud = FakeEngine(kind: .cloud, availability: .unavailable(.noInternet, "test"))
        let captions = pipeline(cloud: cloud)
        defer { captions.stop() }
        var notes: [String] = []
        captions.onEvent = { event in notes.append(event.description) }
        await captions.start(settings: cloudSettings)
        #expect(await eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == nil })
        #expect(captions.phase.failure?.engineUnavailability?.kind == .noInternet)
        #expect(notes.filter { $0.hasPrefix("waiting for the cloud") } == ["waiting for the cloud, asking it every 0.05 s"])
        cloud.availability = .available
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .cloud })
    }

    @Test("a cloud that timed out counts as no internet and is waited for too, with sound alerts meanwhile")
    func timedOutCloudIsWaitedFor() async {
        let cloud = FakeEngine(kind: .cloud, availability: .unavailable(.noInternet, CloudSpeechError.timedOutDetail))
        let detector = FakeSoundDetector()
        let captions = pipeline(cloud: cloud, detector: detector)
        defer { captions.stop() }
        await captions.start(settings: cloudSettings)
        #expect(await eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == nil })
        #expect(await eventually { captions.isListeningForSoundsOnly && captions.stats.soundDetectionRunning })
        cloud.availability = .available
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .cloud })
    }

    private func withPhoneModel(cloud: FakeEngine, phone: FakeEngine) -> CaptionPipeline {
        let captions = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .cloud ? cloud : phone },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        captions.cloudWaitSeconds = 0.05
        return captions
    }

    @Test("Amharic with a phone model installed: no phone cover, captions come back through the cloud wait")
    func amharicWithPhoneModelWaitsForTheCloud() async {
        for kind in [EngineUnavailability.Kind.noInternet, .temporarilyUnavailable] {
            let cloud = FakeEngine(kind: .cloud, availability: .unavailable(kind, "test"))
            let phone = FakeEngine(kind: .whisperKit)
            let captions = withPhoneModel(cloud: cloud, phone: phone)
            defer { captions.stop() }
            var notes: [String] = []
            captions.onEvent = { event in notes.append(event.description) }
            var settings = cloudSettings
            settings.languageCode = "am"
            await captions.start(settings: settings)
            #expect(await eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == nil }, "\(kind)")
            #expect(!captions.isCoveringForCloud, "\(kind)")
            #expect(phone.prepareCount == 0, "\(kind)")
            #expect(notes.filter { $0.hasPrefix("waiting for the cloud") } == ["waiting for the cloud, asking it every 0.05 s"], "\(kind)")
            cloud.availability = .available
            #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .cloud }, "\(kind)")
            #expect(phone.prepareCount == 0, "\(kind)")
            captions.stop()
        }
    }

    @Test("Hindi and Hebrew with a phone model installed still take the phone cover")
    func languagesAPhoneModelWritesStillTakeTheCover() async {
        for code in ["hi", "he"] {
            let cloud = FakeEngine(kind: .cloud, availability: .unavailable(.noInternet, "test"))
            let phone = FakeEngine(kind: .whisperKit)
            let captions = withPhoneModel(cloud: cloud, phone: phone)
            defer { captions.stop() }
            var settings = cloudSettings
            settings.languageCode = code
            await captions.start(settings: settings)
            #expect(await eventually { captions.phase == .listening }, Comment(rawValue: code))
            #expect(captions.isCoveringForCloud, Comment(rawValue: code))
            #expect(captions.activeEngineKind == .whisperKit, Comment(rawValue: code))
            captions.stop()
        }
    }

    @Test("key, credit and language problems start no checks")
    func personProblemsStartNoChecks() async throws {
        for kind in [EngineUnavailability.Kind.cloudKeyNeeded, .cloudOutOfCredit, .cloudLanguageNotCovered] {
            let cloud = FakeEngine(kind: .cloud, availability: .unavailable(kind, "test"))
            let captions = pipeline(cloud: cloud)
            defer { captions.stop() }
            var notes: [String] = []
            captions.onEvent = { event in notes.append(event.description) }
            await captions.start(settings: cloudSettings)
            #expect(await eventually { captions.phase.failure != nil })
            let asked = cloud.prepareCount
            try await Task.sleep(for: .milliseconds(200))
            cloud.availability = .available
            try await Task.sleep(for: .milliseconds(200))
            #expect(cloud.prepareCount == asked, "\(kind)")
            #expect(!notes.contains { $0.hasPrefix("waiting for the cloud") }, "\(kind)")
        }
    }

    @Test("a tap during the no-internet wait starts captions once and ends the wait")
    func tapEndsTheWait() async throws {
        let cloud = FakeEngine(kind: .cloud, availability: .unavailable(.noInternet, "test"))
        let captions = pipeline(cloud: cloud)
        defer { captions.stop() }
        await captions.start(settings: cloudSettings)
        #expect(await eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == nil })
        cloud.availability = .available
        await captions.retryAfterTap()
        #expect(await eventually { captions.phase == .listening })
        let asked = cloud.prepareCount
        try await Task.sleep(for: .milliseconds(300))
        #expect(cloud.prepareCount == asked)
    }

    @Test("changing away from the cloud during the no-internet wait ends it")
    func settingsChangeEndsTheWait() async throws {
        let cloud = FakeEngine(kind: .cloud, availability: .unavailable(.noInternet, "test"))
        let captions = pipeline(cloud: cloud)
        defer { captions.stop() }
        await captions.start(settings: cloudSettings)
        #expect(await eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == nil })
        var other = cloudSettings
        other.engine = .whisperKit
        await captions.restart(settings: other)
        let asked = cloud.prepareCount
        cloud.availability = .available
        try await Task.sleep(for: .milliseconds(300))
        #expect(cloud.prepareCount == asked)
        #expect(captions.activeEngineKind != .cloud)
    }

    @Test("stopping during the no-internet wait means nothing restarts when the cloud answers")
    func stopDuringNoInternetWait() async throws {
        let cloud = FakeEngine(kind: .cloud, availability: .unavailable(.noInternet, "test"))
        let captions = pipeline(cloud: cloud)
        defer { captions.stop() }
        await captions.start(settings: cloudSettings)
        #expect(await eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == nil })
        captions.stop()
        let asked = cloud.prepareCount
        cloud.availability = .available
        try await Task.sleep(for: .milliseconds(300))
        #expect(cloud.prepareCount == asked)
    }

    @Test("a restart from the wait that fails the same way goes straight back to the wait, quietly")
    func restartThatFailsAgainStaysQuiet() async throws {
        let cloud = FakeEngine(kind: .cloud, availability: .unavailable(.noInternet, "test"))
        let captions = pipeline(cloud: cloud)
        var notes: [String] = []
        var listening = 0
        captions.onEvent = { event in
            notes.append(event.description)
            if event.description == "listening" { listening += 1 }
        }
        await captions.start(settings: cloudSettings)
        #expect(await eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == nil })
        let retriesBefore = notes.filter { $0.hasPrefix("retry ") }.count
        let preparesBefore = cloud.prepareCount
        cloud.duringPrepare = { if captions.phase.failure == nil { cloud.availability = .unavailable(.noInternet, "test") } }
        for round in 1...2 {
            cloud.availability = .available
            #expect(await eventually { cloud.prepareCount >= preparesBefore + round })
            #expect(await eventually { captions.phase.failure != nil && cloud.availability != .available })
        }
        #expect(notes.filter { $0.hasPrefix("retry ") }.count == retriesBefore)
        #expect(notes.filter { $0.hasPrefix("waiting for the cloud") }.count == 1)
        #expect(listening == 0)
        #expect(captions.phase.failure?.engineUnavailability?.kind == .noInternet || captions.phase.isTransitioning)
        captions.stop()
    }

    @Test("a restart whose stream cannot open stays in the wait: no listening, no second log, the pace carries on, until the stream opens")
    func streamThatCannotOpenKeepsTheWait() async throws {
        let cloud = FakeEngine(kind: .cloud, availability: .unavailable(.noInternet, "test"))
        cloud.connects = true
        let captions = pipeline(cloud: cloud)
        var notes: [String] = []
        captions.onEvent = { event in notes.append(event.description) }
        await captions.start(settings: cloudSettings)
        #expect(await eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == nil })
        let retriesBefore = notes.filter { $0.hasPrefix("retry ") }.count
        let streamsBefore = cloud.streamsStarted
        var pacedAfterFirst = 0.0
        cloud.availability = .available
        for round in 1...3 {
            #expect(await eventually { cloud.streamsStarted >= streamsBefore + round })
            #expect(!captions.phase.isListening)
            cloud.endStream(throwing: CloudSpeechError.offline)
            #expect(await eventually { captions.phase.failure?.engineUnavailability?.kind == .noInternet })
            #expect(await eventually { captions.cloudWaitPace != nil })
            if round == 1 { pacedAfterFirst = captions.cloudWaitPace?.paced ?? 0 }
        }
        #expect((captions.cloudWaitPace?.paced ?? 0) > pacedAfterFirst)
        #expect(notes.filter { $0 == "listening" }.isEmpty)
        #expect(notes.filter { $0.hasPrefix("waiting for the cloud") }.count == 1)
        #expect(notes.filter { $0.hasPrefix("retry ") }.count == retriesBefore)
        #expect(await eventually { cloud.streamsStarted >= streamsBefore + 4 })
        #expect(!captions.phase.isListening)
        cloud.connect()
        #expect(await eventually { captions.phase == .listening })
        #expect(notes.filter { $0 == "listening" }.count == 1)
        #expect(captions.cloudWaitPace == nil)
        captions.stop()
    }

    @Test("a connected stream that stays silent is listening")
    func silentConnectedStreamIsListening() async {
        let cloud = FakeEngine(kind: .cloud, availability: .unavailable(.noInternet, "test"))
        cloud.connects = true
        let captions = pipeline(cloud: cloud)
        await captions.start(settings: cloudSettings)
        #expect(await eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == nil })
        cloud.availability = .available
        #expect(await eventually { cloud.streamsStarted >= 1 })
        #expect(!captions.phase.isListening)
        cloud.connect()
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .cloud })
        captions.stop()
    }

    @Test("a connection coming back during the no-internet wait asks the cloud now and waits for the stream to open, with no fresh quick retries")
    func connectionDuringTheWaitKeepsTheWait() async throws {
        let cloud = FakeEngine(kind: .cloud, availability: .unavailable(.noInternet, "test"))
        cloud.connects = true
        let network = FakeNetworkMonitor(.wifi)
        let captions = pipeline(cloud: cloud, network: network)
        captions.cloudWaitSeconds = 30
        var notes: [String] = []
        captions.onEvent = { event in notes.append(event.description) }
        await captions.start(settings: cloudSettings)
        #expect(await eventually { notes.contains { $0.hasPrefix("waiting for the cloud") } })
        let retriesBefore = notes.filter { $0.hasPrefix("retry ") }.count
        cloud.availability = .available
        network.change(to: .cellular)
        #expect(await eventually { cloud.streamsStarted >= 1 })
        #expect(!captions.phase.isListening)
        #expect(notes.filter { $0.hasPrefix("retry ") }.count == retriesBefore)
        cloud.connect()
        #expect(await eventually { captions.phase == .listening })
        captions.stop()
    }

    @Test("a microphone lost while the restart waits for the stream to open fails at once and a later connection does not listen")
    func captureLostWhileWaitingForTheStream() async throws {
        let cloud = FakeEngine(kind: .cloud, availability: .unavailable(.noInternet, "test"))
        cloud.connects = true
        let audio = FakeAudioCapturer()
        let captions = pipeline(cloud: cloud, audio: audio)
        await captions.start(settings: cloudSettings)
        #expect(await eventually { cloud.prepareCount >= 4 && captions.scheduledRetry == nil })
        cloud.availability = .available
        #expect(await eventually { cloud.streamsStarted >= 1 })
        #expect(!captions.phase.isListening)
        audio.onCaptureLost?()
        #expect(captions.phase.failure?.kind == .audioSessionFailed)
        cloud.connect()
        try await Task.sleep(for: .milliseconds(100))
        #expect(!captions.phase.isListening)
        captions.stop()
    }
}
