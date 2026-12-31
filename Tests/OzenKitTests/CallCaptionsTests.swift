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

private final class Conversations {
    var asked: [String] = []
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
    let conversations = Conversations()
    private(set) var calls: CallCaptions!
    var settings = AppSettings.default

    init(engines: [TranscriptionEngineKind: FakeEngine] = [.whisperKit: FakeEngine()], audioWatchdog: AudioStallWatchdog = .disabled) {
        microphone.requiresPreparedSession = true
        audio = CallAudioSwitch(microphone)
        engine = engines[.whisperKit]!
        pipeline = CaptionPipeline(
            audio: audio,
            engineFactory: { engines[$0.engine] ?? FakeEngine(kind: $0.engine) },
            embedder: FakeEmbedder(),
            soundDetector: detector,
            recovery: .disabled,
            audioWatchdog: audioWatchdog,
            now: { 1_000 },
            buzzClock: { 1_000 }
        )
        pipeline.slowLoadWait = { try? await Task.sleep(for: .seconds(86_400)) }
        pipeline.switchBackSleep = { _ in try? await Task.sleep(for: .milliseconds(2)) }
        settings.calls.takesCalls = true
        calls = CallCaptions(
            line: line, audio: audio, pipeline: pipeline, settings: { [unowned self] in settings },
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

    /// A chunk of the room, once everyone who listens has had it.
    func room(_ value: Float, _ count: Int = 1_600) { microphone.push([Float](repeating: value, count: count)) }

    func listening(_ comment: Comment = "listening") async throws {
        try #require(await eventually { pipeline.phase == .listening && !engineIsBehind }, comment)
    }

    private var engineIsBehind: Bool { engine.streamsStarted == 0 }

    /// The coordinator looks at the lines of the call once more.
    func look() async {
        await soon("between looks") { clock.waits == [CallCaptions.heardSeconds] }
        clock.pass(CallCaptions.heardSeconds)
        await soon("looked") { clock.waits == [CallCaptions.heardSeconds] }
    }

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

    @Test func aSilentCallerIsNoMicrophoneFailureAndADeadMicrophoneIsNoticedWhileTheCallerTalks() async throws {
        let world = World(audioWatchdog: AudioStallWatchdog(stallSeconds: 1.5, silenceSeconds: 0.5))
        defer { world.close() }
        let checks = ManualTicks()
        world.pipeline.staleCommitSleep = { await checks.sleep($0) }
        try await world.call()
        try await world.listening()
        await soon("the first check") { checks.sleepers == 1 }
        for _ in 0..<20 {
            let arrived = world.pipeline.chunksArrived
            world.line.sound?.hear([Float](repeating: 0, count: 1_600))
            world.room(0.001)
            await soon("the room, counted") { world.pipeline.chunksArrived > arrived }
            checks.releaseOldest()
            await soon("the next check") { checks.sleepers == 1 }
        }
        #expect(world.pipeline.phase == .listening && world.pipeline.stats.audioStalls == 0)
        for _ in 0..<20 where world.pipeline.phase.isListening {
            world.line.sound?.hear([Float](repeating: 0.5, count: 1_600))
            checks.releaseOldest()
            await soon("the next check, or none") { checks.sleepers == 1 || !world.pipeline.phase.isListening }
        }
        #expect(world.pipeline.phase.failure?.kind == .audioSessionFailed)
        #expect(world.line.phase.isConnected)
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
        await soon("the microphone, for the caller alone") { world.calls.microphoneIsOn }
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
        await soon("the second call's captions") { world.engine.streamsStarted == 2 && world.pipeline.phase == .listening }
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

    @Test func anOrdinaryCallIsShownNothingAndALinesCallerNamesItsLines() async throws {
        let world = World()
        defer { world.close() }
        try await world.call(from: "", source: .line)
        try await world.listening()
        world.engine.emit(token(UUID(), "hello", final: true))
        await soon("a line") { world.pipeline.committedLineCount == 1 }
        await world.look()
        #expect(world.line.heardTexts.isEmpty && world.pipeline.callerLines.isEmpty)
        world.line.end(.callerLeft)
        await soon("off") { world.pipeline.phase == .idle }
        try await world.call(from: "Dana")
        await soon("captions again") { world.pipeline.phase == .listening && world.engine.streamsStarted == 2 }
        world.engine.emit(token(UUID(), "hi", final: true))
        await soon("a second line") { world.pipeline.committedLineCount == 2 }
        let theirs = try #require(world.pipeline.segments.last)
        // Never just "Dana": a saved voice may have that name.
        let inTheCall = CallPresentation.speaker(IncomingCall(id: "typed", name: "Dana"))
        #expect(inTheCall != "Dana" && inTheCall.contains("Dana"))
        await soon("the name on it") {
            world.clock.pass(0.5)
            return world.pipeline.displayName(for: theirs) == inTheCall
        }
        #expect(world.pipeline.speakerNames()(theirs) == inTheCall)
        #expect(![inTheCall, "Dana"].contains(world.pipeline.displayName(for: world.pipeline.segments[0])))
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
        let calls = CallCaptions(line: line, audio: audio, pipeline: pipeline, settings: { .default }) { _ in }
        await soon("the first words") { engine.samplesSeen.first == 0.5 && pipeline.phase == .listening }
        #expect(calls.microphoneIsOn)
        line.hangUp()
        await soon("off") { pipeline.phase == .idle }
    }
}
