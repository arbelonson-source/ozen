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

        let restarting = Task { await pipeline.restart(settings: chosen(language)) }
        #expect(await eventually { pipeline.stats.engineRestarts >= 1 || pipeline.activeSettings?.spokenLanguage == language }, "\(name): captions never started again")
        let captions = await eventually(within: .seconds(3)) {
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
