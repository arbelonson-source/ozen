import Foundation
import Testing
@testable import OzenKit

@Suite("KeywordPill")
struct KeywordPillTests {
    private func match(_ text: String) -> KeywordMatch {
        KeywordMatch(alertID: UUID(), phrase: text, matchedText: text, wordIndex: 0)
    }

    @Test("normal text size keeps the base time however long the phrase is")
    func baseCase() {
        #expect(KeywordPill.visibleSeconds(characterCount: 10, accessibilitySize: false) == 5)
        #expect(KeywordPill.visibleSeconds(characterCount: 200, accessibilitySize: false) == 5)
        #expect(KeywordPill.visibleSeconds(characterCount: 0, accessibilitySize: true) == 5)
    }

    @Test("a long phrase at an accessibility size stays longer, within a cap")
    func longPhraseStaysLonger() {
        let short = KeywordPill.visibleSeconds(characterCount: 20, accessibilitySize: true)
        let long = KeywordPill.visibleSeconds(characterCount: 60, accessibilitySize: true)
        #expect(short > 5)
        #expect(long > short)
        #expect(KeywordPill.visibleSeconds(characterCount: 5000, accessibilitySize: true) <= 20)
    }

    @Test("the text names the speaker when one is known")
    func speakerNamed() {
        let withSpeaker = KeywordPill.text(said: match("Doctor"), speaker: "Dana", in: .english)
        #expect(withSpeaker.contains("Dana"))
        #expect(withSpeaker.contains("Doctor"))
        #expect(KeywordPill.text(said: match("Doctor"), speaker: nil, in: .english) == "Said: Doctor")
    }

    @Test("the Hebrew text carries no gendered verb")
    func hebrewDash() {
        #expect(KeywordPill.text(said: match("רופא"), speaker: "דנה", in: .hebrew) == "דנה — נאמר: רופא")
    }

    @Test("time left counts down from the first showing and never exceeds the total")
    func timeLeft() {
        #expect(KeywordPill.secondsLeft(total: 5, elapsed: 0) == 5)
        #expect(KeywordPill.secondsLeft(total: 5, elapsed: 3) == 2)
        #expect(KeywordPill.secondsLeft(total: 5, elapsed: 9) == 0)
        #expect(KeywordPill.secondsLeft(total: 5, elapsed: -4) == 5)
    }

    @Test("a longer total after a text size change only adds the extra time")
    func timeLeftAfterGrowth() {
        #expect(KeywordPill.secondsLeft(total: 12, elapsed: 4) == 8)
        #expect(KeywordPill.secondsLeft(total: 12, elapsed: 4) > KeywordPill.secondsLeft(total: 5, elapsed: 4))
    }

    @Test("a word quoted from the line is marked off from the words around it")
    func quotedWord() {
        let spoken = KeywordPill.spoken(said: match("אחות"), speaker: "Dana", line: "קראו לאחות", in: .english)
        #expect(spoken.before == "Dana said: ")
        #expect(spoken.quote == "אחות")
        #expect(spoken.after == "")
        let hebrew = KeywordPill.spoken(said: match("Doctor"), speaker: nil, line: "Call the doctor now", in: .hebrew)
        #expect(hebrew.quote == "Doctor")
        #expect(hebrew.before + hebrew.quote + hebrew.after == KeywordPill.text(said: match("Doctor"), speaker: nil, in: .hebrew))
    }

    @Test("a quote heard with a hyphen or comma between its words is still a quote")
    func quotedAcrossPunctuation() {
        let french = KeywordPill.spoken(said: match("Jean Pierre"), speaker: nil, line: "Jean-Pierre arrive", in: .english)
        #expect(french.quote == "Jean Pierre")
        let hebrew = KeywordPill.spoken(said: match("רחל לאה"), speaker: "Dana", line: "רחל, לאה, בואו", in: .english)
        #expect(hebrew.before == "Dana said: ")
        #expect(hebrew.quote == "רחל לאה")
    }

    @Test("a translated word stays the app's own even when the line also has the translation")
    func translatedWordBesideItsTranslation() {
        let mixed = KeywordPill.spoken(said: match("רופא"), speaker: nil, line: "קראו לרופא, Doctor", in: .english)
        #expect(mixed.before == "Said: Doctor")
        #expect(mixed.quote == "")
    }

    @Test("a word shown translated, or with no line to quote from, is not marked as a quote")
    func translatedWord() {
        let translated = KeywordPill.spoken(said: match("רופא"), speaker: nil, line: "קראו לרופא", in: .english)
        #expect(translated.before == "Said: Doctor")
        #expect(translated.quote == "")
        let gone = KeywordPill.spoken(said: match("אחות"), speaker: nil, line: nil, in: .english)
        #expect(gone.before == "Said: אחות")
        #expect(gone.quote == "")
    }
}
