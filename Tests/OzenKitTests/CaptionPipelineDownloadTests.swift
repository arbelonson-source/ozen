import Testing
@testable import OzenKit
import Foundation
import Observation

@Suite("CaptionPipeline model download and the network")
@MainActor
struct CaptionPipelineDownloadNetworkTests {
    private func makePipeline(
        network: FakeNetworkMonitor?,
        pendingDownload: Int? = 626,
        recovery: AutoRecoveryPolicy = .disabled,
        soundDetector: FakeSoundDetector? = nil
    ) -> (CaptionPipeline, FakeEngine) {
        let engine = FakeEngine()
        engine.pendingDownload = pendingDownload
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            soundDetector: soundDetector,
            recovery: recovery,
            audioWatchdog: .disabled,
            network: network
        )
        pipeline.networkFirstReportWaitSeconds = 0.3
        return (pipeline, engine)
    }

    private func settings(allowCellular: Bool = false) -> AppSettings {
        var settings = AppSettings.default
        settings.allowCellularModelDownload = allowCellular
        return settings
    }

    @Test("captions failed with a retry lined up still count as holding the speech model; stopped, they do not", .timeLimit(.minutes(1)))
    func retryLinedUpMayLoad() async {
        let engine = FakeEngine(availability: .unavailable(.temporarilyUnavailable, "busy"))
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [1000], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        #expect(!pipeline.mayLoadModels)
        await pipeline.start(settings: .default)
        #expect(await eventually { pipeline.scheduledRetry != nil })
        #expect(pipeline.mayLoadModels)
        pipeline.stop()
        #expect(!pipeline.mayLoadModels)
    }

    @Test("Wi-Fi that comes back while a recording is transcribed loads the waiting model only once the recording is done", .timeLimit(.minutes(1)))
    func wifiDuringRecordingWaits() async {
        let network = FakeNetworkMonitor(.cellular)
        let (pipeline, engine) = makePipeline(network: network)
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)
        #expect(!pipeline.mayLoadModels)

        pipeline.beginRecordingTranscription()
        network.change(to: .wifi)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(engine.prepareCount == 0, "a second speech model loaded beside the recording's")

        pipeline.endRecordingTranscription()
        #expect(await eventually { pipeline.phase == .listening })
        #expect(engine.prepareCount == 1)
    }

    @Test("two recordings overlapping: the first one ending does not let captions load a model", .timeLimit(.minutes(1)))
    func overlappingTranscriptionsStayHeld() async {
        let network = FakeNetworkMonitor(.cellular)
        let (pipeline, engine) = makePipeline(network: network)
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        pipeline.beginRecordingTranscription()
        pipeline.beginRecordingTranscription()
        network.change(to: .wifi)
        pipeline.endRecordingTranscription()
        #expect(pipeline.isTranscribingRecording, "one recording is still being transcribed")
        try? await Task.sleep(for: .milliseconds(100))
        #expect(engine.prepareCount == 0, "a model loaded beside the second recording's")

        pipeline.endRecordingTranscription()
        #expect(!pipeline.isTranscribingRecording)
        #expect(await eventually { pipeline.phase == .listening })
        pipeline.endRecordingTranscription()
        #expect(!pipeline.isTranscribingRecording)
    }

    @Test("captions stopped by hand while a recording is transcribed stay stopped when it is done", .timeLimit(.minutes(1)))
    func stoppedDuringRecordingStaysStopped() async {
        let network = FakeNetworkMonitor(.cellular)
        let (pipeline, engine) = makePipeline(network: network)
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        pipeline.beginRecordingTranscription()
        network.change(to: .wifi)
        try? await Task.sleep(for: .milliseconds(100))

        pipeline.stop()
        pipeline.endRecordingTranscription()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(engine.prepareCount == 0)
        #expect(pipeline.phase == .idle)
    }

    @Test("a start that arrives while a recording is transcribed waits and runs once, when it is done", .timeLimit(.minutes(1)))
    func startDuringRecordingWaits() async {
        let (pipeline, engine) = makePipeline(network: FakeNetworkMonitor(.wifi), pendingDownload: nil)
        defer { pipeline.stop() }
        pipeline.beginRecordingTranscription()
        await pipeline.start(settings: settings())
        try? await Task.sleep(for: .milliseconds(100))
        #expect(pipeline.phase == .idle)
        #expect(engine.prepareCount == 0, "a second speech model loaded beside the recording's")

        pipeline.endRecordingTranscription()
        #expect(await eventually { pipeline.phase == .listening })
        #expect(engine.prepareCount == 1)
    }

    @Test("a start held for a recording is dropped when captions are stopped meanwhile", .timeLimit(.minutes(1)))
    func stoppedStartDuringRecordingIsDropped() async {
        let (pipeline, engine) = makePipeline(network: FakeNetworkMonitor(.wifi), pendingDownload: nil)
        defer { pipeline.stop() }
        pipeline.beginRecordingTranscription()
        await pipeline.start(settings: settings())
        pipeline.stop()
        pipeline.endRecordingTranscription()
        try? await Task.sleep(for: .milliseconds(200))
        #expect(pipeline.phase == .idle)
        #expect(engine.prepareCount == 0)
    }

    @Test("a stop right after the recording ends cancels the start that was about to run", .timeLimit(.minutes(1)))
    func stopRightAfterRecordingEndsCancelsHeldStart() async {
        let (pipeline, engine) = makePipeline(network: FakeNetworkMonitor(.wifi), pendingDownload: nil)
        defer { pipeline.stop() }
        pipeline.beginRecordingTranscription()
        await pipeline.start(settings: settings())
        pipeline.endRecordingTranscription()
        pipeline.stop()
        try? await Task.sleep(for: .milliseconds(200))
        #expect(pipeline.phase == .idle)
        #expect(engine.prepareCount == 0)
    }

    @Test("on cellular, a model that still has to download waits for Wi-Fi and says how big it is")
    func cellularWaits() async {
        let (pipeline, engine) = makePipeline(network: FakeNetworkMonitor(.cellular), recovery: AutoRecoveryPolicy())
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())

        let why = pipeline.phase.failure?.engineUnavailability
        #expect(why?.kind == .waitingForWiFi)
        #expect(why?.downloadMegabytes == 626)
        #expect(engine.prepareCount == 0)
        // No timer keeps asking the same cellular connection.
        #expect(pipeline.scheduledRetry == nil)
        #expect(pipeline.phase.failure?.isRetryableInApp == true)
        #expect(pipeline.phase.failure?.suggestsOtherEngine == false)
    }

    @Test("a network the system reports only after captions start is still respected: cellular waits")
    func lateFirstReportOnCellularWaits() async {
        let monitor = FakeNetworkMonitor(nil)
        let (pipeline, engine) = makePipeline(network: monitor)
        defer { pipeline.stop() }
        // The wait ends as soon as the report comes; a short one lost the
        // race on a busy machine running every suite at once.
        pipeline.networkFirstReportWaitSeconds = 5
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            monitor.current = .cellular
        }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)
        #expect(engine.prepareCount == 0)
    }

    @Test("Low Data Mode waits the same way")
    func lowDataModeWaits() async {
        let (pipeline, _) = makePipeline(network: FakeNetworkMonitor(NetworkConditions(isConnected: true, isConstrained: true)))
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)
    }

    @Test("on Wi-Fi, with nothing to download, or before the system has reported, it goes ahead")
    func proceeds() async {
        for (network, pending) in [(FakeNetworkMonitor(.wifi), 626), (FakeNetworkMonitor(.cellular), nil), (FakeNetworkMonitor(nil), 626)] as [(FakeNetworkMonitor, Int?)] {
            let (pipeline, engine) = makePipeline(network: network, pendingDownload: pending)
            defer { pipeline.stop() }
            await pipeline.start(settings: settings())
            #expect(pipeline.phase.isListening)
            #expect(engine.prepareCount == 1)
        }
        let (unmonitored, _) = makePipeline(network: nil)
        defer { unmonitored.stop() }
        await unmonitored.start(settings: settings())
        #expect(unmonitored.phase.isListening)
    }

    @Test("with no connection at all it fails as a download problem without trying")
    func offline() async {
        let (pipeline, engine) = makePipeline(network: FakeNetworkMonitor(.offline))
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .modelDownloadFailed)
        #expect(engine.prepareCount == 0)
    }

    @Test("the setting to allow cellular downloads lets it go ahead")
    func settingAllows() async {
        let (pipeline, _) = makePipeline(network: FakeNetworkMonitor(.cellular))
        defer { pipeline.stop() }
        await pipeline.start(settings: settings(allowCellular: true))
        #expect(pipeline.phase.isListening)
    }

    @Test("download now anyway starts the download over cellular")
    func approveOnce() async {
        let (pipeline, engine) = makePipeline(network: FakeNetworkMonitor(.cellular))
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)

        await pipeline.approveCellularDownload()
        #expect(pipeline.phase.isListening)
        #expect(engine.prepareCount == 1)
    }

    @Test("Download now follows a retry of this model and expires once it is ready")
    func cellularApprovalEndsWhenReady() async {
        let (pipeline, engine) = makePipeline(network: FakeNetworkMonitor(.cellular))
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        engine.availability = .unavailable(.modelDownloadFailed, "interrupted")
        await pipeline.approveCellularDownload()
        engine.availability = .available
        await pipeline.retry()
        #expect(pipeline.phase.isListening)
        #expect(engine.cellularAllowedSeen == [true, true])
        await pipeline.restart(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)
        #expect(engine.prepareCount == 2)
        await pipeline.setAllowCellularModelDownload(true)
        #expect(pipeline.phase.isListening)
        #expect(engine.prepareCount == 3)
    }

    @Test("Download now ends on Stop or a change of model")
    func cellularApprovalEndsOnStopOrChange() async {
        for stop in [false, true] {
            let (pipeline, engine) = makePipeline(network: FakeNetworkMonitor(.cellular))
            defer { pipeline.stop() }
            await pipeline.start(settings: settings())
            engine.availability = .unavailable(.modelDownloadFailed, "interrupted")
            await pipeline.approveCellularDownload()
            #expect(engine.cellularAllowedSeen == [true])
            engine.availability = .available
            if stop {
                pipeline.stop()
                await pipeline.start(settings: settings())
            } else {
                var changed = settings()
                changed.whisperModelVariant = "base"
                #expect(changed.whisperModelVariant != settings().whisperModelVariant)
                await pipeline.retry(settings: changed)
            }
            #expect(pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)
            #expect(engine.prepareCount == 1)
        }
    }

    @Test("A Download now tap that arrives after Stop cannot authorize the next start")
    func approvalAfterStop() async {
        let (pipeline, engine) = makePipeline(network: FakeNetworkMonitor(.cellular))
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        pipeline.stop()
        await pipeline.approveCellularDownload()
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)
        #expect(engine.prepareCount == 0)
    }

    @Test("turning on the setting while waiting starts the download")
    func settingTurnedOnWhileWaiting() async {
        let (pipeline, _) = makePipeline(network: FakeNetworkMonitor(.cellular))
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        await pipeline.setAllowCellularModelDownload(true)
        #expect(pipeline.phase.isListening)
    }

    @Test("the engine hears whether its download may use cellular: not on Wi-Fi alone, yes once she says download now")
    func engineToldAboutCellular() async {
        let (pipeline, engine) = makePipeline(network: FakeNetworkMonitor(.wifi))
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(engine.cellularAllowedSeen == [false])

        let (onCellular, waiting) = makePipeline(network: FakeNetworkMonitor(.cellular))
        defer { onCellular.stop() }
        await onCellular.start(settings: settings())
        await onCellular.approveCellularDownload()
        #expect(waiting.cellularAllowedSeen == [true])

        let (allowed, allowedEngine) = makePipeline(network: FakeNetworkMonitor(.wifi))
        defer { allowed.stop() }
        await allowed.start(settings: settings(allowCellular: true))
        #expect(allowedEngine.cellularAllowedSeen == [true])
    }

    @Test("a download cut off when Wi-Fi dropped waits for Wi-Fi, not on the phone plan, and goes on when Wi-Fi is back")
    func wifiDropsMidDownload() async {
        let network = FakeNetworkMonitor(.wifi)
        let (pipeline, engine) = makePipeline(network: network)
        defer { pipeline.stop() }
        engine.availability = .unavailable(.modelDownloadFailed, "The Internet connection appears to be offline.")
        engine.duringPrepare = { network.change(to: .cellular) }
        await pipeline.start(settings: settings())

        let why = pipeline.phase.failure?.engineUnavailability
        #expect(why?.kind == .waitingForWiFi)
        #expect(why?.downloadMegabytes == 626)
        #expect(pipeline.scheduledRetry == nil)

        engine.duringPrepare = nil
        engine.availability = .available
        network.change(to: .wifi)
        #expect(await eventually { pipeline.phase.isListening })
        #expect(engine.prepareCount == 2)
    }

    @Test("a failed load with nothing left to download is retried on its timer even on cellular, not shown as waiting for Wi-Fi")
    func failureWithNothingToDownloadOnCellular() async {
        let (pipeline, engine) = makePipeline(network: FakeNetworkMonitor(.cellular), pendingDownload: nil, recovery: AutoRecoveryPolicy())
        defer { pipeline.stop() }
        engine.availability = .unavailable(.modelDownloadFailed, "tokenizer fetch failed")
        await pipeline.start(settings: settings())

        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .modelDownloadFailed)
        #expect(pipeline.scheduledRetry != nil)
    }

    @Test("Wi-Fi back by the time a refused download is reported is not a wait for Wi-Fi")
    func wifiBackBeforeTheRefusalIsReported() async {
        let network = FakeNetworkMonitor(.wifi)
        let (pipeline, engine) = makePipeline(network: network, recovery: AutoRecoveryPolicy())
        defer { pipeline.stop() }
        engine.availability = .unavailable(.modelDownloadFailed, "The Internet connection appears to be offline.")
        engine.duringPrepare = {
            network.change(to: .cellular)
            engine.duringPendingDownloadCheck = { network.change(to: .wifi) }
        }
        await pipeline.start(settings: settings())

        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .modelDownloadFailed)
        #expect(pipeline.scheduledRetry != nil)
    }

    @Test("cellular downloads switched on while the model downloads means a later Wi-Fi drop does not stop for Wi-Fi")
    func cellularAllowedMidDownload() async {
        let network = FakeNetworkMonitor(.wifi)
        let (pipeline, engine) = makePipeline(network: network, recovery: AutoRecoveryPolicy())
        defer { pipeline.stop() }
        let gate = PrepareGate()
        engine.prepareGate = gate
        engine.availability = .unavailable(.modelDownloadFailed, "The Internet connection appears to be offline.")
        engine.duringPrepare = { network.change(to: .cellular) }
        let starting = Task { await pipeline.start(settings: settings()) }
        #expect(await eventually { engine.prepareCount == 1 })
        await pipeline.setAllowCellularModelDownload(true)
        await gate.open()
        await starting.value

        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .modelDownloadFailed)
        #expect(pipeline.scheduledRetry != nil)
    }

    @Test("while a download waits for Wi-Fi the microphone stays on for sound alerts, until Wi-Fi brings captions back")
    func soundsWhileWaitingForWiFi() async {
        let network = FakeNetworkMonitor(.cellular)
        let (pipeline, _) = makePipeline(network: network, soundDetector: FakeSoundDetector())
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)
        #expect(pipeline.isListeningForSoundsOnly)

        network.change(to: .wifi)
        #expect(await eventually { pipeline.phase.isListening })
        #expect(!pipeline.isListeningForSoundsOnly)
    }

    @Test("reaching Wi-Fi starts a waiting download by itself")
    func wifiArrives() async {
        let network = FakeNetworkMonitor(.cellular)
        let (pipeline, engine) = makePipeline(network: network)
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())

        network.change(to: .cellular)
        #expect(engine.prepareCount == 0)

        network.change(to: .wifi)
        #expect(await eventually { pipeline.phase.isListening })
        #expect(engine.prepareCount == 1)
    }

    @Test("a download that failed offline starts again when the connection comes back")
    func connectionReturns() async {
        let network = FakeNetworkMonitor(.offline)
        let (pipeline, _) = makePipeline(network: network)
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure != nil)

        network.change(to: .wifi)
        #expect(await eventually { pipeline.phase.isListening })
    }

    @Test("with the phone plan allowed, a download that failed offline starts again when mobile data comes back")
    func mobileDataReturnsWhenAllowed() async {
        let network = FakeNetworkMonitor(.offline)
        let (pipeline, _) = makePipeline(network: network)
        defer { pipeline.stop() }
        await pipeline.start(settings: settings(allowCellular: true))
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .modelDownloadFailed)

        network.change(to: .cellular)
        #expect(await eventually { pipeline.phase.isListening })
    }

    private final class ReturnClock: @unchecked Sendable {
        var seconds: TimeInterval = 1_000
    }

    private func flappingPipeline(
        _ clock: ReturnClock, retries: ManualTicks? = nil
    ) async -> (CaptionPipeline, FakeEngine, FakeNetworkMonitor) {
        let network = FakeNetworkMonitor(.wifi)
        let engine = FakeEngine(availability: .unavailable(.modelDownloadFailed, "The Internet connection appears to be offline."))
        engine.pendingDownload = 626
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(),
            audioWatchdog: .disabled,
            network: network,
            returnClock: { clock.seconds }
        )
        pipeline.networkFirstReportWaitSeconds = 0.3
        if let retries { pipeline.retrySleep = { await retries.sleep($0) } }
        await pipeline.start(settings: settings())
        return (pipeline, engine, network)
    }

    @Test("network flaps during a failing download do not start it again each time", .timeLimit(.minutes(1)))
    func flapsDoNotRestartTheDownload() async {
        let clock = ReturnClock()
        let (pipeline, engine, network) = await flappingPipeline(clock)
        defer { pipeline.stop() }
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .modelDownloadFailed)

        network.change(to: .offline)
        network.change(to: .wifi)
        #expect(await eventually { engine.prepareCount >= 2 })
        let afterFirstReturn = engine.prepareCount

        for _ in 0..<5 {
            clock.seconds += 20
            network.change(to: .offline)
            network.change(to: .wifi)
            await Task.yield()
        }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(engine.prepareCount == afterFirstReturn)
    }

    @Test("a real change of network after the long wait still retries the download at once", .timeLimit(.minutes(1)))
    func returnAfterTheWaitRetries() async {
        let clock = ReturnClock()
        // Retry timers are held, so only the change of network can start the
        // download again.
        let retries = ManualTicks()
        let (pipeline, engine, network) = await flappingPipeline(clock, retries: retries)
        defer { pipeline.stop() }
        network.change(to: .offline)
        network.change(to: .wifi)
        // A change while the first retry still runs is ignored.
        #expect(await eventually {
            engine.prepareCount >= 2 && pipeline.networkRetryTask == nil
                && pipeline.phase.failure?.engineUnavailability?.kind == .modelDownloadFailed
        })
        let afterFirstReturn = engine.prepareCount

        clock.seconds += 601
        network.change(to: .offline)
        network.change(to: .wifi)
        #expect(await eventually { engine.prepareCount > afterFirstReturn })
    }

    @Test("a return held back by the wait still starts the download once the wait is over", .timeLimit(.minutes(1)))
    func heldBackReturnStartsLater() async {
        let clock = ReturnClock()
        let retries = ManualTicks()
        let returns = ManualTicks()
        let (pipeline, engine, network) = await flappingPipeline(clock, retries: retries)
        defer { pipeline.stop() }
        pipeline.networkReturnReset = NetworkReturnReset(minimumGapSeconds: 0.05)
        pipeline.networkReturnSleep = { await returns.sleep($0) }
        network.change(to: .offline)
        network.change(to: .wifi)
        #expect(await eventually {
            engine.prepareCount >= 2 && pipeline.networkRetryTask == nil
                && pipeline.phase.failure?.engineUnavailability?.kind == .modelDownloadFailed
        })
        let afterFirstReturn = engine.prepareCount

        network.change(to: .offline)
        network.change(to: .wifi)
        #expect(await eventually { returns.sleepers == 1 })
        #expect(returns.asked == [0.05])
        #expect(engine.prepareCount == afterFirstReturn)
        clock.seconds += 1
        returns.releaseOldest()
        #expect(await eventually { engine.prepareCount > afterFirstReturn })
    }

    @Test("a held-back return whose timer ends before the uptime clock has caught up is armed again and still starts the download", .timeLimit(.minutes(1)))
    func heldBackReturnWaitsForTheClock() async {
        let clock = ReturnClock()
        let (pipeline, engine, network) = await flappingPipeline(clock)
        defer { pipeline.stop() }
        pipeline.networkReturnReset = NetworkReturnReset(minimumGapSeconds: 0.05)
        network.change(to: .offline)
        network.change(to: .wifi)
        #expect(await eventually { engine.prepareCount >= 2 })
        let afterFirstReturn = engine.prepareCount
        #expect(await eventually { pipeline.phase.failure?.engineUnavailability?.kind == .modelDownloadFailed })

        network.change(to: .offline)
        network.change(to: .wifi)
        clock.seconds += 0.01
        try? await Task.sleep(for: .milliseconds(300))
        #expect(engine.prepareCount == afterFirstReturn)
        clock.seconds += 1
        #expect(await eventually(within: .seconds(5)) { engine.prepareCount > afterFirstReturn })
    }

    @Test("a download that failed on Wi-Fi isn't retried early just because Wi-Fi reported again")
    func sameWiFiAgain() async {
        let network = FakeNetworkMonitor(.wifi)
        let engine = FakeEngine(availability: .unavailable(.modelDownloadFailed, "server said no"))
        engine.pendingDownload = 626
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: network
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(engine.prepareCount == 1)

        network.change(to: .wifi)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(engine.prepareCount == 1)
    }

    @Test("captions that stopped for want of the internet come back when it does, over cellular too", arguments: [EngineUnavailability.Kind.noInternet, .homeServerUnreachable])
    func streamingReturnsWithConnection(kind: EngineUnavailability.Kind) async {
        let network = FakeNetworkMonitor(.offline)
        let engine = FakeEngine(availability: .unavailable(kind, "offline"))
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: network
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == kind)
        #expect(engine.prepareCount == 1)

        network.change(to: .offline)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(engine.prepareCount == 1)

        engine.availability = .available
        network.change(to: .cellular)
        #expect(await eventually { pipeline.phase.isListening })
        #expect(engine.prepareCount == 2)
    }

    @Test("captions that stopped while connected come back when the phone moves to another network", arguments: [EngineUnavailability.Kind.noInternet, .homeServerUnreachable])
    func streamingReturnsOnANetworkSwitch(kind: EngineUnavailability.Kind) async {
        let network = FakeNetworkMonitor(.wifi)
        let engine = FakeEngine(availability: .unavailable(kind, "cut"))
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: network
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(engine.prepareCount == 1)

        engine.availability = .available
        network.change(to: .wifi)
        #expect(await eventually { pipeline.phase.isListening })
        #expect(engine.prepareCount == 2)
    }

    @Test("captions that stopped while connected come back when the phone moves to a network that costs differently", arguments: [EngineUnavailability.Kind.noInternet, .homeServerUnreachable])
    func streamingReturnsOnACostlierSwitch(kind: EngineUnavailability.Kind) async {
        let network = FakeNetworkMonitor(.wifi)
        let engine = FakeEngine(availability: .unavailable(kind, "cut"))
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: network
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(engine.prepareCount == 1)

        engine.availability = .available
        network.change(to: .cellular)
        #expect(await eventually { pipeline.phase.isListening })
        #expect(engine.prepareCount == 2)
    }

    @Test("captions that stopped for want of the internet wait out a phone call before the connection brings them back", arguments: [EngineUnavailability.Kind.noInternet, .homeServerUnreachable])
    func connectionReturnsDuringCall(kind: EngineUnavailability.Kind) async {
        let network = FakeNetworkMonitor(.offline)
        let engine = FakeEngine(availability: .unavailable(kind, "offline"))
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled,
            network: network
        )
        defer { pipeline.stop() }
        pipeline.systemInterruptionChanged(active: true)
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == kind)

        engine.availability = .available
        network.change(to: .wifi)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(engine.prepareCount == 1, "the connection coming back took the microphone during the call")

        pipeline.systemInterruptionChanged(active: false)
        #expect(await eventually { pipeline.phase.isListening })
    }

    @Test("captions whose quick retries ran out get a fresh set when the connection comes back, so a first try that fails isn't the last", .timeLimit(.minutes(1)))
    func connectionReturnGivesFreshAttempts() async {
        let network = FakeNetworkMonitor(.offline)
        let engine = FakeEngine(availability: .unavailable(.noInternet, "offline"))
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.3], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled,
            network: network
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(await eventually { engine.prepareCount == 2 && pipeline.phase.failure != nil && pipeline.scheduledRetry == nil })

        // Back on Wi-Fi, but the first try still fails: the router is
        // still coming up.
        network.change(to: .wifi)
        #expect(await eventually { engine.prepareCount == 3 && pipeline.phase.failure != nil })
        engine.availability = .available
        #expect(await eventually { pipeline.phase.isListening })
    }

    @Test("Wi-Fi that came back during a phone call starts the waiting download when the call ends; still on cellular, it keeps waiting")
    func wifiReturnsDuringCall() async {
        let network = FakeNetworkMonitor(.cellular)
        let (pipeline, engine) = makePipeline(network: network, recovery: AutoRecoveryPolicy())
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)

        pipeline.systemInterruptionChanged(active: true)
        pipeline.systemInterruptionChanged(active: false)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(engine.prepareCount == 0)
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)

        pipeline.systemInterruptionChanged(active: true)
        network.change(to: .wifi)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(engine.prepareCount == 0, "the download took the microphone during the call")

        pipeline.systemInterruptionChanged(active: false)
        #expect(await eventually { pipeline.phase.isListening })
        #expect(engine.prepareCount == 1)
    }

    @Test("a connection change doesn't touch captions that are running or failed for other reasons")
    func unrelatedFailuresIgnored() async {
        let network = FakeNetworkMonitor(.offline)
        let (pipeline, engine) = makePipeline(network: network, pendingDownload: nil)
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.isListening)

        engine.endStream(throwing: TestError())
        await eventually { pipeline.phase.failure != nil }
        network.change(to: .wifi)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(pipeline.phase.failure?.kind == .transcriptionStopped)
        #expect(engine.prepareCount == 1)
    }

    @Test("a stop only a person can fix isn't tried again because the internet came back", arguments: [EngineUnavailability.Kind.homeServerRejected, .cloudKeyNeeded, .cloudOutOfCredit, .modelLoadFailed])
    func personNeededIgnoresConnection(kind: EngineUnavailability.Kind) async {
        let network = FakeNetworkMonitor(.offline)
        let engine = FakeEngine(availability: .unavailable(kind, "needs a person"))
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: network
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == kind)
        #expect(engine.prepareCount == 1)

        engine.availability = .available
        network.change(to: .wifi)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(engine.prepareCount == 1)
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == kind)
    }
}

@Suite("CaptionPipeline model download and free space")
@MainActor
struct CaptionPipelineStorageTests {
    private func makePipeline(storage: FakeStorage?, pendingDownload: Int? = 626, soundDetector: FakeSoundDetector? = nil) -> (CaptionPipeline, FakeEngine, FakeAudioCapturer) {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        engine.pendingDownload = pendingDownload
        var freeSpace: (@Sendable () -> Int64?)?
        if let storage {
            freeSpace = { storage.available() }
        }
        let pipeline = CaptionPipeline(
            audio: audio,
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            soundDetector: soundDetector,
            recovery: AutoRecoveryPolicy(),
            audioWatchdog: .disabled,
            network: FakeNetworkMonitor(.wifi),
            availableStorageBytes: freeSpace
        )
        return (pipeline, engine, audio)
    }

    @Test("a phone without room for the model says so, with how much to free, and doesn't start the download")
    func notEnoughRoom() async {
        let storage = FakeStorage(megabytes: 300)
        let (pipeline, engine, _) = makePipeline(storage: storage)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        let why = pipeline.phase.failure?.engineUnavailability
        #expect(why?.kind == .notEnoughStorage)
        #expect(why?.downloadMegabytes == 626)
        #expect(why?.missingMegabytes == StorageSpaceGate.requiredMegabytes(forDownloadOf: 626) - 300)
        #expect(engine.prepareCount == 0)
        // Retrying on a timer can't free up space.
        #expect(pipeline.scheduledRetry == nil)
        #expect(pipeline.phase.failure?.suggestsOtherEngine == true)
        #expect(pipeline.phase.failure?.isRetryableInApp == true)
    }

    @Test("while the model waits for room on the phone the microphone stays on for sound alerts")
    func soundsWhileWaitingForRoom() async {
        let (pipeline, _, _) = makePipeline(storage: FakeStorage(megabytes: 300), soundDetector: FakeSoundDetector())
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .notEnoughStorage)
        #expect(pipeline.isListeningForSoundsOnly)
    }

    @Test("sound alerts switched off while sounds are the fallback of a failure close the microphone, and on again reopen it")
    func fallbackClosesWithTheSwitch() async {
        let (pipeline, _, audio) = makePipeline(storage: FakeStorage(megabytes: 300), soundDetector: FakeSoundDetector())
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(pipeline.isListeningForSoundsOnly)
        #expect(!pipeline.soundsOnlyChosen)
        var phaseChanges = 0
        pipeline.onPhaseChange = { _ in phaseChanges += 1 }

        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        #expect(!pipeline.isListeningForSoundsOnly)
        #expect(!pipeline.stats.soundDetectionRunning)
        #expect(!pipeline.soundsOnlyShown)
        #expect(audio.calls.last == "stopCapture")
        #expect(phaseChanges == 1)

        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        #expect(await eventually { pipeline.isListeningForSoundsOnly })
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .notEnoughStorage)
    }

    @Test("a microphone that fails to open when alerts come back is tried again by the next switch on")
    func fallbackReopenRetriesAfterAFailedOpen() async {
        let (pipeline, _, audio) = makePipeline(storage: FakeStorage(megabytes: 300), soundDetector: FakeSoundDetector())
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        audio.startError = TestError()
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        #expect(!pipeline.isListeningForSoundsOnly)
        audio.startError = nil
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        #expect(await eventually { pipeline.isListeningForSoundsOnly })
    }

    @Test("alerts switched off in the fallback, then Stop, do not reopen the microphone when they come back")
    func fallbackSwitchedOffThenStopStaysClosed() async {
        let (pipeline, _, _) = makePipeline(storage: FakeStorage(megabytes: 300), soundDetector: FakeSoundDetector())
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        pipeline.stop()
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        try? await Task.sleep(for: .milliseconds(100))
        #expect(!pipeline.isListeningForSoundsOnly)
    }

    @Test("alerts off through a retry that fails again, then on, open the microphone again")
    func fallbackReopensAfterARetryUnderOff() async {
        let (pipeline, _, _) = makePipeline(storage: FakeStorage(megabytes: 300), soundDetector: FakeSoundDetector())
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        await pipeline.retry()
        #expect(!pipeline.isListeningForSoundsOnly)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        #expect(await eventually { pipeline.isListeningForSoundsOnly })
    }

    @Test("captions that fail while alerts are off, then alerts on, open the microphone")
    func fallbackOpensWhenAlertsComeOnAfterTheFailure() async {
        let (pipeline, _, _) = makePipeline(storage: FakeStorage(megabytes: 300), soundDetector: FakeSoundDetector())
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.soundAlerts = SoundAlertPreferences(isEnabled: false)
        await pipeline.start(settings: settings)
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .notEnoughStorage)
        #expect(!pipeline.isListeningForSoundsOnly)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        #expect(await eventually { pipeline.isListeningForSoundsOnly })
    }

    @Test("sound alerts switched off while only sounds are listened for give the classifier no more sound")
    func soundsOnlyStopsWithTheSwitch() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, audio) = makePipeline(storage: FakeStorage(megabytes: 300), soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(pipeline.isListeningForSoundsOnly)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        audio.push([Float](repeating: 0.1, count: 1_024))
        audio.push([Float](repeating: 0.1, count: 1_024))
        try? await Task.sleep(for: .milliseconds(200))
        #expect(detector.chunksSeen == 1)

        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen >= 2 })
    }

    @Test("enough room, nothing to download, an unknown size, or no way to check: it goes ahead")
    func proceeds() async {
        let cases: [(FakeStorage?, Int?)] = [
            (FakeStorage(megabytes: 20_000), 626),
            (FakeStorage(megabytes: 10), nil),
            (FakeStorage(megabytes: 10), 0),
            (FakeStorage(megabytes: nil), 626),
            (nil, 626),
        ]
        for (storage, pending) in cases {
            let (pipeline, engine, _) = makePipeline(storage: storage, pendingDownload: pending)
            defer { pipeline.stop() }
            await pipeline.start(settings: .default)
            #expect(pipeline.phase.isListening)
            #expect(engine.prepareCount == 1)
        }
    }

    @Test("a model compiled on the phone needs room for twice its download, and a return to the app waits for that much")
    func roomForTheCompile() async {
        let storage = FakeStorage(megabytes: 1_400)
        let (pipeline, engine, _) = makePipeline(storage: storage, pendingDownload: 819)
        defer { pipeline.stop() }
        engine.pendingInstall = 1_638
        await pipeline.start(settings: .default)
        let why = pipeline.phase.failure?.engineUnavailability
        #expect(why?.kind == .notEnoughStorage)
        #expect(why?.missingMegabytes == StorageSpaceGate.requiredMegabytes(forDownloadOf: 1_638) - 1_400)
        #expect(engine.prepareCount == 0)

        storage.set(megabytes: Int64(StorageSpaceGate.requiredMegabytes(forDownloadOf: 819) + 10))
        await pipeline.appDidBecomeActive()
        #expect(engine.prepareCount == 0)

        storage.set(megabytes: Int64(StorageSpaceGate.requiredMegabytes(forDownloadOf: 1_638) + 10))
        await pipeline.appDidBecomeActive()
        #expect(pipeline.phase.isListening)
    }

    @Test("coming back to the app after freeing up room starts the download by itself")
    func freedUpRoom() async {
        let storage = FakeStorage(megabytes: 300)
        let (pipeline, engine, audio) = makePipeline(storage: storage)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .notEnoughStorage)

        // Back on screen without having freed anything: stays put, quietly,
        // without even restarting the microphone to find out again.
        let callsBefore = audio.calls.count
        await pipeline.appDidBecomeActive()
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .notEnoughStorage)
        #expect(engine.prepareCount == 0)
        #expect(audio.calls.count == callsBefore)

        storage.set(megabytes: 20_000)
        await pipeline.appDidBecomeActive()
        #expect(pipeline.phase.isListening)
        #expect(engine.prepareCount == 1)
    }

    @Test("coming back to the app leaves every other state alone")
    func otherStatesUntouched() async {
        let (listening, engine, _) = makePipeline(storage: FakeStorage(megabytes: 20_000))
        defer { listening.stop() }
        await listening.start(settings: .default)
        await listening.appDidBecomeActive()
        #expect(listening.phase.isListening)
        #expect(engine.prepareCount == 1)

        let (idle, idleEngine, _) = makePipeline(storage: FakeStorage(megabytes: 20_000))
        defer { idle.stop() }
        await idle.appDidBecomeActive()
        #expect(idle.phase == .idle)
        #expect(idleEngine.prepareCount == 0)
    }
}
