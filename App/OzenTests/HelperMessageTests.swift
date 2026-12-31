import Foundation
import Testing
@testable import Ozen
@testable import OzenKit

@Suite("Writing to whoever set up the phone")
@MainActor
struct HelperMessageTests {
    @Test("the button is there while the phone covers for a cloud with no credit left, only with a number, and the number is kept")
    func coveringForTheCloud() async throws {
        let cloud = FakeEngine(kind: .cloud)
        let phone = FakeEngine(kind: .whisperKit)
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .cloud ? cloud : phone },
            embedder: FakeEmbedder(),
            recovery: .disabled
        )
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-helper-\(UUID())", isDirectory: true)
        let store = SettingsStore(fileURL: directory.appendingPathComponent("settings.json"))
        var settings = AppSettings.default
        settings.engine = .cloud
        try store.save(settings)
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline)
        viewModel.helperPhone = "050-123-4567"
        let file = directory.appendingPathComponent("settings.json")
        let local = directory.appendingPathComponent("settings.helper", isDirectory: true)
        #expect(try local.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #expect(try !Data(contentsOf: file).contains(Data(viewModel.helperPhone.utf8)))
        #expect(store.load().helperPhone == viewModel.helperPhone)
        #expect(viewModel.helperMessageURL == nil)

        await viewModel.start()
        cloud.endStream(throwing: EngineUnavailability(kind: .cloudOutOfCredit, detail: "402"))
        #expect(await eventually { pipeline.isCoveringForCloud && pipeline.phase.isListening })
        #expect(viewModel.helperMessageURL?.absoluteString.hasPrefix("sms:0501234567&body=") == true)

        viewModel.helperPhone = ""
        #expect(viewModel.helperMessageURL == nil)
    }
}
