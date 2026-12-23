import Foundation
import Testing
@testable import Ozen
@testable import OzenKit

@Suite("LiveCaptionViewModel opened again after iOS ended the app")
@MainActor
struct OpeningAfterTheAppWasEndedTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-opening-app-\(UUID())", isDirectory: true)

    private func opened(pending: AppAction? = nil) async -> LiveCaptionViewModel {
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in FakeEngine(kind: settings.engine) },
            embedder: FakeEmbedder(),
            soundDetector: FakeSoundDetector()
        )
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: folder.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            synthesizer: FakeSynthesizer(),
            openingChoice: OpeningChoiceStore(fileURL: folder.appendingPathComponent("opening.json"))
        )
        #expect(viewModel.takeFirstAppearance())
        await viewModel.launch(pending: pending)
        return viewModel
    }

    @Test("captions paused by hand stay paused when the app is opened again after iOS ended it")
    func pausedByHandStaysPaused() async {
        let before = await opened()
        #expect(before.phase.isListening)
        await before.togglePause()
        #expect(before.phase == .paused)

        let after = await opened()
        #expect(after.phase == .idle, "the captions started: \(after.phase)")
        #expect(!after.pipeline.isListeningForSoundsOnly)
    }

    @Test("captions stopped with Siri stay stopped when the app is opened again after iOS ended it")
    func stoppedWithSiriStaysStopped() async {
        let before = await opened()
        await before.perform(.stopCaptions)

        let after = await opened()
        #expect(after.phase == .idle, "the captions started: \(after.phase)")
    }

    @Test("a night of sounds only opened after iOS ended the app listens for sounds alone again")
    func soundsOnlyNightComesBack() async {
        let before = await opened()
        await before.listenForSoundsOnly()
        #expect(before.pipeline.isListeningForSoundsOnly)

        let after = await opened()
        #expect(after.pipeline.isListeningForSoundsOnly, "sounds alone did not come back: \(after.phase)")
        #expect(!after.phase.isListening)
    }

    @Test("captions started again after a pause start on their own next time")
    func startedAgainAfterPause() async {
        let before = await opened()
        await before.togglePause()
        await before.togglePause()
        #expect(before.phase.isListening)

        let after = await opened()
        #expect(after.phase.isListening)
    }

    @Test("Start captions from Siri or the Control Center button starts paused captions, and they start on their own after that")
    func startCaptionsShortcutStartsPausedCaptions() async {
        let before = await opened()
        await before.togglePause()

        let asked = await opened(pending: .startCaptions)
        #expect(asked.phase.isListening)

        let after = await opened()
        #expect(after.phase.isListening)
    }

    @Test("a pause older than twelve hours no longer holds, and captions start as usual")
    func oldPauseNoLongerHolds() async {
        OpeningChoiceStore(fileURL: folder.appendingPathComponent("opening.json")).pausedAt = Date().timeIntervalSince1970 - 13 * 60 * 60
        let after = await opened()
        #expect(after.phase.isListening)
    }

    @Test("showing the walkthrough again lets go of the pause")
    func walkthroughAgainForgetsThePause() async {
        let before = await opened()
        await before.togglePause()
        before.showOnboardingAgain()

        let after = await opened()
        #expect(after.phase.isListening)
    }
}
