import Foundation
import Testing
@testable import OzenKit

@Suite("A 3 GB iPhone or iPad gets a model it can run")
struct LowMemoryModelTests {
    static let base = ["openai_whisper-tiny", "openai_whisper-base"]
    static let a15 = base + ["openai_whisper-small", "openai_whisper-large-v3_947MB", "openai_whisper-large-v3-v20240930_626MB"]
    static let everything = a15 + ["openai_whisper-large-v3", "openai_whisper-large-v3-v20240930"]
    static let threeGB: Int64 = 2_900_000_000
    static let fourGB: Int64 = 3_700_000_000

    static func check(_ supported: [String], memory: Int64?) -> DeviceModelCheck {
        DeviceModelCheck(deviceName: "test", supported: supported, checkedAt: 1, memoryBytes: memory)
    }

    static func option(_ variant: String) -> WhisperModelOption {
        WhisperModelCatalog.option(for: variant)!
    }

    @Test("a 3 GB iPad that WhisperKit's list doesn't name is recommended Base, not the 819 MB Hebrew model")
    func unlistedThreeGBDeviceGetsBase() {
        let check = Self.check(Self.everything, memory: Self.threeGB)
        #expect(DeviceModelAdvisor.recommendedVariant(for: .hebrew, on: check) == "base")
        #expect(DeviceModelAdvisor.recommendedVariant(for: .english, on: check) == "base")
        #expect(DeviceModelAdvisor.fit(of: Self.option("ozen-turbo-hebrew-a3-8bit"), on: check) == .tooSlow)
        #expect(DeviceModelAdvisor.fit(of: Self.option("small"), on: check) == .tooSlow)
        #expect(DeviceModelAdvisor.fit(of: Self.option("base"), on: check) == .keepsUp)
    }

    @Test("a 4 GB phone, and one whose memory isn't known, are recommended as before")
    func fourGBAndUnknownUnchanged() {
        #expect(DeviceModelAdvisor.recommendedVariant(for: .hebrew, on: Self.check(Self.a15, memory: Self.fourGB)) == "ozen-turbo-hebrew-a3-8bit")
        #expect(DeviceModelAdvisor.recommendedVariant(for: .hebrew, on: Self.check(Self.everything, memory: nil)) == "ozen-turbo-hebrew-a3-8bit")
        #expect(DeviceModelAdvisor.recommendedVariant(for: .english, on: Self.check(Self.a15, memory: Self.fourGB)) == "large-v3-v20240930_626MB")
    }

    @Test("the line sits between the most a 3 GB device can report and what a 4 GB one does")
    func lineBetweenThreeAndFourGB() {
        let threeGiB: Int64 = 3 * 1_073_741_824
        #expect(DeviceModelAdvisor.fit(of: Self.option("small"), on: Self.check(Self.everything, memory: threeGiB)) == .tooSlow)
        #expect(DeviceModelAdvisor.fit(of: Self.option("small"), on: Self.check(Self.everything, memory: Self.fourGB)) == .keepsUp)
    }

    @Test("a check saved before memory was kept still reads, with the memory unknown")
    func oldCheckDecodes() throws {
        let json = #"{"deviceName":"iPad11,3","supported":["openai_whisper-base"],"checkedAt":5}"#
        let check = try JSONDecoder().decode(DeviceModelCheck.self, from: Data(json.utf8))
        #expect(check.memoryBytes == nil)
        #expect(check.supported == ["openai_whisper-base"])
        let again = try JSONDecoder().decode(DeviceModelCheck.self, from: JSONEncoder().encode(Self.check(Self.base, memory: Self.threeGB)))
        #expect(again.memoryBytes == Self.threeGB)
    }

    @Test("a check saved on this phone before memory was kept gets the memory, so a 3 GB iPad stops being recommended the big model")
    func oldCheckGetsMemory() throws {
        let old = DeviceModelCheck(deviceName: "iPad11,3", supported: Self.everything, checkedAt: 5)
        let filled = try #require(DeviceModelAdvisor.withMemory(old, onDevice: "iPad11,3", memoryBytes: Self.threeGB))
        #expect(filled.memoryBytes == Self.threeGB)
        #expect(filled.supported == old.supported)
        #expect(filled.checkedAt == old.checkedAt)
        #expect(DeviceModelAdvisor.recommendedVariant(for: .hebrew, on: filled) == "base")
    }

    @Test("a check from another phone, one that already has the memory, or none at all is left alone")
    func otherChecksKeepTheirMemory() {
        let old = DeviceModelCheck(deviceName: "iPad11,3", supported: Self.everything, checkedAt: 5)
        #expect(DeviceModelAdvisor.withMemory(old, onDevice: "iPhone14,5", memoryBytes: Self.threeGB) == nil)
        #expect(DeviceModelAdvisor.withMemory(Self.check(Self.everything, memory: Self.fourGB), onDevice: "test", memoryBytes: Self.threeGB) == nil)
        #expect(DeviceModelAdvisor.withMemory(nil, onDevice: "test", memoryBytes: Self.threeGB) == nil)
    }

    @Test("after iOS ended the app loading the Hebrew model on an iPhone XR, Base is offered")
    func lighterOnXR() {
        let check = Self.check(Self.base, memory: Self.threeGB)
        #expect(ModelLoadCrash.lighter(current: "ozen-turbo-hebrew-a3-8bit", language: .hebrew, check: check) == "base")
    }

    @Test("a lighter model the memory can't hold loses to one it can")
    func lighterMustFitMemory() {
        let check = Self.check(Self.everything, memory: Self.threeGB)
        #expect(ModelLoadCrash.lighter(current: "ozen-turbo-hebrew-a3-8bit", language: .hebrew, check: check) == "base")
    }

    @Test("on a roomier phone, or with nothing known, the best lighter model is offered")
    func lighterOnRoomyPhone() {
        #expect(ModelLoadCrash.lighter(current: "ozen-turbo-hebrew-a3-8bit", language: .hebrew, check: Self.check(Self.a15, memory: Self.fourGB)) == "large-v3-v20240930_626MB")
        #expect(ModelLoadCrash.lighter(current: "ozen-turbo-hebrew-a3-8bit", language: .hebrew, check: nil) == "large-v3-v20240930_626MB")
        #expect(ModelLoadCrash.lighter(current: "large-v3-v20240930", language: .english, check: nil) == "large-v3-v20240930_626MB")
    }

    @Test("for another language a Hebrew-only model is never offered")
    func lighterSkipsHebrewOnly() {
        let offered = ModelLoadCrash.lighter(current: "large-v3", language: .english, check: nil)
        #expect(offered != nil)
        #expect(offered.flatMap { WhisperModelCatalog.option(for: $0) }?.isHebrewOnly == false)
    }

    @Test("nothing is offered for the lightest model or one the catalog doesn't know")
    func nothingLighter() {
        #expect(ModelLoadCrash.lighter(current: "tiny", language: .hebrew, check: nil) == nil)
        #expect(ModelLoadCrash.lighter(current: "not-a-model", language: .hebrew, check: nil) == nil)
    }
}

@Suite("The note that a model load was under way")
struct ModelLoadingMarkerTests {
    private let temporary = TemporaryFolder("loading")

    private func newMarker() -> ModelLoadingMarker {
        ModelLoadingMarker(folder: temporary.url.appendingPathComponent(UUID().uuidString, isDirectory: true))
    }

    @Test("a load the app never came back from is found once, at the next launch")
    func endedDuringLoad() {
        let marker = newMarker()
        marker.begin("ozen-turbo-hebrew-a3-8bit")
        #expect(marker.takeAtLaunch(current: "ozen-turbo-hebrew-a3-8bit"))
        #expect(!marker.takeAtLaunch(current: "ozen-turbo-hebrew-a3-8bit"))
    }

    @Test("a held backup survives another remote opening until the selection changes")
    func heldBackup() {
        let marker = newMarker()
        marker.begin("base")
        #expect(marker.takeAtLaunch(current: "base", keepingMatch: true))
        marker.setAside()
        #expect(marker.takeAtLaunch(current: "base", keepingMatch: true))
        #expect(!marker.takeAtLaunch(current: "small", keepingMatch: true))
        #expect(!marker.takeAtLaunch(current: "base"))
    }

    @Test("a load that finished, or failed without ending the app, leaves nothing")
    func settled() {
        let marker = newMarker()
        let note = marker.begin("base")
        marker.settle(note)
        #expect(!marker.takeAtLaunch(current: "base"))
        #expect(!newMarker().takeAtLaunch(current: "base"))
    }

    @Test("only a load of the model in use counts, and launch clears the others")
    func otherModel() {
        let marker = newMarker()
        marker.begin("small")
        #expect(!marker.takeAtLaunch(current: "base"))
        let small = marker.begin("small")
        marker.begin("base")
        marker.settle(small)
        #expect(marker.takeAtLaunch(current: "base"))
    }

    @Test("two loads of the same model at once: the one still going keeps its note when the other ends")
    func overlappingLoads() {
        let marker = newMarker()
        let first = marker.begin("base")
        marker.begin("base")
        marker.settle(first)
        #expect(marker.takeAtLaunch(current: "base"))
    }

    @Test("a load begun with the app in the background leaves no note: iOS ends background apps for reasons of its own")
    func backgroundLoad() {
        let marker = newMarker()
        marker.begin("ozen-turbo-hebrew-a3-8bit", inBackground: true)
        #expect(!marker.takeAtLaunch(current: "ozen-turbo-hebrew-a3-8bit"))
    }

    @Test("an offer still unanswered when the app ended comes back at the next launch, and only for its model")
    func heldOffer() {
        let marker = newMarker()
        marker.hold("ozen-turbo-hebrew-a3-8bit")
        marker.setAside()
        #expect(marker.takeAtLaunch(current: "ozen-turbo-hebrew-a3-8bit"))
        marker.hold("ozen-turbo-hebrew-a3-8bit")
        #expect(!marker.takeAtLaunch(current: "base"))
        #expect(!marker.takeAtLaunch(current: "ozen-turbo-hebrew-a3-8bit"))
    }

    @Test("an answered offer doesn't come back")
    func releasedOffer() {
        let marker = newMarker()
        marker.hold("ozen-turbo-hebrew-a3-8bit")
        marker.release()
        #expect(!marker.takeAtLaunch(current: "ozen-turbo-hebrew-a3-8bit"))
    }

    @Test("going to the background sets aside a load already under way")
    func lockedDuringLoad() {
        let marker = newMarker()
        marker.begin("ozen-turbo-hebrew-a3-8bit")
        marker.setAside()
        #expect(!marker.takeAtLaunch(current: "ozen-turbo-hebrew-a3-8bit"))
        marker.begin("base")
        #expect(marker.takeAtLaunch(current: "base"))
    }
}
