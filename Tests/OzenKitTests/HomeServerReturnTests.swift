import Foundation
import Testing
@testable import OzenKit

@MainActor
@Suite("The way back to a home computer that died")
struct HomeServerReturnTests {
    private let computer = KillableComputer()
    private let phone = FakeEngine(kind: .whisperKit)
    private let audio = FakeAudioCapturer()

    private func captionsAtHome(checks: Int = 1_000, quiet: Double = 0) async -> CaptionPipeline {
        let (computer, phone) = (computer, phone)
        let captions = CaptionPipeline(
            audio: audio,
            engineFactory: { settings -> any TranscriptionEngine in
                if settings.engine != .homeServer { return phone }
                return HomeServerEngine(address: settings.homeServerAddress, token: { "code" }, connector: computer)
            },
            embedder: FakeEmbedder(),
            recovery: .disabled
        )
        captions.homeServerRecheckSeconds = 1_000
        captions.homeServerReturnCheckSeconds = 0.05
        captions.homeServerReturnChecks = checks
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

    private func phoneSays(_ words: String) {
        phone.emit(TranscriptToken(utteranceID: UUID(), text: words, isFinal: true, timestamp: Date().timeIntervalSince1970))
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
        await computer.dropConnection()
        await waitForThePhone(captions)
        await pause(0.5)
        #expect(onPhone(captions), "went back before the phone's model wrote the replayed sentence")
        phoneSays("one two")
        #expect(await isBack(captions))
        #expect(captions.segments.map(\.text) == ["one two"])
        captions.stop()
    }

    @Test("a computer that stays off is asked a limited number of times, then at the usual pace")
    func askedALimitedNumberOfTimes() async {
        let captions = await captionsAtHome(checks: 5)
        let asked = computer.asked
        await computer.kill()
        await waitForThePhone(captions)
        #expect(await eventually { computer.asked == asked + 5 })
        await pause(0.5)
        #expect(computer.asked == asked + 5)
        captions.stop()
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
}
