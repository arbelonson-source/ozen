import Foundation
import Testing
@testable import OzenKit

@Suite("Retrying a failed model download")
struct ModelDownloadRetryTests {
    @Test("a failed row retries only the download, even for another model or during captions")
    func retryOnly() {
        var failed = FailedModelDownloads()
        failed.ended("small", error: URLError(.timedOut))
        for selected in [true, false] {
            for listening in [false, true] {
                #expect(failed.rowAction("small", installed: false, selected: selected, listening: listening) == .retryDownload)
            }
        }
        #expect(failed.rowAction("base", installed: false, selected: false, listening: true) == .confirmSwitch)
        #expect(failed.rowAction("small", installed: true, selected: true, listening: false) == .choose)
    }

    @Test("an explicit switch still chooses a failed recommendation or asks before interrupting captions")
    func explicitSwitch() {
        var failed = FailedModelDownloads()
        failed.ended("small", error: URLError(.timedOut))
        #expect(failed.rowAction("small", installed: false, selected: false, listening: false, explicitSwitch: true) == .choose)
        #expect(failed.rowAction("small", installed: false, selected: false, listening: true, explicitSwitch: true) == .confirmSwitch)
        #expect(failed.rowAction("small", installed: true, selected: false, listening: true, explicitSwitch: true) == .choose)
    }

    @Test("a failed row needs room for the rest of the install, even for the selected model")
    func retrySpace() throws {
        let model = try #require(WhisperModelCatalog.option(for: "small"))
        var failed = FailedModelDownloads()
        failed.ended(model.variant, error: URLError(.timedOut))
        let mb = StorageSpaceGate.bytesPerMegabyte
        let saved = Int64(model.installMegabytes / 2) * mb
        let remaining = model.remainingInstallMegabytes(onDiskBytes: saved)
        let enough = Int64(StorageSpaceGate.requiredMegabytes(forDownloadOf: remaining)) * mb
        func storage(_ bytes: Int64, savedBytes: Int64, installed: Bool = false) -> FailedModelDownloads.RowStorage {
            failed.rowStorage(
                model, installed: installed, selected: true, partial: savedBytes > 0,
                onDiskBytes: savedBytes, availableBytes: bytes
            )
        }
        #expect(storage(enough, savedBytes: 0) == .block)
        #expect(storage(enough - 1, savedBytes: saved) == .block)
        #expect(storage(enough, savedBytes: saved) == .available)
        #expect(storage(0, savedBytes: 0, installed: true) == .available)
    }

    @Test("a download-only retry works during any caption phase and still checks storage and data limits")
    func retryGate() {
        func allowed(_ phase: PipelinePhase, installed: Bool = false, shortfall: Int? = nil,
                     network: NetworkConditions = .wifi, phoneEngine: Bool = true) -> Bool {
            ModelDownloadGate.startsOnPick(
                onPhoneEngine: phoneEngine, phase: phase, installed: installed,
                shortfallMegabytes: shortfall, network: network, allowCellular: false, retryOnly: true
            )
        }

        #expect(allowed(.idle))
        #expect(allowed(.paused))
        #expect(allowed(.listening))
        #expect(allowed(.startingAudio))
        #expect(allowed(.failed(PipelineFailure(kind: .audioSessionFailed, detail: "busy"))))
        #expect(allowed(.listening, phoneEngine: false))
        #expect(!allowed(.paused, installed: true))
        #expect(!allowed(.idle, shortfall: 10))
        #expect(!allowed(.listening, network: .cellular))
        #expect(!allowed(.paused, network: .offline))
    }

    @Test("a deliberate stop when Wi-Fi goes away does not offer a retry")
    func cellularStop() {
        var failed = FailedModelDownloads()
        failed.started("small")
        failed.ended("small", error: CellularDownloadStopped())
        #expect(!failed.hasFailed("small"))
    }

    @Test("a Hebrew-only model no longer offers a retry when the row becomes unavailable")
    func disabledRow() throws {
        let model = try #require(WhisperModelCatalog.options.first { $0.isHebrewOnly })
        var failed = FailedModelDownloads()
        failed.ended(model.variant, error: URLError(.timedOut))
        let disabled = WhisperModelCatalog.isOffLimits(model, for: .english, isSelected: false)
        #expect(!failed.showsRetry(model.variant, disabled: disabled))
        #expect(failed.showsRetry(model.variant, disabled: false))
    }
}
