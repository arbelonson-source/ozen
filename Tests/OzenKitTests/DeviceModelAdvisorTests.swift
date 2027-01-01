import Foundation
import Testing
@testable import OzenKit

@Suite("Which speech model suits this phone")
struct DeviceModelAdvisorTests {
    static let base = ["openai_whisper-tiny", "openai_whisper-base"]
    static let a14 = base + ["openai_whisper-small"]
    static let a15 = a14 + [
        "openai_whisper-large-v3_947MB",
        "openai_whisper-large-v3-v20240930_626MB",
    ]
    static let mClass = a15 + [
        "openai_whisper-large-v3",
        "openai_whisper-large-v3-v20240930",
    ]

    static func check(_ supported: [String], measured: LivePassMeasurement? = nil) -> DeviceModelCheck {
        DeviceModelCheck(deviceName: "test", supported: supported, measurement: measured, checkedAt: 1)
    }

    static func option(_ variant: String) -> WhisperModelOption {
        WhisperModelCatalog.option(for: variant)!
    }

    @Test("the first check, list, caption offer and backup agree about Turbo timing")
    func turboPasses() throws {
        struct Row: Decodable {
            let seconds: Double
            let keep: Bool
        }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Tests/Fixtures/logic/turbo-pass.json"))
        for language in [UILanguage.hebrew, .arabic, .english] {
            let turbo = WhisperModelCatalog.recommendedVariant(for: language)
            #expect(DeviceModelAdvisor.variantAfterFirstCheck(current: turbo, language: language, check: Self.check(Self.a15)) == nil)
            for row in try JSONDecoder().decode([Row].self, from: data) {
                let timing = LivePassMeasurement(variant: turbo, averageSeconds: row.seconds, passes: 25, fitEligible: true)
                let check = Self.check(Self.a15, measured: timing)
                let change = DeviceModelAdvisor.variantAfterFirstCheck(current: turbo, language: language, check: check)
                let chosen = change ?? turbo
                let listed = DeviceModelAdvisor.ordered(for: language, on: check).first?.variant
                let offered = ModelFitWatch.offer(check: check, current: turbo, language: language, dismissed: [], device: "test")
                let backup = BackupModel.variantToOffer(wanted: chosen, language: language, memoryBytes: nil)?.variant
                let expected = row.keep ? turbo : "small"
                let context = Comment(rawValue: "\(language) \(row.seconds)s")
                #expect(chosen == expected, context)
                #expect(listed == expected, context)
                #expect(offered == (row.keep ? nil : "small"), context)
                #expect(backup == expected, context)
                #expect(BackupModel.selectionForBackup(selected: turbo, language: language, memoryBytes: nil) == turbo, context)
                #expect(DeviceModelAdvisor.variantAfterFirstCheck(current: turbo, language: language, check: check, picked: true) == nil)
            }
        }
    }

    @Test("a smaller automatic choice gets one offer and a manual choice stays alone")
    func returnToTurbo() throws {
        for language in [UILanguage.hebrew, .arabic, .english] {
            var settings = AppSettings.default
            settings.hasCompletedOnboarding = true
            settings.spokenLanguage = language
            settings.whisperModelVariant = "small"
            let turbo = WhisperModelCatalog.recommendedVariant(for: language)
            settings.deviceModelCheck = Self.check(Self.a15, measured: .init(variant: turbo, averageSeconds: 1, passes: 25, fitEligible: true))
            #expect(settings.offersBetterModel())
            #expect(settings.recommendedWhisperVariant == turbo)
            #expect(Self.option(settings.recommendedWhisperVariant).sizeMB == (language == .hebrew ? 819 : 626))
            #expect(settings.whisperModelVariant == "small")
            settings.handPickedWhisperVariant = "small"
            #expect(!settings.offersBetterModel())
            settings.handPickedWhisperVariant = nil
            settings.snoozeBetterModelOffer()
            let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
            #expect(!saved.offersBetterModel(at: .distantFuture))
        }
    }

    @Test("a phone that Argmax lists the Turbo class for keeps up with Ozen's Hebrew model, and it is recommended")
    func newPhoneGetsOzenModel() {
        let check = Self.check(Self.a15)
        #expect(DeviceModelAdvisor.fit(of: Self.option("ozen-turbo-hebrew-a3-8bit"), on: check) == .keepsUp)
        #expect(DeviceModelAdvisor.recommendedVariant(for: .hebrew, on: check) == "ozen-turbo-hebrew-a3-8bit")
    }

    @Test("an older phone is told the big models are too slow and is recommended the best one its list holds")
    func olderPhoneGetsSmall() {
        let check = Self.check(Self.a14)
        #expect(DeviceModelAdvisor.fit(of: Self.option("ozen-turbo-hebrew-a3-8bit"), on: check) == .tooSlow)
        #expect(DeviceModelAdvisor.fit(of: Self.option("large-v3-v20240930_626MB"), on: check) == .tooSlow)
        #expect(DeviceModelAdvisor.fit(of: Self.option("small"), on: check) == .keepsUp)
        #expect(DeviceModelAdvisor.recommendedVariant(for: .hebrew, on: check) == "small")
    }

    @Test("the oldest phones get Base: nothing larger is on their list")
    func oldestPhoneGetsBase() {
        let check = Self.check(Self.base)
        #expect(DeviceModelAdvisor.recommendedVariant(for: .hebrew, on: check) == "base")
        #expect(DeviceModelAdvisor.recommendedVariant(for: .english, on: check) == "base")
    }

    @Test("a compressed Small shares Small's place on the list, and the Hebrew models share Turbo's")
    func sharedListNames() {
        #expect(DeviceModelAdvisor.fit(of: Self.option("small_216MB"), on: Self.check(Self.a14)) == .keepsUp)
        #expect(DeviceModelAdvisor.fit(of: Self.option("ivrit-large-v3-turbo-8bit"), on: Self.check(Self.a15)) == .keepsUp)
        #expect(DeviceModelAdvisor.fit(of: Self.option("ivrit-large-v3-turbo-8bit"), on: Self.check(Self.a14)) == .tooSlow)
    }

    @Test("a model Argmax lists for no phone, and the ones too slow to feel live, are too slow even where listed")
    func neverListedOrTooSlow() {
        let check = Self.check(Self.mClass)
        #expect(DeviceModelAdvisor.fit(of: Self.option("medium"), on: check) == .tooSlow)
        #expect(DeviceModelAdvisor.fit(of: Self.option("large-v3"), on: check) == .tooSlow)
        #expect(DeviceModelAdvisor.fit(of: Self.option("large-v3_947MB"), on: check) == .tooSlow)
    }

    @Test("another language is recommended the general Turbo, never a model trained for Hebrew alone")
    func otherLanguages() {
        let check = Self.check(Self.a15)
        #expect(DeviceModelAdvisor.recommendedVariant(for: .french, on: check) == "large-v3-v20240930_626MB")
        #expect(DeviceModelAdvisor.recommendedVariant(for: .french, on: Self.check(Self.a14)) == "small")
    }

    @Test("with no check done the catalog's own recommendation stands")
    func noCheck() {
        #expect(DeviceModelAdvisor.recommendedVariant(for: .hebrew, on: nil) == WhisperModelCatalog.recommendedVariant)
        #expect(DeviceModelAdvisor.recommendedVariant(for: .german, on: nil) == WhisperModelCatalog.generalVariant)
    }

    @Test("passes timed on the phone: up to 1.5 s keeps up, up to 3 s is a little behind, longer is too slow")
    func measuredThresholds() {
        let turbo = Self.option("ozen-turbo-hebrew-a3-8bit")
        func fit(_ seconds: Double) -> ModelFit {
            let measured = LivePassMeasurement(variant: "ozen-turbo-hebrew-a3-8bit", averageSeconds: seconds, passes: 8)
            return DeviceModelAdvisor.fit(of: turbo, on: Self.check(Self.a15, measured: measured))
        }
        #expect(fit(0.4) == .keepsUp)
        #expect(fit(0.6) == .keepsUp)
        #expect(fit(0.9) == .keepsUp)
        #expect(fit(1.2) == .keepsUp)
        #expect(fit(1.5) == .keepsUp)
        #expect(fit(1.5001) == .aLittleBehind)
        #expect(fit(1.9) == .aLittleBehind)
        #expect(fit(3.0) == .aLittleBehind)
        #expect(fit(3.0001) == .tooSlow)
    }

    @Test("too few timed passes prove nothing")
    func fewPassesIgnored() {
        let measured = LivePassMeasurement(variant: "ozen-turbo-hebrew-a3-8bit", averageSeconds: 3, passes: 2)
        let check = Self.check(Self.a15, measured: measured)
        #expect(DeviceModelAdvisor.fit(of: Self.option("ozen-turbo-hebrew-a3-8bit"), on: check) == .keepsUp)
    }

    @Test("a model that fell behind makes models as slow or slower too slow, and the next one down is recommended")
    func slowMeasurementDemotes() {
        let measured = LivePassMeasurement(variant: "ozen-turbo-hebrew-a3-8bit", averageSeconds: 3.1, passes: 10)
        let check = Self.check(Self.a15, measured: measured)
        #expect(DeviceModelAdvisor.fit(of: Self.option("large-v3-v20240930_626MB"), on: check) == .tooSlow)
        #expect(DeviceModelAdvisor.fit(of: Self.option("small"), on: check) == .keepsUp)
        #expect(DeviceModelAdvisor.recommendedVariant(for: .hebrew, on: check) == "small")
    }

    @Test("a fast model timed fine says nothing against a slower one")
    func fastMeasurementLeavesSlower() {
        let measured = LivePassMeasurement(variant: "small", averageSeconds: 0.3, passes: 10)
        let check = Self.check(Self.a15, measured: measured)
        #expect(DeviceModelAdvisor.fit(of: Self.option("ozen-turbo-hebrew-a3-8bit"), on: check) == .keepsUp)
    }

    @Test("when only slower ones remain, a little behind beats too slow")
    func prefersALittleBehind() {
        let measured = LivePassMeasurement(variant: "ozen-turbo-hebrew-a3-8bit", averageSeconds: 1.6, passes: 10)
        let check = Self.check(Self.a15, measured: measured)
        #expect(DeviceModelAdvisor.recommendedVariant(for: .hebrew, on: check) == "small")
        let onlyTurbo = Self.check(["openai_whisper-large-v3-v20240930_626MB"], measured: measured)
        #expect(DeviceModelAdvisor.recommendedVariant(for: .hebrew, on: onlyTurbo) == "ozen-turbo-hebrew-a3-8bit")
    }

    @Test("the list opens with the recommended model, then keeps the catalog's order")
    func orderedStartsWithRecommended() {
        let check = Self.check(Self.a14)
        let order = DeviceModelAdvisor.ordered(for: .hebrew, on: check).map(\.variant)
        #expect(order.first == "small")
        #expect(Set(order) == Set(WhisperModelCatalog.listed(for: .hebrew).map(\.variant)))
        #expect(order.count == WhisperModelCatalog.options.count)
    }

    @Test("the saved check survives a round trip through the settings file, and an old file without one reads as none")
    func savedWithSettings() throws {
        var settings = AppSettings.default
        settings.deviceModelCheck = Self.check(Self.a15, measured: LivePassMeasurement(variant: "small", averageSeconds: 0.2, passes: 9))
        let data = try JSONEncoder().encode(settings)
        let back = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(back.deviceModelCheck == settings.deviceModelCheck)
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).deviceModelCheck == nil)
    }

    @Test("the settings recommend what the check found, and only that")
    func settingsFollowCheck() {
        var settings = AppSettings.default
        #expect(settings.recommendedWhisperVariant == WhisperModelCatalog.recommendedVariant)
        settings.deviceModelCheck = Self.check(Self.a14)
        #expect(settings.recommendedWhisperVariant == "small")
        settings.whisperModelVariant = "small"
        #expect(settings.runsWeakerModel == false)
        settings.whisperModelVariant = "tiny"
        #expect(settings.runsWeakerModel)
    }

    @Test("a model picked in spite of a warning is the person's choice, and a fit that is not 'keeps up' asks for a warning")
    func warningOnlyBelowKeepsUp() {
        #expect(DeviceModelAdvisor.warns(about: .keepsUp) == false)
        #expect(DeviceModelAdvisor.warns(about: .aLittleBehind))
        #expect(DeviceModelAdvisor.warns(about: .tooSlow))
    }

    @Test("saved timing is kept only on the phone that took it; a settings file from another phone brings no timing")
    func savedTimingStaysWithItsPhone() {
        let timing = LivePassMeasurement(variant: "small", averageSeconds: 9, passes: 12)
        let saved = DeviceModelCheck(deviceName: "iPhone14,2", supported: Self.a14, measurement: timing, checkedAt: 1)
        #expect(DeviceModelAdvisor.timingToKeep(from: saved, onDevice: "iPhone14,2") == timing)
        #expect(DeviceModelAdvisor.timingToKeep(from: saved, onDevice: "iPhone16,2") == nil)
        #expect(DeviceModelAdvisor.timingToKeep(from: nil, onDevice: "iPhone16,2") == nil)
    }

    @Test("a check restored from another phone is not trusted: no check there, the no-check recommendation, and the phone is tested again")
    func checkFromAnotherPhoneIsIgnored() {
        let big = DeviceModelCheck(deviceName: "iPhone16,2", supported: Self.a14, checkedAt: 1)
        var settings = AppSettings.default
        settings.deviceModelCheck = big
        #expect(settings.recommendedWhisperVariant == "small")
        #expect(DeviceModelAdvisor.check(big, onDevice: "iPhone16,2") == big)
        #expect(DeviceModelAdvisor.check(big, onDevice: "iPhone10,1") == nil)
        #expect(DeviceModelAdvisor.check(nil, onDevice: "iPhone10,1") == nil)
        #expect(settings.deviceModelCheck(on: "iPhone16,2") == big)
        #expect(settings.deviceModelCheck(on: "iPhone10,1") == nil)
        let here = settings.forgettingCheckFromAnotherPhone(on: "iPhone10,1")
        #expect(here.deviceModelCheck == nil)
        #expect(here.recommendedWhisperVariant == AppSettings.default.recommendedWhisperVariant)
        #expect(settings.forgettingCheckFromAnotherPhone(on: "iPhone16,2") == settings)
        #expect(AppSettings.default.forgettingCheckFromAnotherPhone(on: "iPhone10,1") == AppSettings.default)
    }

    @Test("a restored phone checks itself before captions without repeating setup or a valid check")
    func restoredPhoneChecksOnce() {
        var saved = AppSettings.default
        saved.hasCompletedOnboarding = true
        saved.deviceModelCheck = DeviceModelCheck(deviceName: "old", supported: Self.a15, checkedAt: 1)
        let here = saved.preparedForLaunch(on: "test") { Self.check(Self.a14) }
        #expect(here.hasCompletedOnboarding)
        #expect(here.deviceModelCheck == Self.check(Self.a14))
        #expect(here.recommendedWhisperVariant == "small")
        #expect(here.whisperModelVariant == "small")
        let again = here.preparedForLaunch(on: "test") {
            Issue.record("Repeated a valid check")
            return Self.check(Self.base)
        }
        #expect(again == here)

        saved.deviceModelCheck = nil
        #expect(saved.preparedForLaunch(on: "test") { Self.check(Self.base) }.whisperModelVariant == "base")
        let firstRun = AppSettings.default.preparedForLaunch(on: "test") {
            Issue.record("Checked before the first walkthrough")
            return Self.check(Self.base)
        }
        #expect(firstRun == AppSettings.default)
    }

    @Test("a restored walkthrough keeps an older model choice but still fits the spoken language's default")
    func restoredLegacyChoice() {
        var saved = AppSettings.default
        saved.deviceModelCheck = DeviceModelCheck(deviceName: "old", supported: Self.a15, checkedAt: 1)
        saved.whisperModelVariant = "medium"
        let reopened = saved.preparedForLaunch(on: "test") { Self.check(Self.a14) }
        #expect(reopened.deviceModelCheck == nil)
        #expect(reopened.handPickedWhisperVariant == nil)
        #expect(!WhisperModelCatalog.walkthroughReplaces(
            reopened.whisperModelVariant, for: reopened.spokenLanguage, chosen: reopened.walkthroughModelPicked
        ))

        saved.spokenLanguage = .english
        saved.whisperModelVariant = WhisperModelCatalog.recommendedVariant(for: .english)
        let untouched = saved.preparedForLaunch(on: "test") { Self.check(Self.a14) }
        #expect(!untouched.walkthroughModelPicked)
    }

    @Test("a saved manual choice survives both a restored walkthrough and the automatic check, even for the default")
    func restoredManualPick() {
        var saved = AppSettings.default
        saved.deviceModelCheck = DeviceModelCheck(deviceName: "old", supported: Self.a15, checkedAt: 1)
        saved.handPickedWhisperVariant = saved.whisperModelVariant
        let reopened = saved.preparedForLaunch(on: "test") { Self.check(Self.a14) }
        #expect(reopened.deviceModelCheck == nil)
        #expect(reopened.walkthroughModelPicked)
        #expect(!AppSettings.default.walkthroughModelPicked)

        saved.hasCompletedOnboarding = true
        let here = saved.preparedForLaunch(on: "test") { Self.check(Self.a14) }
        #expect(here.recommendedWhisperVariant == "small")
        #expect(here.whisperModelVariant == saved.whisperModelVariant)
        #expect(here.keepsHandPick(in: .hebrew))
    }

    @Test("a first check that leaves out the default Hebrew model moves a model nobody picked to the lighter one")
    func firstCheckLightensDefault() {
        let untouched = WhisperModelCatalog.recommendedVariant(for: .hebrew)
        let lighter = DeviceModelAdvisor.variantAfterFirstCheck(current: untouched, language: .hebrew, check: Self.check(Self.a14))
        #expect(lighter == "small")
    }

    @Test("a model the person picked stays after the first check")
    func firstCheckKeepsPick() {
        #expect(DeviceModelAdvisor.variantAfterFirstCheck(current: "medium", language: .hebrew, check: Self.check(Self.a14)) == nil)
    }

    @Test("the default model tapped on purpose stays after the first check, though its name never changed")
    func firstCheckKeepsDefaultPickedOnPurpose() {
        let untouched = WhisperModelCatalog.recommendedVariant(for: .hebrew)
        #expect(DeviceModelAdvisor.variantAfterFirstCheck(current: untouched, language: .hebrew, check: Self.check(Self.a14), picked: true) == nil)
    }

    @Test("a first check that supports the default keeps it")
    func firstCheckKeepsSupportedDefault() {
        let untouched = WhisperModelCatalog.recommendedVariant(for: .hebrew)
        #expect(DeviceModelAdvisor.variantAfterFirstCheck(current: untouched, language: .hebrew, check: Self.check(Self.a15)) == nil)
    }

    @Test("other languages are fitted from their own list")
    func firstCheckOtherLanguage() {
        let check = Self.check(Self.base)
        let untouched = WhisperModelCatalog.recommendedVariant(for: .english)
        let expected = DeviceModelAdvisor.recommendedVariant(for: .english, on: check)
        let got = DeviceModelAdvisor.variantAfterFirstCheck(current: untouched, language: .english, check: check)
        #expect(got == (expected == untouched ? nil : expected))
    }
}
