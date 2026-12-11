import Foundation
import Testing
@testable import OzenKit

private let phoneMic = AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic)
private let lapelMic = AudioInputDescriptor(uid: "bt-lapel", portName: "Lapel Pro", portType: .bluetooth)
private let usbMic = AudioInputDescriptor(uid: "usb-desk", portName: "Desk mic", portType: .usb)

/// A wait that ends when the test says so, or when its task is cancelled.
/// Once opened, every later wait ends at once.
private final class HeldWaits: @unchecked Sendable {
    private let lock = NSLock()
    private var held: [(id: UUID, seconds: TimeInterval, resume: CheckedContinuation<Void, Never>)] = []
    private var isOpen = false

    var asked: [TimeInterval] { lock.withLock { held.map(\.seconds) } }

    func wait(_ seconds: TimeInterval) async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let done = lock.withLock { () -> Bool in
                    if isOpen || Task.isCancelled { return true }
                    held.append((id, seconds, continuation))
                    return false
                }
                if done { continuation.resume() }
            }
        } onCancel: {
            let gone = lock.withLock { () -> CheckedContinuation<Void, Never>? in
                guard let index = held.firstIndex(where: { $0.id == id }) else { return nil }
                return held.remove(at: index).resume
            }
            gone?.resume()
        }
    }

    /// Ends the waits now held; later ones are held again.
    func release() {
        let ended = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            defer { held = [] }
            return held.map(\.resume)
        }
        ended.forEach { $0.resume() }
    }

    func open() {
        lock.withLock { isOpen = true }
        release()
    }
}

/// Ends the routing notice's settle time and lets its timer finish, so what
/// the screen says afterwards is final.
@MainActor
private func passSettleTime(_ pipeline: CaptionPipeline, _ settle: HeldWaits) async {
    let timer = pipeline.routingTask
    settle.open()
    await timer?.value
}

@MainActor
private func routingPipeline(
    inputs: [AudioInputDescriptor] = [phoneMic, lapelMic],
    recovery: AutoRecoveryPolicy = .disabled,
    audioWatchdog: AudioStallWatchdog = .disabled,
    settle: HeldWaits = HeldWaits()
) -> (CaptionPipeline, FakeAudioCapturer) {
    let audio = FakeAudioCapturer()
    audio.availableInputs = inputs
    let pipeline = CaptionPipeline(
        audio: audio, engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder(),
        recovery: recovery, audioWatchdog: audioWatchdog, now: { 1_000 }
    )
    pipeline.routingSettleWait = { await settle.wait($0) }
    return (pipeline, audio)
}

private func picked(_ uid: String?) -> AppSettings {
    var settings = AppSettings.default
    settings.preferredInputUID = uid
    return settings
}

@Suite("A picked microphone the iPhone does not record from")
@MainActor
struct MicrophoneRoutingTests {
    @Test("a picked Bluetooth microphone with the phone's own recording for over two seconds is named, with the one in use", .timeLimit(.minutes(1)))
    func pickNotHonouredIsNamed() async throws {
        let settle = HeldWaits()
        let (pipeline, audio) = routingPipeline(settle: settle)
        await pipeline.start(settings: picked(lapelMic.uid))
        try #require(pipeline.phase.isListening)

        audio.inputInUse = phoneMic.uid
        audio.selectedInputUID = phoneMic.uid
        audio.simulateRouteChange(inputs: [phoneMic, lapelMic])
        #expect(await eventually { !settle.asked.isEmpty })
        #expect(settle.asked == [2])
        #expect(pipeline.routedElsewhere == nil)
        await passSettleTime(pipeline, settle)

        #expect(pipeline.routedElsewhere == RoutedElsewhere(picked: lapelMic, inUse: phoneMic))
        #expect(pipeline.routedElsewhere?.title.contains("Lapel Pro") == true)
        #expect(pipeline.routedElsewhere?.detail.contains("iPhone Microphone") == true)
        // One event, one notice: the pick is still listed, so it was not disconnected.
        #expect(pipeline.microphoneDrop.lost == nil)
    }

    @Test("a routing that differs for under two seconds says nothing", .timeLimit(.minutes(1)))
    func shortMismatchSaysNothing() async throws {
        let settle = HeldWaits()
        let (pipeline, audio) = routingPipeline(settle: settle)
        await pipeline.start(settings: picked(lapelMic.uid))
        audio.inputInUse = phoneMic.uid
        audio.simulateRouteChange(inputs: [phoneMic, lapelMic])
        #expect(await eventually { !settle.asked.isEmpty })
        let timer = pipeline.routingTask
        audio.inputInUse = lapelMic.uid
        audio.simulateRouteChange(inputs: [phoneMic, lapelMic])
        settle.open()
        await timer?.value
        #expect(pipeline.routedElsewhere == nil)
    }

    @Test("the notice goes when the pick is recording again", .timeLimit(.minutes(1)))
    func matchClearsTheNotice() async throws {
        let settle = HeldWaits()
        let (pipeline, audio) = routingPipeline(settle: settle)
        await pipeline.start(settings: picked(lapelMic.uid))
        audio.inputInUse = phoneMic.uid
        audio.simulateRouteChange(inputs: [phoneMic, lapelMic])
        await passSettleTime(pipeline, settle)
        try #require(pipeline.routedElsewhere != nil)

        audio.inputInUse = lapelMic.uid
        audio.simulateRouteChange(inputs: [phoneMic, lapelMic])
        #expect(pipeline.routedElsewhere == nil)
    }

    @Test("picking another microphone takes the notice away", .timeLimit(.minutes(1)))
    func pickingClearsTheNotice() async throws {
        let settle = HeldWaits()
        let (pipeline, audio) = routingPipeline(settle: settle)
        await pipeline.start(settings: picked(lapelMic.uid))
        audio.inputInUse = phoneMic.uid
        audio.simulateRouteChange(inputs: [phoneMic, lapelMic])
        await passSettleTime(pipeline, settle)
        try #require(pipeline.routedElsewhere != nil)

        #expect(pipeline.selectInput(uid: phoneMic.uid))
        #expect(pipeline.routedElsewhere == nil)
        await passSettleTime(pipeline, settle)
        #expect(pipeline.routedElsewhere == nil)
    }

    @Test("captions that are not listening say nothing about the routing", .timeLimit(.minutes(1)))
    func notListeningSaysNothing() async throws {
        let settle = HeldWaits()
        let (pipeline, audio) = routingPipeline(settle: settle)
        await pipeline.start(settings: picked(lapelMic.uid))
        pipeline.pause()
        audio.inputInUse = phoneMic.uid
        audio.simulateRouteChange(inputs: [phoneMic, lapelMic])
        await passSettleTime(pipeline, settle)
        #expect(pipeline.routedElsewhere == nil)
    }

    @Test("a routing the phone cannot name says nothing", .timeLimit(.minutes(1)))
    func unknownRoutingSaysNothing() async throws {
        let settle = HeldWaits()
        let (pipeline, audio) = routingPipeline(settle: settle)
        await pipeline.start(settings: picked(lapelMic.uid))
        audio.inputInUse = nil
        audio.simulateRouteChange(inputs: [phoneMic, lapelMic])
        await passSettleTime(pipeline, settle)
        #expect(pipeline.routedElsewhere == nil)
    }

    @Test("a pick that left the list is a disconnected microphone, not a routing notice", .timeLimit(.minutes(1)))
    func unlistedPickIsADrop() async throws {
        let settle = HeldWaits()
        let (pipeline, audio) = routingPipeline(settle: settle)
        await pipeline.start(settings: picked(lapelMic.uid))
        audio.inputInUse = phoneMic.uid
        audio.selectedInputUID = phoneMic.uid
        audio.simulateRouteChange(inputs: [phoneMic])
        await passSettleTime(pipeline, settle)
        #expect(pipeline.microphoneDrop.lost == lapelMic)
        #expect(pipeline.routedElsewhere == nil)
    }
}

@Suite("A picked microphone that stops sending sound")
@MainActor
struct MicrophoneFallbackTests {
    private static let quickRetries = AutoRecoveryPolicy(glitchDelays: [0.01, 0.01, 0.01, 0.01], downloadDelays: [], microphoneTailDelays: [0.01])

    /// A pipeline whose watchdog is handed its time by the test, one nap of
    /// its timer at a time, with the notice's settle time already over.
    private static func fedPipeline(_ naps: HeldWaits) -> (CaptionPipeline, FakeAudioCapturer) {
        let settle = HeldWaits()
        settle.open()
        let (pipeline, audio) = routingPipeline(recovery: quickRetries, audioWatchdog: AudioStallWatchdog(stallSeconds: 0.5), settle: settle)
        pipeline.staleCommitSleep = { await naps.wait($0) }
        return (pipeline, audio)
    }

    /// Nothing from any microphone but the phone's own, which sends a little
    /// sound before each of the watchdog's checks.
    private func feed(_ pipeline: CaptionPipeline, _ audio: FakeAudioCapturer, _ naps: HeldWaits, until done: @MainActor () -> Bool) async {
        for _ in 0..<200 {
            guard await eventually(within: .seconds(10), { done() || !naps.asked.isEmpty }), !done() else { return }
            if audio.selectedInputUID == phoneMic.uid, pipeline.phase.isListening {
                let heard = pipeline.chunksArrived
                audio.push([Float](repeating: 0.01, count: 1_600))
                await eventually(within: .seconds(10)) { pipeline.chunksArrived > heard }
            }
            naps.release()
        }
    }

    /// For the tests where no microphone sends anything: the watchdog's
    /// checks come as fast as the machine allows.
    private static func silentPipeline() -> (CaptionPipeline, FakeAudioCapturer) {
        let (pipeline, audio) = routingPipeline(recovery: quickRetries, audioWatchdog: AudioStallWatchdog(stallSeconds: 0.5))
        pipeline.staleCommitSleep = { _ in try? await Task.sleep(for: .milliseconds(2)) }
        return (pipeline, audio)
    }

    @Test("a picked microphone that stalls twice in a row hands captions to the phone's own, keeping the pick", .timeLimit(.minutes(1)))
    func fallsBackAfterTwoStalls() async throws {
        let naps = HeldWaits()
        let (pipeline, audio) = Self.fedPipeline(naps)
        defer { pipeline.stop() }
        await pipeline.start(settings: picked(lapelMic.uid))

        await feed(pipeline, audio, naps) { audio.preparedFor.count >= 3 && pipeline.phase.isListening }
        let started = audio.preparedFor
        await feed(pipeline, audio, naps) { pipeline.routedElsewhere != nil }

        #expect(started == [lapelMic.uid, lapelMic.uid, phoneMic.uid])
        #expect(pipeline.phase.isListening)
        #expect(pipeline.stats.audioStalls == 2)
        #expect(pipeline.activeSettings?.preferredInputUID == lapelMic.uid)
        #expect(pipeline.routedElsewhere == RoutedElsewhere(picked: lapelMic, inUse: phoneMic))
    }

    @Test("a stalled pick's failure names it")
    func failureNamesThePick() async throws {
        let (pipeline, _) = routingPipeline(inputs: [phoneMic, usbMic], audioWatchdog: AudioStallWatchdog(stallSeconds: 0.5))
        pipeline.staleCommitSleep = { _ in try? await Task.sleep(for: .milliseconds(2)) }
        await pipeline.start(settings: picked(usbMic.uid))

        #expect(await eventually { pipeline.phase.failure != nil })
        #expect(pipeline.phase.failure?.kind == .audioSessionFailed)
        #expect(pipeline.phase.failure?.inputName == "Desk mic")
    }

    @Test("the phone's own microphone, picked or not, is never swapped or named", .timeLimit(.minutes(1)), arguments: [nil, phoneMic.uid])
    func phoneMicIsNeverSwapped(pick: String?) async throws {
        let (pipeline, audio) = Self.silentPipeline()
        await pipeline.start(settings: picked(pick))

        #expect(await eventually { pipeline.stats.audioStalls >= 3 })
        #expect(audio.preparedFor.allSatisfy { $0 == pick })
        #expect(pipeline.eventLog.events.allSatisfy { event in
            if case .failed(let failure) = event.kind { return failure.inputName == nil }
            return true
        })
        pipeline.stop()
    }

    @Test("stalls while the iPhone records from another input than the accepted pick are not the pick's, and hand nothing over", .timeLimit(.minutes(1)))
    func stallsOnAnotherInputAreNotThePicks() async throws {
        let (pipeline, audio) = Self.silentPipeline()
        audio.inputInUse = phoneMic.uid
        await pipeline.start(settings: picked(lapelMic.uid))

        #expect(await eventually { pipeline.stats.audioStalls >= 3 })
        #expect(audio.preparedFor.allSatisfy { $0 == lapelMic.uid })
        #expect(pipeline.eventLog.events.allSatisfy { event in
            if case .failed(let failure) = event.kind { return failure.inputName == nil }
            return true
        })
        pipeline.stop()
    }

    @Test("stopping captions ends the fallback, and the next start uses the pick", .timeLimit(.minutes(1)))
    func stopEndsTheFallback() async throws {
        let naps = HeldWaits()
        let (pipeline, audio) = Self.fedPipeline(naps)
        defer { pipeline.stop() }
        await pipeline.start(settings: picked(lapelMic.uid))
        await feed(pipeline, audio, naps) { audio.preparedFor.count >= 3 && pipeline.phase.isListening }
        try #require(audio.preparedFor.last == phoneMic.uid)

        pipeline.stop()
        await pipeline.start(settings: picked(lapelMic.uid))
        #expect(audio.preparedFor.last == lapelMic.uid)
        #expect(pipeline.routedElsewhere == nil)
    }

    @Test("picking a microphone ends the fallback", .timeLimit(.minutes(1)))
    func pickingEndsTheFallback() async throws {
        let naps = HeldWaits()
        let (pipeline, audio) = Self.fedPipeline(naps)
        defer { pipeline.stop() }
        await pipeline.start(settings: picked(lapelMic.uid))
        await feed(pipeline, audio, naps) { audio.preparedFor.count >= 3 && pipeline.phase.isListening }
        await feed(pipeline, audio, naps) { pipeline.routedElsewhere != nil }
        try #require(pipeline.routedElsewhere != nil)

        #expect(pipeline.selectInput(uid: lapelMic.uid))
        #expect(pipeline.routedElsewhere == nil)
    }
}
