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

    @Test("Base says it can't write Hindi, and Small and Turbo add nothing")
    func baseInHindi() {
        Localization.$override.withValue(.english) {
            #expect(!PhoneModelLanguage.writes("base", language: .hindi))
            #expect(PhoneModelLanguage.note(for: "base", language: .hindi) == hindi)
            #expect(PhoneModelLanguage.everyModelNote(for: .hindi) == nil)
            #expect(PhoneModelLanguage.anyModelWrites(.hindi))
            for variant in ["small", "large-v3-v20240930_626MB"] {
                #expect(PhoneModelLanguage.writes(variant, language: .hindi))
                #expect(PhoneModelLanguage.note(for: variant, language: .hindi) == nil)
            }
        }
    }

    @Test("the other languages add nothing")
    func othersSayNothing() {
        for language in UILanguage.allCases where language != .amharic && language != .hindi {
            #expect(PhoneModelLanguage.everyModelNote(for: language) == nil)
            for option in WhisperModelCatalog.options {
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
        #expect(BackupModel.shouldOffer(after: .homeServerUnreachable, status: missing, spoken: .hindi, variant: "small"))
        #expect(BackupModel.shouldOfferAfterPairing(status: missing, wantedVariant: "small", language: .hindi, memoryBytes: 8_000_000_000))
        #expect(BackupModel.canStart(missing))
    }
}
