import Foundation
import Testing
@testable import OzenKit

/// Hears a smoke alarm the way the phone does, by its beat. Keeps how much
/// it heard and how loud, not the sound: looking through minutes of it at
/// every check held up every other test on the main actor.
private final class BeatDetector: SoundEventDetecting, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var peak: Float = 0
    var samplesHeard: Int { lock.withLock { count } }
    var loudest: Float { lock.withLock { peak } }

    func observations(audio: AsyncStream<[Float]>) -> AsyncStream<SoundObservation> {
        AsyncStream { continuation in
            Task {
                let beat = SmokeAlarmPattern()
                for await chunk in audio {
                    self.lock.withLock {
                        self.count += chunk.count
                        self.peak = chunk.reduce(self.peak) { max($0, abs($1)) }
                    }
                    // A backlog is read without a pause, and this takes a while:
                    // the few threads the tests share are for the others too.
                    await Task.yield()
                    if beat.add(chunk) { continuation.yield(SoundObservation(identifier: "smoke_detector", confidence: 0.9, timestamp: 1_000)) }
                }
                continuation.finish()
            }
        }
    }
}

enum BrokenMicrophone: CaseIterable, Sendable {
    case start, session, sessionBeforeAnyInputWasFound
}

private final class Conversations {
    var asked: [String] = [] {
        didSet { onNext?() }
    }
    var onNext: (() -> Void)?
}

/// The captions, the microphone and a call line, put together as the app
/// does, with no screen.
@MainActor
private final class World {
    let microphone = FakeAudioCapturer()
    let audio: CallAudioSwitch
    let engine: FakeEngine
    let detector = BeatDetector()
    let pipeline: CaptionPipeline
    let line = FakeCallLine()
    let clock = StepClock()
    /// For the microphone sign alone.
    let signClock = StepClock()
    let conversations = Conversations()
    private(set) var calls: CallCaptions!
    var settings = AppSettings.default
    /// Whose words over their lines were asked for.
    private(set) var asked: [String] = []

    init(
        engines: [TranscriptionEngineKind: FakeEngine] = [.whisperKit: FakeEngine()],
        recognizer: (any TranscriptionEngine)? = nil,
        cover: (any TranscriptionEngine)? = nil,
        /// Given when the recognizer is asked for once more.
        another: (any TranscriptionEngine)? = nil,
        recovery: AutoRecoveryPolicy = .disabled,
        audioWatchdog: AudioStallWatchdog = .disabled
    ) {
        microphone.requiresPreparedSession = true
        audio = CallAudioSwitch(microphone, sleep: { [signClock] in try await signClock.sleep($0) })
        engine = engines[.whisperKit]!
        let askedBefore = TestSwitch(false)
        pipeline = CaptionPipeline(
            audio: audio,
            engineFactory: {
                if let another, $0.engine == another.kind {
                    if askedBefore.isOn { return another }
                    askedBefore.isOn = true
                }
                return ($0.engine == recognizer?.kind ? recognizer : cover ?? recognizer) ?? engines[$0.engine] ?? FakeEngine(kind: $0.engine)
            },
            embedder: FakeEmbedder(),
            soundDetector: detector,
            recovery: recovery,
            audioWatchdog: audioWatchdog,
            now: { 1_000 },
            buzzClock: { 1_000 }
        )
        pipeline.slowLoadWait = { try? await Task.sleep(for: .seconds(86_400)) }
        pipeline.switchBackSleep = { _ in try? await Task.sleep(for: .milliseconds(2)) }
        settings.calls.takesCalls = true
        if let recognizer { settings.engine = recognizer.kind }
        calls = CallCaptions(
            line: line, audio: audio, pipeline: pipeline, settings: { [unowned self] in settings },
            speaker: { [unowned self] in
                asked.append($0.name)
                return "\($0.name) (in the call)"
            },
            sleep: { [clock] in try await clock.sleep($0) }
        ) { [conversations, pipeline] call in
            let lines = pipeline.segments.filter(\.isCommitted).map(\.text).joined(separator: "/")
            conversations.asked.append("\(call?.name ?? "-") after \(lines)")
        }
    }

    /// Nothing may go on listening after its test.
    func close() {
        line.close()
        pipeline.stop()
    }

    func call(from name: String = "Dana", source: CallSource = .link) async throws {
        line.ring(name: name, source: source)
        line.answer()
        try #require(line.phase.isConnected)
    }

    /// The caller says it, word by word and without a silence after it.
    func callerSays(_ words: String) { Words.sound(words).forEach { line.sound?.hear($0) } }

    /// Long enough to end a line.
    func callerIsSilent() { for _ in 0..<8 { line.sound?.hear([Float](repeating: 0, count: 1_600)) } }

    func callerCoughs() { line.sound?.hear([Float](repeating: 0.5, count: 1_600)) }

    /// The lines, each with whose it is.
    var written: [String] { pipeline.segments.map { "\(pipeline.displayName(for: $0).prefix(4)): \($0.text)\($0.isCommitted ? "" : " (open)")" } }

    /// A chunk of the room, once everyone who listens has had it.
    func room(_ value: Float, _ count: Int = 1_600) { microphone.push([Float](repeating: value, count: count)) }

    func listening(_ comment: Comment = "listening") async throws {
        try #require(await eventually { pipeline.phase == .listening && !engineIsBehind }, comment)
    }

    private var engineIsBehind: Bool { engine.streamsStarted == 0 }

    /// The coordinator looks at the lines of the call once more.
    func look() async {
        await soon("between looks") { clock.waits.contains(CallCaptions.heardSeconds) }
        clock.pass(CallCaptions.heardSeconds)
        await soon("looked") { clock.waits.contains(CallCaptions.heardSeconds) }
    }

    /// Seconds the microphone is watched for in a call.
    func seconds(_ count: Int) async {
        for _ in 0..<count {
            await soon("the watch") { clock.waits.contains(1) }
            clock.pass(1)
            await soon("the next second") { clock.waits.contains(1) }
        }
    }

    func breakMicrophone(_ how: BrokenMicrophone) {
        switch how {
        case .start: microphone.startError = NSError(domain: "FakeAudio", code: 3)
        case .session: microphone.prepareError = NSError(domain: "FakeAudio", code: 4)
        case .sessionBeforeAnyInputWasFound:
            microphone.prepareError = NSError(domain: "FakeAudio", code: 4)
            microphone.availableInputs = []
        }
    }

    func repairMicrophone() {
        microphone.startError = nil
        microphone.prepareError = nil
        microphone.availableInputs = FakeAudioCapturer().availableInputs
    }

    var opened: Int { microphone.calls.filter { $0 == "startCapture" }.count }

    /// The room is what captions hear again.
    func captionsHearTheRoom(_ value: Float) async {
        await soon("the room in the captions") {
            room(value)
            return engine.samplesSeen.contains(value)
        }
    }
}

@MainActor
struct CallCaptionsTests {
    private static let alarm: [[Float]] = {
        let beep = (0..<8_000).map { Float(0.3 * sin(2 * Double.pi * 3_100 * Double($0) / 16_000)) }
        let gap = [Float](repeating: 0, count: 8_000)
        let cycle = beep + gap + beep + gap + beep + [Float](repeating: 0, count: 24_000)
        let sound = Array(repeating: cycle, count: 4).flatMap { $0 }
        return stride(from: 0, to: sound.count, by: 1_600).map { Array(sound[$0..<min($0 + 1_600, sound.count)]) }
    }()

    private static func quiet(_ count: Int) -> [[Float]] { Array(repeating: [Float](repeating: 0.001, count: 1_600), count: count) }

    // MARK: - Who hears what

    @Test func anAlarmInTheRoomAlertsDuringACallAndOneInTheCallersSoundDoesNot() async throws {
        let world = World()
        defer { world.close() }
        await world.pipeline.start(settings: world.settings)
        try await world.call()
        await soon("captions on the call") { world.engine.streamsStarted == 2 && world.pipeline.phase == .listening }
        for (theirs, ours) in zip(Self.alarm, Self.quiet(Self.alarm.count)) {
            world.line.sound?.hear(theirs)
            world.microphone.push(ours)
            await Task.yield()
        }
        await soon("the caller's alarm in the captions") { world.engine.chunksSeen >= Self.alarm.count }
        await soon("the quiet room at the detector") { world.detector.samplesHeard >= Self.alarm.count * 1_600 }
        #expect(world.engine.samplesSeen.contains { abs($0) > 0.2 })
        #expect(world.pipeline.soundAlerts.isEmpty)
        #expect(world.detector.loudest < 0.01)
        for chunk in Self.alarm {
            world.microphone.push(chunk)
            await Task.yield()
        }
        await soon("the room's alarm") { !world.pipeline.soundAlerts.isEmpty }
    }

    @Test func captionsAndVoicesTakeTheCallAndTheRoomGoesToTheCaller() async throws {
        let world = World()
        defer { world.close() }
        await world.pipeline.start(settings: world.settings)
        world.room(0.125)
        await soon("the room before the call") { world.engine.samplesSeen.contains(0.125) }
        try await world.call()
        await soon("captions on the call") { world.engine.streamsStarted == 2 && world.pipeline.phase == .listening }
        let voices = world.pipeline.stats.audioChunksReceived
        world.line.sound?.hear([Float](repeating: 0.5, count: 1_600))
        world.room(0.75)
        await soon("the caller in the captions") { world.engine.samplesSeen.contains(0.5) }
        await soon("the caller's voice") { world.pipeline.stats.audioChunksReceived > voices }
        await soon("the room at the caller's") { world.line.toCaller.samples.contains(0.75) }
        #expect(!world.engine.samplesSeen.contains(0.75))
        #expect(!world.line.toCaller.samples.contains(0.125) && !world.line.toCaller.samples.contains(0.5))
        #expect(world.calls.microphoneIsOn)
        world.line.isMuted = true
        #expect(!world.calls.microphoneIsOn)
    }

    @Test func aCallerWhoSaysNothingLeavesTheCaptionsRunningAndTheLineBeingWrittenEnds() async throws {
        let world = World()
        defer { world.close() }
        try await world.call()
        try await world.listening()
        world.line.sound?.hear([Float](repeating: 0.5, count: 1_600))
        for _ in 0..<40 { world.room(0.75) }
        await soon("silence after the caller's words") { world.engine.samplesSeen.count > 30_000 && world.engine.samplesSeen.suffix(16_000).allSatisfy { $0 == 0 } }
        #expect(world.pipeline.phase == .listening)
    }

    @Test func neitherASilentCallerNorADeadMicrophoneStopsTheCaptions() async throws {
        let world = World(audioWatchdog: AudioStallWatchdog(stallSeconds: 1.5, silenceSeconds: 0.5))
        defer { world.close() }
        let checks = ManualTicks()
        world.pipeline.staleCommitSleep = { await checks.sleep($0) }
        try await world.call()
        try await world.listening()
        await soon("the first check") { checks.sleepers == 1 }
        for number in 0..<40 {
            let arrived = world.pipeline.chunksArrived
            world.line.sound?.hear([Float](repeating: 0, count: 1_600))
            if number < 20 { world.room(0.001) }
            await soon("the caller, counted") { world.pipeline.chunksArrived > arrived }
            checks.releaseOldest()
            await soon("the next check") { checks.sleepers == 1 }
        }
        #expect(world.pipeline.phase == .listening && world.pipeline.stats.audioStalls == 0)
    }

    @Test func aPauseWhileThePhoneSaysAPhraseDoesNotEndTheCall() async throws {
        let world = World()
        defer { world.close() }
        try await world.call()
        try await world.listening()
        world.pipeline.pause()
        world.line.sound?.hear([Float](repeating: 0.5, count: 1_600))
        #expect(world.line.phase.isConnected)
        await soon("the room at the caller's") {
            world.room(0.75)
            return world.line.toCaller.samples.contains(0.75)
        }
        await world.pipeline.resume(settings: world.settings)
        await soon("what was said meanwhile") { world.engine.samplesSeen.contains(0.5) }
    }

    @Test func theCallersLastWordsAreWaitedFor() async throws {
        let world = World()
        defer { world.close() }
        let waits = ManualTicks()
        world.pipeline.switchBackSleep = { await waits.sleep($0) }
        await world.pipeline.start(settings: world.settings)
        try await world.call()
        await soon("captions on the call") { world.engine.streamsStarted == 2 && world.pipeline.phase == .listening }
        let id = UUID()
        world.engine.emit(token(id, "see you"))
        await soon("an open line") { world.pipeline.segments.count == 1 }
        world.line.end(.callerLeft)
        await soon("waiting for the rest") { waits.sleepers == 1 }
        world.engine.emit(token(id, "see you tomorrow", final: true))
        await soon("the rest") { world.pipeline.committedLineCount == 1 }
        #expect(world.conversations.asked.count == 1)
        await soon("captions on the room") {
            waits.releaseOldest()
            return world.engine.streamsStarted == 3 && world.pipeline.phase == .listening
        }
        #expect(world.conversations.asked.last == "- after see you tomorrow")
    }

    // MARK: - Who may hear the room

    @Test func whatWasSaidWhileMutedNeverGoesOutAfterwards() async throws {
        let world = World()
        defer { world.close() }
        try await world.call()
        try await world.listening()
        world.line.isMuted = true
        world.room(0.75)
        world.line.isMuted = false
        world.room(0.625)
        await soon("the room after the mute") { world.line.toCaller.samples.contains(0.625) }
        #expect(!world.line.toCaller.samples.contains(0.75))
    }

    @Test func onlyWhatWasRecordedWhollyWhileOpenGoesOut() {
        let time = StepClock(), caller = FakeCallLine.SentSound()
        let sound = CallSound(toCaller: { caller.append($0) }, now: { time.now })
        func record(_ value: Float, at began: Double?) { sound.sendRoom(RecordedChunk(samples: [value], began: began)) }
        time.pass(1)
        record(0.1, at: 1.5)
        sound.sendsRoom = true
        record(0.2, at: 0.95)
        record(0.3, at: nil)
        record(0.4, at: 1.1)
        time.pass(1)
        sound.sendsRoom = true
        record(0.5, at: 1.9)
        sound.sendsRoom = false
        record(0.6, at: 1.95)
        time.pass(1)
        sound.sendsRoom = true
        record(0.7, at: 2.5)
        record(0.8, at: 3.1)
        #expect(caller.samples == [0.4, 0.5, 0.8])
    }

    @Test(arguments: [false, true])
    func choosingSoundsOnlyEndsTheCallAndStaysChosen(forRecording: Bool) async throws {
        let world = World()
        defer { world.close() }
        await world.pipeline.start(settings: world.settings)
        try await world.call()
        await soon("captions on the call") { world.engine.streamsStarted == 2 && world.pipeline.phase == .listening }
        await world.pipeline.listenForSoundsOnly(settings: world.settings, forRecording: forRecording)
        #expect(world.line.phase.call?.name == "Dana" && !world.line.phase.isBusy)
        world.room(0.75)
        await soon("the room at the detector") { world.detector.loudest == 0.75 }
        await soon("the conversation is closed") { world.conversations.asked.count == 2 }
        #expect(world.pipeline.soundsOnlyChosen && world.pipeline.isListeningForSoundsOnly)
        #expect(!world.line.toCaller.samples.contains(0.75))
    }

    @Test func aMicrophoneOfNothingButZerosIsSaidAndOpenedAgainWhileCaptionsGoOn() async throws {
        let world = World()
        defer { world.close() }
        try await world.call()
        try await world.listening()
        world.room(0.25)
        await soon("the room at the caller's") { world.line.toCaller.samples.contains(0.25) }
        let opened = world.opened
        for _ in 0..<79 { world.room(0) }
        await soon("read") { world.line.toCaller.samples.count == 80 * 1_600 }
        #expect(!world.calls.roomIsSilent && world.calls.microphoneIsOn)
        world.room(0)
        world.room(0)
        await soon("said, and opened again") { world.calls.roomIsSilent && world.opened == opened + 1 }
        #expect(!world.calls.microphoneIsOn && world.line.phase.isConnected)
        #expect(world.pipeline.stats.audioStalls == 1)
        world.line.sound?.hear([Float](repeating: 0.5, count: 1_600))
        await soon("the caller in the captions") { world.engine.samplesSeen.contains(0.5) }
        #expect(world.engine.streamsStarted == 1 && world.pipeline.phase == .listening)
        world.room(0.75)
        await soon("the room again, everywhere") {
            !world.calls.roomIsSilent && world.detector.loudest == 0.75 && world.line.toCaller.samples.contains(0.75)
        }
        #expect(world.calls.microphoneIsOn)
    }

    @Test func aMicrophoneThatStaysSilentIsOpenedAgainLessAndLessOften() async throws {
        let microphone = FakeAudioCapturer()
        let audio = CallAudioSwitch(microphone, silenceSeconds: 0.1)
        audio.enter(CallSound { _ in })
        let opened = { microphone.calls.filter { $0 == "startCapture" }.count - 1 }
        for (round, tries) in [1, 2, 2, 3, 3, 3, 3, 4].enumerated() {
            microphone.push([Float](repeating: 0, count: 1_600))
            await soon("round \(round + 1)") { audio.silentRounds == round + 1 && opened() == tries && audio.isCapturing }
        }
        for round in 9...40 {
            microphone.push([Float](repeating: 0, count: 1_600))
            await soon("round \(round)") { audio.silentRounds == round && opened() == 3 + round / 8 && audio.isCapturing }
        }
        audio.leave()
    }

    @Test func aMicrophoneThatDeliversNothingAtAllIsSaidAfterThreeSecondsAndStartedOver() async throws {
        let world = World()
        defer { world.close() }
        try await world.call()
        try await world.listening()
        world.room(0.25)
        await soon("the room at the caller's") { world.line.toCaller.samples.contains(0.25) }
        await world.seconds(3)
        #expect(!world.calls.roomIsSilent && world.calls.microphoneIsOn)
        let opened = world.opened, prepared = world.microphone.preparedFor.count
        world.microphone.startError = NSError(domain: "FakeAudio", code: 3)
        await world.seconds(1)
        #expect(world.calls.roomIsSilent && !world.calls.microphoneIsOn && world.pipeline.stats.audioStalls == 1)
        await soon("started over in vain") { world.opened == opened + 1 }
        #expect(world.microphone.preparedFor.count == prepared + 1)
        world.line.sound?.hear([Float](repeating: 0.5, count: 1_600))
        await soon("the caller in the captions") { world.engine.samplesSeen.contains(0.5) }
        #expect(world.engine.streamsStarted == 1 && world.pipeline.phase == .listening)
        world.microphone.startError = nil
        await world.seconds(3)
        await soon("started over") { world.opened == opened + 2 && world.audio.isCapturing }
        #expect(world.calls.roomIsSilent)
        world.room(0.75)
        await soon("the room again, everywhere") {
            !world.calls.roomIsSilent && world.detector.loudest == 0.75 && world.line.toCaller.samples.contains(0.75)
        }
        #expect(world.calls.microphoneIsOn && world.engine.streamsStarted == 1)
    }

    @Test func aMicrophoneTheSystemIsStillBringingUpIsNotSaidUntilItGaveUp() async throws {
        let world = World()
        defer { world.close() }
        world.microphone.isRecoveringSession = true
        try await world.call()
        try await world.listening()
        let opened = world.opened
        await world.seconds(5)
        #expect(!world.calls.roomIsSilent && world.opened == opened)
        world.microphone.isRecoveringSession = false
        await world.seconds(1)
        #expect(world.calls.roomIsSilent)
        await soon("started over") { world.opened == opened + 1 }
        world.room(0.75)
        await soon("heard") { !world.calls.roomIsSilent && world.line.toCaller.samples.contains(0.75) }
    }

    @Test func anAudioSessionThatNeverCameUpAfterTheAnswerIsSaidAndSetUpAgain() async throws {
        let world = World()
        defer { world.close() }
        world.microphone.prepareError = NSError(domain: "FakeAudio", code: 4)
        try await world.call()
        await soon("captions all the same") { world.pipeline.phase == .listening }
        await world.seconds(2)
        #expect(!world.calls.roomIsSilent && !world.calls.microphoneIsOn)
        await world.seconds(1)
        #expect(world.calls.roomIsSilent && world.line.phase.isConnected)
        world.microphone.prepareError = nil
        await world.seconds(3)
        await soon("the microphone, for the caller") { world.audio.isCapturing }
        world.room(0.75)
        await soon("the person at the caller's") { world.line.toCaller.samples.contains(0.75) }
        #expect(!world.calls.roomIsSilent && world.calls.microphoneIsOn)
    }

    @Test(arguments: BrokenMicrophone.allCases)
    func aMicrophoneThatCannotOpenAtTheStartCostsNoneOfTheCallersWords(broken: BrokenMicrophone) async throws {
        let world = World()
        defer { world.close() }
        world.breakMicrophone(broken)
        try await world.call()
        try await world.listening()
        world.line.sound?.hear([Float](repeating: 0.5, count: 1_600))
        await soon("the caller in the captions") { world.engine.samplesSeen.contains(0.5) }
        world.engine.emit(token(UUID(), "hello", final: true))
        await soon("their words") { world.pipeline.committedLineCount == 1 }
        #expect(!world.calls.microphoneIsOn && !world.audio.isCapturing && world.line.phase.isConnected)
        await world.seconds(3)
        #expect(world.calls.roomIsSilent && !world.calls.microphoneIsOn && world.pipeline.phase == .listening)
        #expect(!world.calls.microphoneIsNotAllowed)
        await soon("the silence that finishes a line") {
            world.engine.samplesSeen.count >= 32_000 && world.engine.samplesSeen.suffix(16_000).allSatisfy { $0 == 0 }
        }
        world.repairMicrophone()
        await world.seconds(3)
        await soon("the microphone") { world.audio.isCapturing }
        world.room(0.75)
        await soon("the room, everywhere") {
            world.calls.microphoneIsOn && world.detector.loudest == 0.75 && world.line.toCaller.samples.contains(0.75)
        }
        #expect(!world.calls.roomIsSilent && world.engine.streamsStarted == 1 && world.pipeline.phase == .listening)
    }

    @Test(arguments: BrokenMicrophone.allCases)
    func aMicrophoneStillBrokenAfterTheCallIsTheUsualFailure(broken: BrokenMicrophone) async throws {
        let world = World()
        defer { world.close() }
        await world.pipeline.start(settings: world.settings)
        #expect(world.pipeline.phase == .listening)
        world.breakMicrophone(broken)
        try await world.call()
        await soon("captions for the call") { world.pipeline.phase == .listening && world.engine.streamsStarted == 2 }
        world.line.end(.callerLeft)
        await soon("the usual failure") { world.pipeline.phase.failure?.kind == .audioSessionFailed }
        #expect(!world.audio.isCapturing && !world.calls.roomIsSilent)
    }

    @Test(arguments: [false, true])
    func aCallerIsCaptionedAlsoWithoutLeaveToHearTheRoom(isAskedMeanwhile: Bool) async throws {
        let world = World()
        defer {
            world.microphone.permissionIsPending = false
            world.close()
        }
        if isAskedMeanwhile { world.microphone.permissionIsPending = true } else { world.microphone.permissionAnswer = .denied }
        world.microphone.startError = NSError(domain: "FakeAudio", code: 5)
        try await world.call()
        #expect(world.calls.roomIsSilent && world.calls.microphoneIsNotAllowed)
        try await world.listening()
        world.line.sound?.hear([Float](repeating: 0.5, count: 1_600))
        await soon("the caller in the captions") { world.engine.samplesSeen.contains(0.5) }
        await soon("asked") { world.microphone.calls.contains("requestPermission") }
        await world.seconds(4)
        #expect(world.calls.roomIsSilent && world.calls.microphoneIsNotAllowed && !world.calls.microphoneIsOn)
        let opened = world.opened, prepared = world.microphone.preparedFor.count
        await world.seconds(60)
        #expect(world.opened == opened && world.microphone.preparedFor.count == prepared, "nothing is tried while it is forbidden")
        world.microphone.startError = nil
        world.microphone.permissionAnswer = .granted
        world.microphone.permissionIsPending = false
        await world.seconds(1)
        #expect(!world.calls.microphoneIsNotAllowed)
        await soon("the microphone") { world.audio.isCapturing }
        world.room(0.75)
        await soon("the person at the caller's") { world.calls.microphoneIsOn && world.line.toCaller.samples.contains(0.75) }
        #expect(!world.calls.roomIsSilent && world.engine.streamsStarted == 1)
        world.line.end(.callerLeft)
        await soon("off") { world.pipeline.phase == .idle }
        world.microphone.permissionAnswer = .denied
        await world.pipeline.start(settings: world.settings)
        #expect(world.pipeline.phase.failure?.kind == .microphonePermissionDenied && !world.calls.microphoneIsNotAllowed)
    }

    @Test func withNoCallWhatTheMicrophoneCannotDoIsSaidAsBefore() async throws {
        let microphone = FakeAudioCapturer()
        let audio = CallAudioSwitch(microphone)
        microphone.prepareError = NSError(domain: "FakeAudio", code: 4)
        await #expect(throws: NSError.self) { try await audio.prepareSession(preferredInputUID: nil) }
        microphone.startError = NSError(domain: "FakeAudio", code: 3)
        #expect(throws: NSError.self) { _ = try audio.startCapture() }
        #expect(throws: NSError.self) { _ = try audio.startRoomCapture() }
        #expect(!audio.isCapturing)
        audio.enter(CallSound())
        #expect(throws: NSError.self) { _ = try audio.startRoomCapture() }
    }

    @Test func theMicrophoneShowsOnOnlyOnceSoundReallyGoesOut() async throws {
        let world = World()
        defer { world.close() }
        try await world.call()
        try await world.listening()
        func recorded(_ value: Float, at began: Double?) async {
            let heard = world.detector.samplesHeard
            world.microphone.push([Float](repeating: value, count: 1_600), began: began)
            await soon("read") { world.detector.samplesHeard > heard }
        }
        let before = ProcessInfo.processInfo.systemUptime - 60
        #expect(world.audio.isCapturing && !world.calls.microphoneIsOn)
        await recorded(0.125, at: nil)
        await recorded(0.125, at: before)
        #expect(!world.calls.microphoneIsOn && world.line.toCaller.samples.isEmpty)
        world.room(0.25)
        await soon("on") { world.calls.microphoneIsOn }
        #expect(world.line.toCaller.samples.contains(0.25))
        world.line.isMuted = true
        #expect(!world.calls.microphoneIsOn)
        await recorded(0.5, at: ProcessInfo.processInfo.systemUptime)
        world.line.isMuted = false
        #expect(!world.calls.microphoneIsOn)
        await recorded(0.5, at: before)
        #expect(!world.calls.microphoneIsOn && !world.line.toCaller.samples.contains(0.5))
        world.room(0.75)
        await soon("on again") { world.calls.microphoneIsOn }
        #expect(world.line.toCaller.samples.contains(0.75))
        // Too short for a single piece of sound to arrive in it.
        world.line.isMuted = true
        world.line.isMuted = false
        #expect(!world.calls.microphoneIsOn)
        world.room(0.875)
        await soon("on once more") { world.calls.microphoneIsOn && world.line.toCaller.samples.contains(0.875) }
    }

    @Test func theMicrophoneShowsOffAfterASecondInWhichNothingWentOut() async throws {
        let world = World()
        defer { world.close() }
        try await world.call()
        try await world.listening()
        world.room(0.25)
        await soon("on") { world.calls.microphoneIsOn && world.signClock.waits == [1] }
        world.signClock.pass(0.9)
        #expect(world.calls.microphoneIsOn)
        // It still delivers: the second starts again.
        world.room(0.75)
        await soon("the next piece") { world.line.toCaller.samples.contains(0.75) && world.signClock.waits == [1] }
        for _ in 0..<20 { await Task.yield() }
        world.signClock.pass(0.9)
        for _ in 0..<20 { await Task.yield() }
        #expect(world.calls.microphoneIsOn)
        // And then nothing comes any more, not even a silence.
        world.signClock.pass(0.1)
        await soon("off") { !world.calls.microphoneIsOn }
        #expect(world.audio.isCapturing && !world.calls.roomIsSilent)
        world.room(0.875)
        await soon("on again") { world.calls.microphoneIsOn }
    }

    @Test func aMuteInOzenIsNotASilentRoomAndASilentRoomShowsInAMuteToo() async throws {
        let world = World()
        defer { world.close() }
        try await world.call()
        try await world.listening()
        world.line.isMuted = true
        for _ in 0..<200 { world.room(0.001) }
        await soon("the detector went on") { world.detector.samplesHeard >= 200 * 1_600 }
        #expect(!world.calls.roomIsSilent)
        for _ in 0..<82 { world.room(0) }
        await soon("said") { world.calls.roomIsSilent }
        #expect(world.line.toCaller.samples.isEmpty)
    }

    @Test func zerosAreNoticedWhileOnlyTheCallerListensAndForgottenWithTheCall() async throws {
        let world = World(engines: [.whisperKit: FakeEngine(availability: .unavailable(EngineUnavailability(kind: .modelLoadFailed, detail: "no model")))])
        defer { world.close() }
        try await world.call()
        await soon("the microphone, for the caller alone") { world.audio.isCapturing && world.pipeline.phase.failure != nil }
        for _ in 0..<82 { world.room(0) }
        await soon("said") { world.calls.roomIsSilent }
        #expect(world.audio.isCapturing)
        world.line.end(.callerLeft)
        #expect(!world.calls.roomIsSilent)
    }

    @Test func onlyRealSoundEndsASilentRoomAlsoWhileTheSystemBringsTheMicrophoneBack() async throws {
        let world = World()
        defer { world.close() }
        try await world.call()
        try await world.listening()
        for _ in 0..<82 { world.room(0) }
        await soon("said") { world.calls.roomIsSilent }
        world.microphone.isRecoveringSession = true
        let heard = world.detector.samplesHeard
        world.room(0)
        await soon("the zeros are through") { world.detector.samplesHeard > heard }
        #expect(world.calls.roomIsSilent && !world.calls.microphoneIsOn)
        world.room(0.75)
        await soon("heard") { !world.calls.roomIsSilent }
    }

    @Test func nothingRingsDuringARealPhoneCallAndWhatRangIsDeclined() async throws {
        let world = World()
        defer { world.close() }
        world.line.ring(name: "Dana", id: "a")
        #expect(world.line.phase.isBusy)
        world.pipeline.systemInterruptionChanged(active: true)
        #expect(world.line.phase == .ended(IncomingCall(id: "a", name: "Dana"), .declined))
        world.line.ring(name: "Noa", id: "b")
        world.line.ring(source: .line, id: "c")
        #expect(world.line.phase.call?.id == "a")
        world.line.open(for: IncomingCall(id: "p", source: .line))
        #expect(world.line.phase == .ended(IncomingCall(id: "p", source: .line), .declined))
        world.pipeline.systemInterruptionChanged(active: false)
        world.line.ring(source: .line, id: "d")
        #expect(world.line.phase == .ringing(IncomingCall(id: "d", source: .line)))
    }

    // MARK: - What a marked problem keeps

    @Test(arguments: ["hangs up", "pauses", "stops"])
    func aMarkedProblemKeepsNothingOfACall(leaving: String) async throws {
        let world = World()
        defer { world.close() }
        await world.pipeline.start(settings: world.settings)
        world.room(0.125)
        await soon("the room, kept") { world.pipeline.recentAudioSamples.contains(0.125) }
        world.engine.emit(token(UUID(), "from the room", final: true))
        await soon("a line") { world.pipeline.committedLineCount == 1 }
        try await world.call(from: "", source: .line)
        await soon("captions on the call") { world.engine.streamsStarted == 2 && world.pipeline.phase == .listening }
        world.line.sound?.hear([Float](repeating: 0.5, count: 1_600))
        world.engine.emit(token(UUID(), "from the caller", final: true))
        await soon("the caller, captioned") { world.engine.samplesSeen.contains(0.5) && world.pipeline.committedLineCount == 2 }
        #expect(world.pipeline.recentAudioSamples.isEmpty)
        #expect(world.pipeline.segmentsOutsideCalls.map(\.text) == ["from the room"])
        switch leaving {
        case "pauses": world.pipeline.pause(releasingAudio: true)
        case "stops": world.pipeline.stop()
        default: world.line.hangUp()
        }
        #expect(world.pipeline.recentAudioSamples.isEmpty)
        await soon("the conversation is closed") { world.conversations.asked.count == 2 }
        #expect(world.pipeline.recentAudioSamples.isEmpty)
        #expect(world.pipeline.segmentsOutsideCalls.map(\.text) == ["from the room"])
        if leaving != "hangs up" { await world.pipeline.start(settings: world.settings); await world.pipeline.resume(settings: world.settings) }
        await soon("captions on the room") { world.engine.streamsStarted == 3 && world.pipeline.phase == .listening }
        world.engine.emit(token(UUID(), "after it", final: true))
        await world.captionsHearTheRoom(0.625)
        await soon("a line of the room") { world.pipeline.segmentsOutsideCalls.map(\.text) == ["from the room", "after it"] }
        #expect(world.pipeline.recentAudioSamples.contains(0.625) && !world.pipeline.recentAudioSamples.contains(0.5))
    }

    // MARK: - What captions were before

    @Test func runningCaptionsReturnToTheMicrophoneAfterTheCall() async throws {
        let world = World()
        defer { world.close() }
        await world.pipeline.start(settings: world.settings)
        world.engine.emit(token(UUID(), "from the room", final: true))
        await soon("a line") { world.pipeline.committedLineCount == 1 }
        try await world.call()
        await soon("captions on the call") { world.engine.streamsStarted == 2 && world.pipeline.phase == .listening }
        world.engine.emit(token(UUID(), "from Dana", final: true))
        await soon("the caller's line") { world.pipeline.segments.count == 2 }
        world.line.end(.callerLeft)
        await soon("captions on the room") { world.engine.streamsStarted == 3 && world.pipeline.phase == .listening }
        await world.captionsHearTheRoom(0.625)
        #expect(world.conversations.asked == ["Dana after from the room", "- after from the room/from Dana"])
        #expect(!world.audio.isInCall && !world.line.toCaller.samples.contains(0.625))
    }

    @Test(arguments: [false, true])
    func captionsThatWereOffOrPausedStartForTheCallAndAreSoAgain(paused: Bool) async throws {
        let world = World()
        defer { world.close() }
        if paused {
            await world.pipeline.start(settings: world.settings)
            world.pipeline.pause(releasingAudio: true)
        }
        let before = world.pipeline.phase
        #expect(before == (paused ? .paused : .idle))
        try await world.call()
        await soon("captions for the call") { world.pipeline.phase == .listening }
        world.line.sound?.hear([Float](repeating: 0.5, count: 1_600))
        await soon("the caller in the captions") { world.engine.samplesSeen.contains(0.5) }
        world.line.hangUp()
        await soon("as before") { world.conversations.asked.count == 2 && world.pipeline.phase == before }
        #expect(!world.microphone.isCapturing && !world.audio.isCapturing)
        #expect(world.microphone.endSessionCalls > 0 && world.microphone.endSessionWhileCapturing == 0)
    }

    @Test func aNightOfSoundsOnlyIsOneAgainAfterTheCall() async throws {
        let world = World()
        defer { world.close() }
        await world.pipeline.listenForSoundsOnly(settings: world.settings)
        try #require(world.pipeline.soundsOnlyChosen)
        world.line.ring(name: "Dana")
        #expect(world.line.phase == .idle)
        try await world.call(from: "", source: .line)
        await soon("captions for the call") { world.pipeline.phase == .listening && !world.pipeline.soundsOnlyChosen }
        world.line.end(.callerLeft)
        await soon("sounds only again") { world.pipeline.soundsOnlyChosen && world.pipeline.isListeningForSoundsOnly }
        #expect(world.pipeline.phase == .idle)
        for chunk in Self.alarm {
            world.microphone.push(chunk)
            await Task.yield()
        }
        await soon("the alarm") { !world.pipeline.soundAlerts.isEmpty }
    }

    @Test(arguments: [false, true])
    func aPersonWhoPausesOrStopsEndsTheCallAndItStaysSo(stops: Bool) async throws {
        let world = World()
        defer { world.close() }
        await world.pipeline.start(settings: world.settings)
        try await world.call()
        await soon("captions on the call") { world.engine.streamsStarted == 2 && world.pipeline.phase == .listening }
        if stops { world.pipeline.stop() } else { world.pipeline.pause(releasingAudio: true) }
        #expect(world.line.phase.call?.name == "Dana" && !world.line.phase.isBusy)
        await soon("the conversation is closed") { world.conversations.asked.count == 2 }
        #expect(world.pipeline.phase == (stops ? .idle : .paused))
        #expect(world.engine.streamsStarted == 2 && !world.microphone.isCapturing)
    }

    // MARK: - When captions can't, or not yet

    @Test func captionsThatCantStartLeaveTheCallGoingAndSayWhy() async throws {
        let world = World(engines: [.whisperKit: FakeEngine(availability: .unavailable(EngineUnavailability(kind: .modelLoadFailed, detail: "no model")))])
        defer { world.close() }
        try await world.call()
        await soon("the reason") { world.pipeline.phase.failure?.engineUnavailability?.detail == "no model" }
        #expect(world.line.phase.isConnected)
        await soon("the microphone, for the caller alone") { world.audio.isCapturing }
        await soon("the person at the caller's") {
            world.room(0.75)
            return world.line.toCaller.samples.contains(0.75)
        }
        world.line.end(.callerLeft)
        await soon("off again") { world.pipeline.phase == .idle && !world.microphone.isCapturing }
    }

    @Test func whatIsSaidWhileTheModelLoadsReachesBothSides() async throws {
        let engine = FakeEngine()
        let gate = PrepareGate()
        engine.prepareGate = gate
        let world = World(engines: [.whisperKit: engine])
        defer { world.close() }
        try await world.call()
        world.line.sound?.hear([Float](repeating: 0.5, count: 1_600))
        await soon("the person at the caller's") {
            world.room(0.75)
            return world.line.toCaller.samples.contains(0.75)
        }
        #expect(world.pipeline.phase.isTransitioning && engine.samplesSeen.isEmpty)
        await gate.open()
        await soon("the first words in the captions") { engine.samplesSeen.first == 0.5 }
        #expect(world.pipeline.phase == .listening)
    }

    @Test func aCallThatEndsWhileTheModelLoadsLeavesCaptionsOff() async throws {
        let engine = FakeEngine()
        let gate = PrepareGate()
        engine.prepareGate = gate
        let world = World(engines: [.whisperKit: engine])
        defer { world.close() }
        try await world.call()
        await soon("loading") { world.pipeline.phase.isTransitioning }
        world.line.hangUp()
        await soon("off") { world.pipeline.phase == .idle && world.conversations.asked.count == 2 }
        await gate.open()
        await soon("nothing captures") { !world.microphone.isCapturing }
        #expect(world.pipeline.phase == .idle && engine.streamsStarted == 0)
    }

    @Test func alertsKeepToTheRoomWhileCaptionsWaitForTheirEngineInACall() async throws {
        let home = FakeEngine(kind: .homeServer)
        home.availability = .unavailable(.homeServerRejected("wrong code"))
        let world = World(engines: [.whisperKit: FakeEngine(), .homeServer: home])
        defer { world.close() }
        world.settings.engine = .homeServer
        try await world.call()
        await soon("a failure or a cover") { world.pipeline.phase.failure != nil || world.pipeline.isListeningForSoundsOnly || world.pipeline.phase == .listening }
        for chunk in Self.alarm {
            world.line.sound?.hear(chunk)
            await Task.yield()
        }
        for chunk in Self.quiet(20) { world.microphone.push(chunk) }
        await soon("the room") { !world.line.toCaller.samples.isEmpty }
        #expect(world.pipeline.soundAlerts.isEmpty && world.detector.loudest < 0.01)
    }

    // MARK: - Other calls and lost computers

    @Test func aRealPhoneCallEndsTheCallAndCaptionsComeBackAfterIt() async throws {
        let world = World()
        defer { world.close() }
        await world.pipeline.start(settings: world.settings)
        try await world.call()
        await soon("captions on the call") { world.engine.streamsStarted == 2 && world.pipeline.phase == .listening }
        world.pipeline.systemInterruptionChanged(active: true)
        #expect(world.line.phase == .ended(try #require(world.line.phase.call), .hungUp))
        await soon("the conversation is closed") { world.conversations.asked.count == 2 }
        #expect(world.engine.streamsStarted == 2)
        world.pipeline.systemInterruptionChanged(active: false)
        await soon("captions on the room") { world.engine.streamsStarted == 3 && world.pipeline.phase == .listening }
        await world.captionsHearTheRoom(0.625)
    }

    @Test func captionsGoOnWhenTheHomeComputerVanishesInACall() async throws {
        let home = FakeEngine(kind: .homeServer), phone = FakeEngine()
        let world = World(engines: [.whisperKit: phone, .homeServer: home])
        defer { world.close() }
        world.settings.engine = .homeServer
        await world.pipeline.start(settings: world.settings)
        try await world.call()
        await soon("the computer on the call") { home.streamsStarted == 2 && world.pipeline.phase == .listening }
        home.availability = .unavailable(.homeServerUnreachable("gone"))
        home.endStream(throwing: EngineUnavailability.homeServerUnreachable("gone"))
        await soon("the phone's model covers") { phone.streamsStarted == 1 && world.pipeline.phase == .listening }
        world.line.end(.lineLost)
        await soon("the phone's model on the room") { phone.streamsStarted == 2 && world.pipeline.phase == .listening }
        await soon("the room in the captions") {
            world.room(0.625)
            return phone.samplesSeen.contains(0.625)
        }
        #expect(world.pipeline.isCoveringForCloud)
    }

    @Test func aSecondCallRightAfterTheFirstKeepsWhatCaptionsWereBeforeBoth() async throws {
        let world = World()
        defer { world.close() }
        let waits = ManualTicks()
        world.pipeline.switchBackSleep = { await waits.sleep($0) }
        try await world.call(from: "Dana")
        try await world.listening()
        world.engine.emit(token(UUID(), "bye"))
        await soon("an open line") { world.pipeline.segments.count == 1 }
        world.line.end(.callerLeft)
        await soon("waiting for the rest") { waits.sleepers == 1 }
        try await world.call(from: "Noa")
        await soon("the second call's captions") {
            waits.releaseOldest()
            return world.engine.streamsStarted == 2 && world.pipeline.phase == .listening
        }
        world.line.end(.callerLeft)
        await soon("off, as before both") {
            waits.releaseOldest()
            return world.pipeline.phase == .idle
        }
        #expect(world.conversations.asked == ["Dana after ", "Noa after bye…", "- after bye…"])
    }

    // MARK: - What the caller is shown

    @Test func theCallerSeesOnlyWhatCaptionsMadeOfThisCall() async throws {
        let world = World()
        defer { world.close() }
        await world.pipeline.start(settings: world.settings)
        world.engine.emit(token(UUID(), "a secret from the room", final: true))
        await soon("a line") { world.pipeline.committedLineCount == 1 }
        try await world.call()
        await soon("captions on the call") { world.engine.streamsStarted == 2 && world.pipeline.phase == .listening }
        world.engine.emit(token(UUID(), "hello savta", final: true))
        let id = UUID()
        world.engine.emit(token(id, "how are"))
        await soon("two lines of the call") { world.pipeline.segments.count == 3 }
        await soon("shown") {
            world.clock.pass(0.5)
            return world.line.heardTexts.last == "hello savta how are"
        }
        world.settings.calls.showsCallerWhatWasHeard = false
        world.engine.emit(token(id, "how are you", final: true))
        await soon("the line is finished") { world.pipeline.committedLineCount == 3 }
        await world.look()
        #expect(world.line.heardTexts.allSatisfy { !$0.contains("secret") && !$0.contains("you") })
        world.line.end(.callerLeft)
        await soon("on the room") { world.engine.streamsStarted == 3 && world.pipeline.phase == .listening }
        world.engine.emit(token(UUID(), "after the call", final: true))
        await soon("a line of the room") { world.pipeline.committedLineCount == 4 }
        #expect(world.line.heardTexts.allSatisfy { !$0.contains("after") })
    }

    @Test func aHiddenPersonIsNeverShownToTheCaller() async throws {
        let world = World()
        defer { world.close() }
        world.settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        try await world.call()
        try await world.listening()
        let id = UUID()
        world.engine.emit(token(id, "words of the reader"))
        await soon("the words") { world.pipeline.stats.tokensReceived == 1 }
        for _ in 0..<2 { world.line.sound?.hear([Float](repeating: 0.5, count: 24_000)) }
        await soon("the voice") { world.pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } >= 2 }
        world.engine.emit(token(id, "words of the reader", final: true))
        await soon("the final") { world.pipeline.stats.tokensReceived == 2 }
        await world.look()
        #expect(world.pipeline.segments.isEmpty && world.line.heardTexts.isEmpty)
    }

    @Test func aCallerNeverSeesWhatTheCallerBeforeThemSaid() async throws {
        let world = World()
        defer { world.close() }
        try await world.call(from: "Dana")
        try await world.listening()
        world.engine.emit(token(UUID(), "hello", final: true))
        await soon("a line") { world.pipeline.committedLineCount == 1 }
        await world.look()
        #expect(world.line.heardTexts.last == "hello")
        world.line.end(.callerLeft)
        await soon("off") { world.pipeline.phase == .idle }
        let before = world.line.heardTexts.count
        try await world.call(from: "Noa")
        await soon("captions again") { world.pipeline.phase == .listening && world.engine.streamsStarted == 2 }
        await world.look()
        world.engine.emit(token(UUID(), "good evening", final: true))
        await soon("a second line") { world.pipeline.committedLineCount == 2 }
        await world.look()
        #expect(Array(world.line.heardTexts.dropFirst(before)) == ["good evening"])
        #expect(world.pipeline.segments.map(\.text) == ["hello", "good evening"])
    }

    @Test func theWordsForACallerAreAskedOnlyForALinks() async throws {
        let world = World()
        defer { world.close() }
        try await world.call(from: "The bank", source: .line)
        try await world.listening()
        world.engine.emit(token(UUID(), "hello", final: true))
        await soon("a line") { world.pipeline.committedLineCount == 1 }
        #expect(world.asked.isEmpty && !world.pipeline.displayName(for: world.pipeline.segments[0]).contains("in the call"))
    }

    @Test func anOrdinaryCallIsShownNothingAndALinesCallerNamesItsLines() async throws {
        let world = World()
        defer { world.close() }
        try await world.call(from: "", source: .line)
        try await world.listening()
        world.engine.emit(token(UUID(), "hello", final: true))
        await soon("a line") { world.pipeline.committedLineCount == 1 }
        await world.seconds(1)
        #expect(world.line.heardTexts.isEmpty && !world.pipeline.displayName(for: world.pipeline.segments[0]).contains("in the call"))
        world.line.end(.callerLeft)
        await soon("off") { world.pipeline.phase == .idle }
        try await world.call(from: "Dana")
        await soon("captions again") { world.pipeline.phase == .listening && world.engine.streamsStarted == 2 }
        world.engine.emit(token(UUID(), "hi", final: true))
        await soon("a second line") { world.pipeline.committedLineCount == 2 }
        let theirs = try #require(world.pipeline.segments.last)
        #expect(world.pipeline.displayName(for: theirs) == "Dana (in the call)")
        #expect(world.pipeline.speakerNames()(theirs) == "Dana (in the call)")
        #expect(!world.pipeline.displayName(for: world.pipeline.segments[0]).contains("in the call"))
    }

    @Test func aCallersLineHasItsNameAndItsColorFromTheFirstMomentAndKeepsThem() async throws {
        let world = World()
        defer { world.close() }
        try await world.call(from: "Dana")
        try await world.listening()
        var looks: [String] = []
        world.pipeline.onCaptionsChanged = { [pipeline = world.pipeline] in
            guard let line = pipeline.segments.last else { return }
            let isHeaded = CaptionLayout.showsSpeakerLabel(for: line, after: nil, name: pipeline.displayName(for:))
            looks.append("\(line.text): \(pipeline.displayName(for: line)), \(isHeaded), \(pipeline.speakerNames()(line))")
        }
        let id = UUID()
        world.engine.emit(token(id, "hello", final: false))
        await soon("the line") { !looks.isEmpty }
        #expect(looks.first == "hello: Dana (in the call), true, Dana (in the call)")
        let voice = try #require(world.pipeline.segments.first?.speakerClusterID)
        world.pipeline.give([1, 0, 0], clusterID: 0, toLine: id)
        world.engine.emit(token(id, "hello there", final: true))
        await soon("finished") { world.pipeline.committedLineCount == 1 }
        world.engine.emit(token(UUID(), "bye", final: true))
        await soon("a second line") { world.pipeline.committedLineCount == 2 }
        #expect(looks.allSatisfy { $0.hasSuffix(": Dana (in the call), true, Dana (in the call)") })
        #expect(world.pipeline.segments.map(\.speakerClusterID) == [voice, voice])
        world.line.end(.callerLeft)
        await soon("off") { world.pipeline.phase == .idle }
        world.pipeline.give([1, 0, 0], clusterID: 0, toLine: id)
        #expect(world.pipeline.segments.map(\.speakerClusterID) == [voice, voice])
        try await world.call(from: "Noa")
        await soon("captions again") { world.pipeline.phase == .listening && world.engine.streamsStarted == 2 }
        world.engine.emit(token(UUID(), "hi", final: true))
        await soon("a third line") { world.pipeline.committedLineCount == 3 }
        let theirs = try #require(world.pipeline.segments.last)
        #expect(world.pipeline.displayName(for: theirs) == "Noa (in the call)" && theirs.speakerClusterID != voice)
        #expect(world.pipeline.nameLine(theirs, name: "Dana") == .notNamed)
    }

    @Test func aLineNeverGoesOnUnderWhoeverSpokeBeforeTheCallBeganOrEnded() async throws {
        let world = World()
        defer { world.close() }
        var begins: [String: Bool] = [:]
        world.pipeline.onCaptionsChanged = { [pipeline = world.pipeline] in
            let lines = pipeline.segments
            guard let line = lines.last, begins[line.text] == nil else { return }
            begins[line.text] = CaptionLayout.startsAfterQuiet(line, previous: lines.dropLast().last)
        }
        func say(_ words: String...) async {
            for text in words {
                let before = world.pipeline.committedLineCount
                world.engine.emit(token(UUID(), text, final: true))
                await soon("a line") { world.pipeline.committedLineCount == before + 1 }
            }
        }
        func turn(_ streams: Int) async {
            await soon("captions \(streams)") { world.pipeline.phase == .listening && world.engine.streamsStarted == streams }
        }
        await world.pipeline.start(settings: world.settings)
        await turn(1)
        await say("room", "room too")
        try await world.call(from: "Dana")
        await turn(2)
        await say("dana", "dana too")
        world.line.end(.callerLeft)
        await turn(3)
        await say("room again")
        try await world.call(from: "")
        await turn(4)
        await say("nameless", "nameless too")
        world.line.end(.callerLeft)
        await turn(5)
        try await world.call(from: "", source: .line)
        await turn(6)
        await say("phone", "phone too")
        #expect(begins == [
            "room": false, "room too": false, "dana": true, "dana too": false, "room again": true,
            "nameless": true, "nameless too": false, "phone": true, "phone too": false,
        ])
        let locked = LockScreenCaptions.lines(from: world.pipeline.segments, languageCode: "en", count: 4) { world.pipeline.displayName(for: $0) }
        #expect(locked.map(\.text) == ["phone", "phone too"])
    }

    // MARK: - The switch and the settings

    @Test func withNoCallTheSwitchIsTheMicrophone() async throws {
        let microphone = FakeAudioCapturer()
        let audio = CallAudioSwitch(microphone)
        var lost = 0
        audio.onCaptureLost = { lost += 1 }
        try await audio.prepareSession(preferredInputUID: "builtin")
        let sound = try audio.startCapture()
        #expect(audio.roomSound == nil && audio.isCapturing)
        microphone.push([0.5])
        var heard = sound.makeAsyncIterator()
        #expect(await heard.next() == [0.5])
        microphone.onCaptureLost?()
        #expect(lost == 1)
        audio.stopCapture()
        audio.endSession()
        #expect(!audio.isCapturing && microphone.endSessionCalls == 1)
        #expect(microphone.calls == ["prepareSession", "startCapture", "stopCapture"])
    }

    @Test func aLateWordThatAnOldRecordingWasLostDoesNotReachTheNewerCaptions() async throws {
        let microphone = FakeAudioCapturer()
        let audio = CallAudioSwitch(microphone)
        var told: [String] = []
        audio.onCaptureLost = { told.append("old") }
        let oldRecording = try #require(microphone.onCaptureLost)
        audio.onCaptureLost = { told.append("new") }
        oldRecording()
        #expect(told == ["old"])
        audio.enter(CallSound { _ in })
        let forTheCallerAlone = try #require(microphone.onCaptureLost)
        _ = try audio.startCapture()
        let opened = microphone.calls.filter { $0 == "startCapture" }.count
        forTheCallerAlone()
        for _ in 0..<20 { await Task.yield() }
        #expect(microphone.calls.filter { $0 == "startCapture" }.count == opened && audio.isCapturing)
        microphone.onCaptureLost?()
        await soon("started over, and captions not told") { microphone.calls.filter { $0 == "startCapture" }.count == opened + 1 }
        #expect(told == ["old"])
        audio.stopCapture()
        audio.leave()
        microphone.onCaptureLost?()
        #expect(told == ["old", "new"])
    }

    @Test func whatCaptionsHadNotTakenWhenTheyStoppedComesFirstTheNextTime() async throws {
        let audio = CallAudioSwitch(FakeAudioCapturer())
        let caller = CallSound()
        audio.enter(caller)
        caller.hear([0.1])
        var first = try audio.startCapture().makeAsyncIterator()
        [0.2, 0.3, 0.4].forEach { caller.hear([$0]) }
        #expect(await first.next() == [0.1])
        #expect(await first.next() == [0.2])
        audio.stopCapture()
        #expect(await first.next() == nil)
        caller.hear([0.5])
        // The caller hangs up before captions are back.
        caller.finish()
        audio.callerLeft()
        var second = try audio.startCapture().makeAsyncIterator()
        for value: Float in [0.3, 0.4, 0.5] { #expect(await second.next() == [value]) }
        #expect(await second.next() == nil, "and then the recognizer hears that no more comes")
        audio.leave()
    }

    @Test func aMicrophoneLostWhileOpenForTheCallerAloneIsOpenedAgain() async throws {
        let microphone = FakeAudioCapturer()
        let audio = CallAudioSwitch(microphone)
        try await audio.prepareSession(preferredInputUID: nil)
        let caller = FakeCallLine.SentSound()
        let sound = CallSound { caller.append($0) }
        sound.sendsRoom = true
        audio.enter(sound)
        #expect(audio.isCapturing)
        audio.endSession()
        #expect(microphone.endSessionCalls == 0)
        microphone.onCaptureLost?()
        await soon("opened again") { microphone.calls.filter { $0 == "startCapture" }.count == 2 }
        microphone.push([0.5])
        await soon("the person at the caller's") { caller.samples == [0.5] }
        audio.leave()
        #expect(!audio.isCapturing && !microphone.isCapturing && microphone.endSessionCalls == 1)
    }

    @Test func theLineFollowsTheSetting() {
        let world = World()
        defer { world.close() }
        world.line.change(to: .off)
        world.calls.settingsChanged()
        #expect(world.line.state == .ready)
        world.settings.calls.takesCalls = false
        world.calls.settingsChanged()
        #expect(world.line.state == .off)
    }

    @Test func aCallAnsweredBeforeTheRestOfTheAppExistedIsTakenUp() async throws {
        let microphone = FakeAudioCapturer()
        let audio = CallAudioSwitch(microphone)
        let engine = FakeEngine()
        let line = FakeCallLine()
        line.open(for: IncomingCall(id: "p", source: .line))
        line.answer()
        line.sound?.hear([Float](repeating: 0.5, count: 1_600))
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled)
        pipeline.switchBackSleep = { _ in try? await Task.sleep(for: .milliseconds(2)) }
        let calls = CallCaptions(line: line, audio: audio, pipeline: pipeline, settings: { .default }, speaker: { $0.name }, sleep: { [clock = StepClock()] in try await clock.sleep($0) }) { _ in }
        await soon("the first words") { engine.samplesSeen.first == 0.5 && pipeline.phase == .listening }
        #expect(audio.isCapturing && !calls.microphoneIsOn)
        microphone.push([0.25])
        await soon("the person at the caller's") { calls.microphoneIsOn }
        line.hangUp()
        await soon("off") { pipeline.phase == .idle }
    }
}

/// Steps of a wait that pass by themselves up to a point and stop there:
/// one at a time, thousands of them outlast a test's patience on a busy
/// machine.
private final class Steps: @unchecked Sendable {
    private let lock = NSLock()
    private var allowed = 0
    private var begun = 0
    private var held: [CheckedContinuation<Void, Never>] = []

    var taken: Int { lock.withLock { begun } }
    var isHeld: Bool { lock.withLock { !held.isEmpty } }

    func pass(upTo count: Int) {
        let next = lock.withLock {
            allowed = count
            defer { held = [] }
            return held
        }
        next.forEach { $0.resume() }
    }

    func sleep(_ seconds: TimeInterval) async {
        await withCheckedContinuation { step in
            let passes = lock.withLock {
                begun += 1
                if begun > allowed { held.append(step) }
                return begun <= allowed
            }
            if passes { step.resume() }
        }
    }
}

/// What a caller says just before the end, recognized by one that closes a
/// line only at a silence, or when it is told that no more comes.
@MainActor
struct LastWordsTests {
    enum Listener: CaseIterable, Sendable {
        case phone, cloud, homeComputer
    }

    enum Before: CaseIterable, Sendable {
        case running, paused, off
    }

    private static func recognizer(_ who: Listener) -> any TranscriptionEngine {
        switch who {
        case .phone: ClosesAtSilence(.whisperKit)
        case .cloud: ClosesAtSilence(.cloud)
        case .homeComputer: HomeServerEngine(address: "10.0.0.5", token: { "1234" }, connector: ListeningComputer(), handshakeSeconds: 120)
        }
    }

    private func hears(_ world: World, _ words: String) async {
        await soon("the guess") { world.written.last?.hasSuffix("\(words) (open)") == true }
    }

    @Test(arguments: Listener.allCases, [false, true])
    func theyAreWrittenToTheirEndWhoeverHangsUp(listener: Listener, byThePerson: Bool) async throws {
        let world = World(recognizer: Self.recognizer(listener))
        defer { world.close() }
        try await world.call()
        world.callerSays("see you tomorrow")
        await hears(world, "see you")
        if byThePerson { world.line.hangUp() } else { world.line.end(.callerLeft) }
        world.line.clearEnded()
        await soon("closed") { world.conversations.asked.count == 2 }
        #expect(world.written == ["Dana: see you tomorrow"])
        #expect(world.conversations.asked == ["Dana after ", "- after see you tomorrow"])
    }

    @Test(arguments: Before.allCases)
    func theyAreWrittenWhateverCaptionsDidBeforeAndAreAgainWhatTheyWere(before: Before) async throws {
        let engine = ClosesAtSilence()
        let world = World(recognizer: engine)
        defer { world.close() }
        if before != .off { await world.pipeline.start(settings: world.settings) }
        if before == .paused { world.pipeline.pause(releasingAudio: true) }
        try await world.call()
        world.callerSays("see you tomorrow")
        await hears(world, "see you")
        world.line.end(.callerLeft)
        await soon("closed") { world.conversations.asked.count == 2 }
        #expect(world.written == ["Dana: see you tomorrow"])
        let phase: PipelinePhase = switch before {
        case .running: .listening
        case .paused: .paused
        case .off: .idle
        }
        await soon("as before") { world.pipeline.phase == phase }
        guard before == .running else { return }
        await soon("the room") {
            world.room(0.625)
            return engine.samplesSeen.contains(0.625)
        }
    }

    @Test(arguments: Listener.allCases)
    func theNextCallAtOnceTakesNothingFromEitherOfTheTwo(listener: Listener) async throws {
        let world = World(recognizer: Self.recognizer(listener))
        defer { world.close() }
        await world.pipeline.start(settings: world.settings)
        try await world.call(from: "Dana")
        world.callerSays("see you tomorrow")
        await hears(world, "see you")
        world.line.end(.callerLeft)
        try await world.call(from: "Noa")
        world.callerSays("good evening savta")
        await soon("the first two, and the third as a guess") { world.written == ["Dana: see you tomorrow", "Noa : good evening (open)"] }
        world.line.end(.callerLeft)
        await soon("closed") { world.conversations.asked.count == 3 }
        #expect(world.written == ["Dana: see you tomorrow", "Noa : good evening savta"])
        #expect(world.conversations.asked == ["Dana after ", "Noa after see you tomorrow", "- after see you tomorrow/good evening savta"])
        await soon("captions run again") { world.pipeline.phase == .listening }
    }

    @Test func theNextCallerHearsTheRoomWhileTheOneBeforeIsStillBeingWritten() async throws {
        let lastPass = PrepareGate()
        let engine = ClosesAtSilence(lastPass: lastPass)
        let world = World(recognizer: engine)
        defer { world.close() }
        try await world.call(from: "Dana")
        world.callerSays("see you")
        await hears(world, "see")
        world.line.end(.callerLeft)
        await soon("told that no more comes") { engine.toldTheEnd == 1 }
        try await world.call(from: "Noa")
        world.callerSays("good evening")
        await soon("the room at the next caller's") {
            world.room(0.75)
            return world.line.toCaller.samples.contains(0.75) && world.calls.microphoneIsOn
        }
        #expect(world.written == ["Dana: see (open)"] && world.conversations.asked.count == 1)
        // This one is over too before the first is done.
        world.line.end(.callerLeft)
        try await world.call(from: "Rina")
        world.callerSays("hello savta")
        await lastPass.open()
        await soon("all three") { world.written == ["Dana: see you", "Noa : good evening", "Rina: hello (open)"] }
        world.line.hangUp()
        await soon("off, as before the first") { world.pipeline.phase == .idle && world.conversations.asked.count == 4 }
        #expect(world.written == ["Dana: see you", "Noa : good evening", "Rina: hello savta"])
    }

    @Test(arguments: [false, true])
    func whatWasSaidWhileTheModelLoadedIsWrittenAlsoAfterTheHangUp(nextCall: Bool) async throws {
        let loading = PrepareGate()
        let world = World(recognizer: ClosesAtSilence(loading: loading))
        defer { world.close() }
        try await world.call(from: "Dana")
        await soon("loading") { world.pipeline.phase.isTransitioning }
        world.callerSays("see you tomorrow")
        world.line.end(.callerLeft)
        if nextCall {
            try await world.call(from: "Noa")
            world.callerSays("good evening")
        }
        for _ in 0..<20 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(world.pipeline.phase.isTransitioning && world.conversations.asked.count == 1)
        await loading.open()
        await soon("written") { world.written.first == "Dana: see you tomorrow" }
        guard nextCall else {
            await soon("off again") { world.pipeline.phase == .idle }
            #expect(!world.microphone.isCapturing)
            return
        }
        world.line.end(.callerLeft)
        await soon("off again") { world.pipeline.phase == .idle }
        #expect(world.written == ["Dana: see you tomorrow", "Noa : good evening"])
    }

    /// The captions' own connection to the home computer drops in the middle
    /// of a sentence, and the caller goes on, or hangs up just then.
    @Test(arguments: [false, true])
    func aBreakInTheConnectionTakesNoWordOfTheSentenceItFellInto(hangsUpInIt: Bool) async throws {
        let computer = ListeningComputer()
        let home = HomeServerEngine(address: "10.0.0.5", token: { "1234" }, connector: computer, handshakeSeconds: 120)
        let world = World(recognizer: home, cover: ClosesAtSilence())
        defer { world.close() }
        try await world.call()
        world.callerSays("see you tomorrow")
        await hears(world, "see you")
        await computer.vanish()
        if !hangsUpInIt { world.callerSays("good evening") }
        world.line.end(.callerLeft)
        await soon("closed") { world.conversations.asked.count == 2 }
        #expect(world.written.last == "Dana: see you tomorrow" + (hangsUpInIt ? "" : " good evening"))
        #expect(world.pipeline.segments.allSatisfy { world.pipeline.isOfCall($0) && $0.isCommitted })
    }

    enum TakesOver: CaseIterable, Sendable { case thePhone, theComputerOnceItIsBack, nobody }

    /// It breaks after the computer was told that no more comes, before the
    /// answer to what was still open.
    @Test(arguments: [ListeningComputer.AtTheEnd.breaks, .goesAway], TakesOver.allCases)
    func aBreakAfterTheEndOfTheSoundIsNoAnswerToIt(how: ListeningComputer.AtTheEnd, who: TakesOver) async throws {
        let computer = ListeningComputer(atTheEnd: how)
        let home = HomeServerEngine(address: "10.0.0.5", token: { "1234" }, connector: computer, handshakeSeconds: 120)
        let world = World(recognizer: home, cover: ClosesAtSilence(isMissing: who != .thePhone), recovery: AutoRecoveryPolicy())
        world.pipeline.retrySleep = { _ in if who == .theComputerOnceItIsBack { computer.comesBack() } }
        defer { world.close() }
        try await world.call()
        world.callerSays("see you tomorrow")
        await hears(world, "see you")
        world.line.end(.callerLeft)
        await soon("closed") { world.conversations.asked.count == 2 }
        #expect(world.written == ["Dana: " + (who == .nobody ? "see you…" : "see you tomorrow")])
    }

    /// One line finished after the hang-up says nothing about the next, which
    /// may take a slow recognizer longer.
    @Test func theLastOfTwoSentencesHasItsOwnTime() async throws {
        let lastPass = PrepareGate()
        let engine = ClosesAtSilence(lastPass: lastPass, reportsSpeechPositions: true)
        let world = World(recognizer: engine)
        defer { world.close() }
        let steps = Steps()
        defer { steps.pass(upTo: .max) }
        world.pipeline.switchBackSleep = { await steps.sleep($0) }
        try await world.call()
        world.callerSays("see you")
        world.callerIsSilent()
        world.callerSays("good")
        world.line.end(.callerLeft)
        await soon("the first alone") { world.written == ["Dana: see you"] && engine.toldTheEnd == 1 }
        // More than 1.5 seconds, less than 8.
        steps.pass(upTo: steps.taken + 100)
        await soon("5 seconds") { steps.isHeld }
        #expect(world.conversations.asked.count == 1)
        await lastPass.open()
        await soon("both") { world.written == ["Dana: see you", "Dana: good"] }
        steps.pass(upTo: .max)
        await soon("closed") { world.conversations.asked.count == 2 }
    }

    /// After the last sentence comes a cough, or the click of the hang-up. The
    /// computer finds no words in it, says so, and stays connected.
    @Test(arguments: [ListeningComputer.AtTheEnd.staysConnected, .staysConnectedAndIsSlow])
    func aCoughAfterTheLastSentenceHoldsUpNobody(how: ListeningComputer.AtTheEnd) async throws {
        let computer = ListeningComputer(atTheEnd: how)
        let world = World(recognizer: HomeServerEngine(address: "10.0.0.5", token: { "1234" }, connector: computer, handshakeSeconds: 120))
        defer { world.close() }
        let steps = Steps()
        defer { steps.pass(upTo: .max) }
        world.pipeline.switchBackSleep = { await steps.sleep($0) }
        try await world.call()
        world.callerSays("see you")
        world.callerIsSilent()
        if !how.isSlow { await soon("the sentence") { world.written == ["Dana: see you"] } }
        world.callerCoughs()
        world.line.end(.callerLeft)
        await soon("both answers") { world.written == ["Dana: see you"] && computer.isReadOut }
        // More than 1.5 seconds, less than 8.
        steps.pass(upTo: steps.taken + 60)
        await soon("closed after 3 seconds") { world.conversations.asked.count == 2 }
        #expect(world.written == ["Dana: see you"])
    }

    /// That there were no words in a cough says nothing about the sentence
    /// after it.
    @Test func aCoughIsNoAnswerToTheSentenceAfterIt() async throws {
        let lastPass = PrepareGate()
        let computer = ListeningComputer(atTheEnd: .staysConnectedAndIsSlow, lastPass: lastPass)
        let world = World(recognizer: HomeServerEngine(address: "10.0.0.5", token: { "1234" }, connector: computer, handshakeSeconds: 120))
        defer { world.close() }
        let steps = Steps()
        defer { steps.pass(upTo: .max) }
        world.pipeline.switchBackSleep = { await steps.sleep($0) }
        try await world.call()
        world.callerSays("see you")
        world.callerIsSilent()
        world.callerCoughs()
        world.callerIsSilent()
        world.callerSays("good")
        world.line.end(.callerLeft)
        await soon("the first two answers") { world.written == ["Dana: see you"] && computer.isReadOut }
        steps.pass(upTo: steps.taken + 100)
        await soon("5 seconds") { steps.isHeld }
        #expect(world.conversations.asked.count == 1)
        await lastPass.open()
        await soon("both") { world.written == ["Dana: see you", "Dana: good"] }
        steps.pass(upTo: .max)
        await soon("closed") { world.conversations.asked.count == 2 }
    }

    /// The computer is slow: when it answers the first of two sentences, the
    /// caller has hung up already, and then the connection breaks.
    @Test(arguments: [TakesOver.thePhone, .theComputerOnceItIsBack])
    func theAnswerToOneSentenceIsNoneToTheNext(who: TakesOver) async throws {
        let computer = ListeningComputer(atTheEnd: .answersOnce)
        let home = HomeServerEngine(address: "10.0.0.5", token: { "1234" }, connector: computer, handshakeSeconds: 120)
        let world = World(recognizer: home, cover: ClosesAtSilence(isMissing: who != .thePhone), recovery: AutoRecoveryPolicy())
        world.pipeline.retrySleep = { _ in computer.comesBack() }
        defer { world.close() }
        try await world.call()
        world.callerSays("see you")
        world.callerIsSilent()
        world.callerSays("good evening")
        world.line.end(.callerLeft)
        await soon("closed") { world.conversations.asked.count == 2 }
        #expect(world.written == ["Dana: see you", "Dana: good evening"])
    }

    /// Everything is answered when the connection breaks, by a computer that
    /// says how far its answers reach and by one from before that.
    @Test(arguments: [true, false], [["see you"], ["see you", "good evening"]])
    func whatIsAnsweredIsNotRecognizedAgain(tellsHowFar: Bool, sentences: [String]) async throws {
        let computer = ListeningComputer(atTheEnd: .answersAndBreaks, tellsHowFar: tellsHowFar)
        let home = HomeServerEngine(address: "10.0.0.5", token: { "1234" }, connector: computer, handshakeSeconds: 120)
        let cover = ClosesAtSilence()
        let world = World(recognizer: home, cover: cover, recovery: AutoRecoveryPolicy())
        defer { world.close() }
        try await world.call()
        for sentence in sentences {
            world.callerSays(sentence)
            if sentence != sentences.last { world.callerIsSilent() }
        }
        world.line.end(.callerLeft)
        await soon("closed") { world.conversations.asked.count == 2 }
        #expect(world.written == sentences.map { "Dana: \($0)" })
        #expect(cover.streamsStarted == 0)
        #expect(!world.pipeline.eventLog.events.contains { if case .failed = $0.kind { true } else { false } })
    }

    /// The phone says a phrase, and another before the recognizer has read
    /// what it was given to hear again, or when it has read a part of it.
    @Test(arguments: [false, true])
    func aSecondPhraseTakesNothingEither(readsAPart: Bool) async throws {
        let engine = ClosesAtSilence(readsOnly: [0, readsAPart ? 16_000 : 0], reportsSpeechPositions: true)
        let world = World(recognizer: engine)
        defer { world.close() }
        try await world.call()
        await soon("listening") { engine.streamsStarted == 1 && world.pipeline.phase == .listening }
        world.callerSays("see you")
        world.callerIsSilent()
        world.callerSays("good evening")
        await soon("on its way to the recognizer") { world.pipeline.stats.audioChunksReceived >= 12 }
        world.pipeline.pause()
        await world.pipeline.resume(settings: world.settings)
        await soon("listening again") { engine.streamsStarted == 2 && world.pipeline.phase == .listening }
        if readsAPart { await soon("the first") { world.written == ["Dana: see you"] } }
        world.pipeline.pause()
        await world.pipeline.resume(settings: world.settings)
        world.line.end(.callerLeft)
        await soon("closed") { world.conversations.asked.count == 2 }
        #expect(world.written == ["Dana: see you", "Dana: good evening"])
    }

    /// Nothing is waited for then, but whoever comes next waits for the same
    /// model.
    @Test(arguments: [false, true])
    func aCallWithoutASoundDuringALoadThatNeverEndsHoldsUpNobody(nextCall: Bool) async throws {
        let time = PrepareGate()
        let fresh = ClosesAtSilence()
        let world = World(recognizer: ClosesAtSilence(loading: PrepareGate()), another: fresh)
        defer { world.close() }
        world.pipeline.switchBackSleep = { _ in
            await time.wait()
            await Task.yield()
        }
        let running = Task { await world.pipeline.start(settings: world.settings) }
        defer { running.cancel() }
        await soon("the room begins to load it") { world.pipeline.phase == .preparingEngine(EnginePreparationProgress(stage: .loadingModel)) }
        try await world.call(from: "Dana")
        world.line.end(.callerLeft)
        await soon("over") { world.conversations.asked.count == 2 }
        if nextCall {
            try await world.call(from: "Noa")
            world.callerSays("good evening")
        }
        #expect(fresh.streamsStarted == 0)
        await time.open()
        await soon("a new one") {
            if !nextCall { world.room(0.625) }
            return nextCall ? world.written == ["Noa : good (open)"] : fresh.samplesSeen.contains(0.625)
        }
    }

    enum Unfinished: CaseIterable, Sendable {
        case unread, guessed, nothing
        /// It began before the last seconds, which are all that is ever
        /// recognized again.
        case longSentence
    }

    /// What the recognizer hadn't read yet, or not finished, when the phone
    /// began to say a phrase.
    @Test(arguments: Unfinished.allCases)
    func aPhraseThePhoneSaysTakesNothingOfWhatTheCallerHadSaidBeforeAndDoublesNothing(sentence: Unfinished) async throws {
        let reading = PrepareGate()
        let engine = ClosesAtSilence(reading: sentence == .unread ? reading : nil)
        let world = World(recognizer: engine)
        defer { world.close() }
        try await world.call()
        await soon("listening") { world.pipeline.phase == .listening }
        let long = sentence == .longSentence ? 250 : 1
        world.callerSays("see you")
        // When a line began is known from its first guess.
        if sentence != .unread { await hears(world, "see") }
        for _ in 1..<long { world.callerSays("you") }
        world.callerSays("tomorrow")
        if sentence != .unread { await hears(world, "see you") }
        if sentence == .nothing {
            world.callerIsSilent()
            await soon("the line") { world.written == ["Dana: see you tomorrow"] }
        }
        await soon("on its way to the recognizer") { world.pipeline.stats.audioChunksReceived >= long + 2 }
        world.pipeline.pause()
        world.callerSays("good evening")
        await world.pipeline.resume(settings: world.settings)
        await reading.open()
        world.line.end(.callerLeft)
        await soon("closed") { world.conversations.asked.count == 2 }
        let whole = switch sentence {
        case .unread, .guessed: ["Dana: see you tomorrow good evening"]
        case .longSentence: ["Dana: see you…", "Dana: tomorrow good evening"]
        case .nothing: ["Dana: see you tomorrow", "Dana: good evening"]
        }
        #expect(world.written == whole)
        guard sentence == .nothing else { return }
        #expect(engine.samplesSeen.filter { $0 == Words.sound("tomorrow")[0][0] }.count == 1_600, "it isn't recognized again")
    }

    @Test func theNextCallerWaitsNoLongerForThatPhraseThanTheirOwnFirstWordsAreKept() async throws {
        let world = World(recognizer: ClosesAtSilence())
        defer { world.close() }
        let steps = Steps()
        defer { steps.pass(upTo: .max) }
        world.pipeline.switchBackSleep = { await steps.sleep($0) }
        try await world.call(from: "Dana")
        world.callerSays("see you tomorrow")
        await hears(world, "see you")
        world.pipeline.pause()
        world.line.end(.callerLeft)
        // Longer than 45 seconds with nobody waiting.
        steps.pass(upTo: 1_000)
        await soon("50 seconds") { steps.taken == 1_001 && steps.isHeld }
        #expect(world.conversations.asked.count == 1)
        try await world.call(from: "Noa")
        world.callerSays("good evening")
        // As long as she may wait, in the pieces a page sends.
        for _ in 0..<2_250 { world.line.sound?.hear([Float](repeating: 0, count: 320)) }
        steps.pass(upTo: 1_898)
        await soon("44.9 more") { steps.taken == 1_899 && steps.isHeld }
        #expect(world.conversations.asked.count == 1)
        steps.pass(upTo: .max)
        await soon("her turn") { world.conversations.asked.count == 2 }
        #expect(abs(steps.taken - 1_900) <= 2)
        world.callerSays("hello savta")
        await soon("from her first word") { world.written == ["Dana: see you…", "Noa : good evening", "Noa : hello (open)"] }
    }

    /// However long the phone talks, the last words have their time after
    /// it. Only a pause that nothing ends isn't waited for.
    @Test(arguments: [(400, true), (2_560, false)])
    func theirTimeStartsAfterThePhraseThePhoneSays(count: Int, resumes: Bool) async throws {
        let world = World(recognizer: ClosesAtSilence())
        defer { world.close() }
        let steps = Steps()
        defer { steps.pass(upTo: .max) }
        world.pipeline.switchBackSleep = { await steps.sleep($0) }
        try await world.call()
        await soon("listening") { world.pipeline.phase == .listening }
        world.pipeline.pause()
        world.callerSays("see you tomorrow")
        world.line.end(.callerLeft)
        steps.pass(upTo: count - 2)
        await soon("the phone still talks") { steps.taken == count - 1 && steps.isHeld }
        #expect(world.conversations.asked.count == 1)
        if resumes {
            await world.pipeline.resume(settings: world.settings)
            // Steps that pass by themselves would outrun the recognizer.
            await soon("the line") { !world.written.isEmpty }
        }
        steps.pass(upTo: .max)
        await soon("closed") { world.conversations.asked.count == 2 }
        #expect(world.written == (resumes ? ["Dana: see you tomorrow"] : []))
        #expect(resumes || abs(steps.taken - count) <= 2)
    }

    /// The model that Dana's call waits for never gets there. The next call,
    /// or the room, has a new one after her time is over; a download is no
    /// such thing, and is waited for.
    @Test(arguments: [EnginePreparationProgress.Stage.loadingModel, .downloadingModel], [false, true])
    func aModelThatNeverLoadsIsNotWaitedForByWhoComesNext(stage: EnginePreparationProgress.Stage, nextCall: Bool) async throws {
        let never = PrepareGate(), time = PrepareGate()
        let stuck = ClosesAtSilence(loading: never, loadingShows: stage), fresh = ClosesAtSilence()
        let world = World(recognizer: stuck, another: fresh)
        defer { world.close() }
        world.pipeline.switchBackSleep = { _ in
            await time.wait()
            await Task.yield()
        }
        let shown = PipelinePhase.preparingEngine(EnginePreparationProgress(stage: stage))
        let running = Task { await world.pipeline.start(settings: world.settings) }
        defer { running.cancel() }
        await soon("the room begins to load it") { world.pipeline.phase == shown }
        try await world.call(from: "Dana")
        await soon("Dana's call waits for the same") { world.pipeline.phase == .preparingEngine(EnginePreparationProgress(stage: .loadingModel)) }
        stuck.showsAgain()
        await soon("how far it is") { world.pipeline.phase == shown }
        world.callerSays("see you tomorrow")
        world.line.end(.callerLeft)
        if nextCall {
            try await world.call(from: "Noa")
            world.callerSays("good evening")
            // In the small pieces a page sends, far more than a minute of it.
            for _ in 0..<5_000 { world.line.sound?.hear([Float](repeating: 0, count: 320)) }
            world.callerSays("hello savta")
        }
        await time.open()
        if stage == .downloadingModel {
            await soon("the next one waits") { world.conversations.asked.count == 2 && world.pipeline.phase.isTransitioning }
            for _ in 0..<20 { try await Task.sleep(for: .milliseconds(5)) }
            #expect(world.pipeline.phase.isTransitioning)
            await never.open()
        }
        let hearing = stage == .downloadingModel ? stuck : fresh
        if nextCall {
            await soon("from the first word") { world.written == ["Noa : good evening", "Noa : hello (open)"] }
        } else {
            await soon("the room") {
                world.room(0.625)
                return hearing.samplesSeen.contains(0.625)
            }
        }
        await never.open()
        for _ in 0..<20 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(world.pipeline.phase == .listening)
    }

    @Test func whatWasSaidWhileThePhoneSaidAPhraseIsWrittenAlsoAfterTheHangUp() async throws {
        let world = World(recognizer: ClosesAtSilence())
        defer { world.close() }
        try await world.call()
        await soon("listening") { world.pipeline.phase == .listening }
        world.pipeline.pause()
        world.callerSays("see you tomorrow")
        world.line.end(.callerLeft)
        for _ in 0..<20 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(world.conversations.asked.count == 1)
        await world.pipeline.resume(settings: world.settings)
        await soon("closed") { world.conversations.asked.count == 2 }
        #expect(world.written == ["Dana: see you tomorrow"])
    }

    /// Its answer never comes: the guess stays. And one that writes the line
    /// but never says it is done isn't waited for as long.
    @Test(arguments: [(ClosesAtSilence.AfterTheEnd.saysNothing, "see you…", 160), (.staysOpen, "see you tomorrow", 30)])
    func aRecognizerThatNeverSaysItIsDoneIsNotWaitedForForever(afterTheEnd: ClosesAtSilence.AfterTheEnd, line: String, steps: Int) async throws {
        let engine = ClosesAtSilence(afterTheEnd: afterTheEnd)
        let world = World(recognizer: engine)
        defer { world.close() }
        let waits = ManualTicks()
        world.pipeline.switchBackSleep = { await waits.sleep($0) }
        try await world.call()
        world.callerSays("see you tomorrow")
        await hears(world, "see you")
        world.line.end(.callerLeft)
        await soon("told that no more comes") { engine.toldTheEnd == 1 && waits.sleepers == 1 }
        world.pipeline.commitStaleSegments(now: 1_060)
        if afterTheEnd == .staysOpen { await soon("the line") { world.pipeline.committedLineCount == 1 } }
        await soon("closed") {
            waits.releaseOldest()
            return world.conversations.asked.count == 2
        }
        #expect(world.written == ["Dana: \(line)"])
        #expect(abs(waits.asked.count - steps) <= 2)
    }

    @Test func aPersonWhoStopsCaptionsStopsThemAlsoDuringTheLastWords() async throws {
        let engine = ClosesAtSilence(lastPass: PrepareGate())
        let world = World(recognizer: engine)
        defer { world.close() }
        await world.pipeline.start(settings: world.settings)
        try await world.call()
        world.callerSays("see you tomorrow")
        await hears(world, "see you")
        world.line.end(.callerLeft)
        await soon("told that no more comes") { engine.toldTheEnd == 1 }
        world.pipeline.stop()
        await soon("closed") { world.conversations.asked.count == 2 }
        #expect(world.pipeline.phase == .idle && !world.microphone.isCapturing)
        await world.pipeline.start(settings: world.settings)
        await soon("the room") {
            world.room(0.625)
            return engine.samplesSeen.contains(0.625)
        }
    }

    @Test(arguments: [Before.running, .off])
    func aCallWhileCaptionsArePutBackAfterTheOneBeforeLeavesThemThatWayToo(before: Before) async throws {
        let world = World(recognizer: ClosesAtSilence())
        defer { world.close() }
        if before == .running { await world.pipeline.start(settings: world.settings) }
        try await world.call(from: "Dana")
        await soon("listening") { world.pipeline.phase == .listening }
        var noaCalled = false
        world.conversations.onNext = { [line = world.line] in
            // Exactly then: they still look paused.
            guard world.conversations.asked.count == 2, !noaCalled else { return }
            noaCalled = true
            line.ring(name: "Noa")
            line.answer()
        }
        world.line.end(.callerLeft)
        await soon("the second") { world.conversations.asked.count == 3 && world.pipeline.phase == .listening }
        #expect(world.line.phase.isConnected)
        world.callerSays("good evening")
        world.line.end(.callerLeft)
        await soon("closed") { world.conversations.asked.count == 4 }
        #expect(world.written == ["Noa : good evening"])
        await soon("as before") { world.pipeline.phase == (before == .running ? .listening : .idle) }
    }

    /// Dana's last words come in while Noa is already connected but not yet
    /// captioned, and the half second between two looks passes just then.
    @Test func theNextCallerIsNeverShownThem() async throws {
        let lastPass = PrepareGate()
        let engine = ClosesAtSilence(lastPass: lastPass)
        let world = World(recognizer: engine)
        defer { world.close() }
        let waits = ManualTicks()
        world.pipeline.switchBackSleep = { await waits.sleep($0) }
        try await world.call(from: "Dana")
        world.callerSays("see you tomorrow")
        await hears(world, "see you")
        await world.look()
        #expect(world.line.heardTexts == ["see you"])
        world.line.end(.callerLeft)
        try await world.call(from: "Noa")
        await soon("nobody is shown anything") { !world.clock.waits.contains(CallCaptions.heardSeconds) }
        await lastPass.open()
        await soon("the last words") { world.written == ["Dana: see you tomorrow"] }
        #expect(world.conversations.asked == ["Dana after "], "the second call's captions are held")
        for _ in 0..<4 {
            world.clock.pass(CallCaptions.heardSeconds)
            for _ in 0..<20 { await Task.yield() }
        }
        #expect(world.line.heardTexts == ["see you"] && world.line.cameTooLate.isEmpty)
        world.callerSays("good evening savta")
        await soon("the words of the second") {
            waits.releaseOldest()
            world.clock.pass(CallCaptions.heardSeconds)
            return world.line.heardTexts.last == "good evening"
        }
        #expect(world.line.heardTexts.dropFirst().allSatisfy { "good evening".hasPrefix($0) }, "only their own words")
    }
}
