import Foundation
import Testing
@testable import OzenKit

@MainActor
@Suite("Cloud captions handing over to the home computer when the phone has no model")
struct CloudCoverHomeComputerTests {
    private func pipeline(cloud: FakeEngine, phone: FakeEngine, home: FakeEngine) -> CaptionPipeline {
        CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: {
                switch $0.engine {
                case .cloud: cloud
                case .homeServer: home
                default: phone
                }
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
    }

    private func settings(paired: Bool = true) -> AppSettings {
        var settings = AppSettings.default
        settings.engine = .cloud
        if paired { settings.homeServerAddress = "wss://192.168.1.20:8765" }
        return settings
    }

    private func engines(phoneInstalled: Bool, homeAnswers: Bool = true) -> (cloud: FakeEngine, phone: FakeEngine, home: FakeEngine) {
        let cloud = FakeEngine(kind: .cloud)
        let phone = FakeEngine(kind: .whisperKit)
        if !phoneInstalled { phone.pendingDownload = 800 }
        let home = FakeEngine(kind: .homeServer, availability: homeAnswers ? .available : .unavailable(.homeServerUnreachable, "no answer"))
        return (cloud, phone, home)
    }

    @Test("a lost home connection names the computer and the phone in diagnostics")
    func computerToPhone() async {
        let (cloud, phone, home) = engines(phoneInstalled: true)
        let captions = pipeline(cloud: cloud, phone: phone, home: home)
        defer { captions.stop() }
        var chosen = settings()
        chosen.engine = .homeServer
        await captions.start(settings: chosen)
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
        home.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "connection lost"))
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
        #expect(captions.eventLog.events.contains { $0.kind == .note("home computer unavailable, trying the phone's own model") })
    }

    @Test("no internet and no phone model: the paired home computer carries on")
    func homeComputerCovers() async {
        let (cloud, phone, home) = engines(phoneInstalled: false)
        let captions = pipeline(cloud: cloud, phone: phone, home: home)
        defer { captions.stop() }
        await captions.start(settings: settings())
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .cloud })
        cloud.endStream(throwing: EngineUnavailability(kind: .noInternet, detail: "connection lost"))
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .homeServer })
        #expect(captions.isCoveringForCloud)
        #expect(captions.coverReason == .noInternet)
        #expect(captions.eventLog.events.contains { $0.kind == .note("cloud unavailable, trying the home computer") })
        #expect(phone.prepareCount == 0)
    }

    @Test("holding a crashed backup leaves the paired computer and other phone models available")
    func onlyTheCrashedBackupIsHeld() async {
        for sameModel in [true, false] {
            let (cloud, phone, home) = engines(phoneInstalled: true)
            let captions = pipeline(cloud: cloud, phone: phone, home: home)
            defer { captions.stop() }
            var chosen = settings()
            chosen.whisperModelVariant = sameModel ? "base" : "small"
            captions.heldBackupVariant = "base"
            await captions.start(settings: chosen)
            #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .cloud })
            cloud.endStream(throwing: EngineUnavailability(kind: .noInternet, detail: "connection lost"))
            let expected: TranscriptionEngineKind = sameModel ? .homeServer : .whisperKit
            #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == expected })
            #expect((phone.prepareCount == 0) == sameModel)
        }
    }

    @Test("the cloud answering again takes captions back from the home computer")
    func cloudComesBack() async {
        let (cloud, phone, home) = engines(phoneInstalled: false)
        let captions = pipeline(cloud: cloud, phone: phone, home: home)
        defer { captions.stop() }
        captions.cloudRecheckSeconds = 0.05
        captions.homeServerSwitchBackQuietSeconds = 0
        await captions.start(settings: settings())
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .cloud })
        cloud.endStream(throwing: EngineUnavailability(kind: .noInternet, detail: "connection lost"))
        #expect(await eventually { captions.activeEngineKind == .homeServer })
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .cloud })
        #expect(!captions.isCoveringForCloud)
        #expect(captions.coverReason == nil)
    }

    @Test("without a paired home computer nothing covers, as before")
    func notPairedIsAsBefore() async {
        let (cloud, phone, home) = engines(phoneInstalled: false)
        let captions = pipeline(cloud: cloud, phone: phone, home: home)
        defer { captions.stop() }
        await captions.start(settings: settings(paired: false))
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .cloud })
        cloud.endStream(throwing: EngineUnavailability(kind: .noInternet, detail: "connection lost"))
        #expect(await eventually { captions.phase.failure?.engineUnavailability?.kind == .noInternet })
        #expect(!captions.isCoveringForCloud)
        #expect(home.prepareCount == 0)
    }

    @Test("a home computer that does not answer is not started")
    func unreachableHomeComputerIsSkipped() async {
        let (cloud, phone, home) = engines(phoneInstalled: false, homeAnswers: false)
        let captions = pipeline(cloud: cloud, phone: phone, home: home)
        defer { captions.stop() }
        await captions.start(settings: settings())
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .cloud })
        cloud.endStream(throwing: EngineUnavailability(kind: .noInternet, detail: "connection lost"))
        #expect(await eventually { captions.phase.failure?.engineUnavailability?.kind == .noInternet })
        #expect(!captions.isCoveringForCloud)
        #expect(captions.activeEngineKind != .homeServer)
    }

    @Test("a phone model that is installed still covers first")
    func phoneModelFirst() async {
        let (cloud, phone, home) = engines(phoneInstalled: true)
        let captions = pipeline(cloud: cloud, phone: phone, home: home)
        defer { captions.stop() }
        await captions.start(settings: settings())
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .cloud })
        cloud.endStream(throwing: EngineUnavailability(kind: .noInternet, detail: "connection lost"))
        #expect(await eventually { captions.phase == .listening && captions.activeEngineKind == .whisperKit })
        #expect(captions.isCoveringForCloud)
        #expect(captions.eventLog.events.contains { $0.kind == .note("cloud unavailable, trying the phone's own model") })
        #expect(home.prepareCount == 0)
    }

    @Test("a missing key is for a person to fix: the home computer does not quietly cover it")
    func keyProblemsAreNotCovered() async {
        let (cloud, phone, home) = engines(phoneInstalled: false)
        cloud.availability = .unavailable(.cloudKeyNeeded, "no key")
        let captions = pipeline(cloud: cloud, phone: phone, home: home)
        defer { captions.stop() }
        await captions.start(settings: settings())
        #expect(await eventually { captions.phase.failure?.engineUnavailability?.kind == .cloudKeyNeeded })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(!captions.isCoveringForCloud)
        #expect(home.prepareCount == 0)
    }
}
