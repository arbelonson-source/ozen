import Foundation
import Testing
@testable import Ozen
@testable import OzenKit
import OzenPlatform

@MainActor
struct ModelReturnTests {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let network = FakeNetworkMonitor(.cellular)

    private func makeModel() throws -> LiveCaptionViewModel {
        let settings = SettingsStore(fileURL: root.appendingPathComponent("settings.json"))
        var saved = AppSettings.default
        saved.engine = .homeServer
        saved.languageCode = "en"
        saved.whisperModelVariant = "base"
        let slow = LivePassMeasurement(variant: "base", averageSeconds: InferenceCadence.baseSeconds * 1.5, passes: DeviceModelAdvisor.minimumMeasuredPasses)
        saved.deviceModelCheck = DeviceModelCheck(deviceName: DeviceModelTable.currentDeviceName, supported: ["openai_whisper-base", "openai_whisper-small"], measurement: slow, checkedAt: 5)
        try settings.save(saved)
        let models = WhisperModelStore(downloadBase: root)
        for name in ModelFolderInspector.requiredBundles {
            let folder = models.folder(for: "base").appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data([1]).write(to: folder.appendingPathComponent("coremldata.bin"))
        }
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder(), network: network)
        return LiveCaptionViewModel(settingsStore: settings, pipeline: pipeline, modelStore: models)
    }

    @Test(arguments: [false, true])
    func languageWaitsForWiFi(manualPick: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let vm = try makeModel()
        var downloads = [String]()
        vm.downloadModel = { variant, cellular, _, _ in
            #expect(!cellular)
            guard network.current == .wifi else { throw CellularDownloadStopped() }
            downloads.append(variant)
        }
        await vm.setSpokenLanguage(.arabic)
        try await Task.sleep(for: .milliseconds(50))
        try #require(vm.settings.whisperModelVariant == "base")
        if manualPick { await vm.setWhisperModel("base", byHand: true) }
        network.change(to: .wifi)
        network.change(to: .wifi)
        if !manualPick {
            #expect(await eventually(within: .seconds(3)) { vm.settings.whisperModelVariant == "small" })
        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(downloads == (manualPick ? [] : ["small"]))
        #expect(vm.settings.whisperModelVariant == (manualPick ? "base" : "small"))
    }

    @Test func interruptedLanguageDownloadGetsOneRetry() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        network.change(to: .wifi)
        let vm = try makeModel()
        var attempts = 0
        vm.downloadModel = { _, _, _, _ in
            attempts += 1
            if attempts == 1 {
                network.change(to: .offline)
                throw URLError(.networkConnectionLost)
            }
        }
        await vm.setSpokenLanguage(.arabic)
        try #require(await eventually(within: .seconds(3)) { attempts == 1 })
        #expect(!vm.failedModelDownloads.hasFailed("small"))
        network.change(to: .wifi)
        network.change(to: .wifi)
        #expect(await eventually(within: .seconds(3)) { vm.settings.whisperModelVariant == "small" })
        #expect(attempts == 2)
    }

    @Test(arguments: [true, false])
    func onlyRealBackupErrorsShowFailure(cancelled: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        network.change(to: .wifi)
        let vm = try makeModel()
        vm.prepareBackup = { _, _, _, _ in
            if cancelled { throw CancellationError() }
            throw CocoaError(.fileWriteOutOfSpace)
        }
        try #require(vm.downloadBackupModel())
        try #require(await eventually(within: .seconds(3)) { vm.backupModelProgress == nil })
        #expect((vm.backupModelStatus == .failed) == !cancelled)
    }

    @Test(arguments: [false, true])
    func backupContinuesFromPartialProgress(cancelledByNetwork: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        network.change(to: .wifi)
        let vm = try makeModel()
        var attempts = 0
        vm.prepareBackup = { _, _, _, report in
            attempts += 1
            if attempts == 1 {
                report(0.42)
                network.change(to: .cellular)
                if cancelledByNetwork { throw URLError(.cancelled) }
                throw CellularDownloadStopped()
            }
        }
        try #require(vm.downloadBackupModel())
        try #require(await eventually(within: .seconds(3)) { attempts == 1 })
        await Task.yield()
        #expect(vm.backupModelProgress == 0.42)
        #expect(vm.backupModelStatus == .waitingForWiFi)
        network.change(to: .wifi)
        #expect(vm.backupModelStatus != .failed)
        #expect(await eventually(within: .seconds(3)) { attempts == 2 && vm.backupModelProgress == nil })
    }
}

@MainActor
private final class RetryClock {
    var delays: [Int] = []
    var wake: AsyncStream<Void>.Continuation?

    func sleep(_ seconds: Int) async throws {
        let (ticks, signal) = AsyncStream.makeStream(of: Void.self)
        wake = signal
        delays.append(seconds)
        defer { wake = nil }
        for await _ in ticks {}
        try Task.checkCancellation()
    }
}

extension ModelReturnTests {
    @Test(arguments: [
        ([0.2, 0.2], [5, 15]),
        ([0.2, 0.2, 0.2, 0.2, 0.2], [5, 15, 30, 60, 60]),
        ([0.2, 0.2, 0.6, 0.2, 0.6], [5, 15, 5, 15, 30])
    ])
    func retriesOnUnchangedWiFi(progress: [Double], delays: [Int]) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        network.change(to: .wifi)
        let vm = try makeModel()
        let clock = RetryClock()
        vm.downloadSleep = clock.sleep
        var attempts = 0
        vm.prepareBackup = { _, _, _, report in
            attempts += 1
            if attempts <= delays.count {
                report(progress[attempts - 1])
                throw URLError(.networkConnectionLost)
            }
        }
        try #require(vm.downloadBackupModel())
        for index in delays.indices {
            try #require(await eventually(within: .seconds(2)) { clock.delays.count == index + 1 })
            #expect(clock.delays[index] == delays[index])
            #expect(attempts == index + 1)
            #expect(vm.backupModelStatus == .retrying)
            clock.wake?.finish()
        }
        #expect(await eventually(within: .seconds(2)) { vm.backupModelProgress == nil })
        #expect(attempts == delays.count + 1)
    }

    @Test func cancellingWhileWaitingStopsTheTimer() async throws {
        let clock = RetryClock()
        let pipeline = makePipeline().0
        var attempts = 0
        let download = Task {
            try await ModelDownloadRecovery.run(on: pipeline, allowCellular: false, sleep: clock.sleep) { _, _ in
                attempts += 1
                throw URLError(.networkConnectionLost)
            }
        }
        defer { download.cancel() }
        try #require(await eventually(within: .seconds(2)) { clock.wake != nil })
        download.cancel()
        try #require(await eventually(within: .seconds(2)) { clock.wake == nil })
        do {
            try await download.value
            Issue.record("Cancelled download finished")
        } catch is CancellationError {}
        #expect(attempts == 1)
    }

    @Test(arguments: ["delete", "change", "network"])
    func interruptRetry(action: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        network.change(to: .wifi)
        let vm = try makeModel()
        let clock = RetryClock()
        vm.downloadSleep = clock.sleep
        var attempts = 0
        vm.prepareBackup = { _, _, _, _ in
            attempts += 1
            if attempts == 1 { throw URLError(.networkConnectionLost) }
        }
        try #require(vm.downloadBackupModel())
        try #require(await eventually(within: .seconds(2)) { clock.wake != nil })
        if action == "delete" { vm.modelBeingDeleted("base") }
        if action == "change" { await vm.setWhisperModel("small", byHand: true) }
        if action == "network" {
            network.change(to: .offline)
            #expect(vm.backupModelStatus == .offline)
            network.change(to: .wifi)
        }
        #expect(await eventually(within: .seconds(2)) { clock.wake == nil && vm.backupModelProgress == nil })
        #expect(attempts == (action == "network" ? 2 : 1))
    }
}
