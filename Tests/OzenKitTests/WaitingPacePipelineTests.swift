import Foundation
import Testing
@testable import OzenKit

@MainActor
@Suite("Captions waiting for the home computer or the cloud ask less often out of sight")
struct WaitingPacePipelineTests {
    private func pipeline(_ chosen: FakeEngine, network: FakeNetworkMonitor? = nil) -> CaptionPipeline {
        let phone = FakeEngine(kind: .whisperKit)
        phone.pendingDownload = 819
        return CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .whisperKit ? phone : chosen },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled,
            network: network
        )
    }

    private func settings(_ engine: TranscriptionEngineKind) -> AppSettings {
        var settings = AppSettings.default
        settings.engine = engine
        settings.homeServerAddress = "10.0.0.5"
        return settings
    }

    private func asleepComputer() -> FakeEngine {
        FakeEngine(kind: .homeServer, availability: .unavailable(.homeServerUnreachable, "asleep"))
    }

    private func downCloud() -> FakeEngine {
        FakeEngine(kind: .cloud, availability: .unavailable(.temporarilyUnavailable, "test"))
    }

    private func waiting(_ captions: CaptionPipeline, _ chosen: FakeEngine) async -> Bool {
        var started = false
        captions.onEvent = { event in
            if event.description.hasPrefix("waiting for") { started = true }
        }
        await captions.start(settings: settings(chosen.kind))
        return await eventually { started }
    }

    @Test("out of sight the checks of the home computer come further apart")
    func backsOff() async throws {
        let server = asleepComputer()
        let captions = pipeline(server)
        captions.homeServerWaitSeconds = 0.05
        captions.waitingSteadySeconds = 0.1
        captions.waitingLongestSeconds = 60
        #expect(await waiting(captions, server))
        let before = server.prepareCount
        try await Task.sleep(for: .milliseconds(1500))
        #expect(server.prepareCount - before <= 8)
        captions.stop()
    }

    @Test("while someone watches the captions the checks keep their first pace")
    func watchedKeepsThePace() async {
        let server = asleepComputer()
        let captions = pipeline(server)
        captions.homeServerWaitSeconds = 0.05
        captions.waitingSteadySeconds = 0.1
        captions.waitingLongestSeconds = 60
        captions.watched = true
        #expect(await waiting(captions, server))
        let before = server.prepareCount
        #expect(await eventually { server.prepareCount - before >= 20 })
        captions.stop()
    }

    @Test("captions coming back in sight ask the cloud at once")
    func backInSight() async {
        let cloud = downCloud()
        let captions = pipeline(cloud)
        captions.cloudWaitSeconds = 600
        #expect(await waiting(captions, cloud))
        cloud.availability = .available
        captions.watched = true
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .cloud })
        captions.stop()
    }

    @Test("joining another network asks the cloud at once")
    func newNetwork() async {
        let cloud = downCloud()
        let network = FakeNetworkMonitor(.cellular)
        let captions = pipeline(cloud, network: network)
        captions.cloudWaitSeconds = 600
        #expect(await waiting(captions, cloud))
        cloud.availability = .available
        network.change(to: .wifi)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .cloud })
        captions.stop()
    }

    @Test("a new connection during the cloud wait after a failed restart starts the saved pace over")
    func nudgeResetsTheSavedPace() async throws {
        let cloud = FakeEngine(kind: .cloud, availability: .unavailable(.temporarilyUnavailable, "test"))
        cloud.connects = true
        let network = FakeNetworkMonitor(.wifi)
        let captions = pipeline(cloud, network: network)
        captions.cloudWaitSeconds = 1.0
        let waits = ManualTicks()
        captions.waitingSleep = { await waits.sleep($0) }
        var started = false
        captions.onEvent = { event in
            if event.description.hasPrefix("waiting for") { started = true }
        }
        var noComputer = settings(.cloud)
        noComputer.homeServerAddress = ""
        await captions.start(settings: noComputer)
        #expect(await eventually { started })
        cloud.availability = .available
        #expect(await eventually { waits.sleepers == 1 })
        waits.releaseOldest()
        #expect(await eventually { cloud.streamsStarted >= 1 })
        cloud.endStream(throwing: CloudSpeechError.serverTrouble(status: 500))
        #expect(await eventually { captions.phase.failure != nil && (captions.cloudWaitPace?.paced ?? 0) > 0 })
        cloud.availability = .unavailable(.temporarilyUnavailable, "test")
        #expect(await eventually { waits.sleepers == 1 })
        network.change(to: .cellular)
        #expect(await eventually { captions.cloudWaitPace?.paced == 0 })
        captions.stop()
    }
}
