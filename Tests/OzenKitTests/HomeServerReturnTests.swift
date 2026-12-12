import Foundation
import Testing
@testable import OzenKit

@MainActor
@Suite("The way back to a home computer that died")
struct HomeServerReturnTests {
    private let computer = KillableComputer()
    private let phone = FakeEngine(kind: .whisperKit)
    private let audio = FakeAudioCapturer()
    private let online = NetworkConditions(isConnected: true, isExpensive: false, isConstrained: false)
    private let network = FakeNetworkMonitor(NetworkConditions(isConnected: true, isExpensive: false, isConstrained: false))

    private func captionsAtHome(
        quiet: Double = 0,
        now: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }
    ) async -> CaptionPipeline {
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
            network: network,
            now: now
        )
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
        let before = captions.stats.audioSecondsReceived
        for _ in 0..<Int(seconds * 10) {
            audio.push((0..<1_600).map { $0 % 2 == 0 ? 0.3 : -0.3 })
        }
        #expect(await eventually { captions.stats.audioSecondsReceived >= before + seconds - 0.01 })
    }

    private func onPhone(_ captions: CaptionPipeline) -> Bool {
        captions.activeEngineKind == .whisperKit && captions.phase == .listening
    }

    private func isBack(_ captions: CaptionPipeline) async -> Bool {
        await eventually { captions.activeEngineKind == .homeServer && captions.phase == .listening }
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

    @Test("a computer back soon after dying is asked again long before the usual minute")
    func backSoonAfterDying() async {
        let captions = await captionsAtHome()
        await computer.kill()
        await waitForThePhone(captions)
        phoneSays("one two")
        await pause(0.3)
        computer.start()
        #expect(await isBack(captions))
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
        #expect(await isBack(captions))
        #expect(computer.asked - asked >= 3, "each answer in a row asks the computer, not a remembered yes")
        captions.stop()
    }

    @Test("an early check waits for the phone's model to write what it was given")
    func waitsForTheReplay() async {
        let captions = await captionsAtHome()
        captions.switchBackAfterAnsweredChecks = 1_000
        captions.homeServerReturnCheckSeconds = 0.2
        await computer.dropConnection()
        await waitForThePhone(captions)
        await pause(0.5)
        #expect(onPhone(captions), "went back before the phone's model wrote the replayed sentence")
        phoneSays("one two")
        #expect(await isBack(captions))
        #expect(captions.segments.map(\.text) == ["one two"])
        captions.stop()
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
    func anEarlierLineIsNotTheReplay() async {
        let captions = await captionsAtHome()
        captions.switchBackAfterAnsweredChecks = 1_000
        captions.homeServerReturnCheckSeconds = 0.2
        await talk(captions, 3)
        await computer.dropConnection()
        await waitForThePhone(captions)
        phoneSays("earlier", end: 1_600)
        let asked = computer.asked
        #expect(await eventually { computer.asked >= asked + 4 })
        #expect(onPhone(captions), "went back with the cut-off sentence still unwritten")
        phoneSays("the cut off sentence")
        #expect(await isBack(captions))
        #expect(captions.segments.map(\.text) == ["earlier", "the cut off sentence"])
        captions.stop()
    }

    @Test("the quick checks start when the phone's model is ready, however long it takes to load")
    func quickChecksStartWhenTheModelIsReady() async {
        let captions = await captionsAtHome()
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
        #expect(await isBack(captions))
        captions.stop()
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
        #expect(await isBack(captions))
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

    private func offTheNetworkOnThePhone(_ captions: CaptionPipeline) async {
        captions.homeServerReturnSeconds = 0
        network.change(to: .offline)
        await computer.kill()
        await waitForThePhone(captions)
        phoneSays("one two")
    }

    private func backOnTheNetwork() {
        computer.start()
        network.change(to: online)
    }

    @Test("a phone back on its network goes back to the computer at once")
    func backOnItsNetwork() async {
        let captions = await captionsAtHome()
        await offTheNetworkOnThePhone(captions)
        backOnTheNetwork()
        #expect(await isBack(captions))
        captions.stop()
    }

    @Test("a phone back on its network goes back at a breath, with no quiet moment")
    func backOnItsNetworkWhileTalking() async {
        let captions = await captionsAtHome(quiet: 1_000)
        await offTheNetworkOnThePhone(captions)
        let asked = computer.asked
        backOnTheNetwork()
        #expect(await isBack(captions))
        #expect(computer.asked - asked >= 3)
        captions.stop()
    }

    @Test("a network back with the computer still off asks once, then keeps the schedule")
    func networkBackComputerStillOff() async {
        let captions = await captionsAtHome()
        await offTheNetworkOnThePhone(captions)
        let asked = computer.asked
        for _ in 0..<3 { network.change(to: online) }
        #expect(await eventually { computer.asked == asked + 1 })
        await pause(0.5)
        #expect(computer.asked == asked + 1, "one immediate check, then the usual schedule")
        captions.stop()
    }

    @Test("several reports of a joining network ask the computer once")
    func oneCheckForOneReturn() async {
        let captions = await captionsAtHome()
        captions.homeServerReturnCheckSeconds = 1_000
        await offTheNetworkOnThePhone(captions)
        let asked = computer.asked
        network.change(to: online)
        #expect(await eventually { computer.asked == asked + 1 })
        network.change(to: online)
        await pause(0.5)
        #expect(computer.asked == asked + 1)
        captions.stop()
    }

    @Test("a network return does not replace a home computer stream that keeps captioning")
    func networkReturnsWhileHomeStaysHealthy() async {
        let captions = await captionsAtHome()
        defer { captions.stop() }
        let asked = computer.asked
        await computer.says(0, "one two", final: true)
        #expect(await eventually { captions.segments.map(\.text) == ["one two"] })

        network.change(to: .offline)
        await talk(captions, 0.3)
        network.change(to: online)
        await talk(captions, 0.3)
        await computer.says(1, "three four", final: true)
        #expect(await eventually { captions.segments.map(\.text) == ["one two", "three four"] })
        #expect(captions.activeEngineKind == .homeServer && captions.phase == .listening)
        #expect(phone.samplesSeen.isEmpty)
        #expect(computer.asked == asked)
    }

    @Test("a network return before the old home stream fails still prompts a check")
    func networkBackBeforeHomeStreamFails() async {
        let captions = await captionsAtHome()
        defer { captions.stop() }
        captions.homeServerReturnSeconds = 0

        network.change(to: .offline)
        network.change(to: online)
        #expect(captions.activeEngineKind == .homeServer && captions.phase == .listening)
        let asked = computer.asked

        await computer.kill()
        await waitForThePhone(captions)
        phoneSays("one two")
        #expect(await eventually(within: .seconds(2)) { computer.asked > asked })
    }

    @Test("a brief network return does not hurry a home computer check after the connection is lost again")
    func briefNetworkReturnDoesNotCheckWhileOffline() async {
        let captions = await captionsAtHome()
        defer { captions.stop() }
        captions.homeServerReturnSeconds = 0
        captions.homeServerReturnCheckSeconds = 1_000

        network.change(to: .offline)
        network.change(to: online)
        network.change(to: .offline)
        #expect(captions.activeEngineKind == .homeServer && captions.phase == .listening)
        let asked = computer.asked

        await computer.kill()
        await waitForThePhone(captions)
        phoneSays("one two")
        await pause(0.5)
        #expect(onPhone(captions))
        #expect(computer.asked == asked)

        network.change(to: online)
        #expect(await eventually(within: .seconds(2)) { computer.asked == asked + 1 })
        await pause(0.5)
        #expect(computer.asked == asked + 1)
    }

    @Test("an expired network return does not hurry the next home computer retry")
    func expiredNetworkReturnWaitsForNormalHomeRetry() async {
        let clock = TestClock()
        let base = Date().timeIntervalSince1970
        let captions = await captionsAtHome(now: { base + clock.now })
        defer { captions.stop() }
        captions.homeServerReturnSeconds = 0
        captions.homeServerRecheckSeconds = 1

        network.change(to: .offline)
        network.change(to: online)
        clock.advance(2)
        let asked = computer.asked

        await computer.kill()
        await waitForThePhone(captions)
        phoneSays("one two")
        computer.start()
        await pause(0.2)
        #expect(onPhone(captions))
        #expect(computer.asked == asked)
        #expect(await eventually(within: .seconds(3)) { captions.activeEngineKind == .homeServer && captions.phase == .listening })
    }

    @Test("a second network return does not start a parallel home computer check")
    func repeatedNetworkReturnKeepsOneHomeCheck() async {
        let captions = await captionsAtHome()
        defer { captions.stop() }
        await offTheNetworkOnThePhone(captions)

        let gate = PrepareGate()
        computer.holdNextOpen(on: gate)
        let asked = computer.asked
        backOnTheNetwork()
        #expect(await eventually(within: .seconds(2)) { computer.asked == asked + 1 })

        network.change(to: .offline)
        network.change(to: online)
        await pause(0.2)
        #expect(onPhone(captions))
        #expect(computer.asked == asked + 1)
        await gate.open()

        #expect(await eventually(within: .seconds(3)) { captions.activeEngineKind == .homeServer && captions.phase == .listening })
        let askedAfterHandoff = computer.asked
        await pause(0.2)
        #expect(computer.asked == askedAfterHandoff)
    }

    @Test("stopping captions while an immediate home check is pending leaves captions stopped")
    func stopDuringImmediateHomeCheck() async {
        let captions = await captionsAtHome()
        defer { captions.stop() }
        await offTheNetworkOnThePhone(captions)

        let gate = PrepareGate()
        computer.holdNextOpen(on: gate)
        let asked = computer.asked
        backOnTheNetwork()
        #expect(await eventually(within: .seconds(2)) { computer.asked == asked + 1 })
        captions.stop()
        await gate.open()

        await pause(0.3)
        #expect(captions.phase == .idle)
        #expect(computer.asked == asked + 1)
    }

    @Test("an old home computer check cannot change a newly started phone session")
    func oldHomeCheckDoesNotAffectNewSession() async {
        let captions = await captionsAtHome()
        defer { captions.stop() }
        await offTheNetworkOnThePhone(captions)

        let gate = PrepareGate()
        computer.holdNextOpen(on: gate)
        let asked = computer.asked
        backOnTheNetwork()
        #expect(await eventually(within: .seconds(2)) { computer.asked == asked + 1 })
        captions.stop()

        var settings = AppSettings.default
        settings.engine = .whisperKit
        await captions.start(settings: settings)
        await talk(captions, 0.3)
        phoneSays("new conversation")
        #expect(await eventually { captions.segments.last?.text == "new conversation" })
        await gate.open()
        await pause(0.2)

        #expect(onPhone(captions))
        #expect(captions.segments.last?.text == "new conversation")
        #expect(computer.asked == asked + 1)
    }

    @Test("a network back while the phone's model is still getting ready is not forgotten")
    func networkBackWhileLoading() async {
        let captions = await captionsAtHome()
        captions.homeServerReturnCheckSeconds = 1_000
        let gate = PrepareGate()
        phone.prepareGate = gate
        network.change(to: .offline)
        await computer.kill()
        #expect(await eventually { phone.heldPrepares > 0 })
        backOnTheNetwork()
        let asked = computer.asked
        await gate.open()
        #expect(await eventually { computer.asked == asked + 1 })
        #expect(onPhone(captions), "went back before the phone's model wrote the replayed sentence")
        captions.stop()
    }

    @Test("a computer that keeps dropping is not hurried back by the network returning")
    func notHurriedByTheNetwork() async {
        let captions = await captionsAtHome()
        await computer.kill()
        await waitForThePhone(captions)
        phoneSays("one")
        computer.start()
        #expect(await isBack(captions))
        await talk(captions, 1)
        network.change(to: .offline)
        await computer.kill()
        #expect(await eventually { onPhone(captions) })
        let asked = computer.asked
        backOnTheNetwork()
        await pause(0.5)
        #expect(computer.asked == asked)
        #expect(onPhone(captions))
        captions.stop()
    }
}
