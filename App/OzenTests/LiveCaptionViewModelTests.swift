import Testing
import os
@testable import Ozen
@testable import OzenKit
import OzenPlatform
import Foundation
import SwiftUI
import UIKit

// Runs only via `xcodebuild test` on a macOS CI runner (needs the real app
// target). The fakes (FakeAudioCapturer, FakeEngine, FakeEmbedder) come
// from Tests/OzenKitTests, which is compiled into this same test bundle,
// so the view model can be driven end to end without a microphone.
@Suite("LiveCaptionViewModel")
@MainActor
struct LiveCaptionViewModelTests {
    private func temporaryStore() -> SettingsStore {
        SettingsStore(fileURL: FileManager.default.temporaryDirectory
            .appendingPathComponent("ozen-vm-test-\(UUID()).json"))
    }

    private func fakePipeline(audio: FakeAudioCapturer = FakeAudioCapturer()) -> CaptionPipeline {
        CaptionPipeline(
            audio: audio,
            engineFactory: { settings in FakeEngine(kind: settings.engine) },
            embedder: FakeEmbedder()
        )
    }

    @Test("only turning cellular downloads off takes permission back from running downloads")
    func turningCellularDownloadsOffRevokes() {
        let policy = CellularDownloadPolicy()
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-policy-\(UUID())")
        defer { try? FileManager.default.removeItem(at: base) }
        let viewModel = LiveCaptionViewModel(
            settingsStore: temporaryStore(), pipeline: fakePipeline(),
            modelStore: WhisperModelStore(downloadBase: base, cellularPolicy: policy)
        )
        viewModel.allowCellularModelDownload = false
        #expect(policy.mark == 0)
        viewModel.allowCellularModelDownload = true
        viewModel.allowCellularModelDownload = true
        #expect(policy.mark == 0)
        viewModel.allowCellularModelDownload = false
        viewModel.allowCellularModelDownload = false
        #expect(policy.mark == 1)
    }

    @Test("backup readiness follows the offered model's tokenizer even after relaunch")
    func backupNeedsMatchingTokenizer() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-backup-\(UUID())")
        defer { try? FileManager.default.removeItem(at: base) }
        let store = WhisperModelStore(downloadBase: base)
        let settings = SettingsStore(fileURL: base.appendingPathComponent("settings.json"))
        var saved = AppSettings.default
        saved.engine = .homeServer
        saved.whisperModelVariant = "base"
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try settings.save(saved)
        let viewModel = LiveCaptionViewModel(settingsStore: settings, pipeline: fakePipeline(), modelStore: store)
        let variant = try #require(viewModel.backupModelOption?.variant)
        for name in ModelFolderInspector.requiredBundles {
            let bundle = store.folder(for: variant).appendingPathComponent(name)
            try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
            try Data([1]).write(to: bundle.appendingPathComponent("coremldata.bin"))
        }
        store.markComplete(variant: variant)
        #expect(store.isInstalled(variant))
        #expect(viewModel.backupOfferMegabytes == 3)
        #expect(viewModel.backupModelStatus != .ready)
        if case .missing(let size) = viewModel.backupModelStatus { #expect(size == 3) }
        let tokenizer = try #require(BackupTokenizer(variant: variant, cache: base, model: store.folder(for: variant)))
        let folder = base.appendingPathComponent("models/openai/whisper-\(tokenizer.family)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["tokenizer.json", "tokenizer_config.json"] {
            try Data("{}".utf8).write(to: folder.appendingPathComponent(name))
        }
        #expect(viewModel.backupModelStatus != .ready)
        try tokenizer.markPrepared()
        let reopened = LiveCaptionViewModel(settingsStore: settings, pipeline: fakePipeline(), modelStore: store)
        #expect(reopened.backupModelStatus == .ready)
        store.loadingMarker.begin(variant)
        let guarded = LiveCaptionViewModel(settingsStore: settings, pipeline: fakePipeline(), modelStore: store)
        await guarded.launch(pending: .stopCaptions)
        #expect(guarded.backupModelStatus == .heldAfterCrash)
        #expect(guarded.phase == .idle)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("tokenizer_config.json"))
        #expect(reopened.backupModelStatus != .ready)
        #expect(reopened.backupOfferMegabytes == 3)
    }

    @Test("on a device that can't vibrate, the buzz for her name or for talk resuming becomes a flash every screen shows; a sound flashes by itself, and a device that buzzes gets none")
    func flashInsteadOfBuzz() throws {
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline())
        viewModel.buzzed(.keyword, deviceVibrates: true)
        #expect(viewModel.flashInsteadOfBuzz == nil)
        viewModel.buzzed(.pattern(for: .critical), deviceVibrates: false)
        #expect(viewModel.flashInsteadOfBuzz == nil)

        viewModel.buzzed(.keyword, deviceVibrates: false)
        let name = try #require(viewModel.flashInsteadOfBuzz)
        #expect(name.vibration == .keyword)
        viewModel.buzzed(.speechResumed, deviceVibrates: false)
        #expect(viewModel.flashInsteadOfBuzz?.vibration == .speechResumed)
        viewModel.buzzed(.keyword, deviceVibrates: false)
        #expect(viewModel.flashInsteadOfBuzz?.vibration == .keyword)
        #expect(viewModel.flashInsteadOfBuzz?.id != name.id, "the same buzz again is a new flash")
    }

    @Test("a fresh view model loads default settings when no settings file exists yet")
    func loadsDefaultsWithNoExistingFile() {
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline())

        #expect(viewModel.settings.engine == .whisperKit)
        #expect(viewModel.settings.languageCode == "he")
        #expect(viewModel.segments.isEmpty)
        #expect(!viewModel.isListening)
        #expect(viewModel.phase == .idle)
    }

    @Test("a home computer's pairing link waits for a yes, then saves the address and code and switches to it; other links do nothing")
    func pairingLink() async throws {
        await HomeServerCodeGate.enter()
        defer { HomeServerCodeGate.leave() }
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline())
        viewModel.openURL(try #require(URL(string: "https://example.com/pair?address=wss://x.net&code=abc")))
        #expect(viewModel.pendingPairing == nil)

        viewModel.openURL(try #require(URL(string: "ozen://pair?address=wss://desktop.tail.ts.net&code=testcode123")))
        #expect(viewModel.pendingPairing?.computerName == "desktop.tail.ts.net")
        #expect(viewModel.settings.engine == .whisperKit, "nothing changes before someone confirms")

        defer { HomeServerCodeStore.remove() }
        #expect(await viewModel.acceptPendingPairing())
        #expect(viewModel.pendingPairing == nil)
        #expect(viewModel.settings.engine == .homeServer)
        #expect(viewModel.settings.homeServerAddress == "wss://desktop.tail.ts.net")
        #expect(HomeServerCodeStore.read() == "testcode123")
    }

    @Test("a link to a plain or unpinned home address is turned down without asking, says why, and changes nothing")
    func pairingLinkRefused() throws {
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline())
        viewModel.openURL(try #require(URL(string: "ozen://pair?address=ws://192.168.1.20:8765&code=example-code-123")))
        #expect(viewModel.pairingLinkRefused)
        #expect(!viewModel.pairingLinkBroken)
        #expect(viewModel.pendingPairing == nil)
        viewModel.pairingLinkRefused = false
        viewModel.openURL(try #require(URL(string: "ozen://pair?address=wss://192.168.1.20:8766&code=example-code-123")))
        #expect(viewModel.pairingLinkRefused)
        #expect(viewModel.pendingPairing == nil)
        #expect(viewModel.settings.engine == .whisperKit)
        viewModel.openURL(try #require(URL(string: "ozen://pair?address=wss://desktop.tail.ts.net&code=testcode123")))
        #expect(!viewModel.pairingLinkRefused)
        #expect(viewModel.pendingPairing != nil)
    }

    @Test("a home-network pairing link saves the certificate pin with the address, a link without one saves none, and a typed address drops it")
    func pairingLinkPin() async throws {
        await HomeServerCodeGate.enter()
        defer { HomeServerCodeGate.leave() }
        let pin = "EqUZTsqNgJ8Ol0fkhpLbMwToY-7X9n7_oEzJ2hZACBk"
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline())
        defer { HomeServerCodeStore.remove() }
        viewModel.openURL(try #require(URL(string: "ozen://pair?address=wss%3A%2F%2F192.168.1.20%3A8766&code=lancode&pin=\(pin)")))
        #expect(await viewModel.acceptPendingPairing())
        #expect(viewModel.settings.homeServerAddress == "wss://192.168.1.20:8766")
        #expect(viewModel.settings.homeServerCertificatePin == pin)

        await viewModel.setHomeServerAddress("192.168.1.21")
        #expect(viewModel.settings.homeServerAddress == "192.168.1.21")
        #expect(viewModel.settings.homeServerCertificatePin == nil)

        viewModel.openURL(try #require(URL(string: "ozen://pair?address=wss%3A%2F%2F192.168.1.20%3A8766&code=lancode&pin=\(pin)")))
        #expect(await viewModel.acceptPendingPairing())
        viewModel.openURL(try #require(URL(string: "ozen://pair?address=wss://desktop.tail.ts.net&code=tailcode")))
        #expect(await viewModel.acceptPendingPairing())
        #expect(viewModel.settings.homeServerCertificatePin == nil)
    }

    @Test("closing Settings with an address and a code both unsaved restarts captions on the home computer once")
    func closingWithBothUnsavedRestartsOnce() async {
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline())
        viewModel.saveHomeServerCode = { _ in true }
        await viewModel.start()
        await viewModel.setEngine(.homeServer)
        let before = viewModel.stats.engineRestarts

        let both = viewModel.storeHomeServerEntries(address: "192.168.1.40", code: " newcode ")
        #expect(both.addressChanged && both.codeSaved && !both.codeFailed)
        #expect(viewModel.settings.homeServerAddress == "192.168.1.40")
        #expect(viewModel.stats.engineRestarts == before)
        await viewModel.restartForHomeServerEntries(both)
        #expect(viewModel.stats.engineRestarts == before + 1)

        let codeOnly = viewModel.storeHomeServerEntries(address: nil, code: "another")
        await viewModel.restartForHomeServerEntries(codeOnly)
        #expect(viewModel.stats.engineRestarts == before + 2)

        let addressOnly = viewModel.storeHomeServerEntries(address: "192.168.1.41", code: "  ")
        #expect(addressOnly.addressChanged && !addressOnly.codeSaved && !addressOnly.codeFailed)
        await viewModel.restartForHomeServerEntries(addressOnly)
        #expect(viewModel.stats.engineRestarts == before + 3)

        let nothing = viewModel.storeHomeServerEntries(address: nil, code: "")
        await viewModel.restartForHomeServerEntries(nothing)
        #expect(viewModel.stats.engineRestarts == before + 3)
    }

    @Test("a code the phone won't keep is reported failed and restarts nothing on its own")
    func closingWithUnsavableCode() async {
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline())
        viewModel.saveHomeServerCode = { _ in false }
        await viewModel.start()
        await viewModel.setEngine(.homeServer)
        let before = viewModel.stats.engineRestarts
        let stored = viewModel.storeHomeServerEntries(address: nil, code: "x")
        #expect(stored.codeFailed && !stored.codeSaved)
        await viewModel.restartForHomeServerEntries(stored)
        #expect(viewModel.stats.engineRestarts == before)
    }

    @Test("Test connection with an address and a code both unsaved restarts captions once, then checks")
    func testConnectionRestartsOnce() async {
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline())
        viewModel.saveHomeServerCode = { _ in true }
        await viewModel.start()
        await viewModel.setEngine(.homeServer)
        let before = viewModel.stats.engineRestarts
        var checks = 0
        let stored = viewModel.storeHomeServerEntries(address: "192.168.1.42", code: "typed")
        #expect(viewModel.stats.engineRestarts == before)
        _ = await viewModel.restartThenCheckHomeServer(stored) {
            checks += 1
            return HomeServerCheck(availability: .available, seconds: 0.1)
        }
        #expect(viewModel.stats.engineRestarts == before + 1)
        #expect(checks == 1)

        let nothing = viewModel.storeHomeServerEntries(address: nil, code: "")
        _ = await viewModel.restartThenCheckHomeServer(nothing) { HomeServerCheck(availability: .available, seconds: 0.1) }
        #expect(viewModel.stats.engineRestarts == before + 1)
    }

    @Test func testConnectionRequiresTheAddressOnScreen() async {
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline())
        #expect(await viewModel.setHomeServerAddress("192.168.1.20"))
        let screen = SettingsView(viewModel: viewModel)
        #expect(screen.canTestHomeServer(address: "192.168.1.20"))
        #expect(screen.canTestHomeServer(address: " 192.168.1.21 "))
        #expect(!screen.canTestHomeServer(address: "ws://bad host"))
        #expect(!screen.canTestHomeServer(address: "ws://pc.example.net"))
        #expect(!screen.canTestHomeServer(address: ""))
    }

    @Test("Test connection after a typed code failed to save checks nothing, so the computer saved before can't look newly paired")
    func testConnectionSkipsCheckForUnsavedCode() async throws {
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline())
        viewModel.saveHomeServerCode = { _ in false }
        await viewModel.start()
        await viewModel.setEngine(.homeServer)
        #expect(await viewModel.setHomeServerAddress("192.168.1.20"))
        var checks = 0
        let unsaved = viewModel.storeHomeServerEntries(address: "192.168.1.21", code: "typedcode")
        #expect(unsaved.codeFailed)
        let check: HomeServerCheck? = await viewModel.restartThenCheckHomeServer(unsaved) {
            checks += 1
            return HomeServerCheck(availability: .available, seconds: 0.1)
        }
        #expect(check == nil, "a check of the computer saved before was shown for an unsaved pairing")
        #expect(checks == 0)

        let blocker = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-blocked-\(UUID())")
        try Data("x".utf8).write(to: blocker)
        defer { try? FileManager.default.removeItem(at: blocker) }
        let unwritable = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: blocker.appendingPathComponent("settings.json")),
            pipeline: fakePipeline()
        )
        let addressOnly = unwritable.storeHomeServerEntries(address: "192.168.1.50", code: "")
        #expect(addressOnly.addressFailed)
        let addressCheck: HomeServerCheck? = await unwritable.restartThenCheckHomeServer(addressOnly) {
            checks += 1
            return HomeServerCheck(availability: .available, seconds: 0.1)
        }
        #expect(addressCheck != nil)
        #expect(checks == 1)
    }

    @Test("closing Settings or testing with an address the phone could not write reports it, writes it again next time, and typing nothing is no failure")
    func addressTheDiskRefusedIsReported() throws {
        let blocker = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-blocked-\(UUID())")
        try Data("x".utf8).write(to: blocker)
        defer { try? FileManager.default.removeItem(at: blocker) }
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: blocker.appendingPathComponent("settings.json")),
            pipeline: fakePipeline()
        )
        #expect(!viewModel.storeHomeServerEntries(address: nil, code: "").addressFailed)
        let failed = viewModel.storeHomeServerEntries(address: "192.168.1.50", code: "")
        #expect(failed.addressFailed && failed.addressChanged)
        let again = viewModel.storeHomeServerEntries(address: nil, code: "")
        #expect(again.addressFailed)
        try FileManager.default.removeItem(at: blocker)
        let fixed = viewModel.storeHomeServerEntries(address: nil, code: "")
        #expect(!fixed.addressFailed)
        #expect(viewModel.settings.homeServerAddress == "192.168.1.50")
    }

    @Test("The address write is reported at once, without waiting for any restart")
    func addressWriteIsReportedWithoutRestart() {
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline())
        let first = viewModel.storeHomeServerAddress("  192.168.1.30 ")
        #expect(first.written && first.changed)
        #expect(viewModel.settings.homeServerAddress == "192.168.1.30")
        let again = viewModel.storeHomeServerAddress("192.168.1.30")
        #expect(again.written && !again.changed)
    }

    @Test("Connect pairs with the computer the alert named, even though closing the alert already cleared it, and not with one scanned since")
    func connectUsesTheShownPairing() async throws {
        await HomeServerCodeGate.enter()
        defer { HomeServerCodeGate.leave() }
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline())
        viewModel.openURL(try #require(URL(string: "ozen://pair?address=wss://first.tail.ts.net&code=firstcode")))
        let shown = try #require(viewModel.pendingPairing)
        viewModel.openURL(try #require(URL(string: "ozen://pair?address=wss://second.tail.ts.net&code=secondcode")))
        viewModel.pendingPairing = nil
        defer { HomeServerCodeStore.remove() }
        #expect(await viewModel.accept(shown))
        #expect(viewModel.settings.engine == .homeServer)
        #expect(viewModel.settings.homeServerAddress == "wss://first.tail.ts.net")
        #expect(HomeServerCodeStore.read() == "firstcode")
    }

    @Test("the home-computer screenshot fixture leaves a pairing code that is already saved alone")
    func homeComputerFixtureKeepsTheSavedPairing() async {
        await HomeServerCodeGate.enter()
        defer { HomeServerCodeGate.leave() }
        HomeServerCodeStore.save("real-pairing-code")
        defer {
            HomeServerCodeStore.showForScreenshots(nil)
            HomeServerCodeStore.remove()
        }
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline())
        LargestTextFixtures.showHomeComputerProblem("busy", on: viewModel)
        #expect(HomeServerCodeStore.read() == "example-code-123")
        HomeServerCodeStore.showForScreenshots(nil)
        #expect(HomeServerCodeStore.read() == "real-pairing-code")
    }

    @Test("the recording wording clears when the person pauses or resumes by hand, but not when the recording does it")
    func recordingHoldClearsOnManualChange() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-hold-\(UUID()).json")
        let viewModel = LiveCaptionViewModel(settingsStore: SettingsStore(fileURL: file), pipeline: fakePipeline())
        await viewModel.start()
        viewModel.captionsHeldForRecording = true
        await viewModel.togglePause(forRecording: true)
        #expect(viewModel.captionsHeldForRecording)
        await viewModel.togglePause()
        #expect(!viewModel.captionsHeldForRecording)
    }

    @Test("opening the first-run guide again during a recording hand-over lets go of the hold")
    func onboardingAgainClearsRecordingHold() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-hold-\(UUID()).json")
        let viewModel = LiveCaptionViewModel(settingsStore: SettingsStore(fileURL: file), pipeline: fakePipeline())
        await viewModel.start()
        viewModel.captionsHeldForRecording = true
        viewModel.showOnboardingAgain()
        #expect(!viewModel.captionsHeldForRecording)
    }

    @Test("a reply typed but not yet said outlives the speaking sheet, captions stopping and starting, and is never saved to disk")
    func typedReplyIsKept() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-draft-\(UUID()).json")
        let viewModel = LiveCaptionViewModel(settingsStore: SettingsStore(fileURL: file), pipeline: fakePipeline())
        #expect(viewModel.typeToSpeakDraft.isEmpty)
        viewModel.typeToSpeakDraft = "אני באה עוד מעט"
        await viewModel.start()
        await viewModel.togglePause()
        await viewModel.togglePause()
        #expect(viewModel.typeToSpeakDraft == "אני באה עוד מעט")
        viewModel.flushPendingSettingsSave()
        #expect(!((try? String(contentsOf: file, encoding: .utf8)) ?? "").contains("אני באה"))
    }

    @Test("a link that arrives while the phone asks about another can't swap the computer under the Connect button")
    func secondLinkCantSwapThePairing() throws {
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline())
        viewModel.openURL(try #require(URL(string: "ozen://pair?address=wss://first.tail.ts.net&code=firstcode")))
        viewModel.openURL(try #require(URL(string: "ozen://pair?address=wss://second.tail.ts.net&code=secondcode")))
        #expect(viewModel.pendingPairing?.computerName == "first.tail.ts.net")
        viewModel.openURL(try #require(URL(string: "ozen://pair?address=wss://second.tail.ts.net&code=")))
        #expect(!viewModel.pairingLinkBroken)
        #expect(viewModel.pendingPairing?.computerName == "first.tail.ts.net")
        viewModel.pendingPairing = nil
        viewModel.openURL(try #require(URL(string: "ozen://pair?address=wss://second.tail.ts.net&code=secondcode")))
        #expect(viewModel.pendingPairing?.computerName == "second.tail.ts.net")
    }

    @Test("a damaged pairing link says so; other links stay quiet; a good one clears it")
    func brokenPairingLink() throws {
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline())
        viewModel.openURL(try #require(URL(string: "ozen://pair?address=wss://desktop.tail.ts.net&code=")))
        #expect(viewModel.pairingLinkBroken)
        #expect(viewModel.pendingPairing == nil)
        viewModel.openURL(try #require(URL(string: "ozen://pair?address=wss://desktop.tail.ts.net&code=testcode123")))
        #expect(!viewModel.pairingLinkBroken)
        #expect(viewModel.pendingPairing != nil)
        viewModel.openURL(try #require(URL(string: "ozen://settings")))
        #expect(!viewModel.pairingLinkBroken)
    }

    @Test("a pairing code the phone won't keep changes nothing and says so")
    func pairingSaveFails() async throws {
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline())
        viewModel.saveHomeServerCode = { _ in false }
        viewModel.openURL(try #require(URL(string: "ozen://pair?address=wss://desktop.tail.ts.net&code=testcode123")))
        #expect(!viewModel.pairingSaveFailed)
        #expect(await viewModel.acceptPendingPairing() == false)
        #expect(viewModel.pairingSaveFailed)
        #expect(viewModel.settings.engine == .whisperKit)
        #expect(viewModel.pendingPairing == nil)
    }

    @Test("marking a problem saves the last sound heard as a clip, and says so in the journal")
    func problemKeepsSound() async throws {
        let audio = FakeAudioCapturer()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-vm-problem-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let journalURL = directory.appendingPathComponent("journal.log")
        let viewModel = LiveCaptionViewModel(
            settingsStore: temporaryStore(),
            pipeline: fakePipeline(audio: audio),
            journal: SessionJournal(fileURL: journalURL),
            problemAudio: ProblemAudioStore(directory: directory.appendingPathComponent("clips"))
        )
        await viewModel.start()
        audio.push([0.1, 0.2, 0.3])
        #expect(await eventually { viewModel.pipeline.recentAudioSamples.count == 3 })
        viewModel.markProblem()
        #expect(viewModel.problemAudio?.clips().count == 1)
        #expect(SessionJournal(fileURL: journalURL).entries().contains { $0.text.hasPrefix("  sound saved: problem-") })
    }

    @Test("with saving conversations off, marking a problem keeps no sound; delete all removes clips already kept")
    func problemSoundFollowsHistoryChoice() async throws {
        let audio = FakeAudioCapturer()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-vm-problem-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let viewModel = LiveCaptionViewModel(
            settingsStore: temporaryStore(),
            pipeline: fakePipeline(audio: audio),
            journal: SessionJournal(fileURL: directory.appendingPathComponent("journal.log")),
            problemAudio: ProblemAudioStore(directory: directory.appendingPathComponent("clips"))
        )
        await viewModel.start()
        audio.push([0.1, 0.2, 0.3])
        #expect(await eventually { viewModel.pipeline.recentAudioSamples.count == 3 })
        viewModel.markProblem()
        #expect(viewModel.problemKeptSound)
        #expect(viewModel.problemAudio?.clips().count == 1)

        try viewModel.deleteAllConversations()
        #expect(viewModel.problemAudio?.clips().isEmpty == true)

        viewModel.saveHistory = false
        viewModel.markProblem()
        #expect(!viewModel.problemKeptSound)
        #expect(viewModel.problemAudio?.clips().isEmpty == true)
    }

    @Test("a deleted conversation takes the sound marked in it, another conversation and an older clip keep theirs, and the next mark has none of it")
    func deletedConversationTakesItsSound() async throws {
        let audio = FakeAudioCapturer()
        let engine = FakeEngine()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-vm-marked-sound-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let clips = ProblemAudioStore(directory: directory.appendingPathComponent("clips"))
        let older = try #require(clips.save([0.9], sampleRate: 16_000, at: Date(timeIntervalSinceNow: -3_600)))
        let viewModel = LiveCaptionViewModel(
            settingsStore: temporaryStore(),
            pipeline: CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder()),
            historyStore: TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history")),
            journal: SessionJournal(fileURL: directory.appendingPathComponent("journal.log")),
            problemAudio: clips
        )
        await viewModel.finishLaunchHousekeeping()
        await viewModel.start()
        defer { viewModel.pipeline.stop() }
        let now = Date().timeIntervalSince1970
        audio.push([0.1, 0.2, 0.3])
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "First", isFinal: true, timestamp: now))
        #expect(await eventually { viewModel.pipeline.recentAudioSamples.count == 3 && viewModel.segments.count == 1 })
        viewModel.markProblem()
        #expect(viewModel.problemKeptSound)
        try #require(viewModel.checkForConversationBreak(now: now + 30 * 60))
        audio.push([0.4])
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "Second", isFinal: true, timestamp: now + 1))
        #expect(await eventually { viewModel.pipeline.recentAudioSamples == [0.4] && viewModel.segments.count == 2 })
        viewModel.markProblem()
        viewModel.persistHistory(ended: false)
        let first = try #require(viewModel.savedConversationID(holdingLineAt: 0))
        let second = try #require(viewModel.savedConversationID(holdingLineAt: 1))
        #expect(clips.clips().count == 3)

        try await viewModel.deleteConversation(id: first)
        #expect(clips.clips().count == 2)
        #expect(clips.clips().last == older)
        #expect(try clips.clips().first.map { try Data(contentsOf: $0).count } == 44 + 2)

        try await viewModel.deleteConversation(id: second)
        #expect(clips.clips() == [older])
        viewModel.markProblem()
        #expect(!viewModel.problemKeptSound)
        #expect(clips.clips() == [older])
        audio.push([0.5, 0.6])
        #expect(await eventually { viewModel.pipeline.recentAudioSamples == [0.5, 0.6] })
        viewModel.markProblem()
        #expect(viewModel.problemKeptSound)
    }

    @Test("marked sound the phone can't remove shows as a failed deletion and goes at the next sweep, and the words go even then", arguments: [false, true], [false, true])
    func blockedMarkedSoundIsRetried(deletingAll: Bool, unreadable: Bool) async throws {
        let files = FileManager.default
        let audio = FakeAudioCapturer()
        let engine = FakeEngine()
        let directory = files.temporaryDirectory.appendingPathComponent("ozen-vm-blocked-sound-\(UUID())")
        defer { try? files.removeItem(at: directory) }
        let clips = ProblemAudioStore(directory: directory.appendingPathComponent("clips"))
        let viewModel = LiveCaptionViewModel(
            settingsStore: temporaryStore(),
            pipeline: CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder()),
            historyStore: TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history")),
            journal: SessionJournal(fileURL: directory.appendingPathComponent("journal.log")),
            problemAudio: clips
        )
        await viewModel.finishLaunchHousekeeping()
        await viewModel.start()
        defer { viewModel.pipeline.stop() }
        audio.push([0.1, 0.2, 0.3])
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "First", isFinal: true, timestamp: Date().timeIntervalSince1970))
        #expect(await eventually { viewModel.pipeline.recentAudioSamples.count == 3 && viewModel.segments.count == 1 })
        viewModel.markProblem()
        viewModel.persistHistory(ended: false)
        let id = try #require(viewModel.savedConversationID(holdingLineAt: 0))
        let clip = try #require(clips.clips().first)
        let blocked = unreadable ? clips.directory : clip.deletingLastPathComponent()
        try files.setAttributes([.posixPermissions: unreadable ? 0 : 0o500], ofItemAtPath: blocked.path)
        func unblock() throws {
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: clips.directory.path)
            for name in try files.contentsOfDirectory(atPath: clips.directory.path) {
                try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: clips.directory.appendingPathComponent(name).path)
            }
        }
        defer { try? unblock() }

        if deletingAll {
            #expect(throws: (any Error).self) { try viewModel.deleteAllConversations() }
        } else {
            try await viewModel.deleteConversation(id: id)
        }
        #expect(viewModel.historyStore.listSummaries().isEmpty)
        #expect(!viewModel.isCurrentConversation(id))
        #expect(viewModel.historyStore.lastAutomaticExpiryFailed)

        try unblock()
        await viewModel.deleteExpiredHistory()
        #expect(try files.contentsOfDirectory(atPath: clips.directory.path).isEmpty)
        #expect(!viewModel.historyStore.lastAutomaticExpiryFailed)
    }

    @Test("a marked problem keeps no sound from before saving was switched off or on, or from before the captions were cleared")
    func markedSoundStartsWithItsConversation() async throws {
        let audio = FakeAudioCapturer()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-vm-sound-start-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let viewModel = LiveCaptionViewModel(
            settingsStore: temporaryStore(), pipeline: fakePipeline(audio: audio),
            problemAudio: ProblemAudioStore(directory: directory)
        )
        await viewModel.start()
        defer { viewModel.pipeline.stop() }
        audio.push([0.1, 0.2, 0.3])
        #expect(await eventually { viewModel.pipeline.recentAudioSamples.count == 3 })
        viewModel.saveHistory = false
        audio.push([0.4, 0.5])
        #expect(await eventually { viewModel.pipeline.recentAudioSamples == [0.4, 0.5] })
        viewModel.saveHistory = true
        viewModel.markProblem()
        #expect(!viewModel.problemKeptSound)
        audio.push([0.6])
        #expect(await eventually { viewModel.pipeline.recentAudioSamples == [0.6] })
        viewModel.clearTranscript()
        viewModel.markProblem()
        #expect(!viewModel.problemKeptSound)
        #expect(viewModel.problemAudio?.clips().isEmpty == true)
    }

    @Test("a failed journal rewrite keeps Delete All available and another try clears the marked lines")
    func failedJournalDeleteAll() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-journal-retry-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let history = TranscriptHistoryStore(directoryURL: folder.appendingPathComponent("history"))
        let url = folder.appendingPathComponent("journal.log")
        let blocked = SessionJournal(fileURL: url, flushAfter: 600) { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        let viewModel = LiveCaptionViewModel(
            settingsStore: temporaryStore(), pipeline: fakePipeline(), historyStore: history, journal: blocked
        )
        await viewModel.finishLaunchHousekeeping()
        let now = Date().timeIntervalSince1970
        let record = TranscriptSessionRecord(
            id: UUID(), startedAt: now, endedAt: now, engine: .whisperKit, modelVariant: nil, inputName: nil,
            segments: [SavedSegment(id: UUID(), text: "Before retry", speakerName: nil, speakerClusterID: nil, startTimestamp: now, isCommitted: true)]
        )
        _ = try history.save(record)
        blocked.append("  line (1): marked", at: now)
        #expect(throws: (any Error).self) { try viewModel.deleteAllConversations() }
        #expect(history.load(id: record.id) != nil)
        #expect(viewModel.hasMarkedCaptionLines)

        let retry = LiveCaptionViewModel(
            settingsStore: temporaryStore(), pipeline: fakePipeline(), historyStore: history, journal: SessionJournal(fileURL: url)
        )
        await retry.finishLaunchHousekeeping()
        try retry.deleteAllConversations()
        #expect(history.listSummaries().isEmpty)
        #expect(!retry.hasMarkedCaptionLines)
    }

    @Test("delete all also takes out the caption lines a marked problem kept, and leaves the rest of the journal")
    func deleteAllRemovesMarkedLines() async throws {
        let engine = FakeEngine()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-vm-problem-lines-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let journalURL = directory.appendingPathComponent("journal.log")
        let viewModel = LiveCaptionViewModel(
            settingsStore: temporaryStore(),
            pipeline: CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder()),
            journal: SessionJournal(fileURL: journalURL),
            problemAudio: ProblemAudioStore(directory: directory.appendingPathComponent("clips"))
        )
        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "תתקשרי לרופא מחר", isFinal: true, timestamp: Date().timeIntervalSince1970))
        #expect(await eventually { !viewModel.segments.isEmpty })
        viewModel.markProblem()
        #expect(SessionJournal(fileURL: journalURL).entries().contains { $0.text.contains("תתקשרי לרופא מחר") })

        try viewModel.deleteAllConversations()
        let kept = SessionJournal(fileURL: journalURL).entries().map(\.text)
        #expect(!kept.contains { $0.contains("תתקשרי לרופא מחר") })
        #expect(kept.contains { $0.hasPrefix("PROBLEM MARKED") })
    }

    @Test("with saving turned off later, the caption lines a marked problem kept can still be deleted, and only they go")
    func markedLinesDeletedWithNothingSaved() async throws {
        let engine = FakeEngine()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-vm-problem-unsaved-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let journalURL = directory.appendingPathComponent("journal.log")
        let viewModel = LiveCaptionViewModel(
            settingsStore: temporaryStore(),
            pipeline: CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder()),
            journal: SessionJournal(fileURL: journalURL),
            problemAudio: ProblemAudioStore(directory: directory.appendingPathComponent("clips"))
        )
        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "תתקשרי לרופא מחר", isFinal: true, timestamp: Date().timeIntervalSince1970))
        #expect(await eventually { !viewModel.segments.isEmpty })
        #expect(!viewModel.hasMarkedCaptionLines)
        viewModel.markProblem()
        #expect(viewModel.hasMarkedCaptionLines)
        viewModel.saveHistory = false

        viewModel.deleteMarkedCaptionLines()
        let kept = SessionJournal(fileURL: journalURL).entries().map(\.text)
        #expect(!kept.contains { $0.contains("תתקשרי לרופא מחר") })
        #expect(kept.contains { $0.hasPrefix("PROBLEM MARKED") })
        #expect(!viewModel.hasMarkedCaptionLines)
    }

    @Test("with saving conversations off, marking a problem keeps no caption line, as on Android")
    func markedProblemKeepsNoLinesWithSavingOff() async throws {
        let engine = FakeEngine()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-vm-problem-off-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let journalURL = directory.appendingPathComponent("journal.log")
        let viewModel = LiveCaptionViewModel(
            settingsStore: temporaryStore(),
            pipeline: CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder()),
            journal: SessionJournal(fileURL: journalURL),
            problemAudio: ProblemAudioStore(directory: directory.appendingPathComponent("clips"))
        )
        viewModel.saveHistory = false
        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "תתקשרי לרופא מחר", isFinal: true, timestamp: Date().timeIntervalSince1970))
        #expect(await eventually { !viewModel.segments.isEmpty })
        viewModel.markProblem(heldLine: viewModel.segments.last)

        let kept = SessionJournal(fileURL: journalURL).entries().map(\.text)
        #expect(!kept.contains { $0.contains("תתקשרי לרופא מחר") })
        #expect(kept.contains { $0.hasPrefix("PROBLEM MARKED") })
        #expect(!viewModel.hasMarkedCaptionLines)
        #expect(!viewModel.problemKeptCaptions)
        #expect(!viewModel.problemKeptSound)
    }

    @Test("start() drives the pipeline to listening")
    func startListens() async {
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline())
        await viewModel.start()

        #expect(viewModel.isListening)
        #expect(viewModel.availableInputs.count == 1)
        #expect(viewModel.selectedInput?.portType == .builtInMic)
    }

    @Test("the journal on disk gets the app's start, the steps to listening, and a marked problem; a second run of the app still reads them")
    func journal() async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ozen-journal-\(UUID())", isDirectory: true)
            .appendingPathComponent("journal.log")
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline(), journal: SessionJournal(fileURL: url))
        await viewModel.start()
        viewModel.markProblem()
        #expect(viewModel.problemMarkedAt != nil)

        let lines = SessionJournal(fileURL: url).entries().map(\.text)
        #expect(lines.first?.hasPrefix("APP STARTED: ") == true)
        #expect(lines.contains("listening"))
        #expect(lines.contains { $0.hasPrefix("microphone: ") })
        #expect(lines.contains { $0.hasPrefix("PROBLEM MARKED: engine whisperKit ") })
    }

    @Test("switching engines persists to the settings file and restarts the pipeline on the new engine")
    func settingEnginePersistsAndRestarts() async {
        let store = temporaryStore()
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: fakePipeline())
        await viewModel.start()

        await viewModel.setEngine(.appleSpeech)

        #expect(store.load().engine == .appleSpeech)
        #expect(viewModel.pipeline.activeEngineKind == .appleSpeech)
        #expect(viewModel.isListening)
        #expect(viewModel.stats.engineRestarts == 1)
    }

    @Test("a home-computer beam change reconnects once it settles, but not after the engine was switched away")
    func beamRestartSettles() async throws {
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline())
        await viewModel.start()
        await viewModel.setEngine(.homeServer)
        #expect(viewModel.stats.engineRestarts == 1)

        viewModel.homeServerBeam = 2
        try await Task.sleep(for: .seconds(LiveCaptionViewModel.beamSettleSeconds + 0.8))
        #expect(viewModel.stats.engineRestarts == 2)

        viewModel.homeServerBeam = 3
        await viewModel.setEngine(.appleSpeech)
        #expect(viewModel.stats.engineRestarts == 3)
        try await Task.sleep(for: .seconds(LiveCaptionViewModel.beamSettleSeconds + 0.8))
        #expect(viewModel.stats.engineRestarts == 3)
    }

    @Test("choosing a Whisper model persists, and only restarts when Whisper is the active engine")
    func modelChoice() async {
        let store = temporaryStore()
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: fakePipeline())
        await viewModel.start()

        await viewModel.setWhisperModel("small")
        #expect(store.load().whisperModelVariant == "small")
        #expect(viewModel.stats.engineRestarts == 1)

        await viewModel.setEngine(.appleSpeech)
        await viewModel.setWhisperModel(WhisperModelCatalog.recommendedVariant)
        #expect(viewModel.stats.engineRestarts == 2)
    }

    @Test("choosing another spoken language persists and restarts the captions on whichever engine runs; the same one does nothing")
    func spokenLanguageChoice() async {
        let store = temporaryStore()
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: fakePipeline())
        await viewModel.start()

        await viewModel.setSpokenLanguage(.hebrew)
        #expect(viewModel.stats.engineRestarts == 0)
        await viewModel.setSpokenLanguage(.english)
        #expect(store.load().languageCode == "en")
        #expect(viewModel.stats.engineRestarts == 1)
        #expect(viewModel.isListening)

        await viewModel.setEngine(.appleSpeech)
        await viewModel.setSpokenLanguage(.arabic)
        #expect(store.load().languageCode == "ar")
        #expect(viewModel.stats.engineRestarts == 3)
    }

    @Test("a new spoken language takes its recommended model along from the old one's, with one restart, and leaves a model she chose herself")
    func spokenLanguageTakesItsModel() async {
        let store = temporaryStore()
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: fakePipeline())
        await viewModel.start()

        await viewModel.setSpokenLanguage(.english)
        #expect(store.load().whisperModelVariant == WhisperModelCatalog.generalVariant)
        #expect(viewModel.stats.engineRestarts == 1)
        await viewModel.setSpokenLanguage(.hebrew)
        #expect(store.load().whisperModelVariant == WhisperModelCatalog.recommendedVariant)

        await viewModel.setWhisperModel("small")
        await viewModel.setSpokenLanguage(.russian)
        #expect(store.load().whisperModelVariant == "small")
    }

    @Test("a model picked by hand stays when the language changes after a restart, until an automatic pick replaces it")
    func handPickSurvivesRestart() async throws {
        let store = temporaryStore()
        var saved = AppSettings.default
        saved.languageCode = "en"
        saved.whisperModelVariant = "base"
        let slow = LivePassMeasurement(variant: "base", averageSeconds: InferenceCadence.baseSeconds * 1.5, passes: DeviceModelAdvisor.minimumMeasuredPasses)
        let check = DeviceModelCheck(deviceName: DeviceModelTable.currentDeviceName, supported: ["openai_whisper-base", "openai_whisper-small"], measurement: slow, checkedAt: 5)
        #expect(DeviceModelAdvisor.recommendedVariant(for: .arabic, on: check) == "small")
        saved.deviceModelCheck = check
        try store.save(saved)

        let first = LiveCaptionViewModel(settingsStore: store, pipeline: fakePipeline())
        #expect(first.settings.recommendedWhisperVariant == "base")
        await first.chooseModel("base")

        let restarted = LiveCaptionViewModel(settingsStore: store, pipeline: fakePipeline())
        await restarted.setSpokenLanguage(.arabic)
        #expect(store.load().whisperModelVariant == "base")

        await restarted.setSpokenLanguage(.english)
        await restarted.setWhisperModel("base")
        await restarted.setSpokenLanguage(.arabic)
        #expect(store.load().whisperModelVariant == "small")
    }

    @Test("the caption screen's model offer, taken, switches to the model recommended for the spoken language")
    func betterModelOfferFollowsTheLanguage() async {
        let store = temporaryStore()
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: fakePipeline())
        await viewModel.setWhisperModel("small")
        await viewModel.setSpokenLanguage(.english)

        let waits = await viewModel.acceptBetterModelOffer()
        #expect(!waits)
        #expect(store.load().whisperModelVariant == WhisperModelCatalog.generalVariant)
    }

    @Test("the model offer taken while captions listen asks first, and switches only after the yes")
    func betterModelOfferWhileListeningAsksFirst() async {
        let store = temporaryStore()
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: fakePipeline())
        await viewModel.start()
        await viewModel.setWhisperModel("small")
        await viewModel.setSpokenLanguage(.english)
        #expect(viewModel.isListening)

        let waits = await viewModel.acceptBetterModelOffer()
        #expect(waits)
        #expect(store.load().whisperModelVariant == "small")
        await viewModel.chooseModel(viewModel.settings.recommendedWhisperVariant)
        #expect(store.load().whisperModelVariant == WhisperModelCatalog.generalVariant)
    }

    @Test("a model another run left in the app's own model folder doesn't change the offer: while captions listen it still asks first")
    func modelOfferIgnoresTheAppsOwnModelFolder() async throws {
        let leftover = WhisperModelStore().folder(for: WhisperModelCatalog.generalVariant)
        let files = FileManager.default
        let aside = leftover.deletingLastPathComponent()
            .appendingPathComponent("\(leftover.lastPathComponent).aside-\(UUID().uuidString)", isDirectory: true)
        let hadModel = files.fileExists(atPath: leftover.path)
        if hadModel {
            try files.moveItem(at: leftover, to: aside)
        }
        defer {
            try? files.removeItem(at: leftover)
            if hadModel {
                try? files.moveItem(at: aside, to: leftover)
            }
        }
        for bundle in ModelFolderInspector.requiredBundles {
            let folder = leftover.appendingPathComponent(bundle, isDirectory: true)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: folder.appendingPathComponent("coremldata.bin"))
        }
        try ModelFolderInspector.markComplete(leftover)

        let store = temporaryStore()
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: fakePipeline())
        await viewModel.start()
        await viewModel.setWhisperModel("small")
        await viewModel.setSpokenLanguage(.english)
        #expect(viewModel.isListening)

        let waits = await viewModel.acceptBetterModelOffer()
        #expect(waits)
        #expect(store.load().whisperModelVariant == "small")
    }

    @Test("display preferences persist without touching the pipeline")
    func displayPersists() async {
        let store = temporaryStore()
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: fakePipeline())
        await viewModel.start()

        viewModel.display.fontSize = 44
        viewModel.display.theme = .highContrast
        viewModel.flushPendingSettingsSave()

        #expect(store.load().display.fontSize == 44)
        #expect(store.load().display.theme == .highContrast)
        #expect(viewModel.stats.engineRestarts == 0)
        #expect(viewModel.isListening)
    }

    @Test("until a caption size is chosen the captions and recordings follow the phone's text size; one moved to by hand stays exactly, and other display changes choose none")
    func captionSizeFollowsThePhoneUntilChosen() {
        let store = temporaryStore()
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: fakePipeline())
        viewModel.phoneBodySize = 53
        #expect(viewModel.display.fontSize == 64)
        #expect(LiveRecordingHost(viewModel: viewModel).captionSize == 64)
        viewModel.display.theme = .highContrast
        viewModel.phoneBodySize = 28
        #expect(viewModel.display.fontSize == 38)

        viewModel.display.fontSize = 40
        viewModel.phoneBodySize = 53
        #expect(viewModel.display.fontSize == 40)
        viewModel.phoneBodySize = 17
        #expect(viewModel.display.fontSize == 40)
        viewModel.flushPendingSettingsSave()
        #expect(store.load().display.fontSize == 40)
        #expect(store.load().display.fontSizeChosen)

        viewModel.display.fontSizeChosen = false
        viewModel.phoneBodySize = 53
        #expect(viewModel.display.fontSize == 64)
        viewModel.flushPendingSettingsSave()
        #expect(!store.load().display.fontSizeChosen)
        #expect(store.load().display.theme == .highContrast)
    }

    @Test("selecting a microphone remembers it for next launch")
    func micSelectionPersists() async {
        let store = temporaryStore()
        let audio = FakeAudioCapturer()
        audio.availableInputs.append(AudioInputDescriptor(uid: "lav", portName: "USB Lavalier", portType: .usb))
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: fakePipeline(audio: audio))
        await viewModel.start()

        viewModel.selectInput(uid: "lav")

        #expect(viewModel.selectedInputUID == "lav")
        #expect(store.load().preferredInputUID == "lav")
    }

    @Test("saved speaker profiles are enrolled into the pipeline on launch")
    func profilesEnrolledOnLaunch() throws {
        let store = temporaryStore()
        var settings = AppSettings.default
        settings.speakerProfiles = [SpeakerProfile(name: "דנה", embedding: [1, 0, 0])]
        try store.save(settings)

        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: fakePipeline())

        #expect(viewModel.pipeline.speakerClusters.map(\.name) == ["דנה"])
    }

    @Test("enrolling from samples saves a profile; too little audio saves nothing")
    func enrollFromSamples() {
        let store = temporaryStore()
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: fakePipeline())

        #expect(!viewModel.enroll(name: "ריק", samples: []))
        #expect(viewModel.enroll(name: "סבתא", samples: [Float](repeating: 0.5, count: 96_000)))
        #expect(store.load().speakerProfiles.map(\.name) == ["סבתא"])

        viewModel.removeProfile(id: viewModel.settings.speakerProfiles[0].id)
        #expect(store.load().speakerProfiles.isEmpty)
    }

    @Test("A saved speaker can be added from an Ogg Opus voice note")
    func enrollFromOpusVoiceNote() async throws {
        let url = try SpeakerFixtureLoading.url(named: "voice-note.opus")
        let store = temporaryStore()
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: fakePipeline())

        let result = await viewModel.enroll(recordings: [url])

        #expect(result.unusable.isEmpty)
        #expect(result.added == ["voice-note": 1])
        #expect(store.load().speakerProfiles.map(\.name) == ["voice-note"])
    }

    @Test("recordings opened from Files become one voice print each, under the name in the file name")
    func enrollFromRecordings() async {
        let store = temporaryStore()
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: fakePipeline())
        let files = ["סבתא 1.m4a", "סבתא 2.m4a", "Aba.m4a", "12.m4a", "broken.m4a", "silent.m4a"]
            .map { URL(fileURLWithPath: "/tmp/\($0)") }

        let result = await viewModel.enroll(recordings: files) { url in
            switch url.lastPathComponent {
            case "broken.m4a": nil
            case "silent.m4a": []
            default: [Float](repeating: 0.5, count: 96_000)
            }
        }

        #expect(result.added == ["סבתא": 2, "Aba": 1])
        #expect(result.unusable == ["12.m4a", "broken.m4a", "silent.m4a"])
        #expect(store.load().speakerProfiles.map(\.name) == ["סבתא", "סבתא", "Aba"])
        #expect(viewModel.pipeline.speakerClusters.filter { $0.name == "סבתא" }.count == 2)
    }

    @Test("a voice recording stopped midway saves no profile, however much was heard")
    func enrollStoppedMidway() async {
        let store = temporaryStore()
        let audio = FakeAudioCapturer()
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: fakePipeline(audio: audio))
        var heard = 0.0
        let recording = Task { @MainActor in
            await viewModel.enroll(name: "סבתא", seconds: 30) { heard = $0 }
        }
        #expect(await eventually { audio.calls.contains("startCapture") })
        audio.push([Float](repeating: 0.5, count: 96_000))
        #expect(await eventually { heard > 0 })

        recording.cancel()
        #expect(await recording.value == false)
        #expect(viewModel.settings.speakerProfiles.isEmpty)
        #expect(store.load().speakerProfiles.isEmpty)
    }

    @Test("A microphone that stops early leaves no saved voice even after enough speech for a voiceprint", .timeLimit(.minutes(2)))
    func enrollStreamEndsEarly() async throws {
        let store = temporaryStore()
        let audio = FakeAudioCapturer()
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: fakePipeline(audio: audio))
        let samples = [Float](repeating: 0.5, count: 96_000)
        try #require(viewModel.pipeline.embedding(forEnrollmentSamples: samples) != nil)
        var heard = 0.0
        let recording = Task { @MainActor in
            await viewModel.enroll(name: "Reader", seconds: 30) { heard = $0 }
        }
        defer { recording.cancel() }
        try #require(await eventually { audio.isCapturing })
        audio.push(samples)
        try #require(await eventually { heard > 0 })
        #expect(heard == 0.2)
        audio.stopCapture()

        #expect(await recording.value == false)
        #expect(!recording.isCancelled)
        #expect(viewModel.settings.speakerProfiles.isEmpty)
        #expect(store.load().speakerProfiles.isEmpty)
    }

    @Test("a voice recording closed while its voiceprint is being made, all of it heard, is still saved", .timeLimit(.minutes(1)))
    func enrollClosedWhileSaving() async {
        let store = temporaryStore()
        let audio = FakeAudioCapturer()
        let embedder = GatedEmbedder()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { settings in FakeEngine(kind: settings.engine) }, embedder: embedder)
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline)
        var heard = 0.0
        let recording = Task { @MainActor in
            await viewModel.enroll(name: "סבתא", seconds: 6) { heard = $0 }
        }
        #expect(await eventually { audio.calls.contains("startCapture") })
        audio.push([Float](repeating: 0.5, count: 96_000))
        #expect(await eventually { heard == 1 && embedder.callsStarted == 1 })

        recording.cancel()
        // Four speech windows, then the length check that saving the print
        // makes on the main actor: held at the gate, it would hang the test.
        for _ in 0..<5 { embedder.release() }
        #expect(await recording.value)
        #expect(viewModel.settings.speakerProfiles.map(\.name) == ["סבתא"])
        #expect(store.load().speakerProfiles.map(\.name) == ["סבתא"])
    }

    @Test("pause and resume round-trip through the pipeline")
    func pauseResume() async {
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline())
        await viewModel.start()

        await viewModel.togglePause()
        #expect(viewModel.phase == .paused)
        await viewModel.togglePause()
        #expect(viewModel.isListening)
    }

    @Test("a quick phrase that was deleted comes back in its place with Undo, and adding another one forgets the chance")
    func deletedQuickPhraseComesBack() {
        let viewModel = LiveCaptionViewModel(settingsStore: temporaryStore(), pipeline: fakePipeline())
        viewModel.addQuickPhrase("Please write it down")
        let before = viewModel.quickPhrases
        viewModel.removeQuickPhrases(at: [1])
        #expect(viewModel.quickPhrases == before.enumerated().filter { $0.offset != 1 }.map(\.element))
        viewModel.undoRemovedQuickPhrases()
        #expect(viewModel.quickPhrases == before)
        #expect(viewModel.removedQuickPhrases.isEmpty)

        viewModel.removeQuickPhrases(at: [0])
        viewModel.addQuickPhrase("Another one")
        #expect(viewModel.removedQuickPhrases.isEmpty)
    }
}

@Suite("LiveCaptionViewModel alerts and history")
@MainActor
struct LiveCaptionViewModelAlertTests {
    private func temporaryURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ozen-\(name)-\(UUID())")
    }

    @Test("keyword alerts round-trip through settings and reach the pipeline without a restart; adding a listed word switches it back on")
    func keywordAlertsCRUD() async throws {
        let store = SettingsStore(fileURL: temporaryURL("vm").appendingPathExtension("json"))
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline)
        await viewModel.start()

        viewModel.addKeywordAlert(phrase: " סבתא ")
        viewModel.addKeywordAlert(phrase: "סבתא")   // duplicate, ignored
        try #require(viewModel.keywordAlerts.count == 1)
        #expect(store.load().keywordAlerts.first?.phrase == "סבתא")
        #expect(viewModel.stats.engineRestarts == 0)

        engine.emit(TranscriptToken(utteranceID: UUID(), text: "שלום לסבתא", isFinal: false, timestamp: 1))
        await eventually { !viewModel.keywordHits.isEmpty }
        #expect(viewModel.keywordHits.count == 1)

        let id = viewModel.keywordAlerts[0].id
        viewModel.setKeywordAlert(id: id, enabled: false)
        #expect(store.load().keywordAlerts.first?.isEnabled == false)
        #expect(viewModel.listedKeywordAlert(matching: "סבתא!")?.id == id)
        #expect(viewModel.listedKeywordAlert(matching: "סבא") == nil)
        viewModel.addKeywordAlert(phrase: "סבתא")
        #expect(viewModel.keywordAlerts.count == 1)
        #expect(store.load().keywordAlerts.first?.isEnabled == true)
        viewModel.removeKeywordAlert(id: id)
        #expect(store.load().keywordAlerts.isEmpty)
    }

    @Test("an alert word of punctuation alone is refused, so it is never listed, twice or at all")
    func punctuationAloneIsNotListed() {
        let store = SettingsStore(fileURL: temporaryURL("vm").appendingPathExtension("json"))
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline)

        viewModel.addKeywordAlert(phrase: "!!")
        viewModel.addKeywordAlert(phrase: "!!")
        viewModel.addKeywordAlert(phrase: " ?! ")
        #expect(viewModel.keywordAlerts.isEmpty)
        viewModel.addKeywordAlert(phrase: "Dana!")
        #expect(viewModel.keywordAlerts.map(\.phrase) == ["Dana!"])
    }

    @Test("a keyword hit resolves who said it, but only while speaker names are shown")
    func keywordHitSpeakerName() async throws {
        let store = SettingsStore(fileURL: temporaryURL("vm").appendingPathExtension("json"))
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline)
        await viewModel.start()
        viewModel.addKeywordAlert(phrase: "סבתא")

        audio.push([Float](repeating: 0.5, count: 24_000))
        await eventually { pipeline.speakerClusters.count == 1 }
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "שלום לסבתא", isFinal: true, timestamp: 1))
        await eventually { !viewModel.keywordHits.isEmpty }
        let hit = try #require(viewModel.keywordHits.first)

        #expect(viewModel.speakerName(for: hit) != nil)

        viewModel.display.showSpeakerNames = false
        #expect(viewModel.speakerName(for: hit) == nil)
        viewModel.display.showSpeakerNames = true

        let unknownHit = KeywordHit(segmentID: UUID(), match: hit.match, timestamp: hit.timestamp)
        #expect(viewModel.speakerName(for: unknownHit) == nil)
    }

    @Test("sound preferences persist and unsupported sounds are reported as such")
    func soundPreferences() {
        let store = SettingsStore(fileURL: temporaryURL("vm").appendingPathExtension("json"))
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, knownSoundIdentifiers: ["door_bell"])

        viewModel.setSoundEvent("dog_bark", muted: true)
        viewModel.soundAlertPreferences.minimumImportance = .high
        #expect(store.load().soundAlerts.mutedIdentifiers == ["dog_bark"])
        #expect(store.load().soundAlerts.minimumImportance == .high)
        #expect(pipeline.soundPolicy.preferences.mutedIdentifiers == ["dog_bark"])
        #expect(viewModel.isSoundEventSupported("door_bell"))
        #expect(!viewModel.isSoundEventSupported("knock"))
    }

    @Test("a conversation is saved to history when listening stops, and clearing starts a new session")
    func historySaved() async {
        let store = SettingsStore(fileURL: temporaryURL("vm").appendingPathExtension("json"))
        let history = TranscriptHistoryStore(directoryURL: temporaryURL("history"))
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history)
        await viewModel.start()

        engine.emit(TranscriptToken(utteranceID: UUID(), text: "בוקר טוב", isFinal: true, timestamp: 1))
        await eventually { !viewModel.segments.isEmpty }

        await viewModel.togglePause()
        let sessions = history.listSummaries()
        #expect(sessions.count == 1)
        #expect(sessions.first?.preview == "בוקר טוב")
        #expect(sessions.first?.endedAt != nil)

        await viewModel.togglePause()
        viewModel.clearTranscript()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "ערב טוב", isFinal: true, timestamp: 2))
        await eventually { !viewModel.segments.isEmpty }
        viewModel.persistHistory(ended: true)
        #expect(history.listSummaries().count == 2)
    }

    @Test("a stopped conversation keeps its end when it is saved again: going to the background, a new name")
    func stoppedConversationKeepsItsEnd() async throws {
        let store = SettingsStore(fileURL: temporaryURL("vm").appendingPathExtension("json"))
        let history = TranscriptHistoryStore(directoryURL: temporaryURL("history"))
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history)
        await viewModel.start()
        let now = Date().timeIntervalSince1970
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "בוקר טוב", isFinal: true, timestamp: now))
        await eventually { !viewModel.segments.isEmpty }

        await viewModel.togglePause()
        let stopped = try #require(history.listSummaries().first)
        let end = try #require(stopped.endedAt)

        viewModel.persistHistory(ended: false)
        #expect(history.listSummaries().first { $0.id == stopped.id }?.endedAt == end)
        viewModel.renameConversation(id: stopped.id, title: "Morning")
        #expect(history.listSummaries().first { $0.id == stopped.id }?.endedAt == end)
        #expect(history.listSummaries().first { $0.id == stopped.id }?.title == "Morning")

        await viewModel.togglePause()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "ערב טוב", isFinal: true, timestamp: now + 1))
        await eventually { viewModel.segments.contains { $0.text.contains("ערב טוב") } }
        viewModel.persistHistory(ended: false)
        #expect(history.listSummaries().first { $0.id == stopped.id }?.endedAt == nil)
    }

    @Test("a stopped conversation cleared later keeps its end; stopped again after more talk it gets the new end")
    func stoppedConversationEndSurvivesClearAndMovesOnRestop() async throws {
        let store = SettingsStore(fileURL: temporaryURL("vm").appendingPathExtension("json"))
        let history = TranscriptHistoryStore(directoryURL: temporaryURL("history"))
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history)
        await viewModel.start()
        let now = Date().timeIntervalSince1970
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "בוקר טוב", isFinal: true, timestamp: now))
        await eventually { !viewModel.segments.isEmpty }
        await viewModel.togglePause()
        let first = try #require(history.listSummaries().first)
        let firstEnd = try #require(first.endedAt)

        await viewModel.togglePause()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "ערב טוב", isFinal: true, timestamp: now + 1))
        await eventually { viewModel.segments.contains { $0.text.contains("ערב טוב") } }
        await viewModel.togglePause()
        let secondEnd = try #require(history.listSummaries().first { $0.id == first.id }?.endedAt)
        #expect(secondEnd > firstEnd)

        try await Task.sleep(for: .milliseconds(20))
        viewModel.clearTranscript()
        #expect(history.listSummaries().first { $0.id == first.id }?.endedAt == secondEnd)
    }

    @Test("during a phone call captions are not running, though the phase still says listening")
    func callMeansCaptionsAreNotRunning() async {
        let store = SettingsStore(fileURL: temporaryURL("vm").appendingPathExtension("json"))
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: TranscriptHistoryStore(directoryURL: temporaryURL("history")))
        await viewModel.start()
        #expect(viewModel.captionsAreRunning)
        viewModel.systemInterruptionChanged(began: true)
        #expect(viewModel.phase.isListening)
        #expect(!viewModel.captionsAreRunning)
        #expect(!MicrophoneDropNotice.detail(listening: viewModel.captionsAreRunning).contains("ממשיכות"))
    }

    @Test("a low-memory warning saves what was said since the last autosave, before iOS may end the app")
    func memoryWarningSaves() async {
        let store = SettingsStore(fileURL: temporaryURL("vm").appendingPathExtension("json"))
        let history = TranscriptHistoryStore(directoryURL: temporaryURL("history"))
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history)
        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "הכדור בבוקר", isFinal: true, timestamp: Date().timeIntervalSince1970))
        await eventually { !viewModel.segments.isEmpty }
        #expect(history.listSummaries().isEmpty)

        viewModel.handleMemoryWarning(footprintBytes: nil)
        #expect(history.listSummaries().first?.preview == "הכדור בבוקר")
        #expect(viewModel.phase.isListening)
    }

    @Test("a line starred from history sticks, whether its conversation is still on screen or long gone")
    func starFromHistory() async throws {
        let store = SettingsStore(fileURL: temporaryURL("vm").appendingPathExtension("json"))
        let history = TranscriptHistoryStore(directoryURL: temporaryURL("history"))
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history)
        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "בוקר טוב", isFinal: true, timestamp: 1))
        await eventually { !viewModel.segments.isEmpty }
        viewModel.persistHistory(ended: true)
        let first = try #require(history.listSummaries().first)
        let firstLine = try #require(history.load(id: first.id)?.segments.first)
        viewModel.clearTranscript()

        viewModel.toggleStarInHistory(sessionID: first.id, segmentID: firstLine.id)
        #expect(history.load(id: first.id)?.segments.first?.isStarred == true)

        engine.emit(TranscriptToken(utteranceID: UUID(), text: "ערב טוב", isFinal: true, timestamp: 2))
        await eventually { !viewModel.segments.isEmpty }
        viewModel.persistHistory(ended: false)
        viewModel.waitForHistorySaves()
        let second = try #require(history.listSummaries().first { $0.id != first.id })
        let secondLine = try #require(viewModel.segments.last)
        viewModel.toggleStarInHistory(sessionID: second.id, segmentID: secondLine.id)
        #expect(viewModel.starredSegmentIDs.contains(secondLine.id))
        #expect(history.load(id: second.id)?.segments.last?.isStarred == true, "the opened conversation reads its file straight back")
        viewModel.persistHistory(ended: true)
        viewModel.waitForHistorySaves()
        #expect(history.load(id: second.id)?.segments.last?.isStarred == true)
        #expect(history.load(id: first.id)?.segments.first?.isStarred == true)
    }

    @Test("with saving turned off, a star on a line of a conversation saved before still reaches its file")
    func starWithSavingOff() async throws {
        let store = SettingsStore(fileURL: temporaryURL("vm").appendingPathExtension("json"))
        let history = TranscriptHistoryStore(directoryURL: temporaryURL("history"))
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history)
        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "בוקר טוב", isFinal: true, timestamp: 1))
        await eventually { !viewModel.segments.isEmpty }
        viewModel.saveHistory = false
        let saved = try #require(history.listSummaries().first)
        let line = try #require(viewModel.segments.first)

        viewModel.toggleStarInHistory(sessionID: saved.id, segmentID: line.id)
        #expect(history.load(id: saved.id)?.segments.first?.isStarred == true)
        #expect(viewModel.starredSegmentIDs.contains(line.id))
        viewModel.toggleStarInHistory(sessionID: saved.id, segmentID: line.id)
        #expect(history.load(id: saved.id)?.segments.first?.isStarred == false)
        #expect(!viewModel.starredSegmentIDs.contains(line.id))
    }

    @Test("an autosave still being written never lands on top of the final save")
    func autosaveThenFinalSave() async {
        let store = SettingsStore(fileURL: temporaryURL("vm").appendingPathExtension("json"))
        let history = TranscriptHistoryStore(directoryURL: temporaryURL("history"))
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history)
        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "שלום", isFinal: true, timestamp: 1))
        await eventually { !viewModel.segments.isEmpty }

        viewModel.persistHistory(ended: false, inBackground: true)
        viewModel.persistHistory(ended: true)

        let sessions = history.listSummaries()
        #expect(sessions.count == 1)
        #expect(sessions.first?.endedAt != nil)
    }

    // A long day's conversation was made into its record on the main actor
    // at every twenty-second autosave, and the captions stuttered on a
    // slower phone. The autosave now only reads what the record is made of
    // and leaves the making to the writer's queue, so it takes a small part
    // of the time making that record takes.
    @Test("an autosave of a long conversation leaves making its record to the writer, not the caption screen")
    func autosaveMakesTheRecordOffTheMainActor() async {
        let store = SettingsStore(fileURL: temporaryURL("vm").appendingPathExtension("json"))
        let history = TranscriptHistoryStore(directoryURL: temporaryURL("history"))
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history)
        await viewModel.start()
        let count = 2_000
        let now = Date().timeIntervalSince1970
        for line in 0..<count {
            let text = "take three pills every morning with a glass of water, line \(line)"
            engine.emit(TranscriptToken(utteranceID: UUID(), text: text, isFinal: true, timestamp: now - 60 + Double(line) / 100))
        }
        #expect(await eventually(within: .seconds(120)) { viewModel.segments.count == count })

        let clock = ContinuousClock()
        var autosave = Duration.seconds(60)
        var making = Duration.seconds(60)
        for _ in 0..<5 {
            autosave = min(autosave, clock.measure { viewModel.persistHistory(ended: false, inBackground: true) })
            viewModel.waitForHistorySaves()
            let lines = viewModel.segments
            making = min(making, clock.measure {
                _ = TranscriptSessionRecord.make(
                    from: lines, speakerName: { viewModel.displayName(for: $0) }, id: UUID(),
                    startedAt: now, endedAt: nil, engine: .whisperKit, modelVariant: nil, inputName: nil
                )
            })
        }
        #expect(autosave * 4 < making, "the autosave took \(autosave) on the main actor; making its record takes \(making)")
        #expect(history.listSummaries().map(\.segmentCount) == [count])
    }

    @Test("history is not written when saving is switched off")
    func historyOff() async {
        let store = SettingsStore(fileURL: temporaryURL("vm").appendingPathExtension("json"))
        let history = TranscriptHistoryStore(directoryURL: temporaryURL("history"))
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history)
        viewModel.saveHistory = false
        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "לא לשמור", isFinal: true, timestamp: 1))
        try? await Task.sleep(for: .milliseconds(50))
        await viewModel.togglePause()

        #expect(history.listSummaries().isEmpty)
    }

    @Test("lines said while saving was off stay out of every saved conversation after it is switched back on")
    func offStretchNeverSaved() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-save-off-\(UUID())", isDirectory: true)
        let history = TranscriptHistoryStore(directoryURL: directory)
        let store = SettingsStore(fileURL: directory.appendingPathExtension("json"))
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history)
        await viewModel.start()
        let now = Date().timeIntervalSince1970

        engine.emit(TranscriptToken(utteranceID: UUID(), text: "מה שלום כולם", isFinal: true, timestamp: now - 20))
        await eventually { viewModel.segments.count >= 1 }
        viewModel.saveHistory = false
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "זה סוד בינינו", isFinal: true, timestamp: now - 10))
        await eventually { viewModel.segments.count >= 2 }
        viewModel.saveHistory = true
        viewModel.toggleStar(viewModel.segments[1])
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "נתראה מחר בבוקר", isFinal: true, timestamp: now))
        await eventually { viewModel.segments.count >= 3 }
        viewModel.persistHistory(ended: true)

        let saved = history.listSummaries().compactMap { history.load(id: $0.id) }.flatMap(\.segments).map(\.text)
        #expect(saved.contains("מה שלום כולם"))
        #expect(saved.contains("נתראה מחר בבוקר"))
        #expect(!saved.contains("זה סוד בינינו"))
        #expect(viewModel.savedConversationID(holdingLineAt: 1) == nil)
    }
}

@Suite("LiveCaptionViewModel vocabulary")
@MainActor
struct LiveCaptionViewModelVocabularyTests {
    private func makeViewModel() throws -> (LiveCaptionViewModel, FakeEngine, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder()
        )
        let store = SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
        let viewModel = LiveCaptionViewModel(
            settingsStore: store,
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: dir.appendingPathComponent("history", isDirectory: true))
        )
        return (viewModel, engine, dir.appendingPathComponent("settings.json"))
    }

    @Test("adding a name cleans it, persists it, and hands it to the running engine")
    func addTerm() async throws {
        let (viewModel, engine, file) = try makeViewModel()
        await viewModel.start()
        viewModel.addVocabularyTerm("  רותי ")
        viewModel.addVocabularyTerm("רותי")
        #expect(viewModel.vocabulary == ["רותי"])
        let saved = SettingsStore(fileURL: file).load()
        #expect(saved.vocabulary == ["רותי"])
        await eventually { engine.vocabularySeen.last == ["רותי"] }
        #expect(engine.vocabularySeen.last == ["רותי"])
    }

    @Test("a word just added goes to the top, where a long list is never cut")
    func newTermFirst() throws {
        let (viewModel, _, _) = try makeViewModel()
        viewModel.addVocabularyTerm("אבי")
        viewModel.addVocabularyTerm("רותי")
        #expect(viewModel.vocabulary == ["רותי", "אבי"])
    }

    @Test("a word fix whose heard side has no letter or digit is refused, as on Android: it could never match")
    func wordFixWithNoHeardLetterIsRefused() throws {
        let (viewModel, _, _) = try makeViewModel()
        viewModel.addWordFix(WordFix(heard: "...", written: "Avi"))
        #expect(viewModel.wordFixes.isEmpty)
        viewModel.addWordFix(WordFix(heard: "aval", written: "Avi"))
        #expect(viewModel.wordFixes == [WordFix(heard: "aval", written: "Avi")])
    }

    @Test("speaker profile names can be added in one go, without duplicating names already listed")
    func addSpeakers() throws {
        let (viewModel, _, _) = try makeViewModel()
        viewModel.addVocabularyTerm("אבי")
        // FakeEmbedder keys the voice off the first sample, so two
        // different leading values enroll two different people.
        #expect(viewModel.enroll(name: "אבי", samples: [Float](repeating: 0.2, count: 96_000)))
        #expect(viewModel.enroll(name: "רותי", samples: [Float](repeating: 0.7, count: 96_000)))
        viewModel.addSpeakerNamesToVocabulary()
        #expect(viewModel.vocabulary == ["אבי", "רותי"])
    }
}

@Suite("LiveCaptionViewModel onboarding and app actions")
@MainActor
struct LiveCaptionViewModelOnboardingTests {
    private func makeViewModel() -> (LiveCaptionViewModel, URL) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-onboarding-\(UUID()).json")
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in FakeEngine(kind: settings.engine) },
            embedder: FakeEmbedder()
        )
        return (LiveCaptionViewModel(settingsStore: SettingsStore(fileURL: file), pipeline: pipeline), file)
    }

    @Test("The walkthrough follows text size changes before the caption screen opens")
    func walkthroughTracksDynamicType() async throws {
        let (viewModel, _) = makeViewModel()
        viewModel.phoneBodySize = 53
        let walkthrough = OnboardingView(viewModel: viewModel)
        let host = UIHostingController(rootView: walkthrough.environment(\.dynamicTypeSize, .large))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 812))
        let wasAwake = UIApplication.shared.isIdleTimerDisabled
        defer {
            window.isHidden = true
            window.rootViewController = nil
            UIApplication.shared.isIdleTimerDisabled = wasAwake
        }
        window.rootViewController = host
        window.isHidden = false
        try #require(await eventually { viewModel.display.fontSize == DisplayPreferences.usualFontSize })

        host.rootView = walkthrough.environment(\.dynamicTypeSize, .accessibility5)
        try #require(await eventually { viewModel.display.fontSize == DisplayPreferences.maximumFontSize })
        #expect(!viewModel.display.fontSizeChosen)

        viewModel.display.fontSize = 40
        host.rootView = walkthrough.environment(\.dynamicTypeSize, .large)
        try #require(await eventually { viewModel.phoneBodySize == 17 })
        #expect(viewModel.display.fontSize == 40)
    }

    @Test("a fresh install shows onboarding; finishing it is remembered on disk")
    func onboardingPersists() {
        let (viewModel, file) = makeViewModel()
        #expect(viewModel.hasCompletedOnboarding == false)
        viewModel.completeOnboarding()
        #expect(viewModel.hasCompletedOnboarding)
        #expect(SettingsStore(fileURL: file).load().hasCompletedOnboarding)
        viewModel.showOnboardingAgain()
        #expect(SettingsStore(fileURL: file).load().hasCompletedOnboarding == false)
    }

    @Test("the walkthrough counts as run before once it checked the phone, also after the app is opened again")
    func walkthroughRanBefore() async {
        let (viewModel, file) = makeViewModel()
        #expect(!viewModel.walkthroughRanBefore)
        await viewModel.checkPhoneIfNeverChecked()
        viewModel.completeOnboarding()
        viewModel.showOnboardingAgain()
        #expect(viewModel.walkthroughRanBefore)
        #expect(SettingsStore(fileURL: file).load().deviceModelCheck != nil)
    }

    @Test("a check restored from another phone is ignored: the phone is tested, and the walkthrough has not run here")
    func checkFromAnotherPhoneIsRetested() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-onboarding-\(UUID()).json")
        let store = SettingsStore(fileURL: file)
        var restored = AppSettings.default
        restored.deviceModelCheck = DeviceModelCheck(deviceName: "another phone", supported: ["openai_whisper-base"], checkedAt: 5)
        try store.save(restored)
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in FakeEngine(kind: settings.engine) },
            embedder: FakeEmbedder()
        )
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline)
        #expect(viewModel.settings.deviceModelCheck == nil)
        #expect(!viewModel.walkthroughRanBefore)
        await viewModel.checkPhoneIfNeverChecked()
        #expect(viewModel.settings.deviceModelCheck?.deviceName == DeviceModelTable.currentDeviceName)
        #expect(viewModel.walkthroughRanBefore)
    }

    @Test("skipping the walkthrough checks the phone and settles on the model recommended for it")
    func skipChecksPhone() async {
        let (viewModel, _) = makeViewModel()
        #expect(viewModel.settings.deviceModelCheck == nil)
        await viewModel.checkPhoneIfNeverChecked()
        viewModel.completeOnboarding()
        #expect(viewModel.hasCompletedOnboarding)
        #expect(viewModel.settings.deviceModelCheck != nil)
        #expect(viewModel.settings.whisperModelVariant == viewModel.settings.recommendedWhisperVariant)
    }

    @Test("skipping the walkthrough keeps a model the person picked")
    func skipKeepsPickedModel() async {
        let (viewModel, _) = makeViewModel()
        await viewModel.setWhisperModel("small")
        await viewModel.checkPhoneIfNeverChecked()
        viewModel.completeOnboarding()
        #expect(viewModel.settings.deviceModelCheck != nil)
        #expect(viewModel.settings.whisperModelVariant == "small")
    }

    @Test("the walkthrough shown again from Settings ends by starting captions, as it says, like the first time")
    func walkthroughAgainStartsCaptions() {
        let (viewModel, _) = makeViewModel()
        #expect(viewModel.takeFirstAppearance())
        viewModel.completeOnboarding()
        viewModel.showOnboardingAgain()
        viewModel.completeOnboarding()
        #expect(viewModel.takeFirstAppearance())
        #expect(viewModel.takeFirstAppearance() == false)
    }

    @Test("Done after denying the microphone opens captions without auto-starting")
    func deniedWalkthroughWaitsForStart() {
        let (viewModel, _) = makeViewModel()
        viewModel.completeOnboarding(microphoneDenied: true)
        #expect(viewModel.hasCompletedOnboarding)
        #expect(!viewModel.takeFirstAppearance())
        viewModel.showOnboardingAgain()
        viewModel.completeOnboarding()
        #expect(viewModel.takeFirstAppearance())
    }

    @Test("a Siri start / stop drives the pipeline like the buttons do")
    func appActions() async {
        let (viewModel, _) = makeViewModel()
        #expect(!viewModel.captionsAskedToFront)
        await viewModel.perform(.startCaptions)
        #expect(viewModel.phase.isListening)
        #expect(viewModel.captionsAskedToFront)
        viewModel.captionsAskedToFront = false
        // Starting again while listening is a no-op, not a restart, but
        // still brings the captions to the front.
        await viewModel.perform(.startCaptions)
        #expect(viewModel.phase.isListening)
        #expect(viewModel.captionsAskedToFront)
        await viewModel.perform(.stopCaptions)
        #expect(viewModel.phase == .idle)
        // Without a synthesizer wired in, "say" is harmless.
        await viewModel.perform(.speak("שלום"))
        #expect(viewModel.phase == .idle)
    }

    @Test("the pending-action mailbox hands every action over exactly once, oldest first")
    func mailbox() {
        let box = PendingAppAction.shared
        _ = box.takeAll()
        let before = box.serial
        box.post(.stopCaptions)
        box.post(.speak("יוצאת עכשיו"))
        #expect(box.serial == before + 2)
        #expect(box.takeAll() == [.stopCaptions, .speak("יוצאת עכשיו")])
        #expect(box.takeAll().isEmpty)
    }
}

@Suite("LiveCaptionViewModel speaking over captions")
@MainActor
struct LiveCaptionViewModelSpeechTests {
    private func makeViewModel(audio: FakeAudioCapturer = FakeAudioCapturer()) -> (LiveCaptionViewModel, FakeSynthesizer) {
        let synthesizer = FakeSynthesizer()
        let pipeline = CaptionPipeline(
            audio: audio,
            engineFactory: { settings in FakeEngine(kind: settings.engine) },
            embedder: FakeEmbedder()
        )
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-speech-\(UUID()).json"))
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, synthesizer: synthesizer)
        return (viewModel, synthesizer)
    }

    @Test("captions pause while the phone talks and come back by themselves afterwards")
    func roundTrip() async {
        let (viewModel, synthesizer) = makeViewModel()
        await viewModel.start()
        #expect(viewModel.phase.isListening)
        viewModel.speak("כן")
        #expect(viewModel.phase == .paused)
        #expect(viewModel.captionsHeldForSpeech)
        synthesizer.startNext()
        synthesizer.finishCurrent()
        await eventually { viewModel.phase.isListening }
        #expect(viewModel.phase.isListening)
        #expect(viewModel.captionsHeldForSpeech == false)
    }

    private func makeCountingViewModel() -> (LiveCaptionViewModel, FakeSynthesizer, BuiltEngines) {
        let built = BuiltEngines()
        let synthesizer = FakeSynthesizer()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                let engine = FakeEngine(kind: settings.engine)
                built.add(engine)
                return engine
            },
            embedder: FakeEmbedder()
        )
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-speech-memory-\(UUID())")
        let store = SettingsStore(fileURL: folder.appendingPathComponent("settings.json"))
        let history = TranscriptHistoryStore(directoryURL: folder.appendingPathComponent("history"))
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history, synthesizer: synthesizer)
        return (viewModel, synthesizer, built)
    }

    @Test("a low-memory warning while the phone says a reply keeps the speech model, so captions come back without loading it again")
    func memoryWarningWhileSpeakingKeepsModel() async {
        let (viewModel, synthesizer, built) = makeCountingViewModel()
        await viewModel.start()
        viewModel.speak("כן")
        synthesizer.startNext()
        #expect(viewModel.captionsHeldForSpeech)

        viewModel.handleMemoryWarning(footprintBytes: nil)
        synthesizer.finishCurrent()
        await eventually { viewModel.phase.isListening }
        #expect(viewModel.phase.isListening)
        #expect(built.count == 1)
    }

    @Test("a low-memory warning during a call that cut a reply short lets the model go, as in any long pause")
    func memoryWarningDuringCallAfterReplyReleasesModel() async {
        let (viewModel, synthesizer, built) = makeCountingViewModel()
        await viewModel.start()
        viewModel.speak("כן")
        synthesizer.startNext()
        viewModel.systemInterruptionChanged(began: true)
        #expect(viewModel.phase == .paused)

        viewModel.handleMemoryWarning(footprintBytes: nil)
        #expect(await eventually { built.aliveCount == 0 })
        viewModel.systemInterruptionChanged(began: false)
        #expect(await eventually { viewModel.phase.isListening })
        #expect(built.count == 2)
    }

    @Test("\"start captions\" from Siri while the phone talks waits for it, instead of captioning the phone's voice")
    func startFromSiriWhileSpeaking() async {
        let (viewModel, synthesizer) = makeViewModel()
        await viewModel.start()
        viewModel.speak("כן")
        synthesizer.startNext()
        #expect(viewModel.captionsHeldForSpeech)
        await viewModel.perform(.startCaptions)
        #expect(viewModel.phase == .paused)
        #expect(viewModel.captionsHeldForSpeech)
        synthesizer.finishCurrent()
        await eventually { viewModel.phase.isListening }
        #expect(viewModel.phase.isListening)
    }

    @Test("\"start captions\" brings them back when the phone went quiet without saying so")
    func startFromSiriAfterAMissedFinish() async {
        let (viewModel, synthesizer) = makeViewModel()
        await viewModel.start()
        viewModel.speak("כן")
        synthesizer.startNext()
        synthesizer.stop()
        #expect(viewModel.captionsHeldForSpeech)
        await viewModel.perform(.startCaptions)
        #expect(viewModel.phase.isListening)
    }

    @Test("a second phrase tapped while the first plays keeps captions paused until the last one ends")
    func secondPhraseDuringFirst() async throws {
        let (viewModel, synthesizer) = makeViewModel()
        await viewModel.start()
        viewModel.speak("כן")
        synthesizer.startNext()
        viewModel.speak("תודה")
        synthesizer.deliverCallbacks()
        try await Task.sleep(for: .seconds(SpeechPauseCoordinator.settleSeconds + 0.3))
        #expect(viewModel.phase == .paused)
        synthesizer.startNext()
        synthesizer.finishCurrent()
        await eventually { viewModel.phase.isListening }
        #expect(viewModel.phase.isListening)
        #expect(synthesizer.requests == ["כן", "תודה"])
    }

    @Test("without a Hebrew voice, Hebrew is not spoken or allowed to pause captions; English still is")
    func noHebrewVoiceHoldsBackHebrewOnly() async throws {
        let (viewModel, synthesizer) = makeViewModel()
        synthesizer.hasHebrewVoice = false
        await viewModel.start()
        await eventually { viewModel.phase.isListening }
        #expect(!viewModel.canSay("תודה"))
        viewModel.speak("תודה")
        #expect(synthesizer.requests.isEmpty)
        #expect(viewModel.phase.isListening)
        #expect(viewModel.canSay("Thank you"))
        viewModel.speak("Thank you")
        #expect(synthesizer.requests == ["Thank you"])
    }

    @Test("pausing by hand while the phone talks is respected; captions stay paused afterwards")
    func manualPauseWins() async throws {
        let (viewModel, synthesizer) = makeViewModel()
        await viewModel.start()
        viewModel.speak("רגע")
        synthesizer.startNext()
        // The status control while paused means "resume"; tap it twice:
        // resume, then pause again by hand.
        await viewModel.togglePause()
        await viewModel.togglePause()
        #expect(viewModel.phase == .paused)
        synthesizer.finishCurrent()
        try await Task.sleep(for: .seconds(SpeechPauseCoordinator.settleSeconds + 0.3))
        #expect(viewModel.phase == .paused)
    }

    @Test("a phrase tapped while captions are still starting holds them once they come on, until it ends")
    func phraseDuringStartup() async {
        let audio = FakeAudioCapturer()
        let (viewModel, synthesizer) = makeViewModel(audio: audio)
        let starting = Task { await viewModel.start() }
        viewModel.speak("רגע")
        synthesizer.startNext()
        await starting.value
        #expect(await eventually { viewModel.phase == .paused })
        #expect(audio.endSessionCalls == 0)
        synthesizer.finishCurrent()
        #expect(await eventually { viewModel.phase.isListening })
        #expect(audio.endSessionCalls == 0)
    }

    @Test("the phone talking over captions never hands the audio session back, but pausing by hand does and resuming takes it again")
    func onlyAPauseByHandHandsTheSessionBack() async {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        let (viewModel, synthesizer) = makeViewModel(audio: audio)
        await viewModel.start()
        #expect(viewModel.phase.isListening)

        viewModel.speak("Yes")
        #expect(viewModel.phase == .paused)
        synthesizer.startNext()
        synthesizer.finishCurrent()
        #expect(await eventually { viewModel.phase.isListening })
        #expect(audio.endSessionCalls == 0)

        await viewModel.togglePause()
        #expect(viewModel.phase == .paused)
        #expect(audio.endSessionCalls == 1)

        await viewModel.togglePause()
        #expect(viewModel.phase.isListening)
        #expect(audio.endSessionCalls == 1)
    }

    @Test("a phrase said with captions stopped hands the audio session back once the phone is quiet")
    func speakingWithCaptionsStoppedHandsTheSessionBack() async throws {
        let audio = FakeAudioCapturer()
        let (viewModel, synthesizer) = makeViewModel(audio: audio)
        #expect(viewModel.phase == .idle)

        viewModel.speak("Yes")
        synthesizer.startNext()
        #expect(audio.endSessionCalls == 0)
        synthesizer.finishCurrent()
        #expect(await eventually { audio.endSessionCalls == 1 })
        try await Task.sleep(for: .seconds(SpeechPauseCoordinator.settleSeconds + 0.3))
        #expect(audio.endSessionCalls == 1)
    }

    @Test("a second phrase tapped while the first plays keeps the session until the last one ends")
    func secondPhraseKeepsTheSessionWithCaptionsStopped() async throws {
        let audio = FakeAudioCapturer()
        let (viewModel, synthesizer) = makeViewModel(audio: audio)
        viewModel.speak("Yes")
        synthesizer.startNext()
        viewModel.speak("Thanks")
        synthesizer.deliverCallbacks()
        try await Task.sleep(for: .seconds(SpeechPauseCoordinator.settleSeconds + 0.3))
        #expect(audio.endSessionCalls == 0)
        synthesizer.startNext()
        synthesizer.finishCurrent()
        #expect(await eventually { audio.endSessionCalls == 1 })
    }

    @Test("a short replacement gets its full settling time after the previous phrase is cancelled")
    func shortReplacementSettlesBeforeRelease() async throws {
        let audio = FakeAudioCapturer()
        let (viewModel, synthesizer) = makeViewModel(audio: audio)
        viewModel.speak("Please wait a moment")
        synthesizer.startNext()
        viewModel.speak("Yes")
        synthesizer.deliverCallbacks()
        synthesizer.startNext()
        try await Task.sleep(for: .milliseconds(200))
        let finished = ContinuousClock.now
        synthesizer.finishCurrent()
        #expect(await eventually { audio.endSessionCalls > 0 })
        let released = try #require(audio.firstSessionEnd)
        #expect(finished.duration(to: released) >= .seconds(SpeechPauseCoordinator.settleSeconds))
        #expect(audio.endSessionCalls == 1)
    }

    @Test("stopping the phone mid-phrase from the status line brings captions back by themselves")
    func stopSpeakingResumes() async {
        let (viewModel, synthesizer) = makeViewModel()
        await viewModel.start()
        viewModel.speak("משפט ארוך מאוד")
        synthesizer.startNext()
        viewModel.stopSpeaking()
        synthesizer.deliverCallbacks()
        #expect(await eventually { viewModel.phase.isListening })
    }

    @Test("captions that come on during a phrase are recorded as listening before the phrase pauses them, so the screen can say they are ready")
    func stepsReachedBeforeTheHold() async {
        let (viewModel, synthesizer) = makeViewModel()
        var clock = 100.0
        viewModel.stepClock = {
            clock += 11
            return clock
        }
        _ = viewModel.takeStepsReached()
        let counted = viewModel.stepsReachedCount
        let starting = Task { await viewModel.start() }
        viewModel.speak("רגע")
        synthesizer.startNext()
        await starting.value
        #expect(await eventually { viewModel.phase == .paused })
        let steps = viewModel.takeStepsReached()
        #expect(viewModel.stepsReachedCount == counted + steps.count)
        #expect(steps.map(\.phase).suffix(2) == [.listening, .paused])
        var announcer = CaptionsStopAnnouncer()
        #expect(announcer.stepsReached(steps) == .ready)
        #expect(viewModel.takeStepsReached().isEmpty)
    }

    @Test("a call that cuts off the phone's voice doesn't leave captions paused for good; they return after it")
    func callDuringPhrase() async {
        let audio = FakeAudioCapturer()
        let (viewModel, synthesizer) = makeViewModel(audio: audio)
        await viewModel.start()
        viewModel.speak("רגע")
        synthesizer.startNext()
        #expect(viewModel.phase == .paused)

        viewModel.systemInterruptionChanged(began: true)
        #expect(synthesizer.isBusy == false)
        // The call holds the microphone. Captions used to ask for it once
        // the voice stopped, and showed a failure for the rest of the call
        // when it was refused; they wait the call out now, asking nothing.
        audio.prepareError = TestError()
        let sessionsBefore = audio.calls.filter { $0 == "prepareSession" }.count
        synthesizer.deliverCallbacks()
        try? await Task.sleep(for: .seconds(SpeechPauseCoordinator.settleSeconds + 0.25))
        #expect(viewModel.phase == .paused)
        #expect(audio.calls.filter { $0 == "prepareSession" }.count == sessionsBefore)
        #expect(viewModel.pipeline.scheduledRetry == nil)

        audio.prepareError = nil
        viewModel.systemInterruptionChanged(began: false)
        #expect(await eventually { viewModel.phase.isListening })
    }

    @Test("a call cuts off the phone's voice even when captions were already off")
    func callDuringPhraseWithCaptionsOff() async {
        let (viewModel, synthesizer) = makeViewModel()
        #expect(viewModel.speak("רגע"))
        synthesizer.startNext()
        #expect(synthesizer.isBusy)

        viewModel.systemInterruptionChanged(began: true)
        #expect(synthesizer.isBusy == false)
        synthesizer.deliverCallbacks()
        try? await Task.sleep(for: .milliseconds(300))
        #expect(viewModel.phase.isListening == false)
    }

    @Test("only the first caption screen of a run counts as the launch, even when a language switch rebuilds it")
    func firstAppearanceOnce() {
        let (viewModel, _) = makeViewModel()
        #expect(viewModel.takeFirstAppearance())
        #expect(viewModel.takeFirstAppearance() == false)
        #expect(viewModel.takeFirstAppearance() == false)
    }

    @Test("launched by Siri to say something: the phone talks first, then captions start")
    func launchWithSpeech() async throws {
        let (viewModel, synthesizer) = makeViewModel()
        let launch = Task { await viewModel.launch(pending: .speak("אני באה")) }
        #expect(await eventually { synthesizer.requests == ["אני באה"] })
        synthesizer.startNext()
        try await Task.sleep(for: .milliseconds(300))
        #expect(viewModel.phase == .idle)
        synthesizer.finishCurrent()
        await launch.value
        #expect(viewModel.phase.isListening)
    }

    @Test("launched by Siri to say something with no voice installed: nothing is spoken and the request reports failure")
    func launchWithSpeechNoVoice() async {
        let (viewModel, synthesizer) = makeViewModel()
        synthesizer.hasHebrewVoice = false
        var reported: [Bool] = []
        viewModel.reportSpeak = { reported.append($0) }
        await viewModel.launch(pending: .speak("תודה"))
        #expect(synthesizer.requests.isEmpty)
        #expect(reported == [false])
    }

    @Test("a spoken request that worked reports success")
    func launchWithSpeechReportsSuccess() async {
        let (viewModel, synthesizer) = makeViewModel()
        var reported: [Bool] = []
        viewModel.reportSpeak = { reported.append($0) }
        let launch = Task { await viewModel.launch(pending: .speak("אני באה")) }
        #expect(await eventually { synthesizer.requests == ["אני באה"] })
        #expect(reported == [true])
        synthesizer.startNext()
        synthesizer.finishCurrent()
        await launch.value
    }

    @Test("a spoken request that setup throws away is reported as discarded, not left to time out as a success")
    func discardedSpeakIsReported() async {
        let box = PendingAppAction()
        box.post(.speak("אני באה"))
        box.discardAll()
        #expect(box.takeAll().isEmpty)
        #expect(box.speakWasDiscarded)
        #expect(await box.speakResult(waitingUpTo: .seconds(5)) == nil)
    }

    @Test("throwing away a request that was not speech does not mark speech as discarded")
    func discardedOtherActionIsNotSpeech() {
        let box = PendingAppAction()
        box.post(.stopCaptions)
        box.discardAll()
        #expect(!box.speakWasDiscarded)
        box.post(.speak("שלום"))
        box.discardAll()
        box.post(.speak("שוב"))
        #expect(!box.speakWasDiscarded)
    }

    @Test("two spoken requests run one after the other, so each reads only its own outcome")
    func speakRequestsAreSerialized() async {
        let box = PendingAppAction()
        #expect(await box.beginSpeakRequest())
        let second = Task { await box.beginSpeakRequest() }
        try? await Task.sleep(for: .milliseconds(350))
        box.post(.speak("ראשון"))
        box.reportSpeak(false)
        #expect(box.lastSpeakWorked == false)
        box.endSpeakRequest()
        #expect(await second.value)
        box.post(.speak("שני"))
        #expect(box.lastSpeakWorked == nil)
        box.reportSpeak(true)
        #expect(box.lastSpeakWorked == true)
    }

    @Test("a cancelled wait for the speech slot gives up instead of spinning")
    func cancelledSlotWaitStops() async {
        let box = PendingAppAction()
        #expect(await box.beginSpeakRequest())
        let waiter = Task { await box.beginSpeakRequest() }
        waiter.cancel()
        #expect(await waiter.value == false)
    }

    @Test("the Siri phrase is trimmed, and a blank one is refused")
    func siriPhraseCleaned() {
        #expect(SpeakIntent.cleaned("   ") == nil)
        #expect(SpeakIntent.cleaned(" hi ") == "hi")
    }

    @Test("a battery warning on the lock screen is taken down when the phone is plugged in")
    func batteryWithdrawnWhenCleared() {
        var withdrawn: [String] = []
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-bat-\(UUID()).json"))
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, postNotification: { _ in }, withdrawNotification: { withdrawn.append($0) })
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.batteryCleared()
        #expect(withdrawn.isEmpty)
        viewModel.batteryWarningRaised(.low(percent: 19))
        viewModel.batteryCleared()
        #expect(withdrawn == ["battery"])
        viewModel.batteryCleared()
        #expect(withdrawn == ["battery"])
    }

    @Test("the phone model's live previews are wanted only while the app is in front, lock screen captions are on, or an alert word is set")
    func previewDemandFollowsWhoCanSeeTheLiveLine() {
        let box = PreviewDemandBox()
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-pv-\(UUID()).json"))
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, postNotification: { _ in }, withdrawNotification: { _ in }, previewDemand: box)
        var display = viewModel.display
        display.lockScreenCaptions = false
        viewModel.display = display
        #expect(LivePreviews.wanted(engine: .whisperKit, demand: box.current))
        viewModel.sceneActivityChanged(isActive: false)
        #expect(!LivePreviews.wanted(engine: .whisperKit, demand: box.current))
        viewModel.sceneActivityChanged(isActive: true)
        #expect(LivePreviews.wanted(engine: .whisperKit, demand: box.current))
        viewModel.sceneActivityChanged(isActive: false)
        display.lockScreenCaptions = true
        viewModel.display = display
        #expect(LivePreviews.wanted(engine: .whisperKit, demand: box.current))
        display.lockScreenCaptions = false
        viewModel.display = display
        #expect(!LivePreviews.wanted(engine: .whisperKit, demand: box.current))
        viewModel.addKeywordAlert(phrase: "Dana")
        #expect(LivePreviews.wanted(engine: .whisperKit, demand: box.current))
        let id = viewModel.keywordAlerts[0].id
        viewModel.setKeywordAlert(id: id, enabled: false)
        #expect(!LivePreviews.wanted(engine: .whisperKit, demand: box.current))
    }

    @Test("a battery warning is also taken down when she returns to the app, and when captions stop")
    func batteryWithdrawnOnReturnAndStop() async {
        var withdrawn: [String] = []
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-bat-\(UUID()).json"))
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, postNotification: { _ in }, withdrawNotification: { withdrawn.append($0) })
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.batteryWarningRaised(.critical(percent: 9))
        viewModel.sceneActivityChanged(isActive: true)
        #expect(withdrawn.contains("battery"))
        withdrawn.removeAll()
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.batteryWarningRaised(.critical(percent: 8))
        await viewModel.start()
        await viewModel.perform(.stopCaptions)
        #expect(await eventually { withdrawn.contains("battery") })
    }

    @Test("two requests that launched the app together both happen, in order")
    func launchWithTwoRequests() async {
        let (viewModel, synthesizer) = makeViewModel()
        await viewModel.handle(pending: [.stopCaptions, .speak("יוצאת עכשיו")], isFirstAppearance: true)
        #expect(viewModel.phase == .idle)
        #expect(synthesizer.requests == ["יוצאת עכשיו"])
    }

    @Test("requests arriving while the app is open are all carried out")
    func laterRequests() async {
        let (viewModel, synthesizer) = makeViewModel()
        await viewModel.start()
        await viewModel.handle(pending: [.speak("רגע"), .stopCaptions], isFirstAppearance: false)
        #expect(synthesizer.requests == ["רגע"])
        #expect(viewModel.phase == .idle)
    }

    @Test("\"write to me\" opens the big-letters pad, with captions running behind it")
    func bigText() async {
        let (viewModel, _) = makeViewModel()
        await viewModel.launch(pending: .showBigText)
        #expect(viewModel.isShowingBigText)
        #expect(viewModel.phase.isListening)

        viewModel.isShowingBigText = false
        await viewModel.handle(pending: [.showBigText], isFirstAppearance: false)
        #expect(viewModel.isShowingBigText)
    }

    @Test("launched by Siri to stop: nothing starts")
    func launchWithStop() async {
        let (viewModel, _) = makeViewModel()
        await viewModel.launch(pending: .stopCaptions)
        #expect(viewModel.phase == .idle)
    }

    @Test("empty or blank text is never sent to the voice and never pauses captions")
    func blankText() async {
        let (viewModel, synthesizer) = makeViewModel()
        await viewModel.start()
        viewModel.speak("   ")
        #expect(synthesizer.requests.isEmpty)
        #expect(viewModel.phase.isListening)
    }
}

@Suite("LiveCaptionViewModel saved speakers")
@MainActor
struct LiveCaptionViewModelSpeakerTests {
    private func makeViewModel() -> (LiveCaptionViewModel, URL) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-speakers-\(UUID()).json")
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in FakeEngine(kind: settings.engine) },
            embedder: FakeEmbedder()
        )
        return (LiveCaptionViewModel(settingsStore: SettingsStore(fileURL: file), pipeline: pipeline), file)
    }

    @Test("renaming a speaker updates the profile on disk, the names list and the live label")
    func rename() {
        let (viewModel, file) = makeViewModel()
        #expect(viewModel.enroll(name: "אבי", samples: [Float](repeating: 0.3, count: 96_000)))
        viewModel.addVocabularyTerm("אבי")
        let id = viewModel.settings.speakerProfiles[0].id

        viewModel.renameProfile(id: id, to: "  אביגדור ")
        #expect(viewModel.settings.speakerProfiles[0].name == "אביגדור")
        #expect(viewModel.vocabulary == ["אביגדור"])
        #expect(SettingsStore(fileURL: file).load().speakerProfiles.first?.name == "אביגדור")
        #expect(viewModel.pipeline.speakerClusters.contains { $0.name == "אביגדור" })
        #expect(viewModel.pipeline.speakerClusters.contains { $0.name == "אבי" } == false)
    }

    @Test("a person saved with two voice prints is renamed and deleted as one")
    func twoPrintsOnePerson() {
        let (viewModel, file) = makeViewModel()
        #expect(viewModel.enroll(name: "Dana", samples: [Float](repeating: 0.3, count: 96_000)))
        #expect(viewModel.enroll(name: "Avi", samples: [Float](repeating: 0.3, count: 96_000)))
        #expect(viewModel.enroll(name: "Dana", samples: [Float](repeating: 0.3, count: 96_000)))

        viewModel.renameProfile(id: viewModel.settings.speakerProfiles[2].id, to: "Daniela")
        #expect(viewModel.settings.speakerProfiles.map(\.name) == ["Daniela", "Avi", "Daniela"])
        #expect(SettingsStore(fileURL: file).load().speakerProfiles.map(\.name) == ["Daniela", "Avi", "Daniela"])
        #expect(!viewModel.pipeline.speakerClusters.contains { $0.name == "Dana" })

        viewModel.removeSpeaker(named: "Daniela")
        #expect(viewModel.settings.speakerProfiles.map(\.name) == ["Avi"])
        #expect(SettingsStore(fileURL: file).load().speakerProfiles.map(\.name) == ["Avi"])
        #expect(!viewModel.pipeline.speakerClusters.contains { $0.name == "Daniela" })
    }

    @Test("a new name another saved person has is reported as a merge, in the spelling that person is saved under")
    func renameOntoSavedName() {
        let (viewModel, _) = makeViewModel()
        #expect(viewModel.enroll(name: "Dana", samples: [Float](repeating: 0.3, count: 96_000)))
        #expect(viewModel.enroll(name: "Yossi", samples: [Float](repeating: 0.3, count: 96_000)))
        let dana = viewModel.settings.speakerProfiles[0].id

        #expect(viewModel.mergeTarget(id: dana, renamingTo: "  yossi ") == "Yossi")
        #expect(viewModel.mergeTarget(id: dana, renamingTo: "Dani") == nil)
        #expect(viewModel.mergeTarget(id: dana, renamingTo: "dana") == nil)

        viewModel.renameProfile(id: dana, to: "yossi")
        #expect(viewModel.settings.speakerProfiles.map(\.name) == ["Yossi", "Yossi"])
    }

    @Test("renaming onto a saved name that carries spaces joins the person to that exact name")
    func renameOntoPaddedSavedName() {
        let (viewModel, _) = makeViewModel()
        #expect(viewModel.enroll(name: "Dana", samples: [Float](repeating: 0.3, count: 96_000)))
        #expect(viewModel.enroll(name: "Yossi ", samples: [Float](repeating: 0.3, count: 96_000)))
        let dana = viewModel.settings.speakerProfiles[0].id

        #expect(viewModel.mergeTarget(id: dana, renamingTo: "yossi") == "Yossi ")
        viewModel.renameProfile(id: dana, to: "yossi")
        #expect(viewModel.settings.speakerProfiles.map(\.name) == ["Yossi ", "Yossi "])
    }

    @Test("a blank new name is ignored")
    func blankRename() {
        let (viewModel, _) = makeViewModel()
        #expect(viewModel.enroll(name: "רותי", samples: [Float](repeating: 0.3, count: 96_000)))
        viewModel.renameProfile(id: viewModel.settings.speakerProfiles[0].id, to: "   ")
        #expect(viewModel.settings.speakerProfiles[0].name == "רותי")
    }

    @Test("deleting a speaker stops their name from labeling lines")
    func deleteForgets() {
        let (viewModel, _) = makeViewModel()
        #expect(viewModel.enroll(name: "רותי", samples: [Float](repeating: 0.3, count: 96_000)))
        viewModel.removeProfile(id: viewModel.settings.speakerProfiles[0].id)
        #expect(viewModel.settings.speakerProfiles.isEmpty)
        #expect(viewModel.pipeline.speakerClusters.contains { $0.name == "רותי" } == false)
    }
}

@Suite("LiveCaptionViewModel notifications in the background")
@MainActor
struct LiveCaptionViewModelBackgroundAlertTests {
    enum NoticePath: CaseIterable, Sendable {
        case sound, keyword, battery, urgentInQuietHours, quietHours, foreground, disabled, quiet, blocked
        case awaitingFirstCheck, notAsked
    }

    @Test("Only an audible away notification guards against a phone ring, and a later ring still counts", arguments: NoticePath.allCases)
    func ownNotificationRing(_ path: NoticePath) async throws {
        let detector = FakeSoundDetector()
        let clock = TestClock()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector, now: { clock.now })
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-ring-\(UUID()).json")
        let reach: NotificationReach = switch path {
        case .quiet: .quiet
        case .blocked: .off
        case .notAsked: .notAsked
        case .keyword: .unlockedOnly
        default: .full
        }
        var posted: [AlertNotificationContent] = []
        let model = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: file), pipeline: pipeline,
            postNotification: { posted.append($0) }, readNotificationReach: { reach }
        )
        model.notifyWhenInBackground = path != .disabled
        model.quietHours = QuietHours(isEnabled: path == .quietHours || path == .urgentInQuietHours, startHour: 0, endHour: 0)
        await model.start()
        defer { pipeline.stop() }
        audio.push([Float](repeating: 0.1, count: 1_024))
        try #require(await eventually { detector.chunksSeen > 0 })
        model.sceneActivityChanged(isActive: path == .foreground)
        if path == .awaitingFirstCheck {
            // Post on this same main-actor turn, before the settings task can answer.
            try #require(model.notificationReach == nil)
        } else {
            try #require(await eventually { model.notificationReach == reach })
        }
        switch path {
        case .keyword:
            let hit = KeywordHit(
                segmentID: UUID(), match: KeywordMatch(alertID: UUID(), phrase: "Dana", matchedText: "Dana", wordIndex: 0),
                timestamp: clock.now
            )
            let line = TranscriptSegment(id: hit.segmentID, text: "Dana", isCommitted: true, speakerClusterID: nil, startTimestamp: clock.now, lastUpdateTimestamp: clock.now)
            model.pipeline.onKeywordHits?([hit], line)
        case .battery:
            model.batteryWarningRaised(.low(percent: 20))
        default:
            let event = try #require(SoundEventCatalog.event(for: path == .urgentInQuietHours ? "smoke_detector" : "door_bell"))
            model.pipeline.onSoundAlert?(SoundAlert(event: event, confidence: 0.95, timestamp: clock.now))
        }
        let sent = path != .foreground && path != .disabled && path != .quietHours
        #expect(posted.count == (sent ? 1 : 0))
        #expect(pipeline.mayBuzz(.low))
        pipeline.onSoundAlert = nil // The probe sounds must not post further notifications.
        let first = clock.now + 0.5
        let later = clock.now + 2
        for id in ["telephone_bell_ringing", "ringtone", "telephone", "knock", "door_bell", "smoke_detector"] {
            detector.push(SoundObservation(identifier: id, confidence: 0.95, timestamp: first))
        }
        detector.push(SoundObservation(identifier: "telephone_bell_ringing", confidence: 0.95, timestamp: later))
        detector.push(SoundObservation(identifier: "baby_crying", confidence: 0.95, timestamp: later))
        try #require(await eventually { pipeline.soundAlerts.last?.event.identifier == "baby_crying" })
        let guarded = sent && path != .quiet && path != .blocked && path != .notAsked
        let rings = pipeline.soundAlerts.filter { $0.event.identifier == "telephone_bell_ringing" }
        #expect(rings.map(\.timestamp) == [guarded ? later : first])
        let others = pipeline.soundAlerts.map(\.event.identifier).filter { $0 != "telephone_bell_ringing" }
        let genuine = ["knock", "door_bell", "smoke_detector", "baby_crying"]
        #expect(others == (guarded ? genuine : ["telephone"] + genuine))
    }

    @Test("a keyword heard while the app is in the background posts one notification; in front it posts none")
    func keywordNotification() async {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        var posted: [AlertNotificationContent] = []
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-bg-\(UUID()).json"))
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, postNotification: { posted.append($0) })
        viewModel.addKeywordAlert(phrase: "סבתא")
        await viewModel.start()

        engine.emit(TranscriptToken(utteranceID: UUID(), text: "סבתא, הגענו", isFinal: true, timestamp: Date().timeIntervalSince1970))
        try? await Task.sleep(for: .milliseconds(100))
        #expect(posted.isEmpty)

        viewModel.sceneActivityChanged(isActive: false)
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "סבתא, את ערה?", isFinal: true, timestamp: Date().timeIntervalSince1970))
        await eventually { !posted.isEmpty }
        #expect(posted.count == 1)
        #expect(posted.first?.title == "נאמר: סבתא")
        #expect(posted.first?.body == "סבתא, את ערה?")
    }

    @Test("a name heard while the app was away was its notification; coming back does not buzz or show it again, a new mention still does")
    func awayKeywordNotReplayed() async {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        var posted: [AlertNotificationContent] = []
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-away-hit-\(UUID()).json"))
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, postNotification: { posted.append($0) })
        viewModel.addKeywordAlert(phrase: "סבתא")
        await viewModel.start()

        viewModel.sceneActivityChanged(isActive: false)
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "סבתא, את ערה?", isFinal: true, timestamp: Date().timeIntervalSince1970))
        await eventually { !posted.isEmpty }
        viewModel.sceneActivityChanged(isActive: true)
        #expect(viewModel.claimAttentionForNewKeywordHits() == nil)

        engine.emit(TranscriptToken(utteranceID: UUID(), text: "סבתא, בואי לאכול", isFinal: true, timestamp: Date().timeIntervalSince1970))
        await eventually { viewModel.keywordHits.count == 2 }
        #expect(viewModel.claimAttentionForNewKeywordHits() != nil)
    }

    @Test("a name heard while the app was away that sent no notification (alerts with the screen off turned off) is shown on return")
    func awayKeywordWithoutNotificationShownOnReturn() async {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        var posted: [AlertNotificationContent] = []
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-away-unsent-\(UUID()).json"))
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, postNotification: { posted.append($0) })
        viewModel.addKeywordAlert(phrase: "סבתא")
        viewModel.notifyWhenInBackground = false
        await viewModel.start()

        viewModel.sceneActivityChanged(isActive: false)
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "סבתא, את ערה?", isFinal: true, timestamp: Date().timeIntervalSince1970))
        #expect(await eventually { viewModel.keywordHits.count == 1 })
        viewModel.sceneActivityChanged(isActive: true)

        #expect(posted.isEmpty)
        #expect(viewModel.claimAttentionForNewKeywordHits() != nil)
    }

    @Test("a name heard while the app was away with Ozen's notifications turned off in iOS is shown on return")
    func awayKeywordWithNotificationsTurnedOffShownOnReturn() async {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        var posted: [AlertNotificationContent] = []
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-away-blocked-\(UUID()).json"))
        let viewModel = LiveCaptionViewModel(
            settingsStore: store, pipeline: pipeline, postNotification: { posted.append($0) }, readNotificationReach: { .off }
        )
        viewModel.addKeywordAlert(phrase: "Doctor")
        await viewModel.start()

        viewModel.sceneActivityChanged(isActive: false)
        try? await Task.sleep(for: .milliseconds(100))
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "Doctor, are you awake?", isFinal: true, timestamp: Date().timeIntervalSince1970))
        #expect(await eventually { !posted.isEmpty })
        viewModel.sceneActivityChanged(isActive: true)

        #expect(viewModel.claimAttentionForNewKeywordHits() != nil)
    }

    @Test("Closing the note leaves settings accurate until permission or the switch changes")
    func closeAwayNote() async {
        @MainActor final class Permission { var reach = NotificationReach.off }
        let permission = Permission()
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("note-\(UUID()).json"))
        let model = LiveCaptionViewModel(
            settingsStore: store,
            pipeline: CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder()),
            readNotificationReach: { permission.reach }
        )
        model.notifyWhenInBackground = true
        model.refreshNotificationsAllowed()
        #expect(await eventually { model.showsAwayAlertsWarning })
        model.dismissAwayAlertsWarning()
        #expect(model.awayAlertsBlocked)
        #expect(!model.showsAwayAlertsWarning)
        permission.reach = .hidden
        model.refreshNotificationsAllowed()
        #expect(await eventually { model.notificationReach == .hidden })
        #expect(!model.showsAwayAlertsWarning)
        #expect(store.load().awayNoteDismissed)
        permission.reach = .quiet
        model.refreshNotificationsAllowed()
        #expect(await eventually { model.notificationReach == .quiet })
        #expect(!model.showsAwayAlertsWarning)
        permission.reach = .off
        model.refreshNotificationsAllowed()
        #expect(await eventually { model.showsAwayAlertsWarning })
        model.dismissAwayAlertsWarning()
        permission.reach = .full
        model.refreshNotificationsAllowed()
        #expect(await eventually { model.notificationReach == .full })
        permission.reach = .off
        model.refreshNotificationsAllowed()
        #expect(await eventually { model.showsAwayAlertsWarning })
        model.dismissAwayAlertsWarning()
        model.notifyWhenInBackground = false
        model.notifyWhenInBackground = true
        #expect(model.showsAwayAlertsWarning)
    }

    @Test("Quiet alerts stay visible and warn once until notification sound returns")
    func quietAwayAlerts() async {
        var reach = NotificationReach.quiet
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-quiet-\(UUID()).json"))
        let viewModel = LiveCaptionViewModel(
            settingsStore: store,
            pipeline: CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder()),
            readNotificationReach: { reach }
        )
        viewModel.notifyWhenInBackground = true
        viewModel.refreshNotificationsAllowed()
        #expect(await eventually { viewModel.showsAwayAlertsWarning })
        #expect(!viewModel.awayAlertsBlocked)
        #expect(viewModel.claimAwayAlertsWarningAnnouncement())
        #expect(!viewModel.claimAwayAlertsWarningAnnouncement())
        reach = .full
        viewModel.refreshNotificationsAllowed()
        #expect(await eventually { !viewModel.showsAwayAlertsWarning })
        for limited in [NotificationReach.unlockedOnly, .quietUnlockedOnly, .quiet] {
            reach = limited
            viewModel.refreshNotificationsAllowed()
            #expect(await eventually { viewModel.notificationReach == limited })
            #expect(viewModel.showsAwayAlertsWarning)
            #expect(!viewModel.awayAlertsBlocked)
        }
        #expect(viewModel.claimAwayAlertsWarningAnnouncement())
        viewModel.notifyWhenInBackground = false
        #expect(!viewModel.showsAwayAlertsWarning)
        #expect(!viewModel.claimAwayAlertsWarningAnnouncement())
    }

    @Test("an older answer about the notification permission, arriving last, does not undo a newer one")
    func staleNotificationPermissionAnswerIsIgnored() async {
        var asked = 0
        var release: CheckedContinuation<NotificationReach, Never>?
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-stale-permission-\(UUID()).json"))
        let viewModel = LiveCaptionViewModel(
            settingsStore: store,
            pipeline: CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder()),
            readNotificationReach: {
                asked += 1
                if asked == 1 { return await withCheckedContinuation { release = $0 } }
                return .off
            }
        )
        viewModel.notifyWhenInBackground = true
        viewModel.refreshNotificationsAllowed()
        #expect(await eventually { release != nil })
        viewModel.refreshNotificationsAllowed()
        #expect(await eventually { viewModel.awayAlertsBlocked })
        release?.resume(returning: .full)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(viewModel.awayAlertsBlocked)
    }

    @Test("a name said again while away, inside the notification's cooldown, doesn't buzz again on return")
    func awayKeywordRepeatedInsideCooldownNotReplayed() async {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        var posted: [AlertNotificationContent] = []
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-away-twice-\(UUID()).json"))
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, postNotification: { posted.append($0) })
        viewModel.addKeywordAlert(phrase: "סבתא")
        await viewModel.start()

        viewModel.sceneActivityChanged(isActive: false)
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "סבתא, את ערה?", isFinal: true, timestamp: Date().timeIntervalSince1970))
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "סבתא, בואי לאכול", isFinal: true, timestamp: Date().timeIntervalSince1970))
        #expect(await eventually { viewModel.keywordHits.count == 2 })
        viewModel.sceneActivityChanged(isActive: true)

        #expect(posted.count == 1)
        #expect(viewModel.claimAttentionForNewKeywordHits() == nil)
    }

    @Test("lines said while the app was away are marked from the first of them; clearing removes the mark")
    func awayLinesMarked() async {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-away-\(UUID()).json"))
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, postNotification: { _ in })
        viewModel.awayCatchUp = AwayCatchUp(minimumAwaySeconds: 0)
        await viewModel.start()

        engine.emit(TranscriptToken(utteranceID: UUID(), text: "read before leaving", isFinal: true, timestamp: Date().timeIntervalSince1970 - 60))
        await eventually { viewModel.segments.count == 1 }
        viewModel.sceneActivityChanged(isActive: false)
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "missed one", isFinal: true, timestamp: Date().timeIntervalSince1970))
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "missed two", isFinal: true, timestamp: Date().timeIntervalSince1970))
        await eventually { viewModel.segments.count == 3 }
        #expect(viewModel.awayCatchUp.firstMissedIndex(in: viewModel.segments) == nil)

        viewModel.sceneActivityChanged(isActive: true)
        #expect(viewModel.awayCatchUp.firstMissedIndex(in: viewModel.segments) == 1)
        #expect(viewModel.awayCatchUp.offersJump(in: viewModel.segments))
        viewModel.acknowledgeAwayLines()
        #expect(!viewModel.awayCatchUp.offersJump(in: viewModel.segments))

        viewModel.clearTranscript()
        #expect(viewModel.awayCatchUp.away == nil)
    }

    @Test("a low battery becomes a notification only while the app is in the background")
    func batteryNotification() {
        var posted: [AlertNotificationContent] = []
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-bg-\(UUID()).json"))
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, postNotification: { posted.append($0) })

        viewModel.batteryWarningRaised(.low(percent: 20))
        #expect(posted.isEmpty)

        viewModel.sceneActivityChanged(isActive: false)
        viewModel.batteryWarningRaised(.critical(percent: 10))
        #expect(posted.map(\.title) == ["הסוללה ב־10%"])

        viewModel.notifyWhenInBackground = false
        viewModel.batteryWarningRaised(.critical(percent: 9))
        #expect(posted.count == 1)
    }

    @Test("switching the setting off stops notifications")
    func settingOff() async {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        var posted: [AlertNotificationContent] = []
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-bg-\(UUID()).json"))
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, postNotification: { posted.append($0) })
        viewModel.addKeywordAlert(phrase: "סבתא")
        viewModel.notifyWhenInBackground = false
        viewModel.sceneActivityChanged(isActive: false)
        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "סבתא", isFinal: true, timestamp: Date().timeIntervalSince1970))
        try? await Task.sleep(for: .milliseconds(150))
        #expect(posted.isEmpty)
        #expect(store.load().notifyWhenInBackground == false)
    }
}

@Suite("LiveCaptionViewModel conversation breaks")
@MainActor
struct LiveCaptionViewModelConversationBreakTests {
    @Test("after twenty quiet minutes the saved conversation closes and new lines save separately, screen untouched")
    func splitsAfterLongQuiet() async throws {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-break-\(UUID())", isDirectory: true)
        let history = TranscriptHistoryStore(directoryURL: directory)
        let store = SettingsStore(fileURL: directory.appendingPathExtension("json"))
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history)
        await viewModel.start()

        let longAgo = Date().timeIntervalSince1970 - 30 * 60
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "בוקר טוב", isFinal: true, timestamp: longAgo))
        await eventually { !viewModel.segments.isEmpty }

        #expect(viewModel.checkForConversationBreak())
        #expect(history.listSummaries().count == 1)
        #expect(history.listSummaries().first?.durationSeconds != nil)

        engine.emit(TranscriptToken(utteranceID: UUID(), text: "ערב טוב", isFinal: true, timestamp: Date().timeIntervalSince1970))
        await eventually { viewModel.segments.count >= 2 }
        viewModel.persistHistory(ended: false)

        let summaries = history.listSummaries()
        #expect(summaries.count == 2)
        #expect(Set(summaries.map(\.preview)) == ["בוקר טוב", "ערב טוב"])
        // The new conversation starts at its first line, not at the check.
        let evening = summaries.first { $0.preview == "ערב טוב" }
        #expect(evening.map { abs($0.startedAt - viewModel.segments[1].startTimestamp) < 0.001 } == true)
        // The screen still shows both lines.
        #expect(viewModel.segments.count == 2)
        // And a second check right away doesn't split again.
        #expect(viewModel.checkForConversationBreak() == false)
    }

    @Test("a conversation begun after a break keeps its first line's time when captions pause and resume")
    func resumeKeepsStartTime() async throws {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-break-resume-\(UUID())", isDirectory: true)
        let history = TranscriptHistoryStore(directoryURL: directory)
        let store = SettingsStore(fileURL: directory.appendingPathExtension("json"))
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history)
        await viewModel.start()

        engine.emit(TranscriptToken(utteranceID: UUID(), text: "בוקר טוב", isFinal: true, timestamp: Date().timeIntervalSince1970 - 30 * 60))
        await eventually { !viewModel.segments.isEmpty }
        #expect(viewModel.checkForConversationBreak())
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "ערב טוב", isFinal: true, timestamp: Date().timeIntervalSince1970 - 120))
        await eventually { viewModel.segments.count >= 2 }

        await viewModel.togglePause()
        await viewModel.togglePause()
        viewModel.persistHistory(ended: false)

        let evening = try #require(history.listSummaries().first { $0.preview == "ערב טוב" })
        #expect(abs(evening.startedAt - viewModel.segments[1].startTimestamp) < 0.001)
    }

    @Test("each line on screen leads to the saved conversation it belongs to, and to none once that is deleted or saving is off")
    func lineLeadsToItsConversation() async throws {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-line-owner-\(UUID())", isDirectory: true)
        let history = TranscriptHistoryStore(directoryURL: directory)
        let store = SettingsStore(fileURL: directory.appendingPathExtension("json"))
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history)
        await viewModel.start()

        engine.emit(TranscriptToken(utteranceID: UUID(), text: "בוקר טוב", isFinal: true, timestamp: Date().timeIntervalSince1970 - 30 * 60))
        await eventually { !viewModel.segments.isEmpty }
        #expect(viewModel.checkForConversationBreak())
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "ערב טוב", isFinal: true, timestamp: Date().timeIntervalSince1970))
        await eventually { viewModel.segments.count >= 2 }
        viewModel.persistHistory(ended: false)

        let summaries = history.listSummaries()
        let morning = try #require(summaries.first { $0.preview == "בוקר טוב" }?.id)
        let evening = try #require(summaries.first { $0.preview == "ערב טוב" }?.id)
        #expect(viewModel.savedConversationID(holdingLineAt: 0) == morning)
        #expect(viewModel.savedConversationID(holdingLineAt: 1) == evening)
        #expect(viewModel.savedConversationID(holdingLineAt: 2) == nil)
        #expect(!viewModel.isCurrentConversation(morning))
        #expect(viewModel.isCurrentConversation(evening))

        try await viewModel.deleteConversation(id: morning)
        #expect(viewModel.savedConversationID(holdingLineAt: 0) == nil)
        #expect(viewModel.savedConversationID(holdingLineAt: 1) == evening)

        viewModel.saveHistory = false
        #expect(viewModel.savedConversationID(holdingLineAt: 1) == nil)
    }
}

@Suite("LiveCaptionViewModel interruption whose end was never announced")
@MainActor
struct LiveCaptionViewModelMissedInterruptionEndTests {
    private final class Reclaimer {
        var answer: Bool
        var calls = 0
        init(answer: Bool) { self.answer = answer }
    }

    private func makeViewModel(reclaimer: Reclaimer, engine: FakeEngine = FakeEngine()) -> LiveCaptionViewModel {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-interrupt-\(UUID())", isDirectory: true)
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: [])
        )
        return LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathExtension("json")),
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: directory),
            reclaimAudioSession: {
                reclaimer.calls += 1
                return reclaimer.answer
            }
        )
    }

    @Test("back on screen after the call, captions that failed during it recover")
    func reclaimsAndRecovers() async {
        let reclaimer = Reclaimer(answer: true)
        let engine = FakeEngine()
        let viewModel = makeViewModel(reclaimer: reclaimer, engine: engine)
        await viewModel.start()
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.systemInterruptionChanged(began: true)
        engine.endStream(throwing: TestError())
        #expect(await eventually { viewModel.pipeline.phase.failure != nil })
        // No retry while the call holds the microphone.
        #expect(viewModel.pipeline.scheduledRetry == nil)

        viewModel.sceneActivityChanged(isActive: true)

        #expect(await eventually { reclaimer.calls == 1 })
        #expect(await eventually { viewModel.isInterruptedBySystem == false })
        #expect(await eventually { viewModel.pipeline.phase.isListening })
    }

    @Test("while the call still holds the microphone, it stays interrupted")
    func callStillGoing() async {
        let reclaimer = Reclaimer(answer: false)
        let viewModel = makeViewModel(reclaimer: reclaimer)
        viewModel.systemInterruptionChanged(began: true)

        viewModel.sceneActivityChanged(isActive: true)

        #expect(await eventually { reclaimer.calls == 1 })
        await Task.yield()
        #expect(viewModel.isInterruptedBySystem)
    }

    @Test("the audio session is left alone when nothing was interrupted, or when leaving the screen")
    func leftAlone() async {
        let reclaimer = Reclaimer(answer: true)
        let viewModel = makeViewModel(reclaimer: reclaimer)
        viewModel.sceneActivityChanged(isActive: true)
        viewModel.systemInterruptionChanged(began: true)
        viewModel.sceneActivityChanged(isActive: false)

        #expect(reclaimer.calls == 0)
        #expect(viewModel.isInterruptedBySystem)
    }

    @Test("a tap on the paused-for-a-call status escapes it by taking the microphone back")
    func tapReclaimsMicrophone() async {
        let reclaimer = Reclaimer(answer: true)
        let viewModel = makeViewModel(reclaimer: reclaimer)
        await viewModel.start()
        #expect(await eventually { viewModel.pipeline.phase.isListening })
        viewModel.systemInterruptionChanged(began: true)

        viewModel.reclaimMicrophoneAfterCall()

        #expect(await eventually { reclaimer.calls == 1 })
        #expect(await eventually { viewModel.isInterruptedBySystem == false })
    }

    @Test("the tap changes nothing while the call is genuinely still going")
    func tapDuringRealCallStaysPaused() async {
        let reclaimer = Reclaimer(answer: false)
        let viewModel = makeViewModel(reclaimer: reclaimer)
        await viewModel.start()
        #expect(await eventually { viewModel.pipeline.phase.isListening })
        viewModel.systemInterruptionChanged(began: true)

        viewModel.reclaimMicrophoneAfterCall()

        #expect(await eventually { reclaimer.calls == 1 })
        await Task.yield()
        #expect(viewModel.isInterruptedBySystem)
    }
}

@Suite("LiveCaptionViewModel captions that stop while the phone is put away")
@MainActor
struct LiveCaptionViewModelStoppedCaptionsTests {
    @Test("Retry keeps the caption on screen and in the same History entry")
    func keepsConversationAcrossRetry() async throws {
        let phone = Phone(reclaimAnswer: false)
        let engine = FakeEngine()
        let model = makeViewModel(phone: phone, engine: engine)
        await model.start()
        defer { model.pipeline.stop() }
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "Before the call", isFinal: true, timestamp: Date().timeIntervalSince1970))
        try #require(await eventually { model.segments.count == 1 })
        model.persistHistory(ended: false)
        let saved = try #require(model.historyStore.listSummaries().first)
        model.systemInterruptionChanged(began: true)
        await model.reclaimMicrophone()
        phone.reclaimAnswer = true
        model.reclaimMicrophoneAfterCall()
        try #require(await eventually { !model.isInterruptedBySystem })
        #expect(model.segments.first?.text == "Before the call")
        model.persistHistory(ended: false)
        #expect(model.historyStore.listSummaries().map(\.id) == [saved.id])
        #expect(model.historyStore.listSummaries().first?.preview == "Before the call")
    }

    @Test("A call during audio setup or loading can be retried without losing the start", arguments: [true, false])
    func callDuringStart(loading: Bool) async throws {
        let audio = FakeAudioCapturer()
        let engine = FakeEngine()
        let gate = PrepareGate()
        if loading { engine.prepareGate = gate } else { audio.holdPrepare = true }
        let model = makeViewModel(phone: Phone(reclaimAnswer: true), engine: engine, audio: audio)
        let start = Task { await model.start() }
        defer {
            audio.releasePrepare()
            Task { await gate.open() }
            model.pipeline.stop()
        }
        try #require(await eventually { loading ? engine.heldPrepares > 0 : audio.isHoldingPrepare })
        model.systemInterruptionChanged(began: true)
        let screen = LiveCaptionView(viewModel: model)
        let before = screen.presentation.title
        screen.perform(screen.presentation.action)
        #expect(screen.presentation.title != before)
        audio.releasePrepare()
        await gate.open()
        await start.value
        #expect(await eventually { !model.isInterruptedBySystem && model.phase.isListening && audio.isCapturing })
    }

    @Test("A stuck request stops showing progress and the next tap can recover")
    func stuckRequest() async throws {
        let phone = Phone(reclaimAnswer: true)
        let gate = PrepareGate()
        phone.gate = gate
        let model = makeViewModel(phone: phone)
        await model.start()
        defer { model.pipeline.stop(); Task { await gate.open() } }
        model.systemInterruptionChanged(began: true)
        let screen = LiveCaptionView(viewModel: model)
        let original = screen.presentation.title
        model.reclaimMicrophoneAfterCall()
        let trying = screen.presentation.title
        try #require(await eventually { phone.reclaims == 1 })
        try await Task.sleep(for: .seconds(4))
        #expect(screen.presentation.title != original)
        #expect(screen.presentation.title != trying)
        phone.gate = nil
        model.reclaimMicrophoneAfterCall()
        #expect(await eventually { !model.isInterruptedBySystem })
    }

    @Test("A late success from the first call cannot end a second call")
    func lateReclaimDuringNextCall() async throws {
        let phone = Phone(reclaimAnswer: true)
        let gate = PrepareGate()
        phone.gate = gate
        let model = makeViewModel(phone: phone)
        await model.start()
        defer { model.pipeline.stop(); Task { await gate.open() } }
        model.systemInterruptionChanged(began: true)
        let reclaim = Task { await model.reclaimMicrophone() }
        try #require(await eventually { phone.reclaims == 1 })
        model.phoneCallsChanged(inProgress: true)
        await gate.open()
        await reclaim.value
        #expect(model.isInterruptedBySystem)
    }

    @Test("A refused tap changes the visible status immediately", arguments: ["missing end", "duplicate begin", "active call", "late begin"])
    func visibleCallRetry(sequence: String) async {
        let phone = Phone(reclaimAnswer: false)
        let model = makeViewModel(phone: phone)
        await model.start()
        defer { model.pipeline.stop() }
        if sequence == "late begin" { model.systemInterruptionChanged(began: false) }
        model.systemInterruptionChanged(began: true)
        if sequence == "duplicate begin" { model.systemInterruptionChanged(began: true) }
        if sequence == "active call" { model.phoneCallsChanged(inProgress: true) }
        let screen = LiveCaptionView(viewModel: model)
        let before = screen.presentation.title
        model.reclaimMicrophoneAfterCall()
        #expect(screen.presentation.title != before)
        await Task.yield()
        if sequence == "active call" { #expect(phone.reclaims == 0) }
    }

    @Test("An app that records without a call keeps the microphone until a tap", arguments: [true, false])
    func otherAppKeepsMicrophone(onScreen: Bool) async throws {
        let phone = Phone(reclaimAnswer: true)
        let model = makeViewModel(phone: phone)
        await model.start()
        defer { model.pipeline.stop() }
        if !onScreen { model.sceneActivityChanged(isActive: false) }
        model.systemInterruptionChanged(began: true)
        try await Task.sleep(for: .seconds(5))
        #expect(phone.reclaims == 0)
        #expect(model.isInterruptedBySystem)
        model.reclaimMicrophoneAfterCall()
        #expect(await eventually { !model.isInterruptedBySystem })
    }

    @Test("After a call the microphone is asked for again with the app out of sight")
    func callEndsOutOfSight() async throws {
        let phone = Phone(reclaimAnswer: false)
        let model = makeViewModel(phone: phone)
        await model.start()
        defer { model.pipeline.stop() }
        model.phoneCallsChanged(inProgress: true)
        model.systemInterruptionChanged(began: true)
        model.sceneActivityChanged(isActive: false)
        model.phoneCallsChanged(inProgress: false)
        try #require(await eventually(within: .seconds(30)) { phone.reclaims > 0 })
        phone.reclaimAnswer = true
        #expect(await eventually(within: .seconds(30)) { !model.isInterruptedBySystem })
    }

    private final class Phone {
        var gate: PrepareGate?
        var reclaimAnswer: Bool
        var reclaimWorksFromTry: Int?
        var reclaims = 0
        var posted: [AlertNotificationContent] = []
        var withdrawn: [String] = []
        var scheduled: [(content: AlertNotificationContent, delay: TimeInterval)] = []
        var cancelled: [String] = []
        var sweeps = 0
        init(reclaimAnswer: Bool) { self.reclaimAnswer = reclaimAnswer }
    }

    private func makeViewModel(
        phone: Phone,
        engine: FakeEngine = FakeEngine(),
        audio: FakeAudioCapturer = FakeAudioCapturer(),
        recovery: AutoRecoveryPolicy = .disabled,
        soundDetector: FakeSoundDetector? = nil
    ) -> LiveCaptionViewModel {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-stopped-\(UUID())", isDirectory: true)
        let pipeline = CaptionPipeline(
            audio: audio,
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            soundDetector: soundDetector,
            recovery: recovery,
            audioWatchdog: .disabled
        )
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathExtension("json")),
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: directory),
            postNotification: { phone.posted.append($0) },
            withdrawNotification: { phone.withdrawn.append($0) },
            scheduleNotification: { phone.scheduled.append(($0, $1)) },
            cancelScheduledNotification: { phone.cancelled.append($0) },
            withdrawDeliveredAlerts: { phone.sweeps += 1 },
            reclaimAudioSession: {
                phone.reclaims += 1
                await phone.gate?.wait()
                if let first = phone.reclaimWorksFromTry { return phone.reclaims >= first }
                return phone.reclaimAnswer
            }
        )
        viewModel.callEndGrace = .zero
        viewModel.reclaimRetryDelays = []
        return viewModel
    }

    private func door(_ identifier: String = "siren") -> SoundAlert {
        SoundAlert(event: SoundEvent(identifier: identifier, name: "Siren", importance: .critical, systemImage: "bell"), confidence: 0.9, timestamp: 0)
    }

    @Test("alerts posted while the phone was away are taken off the lock screen when she opens the app")
    func withdrawsSoundAlertsOnReturn() async throws {
        let phone = Phone(reclaimAnswer: true)
        let viewModel = makeViewModel(phone: phone)
        await viewModel.start()
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.pipeline.onSoundAlert?(door())
        let posted = try #require(phone.posted.first { $0.threadIdentifier == "sounds" })
        #expect(phone.withdrawn.isEmpty)

        viewModel.sceneActivityChanged(isActive: true)
        #expect(phone.withdrawn.contains(posted.identifier))
        let count = phone.withdrawn.count
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.sceneActivityChanged(isActive: true)
        #expect(phone.withdrawn.count == count)
    }

    @Test("the first recovery clears a previous run's stopped notice once, even while away", arguments: [true, false], [true, false])
    func clearsOldStopAfterRecovery(notificationsEnabled: Bool, active: Bool) async {
        let phone = Phone(reclaimAnswer: true)
        let viewModel = makeViewModel(phone: phone)
        viewModel.notifyWhenInBackground = notificationsEnabled
        #expect(viewModel.takeFirstAppearance())
        viewModel.sceneActivityChanged(isActive: true)
        viewModel.sceneActivityChanged(isActive: active)
        #expect(phone.cancelled.isEmpty)

        await viewModel.start()
        #expect(await eventually { phone.cancelled == [StoppedCaptionsNotice.identifier] })
        viewModel.sceneActivityChanged(isActive: true)
        viewModel.sceneActivityChanged(isActive: false)
        #expect(phone.cancelled == [StoppedCaptionsNotice.identifier])
        #expect(phone.posted.isEmpty)
        #expect(phone.scheduled.isEmpty)
    }

    @Test("a stop posted before the first recovery stays under the current run's control")
    func keepsCurrentStopUntilRecovery() async {
        let phone = Phone(reclaimAnswer: true)
        let engine = FakeEngine(availability: .unavailable(.modelDownloadFailed, "offline"))
        let viewModel = makeViewModel(phone: phone, engine: engine)
        #expect(viewModel.takeFirstAppearance())
        viewModel.sceneActivityChanged(isActive: false)
        await viewModel.start()
        #expect(await eventually { phone.posted.first?.identifier == StoppedCaptionsNotice.identifier })
        #expect(phone.withdrawn.isEmpty)
        #expect(phone.cancelled.isEmpty)

        engine.availability = .available
        await viewModel.start()
        #expect(viewModel.phase.isListening)
        #expect(await eventually { phone.withdrawn == [StoppedCaptionsNotice.identifier] })
        viewModel.sceneActivityChanged(isActive: true)
        #expect(phone.cancelled.isEmpty)
    }

    @Test("coming back also sweeps alerts an earlier run of the app left, even when this run posted none")
    func sweepsLeftoverAlertsOnReturn() async {
        let phone = Phone(reclaimAnswer: true)
        let viewModel = makeViewModel(phone: phone)
        await viewModel.start()
        viewModel.sceneActivityChanged(isActive: false)
        #expect(phone.sweeps == 0)
        viewModel.sceneActivityChanged(isActive: true)
        #expect(phone.sweeps == 1)
    }

    @Test("a name notification is taken off the lock screen too")
    func withdrawsKeywordAlertsOnReturn() async throws {
        let phone = Phone(reclaimAnswer: true)
        let viewModel = makeViewModel(phone: phone)
        await viewModel.start()
        viewModel.sceneActivityChanged(isActive: false)
        let hit = KeywordHit(
            segmentID: UUID(),
            match: KeywordMatch(alertID: UUID(), phrase: "Dana", matchedText: "Dana", wordIndex: 0),
            timestamp: 0
        )
        let segment = TranscriptSegment(id: hit.segmentID, text: "Dana come here", isCommitted: true, speakerClusterID: nil, startTimestamp: 0, lastUpdateTimestamp: 1)
        viewModel.pipeline.onKeywordHits?([hit], segment)
        let posted = try #require(phone.posted.first { $0.threadIdentifier == "keywords" })

        viewModel.sceneActivityChanged(isActive: true)
        #expect(phone.withdrawn.contains(posted.identifier))
    }

    @Test("an alert raised while the app is on screen posts nothing and has nothing to withdraw")
    func activeAlertsAreNotTracked() async {
        let phone = Phone(reclaimAnswer: true)
        let viewModel = makeViewModel(phone: phone)
        await viewModel.start()
        viewModel.sceneActivityChanged(isActive: true)
        viewModel.pipeline.onSoundAlert?(door())
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.sceneActivityChanged(isActive: true)
        #expect(phone.posted.isEmpty)
        #expect(phone.withdrawn.isEmpty)
    }

    private final class BuildCount: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func add() { lock.withLock { value += 1 } }
    }

    private func modelViewModel(failing: Bool, builds: BuildCount, modelStore: WhisperModelStore? = nil) -> LiveCaptionViewModel {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-choose-\(UUID())", isDirectory: true)
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in
                builds.add()
                return failing ? FakeEngine(availability: .unavailable(.modelDownloadFailed, "offline")) : FakeEngine()
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        return LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathExtension("json")),
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: directory),
            modelStore: modelStore
        )
    }

    @Test("a download that fails after hand-picking a model shows on that model's row, and trying again clears it")
    func pickedModelDownloadFailureIsShown() async {
        let blocker = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-blocked-\(UUID())")
        FileManager.default.createFile(atPath: blocker.path, contents: Data())
        let store = WhisperModelStore(downloadBase: blocker.appendingPathComponent("models", isDirectory: true))
        let viewModel = modelViewModel(failing: false, builds: BuildCount(), modelStore: store)
        let before = viewModel.settings.whisperModelVariant
        let other = WhisperModelCatalog.options.map(\.variant).first { $0 != before }!

        _ = await viewModel.modelRowTapped(other, isInstalled: false)
        #expect(viewModel.settings.whisperModelVariant == other)
        #expect(await eventually { viewModel.failedModelDownloads.hasFailed(other) })
        #expect(!viewModel.failedModelDownloads.hasFailed(before))

        viewModel.clearModelDownloadFailure(other)
        #expect(!viewModel.failedModelDownloads.hasFailed(other))
    }

    @Test("tapping the selected model whose download failed tries the download again")
    func chosenModelRetriesFailedDownload() async {
        let engine = FakeEngine(availability: .unavailable(.modelDownloadFailed, "offline"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-choose-\(UUID())", isDirectory: true)
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathExtension("json")),
            pipeline: CaptionPipeline(
                audio: FakeAudioCapturer(),
                engineFactory: { _ in engine },
                embedder: FakeEmbedder(),
                recovery: .disabled,
                audioWatchdog: .disabled
            ),
            historyStore: TranscriptHistoryStore(directoryURL: directory)
        )
        await viewModel.start()
        #expect(viewModel.pipeline.phase.failure?.engineUnavailability?.kind == .modelDownloadFailed)

        engine.availability = .available
        let needsConfirmation = await viewModel.modelRowTapped(viewModel.settings.whisperModelVariant, isInstalled: false)
        #expect(!needsConfirmation)
        #expect(viewModel.pipeline.phase.isListening)
    }

    @Test("tapping the selected model while captions work does nothing")
    func chosenModelHealthyDoesNothing() async {
        let builds = BuildCount()
        let viewModel = modelViewModel(failing: false, builds: builds)
        await viewModel.start()
        let before = builds.count

        _ = await viewModel.modelRowTapped(viewModel.settings.whisperModelVariant, isInstalled: true)
        #expect(builds.count == before)
    }

    @Test("tapping an uninstalled model while listening asks first and changes nothing")
    func uninstalledModelWhileListeningAsksFirst() async {
        let viewModel = modelViewModel(failing: false, builds: BuildCount())
        await viewModel.start()
        let before = viewModel.settings.whisperModelVariant
        let other = WhisperModelCatalog.options.map(\.variant).first { $0 != before }!

        let needsConfirmation = await viewModel.modelRowTapped(other, isInstalled: false)
        #expect(needsConfirmation)
        #expect(viewModel.settings.whisperModelVariant == before)
    }

    @Test("tapping another model still switches to it")
    func chosenOtherModelSwitches() async {
        let viewModel = modelViewModel(failing: false, builds: BuildCount())
        await viewModel.start()
        let other = WhisperModelCatalog.options.map(\.variant).first { $0 != viewModel.settings.whisperModelVariant }!

        let needsConfirmation = await viewModel.modelRowTapped(other, isInstalled: true)
        #expect(!needsConfirmation)
        #expect(viewModel.settings.whisperModelVariant == other)
    }

    @Test("a microphone still held right after the call is tried again, and captions return with the phone still locked", .timeLimit(.minutes(1)))
    func retriesAfterCall() async {
        let phone = Phone(reclaimAnswer: false)
        phone.reclaimWorksFromTry = 3
        let viewModel = makeViewModel(phone: phone)
        viewModel.reclaimRetryDelays = [.milliseconds(10), .milliseconds(10), .milliseconds(10)]
        await viewModel.start()
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.systemInterruptionChanged(began: true)
        viewModel.phoneCallsChanged(inProgress: true)
        viewModel.phoneCallsChanged(inProgress: false)
        await viewModel.finishReclaimAfterCall()

        #expect(phone.reclaims == 3)
        #expect(viewModel.isInterruptedBySystem == false)
    }

    @Test("a new call during the retries stops them", .timeLimit(.minutes(1)))
    func newCallStopsRetries() async {
        let phone = Phone(reclaimAnswer: false)
        let viewModel = makeViewModel(phone: phone)
        viewModel.reclaimRetryDelays = [.seconds(30)]
        await viewModel.start()
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.systemInterruptionChanged(began: true)
        viewModel.phoneCallsChanged(inProgress: true)
        viewModel.phoneCallsChanged(inProgress: false)
        #expect(await eventually { phone.reclaims == 1 })
        viewModel.phoneCallsChanged(inProgress: true)
        await viewModel.finishReclaimAfterCall()

        #expect(phone.reclaims == 1)
        #expect(viewModel.isInterruptedBySystem)
    }

    @Test("after a call iOS never ended, running captions take the microphone back by themselves")
    func reclaimsAfterCall() async {
        let phone = Phone(reclaimAnswer: true)
        let viewModel = makeViewModel(phone: phone)
        await viewModel.start()
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.systemInterruptionChanged(began: true)
        viewModel.phoneCallsChanged(inProgress: true)
        #expect(phone.reclaims == 0)

        viewModel.phoneCallsChanged(inProgress: false)
        await viewModel.finishReclaimAfterCall()

        #expect(phone.reclaims == 1)
        #expect(viewModel.isInterruptedBySystem == false)
        #expect(phone.posted.isEmpty)
    }

    @Test("when the microphone can't be taken back she is told once, and the notice goes once captions return")
    func tellsWhenStuck() async {
        let phone = Phone(reclaimAnswer: false)
        let viewModel = makeViewModel(phone: phone)
        await viewModel.start()
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.systemInterruptionChanged(began: true)
        viewModel.phoneCallsChanged(inProgress: true)
        viewModel.phoneCallsChanged(inProgress: false)
        await viewModel.finishReclaimAfterCall()

        #expect(viewModel.isInterruptedBySystem)
        #expect(phone.posted.map(\.identifier) == [StoppedCaptionsNotice.identifier])
        #expect(phone.withdrawn.isEmpty)

        // She opens the app from the notification; now it works.
        phone.reclaimAnswer = true
        viewModel.sceneActivityChanged(isActive: true)
        #expect(await eventually { viewModel.isInterruptedBySystem == false })
        #expect(phone.posted.count == 1)
        #expect(phone.withdrawn == [StoppedCaptionsNotice.identifier])
    }

    @Test("sounds only waiting for a call is named in the stuck notice, unless sound alerts were turned off", .timeLimit(.minutes(1)), arguments: [true, false])
    func tellsWhenWaitingSoundsAreStuck(alertsEnabled: Bool) async throws {
        let phone = Phone(reclaimAnswer: false)
        let viewModel = makeViewModel(phone: phone, soundDetector: FakeSoundDetector())
        defer { viewModel.pipeline.stop() }
        viewModel.soundAlertPreferences.isEnabled = true
        viewModel.notifyWhenInBackground = true
        await viewModel.start()
        viewModel.sceneActivityChanged(isActive: true)
        viewModel.systemInterruptionChanged(began: true)
        viewModel.phoneCallsChanged(inProgress: true)
        await viewModel.listenForSoundsOnly()
        try #require(viewModel.pipeline.soundsOnlyWaitsForCall && viewModel.phase.isListening)
        viewModel.soundAlertPreferences.isEnabled = alertsEnabled
        viewModel.sceneActivityChanged(isActive: false)
        #expect(phone.posted.isEmpty)
        #expect(phone.scheduled.isEmpty)

        viewModel.phoneCallsChanged(inProgress: false)
        await viewModel.finishReclaimAfterCall()

        let cause: StoppedCaptionsNotice.Cause = alertsEnabled ? .soundAlertsStoppedAfterCall : .callEnded
        #expect(phone.posted == [StoppedCaptionsNotice.content(for: cause)])
    }

    @Test("another app holding the microphone while sounds only waits is told as sound alerts paused", arguments: [false, true])
    func otherAppWhileSoundsWait(captionsRunning: Bool) async throws {
        let phone = Phone(reclaimAnswer: false)
        let viewModel = makeViewModel(phone: phone, soundDetector: FakeSoundDetector())
        defer { viewModel.pipeline.stop() }
        viewModel.soundAlertPreferences.isEnabled = true
        viewModel.notifyWhenInBackground = true
        if captionsRunning { await viewModel.start() }
        viewModel.sceneActivityChanged(isActive: true)
        viewModel.systemInterruptionChanged(began: true)
        await viewModel.listenForSoundsOnly()
        try #require(viewModel.pipeline.soundsOnlyWaitsForCall)
        viewModel.sceneActivityChanged(isActive: false)

        #expect(phone.scheduled.map(\.content) == [StoppedCaptionsNotice.content(for: .soundAlertsPausedByAnotherApp)])
        #expect(phone.posted.isEmpty)
    }

    @Test("coming back while another app still records keeps sound alerts waiting, and doesn't call it a phone call")
    func soundsWaitForARecordingApp() async throws {
        let phone = Phone(reclaimAnswer: false)
        let viewModel = makeViewModel(phone: phone, soundDetector: FakeSoundDetector())
        defer { viewModel.pipeline.stop() }
        viewModel.soundAlertPreferences.isEnabled = true
        viewModel.notifyWhenInBackground = true
        await viewModel.start()
        await viewModel.listenForSoundsOnly()
        try #require(viewModel.isListeningForSoundsOnly && viewModel.phase == .paused)
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.systemInterruptionChanged(began: true)
        viewModel.sceneActivityChanged(isActive: true)
        try #require(await eventually { phone.reclaims == 1 })
        try await Task.sleep(for: .milliseconds(300))
        #expect(viewModel.isInterruptedBySystem)
        viewModel.sceneActivityChanged(isActive: false)
        #expect(phone.posted.isEmpty)
        #expect(Set(phone.scheduled.map(\.content.identifier)).count <= 1)

        phone.reclaimAnswer = true
        viewModel.sceneActivityChanged(isActive: true)
        #expect(await eventually { !viewModel.isInterruptedBySystem })
    }

    @Test("another app taking the microphone with the phone put away schedules one notice for a minute later, and the microphone coming back cancels it")
    func otherAppSchedulesNotice() async {
        let phone = Phone(reclaimAnswer: true)
        let viewModel = makeViewModel(phone: phone)
        await viewModel.start()
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.systemInterruptionChanged(began: true)

        #expect(phone.scheduled.map(\.content.identifier) == [StoppedCaptionsNotice.identifier])
        #expect(phone.scheduled.first?.delay == StoppedCaptionsNotice.otherAppDelay)
        #expect(phone.posted.isEmpty)

        viewModel.systemInterruptionChanged(began: false)
        #expect(phone.cancelled == [StoppedCaptionsNotice.identifier])
    }

    @Test("a call whose end is reported before the interruption it caused is still the call's: nothing scheduled, the microphone asked for back")
    func lateInterruptionAfterCall() async {
        let phone = Phone(reclaimAnswer: true)
        let viewModel = makeViewModel(phone: phone)
        await viewModel.start()
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.phoneCallsChanged(inProgress: true)
        viewModel.phoneCallsChanged(inProgress: false)
        viewModel.systemInterruptionChanged(began: true)
        await viewModel.finishReclaimAfterCall()

        #expect(phone.scheduled.isEmpty)
        #expect(phone.reclaims == 1)
        #expect(viewModel.isInterruptedBySystem == false)
    }

    @Test("a call that takes the microphone schedules nothing, and one that shows up just after the interruption cancels what was scheduled")
    func callIsNotOtherApp() async {
        let phone = Phone(reclaimAnswer: true)
        let viewModel = makeViewModel(phone: phone)
        await viewModel.start()
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.systemInterruptionChanged(began: true)
        viewModel.phoneCallsChanged(inProgress: true)

        #expect(phone.cancelled == [StoppedCaptionsNotice.identifier])
        #expect(phone.withdrawn.isEmpty)
    }

    @Test("opening the app cancels the scheduled notice, and captions paused on purpose schedule none")
    func otherAppNoticeCancelledOnOpen() async {
        let phone = Phone(reclaimAnswer: false)
        let viewModel = makeViewModel(phone: phone)
        await viewModel.start()
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.systemInterruptionChanged(began: true)
        viewModel.sceneActivityChanged(isActive: true)
        #expect(phone.scheduled.count == 1)
        #expect(phone.cancelled == [StoppedCaptionsNotice.identifier])

        await viewModel.togglePause()
        viewModel.systemInterruptionChanged(began: false)
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.systemInterruptionChanged(began: true)
        #expect(phone.scheduled.count == 1)
    }

    @Test("captions paused before the call leave the audio session and her notifications alone")
    func pausedLeftAlone() async {
        let phone = Phone(reclaimAnswer: true)
        let viewModel = makeViewModel(phone: phone)
        await viewModel.start()
        await viewModel.togglePause()
        #expect(viewModel.phase == .paused)
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.systemInterruptionChanged(began: true)
        viewModel.phoneCallsChanged(inProgress: true)
        viewModel.phoneCallsChanged(inProgress: false)
        await viewModel.finishReclaimAfterCall()

        #expect(phone.reclaims == 0)
        #expect(phone.posted.isEmpty)
        // The call is over: the status can offer to resume again.
        #expect(viewModel.isInterruptedBySystem == false)
        #expect(viewModel.phase == .paused)
    }

    @Test("A refused cloud key keeps the reason and warns only about enabled sound alerts", arguments: [true, false])
    func rejectedKeyAndSoundAlerts(enabled: Bool) async throws {
        let phone = Phone(reclaimAnswer: true)
        let engine = FakeEngine()
        let viewModel = makeViewModel(phone: phone, engine: engine)
        viewModel.soundAlertPreferences.isEnabled = enabled
        viewModel.notifyWhenInBackground = true
        await viewModel.start()
        viewModel.sceneActivityChanged(isActive: false)
        engine.endStream(throwing: CloudSpeechError.keyRejected)

        #expect(await eventually { phone.posted.count == 1 })
        let notice = try #require(phone.posted.first)
        let failure = try #require(viewModel.phase.failure)
        #expect(failure.engineUnavailability?.kind == .cloudKeyNeeded)
        let original = StoppedCaptionsNotice.content(for: .failed(failure))
        let warning = StoppedCaptionsNotice.content(for: .soundAlertsStopped).title
        #expect(notice.title == original.title)
        #expect(notice.body == (enabled ? warning + " · " + original.body : original.body))
        #expect(!viewModel.isListeningForSoundsOnly)
        await viewModel.stopCaptions(byHand: true)
        #expect(viewModel.phase == .idle)
        #expect(phone.withdrawn.contains(StoppedCaptionsNotice.identifier))
        #expect(!viewModel.isListeningForSoundsOnly)
    }

    @Test("a failure nothing will retry, while the app is in the background, posts one notice")
    func failureInBackground() async {
        let phone = Phone(reclaimAnswer: true)
        let engine = FakeEngine()
        let viewModel = makeViewModel(phone: phone, engine: engine)
        await viewModel.start()
        viewModel.sceneActivityChanged(isActive: false)

        engine.endStream(throwing: TestError())

        #expect(await eventually { phone.posted.count == 1 })
        #expect(phone.posted.first?.identifier == StoppedCaptionsNotice.identifier)
    }

    @Test("captions that failed with the app open post the notice once the phone is put away, and only once")
    func failureBeforeBackground() async {
        let phone = Phone(reclaimAnswer: true)
        let engine = FakeEngine()
        let viewModel = makeViewModel(phone: phone, engine: engine)
        await viewModel.start()
        viewModel.sceneActivityChanged(isActive: true)
        engine.endStream(throwing: TestError())
        #expect(await eventually { viewModel.phase.failure != nil })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(phone.posted.isEmpty)

        viewModel.sceneActivityChanged(isActive: false)
        #expect(phone.posted.map(\.identifier) == [StoppedCaptionsNotice.identifier])

        // Opened while still failed: the status says it, so the notice goes.
        viewModel.sceneActivityChanged(isActive: true)
        #expect(phone.withdrawn == [StoppedCaptionsNotice.identifier])
        viewModel.sceneActivityChanged(isActive: false)
        #expect(phone.posted.count == 1)
    }

    @Test("a failure that will be retried posts nothing")
    func retriedFailureQuiet() async {
        let phone = Phone(reclaimAnswer: true)
        let engine = FakeEngine()
        let viewModel = makeViewModel(phone: phone, engine: engine, recovery: AutoRecoveryPolicy(glitchDelays: [30], downloadDelays: [], microphoneTailDelays: []))
        await viewModel.start()
        viewModel.sceneActivityChanged(isActive: false)

        engine.endStream(throwing: TestError())

        #expect(await eventually { viewModel.pipeline.scheduledRetry != nil })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(phone.posted.isEmpty)
    }
}

@Suite("LiveCaptionViewModel settings save errors")
@MainActor
struct LiveCaptionViewModelSettingsSaveTests {
    @Test("a settings save that fails is recorded for diagnostics, and cleared once a save works")
    func recordsFailure() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-save-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        // A file where the settings folder should be: saving can't create it.
        let blocker = base.appendingPathComponent("blocked")
        try Data("x".utf8).write(to: blocker)
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder())

        let broken = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: blocker.appendingPathComponent("ozen-settings.json")),
            pipeline: pipeline
        )
        broken.hapticOnSpeechResume = false
        #expect(broken.settingsSaveError != nil)

        let working = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: base.appendingPathComponent("ozen-settings.json")),
            pipeline: pipeline
        )
        working.hapticOnSpeechResume = false
        #expect(working.settingsSaveError == nil)
    }
}

@Suite("LiveCaptionViewModel starred lines")
@MainActor
struct LiveCaptionViewModelStarTests {
    @Test("starring a line saves it starred, unstarring clears it, and a new conversation starts with none")
    func starAndUnstar() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-star-\(UUID())", isDirectory: true)
        let history = TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            historyStore: history
        )
        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "כדור אחד בבוקר", isFinal: true, timestamp: Date().timeIntervalSince1970))
        await eventually { !viewModel.segments.isEmpty }
        guard let line = viewModel.segments.first else {
            Issue.record("no caption line arrived")
            return
        }

        viewModel.toggleStar(line)
        #expect(viewModel.starredSegmentIDs == [line.id])
        viewModel.persistHistory(ended: false)
        #expect(history.listSummaries().first?.starredCount == 1)

        viewModel.toggleStar(line)
        #expect(viewModel.starredSegmentIDs.isEmpty)
        viewModel.persistHistory(ended: false)
        #expect(history.listSummaries().first?.starredCount == 0)

        viewModel.toggleStar(line)
        viewModel.clearTranscript()
        #expect(viewModel.starredSegmentIDs.isEmpty)
    }
}

@Suite("LiveCaptionViewModel stars across a conversation break")
@MainActor
struct LiveCaptionViewModelStarAcrossBreakTests {
    @Test("a star on a line from before a quiet break is saved with that earlier conversation")
    func starGoesToEarlierConversation() async throws {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-star-break-\(UUID())", isDirectory: true)
        let history = TranscriptHistoryStore(directoryURL: directory)
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathExtension("json")),
            pipeline: pipeline,
            historyStore: history
        )
        await viewModel.start()

        let longAgo = Date().timeIntervalSince1970 - 30 * 60
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "הרופא אמר כדור אחד", isFinal: true, timestamp: longAgo))
        await eventually { !viewModel.segments.isEmpty }
        #expect(viewModel.checkForConversationBreak())
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "ערב טוב", isFinal: true, timestamp: Date().timeIntervalSince1970))
        await eventually { viewModel.segments.count >= 2 }

        viewModel.toggleStar(viewModel.segments[0])
        // A save that must finish now waits behind the star's background save.
        viewModel.persistHistory(ended: false)

        let summaries = history.listSummaries()
        #expect(summaries.count == 2)
        let earlier = summaries.first { $0.preview == "הרופא אמר כדור אחד" }
        let later = summaries.first { $0.preview == "ערב טוב" }
        #expect(earlier?.starredCount == 1)
        #expect(earlier?.endedAt != nil)
        #expect(later?.starredCount == 0)
        #expect(later?.segmentCount == 1)
    }
}

@Suite("LiveCaptionViewModel ask to repeat")
@MainActor
struct LiveCaptionViewModelAskToRepeatTests {
    @Test("asking to repeat says the request aloud and pauses captions so the phone doesn't caption itself")
    func asksAloud() async {
        let synthesizer = FakeSynthesizer()
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-repeat-\(UUID())", isDirectory: true)
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            synthesizer: synthesizer
        )
        await viewModel.start()
        #expect(pipeline.phase.isListening)

        viewModel.askToRepeat()

        #expect(synthesizer.requests.last == LiveCaptionViewModel.repeatRequest)
        #expect(pipeline.phase == .paused)
    }

    @Test("asking to repeat at a muted or very quiet phone says nobody may hear it, and still speaks")
    func saysWhenTheVolumeIsOff() async {
        let synthesizer = FakeSynthesizer()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-repeat-quiet-\(UUID())", isDirectory: true)
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            synthesizer: synthesizer
        )
        var volume: Float = 0
        viewModel.outputVolume = { volume }

        viewModel.askToRepeat()
        #expect(viewModel.repeatNotHeard == SpeakingVolume.notice(outputVolume: 0))
        #expect(viewModel.repeatNotHeard != nil)
        #expect(synthesizer.requests.last == LiveCaptionViewModel.repeatRequest)

        volume = 0.0625
        viewModel.askToRepeat()
        #expect(viewModel.repeatNotHeard == SpeakingVolume.notice(outputVolume: 0.0625))

        volume = 0.5
        viewModel.askToRepeat()
        #expect(viewModel.repeatNotHeard == nil)

        volume = 0
        viewModel.askToRepeat()
        viewModel.dismissRepeatNotHeard()
        #expect(viewModel.repeatNotHeard == nil)
    }
}

@Suite("LiveCaptionViewModel startup work")
@MainActor
struct LiveCaptionViewModelStartupTests {
    @Test("the sound classifier's labels are read in the background after launch, not while building the screen")
    func labelsLoadInBackground() async {
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-startup-\(UUID())", isDirectory: true)
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            loadKnownSoundIdentifiers: { ["door_bell", "siren"] }
        )
        // Not read yet: building the view model didn't wait for it.
        #expect(viewModel.knownSoundIdentifiers == nil)

        // Waits on the load itself rather than a clock: a busy simulator can
        // take longer than any fixed deadline to run a utility-priority task.
        await viewModel.finishLoadingSoundIdentifiers()
        #expect(viewModel.knownSoundIdentifiers == ["door_bell", "siren"])
    }
}

@Suite("LiveCaptionViewModel deleting conversations")
@MainActor
struct LiveCaptionViewModelDeleteConversationTests {
    private func makeViewModel(
        in directory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-delete-\(UUID())", isDirectory: true)
    ) -> (LiveCaptionViewModel, FakeEngine, TranscriptHistoryStore) {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let history = TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            historyStore: history
        )
        return (viewModel, engine, history)
    }

    private func say(_ text: String, at timestamp: TimeInterval, into engine: FakeEngine, until viewModel: LiveCaptionViewModel, count: Int) async {
        engine.emit(TranscriptToken(utteranceID: UUID(), text: text, isFinal: true, timestamp: timestamp))
        await eventually { viewModel.segments.count >= count }
    }

    @Test("orderly termination saves the lines heard after the app went into the background")
    func terminationSavesSinceBackground() async throws {
        let (viewModel, engine, history) = makeViewModel()
        viewModel.closingSaveWait = 30
        await viewModel.start()
        let now = Date().timeIntervalSince1970
        await say("First line", at: now - 10, into: engine, until: viewModel, count: 1)
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.persistHistory(ended: false)
        let earlier = try #require(history.listSummaries().first)
        #expect(earlier.endedAt == nil)
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "Last line", isFinal: false, timestamp: now))
        #expect(await eventually { viewModel.segments.last?.text == "Last line" })
        #expect(viewModel.phase.isListening)

        viewModel.appWillTerminate()

        let saved = try #require(history.load(id: earlier.id))
        #expect(saved.segments.map(\.text) == ["First line", "Last line"])
        #expect(saved.endedAt != nil)
        #expect(history.listSummaries().count == 1)
    }

    @Test("closing the app waits for a save that takes more than a second", .timeLimit(.minutes(1)))
    func terminationWaitsForSlowSave() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-closing-\(UUID())", isDirectory: true)
        let (viewModel, engine, history) = makeViewModel(in: directory)
        #expect((2...4).contains(viewModel.closingSaveWait))
        viewModel.closingSaveWait = 30
        let other = UUID()
        try history.save(TranscriptSessionRecord(
            id: other, startedAt: 1, endedAt: 2, engine: .whisperKit, modelVariant: nil, inputName: nil,
            segments: [SavedSegment(id: UUID(), text: "Before", speakerName: nil, speakerClusterID: nil, startTimestamp: 1, isCommitted: true)]
        ))
        await viewModel.start()
        await say("Last line", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        // An edit of another conversation holds the store past the first
        // second of closing, as a slow phone would.
        let editing = OSAllocatedUnfairLock(initialState: false)
        let closing = DispatchSemaphore(value: 0)
        defer { closing.signal() }
        var slow = history
        slow.betweenPatchReadAndWrite = {
            editing.withLock { $0 = true }
            closing.wait()
            Thread.sleep(forTimeInterval: 1.5)
        }
        let edit = slow
        Thread.detachNewThread { try? edit.rename(id: other, title: "Visit") }
        try #require(await eventually { editing.withLock { $0 } })

        closing.signal()
        viewModel.appWillTerminate()

        // Read from the disk at once: asking the store would wait for the save.
        let saved = try FileManager.default.contentsOfDirectory(at: directory.appendingPathComponent("history"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" && $0.deletingPathExtension().lastPathComponent != other.uuidString }
            .map { try JSONDecoder().decode(TranscriptSessionRecord.self, from: Data(contentsOf: $0)) }
        #expect(saved.map { $0.segments.map(\.text) } == [["Last line"]])
        #expect(saved.first?.endedAt != nil)
    }

    @Test("termination leaves deleted and private lines on screen only")
    func terminationRespectsDeletionAndSavingOff() async throws {
        let (viewModel, engine, history) = makeViewModel()
        await viewModel.start()
        let now = Date().timeIntervalSince1970
        await say("Deleted", at: now - 20, into: engine, until: viewModel, count: 1)
        viewModel.persistHistory(ended: false)
        let deleted = try #require(history.listSummaries().first)
        try await viewModel.deleteConversation(id: deleted.id)
        viewModel.saveHistory = false
        await say("Private", at: now - 10, into: engine, until: viewModel, count: 2)
        viewModel.saveHistory = true
        await say("Save this", at: now, into: engine, until: viewModel, count: 3)

        viewModel.appWillTerminate()

        #expect(viewModel.segments.count == 3)
        #expect(history.load(id: deleted.id) == nil)
        let sessions = history.listSummaries()
        #expect(sessions.count == 1)
        let saved = try #require(sessions.first)
        #expect(history.load(id: saved.id)?.segments.map(\.text) == ["Save this"])
    }

    @Test("termination while saving is off keeps the last words private")
    func terminationWithSavingOff() async {
        let (viewModel, engine, history) = makeViewModel()
        viewModel.saveHistory = false
        await viewModel.start()
        await say("Private", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        #expect(!viewModel.segments.isEmpty)
        viewModel.appWillTerminate()
        #expect(history.listSummaries().isEmpty)
    }

    @Test("deleting the conversation still being captioned keeps it deleted through autosaves and stopping")
    func deleteLiveConversation() async throws {
        let (viewModel, engine, history) = makeViewModel()
        await viewModel.start()
        await say("סוד בינינו", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        viewModel.persistHistory(ended: false)
        let saved = try #require(history.listSummaries().first)

        try await viewModel.deleteConversation(id: saved.id)
        viewModel.persistHistory(ended: false, inBackground: true)
        await viewModel.togglePause()
        #expect(history.listSummaries().isEmpty)
        // The words stay on screen; only the saved copy is gone.
        #expect(viewModel.segments.count == 1)

        await viewModel.togglePause()
        await say("מה שלומך", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 2)
        viewModel.persistHistory(ended: false)
        let next = history.listSummaries()
        #expect(next.count == 1)
        #expect(next.first?.id != saved.id)
        #expect(next.first?.preview == "מה שלומך")
        #expect(next.first?.segmentCount == 1)
    }

    @Test("starring a line from an earlier, deleted conversation doesn't bring it back")
    func starOnDeletedEarlierConversation() async throws {
        let (viewModel, engine, history) = makeViewModel()
        await viewModel.start()
        await say("הרופא אמר כדור אחד", at: Date().timeIntervalSince1970 - 30 * 60, into: engine, until: viewModel, count: 1)
        #expect(viewModel.checkForConversationBreak())
        await say("ערב טוב", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 2)
        viewModel.persistHistory(ended: false)
        let earlier = try #require(history.listSummaries().first(where: { $0.preview == "הרופא אמר כדור אחד" }))

        try await viewModel.deleteConversation(id: earlier.id)
        viewModel.toggleStar(viewModel.segments[0])
        viewModel.persistHistory(ended: false)

        let summaries = history.listSummaries()
        #expect(summaries.count == 1)
        #expect(summaries.first?.preview == "ערב טוב")
    }

    @Test("naming a voice after a quiet break renames it in the earlier conversation's saved copy too")
    func nameReachesClosedConversation() async throws {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-names-\(UUID())", isDirectory: true)
        let history = TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            historyStore: history
        )
        await viewModel.start()
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.speakerClusters.count == 1 })
        await say("the doctor said one pill", at: Date().timeIntervalSince1970 - 30 * 60, into: engine, until: viewModel, count: 1)
        #expect(viewModel.segments.first?.speakerClusterID != nil)
        #expect(viewModel.checkForConversationBreak())
        let earlier = try #require(history.listSummaries().first)
        #expect(history.load(id: earlier.id)?.segments.first?.speakerName != "Dr. Cohen")

        viewModel.nameSpeaker(of: viewModel.segments[0], name: "Dr. Cohen")
        viewModel.waitForHistorySaves()

        #expect(history.load(id: earlier.id)?.segments.first?.speakerName == "Dr. Cohen")
    }

    private func savedPeople(_ people: [SpeakerProfile]) throws -> (LiveCaptionViewModel, FakeEngine, FakeAudioCapturer, TranscriptHistoryStore, SettingsStore) {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-people-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let history = TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        let store = SettingsStore(fileURL: directory.appendingPathComponent("settings.json"))
        var settings = AppSettings.default
        settings.speakerProfiles = people
        try store.save(settings)
        return (LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history), engine, audio, history, store)
    }

    @Test("an old line moved to another saved person says it saved, saves no voice print, and its closed conversation follows")
    func oldLineMovedToASavedPerson() async throws {
        let (viewModel, engine, audio, history, _) = try savedPeople([
            SpeakerProfile(name: "Dana", embedding: [1, 0, 0]), SpeakerProfile(name: "Yossi", embedding: [0, 1, 0]),
        ])
        await viewModel.start()
        let heard = viewModel.pipeline.stats.audioChunksReceived
        audio.push([Float](repeating: 0.5, count: 24_000))
        audio.push([0])
        #expect(await eventually { viewModel.pipeline.stats.audioChunksReceived == heard + 2 })
        await say("the doctor said one pill", at: Date().timeIntervalSince1970 - 30 * 60, into: engine, until: viewModel, count: 1)
        #expect(viewModel.displayName(for: viewModel.segments[0]) == "Dana")
        #expect(viewModel.checkForConversationBreak())
        let earlier = try #require(history.listSummaries().first)

        #expect(viewModel.nameSpeaker(of: viewModel.segments[0], name: "Yossi"))
        viewModel.waitForHistorySaves()

        #expect(viewModel.displayName(for: viewModel.segments[0]) == "Yossi")
        #expect(history.load(id: earlier.id)?.segments.map(\.speakerName) == ["Yossi"])
        #expect(viewModel.settings.speakerProfiles.map(\.name) == ["Dana", "Yossi"])

        #expect(!viewModel.nameSpeaker(of: viewModel.segments[0], name: "Moshe Cohen"))
        viewModel.waitForHistorySaves()
        #expect(history.load(id: earlier.id)?.segments.map(\.speakerName) == ["Yossi"])
        #expect(viewModel.settings.speakerProfiles.map(\.name) == ["Dana", "Yossi"])
    }

    @Test("a closed conversation keeps every other line's label when one voice in it is named, renamed, joined to another person and deleted")
    func closedConversationKeepsTheOtherLabels() async throws {
        let (viewModel, engine, audio, history, _) = try savedPeople([])
        await viewModel.start()
        let start = Date().timeIntervalSince1970 - 30 * 60
        for (index, level) in [Float(0.5), -0.5].enumerated() {
            let heard = viewModel.pipeline.stats.audioChunksReceived
            audio.push([Float](repeating: level, count: 24_000))
            audio.push([0])
            #expect(await eventually { viewModel.pipeline.stats.audioChunksReceived == heard + 2 })
            await say("line \(index)", at: start, into: engine, until: viewModel, count: index + 1)
        }
        #expect(viewModel.checkForConversationBreak())
        let earlier = try #require(history.listSummaries().first)
        func labels() -> [String?]? {
            viewModel.waitForHistorySaves()
            return history.load(id: earlier.id)?.segments.map(\.speakerName)
        }
        let second = EmbeddingClusterer.genericName(number: 2)
        #expect(labels() == [EmbeddingClusterer.genericName(number: 1), second])

        #expect(viewModel.nameSpeaker(of: viewModel.segments[0], name: "Dana"))
        #expect(labels() == ["Dana", second])
        viewModel.renameProfile(id: viewModel.settings.speakerProfiles[0].id, to: "Daniela")
        #expect(labels() == ["Daniela", second])
        #expect(viewModel.enroll(name: "Rina", samples: [Float](repeating: 0.25, count: 96_000)))
        viewModel.renameProfile(id: viewModel.settings.speakerProfiles[0].id, to: "Rina")
        #expect(labels() == ["Rina", second])
        viewModel.removeSpeaker(named: "Rina")
        #expect(labels()?.last == second)
        #expect(labels()?.contains("Rina") == false)
    }

    @Test("another recording of a person who isn't captioned, and a line named after them, stay hidden; a new person is shown")
    func newPrintsOfAHiddenPersonAreHidden() async throws {
        let (viewModel, engine, audio, _, store) = try savedPeople([SpeakerProfile(name: "Mom", embedding: [0, 0, 1], hidden: true)])
        #expect(viewModel.enroll(name: "Mom", samples: [Float](repeating: 0.25, count: 96_000)))
        await viewModel.start()
        let heard = viewModel.pipeline.stats.audioChunksReceived
        audio.push([Float](repeating: 0.5, count: 24_000))
        audio.push([0])
        #expect(await eventually { viewModel.pipeline.stats.audioChunksReceived == heard + 2 })
        await say("good morning", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        #expect(viewModel.nameSpeaker(of: viewModel.segments[0], name: "Mom"))
        #expect(viewModel.enroll(name: "Dana", samples: [Float](repeating: -0.5, count: 96_000)))

        let saved = store.load().speakerProfiles
        #expect(saved.map(\.name) == ["Mom", "Mom", "Mom", "Dana"])
        #expect(saved.map(\.hidden) == [true, true, true, false])

        viewModel.renameProfile(id: saved[0].id, to: "Mother")
        #expect(SavedSpeaker.grouping(store.load().speakerProfiles).map(\.isHidden) == [true, false])
        viewModel.renameProfile(id: saved[0].id, to: "Dana")
        #expect(SavedSpeaker.grouping(store.load().speakerProfiles).map(\.isHidden) == [false])
    }

    @Test("renaming an already-named speaker updates its saved profile instead of adding a duplicate")
    func renamingSpeakerDoesNotDuplicateProfile() async throws {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-rename-\(UUID())", isDirectory: true)
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        )
        await viewModel.start()
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.speakerClusters.count == 1 })
        await say("שלום", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        #expect(viewModel.segments.first?.speakerClusterID != nil)

        viewModel.nameSpeaker(of: viewModel.segments[0], name: "Dana")
        #expect(viewModel.settings.speakerProfiles.count == 1)

        viewModel.nameSpeaker(of: viewModel.segments[0], name: "Danna")
        #expect(viewModel.settings.speakerProfiles.count == 1)
        #expect(viewModel.settings.speakerProfiles.first?.name == "Danna")
    }

    @Test("a name one letter from a saved person's asks first, and for this line only keeps that person as they were")
    func nearNameAsksFirst() async throws {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-rename-\(UUID())", isDirectory: true)
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        )
        await viewModel.start()
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.speakerClusters.count == 1 })
        await say("שלום", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        let line = try #require(viewModel.segments.first)
        #expect(viewModel.savedPersonRenamed(byNaming: line, as: "Noa") == nil)

        viewModel.nameSpeaker(of: line, name: "Noa")
        let named = try #require(viewModel.segments.first)
        #expect(viewModel.savedPersonRenamed(byNaming: named, as: "Noam") == "Noa")
        #expect(viewModel.savedPersonRenamed(byNaming: named, as: "Noa") == nil)
        #expect(viewModel.savedPersonRenamed(byNaming: named, as: "Yossi") == nil)

        #expect(viewModel.nameSpeaker(of: named, name: "Noam", onlyThisLine: true))
        #expect(Set(viewModel.settings.speakerProfiles.map(\.name)) == ["Noa", "Noam"])
        #expect(pipeline.speakerClusters.contains { $0.name == "Noa" })
    }

    @Test("naming a line whose voice the phone no longer has says it saved nothing, and a line it knows says it saved")
    func namingALineTooOldSaysSo() async throws {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-rename-\(UUID())", isDirectory: true)
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        )
        await viewModel.start()
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.speakerClusters.count == 1 })
        await say("שלום", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        var forgotten = viewModel.segments[0]
        forgotten.speakerClusterID = 9_999

        #expect(!viewModel.nameSpeaker(of: forgotten, name: "Rivka"))
        #expect(viewModel.settings.speakerProfiles.isEmpty)
        #expect(viewModel.nameSpeaker(of: viewModel.segments[0], name: "Dana"))
        #expect(viewModel.settings.speakerProfiles.map(\.name) == ["Dana"])
    }

    @Test("fixing a word says whether the line changed: not once the captions were cleared under the sheet")
    func wordFixSaysWhetherTheLineChanged() async throws {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-fixword-\(UUID())", isDirectory: true)
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        )
        await viewModel.start()
        await say("I saw aval today", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        pipeline.commitStaleSegments(now: Date().timeIntervalSince1970 + 1_000_000)
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        let line = viewModel.segments[0]

        #expect(viewModel.applyWordFix(WordFix(heard: "aval", written: "Avi"), always: false, toLine: line))
        #expect(viewModel.segments[0].text.contains("Avi"))
        viewModel.clearTranscript()
        #expect(!viewModel.applyWordFix(WordFix(heard: "today", written: "now"), always: false, toLine: line))
    }

    @Test("a fix that changed no line is not kept for next time, since the sheet says it was not saved")
    func wordFixThatChangedNothingIsNotKept() async throws {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-fixword-\(UUID())", isDirectory: true)
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        )
        await viewModel.start()
        await say("I saw aval today", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        pipeline.commitStaleSegments(now: Date().timeIntervalSince1970 + 1_000_000)
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        let line = viewModel.segments[0]
        viewModel.clearTranscript()

        #expect(!viewModel.applyWordFix(WordFix(heard: "aval", written: "Avital"), always: true, toLine: line))
        #expect(!viewModel.settings.wordFixes.contains { $0.written == "Avital" })
        #expect(!viewModel.settings.vocabulary.contains("Avital"))
    }

    @Test("Fix it every time with the list full fixes the line and keeps every saved fix: before, the last one in the list was dropped without a word")
    func wordFixWithAFullListDropsNothing() async throws {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-fixword-\(UUID())", isDirectory: true)
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-fixword-\(UUID()).json"))
        var saved = AppSettings.default
        saved.wordFixes = (0..<WordFixes.maximumFixes).map { WordFix(heard: "word\($0)", written: "Word \($0)") }
        try store.save(saved)
        let viewModel = LiveCaptionViewModel(
            settingsStore: store,
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        )
        let full = viewModel.wordFixes
        #expect(full.count == WordFixes.maximumFixes)
        await viewModel.start()
        await say("I saw aval today", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        pipeline.commitStaleSegments(now: Date().timeIntervalSince1970 + 1_000_000)
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        let line = viewModel.segments[0]

        #expect(viewModel.applyWordFix(WordFix(heard: "aval", written: "Avi"), always: true, toLine: line))
        #expect(viewModel.segments[0].text.contains("Avi"))
        #expect(viewModel.wordFixes == full)
        #expect(store.load().wordFixes == full)
    }

    @Test("A full vocabulary keeps every entry when a word is corrected or a name alert is added")
    func fullVocabularyKeepsTermsAfterFixAndNameAlert() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-terms-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SettingsStore(fileURL: directory.appendingPathComponent("settings.json"))
        var saved = AppSettings.default
        let full = (1..<VocabularyHints.maximumTerms).map { "Term \($0)" } + ["C#"]
        saved.vocabulary = full
        try store.save(saved)
        let (viewModel, engine, pipeline, _) = makeFixingViewModel(in: directory)
        await viewModel.start()
        await say("I saw aval today", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        pipeline.commitStaleSegments(now: Date().timeIntervalSince1970 + 1_000_000)
        let line = try #require(viewModel.segments.first)
        let fix = WordFix(heard: "aval", written: "Avi")
        #expect(viewModel.applyWordFix(fix, always: true, toLine: line))
        #expect(viewModel.wordFixes.contains(fix))
        #expect(viewModel.vocabulary == full)

        viewModel.addKeywordAlert(phrase: "Noa")
        viewModel.addVocabularyTerm("Noa")
        #expect(viewModel.listedKeywordAlert(matching: "Noa")?.isEnabled == true)
        #expect(store.load().vocabulary == full)

        let last = try #require(full.last)
        viewModel.addVocabularyTerm("C")
        #expect(viewModel.vocabulary.first == "C#")
        viewModel.addVocabularyTerm(last + ";")
        #expect(viewModel.vocabulary == [last] + Array(full.dropLast()))
        viewModel.removeVocabulary(at: IndexSet(integer: 0))
        viewModel.addVocabularyTerm("Noa")
        #expect(store.load().vocabulary == ["Noa"] + Array(full.dropLast()))
    }

    private func makeFixingViewModel(in directory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-fixword-\(UUID())", isDirectory: true)) -> (LiveCaptionViewModel, FakeEngine, CaptionPipeline, TranscriptHistoryStore) {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let history = TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            historyStore: history
        )
        return (viewModel, engine, pipeline, history)
    }

    @Test func onlyTheTappedDoseIsSaved() async throws {
        let (viewModel, engine, pipeline, history) = makeFixingViewModel()
        await viewModel.start()
        await say("Take 2 then 2", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        pipeline.commitStaleSegments(now: Date().timeIntervalSince1970 + 1_000_000)
        try #require(await eventually { pipeline.segments.first?.isCommitted == true })
        viewModel.persistHistory(ended: false)
        let conversation = try #require(history.listSummaries().first)
        let line = try #require(history.load(id: conversation.id)?.segments.first)
        let fix = WordFix(heard: "2", written: "1", picked: 3...3)
        #expect(viewModel.applyWordFix(fix, always: false, lineID: line.id, sessionID: conversation.id) == .saved)
        #expect(viewModel.segments.first?.text == "Take 2 then 1")
        #expect(history.load(id: conversation.id)?.segments.first?.text == "Take 2 then 1")
        #expect(viewModel.settings.wordFixes.isEmpty)
    }

    @Test("a word fixed in History that the line on screen no longer has is not saved or kept: the sheet closed as if it had been, since the line had changed since it opened")
    func historyFixOfAWordTheLineOnScreenNoLongerHas() async throws {
        let (viewModel, engine, pipeline, history) = makeFixingViewModel()
        await viewModel.start()
        await say("I saw aval today", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        pipeline.commitStaleSegments(now: Date().timeIntervalSince1970 + 1_000_000)
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        viewModel.persistHistory(ended: false)
        let conversation = try #require(history.listSummaries().first)
        let shown = try #require(history.load(id: conversation.id)?.segments.first)
        #expect(viewModel.applyWordFix(WordFix(heard: "aval", written: "Avi"), always: false, toLine: viewModel.segments[0]))
        let fixed = viewModel.segments[0].text

        #expect(viewModel.applyWordFix(WordFix(heard: "aval", written: "Avital"), always: true, lineID: shown.id, sessionID: conversation.id) == .lineChanged)
        #expect(viewModel.segments[0].text == fixed)
        #expect(!viewModel.settings.wordFixes.contains { $0.written == "Avital" })
        #expect(!viewModel.settings.vocabulary.contains("Avital"))
    }

    @Test("a word fixed in History while its line is being heard again is not saved, and the sheet's older words don't replace the newer ones")
    func historyFixWhileTheLineIsHeardAgain() async throws {
        let (viewModel, engine, pipeline, history) = makeFixingViewModel()
        await viewModel.start()
        let utterance = UUID()
        engine.emit(TranscriptToken(utteranceID: utterance, text: "I saw aval", isFinal: false, timestamp: Date().timeIntervalSince1970))
        #expect(await eventually { pipeline.segments.count == 1 })
        pipeline.commitStaleSegments(now: Date().timeIntervalSince1970 + 1_000_000)
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        viewModel.persistHistory(ended: false)
        let conversation = try #require(history.listSummaries().first)
        let shown = try #require(history.load(id: conversation.id)?.segments.first)
        #expect(shown.isCommitted)
        engine.emit(TranscriptToken(utteranceID: utterance, text: "I saw aval at the market", isFinal: false, timestamp: Date().timeIntervalSince1970))
        #expect(await eventually { pipeline.segments.first?.isCommitted == false })
        viewModel.persistHistory(ended: false)

        #expect(viewModel.applyWordFix(WordFix(heard: "aval", written: "Avi"), always: true, lineID: shown.id, sessionID: conversation.id) == .lineChanged)
        #expect(history.load(id: conversation.id)?.segments.first?.text == "I saw aval at the market")
        #expect(!viewModel.settings.wordFixes.contains { $0.written == "Avi" })
    }

    @Test("a word fixed in History in an earlier conversation is fixed in the words the line has now, and one it no longer has is not saved or kept")
    func historyFixInAnEarlierConversation() async throws {
        let (viewModel, engine, pipeline, history) = makeFixingViewModel()
        await viewModel.start()
        await say("I saw aval today", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        pipeline.commitStaleSegments(now: Date().timeIntervalSince1970 + 1_000_000)
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        viewModel.clearTranscript()
        let conversation = try #require(history.listSummaries().first)
        let shown = try #require(history.load(id: conversation.id)?.segments.first)
        #expect(shown.text == "I saw aval today")

        #expect(viewModel.applyWordFix(WordFix(heard: "aval", written: "Avi"), always: false, lineID: shown.id, sessionID: conversation.id) == .saved)
        #expect(viewModel.applyWordFix(WordFix(heard: "aval", written: "Avital"), always: true, lineID: shown.id, sessionID: conversation.id) == .lineChanged)
        #expect(viewModel.applyWordFix(WordFix(heard: "today", written: "now"), always: false, lineID: shown.id, sessionID: conversation.id) == .saved)
        #expect(history.load(id: conversation.id)?.segments.first?.text == "I saw Avi now")
        #expect(!viewModel.settings.wordFixes.contains { $0.written == "Avital" })
        #expect(!viewModel.settings.vocabulary.contains("Avital"))
    }

    // The sheet said the line changed or was gone, though the line was fine
    // and the same fix went through once the file could be read.
    @Test("a word fixed in History while its conversation can't be read just now is not saved or kept, says so, and goes through when tried again")
    func historyFixWhileTheConversationCantBeRead() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-fixword-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (viewModel, engine, pipeline, history) = makeFixingViewModel(in: directory)
        await viewModel.start()
        await say("I saw aval today", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        pipeline.commitStaleSegments(now: Date().timeIntervalSince1970 + 1_000_000)
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        viewModel.clearTranscript()
        let conversation = try #require(history.listSummaries().first)
        let shown = try #require(history.load(id: conversation.id)?.segments.first)
        let file = directory.appendingPathComponent("history", isDirectory: true).appendingPathComponent("\(conversation.id.uuidString).json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }

        let refused = viewModel.applyWordFix(WordFix(heard: "aval", written: "Avi"), always: true, lineID: shown.id, sessionID: conversation.id)
        #expect(refused == .unreadable)
        #expect(refused.note != WordFixResult.lineChanged.note)
        #expect(!viewModel.settings.wordFixes.contains { $0.written == "Avi" })
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(viewModel.applyWordFix(WordFix(heard: "aval", written: "Avi"), always: true, lineID: shown.id, sessionID: conversation.id) == .saved)
        #expect(history.load(id: conversation.id)?.segments.first?.text == "I saw Avi today")
        #expect(viewModel.settings.wordFixes.contains { $0.written == "Avi" })
    }

    // Read again after that refused fix, the conversation came back as none,
    // and the screen put "Conversation not found" in its place right after
    // the sheet said to try again in a moment, with nothing left to try on.
    @Test("History reads a conversation it can't read just now as unreadable, so its screen keeps showing it, and a deleted one as gone")
    func historyReadWhileTheConversationCantBeRead() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-fixword-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (viewModel, engine, pipeline, history) = makeFixingViewModel(in: directory)
        await viewModel.start()
        await say("I saw aval today", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        pipeline.commitStaleSegments(now: Date().timeIntervalSince1970 + 1_000_000)
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        viewModel.clearTranscript()
        let conversation = try #require(history.listSummaries().first)
        let shown = try #require(history.load(id: conversation.id)?.segments.first)
        let file = directory.appendingPathComponent("history", isDirectory: true).appendingPathComponent("\(conversation.id.uuidString).json")
        let read = viewModel.savedConversation
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }

        #expect(viewModel.applyWordFix(WordFix(heard: "aval", written: "Avi"), always: true, lineID: shown.id, sessionID: conversation.id) == .unreadable)
        #expect(throws: (any Error).self) { try read(conversation.id) }
        #expect(try read(UUID()) == nil, "no file at all is a conversation that is gone")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(try read(conversation.id)?.segments.first?.text == "I saw aval today")
        try await viewModel.deleteConversation(id: conversation.id)
        #expect(try read(conversation.id) == nil)
    }

    // Opened while its file couldn't be read just now, a conversation showed
    // "Conversation not found", as if it had been deleted, and one no longer
    // being captioned was never read again: the person had to go back and
    // open it once more.
    @Test("History opening a conversation it can't read just now reads it again a few seconds later until it can, and finds a deleted one gone at once")
    func historyOpensAConversationOnceItCanBeRead() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-openlater-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (viewModel, _, _, history) = makeFixingViewModel(in: directory)
        let saved = TranscriptSessionRecord(
            id: UUID(), startedAt: 100, endedAt: 200, engine: .whisperKit, modelVariant: nil, inputName: nil,
            segments: [SavedSegment(id: UUID(), text: "The bus leaves at six", speakerName: nil, speakerClusterID: nil, startTimestamp: 100, isCommitted: true)]
        )
        _ = try history.save(saved)
        let file = directory.appendingPathComponent("history", isDirectory: true).appendingPathComponent("\(saved.id.uuidString).json")
        let read = viewModel.savedConversation
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }

        var unreadable = 0
        var waits: [Duration] = []
        let opened = try await HistoryReadRetry.untilRead(sleep: { wait in
            waits.append(wait)
            if waits.count == 2 { try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
        }, unreadable: { unreadable += 1 }) {
            try read(saved.id)
        }
        #expect(opened?.segments.map(\.text) == ["The bus leaves at six"])
        #expect(unreadable == 2)
        #expect(waits == [.seconds(3), .seconds(3)])

        try await viewModel.deleteConversation(id: saved.id)
        let gone = try await HistoryReadRetry.untilRead(sleep: { waits.append($0) }, unreadable: { unreadable += 1 }) {
            try read(saved.id)
        }
        #expect(gone == nil)
        #expect(unreadable == 2)
        #expect(waits.count == 2)
    }

    @Test("naming a line with another saved person's name gives that person a voice print, and the one it was taken for keeps theirs")
    func namingAsAnotherSavedPersonKeepsBoth() async throws {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-rename-\(UUID())", isDirectory: true)
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        )
        await viewModel.start()
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.speakerClusters.count == 1 })
        await say("שלום", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        viewModel.nameSpeaker(of: viewModel.segments[0], name: "Dana")
        #expect(viewModel.enroll(name: "Ruti", samples: [Float](repeating: 0.5, count: 96_000)))

        viewModel.nameSpeaker(of: viewModel.segments[0], name: "Ruti")

        #expect(viewModel.settings.speakerProfiles.map(\.name).sorted() == ["Dana", "Ruti", "Ruti"])
    }

    @Test("naming a line after a saved person whose old voice print the phone can't use moves only that line, and the voice keeps its name")
    func namingAsASavedPersonWithAnOldPrintMovesOnlyTheLine() async throws {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-rename-\(UUID())", isDirectory: true)
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-vm-test-\(UUID()).json"))
        var saved = AppSettings.default
        saved.speakerProfiles = [SpeakerProfile(name: "Noam", embedding: [1, 0])]
        try store.save(saved)
        let viewModel = LiveCaptionViewModel(
            settingsStore: store,
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        )
        #expect(!pipeline.speakerClusters.contains { $0.name == "Noam" })
        await viewModel.start()
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.speakerClusters.count == 1 })
        await say("שלום", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        viewModel.nameSpeaker(of: viewModel.segments[0], name: "Noa")

        #expect(viewModel.nameSpeaker(of: viewModel.segments[0], name: "Noam"))

        #expect(pipeline.speakerClusters.contains { $0.name == "Noa" })
        #expect(pipeline.speakerClusters.contains { $0.name == "Noam" })
        #expect(viewModel.settings.speakerProfiles.map(\.name).sorted() == ["Noa", "Noam", "Noam"])
    }

    @Test("naming a line after a saved person typed in another case, saved with a space after the name, is that person: nothing is asked and only the line moves")
    func namingAsAPaddedSavedPersonMovesOnlyTheLine() async throws {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-rename-\(UUID())", isDirectory: true)
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-vm-test-\(UUID()).json"))
        var saved = AppSettings.default
        saved.speakerProfiles = [SpeakerProfile(name: "Noam ", embedding: [1, 0])]
        try store.save(saved)
        let viewModel = LiveCaptionViewModel(
            settingsStore: store,
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        )
        await viewModel.start()
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.speakerClusters.count == 1 })
        await say("שלום", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        viewModel.nameSpeaker(of: viewModel.segments[0], name: "Noa")
        let named = try #require(viewModel.segments.first)

        #expect(viewModel.savedPersonRenamed(byNaming: named, as: "noam") == nil)
        #expect(viewModel.nameSpeaker(of: named, name: "noam"))

        #expect(pipeline.speakerClusters.contains { $0.name == "Noa" })
        #expect(pipeline.speakerClusters.contains { $0.name == "Noam " })
        #expect(viewModel.settings.speakerProfiles.map(\.name).sorted() == ["Noa", "Noam ", "Noam "])
    }

    @Test("naming a voice with no name yet after a saved person typed in another case, saved with a space after the name, adds to that person")
    func namingANewVoiceAsAPaddedSavedPersonJoinsThem() async throws {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-rename-\(UUID())", isDirectory: true)
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-vm-test-\(UUID()).json"))
        var saved = AppSettings.default
        saved.speakerProfiles = [SpeakerProfile(name: "Yossi ", embedding: [1, 0])]
        try store.save(saved)
        let viewModel = LiveCaptionViewModel(
            settingsStore: store,
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        )
        await viewModel.start()
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.speakerClusters.count == 1 })
        await say("שלום", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)

        #expect(viewModel.nameSpeaker(of: viewModel.segments[0], name: "yossi"))

        #expect(viewModel.displayName(for: viewModel.segments[0]) == "Yossi ")
        #expect(viewModel.settings.speakerProfiles.map(\.name) == ["Yossi ", "Yossi "])
    }

    @Test("naming one line as a new person leaves the saved person's voice and name on screen alone")
    func namingOneLineAsSomeoneNewKeepsTheOtherVoice() async throws {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-rename-\(UUID())", isDirectory: true)
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        )
        await viewModel.start()
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.speakerClusters.count == 1 })
        await say("שלום", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        viewModel.nameSpeaker(of: viewModel.segments[0], name: "Dana")

        viewModel.nameSpeaker(of: viewModel.segments[0], name: "Yossi")

        #expect(pipeline.speakerClusters.contains { $0.name == "Dana" })
        #expect(pipeline.speakerClusters.contains { $0.name == "Yossi" })
        #expect(viewModel.settings.speakerProfiles.map(\.name).sorted() == ["Dana", "Yossi"])
    }

    @Test("fixing a name's spelling from one line relabels every voice print of that person on screen, not only the one tapped")
    func spellingFixReachesEveryPrint() async throws {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-rename-\(UUID())", isDirectory: true)
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        )
        await viewModel.start()
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.speakerClusters.count == 1 })
        await say("שלום", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        viewModel.nameSpeaker(of: viewModel.segments[0], name: "Dana")
        #expect(viewModel.enroll(name: "Dana", samples: [Float](repeating: 0.5, count: 96_000)))
        #expect(pipeline.speakerClusters.filter { $0.name == "Dana" }.count == 2)

        viewModel.nameSpeaker(of: viewModel.segments[0], name: "Danna")

        #expect(viewModel.settings.speakerProfiles.map(\.name) == ["Danna", "Danna"])
        #expect(pipeline.speakerClusters.filter { $0.name == "Dana" }.isEmpty)
        #expect(pipeline.speakerClusters.filter { $0.name == "Danna" }.count == 2)
    }

    @Test("fixing a name's spelling from one line reaches the names list and earlier saved conversations, as it does from Settings")
    func spellingFixReachesSavedConversations() async throws {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-rename-\(UUID())", isDirectory: true)
        let history = TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            historyStore: history
        )
        let earlier = TranscriptSessionRecord(
            id: UUID(), startedAt: 100, endedAt: 200, engine: .whisperKit, modelVariant: nil, inputName: nil,
            segments: [SavedSegment(id: UUID(), text: "בוקר טוב", speakerName: "Dana", speakerClusterID: nil, startTimestamp: 100, isCommitted: true)]
        )
        _ = try history.save(earlier)
        await viewModel.start()
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.speakerClusters.count == 1 })
        await say("שלום", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        viewModel.nameSpeaker(of: viewModel.segments[0], name: "Dana")
        viewModel.addVocabularyTerm("Dana")

        viewModel.nameSpeaker(of: viewModel.segments[0], name: "Danna")
        viewModel.waitForHistorySaves()

        #expect(viewModel.vocabulary == ["Danna"])
        #expect(history.load(id: earlier.id)?.segments.first?.speakerName == "Danna")
    }

    @Test("delete all reports a blocked problem clip but retires the conversations and allows a retry")
    func deleteAllWithBlockedProblemClip() async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("ozen-delete-blocked-\(UUID())", isDirectory: true)
        defer { try? files.removeItem(at: folder) }
        let history = TranscriptHistoryStore(directoryURL: folder.appendingPathComponent("history", isDirectory: true))
        let clips = ProblemAudioStore(directory: folder.appendingPathComponent("clips", isDirectory: true))
        let engine = FakeEngine()
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: folder.appendingPathComponent("settings.json")),
            pipeline: CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder()),
            historyStore: history,
            journal: SessionJournal(fileURL: folder.appendingPathComponent("journal.log")),
            problemAudio: clips
        )
        await viewModel.finishLaunchHousekeeping()
        await viewModel.start()
        defer { viewModel.pipeline.stop() }
        let now = Date().timeIntervalSince1970
        await say("Earlier", at: now, into: engine, until: viewModel, count: 1)
        try #require(viewModel.checkForConversationBreak(now: now + 30 * 60))
        await say("Current", at: now + 1, into: engine, until: viewModel, count: 2)
        viewModel.persistHistory(ended: false)
        await viewModel.loadRecentConversation(now: now + 2)
        viewModel.markProblem()
        try #require(history.listSummaries().count == 2)
        try #require(viewModel.recentConversation != nil)
        try #require(viewModel.hasMarkedCaptionLines)
        let live = try #require(viewModel.savedConversationID(holdingLineAt: 1))

        let clip = try #require(clips.save([0.1], sampleRate: 16_000, at: Date()))
        let blocked = clips.directory.appendingPathComponent("problem-2099-01-01-000000.wav")
        try files.createDirectory(at: blocked, withIntermediateDirectories: true)
        let child = blocked.appendingPathComponent("keep")
        try Data([1]).write(to: child)

        #expect(throws: (any Error).self) { try viewModel.deleteAllConversations() }
        #expect(files.fileExists(atPath: child.path))
        #expect(!files.fileExists(atPath: clip.path))
        #expect(!viewModel.hasMarkedCaptionLines)
        #expect(viewModel.recentConversation == nil)
        #expect(!viewModel.isCurrentConversation(live))
        #expect(viewModel.savedConversationID(holdingLineAt: 0) == nil)
        #expect(viewModel.savedConversationID(holdingLineAt: 1) == nil)
        viewModel.persistHistory(ended: false)
        #expect(history.listSummaries().isEmpty)

        try files.removeItem(at: blocked)
        try Data([2]).write(to: blocked)
        try viewModel.deleteAllConversations()
        #expect(!files.fileExists(atPath: blocked.path))
        #expect(history.listSummaries().isEmpty)
    }

    @Test("delete all also retires the conversation in progress")
    func deleteAllIncludesLive() async throws {
        let (viewModel, engine, history) = makeViewModel()
        await viewModel.start()
        await say("שלום", at: Date().timeIntervalSince1970, into: engine, until: viewModel, count: 1)
        viewModel.persistHistory(ended: false)
        #expect(history.listSummaries().count == 1)

        try viewModel.deleteAllConversations()
        viewModel.persistHistory(ended: false, inBackground: true)
        viewModel.persistHistory(ended: true)
        #expect(history.listSummaries().isEmpty)
    }
}

// A replay hears the same speech again and takes the lines it rewrites off
// the screen, while History still shows them from the file. Every save of
// the conversation being captioned is written from the lines on screen, so
// a star or a fix History wrote to the file alone was dropped, with the
// line, by the next save.
@Suite("LiveCaptionViewModel History changes to a line a replay took off the screen")
@MainActor
struct LiveCaptionViewModelReplayedLineTests {
    private struct Replayed {
        let viewModel: LiveCaptionViewModel
        let history: TranscriptHistoryStore
        let conversation: UUID
        let gone: SavedSegment
    }

    private func said(_ pipeline: CaptionPipeline, _ audio: FakeAudioCapturer, seconds: Double, level: Float) async {
        let before = pipeline.stats.audioSecondsReceived
        for _ in 0..<Int(seconds * 10) {
            audio.push((0..<1_600).map { $0 % 2 == 0 ? level : -level })
        }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= before + seconds - 0.01 })
    }

    /// The cloud stops halfway through a saved line and the phone's model
    /// hears that speech again, as in `ReplayHalfLineTests`: the line leaves
    /// the screen and stays in the file until the next save.
    private func lineAReplayTookOff() async throws -> Replayed {
        let cloud = FakeEngine(kind: .cloud)
        let phone = FakeEngine(kind: .whisperKit)
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(
            audio: audio,
            engineFactory: { $0.engine == .cloud ? cloud : phone },
            embedder: FakeEmbedder(),
            recovery: .disabled
        )
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-replayed-\(UUID())", isDirectory: true)
        let store = SettingsStore(fileURL: directory.appendingPathComponent("settings.json"))
        var settings = AppSettings.default
        settings.engine = .cloud
        try store.save(settings)
        let history = TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history)
        await viewModel.start()
        let now = Date().timeIntervalSince1970
        await said(pipeline, audio, seconds: 3, level: 0.1)
        cloud.emit(TranscriptToken(utteranceID: UUID(), text: "Take two pills", isFinal: true, timestamp: now))
        #expect(await eventually { pipeline.segments.count == 1 })
        await said(pipeline, audio, seconds: 6, level: 0.2)
        cloud.emit(TranscriptToken(utteranceID: UUID(), text: "I saw aval", isFinal: false, timestamp: now + 1))
        #expect(await eventually { pipeline.segments.count == 2 })
        cloud.endStream(throwing: EngineUnavailability(kind: .noInternet, detail: "gone"))
        #expect(await eventually { pipeline.isCoveringForCloud && pipeline.phase.isListening })
        audio.push([Float](repeating: 0.5, count: 1_600))
        #expect(await eventually { phone.samplesSeen.contains(0.5) })
        viewModel.persistHistory(ended: false)
        let conversation = try #require(history.listSummaries().first)
        let gone = try #require(history.load(id: conversation.id)?.segments.last)
        #expect(gone.text.hasPrefix("I saw aval"))

        phone.emit(TranscriptToken(utteranceID: UUID(), text: "I saw aval at the market", isFinal: true, timestamp: now + 2))
        #expect(await eventually { pipeline.segments.last?.text == "I saw aval at the market" })
        #expect(!pipeline.segments.contains { $0.id == gone.id })
        #expect(history.load(id: conversation.id)?.segments.contains { $0.id == gone.id } == true)
        return Replayed(viewModel: viewModel, history: history, conversation: conversation.id, gone: gone)
    }

    @Test("a star given in History to a line a replay took off the screen is refused: it went to the file alone and the next save dropped it")
    func starOnALineAReplayTookOff() async throws {
        let replayed = try await lineAReplayTookOff()

        #expect(!replayed.viewModel.toggleStarInHistory(sessionID: replayed.conversation, segmentID: replayed.gone.id))
        #expect(!replayed.viewModel.starredSegmentIDs.contains(replayed.gone.id))
        #expect(replayed.history.load(id: replayed.conversation)?.segments.contains { $0.isStarred } == false)
        replayed.viewModel.persistHistory(ended: false)
        #expect(replayed.history.load(id: replayed.conversation)?.segments.map(\.text) == ["Take two pills", "I saw aval at the market"])
    }

    @Test("a word fixed in History on a line a replay took off the screen is not saved or kept: it went to the file alone and the next save dropped it")
    func wordFixOnALineAReplayTookOff() async throws {
        let replayed = try await lineAReplayTookOff()

        #expect(replayed.viewModel.applyWordFix(WordFix(heard: "aval", written: "Avi"), always: true, lineID: replayed.gone.id, sessionID: replayed.conversation) == .lineChanged)
        #expect(replayed.history.load(id: replayed.conversation)?.segments.last?.text == replayed.gone.text)
        #expect(!replayed.viewModel.settings.wordFixes.contains { $0.written == "Avi" })
        #expect(!replayed.viewModel.settings.vocabulary.contains("Avi"))
    }
}

@Suite("LiveCaptionViewModel history retention")
@MainActor
struct LiveCaptionViewModelHistoryRetentionTests {
    @Test("old conversations expire by the setting; the one on screen and starred ones stay, and the choice is remembered")
    func expiresOldConversations() async throws {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-retention-\(UUID())", isDirectory: true)
        let history = TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        let settingsStore = SettingsStore(fileURL: directory.appendingPathComponent("settings.json"))
        let viewModel = LiveCaptionViewModel(settingsStore: settingsStore, pipeline: pipeline, historyStore: history)
        await viewModel.finishLaunchHousekeeping()

        let day: TimeInterval = 86_400
        let now = Date().timeIntervalSince1970
        func oldRecord(starred: Bool) -> TranscriptSessionRecord {
            TranscriptSessionRecord(
                id: UUID(), startedAt: now - 40 * day, endedAt: now - 40 * day, engine: .whisperKit, modelVariant: nil, inputName: nil,
                segments: [SavedSegment(id: UUID(), text: "מזמן", speakerName: nil, speakerClusterID: nil, startTimestamp: now - 40 * day, isCommitted: true, isStarred: starred)]
            )
        }
        let old = oldRecord(starred: false)
        let oldStarred = oldRecord(starred: true)
        try history.save(old)
        try history.save(oldStarred)

        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "היום", isFinal: true, timestamp: now))
        await eventually { !viewModel.segments.isEmpty }
        viewModel.persistHistory(ended: false)
        #expect(history.listSummaries().count == 3)

        let underForever = await viewModel.deleteExpiredHistory()
        #expect(underForever == 0)

        viewModel.historyRetention = .month
        #expect(settingsStore.load().historyRetention == .month)
        // Two months on, today's conversation is old too, but it's still on
        // screen, so it stays.
        let deleted = await viewModel.deleteExpiredHistory(now: now + 60 * day)
        #expect(deleted == 1)
        let left = Set(history.listSummaries().map(\.id))
        #expect(left.count == 2)
        #expect(!left.contains(old.id))
        #expect(left.contains(oldStarred.id))

        let reading = oldRecord(starred: false)
        try history.save(reading)
        viewModel.historyOpened(reading.id)
        #expect(await viewModel.deleteExpiredHistory(now: now + 60 * day) == 0)
        viewModel.historyClosed(reading.id)
        #expect(await viewModel.deleteExpiredHistory(now: now + 60 * day) == 1)
    }

    @Test("an expired conversation takes the caption lines a marked problem kept of it out of the journal")
    func expiryClearsMarkedCaptionLines() async throws {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-retention-journal-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        let settingsStore = SettingsStore(fileURL: directory.appendingPathComponent("settings.json"))
        let journal = SessionJournal(fileURL: directory.appendingPathComponent("journal.log"))
        let viewModel = LiveCaptionViewModel(settingsStore: settingsStore, pipeline: pipeline, historyStore: history, journal: journal)
        await viewModel.finishLaunchHousekeeping()

        let day: TimeInterval = 86_400
        let now = Date().timeIntervalSince1970
        let old = TranscriptSessionRecord(
            id: UUID(), startedAt: now - 40 * day, endedAt: now - 40 * day, engine: .whisperKit, modelVariant: nil, inputName: nil,
            segments: [SavedSegment(id: UUID(), text: "מזמן", speakerName: nil, speakerClusterID: nil, startTimestamp: now - 40 * day, isCommitted: true)]
        )
        try history.save(old)
        journal.append("PROBLEM MARKED: engine whisperKit model - lang he microphone -", at: now - 40 * day + 10)
        journal.append("  line (1): words from long ago", at: now - 40 * day + 11)

        viewModel.historyRetention = .month
        func observeNotice() -> OSAllocatedUnfairLock<Bool> {
            let change = OSAllocatedUnfairLock(initialState: false)
            _ = withObservationTracking {
                viewModel.historyStore.lastAutomaticExpiryFailed
            } onChange: { change.withLock { $0 = true } }
            return change
        }
        let queues = [".pending-caption-removals", ".pending-expiry-removals"].map {
            directory.appendingPathComponent("history").appendingPathComponent($0)
        }
        for url in queues { try Data("broken".utf8).write(to: url) }
        let failure = observeNotice()
        #expect(await viewModel.deleteExpiredHistory() == 0)
        #expect(viewModel.historyStore.lastAutomaticExpiryFailed)
        #expect(failure.withLock { $0 })

        for url in queues { try FileManager.default.removeItem(at: url) }
        let recovery = observeNotice()
        #expect(await viewModel.deleteExpiredHistory() == 1)
        #expect(!viewModel.historyStore.lastAutomaticExpiryFailed)
        #expect(recovery.withLock { $0 })
        let kept = journal.entries().map(\.text)
        #expect(!kept.contains { $0.contains("words from long ago") })
        #expect(kept.contains { $0.hasPrefix("PROBLEM MARKED") })
    }

    @Test("with captions running on screen for days, an autosave still lets old conversations expire")
    func expiresWhileTheAppStaysOpen() async throws {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-retention-open-\(UUID())", isDirectory: true)
        let history = TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        let settingsStore = SettingsStore(fileURL: directory.appendingPathComponent("settings.json"))
        let viewModel = LiveCaptionViewModel(settingsStore: settingsStore, pipeline: pipeline, historyStore: history)
        await viewModel.finishLaunchHousekeeping()
        viewModel.historyRetention = .month
        let day: TimeInterval = 86_400
        let now = Date().timeIntervalSince1970
        let old = TranscriptSessionRecord(
            id: UUID(), startedAt: now - 40 * day, endedAt: now - 40 * day, engine: .whisperKit, modelVariant: nil, inputName: nil,
            segments: [SavedSegment(id: UUID(), text: "מזמן", speakerName: nil, speakerClusterID: nil, startTimestamp: now - 40 * day, isCommitted: true)]
        )
        try history.save(old)

        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "היום", isFinal: true, timestamp: now))
        await eventually { !viewModel.segments.isEmpty }
        viewModel.persistHistory(ended: false, inBackground: true)
        try await Task.sleep(for: .milliseconds(200))
        #expect(history.listSummaries().contains { $0.id == old.id }, "the last check was moments ago: not due yet")

        viewModel.retentionNow = { now + 7 * 60 * 60 }
        viewModel.persistHistory(ended: false, inBackground: true)
        #expect(await eventually { !history.listSummaries().contains { $0.id == old.id } })
    }

    @Test("a name given to the conversation still going sticks, even before its first autosave")
    func nameBeforeFirstSave() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-rename-\(UUID())", isDirectory: true)
        let store = SettingsStore(fileURL: directory.appendingPathComponent("settings.json"))
        let history = TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, historyStore: history)
        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "הרופא אמר", isFinal: true, timestamp: Date().timeIntervalSince1970))
        await eventually { !viewModel.segments.isEmpty }
        let id = try #require(viewModel.savedConversationID(holdingLineAt: 0))
        #expect(history.load(id: id) == nil)
        viewModel.renameConversation(id: id, title: "ביקור")
        viewModel.persistHistory(ended: true)
        viewModel.waitForHistorySaves()
        #expect(history.load(id: id)?.title == "ביקור")
    }
}

@Suite("LiveCaptionViewModel conversation cut off by iOS")
@MainActor
struct LiveCaptionViewModelRecentConversationTests {
    @Test("a conversation still going minutes before launch is offered, and clearing or dismissing hides it")
    func offersRecentConversation() async throws {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-recent-\(UUID())", isDirectory: true)
        let history = TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        let now = Date().timeIntervalSince1970
        // What the autosave left behind: never closed, last line 4 minutes ago.
        let cutOff = TranscriptSessionRecord(
            id: UUID(), startedAt: now - 50 * 60, endedAt: nil, engine: .whisperKit, modelVariant: nil, inputName: nil,
            segments: [
                SavedSegment(id: UUID(), text: "התחלנו", speakerName: nil, speakerClusterID: nil, startTimestamp: now - 50 * 60, isCommitted: true),
                SavedSegment(id: UUID(), text: "והרופא אמר", speakerName: nil, speakerClusterID: nil, startTimestamp: now - 4 * 60, isCommitted: true),
            ]
        )
        try history.save(cutOff)

        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            historyStore: history
        )
        await viewModel.finishLaunchHousekeeping()
        #expect(viewModel.recentConversation?.id == cutOff.id)
        await viewModel.loadRecentConversation(now: now)
        #expect(viewModel.recentConversation?.id == cutOff.id)

        viewModel.dismissRecentConversation()
        #expect(viewModel.recentConversation == nil)

        await viewModel.loadRecentConversation(now: now)
        #expect(viewModel.recentConversation != nil)
        viewModel.clearTranscript()
        #expect(viewModel.recentConversation == nil)

        // A deleted conversation isn't offered to pick up again.
        await viewModel.loadRecentConversation(now: now)
        #expect(viewModel.recentConversation != nil)
        try await viewModel.deleteConversation(id: cutOff.id)
        #expect(viewModel.recentConversation == nil)
        try history.save(cutOff)
        await viewModel.loadRecentConversation(now: now)
        #expect(viewModel.recentConversation != nil)
        try viewModel.deleteAllConversations()
        #expect(viewModel.recentConversation == nil)
        try history.save(cutOff)

        // Half an hour later it's no longer "moments ago".
        await viewModel.loadRecentConversation(now: now + 30 * 60)
        #expect(viewModel.recentConversation == nil)
    }
}

@Suite("LiveCaptionViewModel VoiceOver announcements")
@MainActor
struct LiveCaptionViewModelAnnouncementTests {
    @Test("finished lines are announced once with VoiceOver on; lines finished while it's off, or with the setting off, are never read later")
    func announcesFinishedLines() async {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-announce-\(UUID())", isDirectory: true)
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        )
        viewModel.display.showSpeakerNames = false
        await viewModel.start()

        func say(_ text: String, count: Int) async {
            engine.emit(TranscriptToken(utteranceID: UUID(), text: text, isFinal: true, timestamp: Date().timeIntervalSince1970))
            await eventually { viewModel.segments.count >= count }
        }

        await say("בוקר טוב", count: 1)
        #expect(viewModel.captionAnnouncement(voiceOverRunning: true) == "בוקר טוב")
        #expect(viewModel.captionAnnouncement(voiceOverRunning: true) == nil)

        await say("זה נאמר כש-VoiceOver כבוי", count: 2)
        #expect(viewModel.captionAnnouncement(voiceOverRunning: false) == nil)
        #expect(viewModel.captionAnnouncement(voiceOverRunning: true) == nil)

        viewModel.display.announceNewLines = false
        await say("וזה עם ההגדרה כבויה", count: 3)
        #expect(viewModel.captionAnnouncement(voiceOverRunning: true) == nil)

        viewModel.display.announceNewLines = true
        await say("ועכשיו שוב", count: 4)
        #expect(viewModel.captionAnnouncement(voiceOverRunning: true) == "ועכשיו שוב")
    }

    @Test("while the phone's own model covers for the cloud, a line is judged by that model's cutoffs, as History judges it")
    func coverJudgedByThePhonesModel() async throws {
        let model = try #require(WhisperModelCatalog.options.first { $0.uncertainBelow != nil })
        let cutoff = try #require(model.uncertainBelow?.line)
        let cloud = FakeEngine(kind: .cloud, availability: .unavailable(.noInternet, "offline"))
        let phone = FakeEngine(kind: .whisperKit)
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .cloud ? cloud : phone },
            embedder: FakeEmbedder(),
            recovery: .disabled
        )
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-announce-\(UUID())", isDirectory: true)
        let store = SettingsStore(fileURL: directory.appendingPathComponent("settings.json"))
        var settings = AppSettings.default
        settings.engine = .cloud
        settings.whisperModelVariant = model.variant
        try store.save(settings)
        let viewModel = LiveCaptionViewModel(
            settingsStore: store,
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        )
        viewModel.display.showSpeakerNames = false
        await viewModel.start()
        #expect(await eventually { pipeline.isCoveringForCloud && pipeline.phase == .listening })

        let line = "נפגשים מחר בשמונה בבוקר בבית"
        let between = (cutoff + CaptionConfidence.uncertainBelow(for: .cloud, words: 5)) / 2
        phone.emit(TranscriptToken(utteranceID: UUID(), text: line, isFinal: true, timestamp: Date().timeIntervalSince1970, confidence: between))
        #expect(await eventually { viewModel.segments.count == 1 })

        let announced = try #require(viewModel.captionAnnouncement(voiceOverRunning: true))
        #expect(announced != line && announced.hasSuffix(line), "read without its doubt: \(announced)")
    }
}

@Suite("LiveCaptionViewModel caption activity")
@MainActor
struct LiveCaptionViewModelActivityTests {
    @Test("the last activity is when listening began, then when captions last changed")
    func lastActivity() async {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-activity-\(UUID())", isDirectory: true)
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        )
        #expect(viewModel.lastCaptionActivityAt == nil)

        await viewModel.start()
        let started = viewModel.lastCaptionActivityAt
        #expect(started != nil)

        let spokenAt = (started ?? 0) + 120
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "שלום", isFinal: true, timestamp: spokenAt))
        await eventually { !viewModel.segments.isEmpty }
        #expect(viewModel.lastCaptionActivityAt == spokenAt)
    }
}

@Suite("LiveCaptionViewModel saving trouble")
@MainActor
struct LiveCaptionViewModelSavingTroubleTests {
    /// A plain file where a folder should be: creating the folder fails the
    /// way a save does on a phone with no space left.
    private func blockedFolder() throws -> URL {
        let blocker = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-blocked-\(UUID())")
        try Data("x".utf8).write(to: blocker)
        return blocker
    }

    @Test("a settings save that can't reach the disk puts the banner up, and a working save takes it down")
    func settingsSaveFailure() throws {
        let blocker = try blockedFolder()
        defer { try? FileManager.default.removeItem(at: blocker) }
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: blocker.appendingPathComponent("settings.json")),
            pipeline: pipeline
        )
        #expect(!viewModel.savingTrouble.shouldShow)

        viewModel.hapticOnSpeechResume.toggle()
        #expect(viewModel.settingsSaveError != nil)
        #expect(viewModel.savingTrouble.shouldShow)

        viewModel.dismissSavingTrouble()
        #expect(!viewModel.savingTrouble.shouldShow)

        try FileManager.default.removeItem(at: blocker)
        viewModel.hapticOnSpeechResume.toggle()
        #expect(viewModel.settingsSaveError == nil)
        #expect(!viewModel.savingTrouble.isFailing)
    }

    @Test("a settings file that is there but can't be read (locked after a restart) brings up the captions, not the first-run guide, and its failed saves aren't blamed on a full phone")
    func unreadableSettingsFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-unreadable-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("settings.json")
        var saved = AppSettings.default
        saved.hasCompletedOnboarding = true
        try SettingsStore(fileURL: url).save(saved)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: SettingsStore(fileURL: url), pipeline: pipeline)
        #expect(viewModel.hasCompletedOnboarding)

        viewModel.hapticOnSpeechResume.toggle()
        #expect(viewModel.savingTrouble.shouldShow)
        #expect(viewModel.savingTrouble.shownDetail == SavingTroubleNotice.unreadableSettingsDetail)
    }

    @Test("a save the disk refuses still says the phone is probably full")
    func fullPhoneKeepsItsReason() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-read-only-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: folder.appendingPathComponent("settings.json")),
            pipeline: pipeline
        )
        viewModel.hapticOnSpeechResume.toggle()
        #expect(viewModel.savingTrouble.shouldShow)
        #expect(viewModel.savingTrouble.shownDetail == SavingTroubleNotice.detail)
    }

    @Test("a settings file that can't be read at launch puts the banner up at once, with that reason, before anything is saved; a save that gets through takes it down, and a first run shows nothing")
    func unreadableAtLaunchShowsAtOnce() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-unreadable-launch-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("settings.json")
        var saved = AppSettings.default
        saved.hasCompletedOnboarding = true
        try SettingsStore(fileURL: url).save(saved)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
        let pipeline = { CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder()) }

        let viewModel = LiveCaptionViewModel(settingsStore: SettingsStore(fileURL: url), pipeline: pipeline())
        #expect(viewModel.settingsSaveError == nil)
        #expect(viewModel.savingTrouble.shouldShow)
        #expect(viewModel.savingTrouble.shownDetail == SavingTroubleNotice.unreadableSettingsDetail)

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        viewModel.hapticOnSpeechResume.toggle()
        #expect(viewModel.settingsSaveError == nil)
        #expect(!viewModel.savingTrouble.isFailing)

        let firstRun = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: folder.appendingPathComponent("not-there.json")),
            pipeline: pipeline()
        )
        #expect(!firstRun.savingTrouble.isFailing)
    }

    @Test("a damaged settings file brings up the reset notice at launch, and once dismissed it stays away after a settings save")
    func damagedSettingsShowTheResetNotice() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-reset-notice-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("settings.json")
        try Data("{not json".utf8).write(to: url)
        let store = SettingsStore(fileURL: url)
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(
            settingsStore: store,
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: folder.appendingPathComponent("history", isDirectory: true))
        )
        #expect(FileManager.default.fileExists(atPath: store.damagedCopyURL.path))
        #expect(viewModel.savingTrouble.shouldShow)
        #expect(!viewModel.savingTrouble.isFailing)
        #expect(viewModel.savingTrouble.shownTitle == SavingTroubleNotice.resetTitle)
        #expect(viewModel.savingTrouble.shownDetail == SavingTroubleNotice.resetDetail)

        viewModel.dismissSavingTrouble()
        #expect(!viewModel.savingTrouble.shouldShow)

        viewModel.hapticOnSpeechResume.toggle()
        #expect(viewModel.settingsSaveError == nil)
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(!viewModel.savingTrouble.shouldShow)
    }

    @Test("deleting the damaged settings copy removes that file and leaves the current settings")
    func damagedSettingsCopyCanBeDeleted() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-damaged-copy-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("settings.json")
        try Data("{not json".utf8).write(to: url)
        let store = SettingsStore(fileURL: url)
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(
            settingsStore: store,
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: folder.appendingPathComponent("history", isDirectory: true))
        )
        viewModel.hapticOnSpeechResume.toggle()
        let kept = try Data(contentsOf: url)
        #expect(await viewModel.hasDamagedSettingsCopy())

        #expect(await viewModel.deleteDamagedSettingsCopy())
        #expect(await viewModel.hasDamagedSettingsCopy() == false)
        #expect(!FileManager.default.fileExists(atPath: store.damagedCopyURL.path))
        #expect(try Data(contentsOf: url) == kept)
    }

    @Test("once a save gets through to a settings file that couldn't be read at launch, the saved settings come back with this session's change, running captions start again on them, the first-run guide stays away, and a later removal reaches the file")
    func savedSettingsComeBackOnceReadable() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-unreadable-comeback-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("settings.json")
        var saved = AppSettings.default
        saved.engine = .appleSpeech
        saved.spokenLanguage = .english
        saved.vocabulary = ["Noa"]
        saved.keywordAlerts = [KeywordAlert(phrase: "Dana")]
        try SettingsStore(fileURL: url).save(saved)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { settings in FakeEngine(kind: settings.engine) }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: SettingsStore(fileURL: url), pipeline: pipeline)
        await viewModel.start()
        #expect(viewModel.pipeline.activeEngineKind == AppSettings.default.engine)

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        viewModel.hapticOnSpeechResume.toggle()

        #expect(viewModel.settings.engine == .appleSpeech)
        #expect(viewModel.settings.spokenLanguage == .english)
        #expect(viewModel.settings.keywordAlerts.map(\.phrase) == ["Dana"])
        #expect(viewModel.settings.hapticOnSpeechResume != AppSettings.default.hapticOnSpeechResume)
        #expect(viewModel.hasCompletedOnboarding)
        #expect(await eventually { viewModel.pipeline.activeEngineKind == .appleSpeech && viewModel.isListening })
        try #require(viewModel.settings.vocabulary == ["Noa"])

        viewModel.removeVocabulary(at: IndexSet(integer: 0))
        let back = SettingsStore(fileURL: url).load()
        #expect(back.vocabulary.isEmpty)
        #expect(back.engine == .appleSpeech)
        #expect(back.hapticOnSpeechResume != AppSettings.default.hapticOnSpeechResume)
        #expect(!back.hasCompletedOnboarding)
    }

    @Test("saved sound alerts that come back while captions are paused reach the sound alerts at once, the faint doorbell included, and captions stay paused")
    func savedSoundAlertsComeBackWhilePaused() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-unreadable-paused-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("settings.json")
        var saved = AppSettings.default
        saved.soundAlerts = SoundAlertPreferences(minimumImportance: .low, mutedIdentifiers: ["door"], sensitiveIdentifiers: ["door_bell"])
        try SettingsStore(fileURL: url).save(saved)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { settings in FakeEngine(kind: settings.engine) }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(settingsStore: SettingsStore(fileURL: url), pipeline: pipeline)
        await viewModel.start()
        await viewModel.togglePause()
        try #require(viewModel.pipeline.phase == .paused)
        #expect(viewModel.pipeline.soundPolicy.preferences == SoundAlertPreferences())

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        viewModel.hapticOnSpeechResume.toggle()

        #expect(viewModel.settings.soundAlerts == saved.soundAlerts)
        #expect(viewModel.pipeline.soundPolicy.preferences == saved.soundAlerts)
        #expect(viewModel.pipeline.soundPolicy.preferences.sensitiveIdentifiers.contains("door_bell"))
        try await Task.sleep(for: .milliseconds(300))
        #expect(viewModel.pipeline.phase == .paused)
    }

    @Test("captions an automatic retry brought back after a failed start are saved as a conversation of their own")
    func autoRetryStartsTheHistorySession() async throws {
        let audio = FakeAudioCapturer()
        audio.startError = TestError()
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(
            audio: audio,
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.3], downloadDelays: [], microphoneTailDelays: [])
        )
        let history = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-retry-history-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: history) }
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-settings-\(UUID()).json")),
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: history)
        )
        await viewModel.start()
        #expect(viewModel.phase.failure != nil)

        audio.startError = nil
        #expect(await eventually { viewModel.isListening })
        let listeningBy = Date().timeIntervalSince1970
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "בוקר טוב", isFinal: true, timestamp: 1))
        #expect(await eventually { !viewModel.segments.isEmpty })

        // Started when listening began, not at the line's own timestamp,
        // which is what a conversation nobody started would fall back to.
        viewModel.persistHistory(ended: false)
        let saved = try #require(viewModel.historyStore.listSummaries().first)
        #expect(saved.startedAt > listeningBy - 60)
    }

    @Test("a conversation that can't be saved puts the banner up, and isn't offered for reading back")
    func historySaveFailure() async throws {
        let blocker = try blockedFolder()
        defer { try? FileManager.default.removeItem(at: blocker) }
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-settings-\(UUID()).json")),
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: blocker.appendingPathComponent("history", isDirectory: true))
        )
        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "בוקר טוב", isFinal: true, timestamp: 1))
        await eventually { !viewModel.segments.isEmpty }

        viewModel.persistHistory(ended: false)
        #expect(viewModel.historySaveFailure != nil)
        #expect(viewModel.savingTrouble.shouldShow)
        #expect(viewModel.savedConversationID(holdingLineAt: 0) == nil)
    }

    @Test("Clear after 'they stay saved' saves first, and clears nothing when that save fails")
    func clearKeepingHistoryClearsOnlyWhenSaved() async throws {
        let blocker = try blockedFolder()
        defer { try? FileManager.default.removeItem(at: blocker) }
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-settings-\(UUID()).json")),
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: blocker.appendingPathComponent("history", isDirectory: true))
        )
        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "בוקר טוב", isFinal: true, timestamp: 1))
        await eventually { !viewModel.segments.isEmpty }

        #expect(!viewModel.clearTranscriptKeepingHistory())
        #expect(!viewModel.segments.isEmpty)
        #expect(viewModel.historySaveFailure != nil)
    }

    @Test("Clear after 'they stay saved' clears once the save works")
    func clearKeepingHistoryClearsWhenSaved() async {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-clear-\(UUID())", isDirectory: true)
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: directory.appendingPathComponent("settings.json")),
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: directory.appendingPathComponent("history", isDirectory: true))
        )
        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "בוקר טוב", isFinal: true, timestamp: 1))
        await eventually { !viewModel.segments.isEmpty }

        #expect(viewModel.clearTranscriptKeepingHistory())
        #expect(viewModel.segments.isEmpty)
        #expect(viewModel.historyStore.listSummaries().count == 1)
    }

    @Test("Delete keeps to what the clear question said when it opened, even after a save failed while it was up, as on Android")
    func clearKeepsToItsQuestion() async throws {
        let blocker = try blockedFolder()
        defer { try? FileManager.default.removeItem(at: blocker) }
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-settings-\(UUID()).json")),
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: blocker.appendingPathComponent("history", isDirectory: true))
        )
        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "בוקר טוב", isFinal: true, timestamp: 1))
        await eventually { !viewModel.segments.isEmpty }

        let asked = viewModel.clearQuestion
        #expect(asked.keepsHistory)
        viewModel.persistHistory(ended: false)
        #expect(viewModel.historySaveFailure != nil)

        #expect(!viewModel.clear(after: asked))
        #expect(!viewModel.segments.isEmpty)
        let askedAgain = viewModel.clearQuestion
        #expect(!askedAgain.keepsHistory)
        #expect(viewModel.clear(after: askedAgain))
        #expect(viewModel.segments.isEmpty)
    }

    // The star was taken off on the caption screen while the phone was full,
    // so the file kept it and the starred lines list still showed it. Its
    // Remove the star, as a tap, put the star back on the line.
    @Test("Remove the star from the starred lines list takes it off a line still on screen whose unstarring waited for room")
    func unstarFromStarredLinesOnScreen() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-history-\(UUID())", isDirectory: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        let history = TranscriptHistoryStore(directoryURL: folder)
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-settings-\(UUID()).json")),
            pipeline: pipeline,
            historyStore: history
        )
        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "Take two pills after dinner", isFinal: true, timestamp: 1))
        await eventually { !viewModel.segments.isEmpty }
        let line = try #require(viewModel.segments.last)
        viewModel.toggleStar(line)
        viewModel.waitForHistorySaves()
        let conversation = try #require(history.listSummaries().first)
        #expect(history.load(id: conversation.id)?.segments.last?.isStarred == true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        viewModel.toggleStar(line)
        viewModel.waitForHistorySaves()
        #expect(!viewModel.toggleStarInHistory(sessionID: conversation.id, segmentID: line.id, to: false), "still full: not saved, and said so")
        #expect(!viewModel.starredSegmentIDs.contains(line.id))
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        #expect(history.load(id: conversation.id)?.segments.last?.isStarred == true)

        #expect(viewModel.toggleStarInHistory(sessionID: conversation.id, segmentID: line.id, to: false))
        #expect(!viewModel.starredSegmentIDs.contains(line.id))
        #expect(history.load(id: conversation.id)?.segments.last?.isStarred == false)
    }

    @Test("a star History can't save says so and leaves the line as it was, still on screen or long gone")
    func starThatCannotBeSaved() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-history-\(UUID())", isDirectory: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        let history = TranscriptHistoryStore(directoryURL: folder)
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-settings-\(UUID()).json")),
            pipeline: pipeline,
            historyStore: history
        )
        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "בוקר טוב", isFinal: true, timestamp: 1))
        await eventually { !viewModel.segments.isEmpty }
        viewModel.persistHistory(ended: true)
        let earlier = try #require(history.listSummaries().first)
        let earlierLine = try #require(history.load(id: earlier.id)?.segments.first)
        viewModel.clearTranscript()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "ערב טוב", isFinal: true, timestamp: 2))
        await eventually { !viewModel.segments.isEmpty }
        viewModel.persistHistory(ended: false)
        viewModel.waitForHistorySaves()
        let current = try #require(history.listSummaries().first { $0.id != earlier.id })
        let line = try #require(viewModel.segments.last)

        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        #expect(!viewModel.toggleStarInHistory(sessionID: current.id, segmentID: line.id))
        #expect(!viewModel.starredSegmentIDs.contains(line.id))
        #expect(!viewModel.toggleStarInHistory(sessionID: earlier.id, segmentID: earlierLine.id))
        #expect(viewModel.savingTrouble.shouldShow)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)

        #expect(viewModel.toggleStarInHistory(sessionID: earlier.id, segmentID: earlierLine.id))
        #expect(history.load(id: current.id)?.segments.last?.isStarred == false, "the save left waiting carries no star either")
        #expect(viewModel.toggleStarInHistory(sessionID: current.id, segmentID: line.id))
        #expect(history.load(id: current.id)?.segments.last?.isStarred == true)
    }

    @Test("a name the disk refuses comes back false, so the screen says so instead of showing it")
    func nameThatCannotBeSaved() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-history-\(UUID())", isDirectory: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        let history = TranscriptHistoryStore(directoryURL: folder)
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-settings-\(UUID()).json")),
            pipeline: pipeline,
            historyStore: history
        )
        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "בוקר טוב", isFinal: true, timestamp: 1))
        await eventually { !viewModel.segments.isEmpty }
        viewModel.persistHistory(ended: true)
        let saved = try #require(history.listSummaries().first)
        viewModel.clearTranscript()

        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        #expect(!viewModel.renameConversation(id: saved.id, title: "ביקור"))
        #expect(viewModel.savingTrouble.shouldShow)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        #expect(history.load(id: saved.id)?.title == nil)

        #expect(viewModel.renameConversation(id: saved.id, title: "ביקור"))
        #expect(history.load(id: saved.id)?.title == "ביקור")
    }

    @Test("deleting every conversation takes the saving banner down at once, not at the next save")
    func deleteAllTakesTheBannerDown() async throws {
        let blocker = try blockedFolder()
        defer { try? FileManager.default.removeItem(at: blocker) }
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-settings-\(UUID()).json")),
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: blocker.appendingPathComponent("history", isDirectory: true))
        )
        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "בוקר טוב", isFinal: true, timestamp: 1))
        await eventually { !viewModel.segments.isEmpty }
        viewModel.persistHistory(ended: false)
        #expect(viewModel.savingTrouble.shouldShow)

        try viewModel.deleteAllConversations()
        #expect(viewModel.historySaveFailure == nil)
        #expect(!viewModel.savingTrouble.shouldShow)
    }

    @Test("an autosave that fails in the background puts the banner up by itself, without waiting for the next save")
    func backgroundSaveFailure() async throws {
        let blocker = try blockedFolder()
        defer { try? FileManager.default.removeItem(at: blocker) }
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-settings-\(UUID()).json")),
            pipeline: pipeline,
            historyStore: TranscriptHistoryStore(directoryURL: blocker.appendingPathComponent("history", isDirectory: true))
        )
        await viewModel.start()
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "בוקר טוב", isFinal: true, timestamp: 1))
        await eventually { !viewModel.segments.isEmpty }

        viewModel.persistHistory(ended: false, inBackground: true)
        #expect(await eventually { viewModel.savingTrouble.shouldShow })
    }
}

@Suite("LiveCaptionViewModel keyword attention")
@MainActor
struct LiveCaptionViewModelKeywordAttentionTests {
    @Test("her name said twice in a row buzzes once; both lines stay highlighted")
    func repeatedNameBuzzesOnce() async {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-attention-\(UUID()).json"))
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline)
        viewModel.addKeywordAlert(phrase: "סבתא")
        await viewModel.start()

        engine.emit(TranscriptToken(utteranceID: UUID(), text: "סבתא, בואי", isFinal: true, timestamp: 1))
        await eventually { viewModel.keywordHits.count == 1 }
        let first = viewModel.claimAttentionForNewKeywordHits()
        #expect(first?.id == viewModel.keywordHits.first?.id)
        // Screens over the captions show the one that got her attention.
        #expect(viewModel.attentionKeywordHit?.id == first?.id)

        engine.emit(TranscriptToken(utteranceID: UUID(), text: "סבתא, את שומעת?", isFinal: true, timestamp: 2))
        await eventually { viewModel.keywordHits.count == 2 }
        #expect(viewModel.claimAttentionForNewKeywordHits() == nil)
        #expect(viewModel.keywordHitSegmentIDs.count == 2)
        // Asking again with nothing new is not a second buzz either.
        #expect(viewModel.claimAttentionForNewKeywordHits() == nil)
    }

    @Test("two words from the list in one line both count, and the first one leads")
    func twoWordsInOneLine() async {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-attention-\(UUID()).json"))
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline)
        viewModel.addKeywordAlert(phrase: "סבתא")
        viewModel.addKeywordAlert(phrase: "אמבולנס")
        await viewModel.start()

        engine.emit(TranscriptToken(utteranceID: UUID(), text: "סבתא, קראי לאמבולנס", isFinal: true, timestamp: 1))
        await eventually { viewModel.keywordHits.count == 2 }
        #expect(viewModel.claimAttentionForNewKeywordHits()?.match.phrase == "סבתא")

        // Both words started their quiet period, not only the one shown.
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "האמבולנס בדרך", isFinal: true, timestamp: 2))
        await eventually { viewModel.keywordHits.count == 3 }
        #expect(viewModel.claimAttentionForNewKeywordHits() == nil)
    }
}

@Suite("LiveCaptionViewModel lock screen captions")
@MainActor
struct LiveCaptionViewModelLockScreenTests {
    @MainActor
    final class FakeLockScreen: LockScreenCaptionsDisplaying {
        var shown: [LockScreenCaptionContent] = []
        var isShowing = false
        var ends = 0
        var isAllowedBySystem = true
        /// iOS refuses to start one even though they are allowed.
        var refusesStarts = false
        var startAttempts = 0
        var lastStartFailure: String?

        func show(_ content: LockScreenCaptionContent, mayStart: Bool) -> Bool {
            if !isShowing {
                guard mayStart, isAllowedBySystem else { return false }
                startAttempts += 1
                guard !refusesStarts else {
                    lastStartFailure = "refused"
                    return false
                }
                isShowing = true
            }
            shown.append(content)
            return true
        }

        func end() {
            ends += 1
            isShowing = false
        }
    }

    private func makeViewModel(lockScreen: FakeLockScreen) -> (LiveCaptionViewModel, FakeEngine) {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-lock-\(UUID()).json"))
        let viewModel = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, postNotification: { _ in }, lockScreen: lockScreen)
        return (viewModel, engine)
    }

    @Test("listening puts the newest lines on the lock screen; pausing by hand or turning the setting off takes them away")
    func showsAndEnds() async {
        let lockScreen = FakeLockScreen()
        let (viewModel, engine) = makeViewModel(lockScreen: lockScreen)
        await viewModel.start()
        #expect(await eventually { lockScreen.isShowing })

        // Out of sight, where the lock screen is what she reads.
        viewModel.sceneActivityChanged(isActive: false)
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "the pills at eight", isFinal: true, timestamp: Date().timeIntervalSince1970))
        #expect(await eventually { lockScreen.shown.last?.lines.last?.text == CaptionLayout.directed("the pills at eight", languageCode: "he") })
        #expect(lockScreen.shown.last?.status == nil)
        viewModel.sceneActivityChanged(isActive: true)

        await viewModel.togglePause()
        #expect(await eventually { lockScreen.ends == 1 })
        await viewModel.togglePause()
        #expect(await eventually { lockScreen.isShowing })

        viewModel.display.lockScreenCaptions = false
        #expect(lockScreen.ends == 2)
        #expect(!lockScreen.isShowing)
    }

    @Test("closing the app takes the captions off the lock screen, and nothing puts them back")
    func closingTheAppEndsTheLockScreen() async {
        let lockScreen = FakeLockScreen()
        let (viewModel, engine) = makeViewModel(lockScreen: lockScreen)
        await viewModel.start()
        #expect(await eventually { lockScreen.isShowing })

        viewModel.appWillTerminate()
        #expect(lockScreen.ends == 1)
        #expect(!lockScreen.isShowing)

        engine.emit(TranscriptToken(utteranceID: UUID(), text: "the pills at eight", isFinal: true, timestamp: Date().timeIntervalSince1970))
        viewModel.sceneActivityChanged(isActive: false)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(!lockScreen.isShowing)
        #expect(lockScreen.startAttempts == 1)
    }

    @Test("until a caption size is chosen, large phone text makes the lock screen's lines large; a size chosen by hand decides them again")
    func lockScreenFollowsThePhonesTextSize() async {
        let lockScreen = FakeLockScreen()
        let (viewModel, engine) = makeViewModel(lockScreen: lockScreen)
        viewModel.phoneBodySize = 28
        await viewModel.start()
        #expect(await eventually { lockScreen.isShowing })
        viewModel.sceneActivityChanged(isActive: false)
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "the pills at eight", isFinal: true, timestamp: Date().timeIntervalSince1970))
        #expect(await eventually { lockScreen.shown.last?.lines.last?.text == CaptionLayout.directed("the pills at eight", languageCode: "he") })
        #expect(lockScreen.shown.last?.textSize == .large)

        viewModel.display.fontSize = 30
        #expect(await eventually { lockScreen.shown.last?.textSize == .regular })
    }

    @Test("the notice that captions left the lock screen is taken back once opening the app puts them there again")
    func endedNoticeWithdrawn() async {
        let lockScreen = FakeLockScreen()
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder())
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-lock-\(UUID()).json"))
        var posted: [String] = []
        var withdrawn: [String] = []
        let viewModel = LiveCaptionViewModel(
            settingsStore: store,
            pipeline: pipeline,
            postNotification: { posted.append($0.identifier) },
            withdrawNotification: { withdrawn.append($0) },
            lockScreen: lockScreen
        )
        await viewModel.start()
        #expect(await eventually { lockScreen.isShowing })
        viewModel.sceneActivityChanged(isActive: false)
        lockScreen.isShowing = false
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "the bus is here", isFinal: true, timestamp: Date().timeIntervalSince1970))
        #expect(await eventually { posted.contains(LockScreenCaptions.endedNotice.identifier) })
        #expect(!withdrawn.contains(LockScreenCaptions.endedNotice.identifier))

        viewModel.sceneActivityChanged(isActive: true)
        #expect(await eventually { lockScreen.isShowing })
        #expect(await eventually { withdrawn.contains(LockScreenCaptions.endedNotice.identifier) })
    }

    @Test("with the app in front, new lines wait; leaving the app sends them at once")
    func slowerInFront() async {
        let lockScreen = FakeLockScreen()
        let (viewModel, engine) = makeViewModel(lockScreen: lockScreen)
        await viewModel.start()
        #expect(await eventually { lockScreen.isShowing })
        #expect(await eventually { viewModel.phase.isListening })
        try? await Task.sleep(for: .milliseconds(200))
        let sentBefore = lockScreen.shown.count

        engine.emit(TranscriptToken(utteranceID: UUID(), text: "coffee is ready", isFinal: true, timestamp: Date().timeIntervalSince1970))
        #expect(await eventually { viewModel.segments.last?.text == "coffee is ready" })
        try? await Task.sleep(for: .milliseconds(300))
        #expect(lockScreen.shown.count == sentBefore)

        viewModel.sceneActivityChanged(isActive: false)
        #expect(await eventually { lockScreen.shown.last?.lines.last?.text == CaptionLayout.directed("coffee is ready", languageCode: "he") })
    }

    @Test("with the app in the background none can be started; back in front it starts")
    func startsOnlyInFront() async {
        let lockScreen = FakeLockScreen()
        let (viewModel, _) = makeViewModel(lockScreen: lockScreen)
        viewModel.sceneActivityChanged(isActive: false)
        await viewModel.start()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(!lockScreen.isShowing)

        viewModel.sceneActivityChanged(isActive: true)
        #expect(lockScreen.isShowing)
    }

    @Test("with Live Activities off in iOS Settings nothing shows, and settings can say so")
    func offInSystemSettings() async {
        let lockScreen = FakeLockScreen()
        lockScreen.isAllowedBySystem = false
        let (viewModel, _) = makeViewModel(lockScreen: lockScreen)
        #expect(!viewModel.lockScreenCaptionsAllowedBySystem)
        await viewModel.start()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(!lockScreen.isShowing)

        // Switched on in Settings: coming back to the app starts them.
        lockScreen.isAllowedBySystem = true
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.sceneActivityChanged(isActive: true)
        #expect(viewModel.lockScreenCaptionsAllowedBySystem)
        #expect(lockScreen.isShowing)
    }

    @Test("a start iOS refuses isn't asked for again with every new line; back in front it is")
    func refusedStartIsNotRetriedPerLine() async {
        let lockScreen = FakeLockScreen()
        lockScreen.refusesStarts = true
        let (viewModel, engine) = makeViewModel(lockScreen: lockScreen)
        await viewModel.start()
        #expect(await eventually { lockScreen.startAttempts == 1 })
        for n in 1...5 {
            engine.emit(TranscriptToken(utteranceID: UUID(), text: "line \(n)", isFinal: true, timestamp: Date().timeIntervalSince1970))
        }
        #expect(await eventually { viewModel.segments.last?.text == "line 5" })
        try? await Task.sleep(for: .milliseconds(200))
        #expect(lockScreen.startAttempts == 1)
        #expect(viewModel.lockScreenCaptionsLastStartFailure == "refused")

        lockScreen.refusesStarts = false
        viewModel.sceneActivityChanged(isActive: false)
        viewModel.sceneActivityChanged(isActive: true)
        #expect(lockScreen.startAttempts == 2)
        #expect(lockScreen.isShowing)
    }

    @Test("a call keeps the lock screen captions, saying why they paused")
    func callKeepsThem() async {
        let lockScreen = FakeLockScreen()
        let (viewModel, _) = makeViewModel(lockScreen: lockScreen)
        await viewModel.start()
        #expect(await eventually { lockScreen.isShowing })
        viewModel.systemInterruptionChanged(began: true)
        #expect(await eventually { lockScreen.shown.last?.status != nil })
        #expect(lockScreen.ends == 0)
    }
}

@Suite("LiveCaptionViewModel after iOS ended the app during a model load")
@MainActor
struct LiveCaptionViewModelModelLoadCrashTests {
    private let heavy = "ozen-turbo-hebrew-a3-8bit"

    private func makeViewModel(check: DeviceModelCheck? = nil) throws -> (LiveCaptionViewModel, ModelLoadingMarker) {
        let (store, marker) = try makeSaved(check: check)
        return (launched(store, marker), marker)
    }

    private func makeSaved(check: DeviceModelCheck? = nil) throws -> (SettingsStore, ModelLoadingMarker) {
        let marker = ModelLoadingMarker(folder: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-loadcrash-\(UUID())", isDirectory: true))
        let store = SettingsStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-loadcrash-\(UUID()).json"))
        var settings = AppSettings.default
        settings.engine = .whisperKit
        settings.whisperModelVariant = heavy
        settings.deviceModelCheck = check
        try store.save(settings)
        marker.begin(heavy)
        return (store, marker)
    }

    private func launched(_ store: SettingsStore, _ marker: ModelLoadingMarker) -> LiveCaptionViewModel {
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in FakeEngine(kind: settings.engine) },
            embedder: FakeEmbedder()
        )
        return LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, synthesizer: FakeSynthesizer(), modelLoadingMarker: marker)
    }

    @Test("relaunch waits for a choice even if the phone has no lighter model")
    func smallestCrashedModelWaits() async throws {
        let (store, marker) = try makeSaved()
        var saved = store.load()
        saved.whisperModelVariant = "tiny"
        saved.handPickedWhisperVariant = "tiny"
        try store.save(saved)
        marker.begin("tiny")
        let first = launched(store, marker)
        await first.launch(pending: nil)
        #expect(first.phase == .idle)
        #expect(first.visibleModelLoadCrash == "tiny")
        #expect(first.modelLoadCrashOffer == nil)
        let second = launched(store, marker)
        defer { second.pipeline.stop() }
        await second.launch(pending: nil)
        #expect(second.phase == .idle)
        #expect(second.visibleModelLoadCrash == "tiny")
        await second.retryCrashedModel("tiny")
        #expect(second.phase.isListening)
        #expect(second.visibleModelLoadCrash == nil)
    }

    @Test("choosing the phone while the backup is on hold waits for an explicit retry", arguments: [false, true])
    func changingToHeldPhoneModel(paused: Bool) async throws {
        let (store, marker) = try makeSaved()
        var saved = store.load()
        saved.engine = .homeServer
        try store.save(saved)
        let phone = FakeEngine(kind: .whisperKit)
        let remote = FakeEngine(kind: .homeServer)
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.engine == .whisperKit ? phone : remote },
            embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled
        )
        let model = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, modelLoadingMarker: marker)
        defer { pipeline.stop() }
        await model.launch(pending: nil)
        try #require(await eventually { model.phase.isListening })
        if paused { pipeline.pause() }
        await model.setEngine(.whisperKit)
        #expect(model.phase == .idle)
        #expect(phone.prepareCount == 0)
        #expect(model.visibleModelLoadCrash == heavy)
        await model.retryCrashedModel(heavy)
        #expect(await eventually { model.phase.isListening && pipeline.activeEngineKind == .whisperKit })
        #expect(phone.prepareCount > 0)
    }

    @Test("remote captions keep a crashed backup on hold across launch and retry until its own Try again")
    func backupCrashAcrossLaunches() async throws {
        for kind in [TranscriptionEngineKind.homeServer, .cloud] {
            let (store, marker) = try makeSaved()
            var saved = store.load()
            saved.engine = kind
            try store.save(saved)
            let phone = FakeEngine(kind: .whisperKit)
            @MainActor func opening(_ remote: FakeEngine) -> LiveCaptionViewModel {
                let pipeline = CaptionPipeline(
                    audio: FakeAudioCapturer(),
                    engineFactory: { $0.engine == .whisperKit ? phone : remote },
                    embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled
                )
                return LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, modelLoadingMarker: marker)
            }
            let working = FakeEngine(kind: kind)
            let first = opening(working)
            await first.launch(pending: nil)
            #expect(await eventually { first.phase.isListening && first.pipeline.activeEngineKind == kind })
            #expect(first.modelLoadCrashOffer == nil)
            if kind == .cloud { #expect(await working.askPhoneModelCheck() == false) }
            first.pipeline.stop()
            marker.setAside()

            let failure: EngineUnavailability.Kind = kind == .cloud ? .cloudKeyNeeded : .homeServerRejected
            let remote = FakeEngine(kind: kind, availability: .unavailable(failure, "test"))
            let next = opening(remote)
            defer { next.pipeline.stop() }
            await next.launch(pending: nil)
            #expect(await eventually { !next.pipeline.isRecoveringByItself })
            #expect(next.phase.failure?.engineUnavailability?.kind == failure)
            await next.retry()
            #expect(await eventually { !next.pipeline.isRecoveringByItself })
            #expect(next.phase.failure?.engineUnavailability?.kind == failure)
            #expect(phone.prepareCount == 0)
            #expect(next.visibleModelLoadCrash == heavy)
            await next.retryCrashedModel("another model")
            #expect(next.visibleModelLoadCrash == heavy)
            await next.retryCrashedModel(heavy)
            #expect(await eventually { next.phase.isListening && next.pipeline.activeEngineKind == .whisperKit })
            #expect(phone.prepareCount > 0)
            #expect(!marker.takeAtLaunch(current: heavy))
        }
    }

    @Test("iOS ending the app while the card waits brings the card back at the next launch, not another load of that model")
    func endedWhileTheCardWaits() async throws {
        let (store, marker) = try makeSaved()
        let first = launched(store, marker)
        await first.launch(pending: nil)
        let offered = try #require(first.modelLoadCrashOffer)
        marker.setAside()
        let next = launched(store, marker)
        await next.launch(pending: nil)
        #expect(next.modelLoadCrashOffer == offered)
        #expect(!next.phase.isListening)
    }

    @Test("a card answered with Try again doesn't come back at the next launch")
    func answeredCardStaysAway() async throws {
        let (store, marker) = try makeSaved()
        let first = launched(store, marker)
        await first.launch(pending: nil)
        #expect(first.modelLoadCrashOffer != nil)
        await first.start()
        let next = launched(store, marker)
        await next.launch(pending: nil)
        #expect(next.modelLoadCrashOffer == nil)
        #expect(next.phase.isListening)
    }

    @Test("a timing saved on another phone doesn't decide the lighter model offered on this one")
    func timingFromAnotherPhone() async throws {
        let mid = "large-v3-v20240930_626MB"
        let slow = LivePassMeasurement(variant: mid, averageSeconds: 5, passes: DeviceModelAdvisor.minimumMeasuredPasses + 5, fitEligible: true)
        let elsewhere = DeviceModelCheck(deviceName: "another phone", supported: DeviceModelTable.check(measurement: nil).supported, measurement: slow, checkedAt: 1)
        let (viewModel, _) = try makeViewModel(check: elsewhere)
        let language = viewModel.settings.spokenLanguage
        let here = ModelLoadCrash.lighter(current: heavy, language: language, check: DeviceModelTable.check(measurement: nil))
        #expect(here != ModelLoadCrash.lighter(current: heavy, language: language, check: DeviceModelTable.check(measurement: slow)))
        await viewModel.launch(pending: nil)
        #expect(viewModel.modelLoadCrashOffer == here)
    }

    @Test("a phone check saved before the memory was kept gets this phone's memory at launch")
    func oldCheckGetsMemory() throws {
        let old = DeviceModelCheck(deviceName: DeviceModelTable.currentDeviceName, supported: ["openai_whisper-base"], checkedAt: 5)
        let (store, marker) = try makeSaved(check: old)
        let viewModel = launched(store, marker)
        #expect(viewModel.settings.deviceModelCheck?.memoryBytes == DeviceModelTable.memoryBytes)
        #expect(store.load().deviceModelCheck?.memoryBytes == DeviceModelTable.memoryBytes)
        #expect(viewModel.settings.deviceModelCheck?.supported == ["openai_whisper-base"])
    }

    @Test("the card waits instead of loading the model again, and a \"write to me\" request still opens the pad")
    func bigTextWhileTheCardWaits() async throws {
        let (viewModel, _) = try makeViewModel()
        await viewModel.launch(pending: .showBigText)
        #expect(viewModel.modelLoadCrashOffer != nil)
        #expect(viewModel.isShowingBigText)
        #expect(!viewModel.phase.isListening)
    }

    @Test("a model picked before the card is answered puts the card away, and Switch can't undo the pick")
    func modelChangedBeforeTheCardIsAnswered() async throws {
        let (viewModel, _) = try makeViewModel()
        await viewModel.launch(pending: nil)
        let offered = try #require(viewModel.modelLoadCrashOffer)
        let picked = offered == "tiny" ? "base" : "tiny"
        await viewModel.setWhisperModel(picked)
        #expect(viewModel.modelLoadCrashOffer == nil)
        await viewModel.acceptModelLoadCrashOffer()
        #expect(viewModel.settings.whisperModelVariant == picked)
    }

    @Test("captions started by Siri or a Shortcut put the card away")
    func startedFromOutside() async throws {
        let (viewModel, _) = try makeViewModel()
        await viewModel.launch(pending: nil)
        #expect(viewModel.modelLoadCrashOffer != nil)
        await viewModel.perform(.startCaptions)
        #expect(viewModel.modelLoadCrashOffer == nil)
    }

    @Test("a model picked and put back before the card is answered doesn't bring the card back")
    func switchingAwayAndBack() async throws {
        let (viewModel, _) = try makeViewModel()
        await viewModel.launch(pending: nil)
        let offered = try #require(viewModel.modelLoadCrashOffer)
        await viewModel.setWhisperModel(offered == "tiny" ? "base" : "tiny")
        await viewModel.setWhisperModel(heavy)
        #expect(viewModel.modelLoadCrashOffer == nil)
    }

    @Test("with another caption engine picked, the card for the phone's model is put away")
    func anotherEngine() async throws {
        let (viewModel, _) = try makeViewModel()
        await viewModel.launch(pending: nil)
        #expect(viewModel.modelLoadCrashOffer != nil)
        await viewModel.setEngine(.appleSpeech)
        #expect(viewModel.modelLoadCrashOffer == nil)
    }
}
