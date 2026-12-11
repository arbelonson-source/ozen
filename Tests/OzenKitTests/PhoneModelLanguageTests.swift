import Testing
@testable import OzenKit

@Suite("What the app says where a phone model can't write the spoken language")
struct PhoneModelLanguageTests {
    private let amharic = "Phone models can’t write Amharic well yet. A cloud service that takes Amharic may do better."
    private let hindi = "This model can’t write Hindi well yet. For Hindi captions, use your home computer or the cloud."

    @Test("every phone model says it can't write Amharic")
    func amharicOnEveryModel() {
        Localization.$override.withValue(.english) {
            #expect(PhoneModelLanguage.everyModelNote(for: .amharic) == amharic)
            #expect(!PhoneModelLanguage.anyModelWrites(.amharic))
            for option in WhisperModelCatalog.options {
                #expect(!PhoneModelLanguage.writes(option.variant, language: .amharic))
                #expect(PhoneModelLanguage.note(for: option.variant, language: .amharic) == amharic)
            }
        }
    }

    @Test("Base and Small say they can't write Hindi, and Turbo adds nothing")
    func baseAndSmallInHindi() {
        Localization.$override.withValue(.english) {
            for variant in ["base", "small"] {
                #expect(!PhoneModelLanguage.writes(variant, language: .hindi), Comment(rawValue: variant))
                #expect(PhoneModelLanguage.note(for: variant, language: .hindi) == hindi, Comment(rawValue: variant))
            }
            #expect(PhoneModelLanguage.everyModelNote(for: .hindi) == nil)
            #expect(PhoneModelLanguage.anyModelWrites(.hindi))
            #expect(PhoneModelLanguage.writes("large-v3-v20240930_626MB", language: .hindi))
            #expect(PhoneModelLanguage.note(for: "large-v3-v20240930_626MB", language: .hindi) == nil)
        }
    }

    @Test("every size variant of Tiny, Base and Small says it can't write Hindi, whatever its compression")
    func everySmallVariantInHindi() {
        Localization.$override.withValue(.english) {
            for variant in ["tiny", "base", "small", "small_216MB", "small.en", "base_q5", "tiny_39MB"] {
                #expect(!PhoneModelLanguage.writes(variant, language: .hindi), Comment(rawValue: variant))
                #expect(PhoneModelLanguage.note(for: variant, language: .hindi) == hindi, Comment(rawValue: variant))
            }
            for option in WhisperModelCatalog.options where option.variant.hasPrefix("small") || option.variant == "base" || option.variant == "tiny" {
                #expect(!PhoneModelLanguage.writes(option.variant, language: .hindi), Comment(rawValue: option.variant))
            }
            for variant in ["medium", "large-v3-v20240930_626MB", "large-v3_947MB", "large-v3"] {
                #expect(PhoneModelLanguage.writes(variant, language: .hindi), Comment(rawValue: variant))
            }
        }
    }

    @Test("Small still writes every other language without a note")
    func smallElsewhere() {
        for language in UILanguage.allCases where language != .amharic && language != .hindi {
            #expect(PhoneModelLanguage.writes("small", language: language))
            #expect(PhoneModelLanguage.note(for: "small", language: language) == nil)
        }
    }

    @Test("Tiny, never measured on Hindi and smaller than Base, is treated like Base")
    func tinyInHindi() {
        Localization.$override.withValue(.english) {
            #expect(!PhoneModelLanguage.writes("tiny", language: .hindi))
            #expect(PhoneModelLanguage.note(for: "tiny", language: .hindi) == hindi)
            #expect(PhoneModelLanguage.writes("tiny", language: .english))
        }
    }

    @Test("the walkthrough's model page doesn't say a model is already chosen for Amharic, and leaves what works to the note above the list")
    func modelPageIntroForAmharic() {
        Localization.$override.withValue(.english) {
            #expect(PhoneModelLanguage.modelPageIntro(for: .amharic, usual: "usual", withoutModels: "short") == "short")
            #expect(PhoneModelLanguage.everyModelNote(for: .amharic) == amharic)
            for language in UILanguage.allCases where language != .amharic {
                #expect(PhoneModelLanguage.modelPageIntro(for: language, usual: "usual", withoutModels: "short") == "usual")
            }
            #expect(PhoneModelLanguage.keepModelTitle(for: "large-v3-v20240930_626MB", language: .amharic) == "Let Ozen choose the model")
        }
    }

    @Test("the other languages add nothing")
    func othersSayNothing() {
        for language in UILanguage.allCases where language != .amharic && language != .hindi {
            #expect(PhoneModelLanguage.everyModelNote(for: language) == nil)
            for option in WhisperModelCatalog.options where !(language == .arabic && ["tiny", "base"].contains(option.variant)) {
                #expect(PhoneModelLanguage.note(for: option.variant, language: language) == nil)
            }
        }
    }

    @Test("a model that can't write the language is not offered as a backup, unasked")
    func noUnaskedBackup() {
        let missing = BackupModelStatus.missing(megabytes: 626)
        #expect(!BackupModel.shouldOffer(after: .homeServerUnreachable, status: missing, spoken: .amharic))
        #expect(!BackupModel.shouldOfferAfterPairing(status: missing, wantedVariant: "base", language: .amharic, memoryBytes: 8_000_000_000))
        #expect(!BackupModel.shouldOffer(after: .homeServerUnreachable, status: missing, spoken: .hindi, variant: "base"))
        #expect(!BackupModel.shouldOfferAfterPairing(status: missing, wantedVariant: "base", language: .hindi, memoryBytes: 8_000_000_000))
        #expect(!BackupModel.shouldOffer(after: .homeServerUnreachable, status: missing, spoken: .hindi, variant: "small"))
        #expect(!BackupModel.shouldOfferAfterPairing(status: missing, wantedVariant: "small", language: .hindi, memoryBytes: 8_000_000_000))
        #expect(BackupModel.shouldOffer(after: .homeServerUnreachable, status: missing, spoken: .hindi, variant: "large-v3-v20240930_626MB"))
        #expect(BackupModel.shouldOfferAfterPairing(status: missing, wantedVariant: "large-v3-v20240930_626MB", language: .hindi, memoryBytes: 8_000_000_000))
        #expect(BackupModel.canStart(missing))
    }

    @Test("the backup offer goes by the model a small phone would really get, not the one selected")
    func noUnaskedBackupForTheFallback() {
        let missing = BackupModelStatus.missing(megabytes: 146)
        #expect(!BackupModel.shouldOffer(after: .homeServerUnreachable, status: missing, spoken: .hindi, variant: "large-v3-v20240930_626MB", memoryBytes: 3_000_000_000))
        #expect(BackupModel.shouldOffer(after: .homeServerUnreachable, status: missing, spoken: .hindi, variant: "large-v3-v20240930_626MB", memoryBytes: 8_000_000_000))
        #expect(BackupModel.shouldOffer(after: .homeServerUnreachable, status: missing, spoken: .english, variant: "small", memoryBytes: 3_000_000_000))
    }

    @Test("the walkthrough's button calls a model recommended only where it can write the language")
    func keepModelTitle() {
        Localization.$override.withValue(.english) {
            #expect(PhoneModelLanguage.keepModelTitle(for: "large-v3-v20240930_626MB", language: .hindi) == "Keep the recommended model")
            #expect(PhoneModelLanguage.keepModelTitle(for: "small", language: .hindi) == "Let Ozen choose the model")
            #expect(PhoneModelLanguage.keepModelTitle(for: "base", language: .hindi) == "Let Ozen choose the model")
            #expect(PhoneModelLanguage.keepModelTitle(for: "large-v3-v20240930_626MB", language: .amharic) == "Let Ozen choose the model")
        }
    }

    private let arabic = "This model can’t write Arabic well yet. For Arabic captions, use a larger model, your home computer or the cloud."

    @Test("Base and Tiny say they can't write Arabic, and Small and Turbo add nothing")
    func baseInArabic() {
        Localization.$override.withValue(.english) {
            for variant in ["base", "base_q5", "tiny"] {
                #expect(!PhoneModelLanguage.writes(variant, language: .arabic), Comment(rawValue: variant))
                #expect(PhoneModelLanguage.note(for: variant, language: .arabic) == arabic, Comment(rawValue: variant))
            }
            #expect(PhoneModelLanguage.everyModelNote(for: .arabic) == nil)
            #expect(PhoneModelLanguage.anyModelWrites(.arabic))
            for variant in ["small", "small_216MB", "large-v3-v20240930_626MB"] {
                #expect(PhoneModelLanguage.writes(variant, language: .arabic), Comment(rawValue: variant))
                #expect(PhoneModelLanguage.note(for: variant, language: .arabic) == nil, Comment(rawValue: variant))
            }
            #expect(PhoneModelLanguage.keepModelTitle(for: "base", language: .arabic) == "Let Ozen choose the model")
            #expect(PhoneModelLanguage.keepModelTitle(for: "small", language: .arabic) == "Keep the recommended model")
        }
    }

    @Test("Base keeps writing every language but Amharic and Hindi, and the Arabic note shows in Arabic")
    func baseElsewhere() {
        for language in UILanguage.allCases where language != .amharic && language != .hindi && language != .arabic {
            #expect(PhoneModelLanguage.writes("base", language: language))
            #expect(PhoneModelLanguage.note(for: "base", language: language) == nil)
        }
        Localization.$override.withValue(.arabic) {
            let note = PhoneModelLanguage.note(for: "base", language: .arabic)
            #expect(note != nil && note != arabic)
        }
    }

    private let everySize = ["openai_whisper-tiny", "openai_whisper-base", "openai_whisper-small", "openai_whisper-large-v3-v20240930_626MB"]

    private func slowCheck(timed variant: String) -> DeviceModelCheck {
        let measurement = LivePassMeasurement(variant: variant, averageSeconds: 60, passes: 30, fitEligible: true)
        return DeviceModelCheck(deviceName: "test", supported: everySize, measurement: measurement, checkedAt: 1)
    }

    @Test("a slow phone that speaks Arabic is never recommended Base or Tiny")
    func slowPhoneInArabic() {
        for timed in ["tiny", "base", "small", "large-v3-v20240930_626MB"] {
            let recommended = DeviceModelAdvisor.recommendedVariant(for: .arabic, on: slowCheck(timed: timed))
            #expect(recommended == "small", Comment(rawValue: timed))
        }
        #expect(DeviceModelAdvisor.recommendedVariant(for: .english, on: slowCheck(timed: "small")) == "base")
    }

    @Test("a phone that can only hold Base and Tiny still gets one of them for Arabic")
    func tinyListInArabic() {
        let check = DeviceModelCheck(deviceName: "test", supported: ["openai_whisper-tiny", "openai_whisper-base"], checkedAt: 1)
        #expect(DeviceModelAdvisor.recommendedVariant(for: .arabic, on: check) == "base")
    }

    @Test("a Small that falls behind in Arabic is not offered a swap to Base")
    func noOfferOfAModelThatCantWrite() {
        let check = slowCheck(timed: "small")
        #expect(ModelFitWatch.offer(check: check, current: "small", language: .arabic, dismissed: [], device: "test") == nil)
        #expect(ModelFitWatch.offer(check: check, current: "small", language: .english, dismissed: [], device: "test") == "base")
    }

    @Test("a Turbo that is only a little behind is recommended for Hindi over a Small that can't write it")
    func turboOverSmallInHindi() {
        let turbo = "large-v3-v20240930_626MB"
        let measurement = LivePassMeasurement(variant: turbo, averageSeconds: InferenceCadence.baseSeconds * 1.5, passes: 30, fitEligible: true)
        let check = DeviceModelCheck(deviceName: "test", supported: everySize, measurement: measurement, checkedAt: 1)
        #expect(DeviceModelAdvisor.recommendedVariant(for: .hindi, on: check) == turbo)
        #expect(DeviceModelAdvisor.recommendedVariant(for: .english, on: check) == "small")
    }

    @Test("a model that can write Arabic is downloaded before it takes over from one on the phone that can't")
    func downloadsBeforeSwitching() {
        let nothingElse: (String) -> Bool = { $0 == "base" }
        #expect(PhoneModelLanguage.downloadsFirst("small", over: "base", language: .arabic, isInstalled: nothingElse))
        #expect(!PhoneModelLanguage.downloadsFirst("small", over: "base", language: .arabic, isInstalled: { _ in true }))
        #expect(!PhoneModelLanguage.downloadsFirst("small", over: "base", language: .arabic, isInstalled: { _ in false }))
        #expect(!PhoneModelLanguage.downloadsFirst("small", over: "base", language: .english, isInstalled: nothingElse))
        #expect(!PhoneModelLanguage.downloadsFirst("base", over: "base", language: .arabic, isInstalled: nothingElse))
    }
}
