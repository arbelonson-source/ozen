import Foundation
import Testing
@testable import OzenKit

@MainActor
@Suite("A starter whose download the connection cut off is tried again when the connection returns")
struct StarterRetryTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/starter-retry.json")

    private func table() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
    }

    private func chosen(mobileData: Bool) -> AppSettings {
        var settings = AppSettings.default
        settings.engine = .whisperKit
        settings.spokenLanguage = .english
        settings.whisperModelVariant = "large-v3-v20240930_626MB"
        settings.allowCellularModelDownload = mobileData
        return settings
    }

    private func cutOff() -> EngineAvailability {
        .unavailable(EngineUnavailability(kind: .modelDownloadFailed, detail: "the connection was lost", connectionLost: true))
    }

    private func conditions(_ name: String) -> NetworkConditions? {
        switch name {
        case "offline": .offline
        case "wifi": .wifi
        case "mobile": .cellular
        default: nil
        }
    }

    private func isDownloading(_ phase: PipelinePhase) -> Bool {
        if case .preparingEngine = phase { true } else { false }
    }

    private func runCase(_ entry: [String: Any], starterMegabytes: Int, chosenMegabytes: Int) async {
        let name = entry["name"] as! String
        let monitor = FakeNetworkMonitor(.wifi)
        let storage = FakeStorage(megabytes: nil)
        let builtIn = FakeEngine(kind: .appleSpeech, availability: .unavailable(.languageNotSupportedOnDevice, "no on-device language"))
        let starter = FakeEngine(kind: .whisperKit)
        starter.pendingDownload = starterMegabytes
        let model = FakeEngine(kind: .whisperKit)
        model.pendingDownload = chosenMegabytes
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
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
        pipeline.starterCoversFirstDownload = true
        var gates: [PrepareGate] = []
        var running: [Task<Void, Never>] = []
        let settings = chosen(mobileData: entry["mobileData"] as? Bool ?? false)

        func sees(_ what: String) -> Bool {
            switch what {
            case "starter": pipeline.phase == .listening && pipeline.coversWithStarter && model.heldPrepares == 1
            case "chosenDownload": isDownloading(pipeline.phase) && !pipeline.isCoveringForCloud && model.heldPrepares == 1
            case "downloadFailed": pipeline.phase.failure?.engineUnavailability?.kind == .modelDownloadFailed
            case "waitingForWiFi": pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi
            default: false
            }
        }

        for step in entry["steps"] as! [[String: Any]] {
            switch step["op"] as! String {
            case "starterDownload":
                var then: (@MainActor @Sendable () -> Void)?
                switch step["ends"] as! String {
                case "works":
                    starter.availability = .available
                    then = { starter.pendingDownload = nil }
                case "cutOff":
                    starter.availability = cutOff()
                case "damaged":
                    starter.availability = .unavailable(.modelDownloadFailed, "the file did not arrive as published")
                case "cannotLoad":
                    starter.availability = .unavailable(.modelLoadFailed, "the file can't be read")
                default:
                    Issue.record("\(name): unknown step \(step)")
                }
                let after = then
                let meanwhile = (step["connectionMeanwhile"] as? [String] ?? []).compactMap(conditions)
                if meanwhile.isEmpty {
                    starter.duringPrepare = after
                } else {
                    starter.duringPrepare = {
                        starter.duringPrepare = after
                        for conditions in meanwhile { monitor.change(to: conditions) }
                        after?()
                    }
                }
            case "chosenDownload":
                switch step["ends"] as! String {
                case "goesOn":
                    let gate = PrepareGate()
                    gates.append(gate)
                    model.prepareGate = gate
                    model.availability = .available
                    model.duringPrepare = { model.pendingDownload = nil }
                case "cutOff":
                    model.prepareGate = nil
                    model.availability = cutOff()
                    model.duringPrepare = nil
                default:
                    Issue.record("\(name): unknown step \(step)")
                }
            case "left":
                starter.pendingDownload = step["starter"] as? Int
                model.pendingDownload = step["chosen"] as? Int
            case "free":
                storage.set(megabytes: Int64(step["megabytes"] as! Int))
            case "start":
                running.append(Task { await pipeline.start(settings: settings) })
            case "retryTap":
                running.append(Task { await pipeline.retryAfterTap() })
            case "timedRetry":
                running.append(Task { await pipeline.retry() })
            case "connection":
                if let conditions = conditions(step["to"] as! String) {
                    monitor.change(to: conditions)
                } else {
                    Issue.record("\(name): unknown step \(step)")
                }
            case "sees":
                let what = step["what"] as! String
                #expect(await eventually { sees(what) }, "\(name): expected \(what), got \(pipeline.phase), starter cover \(pipeline.coversWithStarter)")
            case "tried":
                let starterTries = step["starter"] as! Int
                let chosenTries = step["chosen"] as! Int
                _ = await eventually { starter.prepareCount == starterTries && model.prepareCount == chosenTries }
                try? await Task.sleep(for: .milliseconds(300))
                #expect(starter.prepareCount == starterTries, "\(name): the starter's download was tried \(starter.prepareCount) times, not \(starterTries)")
                #expect(model.prepareCount == chosenTries, "\(name): the chosen model's download was tried \(model.prepareCount) times, not \(chosenTries)")
            default:
                Issue.record("\(name): unknown step \(step)")
            }
        }
        pipeline.stop()
        for gate in gates { await gate.open() }
        for task in running { await task.value }
    }

    @Test("the chosen model counts as further along by the same rule on both phones")
    func furtherAlongRows() throws {
        let rows = try table()["furtherAlong"] as! [[String: Any]]
        #expect(rows.count >= 8)
        for row in rows {
            let answer = StarterModel.chosenIsFurtherAlong(chosenLeftMegabytes: row["chosenLeft"] as! Int, starterLeftMegabytes: row["starterLeft"] as? Int)
            #expect(answer == row["expect"] as! Bool, "\(row["why"] as! String)")
        }
    }

    @Test("the starter comes back, or stays out, the same way in every shared case", .timeLimit(.minutes(5)))
    func sharedRetryCases() async throws {
        let table = try table()
        let cases = table["cases"] as! [[String: Any]]
        #expect(cases.count >= 17)
        for entry in cases {
            await runCase(entry, starterMegabytes: table["starterMegabytes"] as! Int, chosenMegabytes: table["chosenMegabytes"] as! Int)
        }
    }
}
