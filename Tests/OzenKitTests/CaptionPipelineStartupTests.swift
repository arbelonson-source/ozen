import Testing
@testable import OzenKit
import Foundation
import Observation

@Suite("CaptionPipeline startup sequence")
@MainActor
struct CaptionPipelineStartupTests {
    @Test("happy path lands in .listening and asks for permission, session, then capture, in that order")
    func happyPath() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        #expect(pipeline.phase == .listening)
        #expect(pipeline.activeEngineKind == .whisperKit)
        #expect(audio.calls == ["requestPermission", "prepareSession", "startCapture"])
        #expect(pipeline.stats.sessionStartedAt == 1_000)
    }

    @Test("microphones are listed BEFORE the engine is prepared, not after")
    func inputsListedBeforeEngineLoads() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var inputsSeenDuringPrepare: [AudioInputDescriptor] = []
        var phaseSeenDuringPrepare: PipelinePhase = .idle
        engine.duringPrepare = {
            inputsSeenDuringPrepare = pipeline.availableInputs
            phaseSeenDuringPrepare = pipeline.phase
        }

        await pipeline.start(settings: .default)

        #expect(inputsSeenDuringPrepare.map(\.uid) == ["builtin"])
        #expect(phaseSeenDuringPrepare.preparationProgress != nil)
        #expect(pipeline.selectedInputUID == "builtin")
    }

    @Test("engine progress updates are reflected in the phase while preparing")
    func progressIsSurfaced() async {
        let updates = [
            EnginePreparationProgress(stage: .downloadingModel, fraction: 0.25, detail: "small"),
            EnginePreparationProgress(stage: .loadingModel),
        ]
        let engine = FakeEngine(progressUpdates: updates)
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var seen: [EnginePreparationProgress] = []
        engine.duringPrepare = {
            if let progress = pipeline.phase.preparationProgress { seen.append(progress) }
        }

        await pipeline.start(settings: .default)

        // The last update emitted is the one visible when prepare finishes.
        #expect(seen.last == updates.last)
        #expect(pipeline.phase == .listening)
    }

    @Test("a download's progress replaces what's on screen only at another whole percent")
    func progressShownByWholePercent() async {
        let updates = [0.100, 0.101, 0.104, 0.106, 0.107].map {
            EnginePreparationProgress(stage: .downloadingModel, fraction: $0, detail: "small")
        }
        let engine = FakeEngine(progressUpdates: updates)
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var shown: Double?
        engine.duringPrepare = { shown = pipeline.phase.preparationProgress?.fraction }

        await pipeline.start(settings: .default)

        #expect(shown == 0.106)
    }

    @Test("denied microphone permission fails without ever touching the engine or session")
    func permissionDenied() async {
        let audio = FakeAudioCapturer()
        audio.permissionAnswer = .denied
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(audio: audio, engines: [.whisperKit: engine])
        defer { pipeline.stop() }

        await pipeline.start(settings: .default)

        #expect(pipeline.phase.failure?.kind == .microphonePermissionDenied)
        #expect(pipeline.phase.failure?.isRetryableInApp == false)
        #expect(pipeline.phase.failure?.needsSystemSettings == true)
        #expect(engine.prepareCount == 0)
        #expect(!audio.calls.contains("prepareSession"))
    }

    @Test("stopped while the audio session is still being set up: nothing starts once it's ready")
    func stoppedDuringSessionSetup() async {
        let audio = FakeAudioCapturer()
        audio.holdPrepare = true
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(audio: audio, engines: [.whisperKit: engine])
        defer { pipeline.stop() }

        let starting = Task { await pipeline.start(settings: .default) }
        #expect(await eventually { audio.isHoldingPrepare })
        pipeline.stop()
        audio.releasePrepare()
        await starting.value

        #expect(!audio.calls.contains("startCapture"))
        #expect(engine.prepareCount == 0)
        #expect(pipeline.phase.failure == nil)
    }

    @Test("an engine that reports itself unavailable produces a structured failure with a suggestion")
    func engineUnavailable() async {
        let why = EngineUnavailability(kind: .languageNotSupportedOnDevice, detail: "he-IL on-device model missing")
        let engine = FakeEngine(kind: .appleSpeech, availability: .unavailable(why))
        var settings = AppSettings.default
        settings.engine = .appleSpeech
        let (pipeline, audio, _) = makePipeline(engines: [.appleSpeech: engine])
        defer { pipeline.stop() }

        await pipeline.start(settings: settings)

        #expect(pipeline.phase.failure?.kind == .engineUnavailable)
        #expect(pipeline.phase.failure?.engineUnavailability == why)
        #expect(pipeline.phase.failure?.suggestsOtherEngine == true)
        #expect(pipeline.phase.failure?.isRetryableInApp == true)
        #expect(!audio.calls.contains("startCapture"))
        // Inputs stay listed even though the engine failed - the mic
        // picker must keep working so the user can fix things.
        #expect(pipeline.availableInputs.count == 1)
    }

    @Test("a denied speech permission is not retryable in-app")
    func speechPermissionDeniedNotRetryable() async {
        let why = EngineUnavailability(kind: .permissionDenied, detail: "SFSpeechRecognizer denied")
        let engine = FakeEngine(kind: .appleSpeech, availability: .unavailable(why))
        var settings = AppSettings.default
        settings.engine = .appleSpeech
        let (pipeline, _, _) = makePipeline(engines: [.appleSpeech: engine])
        defer { pipeline.stop() }

        await pipeline.start(settings: settings)

        #expect(pipeline.phase.failure?.isRetryableInApp == false)
        #expect(pipeline.phase.failure?.suggestsOtherEngine == false)
    }

    @Test("a broken audio session fails with .audioSessionFailed")
    func audioSessionFails() async {
        let audio = FakeAudioCapturer()
        audio.prepareError = TestError()
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }

        await pipeline.start(settings: .default)

        #expect(pipeline.phase.failure?.kind == .audioSessionFailed)
        #expect(pipeline.phase.failure?.isRetryableInApp == true)
    }

    @Test("no inputs at all is its own failure, not a silent empty picker")
    func noInputs() async {
        let audio = FakeAudioCapturer()
        audio.availableInputs = []
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }

        await pipeline.start(settings: .default)

        #expect(pipeline.phase.failure?.kind == .noAudioInputs)
    }

    @Test("start() while already listening is a no-op")
    func startWhileListeningIsNoop() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        await pipeline.start(settings: .default)

        #expect(audio.calls.filter { $0 == "startCapture" }.count == 1)
    }
}

@Suite("CaptionPipeline inputs")
@MainActor
struct CaptionPipelineInputTests {
    @Test("selecting an input updates the selection and counts the change")
    func selectInput() async {
        let audio = FakeAudioCapturer()
        audio.availableInputs.append(AudioInputDescriptor(uid: "airpods", portName: "AirPods", portType: .bluetooth))
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        #expect(pipeline.selectInput(uid: "airpods"))

        #expect(pipeline.selectedInputUID == "airpods")
        #expect(pipeline.stats.inputChanges == 1)
    }

    @Test("a failed selection keeps the previous input and doesn't fail the pipeline")
    func selectUnknownInputIsHarmless() async {
        let (pipeline, _, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        #expect(pipeline.selectInput(uid: "ghost") == false)

        #expect(pipeline.selectedInputUID == "builtin")
        #expect(pipeline.phase == .listening)
    }

    @Test("a lapel microphone dropping mid-conversation says so; its return clears it")
    func externalMicrophoneDropIsShown() async {
        let builtIn = AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic)
        let lapel = AudioInputDescriptor(uid: "usb-lav", portName: "USB Lavalier", portType: .usb)
        let audio = FakeAudioCapturer()
        audio.availableInputs = [builtIn, lapel]
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.preferredInputUID = "usb-lav"
        await pipeline.start(settings: settings)
        #expect(pipeline.selectedInputUID == "usb-lav")
        #expect(pipeline.microphoneDrop.lost == nil)

        audio.selectedInputUID = "builtin"
        audio.simulateRouteChange(inputs: [builtIn])
        #expect(pipeline.microphoneDrop.lost == lapel)
        #expect(pipeline.microphoneDrop.title?.contains("USB Lavalier") == true)

        audio.selectedInputUID = "usb-lav"
        audio.simulateRouteChange(inputs: [builtIn, lapel])
        #expect(pipeline.microphoneDrop.lost == nil)
    }

    @Test("the notice of a dropped microphone goes away when she closes it")
    func closingTheMicrophoneDropNotice() async {
        let builtIn = AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic)
        let lapel = AudioInputDescriptor(uid: "usb-lav", portName: "USB Lavalier", portType: .usb)
        let audio = FakeAudioCapturer()
        audio.availableInputs = [builtIn, lapel]
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.preferredInputUID = "usb-lav"
        await pipeline.start(settings: settings)
        audio.selectedInputUID = "builtin"
        audio.simulateRouteChange(inputs: [builtIn])
        #expect(pipeline.microphoneDrop.lost == lapel)

        pipeline.dismissMicrophoneDrop()
        #expect(pipeline.microphoneDrop.lost == nil)
        #expect(pipeline.phase.isListening)
    }

    @Test("stopping captions takes down the notice of a dropped microphone")
    func stopClearsMicrophoneDrop() async {
        let builtIn = AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic)
        let lapel = AudioInputDescriptor(uid: "usb-lav", portName: "USB Lavalier", portType: .usb)
        let audio = FakeAudioCapturer()
        audio.availableInputs = [builtIn, lapel]
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.preferredInputUID = "usb-lav"
        await pipeline.start(settings: settings)
        audio.selectedInputUID = "builtin"
        audio.simulateRouteChange(inputs: [builtIn])
        #expect(pipeline.microphoneDrop.lost == lapel)

        pipeline.stop()
        #expect(pipeline.microphoneDrop.lost == nil)
    }

    @Test("a lapel microphone unplugged while captions are paused is said when they resume on the phone's own")
    func externalMicrophoneDropWhilePausedIsShown() async {
        let builtIn = AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic)
        let lapel = AudioInputDescriptor(uid: "usb-lav", portName: "USB Lavalier", portType: .usb)
        let audio = FakeAudioCapturer()
        audio.availableInputs = [builtIn, lapel]
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.preferredInputUID = "usb-lav"
        await pipeline.start(settings: settings)
        #expect(pipeline.selectedInputUID == "usb-lav")

        pipeline.pause()
        audio.selectedInputUID = "builtin"
        audio.simulateRouteChange(inputs: [builtIn])
        await pipeline.resume()
        #expect(pipeline.phase == .listening)
        #expect(pipeline.selectedInputUID == "builtin")
        #expect(pipeline.microphoneDrop.lost == lapel)
    }

    @Test("a lapel microphone unplugged after captions were stopped is not a drop")
    func externalMicrophoneUnpluggedAfterStopIsNotShown() async {
        let builtIn = AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic)
        let lapel = AudioInputDescriptor(uid: "usb-lav", portName: "USB Lavalier", portType: .usb)
        let audio = FakeAudioCapturer()
        audio.availableInputs = [builtIn, lapel]
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.preferredInputUID = "usb-lav"
        await pipeline.start(settings: settings)
        #expect(pipeline.selectedInputUID == "usb-lav")

        pipeline.stop()
        audio.selectedInputUID = "builtin"
        audio.simulateRouteChange(inputs: [builtIn])
        #expect(pipeline.microphoneDrop.lost == nil)
    }

    @Test("choosing the phone's own microphone in the picker is not a drop")
    func chosenBuiltInIsNotADrop() async {
        let builtIn = AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic)
        let lapel = AudioInputDescriptor(uid: "usb-lav", portName: "USB Lavalier", portType: .usb)
        let audio = FakeAudioCapturer()
        audio.availableInputs = [builtIn, lapel]
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.preferredInputUID = "usb-lav"
        await pipeline.start(settings: settings)
        #expect(pipeline.selectedInputUID == "usb-lav")

        #expect(pipeline.selectInput(uid: "builtin"))
        #expect(pipeline.microphoneDrop.lost == nil)
    }

    @Test("a headset going away, or a change while stopped, is not a drop")
    func headsetDropIsNotShown() {
        let builtIn = AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic)
        let airpods = AudioInputDescriptor(uid: "airpods", portName: "AirPods", portType: .bluetooth)
        let roger = AudioInputDescriptor(uid: "roger", portName: "Roger On", portType: .remoteMic)
        var notice = MicrophoneDropNotice()
        notice.inputChanged(from: airpods, to: builtIn, isListening: true)
        #expect(notice.lost == nil)
        notice.inputChanged(from: roger, to: builtIn, isListening: false)
        #expect(notice.lost == nil)
        notice.inputChanged(from: roger, to: builtIn, isListening: true)
        #expect(notice.lost == roger)
        notice.inputChanged(from: builtIn, to: nil, isListening: true)
        #expect(notice.lost == roger)
        notice.dismiss()
        #expect(notice.lost == nil)
    }

    @Test("with captions stopped, the drop notice does not say they carry on through the phone's microphone")
    func dropNoticeWhileStopped() {
        #expect(MicrophoneDropNotice.detail(listening: true).hasPrefix("הכתוביות ממשיכות"))
        #expect(!MicrophoneDropNotice.detail(listening: false).contains("ממשיכות"))
        #expect(MicrophoneDropNotice.detail(listening: false).contains("המיקרופון של הטלפון"))
    }

    @Test("a system route change refreshes the list without restarting")
    func routeChangeRefreshesInputs() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        audio.simulateRouteChange(inputs: [
            AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic),
            AudioInputDescriptor(uid: "usb-lav", portName: "USB Lavalier", portType: .usb),
        ])

        #expect(pipeline.availableInputs.map(\.uid) == ["builtin", "usb-lav"])
        #expect(pipeline.stats.inputChanges == 1)
        #expect(pipeline.phase == .listening)
        #expect(audio.calls.filter { $0 == "startCapture" }.count == 1)
    }
}

@Suite("CaptionPipeline engine per cloud service")
@MainActor
struct CaptionPipelineCloudServiceTests {
    @Test("switching the cloud service makes an engine for it instead of reusing the last service's")
    func newEngineForAnotherService() async {
        final class Made { var settings: [AppSettings] = [] }
        let made = Made()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                made.settings.append(settings)
                return FakeEngine()
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.engine = .cloud
        await pipeline.start(settings: settings)
        settings.cloudProvider = .deepgram
        await pipeline.restart(settings: settings)
        #expect(made.settings.contains { $0.engine == .cloud && $0.cloudProvider == .deepgram })
    }
}

@Suite("CaptionPipeline vocabulary hints")
@MainActor
struct CaptionPipelineVocabularyTests {
    @Test("the engine receives the cleaned vocabulary before streaming starts")
    func vocabularyPassedOnStart() async throws {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.vocabulary = [" אבי ", "רותי", "אבי", ""]
        await pipeline.start(settings: settings)
        #expect(pipeline.phase.isListening)
        #expect(engine.vocabularySeen == [["אבי", "רותי"]])
    }

    @Test("editing the vocabulary while listening reaches the engine without a restart")
    func vocabularyUpdatedLive() async throws {
        let engine = FakeEngine()
        let (pipeline, _, log) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let callsAfterStart = log.calls
        await pipeline.setVocabulary(["סבתא", "דני"])
        #expect(engine.vocabularySeen == [[], ["סבתא", "דני"]])
        #expect(pipeline.phase.isListening)
        #expect(log.calls == callsAfterStart)
        #expect(pipeline.activeSettings?.vocabulary == ["סבתא", "דני"])
    }

    @Test("a vocabulary edit while stopped is remembered for the next start, not sent to a dead engine")
    func vocabularyWhileStopped() async throws {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.setVocabulary(["דני"])
        #expect(engine.vocabularySeen.isEmpty)
        await pipeline.start(settings: .default)
        #expect(engine.vocabularySeen == [[]])
    }

    @Test("enabled keyword alerts are primed into the engine's vocabulary at start")
    func keywordAlertsPrimeVocabularyOnStart() async throws {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.vocabulary = ["רותי"]
        settings.keywordAlerts = [KeywordAlert(phrase: "סבתא"), KeywordAlert(phrase: "אמבולנס", isEnabled: false)]
        await pipeline.start(settings: settings)
        #expect(engine.vocabularySeen == [["רותי", "סבתא"]])
    }

    @Test("a keyword alert phrase already in the vocabulary is not primed twice")
    func keywordAlertAlreadyInVocabularyIsNotDuplicated() async throws {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.vocabulary = ["סבתא"]
        settings.keywordAlerts = [KeywordAlert(phrase: "סבתא")]
        await pipeline.start(settings: settings)
        #expect(engine.vocabularySeen == [["סבתא"]])
    }

    @Test("changing the keyword alert list while listening re-primes the engine without a restart")
    func settingKeywordAlertsRepriomesVocabularyLive() async throws {
        let engine = FakeEngine()
        let (pipeline, _, log) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.vocabulary = ["רותי"]
        await pipeline.start(settings: settings)
        let callsAfterStart = log.calls
        pipeline.setKeywordAlerts([KeywordAlert(phrase: "סבתא")])
        #expect(await eventually { engine.vocabularySeen.count == 2 })
        #expect(engine.vocabularySeen == [["רותי"], ["רותי", "סבתא"]])
        #expect(pipeline.phase.isListening)
        #expect(log.calls == callsAfterStart)
    }
}

@Suite("CaptionPipeline permission pre-check")
@MainActor
struct CaptionPipelinePermissionTests {
    @Test("asking for the microphone up front does not start anything")
    func permissionOnly() async {
        let audio = FakeAudioCapturer()
        audio.permissionAnswer = .denied
        let (pipeline, _, log) = makePipeline(audio: audio)
        let answer = await pipeline.requestMicrophonePermission()
        #expect(answer == .denied)
        #expect(pipeline.phase == .idle)
        #expect(log.calls == 0)
        #expect(audio.calls == ["requestPermission"])
    }
}

@Suite("CaptionPipeline mic picker refresh")
@MainActor
struct CaptionPipelineRefreshTests {
    @Test("refresh asks the system again even when captions never started, without recording")
    func refreshWhileIdle() {
        let audio = FakeAudioCapturer()
        audio.availableInputs = []
        let builtIn = AudioInputDescriptor(uid: "built-in", portName: "iPhone Microphone", portType: .builtInMic)
        audio.inputsOnRefresh = [builtIn]
        let (pipeline, _, _) = makePipeline(audio: audio)
        #expect(pipeline.availableInputs.isEmpty)

        pipeline.refreshInputs()
        #expect(pipeline.availableInputs == [builtIn])
        #expect(audio.calls == ["refreshInputs"])
        #expect(pipeline.phase == .idle)
    }
}
