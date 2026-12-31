import Testing
@testable import OzenKit

@Suite("Spoken language on Skip")
struct SpokenLanguageOnSkipTests {
    private func skip(
        _ settings: AppSettings = .default,
        phone: [String] = ["it-IT"],
        picked: Bool = false,
        past: Bool = false,
        ranBefore: Bool = false
    ) -> UILanguage? {
        settings.spokenLanguageOnSkip(preferredLanguages: phone, pickedByHand: picked, pastTheQuestion: past, ranBefore: ranBefore)
    }

    @Test("on a phone in none of the app's languages Skip takes the app's language")
    func follows() {
        #expect(skip() == .english)
        #expect(skip(phone: ["pl-PL", "ja-JP"]) == .english)
    }

    @Test("a phone that lists a supported language, or none at all, is left alone")
    func supported() {
        #expect(skip(phone: ["it-IT", "he-IL"]) == nil)
        #expect(skip(phone: ["en-US"]) == nil)
        #expect(skip(phone: ["ru-RU"]) == nil)
        #expect(skip(phone: []) == nil)
    }

    @Test("what the person chose or already saw is kept")
    func kept() {
        #expect(skip(picked: true) == nil)
        #expect(skip(past: true) == nil)
        #expect(skip(ranBefore: true) == nil)
        var settings = AppSettings.default
        settings.appLanguage = .hebrew
        #expect(skip(settings) == nil)
        settings = .default
        settings.spokenLanguage = .russian
        #expect(skip(settings) == nil)
    }
}
