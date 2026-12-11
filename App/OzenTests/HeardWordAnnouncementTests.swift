import Foundation
import Testing
import UIKit
@testable import Ozen
@testable import OzenKit

@Suite("Heard word announcement")
@MainActor
struct HeardWordAnnouncementTests {
    private func voices(_ spoken: NSAttributedString) -> [String] {
        var found: [String] = []
        spoken.enumerateAttribute(.accessibilitySpeechLanguage, in: NSRange(location: 0, length: spoken.length)) { value, range, _ in
            guard let tag = value as? String else { return }
            found.append("\((spoken.string as NSString).substring(with: range))=\(tag)")
        }
        return found
    }

    private func match(_ text: String) -> KeywordMatch {
        KeywordMatch(alertID: UUID(), phrase: text, matchedText: text, wordIndex: 0)
    }

    @Test("a quoted Hebrew word is read in Hebrew, the words around it are not")
    func quotedWord() {
        let spoken = CaptionSpeechText.heardWord(match("אחות"), speaker: "Dana", line: "קראו לאחות", languageCode: "he", in: .english)
        #expect(spoken.string == "Dana said: אחות")
        #expect(voices(spoken) == ["אחות=he"])
    }

    @Test("a word shown translated takes no other voice")
    func translatedWord() {
        let spoken = CaptionSpeechText.heardWord(match("רופא"), speaker: nil, line: "קראו לרופא", languageCode: "he", in: .english)
        #expect(spoken.string == "Said: Doctor")
        #expect(voices(spoken).isEmpty)
    }
}
