import Foundation
import Testing
@testable import Ozen
@testable import OzenKit

@Suite("LiveCaptionViewModel opened again after iOS ended the app")
@MainActor
struct OpeningAfterTheAppWasEndedTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-opening-app-\(UUID())", isDirectory: true)

    private var openingFile: URL { folder.appendingPathComponent("opening.json") }
    private var journalFile: URL { folder.appendingPathComponent("journal.log") }

    /// One run of the app: a new view model that knows only what the files
    /// in `folder` say, as after iOS ended the app. `beforeLaunch` sets the
    /// phone up (a call under way, instant retries) before the caption
    /// screen's first appearance.
    private func opened(
        pending: AppAction? = nil,
        audio: FakeAudioCapturer = FakeAudioCapturer(),
        disk: OpeningChoiceDisk = .standard,
        pipeline suppliedPipeline: CaptionPipeline? = nil,
        beforeLaunch: (LiveCaptionViewModel) -> Void = { _ in }
    ) async -> LiveCaptionViewModel {
        let pipeline = suppliedPipeline ?? CaptionPipeline(
            audio: audio,
            engineFactory: { settings in FakeEngine(kind: settings.engine) },
            embedder: FakeEmbedder(),
            soundDetector: FakeSoundDetector()
        )
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: folder.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            synthesizer: FakeSynthesizer(),
            journal: SessionJournal(fileURL: journalFile),
            openingChoice: OpeningChoiceStore(fileURL: openingFile, disk: disk)
        )
        beforeLaunch(viewModel)
        #expect(viewModel.takeFirstAppearance())
        await viewModel.launch(pending: pending)
        return viewModel
    }

    /// What the file on the phone says, read afresh.
    private func onDisk() -> OpeningChoiceStore {
        OpeningChoiceStore(fileURL: openingFile)
    }

    private func refusedMicrophone() -> FakeAudioCapturer {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        audio.prepareError = NSError(domain: "AVAudioSession", code: 561_017_449)
        return audio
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

    @Test("Only an explicit choice keeps sound alerts alone once the phone has room for captions", arguments: [false, true])
    func soundsDuringStorageWait(choose: Bool) async throws {
        let storage = FakeStorage(megabytes: 300)
        let engine = FakeEngine()
        engine.pendingDownload = 626
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder(),
            soundDetector: FakeSoundDetector(), audioWatchdog: .disabled,
            network: FakeNetworkMonitor(.wifi), availableStorageBytes: { storage.available() }
        )
        defer { pipeline.stop() }
        let model = await opened(pipeline: pipeline)
        try #require(model.phase.failure?.engineUnavailability?.kind == .notEnoughStorage)
        try #require(model.isListeningForSoundsOnly && !pipeline.soundsOnlyChosen)
        #expect(model.canChooseSoundsOnly)
        #expect(!onDisk().soundsOnlyChosen)
        #expect(model.soundsOnlyStarts == 0)
        if choose {
            await model.listenForSoundsOnly()
            #expect(!model.canChooseSoundsOnly)
            let starts = audio.calls.filter { $0 == "startCapture" }.count
            await model.listenForSoundsOnly()
            #expect(audio.calls.filter { $0 == "startCapture" }.count == starts)
        }

        storage.set(megabytes: 20_000)
        await pipeline.appDidBecomeActive()
        #expect(model.phase.isListening == !choose)
        #expect(model.isListeningForSoundsOnly == choose)
        #expect(pipeline.soundsOnlyChosen == choose)
        #expect(onDisk().soundsOnlyChosen == choose)
        #expect(model.soundsOnlyStarts == (choose ? 1 : 0))
        #expect(engine.prepareCount == (choose ? 0 : 1))
        #expect(audio.isCapturing)
    }

    @Test("A sounds-only tap waiting for a fit measurement belongs to the current captions", arguments: [false, true])
    func delayedSoundsOnlyTap(restart: Bool) async throws {
        let audio = FakeAudioCapturer()
        let engine = FakeEngine()
        let gate = PrepareGate()
        let waiting = TestSwitch(false)
        engine.duringFitMeasurement = {
            guard !waiting.isOn else { return }
            waiting.isOn = true
            await gate.wait()
        }
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder(),
            soundDetector: FakeSoundDetector(), audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        let model = await opened(pipeline: pipeline)
        try #require(model.phase.isListening && model.canChooseSoundsOnly)

        let choosing = Task { await model.listenForSoundsOnly() }
        let held = await eventually { waiting.isOn }
        if held, restart {
            await model.perform(.stopCaptions)
            #expect(model.phase == .idle)
            #expect(!audio.isCapturing)
            await model.perform(.startCaptions)
            #expect(model.phase.isListening)
        }
        await gate.open()
        await choosing.value
        try #require(held)
        #expect(model.phase.isListening == restart)
        #expect(model.isListeningForSoundsOnly == !restart)
        #expect(pipeline.soundsOnlyChosen == !restart)
        #expect(onDisk().soundsOnlyChosen == !restart)
        #expect(model.soundsOnlyStarts == (restart ? 0 : 1))
        #expect(audio.isCapturing)
    }

    @Test("The sounds-only button stays available during caption setup but waits for its own microphone")
    func soundsOnlyButtonDuringSetup() async throws {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        audio.holdPrepare = true
        let model = await opened(pending: .stopCaptions, audio: audio)
        defer {
            audio.holdPrepare = false
            audio.releasePrepare()
            model.pipeline.stop()
        }
        let starting = Task { await model.start() }
        try #require(await eventually { audio.isHoldingPrepare && model.phase.isTransitioning })
        #expect(model.canChooseSoundsOnly)
        audio.holdPrepare = false
        audio.releasePrepare()
        await starting.value
        await model.perform(.stopCaptions)

        audio.holdPrepare = true
        let choosing = Task { await model.listenForSoundsOnly() }
        try #require(await eventually { audio.isHoldingPrepare })
        #expect(!model.canChooseSoundsOnly)
        #expect(model.soundsOnlyStarts == 0)
        audio.holdPrepare = false
        await model.listenForSoundsOnly()
        audio.releasePrepare()
        await choosing.value
        #expect(!model.canChooseSoundsOnly)
        #expect(model.soundsOnlyStarts == 1)
        #expect(model.isListeningForSoundsOnly)
        #expect(audio.preparedFor.count == 2)
        await model.perform(.stopCaptions)
        #expect(model.canChooseSoundsOnly)
        #expect(!audio.isCapturing)
    }

    @Test("A choice waiting for a call cannot be made twice and Stop cancels it")
    func soundsOnlyButtonDuringCall() async {
        let audio = FakeAudioCapturer()
        let model = await opened(pending: .stopCaptions, audio: audio)
        defer { model.pipeline.stop() }
        model.pipeline.systemInterruptionChanged(active: true)
        #expect(model.canChooseSoundsOnly)
        await model.listenForSoundsOnly()
        #expect(model.pipeline.soundsOnlyWaitsForCall)
        #expect(!model.canChooseSoundsOnly)
        #expect(model.soundsOnlyStarts == 0)
        await model.perform(.stopCaptions)
        model.pipeline.systemInterruptionChanged(active: false)
        #expect(!model.pipeline.soundsOnlyWaitsForCall)
        #expect(model.canChooseSoundsOnly)
        #expect(!audio.isCapturing)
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

    // MARK: - Only the person's own start lets go of the pause

    @Test("captions stopped only while a recording is transcribed are not a pause by hand: opened after iOS ended the app, captions start")
    func stoppedForARecordingIsNotAPauseByHand() async {
        let before = await opened()
        #expect(before.phase.isListening)
        let host = LiveRecordingHost(viewModel: before)
        await host.stopCaptions()
        host.setCaptionsHeldForRecording(true)
        #expect(before.phase == .idle)
        #expect(onDisk().pausedAt == nil, "the stop for the recording was saved as a pause by hand")

        let after = await opened()
        #expect(after.phase.isListening, "captions stayed stopped: \(after.phase)")
    }

    @Test("the retry Ozen makes by itself on coming back to the screen starts nothing over a pause by hand, and keeps the pause")
    func comingBackKeepsThePause() async {
        let before = await opened()
        await before.togglePause()

        let after = await opened()
        #expect(after.phase == .idle)
        await after.retryComingBack()
        #expect(after.phase == .idle, "the captions started: \(after.phase)")
        #expect(onDisk().pausedAt != nil, "Ozen's own retry let go of the pause")

        let later = await opened()
        #expect(later.phase == .idle, "the captions started: \(later.phase)")
    }

    @Test("captions coming back from a recording do not start over a pause by hand, and keep the pause")
    func recordingComebackKeepsThePause() async {
        let before = await opened()
        await before.togglePause()
        #expect(before.phase == .paused)

        await before.togglePause(forRecording: true)
        #expect(before.phase == .paused, "the captions started: \(before.phase)")
        #expect(onDisk().pausedAt != nil, "the recording's comeback let go of the pause")

        let after = await opened()
        #expect(after.phase == .idle, "the captions started: \(after.phase)")
    }

    @Test("a pause for a recording is not a pause by hand, and captions come back from it")
    func pausedForARecordingComesBack() async {
        let before = await opened()
        await before.togglePause(forRecording: true)
        #expect(before.phase == .paused)
        #expect(onDisk().pausedAt == nil)

        await before.togglePause(forRecording: true)
        #expect(before.phase.isListening)
    }

    @Test("the person's own tap on Try again lets go of the pause")
    func ownRetryForgetsThePause() async {
        let before = await opened()
        await before.togglePause()
        #expect(onDisk().pausedAt != nil)

        await before.retry()
        #expect(onDisk().pausedAt == nil)
    }

    @Test("Stop captions from Siri is a pause by hand also when the opening offers a lighter model instead of starting")
    func siriStopIsKeptWhenALighterModelIsOffered() async throws {
        let heavy = "ozen-turbo-hebrew-a3-8bit"
        var settings = AppSettings.default
        settings.engine = .whisperKit
        settings.whisperModelVariant = heavy
        let store = SettingsStore(fileURL: folder.appendingPathComponent("settings.json"))
        try store.save(settings)
        let marker = ModelLoadingMarker(folder: folder.appendingPathComponent("loading", isDirectory: true))
        marker.begin(heavy)
        let crashed = LiveCaptionViewModel(
            settingsStore: store,
            pipeline: CaptionPipeline(
                audio: FakeAudioCapturer(),
                engineFactory: { settings in FakeEngine(kind: settings.engine) },
                embedder: FakeEmbedder()
            ),
            synthesizer: FakeSynthesizer(),
            openingChoice: OpeningChoiceStore(fileURL: openingFile),
            modelLoadingMarker: marker
        )
        #expect(crashed.takeFirstAppearance())
        await crashed.launch(pending: .stopCaptions)
        #expect(crashed.modelLoadCrashOffer != nil)
        #expect(crashed.phase == .idle)
        #expect(onDisk().pausedAt != nil, "the stop was not saved as a pause by hand")
    }

    @Test("a night of sounds only that comes back goes by the saved sound settings, not the app's defaults")
    func soundsOnlyComesBackWithTheSavedSoundSettings() async throws {
        var settings = AppSettings.default
        settings.soundAlerts = SoundAlertPreferences(mutedIdentifiers: ["door_bell"])
        try SettingsStore(fileURL: folder.appendingPathComponent("settings.json")).save(settings)
        let before = await opened()
        await before.listenForSoundsOnly()

        let after = await opened()
        #expect(after.pipeline.isListeningForSoundsOnly)
        #expect(after.pipeline.soundPolicy.preferences == settings.soundAlerts)
    }

    // MARK: - A night of sounds only that could not come back is still the choice

    @Test("a night of sounds only that comes back to a microphone that will not open is still the choice at the next opening")
    func soundsOnlyKeptWhenTheMicrophoneWillNotOpen() async {
        let before = await opened()
        await before.listenForSoundsOnly()
        #expect(onDisk().soundsOnlyChosen)

        let after = await opened(audio: refusedMicrophone()) {
            $0.pipeline.soundsOnlyRetryWait = { _ in try? await Task.sleep(for: .seconds(3_600)) }
        }
        #expect(!after.pipeline.isListeningForSoundsOnly)
        #expect(!after.phase.isListening)
        #expect(after.pipeline.soundsOnlyChosen, "the start that failed was not tried again")
        #expect(onDisk().soundsOnlyChosen, "the start that failed erased the saved choice")

        let later = await opened()
        #expect(later.pipeline.isListeningForSoundsOnly, "sounds alone did not come back: \(later.phase)")
        #expect(!later.phase.isListening)
    }

    @Test("restored sounds clear the previous stopped notice only once the microphone retry succeeds")
    func restoredSoundsClearOldStopOnRetry() async {
        #expect(onDisk().saveSoundsOnly(true))
        let audio = refusedMicrophone()
        let gate = PrepareGate()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder(),
            soundDetector: FakeSoundDetector(), audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        pipeline.soundsOnlyRetryWait = { _ in await gate.wait() }
        var cancelled: [String] = []
        let model = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: folder.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            cancelScheduledNotification: { cancelled.append($0) },
            openingChoice: onDisk()
        )
        #expect(model.takeFirstAppearance())
        await model.launch(pending: nil)
        model.sceneActivityChanged(isActive: false)
        #expect(pipeline.soundsOnlyChosen)
        #expect(!model.isListeningForSoundsOnly)
        #expect(cancelled.isEmpty)

        audio.prepareError = nil
        await gate.open()
        #expect(await eventually(within: .seconds(5)) { model.isListeningForSoundsOnly })
        #expect(cancelled == [StoppedCaptionsNotice.identifier])
        #expect(!model.phase.isListening)
    }

    @Test("a night of sounds only whose microphone never opens stops by itself, and is still the choice at the next opening")
    func soundsOnlyKeptWhenTheTriesRunOut() async {
        let before = await opened()
        await before.listenForSoundsOnly()

        let after = await opened(audio: refusedMicrophone()) {
            $0.pipeline.soundsOnlyRetryWait = { _ in }
        }
        #expect(await eventually(within: .seconds(20)) { after.pipeline.soundsOnlyStoppedByItself })
        #expect(await eventually(within: .seconds(20)) { !after.pipeline.soundsOnlyChosen })
        #expect(!after.phase.isListening)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(onDisk().soundsOnlyChosen, "the start that failed erased the saved choice")

        let later = await opened()
        #expect(later.pipeline.isListeningForSoundsOnly, "sounds alone did not come back: \(later.phase)")
        #expect(!later.phase.isListening)
    }

    @Test("a night of sounds only that comes back during a phone call waits for the call, and is still the choice at the next opening")
    func soundsOnlyKeptWhileACallHoldsTheMicrophone() async {
        let before = await opened()
        await before.listenForSoundsOnly()

        let after = await opened { $0.pipeline.systemInterruptionChanged(active: true) }
        #expect(!after.pipeline.isListeningForSoundsOnly)
        #expect(!after.phase.isListening)
        #expect(onDisk().soundsOnlyChosen, "the wait for the call erased the saved choice")

        let later = await opened()
        #expect(later.pipeline.isListeningForSoundsOnly, "sounds alone did not come back: \(later.phase)")
        #expect(!later.phase.isListening)
    }

    private func deniedMicrophone() -> FakeAudioCapturer {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        audio.permissionAnswer = .denied
        return audio
    }

    @Test("a night of sounds only that comes back with the microphone permission taken away says so, and is still the choice at the next opening")
    func soundsOnlyKeptWhenThePermissionIsTakenAway() async {
        let before = await opened()
        await before.listenForSoundsOnly()

        let after = await opened(audio: deniedMicrophone())
        #expect(after.phase.failure?.kind == .microphonePermissionDenied)
        #expect(!after.pipeline.isListeningForSoundsOnly)
        #expect(onDisk().soundsOnlyChosen, "the refusal erased the saved choice")

        let later = await opened()
        #expect(later.pipeline.isListeningForSoundsOnly, "sounds alone did not come back: \(later.phase)")
        #expect(!later.phase.isListening)
    }

    @Test("a tap on sounds only refused the microphone permission is the choice at the next opening, once the permission is given")
    func refusedSoundsOnlyTapIsTheChoice() async {
        let before = await opened(pending: .stopCaptions, audio: deniedMicrophone())
        #expect(before.phase == .idle)
        await before.listenForSoundsOnly()
        #expect(before.phase.failure?.kind == .microphonePermissionDenied)
        #expect(onDisk().soundsOnlyChosen, "the refused request was not saved")

        let later = await opened()
        #expect(later.pipeline.isListeningForSoundsOnly, "captions started instead of sounds alone: \(later.phase)")
        #expect(!later.phase.isListening)
    }

    @Test("a tap on sounds only that opens no microphone leaves nothing chosen, and captions start at the next opening")
    func tappedSoundsOnlyThatOpensNothingIsNotTheChoice() async {
        let before = await opened(pending: .stopCaptions, audio: refusedMicrophone())
        #expect(before.phase == .idle)
        await before.listenForSoundsOnly()
        #expect(!before.pipeline.soundsOnlyChosen)
        #expect(!before.pipeline.isListeningForSoundsOnly)
        #expect(!onDisk().soundsOnlyChosen)

        let after = await opened()
        #expect(after.phase.isListening)
        #expect(!after.pipeline.isListeningForSoundsOnly)
    }

    @Test("sounds only the person ended by starting captions is no longer the choice")
    func soundsOnlyEndedByHandIsNotTheChoice() async {
        let before = await opened()
        await before.listenForSoundsOnly()
        await before.start()
        #expect(before.phase.isListening)
        #expect(await eventually(within: .seconds(20)) { !onDisk().soundsOnlyChosen })

        let after = await opened()
        #expect(after.phase.isListening)
    }

    // MARK: - A pause the phone could not save

    @Test("a pause the phone could not save holds while Ozen stays open, is noted, and is saved when the app leaves the screen")
    func unsavedPauseIsSavedOnLeavingTheScreen() async {
        let refusing = RefusingDisk()
        let before = await opened(disk: refusing.disk)
        refusing.refuses = true
        await before.togglePause()
        #expect(before.phase == .paused)
        #expect(onDisk().pausedAt == nil)
        await before.retryComingBack()
        #expect(before.phase == .paused, "the pause did not hold in the run that made it")
        before.journal?.flush()
        #expect(SessionJournal(fileURL: journalFile).entries().contains { $0.text.contains("could not save") }, "nothing was noted")

        refusing.refuses = false
        before.sceneActivityChanged(isActive: false)
        #expect(onDisk().pausedAt != nil, "the pause was not written again")

        let after = await opened()
        #expect(after.phase == .idle, "the captions started: \(after.phase)")
    }

    @Test("a pause the phone could not save is saved when the app comes back to the screen")
    func unsavedPauseIsSavedOnComingBack() async {
        let refusing = RefusingDisk()
        let before = await opened(disk: refusing.disk)
        refusing.refuses = true
        await before.togglePause()
        before.sceneActivityChanged(isActive: false)
        #expect(onDisk().pausedAt == nil)

        refusing.refuses = false
        before.sceneActivityChanged(isActive: true)
        #expect(onDisk().pausedAt != nil, "the pause was not written again")
    }

    @Test("a start the phone could not save the end of the pause for still starts captions, and the pause is gone from the phone at the next chance")
    func unsavedRemovalIsRemovedOnLeavingTheScreen() async {
        let refusing = RefusingDisk()
        let before = await opened(disk: refusing.disk)
        await before.togglePause()
        #expect(onDisk().pausedAt != nil)
        refusing.refuses = true
        await before.togglePause()
        #expect(before.phase.isListening)
        #expect(onDisk().pausedAt != nil)

        refusing.refuses = false
        before.sceneActivityChanged(isActive: false)
        #expect(onDisk().pausedAt == nil, "the pause was not removed")

        let after = await opened()
        #expect(after.phase.isListening)
    }

    @Test("the app end in these tests goes by the file: a pause that never reached it is not there afterwards")
    func theAppEndGoesByTheFile() async {
        let refusing = RefusingDisk()
        let before = await opened(disk: refusing.disk)
        refusing.refuses = true
        await before.togglePause()
        #expect(before.phase == .paused)

        let after = await opened()
        #expect(after.phase.isListening)
    }

    // MARK: - A clock that was set back

    @Test("a pause stamped after now, from a clock set back, keeps captions stopped and is counted from now on")
    func futureStampIsCountedFromNow() async {
        let ahead = Date().timeIntervalSince1970 + 30 * 60 * 60
        onDisk().pausedAt = ahead

        let after = await opened()
        #expect(after.phase == .idle, "the captions started: \(after.phase)")
        let stamped = onDisk().pausedAt
        #expect(stamped != nil)
        #expect((stamped ?? ahead) <= Date().timeIntervalSince1970, "the pause still counts from a time that has not come")
    }
}
