import Foundation
import Testing
import OzenKit
import OzenPlatform
@testable import Ozen

@MainActor
struct PairingWriteTests {
    @Test func savedAddressSelectsCodeEvenIfCleanupWasInterrupted() async throws {
        await HomeServerCodeGate.enter()
        defer { HomeServerCodeGate.leave() }
        defer { HomeServerCodeStore.remove() }
        var settings = AppSettings.default
        settings.homeServerAddress = "wss://first.example.org"
        try #require(HomeServerCodeStore.save("firsttest"))
        let next = try #require(HomeServerPairing(address: "wss://second.example.org", code: "secondtest"))
        let finish = try #require(HomeServerCodeStore.stage(next, replacing: settings))
        let previousMatches = HomeServerCodeStore.read(for: settings) == "firsttest"
        #expect(previousMatches)
        settings.usePairing(next)
        let nextMatches = HomeServerCodeStore.read(for: settings) == next.code
        #expect(nextMatches)
        finish(true)
    }

    @Test func failedAddressWriteKeepsPreviousPairAfterRestart() async throws {
        await HomeServerCodeGate.enter()
        defer { HomeServerCodeGate.leave() }
        let disk = FileManager.default
        let folder = disk.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let held = folder.appendingPathExtension("held")
        let file = folder.appendingPathComponent("settings.json")
        let store = SettingsStore(fileURL: file)
        let vm = LiveCaptionViewModel(settingsStore: store, pipeline: makePipeline().0)
        defer {
            HomeServerCodeStore.remove()
            try? disk.removeItem(at: folder)
            try? disk.removeItem(at: held)
        }
        vm.openURL(try #require(URL(string: "ozen://pair?address=wss://first.example.org&code=firsttest")))
        try #require(await vm.acceptPendingPairing())
        let old = try #require(HomeServerCodeStore.read())
        try disk.moveItem(at: folder, to: held)
        try Data().write(to: folder)
        vm.openURL(try #require(URL(string: "ozen://pair?address=wss://second.example.org&code=secondtest")))
        let accepted = await vm.acceptPendingPairing()
        #expect(!accepted)
        #expect(vm.pairingSaveFailed)
        #expect(vm.settings.homeServerAddress == "wss://first.example.org")
        try disk.removeItem(at: folder)
        try disk.moveItem(at: held, to: folder)
        #expect(SettingsStore(fileURL: file).load().homeServerAddress == "wss://first.example.org")
        let preserved = HomeServerCodeStore.read() == old
        #expect(preserved)
    }
}
