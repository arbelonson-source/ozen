import Foundation
import OzenKit
import SwiftUI
import Testing
@testable import Ozen

@MainActor
struct VoiceOverSpokenLanguageTests {
    private func language(of word: String, in label: AttributedString) -> String? {
        guard let range = label.range(of: word) else { return nil }
        return label[range].runs.first?[SpeechLanguageAttribute.self]
    }

    @Test("the keyword pill says a heard word in the word's own language")
    func keywordPill() {
        let match = KeywordMatch(alertID: UUID(), phrase: "אחות", matchedText: "אחות", wordIndex: 1)
        let label = KeywordHitPill.spokenLabel(match, speaker: "Dana", line: "קראו אחות", languageCode: "he", in: .english)
        #expect(String(label.characters) == "Dana said: אחות")
        #expect(language(of: "אחות", in: label) == "he")
        #expect(language(of: "said", in: label) == nil)
    }

    @Test("a History preview line is said in its own language")
    func historyPreview() {
        let label = CaptionSpeechText.preview("קראו אחות", languageCode: "he")
        #expect(language(of: "אחות", in: label) == "he")
    }
}
