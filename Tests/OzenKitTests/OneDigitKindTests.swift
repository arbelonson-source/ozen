import Foundation
import Testing
@testable import OzenKit

struct OneDigitKindTests {
    private static let arabicIndic = Set("٠١٢٣٤٥٦٧٨٩")
    private static let plain = Set("0123456789")

    private func digitKinds(_ text: String) -> (arabicIndic: Bool, plain: Bool) {
        (text.contains { Self.arabicIndic.contains($0) }, text.contains { Self.plain.contains($0) })
    }

    @Test func egyptianArabicSentenceUsesArabicIndicDigitsForTimeAndDuration() {
        let text = Localization.$override.withValue(.arabic) {
            Localization.$localeOverride.withValue(Locale(identifier: "ar_EG")) {
                ListeningCut.Notice(stoppedAt: 80 * 60, offSeconds: 25 * 60).text(timeZone: TimeZone(identifier: "UTC")!)
            }
        }
        let kinds = digitKinds(text)
        #expect(kinds.arabicIndic, "\(text)")
        #expect(!kinds.plain, "\(text)")
    }

    @Test func moroccanArabicSentenceKeepsPlainDigitsForTimeAndDuration() {
        let text = Localization.$override.withValue(.arabic) {
            Localization.$localeOverride.withValue(Locale(identifier: "ar_MA")) {
                ListeningCut.Notice(stoppedAt: 80 * 60, offSeconds: 25 * 60).text(timeZone: TimeZone(identifier: "UTC")!)
            }
        }
        let kinds = digitKinds(text)
        #expect(kinds.plain, "\(text)")
        #expect(!kinds.arabicIndic, "\(text)")
    }

    @Test func arabicInIsraelUsesOneKindOfDigitInASentence() {
        Localization.$override.withValue(.arabic) {
            Localization.$localeOverride.withValue(Locale(identifier: "en_IL")) {
                let cut = ListeningCut.Notice(stoppedAt: 80 * 60, offSeconds: 25 * 60).text(timeZone: TimeZone(identifier: "UTC")!)
                for text in [cut, HebrewTime.minutesAgo(3), ConversationStats.minutesText(25 * 60)] {
                    let kinds = digitKinds(text)
                    #expect(kinds.arabicIndic != kinds.plain, "\(text)")
                }
            }
        }
    }

    @Test func englishSentenceIsUnchanged() {
        let text = Localization.$override.withValue(.english) {
            Localization.$localeOverride.withValue(Locale(identifier: "en_US")) {
                ListeningCut.Notice(stoppedAt: 80 * 60, offSeconds: 25 * 60).text(timeZone: TimeZone(identifier: "UTC")!)
            }
        }
        #expect(text.contains("25 minutes"))
        #expect(!digitKinds(text).arabicIndic)
    }

    @Test func egyptianArabicCountsUseArabicIndicDigits() {
        Localization.$override.withValue(.arabic) {
            Localization.$localeOverride.withValue(Locale(identifier: "ar_EG")) {
                #expect(digitKinds(ConversationStats.wordsText(840)) == (true, false))
                #expect(digitKinds(ConversationStats.speakersText(3)) == (true, false))
                #expect(digitKinds(ConversationStats.minutesText(25 * 60)) == (true, false))
                #expect(digitKinds(ConversationStats.aboutMinutesLeftText(12)) == (true, false))
                #expect(digitKinds(ConversationStats.oldConversationsDeletedText(12)) == (true, false))
                #expect(digitKinds(ConversationStats.secondsText(7)) == (true, false))
            }
        }
    }

    @Test func singularEnglishFormsUseTheLocaleDigitsToo() {
        Localization.$override.withValue(.english) {
            Localization.$localeOverride.withValue(Locale(identifier: "en-US-u-nu-arab")) {
                #expect(digitKinds(ConversationStats.spokenDuration(3605)) == (true, false))
                #expect(digitKinds(ConversationStats.spokenDuration(61)) == (true, false))
                #expect(digitKinds(ConversationStats.secondsText(1)) == (true, false))
                #expect(digitKinds(ConversationStats.speakersText(1)) == (true, false))
                #expect(digitKinds(ConversationStats.linesText(1)) == (true, false))
                #expect(digitKinds(ConversationStats.wordsText(1)) == (true, false))
            }
        }
    }

    @Test func egyptianArabicTimeLeftUsesArabicIndicDigitsOnly() {
        for seconds in [7.0 * 60, 3_900, 7_200] {
            let text = Localization.$override.withValue(.arabic) {
                Localization.$localeOverride.withValue(Locale(identifier: "ar_EG")) {
                    TranscriptionProgress.timeLeftText(seconds)
                }
            }
            let kinds = digitKinds(text)
            #expect(kinds.arabicIndic, "\(text)")
            #expect(!kinds.plain, "\(text)")
        }
    }
}
