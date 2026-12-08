import Foundation
import Testing
@testable import OzenKit

@Suite("CaptionSpeechLanguage")
struct CaptionSpeechLanguageTests {
    @Test("Hebrew letters are Hebrew whatever the setting says")
    func hebrewWins() {
        #expect(CaptionSpeechLanguage.bcp47(forLine: "שלום מה נשמע", languageCode: "en") == "he")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "hello שלום", languageCode: "en") == "he")
    }

    @Test("a Latin-only line under a Hebrew setting is English")
    func latinUnderHebrew() {
        #expect(CaptionSpeechLanguage.bcp47(forLine: "hello", languageCode: "he") == "en")
    }

    @Test("a line with no letters follows the setting")
    func noLetters() {
        #expect(CaptionSpeechLanguage.bcp47(forLine: "12:30", languageCode: "he") == "he")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "", languageCode: "fr") == "fr")
    }

    @Test("a Latin line under a Latin-script setting keeps the setting, full tags included")
    func latinKeepsSetting() {
        #expect(CaptionSpeechLanguage.bcp47(forLine: "Bonjour", languageCode: "fr") == "fr")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "Olá, tudo bem", languageCode: "pt-BR") == "pt-BR")
    }

    @Test("a Latin-only line under an Amharic setting is English, not read with the Amharic voice")
    func latinUnderAmharic() {
        #expect(CaptionSpeechLanguage.bcp47(forLine: "hello", languageCode: "am") == "en")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "hello", languageCode: "am-ET") == "en")
    }

    @Test("Simplified Chinese lines carry the Hans script so a Traditional voice does not read them")
    func simplifiedChineseIsHans() {
        #expect(CaptionSpeechLanguage.bcp47(forLine: "你好", languageCode: "zh") == "zh-Hans")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "你好 Zoom", languageCode: "zh") == "zh-Hans")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "hello", languageCode: "zh") == "en")
    }

    @Test("a line in another script gets that script's voice whatever the setting is")
    func scriptDecidesTheVoice() {
        #expect(CaptionSpeechLanguage.bcp47(forLine: "مرحبا بك", languageCode: "en") == "ar")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "مرحبا بك", languageCode: "fa") == "fa")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "ሰላም ለዓለም", languageCode: "en") == "am")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "नमस्ते दुनिया", languageCode: "en") == "hi")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "你好世界", languageCode: "en") == "zh-Hans")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "你好世界", languageCode: "zh-CN") == "zh-CN")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "привет мир", languageCode: "en") == "ru")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "привіт світ", languageCode: "uk") == "uk")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "привет Zoom", languageCode: "fr") == "ru")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "שלום مرحبا", languageCode: "ar") == "he")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "12:30 مرحبا", languageCode: "he") == "ar")
    }

    @Test("a Cyrillic line with a Ukrainian-only letter gets the Ukrainian voice under another setting")
    func ukrainianLineGetsUkrainian() {
        #expect(CaptionSpeechLanguage.bcp47(forLine: "привіт світ", languageCode: "en") == "uk")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "Їжак і Ґанок", languageCode: "fr") == "uk")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "Європа", languageCode: "ru") == "ru")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "привет мир", languageCode: "uk") == "uk")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "привет мир", languageCode: "en") == "ru")
    }

    @Test("Japanese with kana is not Chinese")
    func japaneseWithKanaIsNotChinese() {
        #expect(CaptionSpeechLanguage.bcp47(forLine: "今日は晴れです", languageCode: "en") == "ja")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "今日は晴れです", languageCode: "zh") == "ja")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "今日は晴れです", languageCode: "ja") == "ja")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "你好世界", languageCode: "en") == "zh-Hans")
    }

    @Test("Korean with Hanja stays Korean")
    func koreanWithHanjaStaysKorean() {
        #expect(CaptionSpeechLanguage.bcp47(forLine: "韓國 한국", languageCode: "ko") == "ko")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "韓國 한국", languageCode: "en") == "ko")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "韓國", languageCode: "ko") == "ko")
        #expect(CaptionSpeechLanguage.bcp47(forLine: "韓國", languageCode: "en") == "zh-Hans")
    }
}
