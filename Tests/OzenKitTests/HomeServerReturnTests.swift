import Foundation
import Testing
@testable import OzenKit

/// Holds back the checks for the computer until a test lets one go, so how many have run does not depend on how fast the machine is: a pipeline that has answered twelve early checks goes back at once, however the phone's model is getting on.
private actor CheckTicks {
    // Share one minute across all checks, starting when the first one is released.
    private lazy var deadline = ContinuousClock.now + .seconds(60)
    private var allowed = 0
    private var parked: (id: UUID, wake: CheckedContinuation<Void, Never>)?
    private(set) var released = 0
    private(set) var sleeps = 0
    private(set) var waits: [Duration] = []

    func sleep(_ wait: Duration) async {
        sleeps += 1
        waits.append(wait)
        if allowed > 0 {
            allowed -= 1
            return
        }
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { wake in
                if Task.isCancelled { wake.resume() } else { parked = (id, wake) }
            }
        } onCancel: {
            Task { await self.unpark(id) }
        }
    }

    func release() -> (Int, ContinuousClock.Instant) {
        released += 1
        if let parked {
            self.parked = nil
            parked.wake.resume()
        } else {
            allowed += 1
        }
        return (released, deadline)
    }

    private func unpark(_ id: UUID) {
        guard let parked, parked.id == id else { return }
        self.parked = nil
        parked.wake.resume()
    }
}

@MainActor
@Suite("The way back to a home computer that died")
struct HomeServerReturnTests {
    private let computer = KillableComputer()
    private let phone = FakeEngine(kind: .whisperKit)
    private let audio = FakeAudioCapturer()

    private func captionsAtHome(quiet: Double = 0, opening: Duration = .zero, checks: CheckTicks? = nil) async -> CaptionPipeline {
        computer.opening(takes: opening)
        phone.reportsSpeechPositions = true
        let (computer, phone) = (computer, phone)
        let captions = CaptionPipeline(
            audio: audio,
            engineFactory: { settings -> any TranscriptionEngine in
                if settings.engine != .homeServer { return phone }
                return HomeServerEngine(address: settings.homeServerAddress, token: { "code" }, connector: computer)
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            // The fake microphone sends bursts only. A long wait between checks is not a broken microphone.
            audioWatchdog: .disabled
        )
        if let checks { captions.homeServerCheckSleep = { await checks.sleep($0) } }
        captions.homeServerRecheckSeconds = 1_000
        captions.homeServerReturnCheckSeconds = 0.05
        captions.homeServerSwitchBackQuietSeconds = quiet
        captions.switchBackBreathSeconds = 0.05
        var settings = AppSettings.default
        settings.engine = .homeServer
        settings.homeServerAddress = "10.0.0.5"
        await captions.start(settings: settings)
        await talk(captions, 1)
        return captions
    }

    private func talk(_ captions: CaptionPipeline, _ seconds: Double) async {
        #expect(await eventually { audio.isCapturing })
        let before = captions.stats.audioSecondsReceived
        for _ in 0..<Int(seconds * 10) {
            audio.push((0..<1_600).map { $0 % 2 == 0 ? 0.3 : -0.3 })
        }
        #expect(await eventually { captions.stats.audioSecondsReceived >= before + seconds - 0.01 })
    }

    private func onPhone(_ captions: CaptionPipeline) -> Bool {
        captions.activeEngineKind == .whisperKit && captions.phase == .listening
    }

    private func isBack(_ captions: CaptionPipeline) -> Bool {
        captions.activeEngineKind == .homeServer && captions.phase == .listening
    }

    /// Lets one check for the computer go and waits until it is over: the next one is waiting, or the captions went back.
    private func oneCheck(_ checks: CheckTicks, _ captions: CaptionPipeline) async throws {
        let (number, deadline) = await checks.release()
        var finished = false
        while ContinuousClock.now < deadline {
            if await checks.sleeps > number || isBack(captions) {
                finished = true
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(finished, "Home computer check \(number) did not finish. Caption phase was \(captions.phase)")
    }

    private func checksUntilBack(_ checks: CheckTicks, _ captions: CaptionPipeline) async throws {
        for _ in 0..<6 where !isBack(captions) {
            try await oneCheck(checks, captions)
        }
        #expect(isBack(captions), "The computer did not take over after six checks")
    }

    private func waitForThePhone(_ captions: CaptionPipeline) async {
        #expect(await eventually { onPhone(captions) })
        audio.push([Float](repeating: 0.5, count: 1_600))
        #expect(await eventually { phone.samplesSeen.contains(0.5) })
    }

    /// A finished line of the phone's model, ending at `end` in what it was given: by default, all of it.
    private func phoneSays(_ words: String, end: Int? = nil) {
        phone.emit(TranscriptToken(
            utteranceID: UUID(), text: words, isFinal: true, timestamp: Date().timeIntervalSince1970,
            speechEndSample: end ?? phone.samplesSeen.count
        ))
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    @Test("a connection cut while the computer is still opening it is the one the captions read")
    func cutWhileOpening() async {
        let captions = await captionsAtHome(opening: .milliseconds(400))
        captions.homeServerReturnCheckSeconds = 1_000
        await computer.dropConnection()
        await waitForThePhone(captions)
        captions.stop()
    }

    @Test("a computer back soon after dying is asked again long before the usual minute")
    func backSoonAfterDying() async {
        let captions = await captionsAtHome()
        await computer.kill()
        await waitForThePhone(captions)
        phoneSays("one two")
        await pause(0.3)
        computer.start()
        #expect(await eventually { isBack(captions) })
        captions.stop()
    }

    @Test("talk with no quiet moment, only breaths, still goes back after a few answers in a row")
    func backWithoutAQuietMoment() async {
        let captions = await captionsAtHome(quiet: 1_000)
        await computer.kill()
        await waitForThePhone(captions)
        phoneSays("one two")
        let asked = computer.asked
        computer.start()
        #expect(await eventually { isBack(captions) })
        #expect(computer.asked - asked >= 3, "each answer in a row asks the computer, not a remembered yes")
        captions.stop()
    }

    @Test("an early check waits for the phone's model to write what it was given")
    func waitsForTheReplay() async throws {
        let checks = CheckTicks()
        let captions = await captionsAtHome(checks: checks)
        defer { captions.stop() }
        captions.switchBackAfterAnsweredChecks = 1_000
        await computer.dropConnection()
        await waitForThePhone(captions)
        for _ in 0..<3 { try await oneCheck(checks, captions) }
        #expect(onPhone(captions), "went back before the phone's model wrote the replayed sentence")
        phoneSays("one two")
        try await checksUntilBack(checks, captions)
        #expect(captions.segments.map(\.text) == ["one two"])
    }

    /// When checks start, in seconds after the fall-back, if each takes `timeout` to give up.
    private func checkStarts(_ captions: CaptionPipeline, timeout: Int) -> [Int] {
        var starts: [Int] = []
        var time = Duration.zero
        var last: Duration?
        while starts.count < 20, time < .seconds(200) {
            time += captions.homeServerCheckWait(sinceFallBack: time, sinceLastStart: last.map { time - $0 }, answered: 0)
            last = time
            starts.append(Int(time.components.seconds))
            time += .seconds(timeout)
        }
        return starts
    }

    @Test("a line that ends before the replayed sentence does not let an early check switch back")
    func anEarlierLineIsNotTheReplay() async throws {
        let checks = CheckTicks()
        let captions = await captionsAtHome(checks: checks)
        defer { captions.stop() }
        captions.switchBackAfterAnsweredChecks = 1_000
        await talk(captions, 3)
        await computer.dropConnection()
        await waitForThePhone(captions)
        phoneSays("earlier", end: 1_600)
        let asked = computer.asked
        for _ in 0..<4 { try await oneCheck(checks, captions) }
        #expect(computer.asked >= asked + 4)
        #expect(onPhone(captions), "went back with the cut-off sentence still unwritten")
        phoneSays("the cut off sentence")
        try await checksUntilBack(checks, captions)
        #expect(captions.segments.map(\.text) == ["earlier", "the cut off sentence"])
    }

    @Test("the quick checks start when the phone's model is ready, however long it takes to load")
    func quickChecksStartWhenTheModelIsReady() async throws {
        let checks = CheckTicks()
        let captions = await captionsAtHome(checks: checks)
        defer { captions.stop() }
        let start = ContinuousClock.now
        var loadTook = Duration.zero
        captions.homeClock = { start + loadTook }
        let loading = PrepareGate()
        phone.prepareGate = loading
        await computer.kill()
        #expect(await eventually { phone.heldPrepares == 1 })
        loadTook = .seconds(90)
        computer.start()
        await loading.open()
        await waitForThePhone(captions)
        phoneSays("one two")
        try await checksUntilBack(checks, captions)
        #expect(await checks.waits.first.map { $0 < .seconds(1) } == true, "the first check waited for the usual minute")
    }

    @Test("a computer that stays off is asked every five seconds for a minute, then once a minute, however long each check takes")
    func askedOftenForAMinute() {
        let captions = CaptionPipeline(audio: audio, engineFactory: { _ in phone }, embedder: FakeEmbedder(), recovery: .disabled)
        #expect(Array(checkStarts(captions, timeout: 0).prefix(13)) == Array(stride(from: 5, through: 60, by: 5)) + [120])
        #expect(Array(checkStarts(captions, timeout: 5).prefix(12)) == Array(stride(from: 5, through: 55, by: 5)) + [120])
    }

    @Test("a computer that dies again right after the return is not asked early")
    func notHurriedBackToADyingComputer() async {
        let captions = await captionsAtHome()
        await computer.kill()
        await waitForThePhone(captions)
        phoneSays("one")
        computer.start()
        #expect(await eventually { isBack(captions) })
        await talk(captions, 1)
        await computer.kill()
        #expect(await eventually { onPhone(captions) })
        computer.start()
        let asked = computer.asked
        await pause(0.5)
        #expect(computer.asked == asked)
        #expect(onPhone(captions))
        captions.stop()
    }
}
