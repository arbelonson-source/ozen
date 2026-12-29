import Foundation
import Testing
@testable import Ozen
@testable import OzenKit

@Suite("Status line while only sounds are listened for")
@MainActor
struct SoundsOnlyPresentationTests {
    @Test("paused and idle say sounds only, and a tap brings captions back")
    func titleDetailAndTap() {
        let paused = PhasePresentation(phase: .paused, engine: nil, interruptedBySystem: false, soundsOnly: true)
        #expect(paused.title == "מאזינה לצלילים בלבד")
        #expect(paused.detail == "הקישו כדי להחזיר כתוביות")
        #expect(paused.action == .resume)
        let idle = PhasePresentation(phase: .idle, engine: nil, interruptedBySystem: false, soundsOnly: true)
        #expect(idle.title == paused.title)
        #expect(idle.action == .start)
        #expect(paused.detailFitsInStatus)
    }

    @Test("without sounds only the status is as before, and a call still says so")
    func otherwiseUnchanged() {
        #expect(PhasePresentation(phase: .paused, engine: nil, interruptedBySystem: false).title == "מושהה")
        #expect(PhasePresentation(phase: .idle, engine: nil, interruptedBySystem: false).title == "הכתוביות כבויות")
        #expect(PhasePresentation(phase: .paused, engine: nil, interruptedBySystem: true, soundsOnly: true).title != "מאזינה לצלילים בלבד")
    }

    private func makeModel(_ audio: FakeAudioCapturer, engine: FakeEngine) -> LiveCaptionViewModel {
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder(),
            soundDetector: FakeSoundDetector(), audioWatchdog: .disabled
        )
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-night-\(UUID()).json")
        return LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: file), pipeline: pipeline, reclaimAudioSession: { true }
        )
    }

    @Test("A call and a lost microphone offer another try for sounds alone", .timeLimit(.minutes(1)), arguments: [false, true])
    func interruptedNight(fromCaptions: Bool) async throws {
        let audio = FakeAudioCapturer()
        let engine = FakeEngine()
        let model = makeModel(audio, engine: engine)
        let pipeline = model.pipeline
        let screen = LiveCaptionView(viewModel: model)
        let automatic = PrepareGate()
        pipeline.soundsOnlyRetryWait = { _ in await automatic.wait() }
        defer {
            pipeline.stop()
            Task { await automatic.open() }
        }
        if fromCaptions { await model.start() }
        await model.listenForSoundsOnly()
        try #require(model.isListeningForSoundsOnly)
        #expect(model.phase == (fromCaptions ? .paused : .idle))
        let prepares = engine.prepareCount

        model.systemInterruptionChanged(began: true)
        #expect(!audio.isCapturing && !model.isListeningForSoundsOnly)
        let call = screen.presentation
        #expect(call.title == "ההתראות על צלילים מושהות בגלל שיחה או אפליקציה אחרת")
        #expect(call.detail == "הן ימשיכו לבד כשהמיקרופון יתפנה")
        #expect(call.actionLabel == "נסו שוב")
        screen.perform(call.action)
        try #require(await eventually(within: .seconds(5)) { model.isListeningForSoundsOnly })

        let beforeLoss = screen.presentation.action
        audio.onCaptureLost?()
        #expect(!audio.isCapturing && !model.isListeningForSoundsOnly)
        let waiting = screen.presentation
        #expect(waiting.title == "ההתראות על צלילים מופעלות מחדש")
        #expect(waiting.actionLabel == "נסו שוב")
        #expect(waiting.tint == .orange)
        #expect(screen.welcomeMode == .other)

        audio.startError = NSError(domain: "FakeAudio", code: 5)
        let attempts = audio.preparedFor.count
        screen.perform(beforeLoss)
        screen.perform(waiting.action)
        try #require(await eventually(within: .seconds(5)) {
            audio.preparedFor.count > attempts && pipeline.soundsOnlyRetryTask != nil
        })
        #expect(!audio.isCapturing && pipeline.soundsOnlyShown)
        #expect(screen.presentation.title == waiting.title)
        audio.startError = nil
        if fromCaptions {
            await automatic.open()
        } else {
            screen.perform(waiting.action)
        }
        try #require(await eventually(within: .seconds(5)) { model.isListeningForSoundsOnly })
        #expect(audio.isCapturing && !model.isListening)
        #expect(pipeline.soundsOnlyShown && engine.prepareCount == prepares)
        #expect(screen.presentation.title == "מאזינה לצלילים בלבד")
        #expect(screen.presentation.action == (fromCaptions ? .resume : .start))
        screen.perform(screen.presentation.action)
        #expect(await eventually(within: .seconds(5)) { model.isListening && !pipeline.soundsOnlyShown })
    }

    @Test("A night requested during a call takes priority only while sound alerts are enabled", arguments: [false, true])
    func pendingNight(duringCaptions: Bool) async throws {
        let model = makeModel(FakeAudioCapturer(), engine: FakeEngine())
        defer { model.pipeline.stop() }
        let screen = LiveCaptionView(viewModel: model)
        if duringCaptions { await model.start() }
        model.systemInterruptionChanged(began: true)
        let ordinary = screen.presentation
        #expect(ordinary.action == (duringCaptions ? .resume : .start))
        await model.listenForSoundsOnly()
        try #require(model.pipeline.soundsOnlyWaitsForCall && !model.isListeningForSoundsOnly)
        Localization.$override.withValue(.english) {
            #expect(screen.presentation.title == "Sound alerts paused for a call or another app")
            #expect(screen.presentation.actionLabel == "Try again")
        }
        model.soundAlertPreferences.isEnabled = false
        #expect(screen.presentation.title == ordinary.title)
        #expect(screen.presentation.action == ordinary.action)
        model.soundAlertPreferences.isEnabled = true
        #expect(screen.presentation.title == ordinary.title)
        #expect(screen.presentation.action == ordinary.action)
    }
}
