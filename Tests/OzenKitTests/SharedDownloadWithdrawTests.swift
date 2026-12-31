import Foundation
import Testing
@testable import OzenKit

private final class Outcome: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Result<URL, any Error>?
    var value: Result<URL, any Error>? { lock.withLock { stored } }
    func set(_ result: Result<URL, any Error>) { lock.withLock { stored = result } }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = 0
    var value: Int { lock.withLock { stored } }
    func bump() { lock.withLock { stored += 1 } }
}

@MainActor
@Suite("Captions stopping while Settings still downloads the model")
struct SharedDownloadWithdrawTests {
    private let url = URL(fileURLWithPath: "/tmp/ozen-test/model-shared-withdraw")

    private var chosen: AppSettings {
        var settings = AppSettings.default
        settings.engine = .whisperKit
        return settings
    }

    @Test("a caller that withdraws stops waiting at once while the other keeps the download", .timeLimit(.minutes(3)))
    func withdrawEndsOnlyThatWait() async throws {
        let coordinator = DownloadCoordinator()
        let gate = PrepareGate()
        let operation: @Sendable (@escaping @Sendable (Double) -> Void, @escaping @Sendable () -> Void) async throws -> URL = { [url] _, _ in
            await gate.wait()
            return url
        }
        let settings = Task { try await coordinator.run(for: url, owner: "settings", progress: { _ in }, checking: {}, operation) }
        while await coordinator.progress(for: url) == nil { try await Task.sleep(for: .milliseconds(5)) }
        let outcome = Outcome()
        let captions = Task { outcome.set(await Task { try await coordinator.run(for: url, owner: "captions", progress: { _ in }, checking: {}, operation) }.result) }
        while await coordinator.joinCount < 1 { try await Task.sleep(for: .milliseconds(5)) }

        await coordinator.withdraw(for: url, owner: "captions")
        let ended = await eventually(within: .seconds(30)) { outcome.value != nil }
        guard ended, case .failure(let error) = outcome.value else {
            Issue.record("the withdrawn caller kept waiting for the download")
            await gate.open()
            _ = try await settings.value
            await captions.value
            return
        }
        #expect(error is CancellationError)
        #expect(await coordinator.progress(for: url) != nil, "the download ended with Settings still wanting it")

        await gate.open()
        #expect(try await settings.value == url)
        await captions.value
    }

    @Test("after Stop with Settings downloading, the next start gives built-in captions at once and the model is never loaded for the abandoned wait", .timeLimit(.minutes(3)))
    func nextStartDoesNotWaitForTheDownload() async throws {
        let coordinator = DownloadCoordinator()
        let gate = PrepareGate()
        let operation: @Sendable (@escaping @Sendable (Double) -> Void, @escaping @Sendable () -> Void) async throws -> URL = { [url] _, _ in
            await gate.wait()
            return url
        }
        let settings = Task { try await coordinator.run(for: url, owner: "settings", progress: { _ in }, checking: {}, operation) }
        while await coordinator.progress(for: url) == nil { try await Task.sleep(for: .milliseconds(5)) }

        let loads = Counter()
        let model = FakeEngine(kind: .whisperKit)
        model.pendingDownload = 626
        model.duringPrepare = { model.pendingDownload = nil; loads.bump() }
        model.downloadWait = { [url] in
            _ = try await coordinator.run(for: url, owner: "captions", progress: { _ in }, checking: {}, operation)
        }
        model.onCancelDownload = { [url] in await coordinator.withdraw(for: url, owner: "captions") }
        let builtIn = FakeEngine(kind: .appleSpeech)
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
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

        // The fake recognizer is available. Keep the permission timeout out of this
        // test for its full minute, even if the builder delays the fake's answer.
        pipeline.builtInCoverProbeWaitSeconds = 60

        let first = Task { await pipeline.start(settings: chosen) }
        // The model joins Settings behind the built-in captions. Wait for that
        // point before checking the cover, with the download still held shut.
        while await coordinator.joinCount < 1 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await eventually(within: .seconds(30)) { pipeline.phase == .listening })
        #expect(pipeline.activeEngineKind == .appleSpeech)
        pipeline.stop()
        #expect(await eventually(within: .seconds(30)) { model.downloadCancels == 1 })
        #expect(await coordinator.progress(for: url) != nil, "Settings' download ended with Stop")

        let second = Task { await pipeline.start(settings: chosen) }
        let began = await eventually(within: .seconds(30)) { pipeline.phase == .listening && pipeline.activeEngineKind == .appleSpeech }
        #expect(began, "the next start waited for the whole download: \(pipeline.phase)")
        #expect(loads.value == 0, "the abandoned preparation loaded the model")

        await gate.open()
        #expect(try await settings.value == url)
        pipeline.stop()
        _ = await eventually(within: .seconds(30)) { pipeline.phase == .idle }
        await first.value
        await second.value
    }

    @Test("a later start waiting for another load does not show the progress of a download whose caller withdrew", .timeLimit(.minutes(3)))
    func waitingScreenIgnoresAWithdrawnPreparation() async throws {
        let gate = PrepareGate()
        let abandoned = FakeEngine(kind: .whisperKit)
        abandoned.downloadWait = {
            await gate.wait()
            throw CancellationError()
        }
        abandoned.onCancelDownload = { await gate.open() }
        let loading = FakeEngine(kind: .whisperKit)
        let hold = PrepareGate()
        loading.prepareGate = hold
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in settings.whisperModelVariant == "first-model" ? abandoned : loading },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: FakeNetworkMonitor(.wifi)
        )
        var first = chosen
        first.whisperModelVariant = "first-model"
        var second = chosen
        second.whisperModelVariant = "second-model"

        let started = Task { await pipeline.start(settings: first) }
        #expect(await eventually(within: .seconds(30)) { abandoned.prepareCount == 1 })
        pipeline.stop()
        await abandoned.cancelDownload()
        await started.value

        let loader = Task { await pipeline.start(settings: second) }
        #expect(await eventually(within: .seconds(30)) { loading.heldPrepares == 1 })
        pipeline.stop()
        let waiter = Task { await pipeline.start(settings: second) }
        let waiting = EnginePreparationProgress(stage: .loadingModel)
        #expect(await eventually(within: .seconds(30)) { pipeline.phase == .preparingEngine(waiting) })

        abandoned.reportLate(EnginePreparationProgress(stage: .downloadingModel, fraction: 0.5))
        try await Task.sleep(for: .milliseconds(200))
        #expect(pipeline.phase == .preparingEngine(waiting), "the waiting screen showed a withdrawn download: \(pipeline.phase)")

        await hold.open()
        _ = await eventually(within: .seconds(30)) { pipeline.phase == .listening }
        pipeline.stop()
        await loader.value
        await waiter.value
    }
}
