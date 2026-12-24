import Foundation
import Testing
@testable import OzenKit

@Suite("KeywordAlertMatcher")
struct KeywordAlertMatcherTests {
    private func alert(_ phrase: String, isEnabled: Bool = true) -> KeywordAlert {
        KeywordAlert(phrase: phrase, isEnabled: isEnabled)
    }

    @Test("an exact word match is found")
    func exactMatch() throws {
        let grandma = alert("סבתא")
        let matcher = KeywordAlertMatcher(alerts: [grandma])
        let matches = matcher.matches(in: "היום סבתא באה לבקר")
        try #require(matches.count == 1)
        #expect(matches[0].alertID == grandma.id)
        #expect(matches[0].phrase == "סבתא")
        #expect(matches[0].matchedText == "סבתא")
        #expect(matches[0].wordIndex == 1)
    }

    @Test("a name behind the invisible direction mark the Hebrew model starts some lines with is still found")
    func directionMarkBeforeTheName() {
        let matcher = KeywordAlertMatcher(alerts: [alert("סבתא")])
        for mark in ["\u{202B}", "\u{200F}", "\u{202A}", "\u{2067}"] {
            #expect(matcher.matches(in: mark + "סבתא, בואי לאכול").count == 1, "U+\(String(mark.unicodeScalars.first!.value, radix: 16))")
            #expect(matcher.matches(in: "בואי " + mark + "סבתא\u{202C}").count == 1)
        }
    }

    @Test("a name pasted with an invisible character, or heard with one glued on, is still found")
    func invisibleCharactersAroundTheName() {
        for mark in ["\u{200B}", "\u{FEFF}", "\u{2060}", "\u{00AD}", "\u{200C}", "\u{200D}", "\u{FE0F}"] {
            let label = "U+\(String(mark.unicodeScalars.first!.value, radix: 16))"
            #expect(KeywordAlertMatcher(alerts: [alert("סבתא" + mark)]).matches(in: "בואי סבתא").count == 1, "phrase \(label)")
            #expect(KeywordAlertMatcher(alerts: [alert("סבתא")]).matches(in: "בואי " + mark + "סבתא" + mark).count == 1, "caption \(label)")
        }
    }

    @Test("every single-letter attached prefix matches the stem")
    func everySingleLetterPrefixMatches() {
        let matcher = KeywordAlertMatcher(alerts: [alert("סבתא")])
        for letter in ["ו", "ה", "ב", "ל", "מ", "ש", "כ"] {
            let word = letter + "סבתא"
            let matches = matcher.matches(in: "שלום \(word) שלום")
            #expect(matches.count == 1, "prefix \(letter) should match")
            #expect(matches.first?.matchedText == word)
        }
    }

    @Test("stacked attached prefixes match the stem")
    func stackedPrefixesMatch() {
        let matcher = KeywordAlertMatcher(alerts: [alert("סבתא")])
        for stacked in ["וה", "כש", "וכש"] {
            let word = stacked + "סבתא"
            let matches = matcher.matches(in: "אתמול \(word) ישנה")
            #expect(matches.count == 1, "stacked prefix \(stacked) should match")
        }
    }

    @Test("a prefix that stacks on the article matches the stem")
    func prefixStackedOnArticleMatches() {
        let matcher = KeywordAlertMatcher(alerts: [alert("רופא")])
        for stacked in ["כשה", "וכשה", "ומה", "שמה"] {
            let word = stacked + "רופא"
            let matches = matcher.matches(in: "אתמול \(word) אמר לחכות")
            #expect(matches.count == 1, "stacked prefix \(stacked) should match")
            #expect(matches.first?.matchedText == word)
        }
    }

    @Test("a name starting with the letter he does not fire on an everyday word that only looks like it with a preposition swapped in")
    func nameStartingWithHeDoesNotMatchSwappedLetter() {
        let matcher = KeywordAlertMatcher(alerts: [alert("הילה"), alert("הלל")])
        #expect(matcher.matches(in: "לילה טוב, זה בכלל לא חשוב").isEmpty)
        #expect(matcher.matches(in: "להילה ולהלל").count == 2)
    }

    @Test("a suffix change is not treated as a match")
    func suffixChangeDoesNotMatch() {
        let matcher = KeywordAlertMatcher(alerts: [alert("סבתא")])
        #expect(matcher.matches(in: "כל הסבתאות באו").isEmpty)
    }

    @Test("a shorter name inside a longer one is not a match")
    func shortNameInsideLongerNameDoesNotMatch() {
        let matcher = KeywordAlertMatcher(alerts: [alert("דן")])
        #expect(matcher.matches(in: "דנה הגיעה הביתה").isEmpty)
    }

    @Test("a geresh-marked affectionate nickname ending on the configured word matches")
    func gereshNicknameEndingMatches() throws {
        let matcher = KeywordAlertMatcher(alerts: [alert("סבתא")])
        let matches = matcher.matches(in: "היום סבתא'לה הגיעה")
        try #require(matches.count == 1)
        #expect(matches[0].matchedText == "סבתא'לה")
    }

    @Test("a plain apostrophe marks the same affectionate nickname ending")
    func apostropheNicknameEndingMatches() {
        let matcher = KeywordAlertMatcher(alerts: [alert("סבתא")])
        #expect(matcher.matches(in: "היום סבתא'לה הגיעה").count == 1)
    }

    @Test("an attached preposition still applies before a nickname ending")
    func prefixBeforeNicknameEndingMatches() throws {
        let matcher = KeywordAlertMatcher(alerts: [alert("סבתא")])
        let matches = matcher.matches(in: "דיברתי לסבתא'לה אתמול")
        try #require(matches.count == 1)
        #expect(matches[0].matchedText == "לסבתא'לה")
    }

    @Test("the nickname ending written with its mark after the lamed matches too, and a name ending in lamed keeps its own")
    func nicknameMarkAfterLamedMatches() {
        let savta = KeywordAlertMatcher(alerts: [alert("סבתא")])
        #expect(savta.matches(in: "היום סבתאל'ה הגיעה").map(\.matchedText) == ["סבתאל'ה"])
        #expect(savta.matches(in: "דיברתי לסבתאל׳ה אתמול").map(\.matchedText) == ["לסבתאל׳ה"])
        #expect(KeywordAlertMatcher(alerts: [alert("אמא")]).matches(in: "אמאל'ה, בואי").count == 1)
        let michal = KeywordAlertMatcher(alerts: [alert("מיכל")])
        #expect(michal.matches(in: "מיכל'ה הגיעה").count == 1)
        #expect(savta.matches(in: "סבתאל'ים הגיעו").isEmpty)
    }

    @Test("a genuine suffix change is still not a match, unlike a marked nickname ending")
    func suffixChangeStillDoesNotMatchNicknameRule() {
        let matcher = KeywordAlertMatcher(alerts: [alert("סבתא")])
        #expect(matcher.matches(in: "כל הסבתאות באו").isEmpty)
    }

    @Test("a curated nickname unrelated in spelling to the configured word still matches")
    func curatedNicknameMatches() {
        let matcher = KeywordAlertMatcher(alerts: [alert("סבתא")])
        #expect(matcher.matches(in: "היי סבתוש מה נשמע").count == 1)
        #expect(matcher.matches(in: "'סבתוש' הגיעה").count == 1)
        #expect(matcher.matches(in: "'סבתא'לה' הגיעה").count == 1)
    }

    @Test("a curated nickname behind an attached prefix still matches")
    func prefixedCuratedNicknameMatches() {
        let matcher = KeywordAlertMatcher(alerts: [alert("סבתא")])
        #expect(matcher.matches(in: "כשסבתוש הגיעה").count == 1)
        #expect(matcher.matches(in: "תגידו לסבתושה").count == 1)
        #expect(KeywordAlertMatcher(alerts: [alert("אמא")]).matches(in: "הלכתי לאימא").count == 1)
    }

    @Test("the alternate spelling ima/ama matches in either direction")
    func amaImaSpellingVariantsMatchBothWays() {
        #expect(KeywordAlertMatcher(alerts: [alert("אמא")]).matches(in: "איפה אימא שלי").count == 1)
        #expect(KeywordAlertMatcher(alerts: [alert("אימא")]).matches(in: "איפה אמא שלי").count == 1)
    }

    @Test("an unrelated short configured word does not gain a nickname match from another word's ending")
    func unrelatedShortWordDoesNotGainNicknameMatch() {
        let matcher = KeywordAlertMatcher(alerts: [alert("דן")])
        #expect(matcher.matches(in: "סבתא'לה הגיעה").isEmpty)
    }

    @Test("niqqud on the caption does not block a match against a plain phrase")
    func niqqudOnCaptionMatches() {
        let matcher = KeywordAlertMatcher(alerts: [alert("סבתא")])
        let matches = matcher.matches(in: "היום סָבְתָא הגיעה")
        #expect(matches.count == 1)
    }

    @Test("niqqud on the phrase itself does not block a match")
    func niqqudOnPhraseMatches() {
        let matcher = KeywordAlertMatcher(alerts: [alert("סָבְתָא")])
        let matches = matcher.matches(in: "היום סבתא הגיעה")
        #expect(matches.count == 1)
    }

    @Test("punctuation and quotes around the word do not block a match")
    func surroundingPunctuationDoesNotBlockMatch() {
        let matcher = KeywordAlertMatcher(alerts: [alert("סבתא")])
        #expect(matcher.matches(in: "היום סבתא, הגיעה").count == 1)
        #expect(matcher.matches(in: "היום \"סבתא\" הגיעה").count == 1)
        #expect(matcher.matches(in: "היום סבתא! הגיעה").count == 1)
    }

    @Test("a Latin phrase matches regardless of case")
    func latinPhraseIsCaseInsensitive() throws {
        let matcher = KeywordAlertMatcher(alerts: [alert("dana")])
        let matches = matcher.matches(in: "I saw Dana today")
        try #require(matches.count == 1)
        #expect(matches[0].matchedText == "Dana")
    }

    @Test("a multi-word phrase matches only when its words are consecutive")
    func multiWordPhraseRequiresConsecutiveWords() {
        let matcher = KeywordAlertMatcher(alerts: [alert("בית חולים")])
        #expect(matcher.matches(in: "נסענו לבית חולים דחוף").isEmpty == false)
        #expect(matcher.matches(in: "נסענו לבית גדול וגם חולים").isEmpty)
    }

    @Test("a multi-word phrase matches across a standalone punctuation token")
    func multiWordPhraseMatchesAcrossStandalonePunctuation() throws {
        let matcher = KeywordAlertMatcher(alerts: [alert("בית חולים")])
        let matches = matcher.matches(in: "נסענו לבית , חולים דחוף")
        try #require(matches.count == 1)
        #expect(matches[0].matchedText == "לבית חולים")
        #expect(matches[0].wordIndex == 1)
    }

    @Test("an attached prefix on the first word of a multi-word phrase still matches")
    func prefixOnFirstWordOfMultiWordPhraseMatches() throws {
        let matcher = KeywordAlertMatcher(alerts: [alert("בית חולים")])
        let matches = matcher.matches(in: "נסענו לבית חולים דחוף")
        try #require(matches.count == 1)
        #expect(matches[0].matchedText == "לבית חולים")
        #expect(matches[0].wordIndex == 1)
    }

    @Test("a nickname ending on a later word of a multi-word phrase still matches")
    func nicknameEndingOnLaterWordMatches() {
        let matcher = KeywordAlertMatcher(alerts: [alert("סבתא רחל")])
        #expect(matcher.matches(in: "בואי סבתא רחל'ה").map(\.matchedText) == ["סבתא רחל'ה"])
        #expect(matcher.matches(in: "בואי סבתא רחל׳ה").map(\.matchedText) == ["סבתא רחל׳ה"])
    }

    @Test("two occurrences of the same keyword yield two matches in caption order")
    func twoOccurrencesYieldTwoMatches() throws {
        let grandma = alert("סבתא")
        let matcher = KeywordAlertMatcher(alerts: [grandma])
        let matches = matcher.matches(in: "סבתא אמרה לסבתא שלום")
        try #require(matches.count == 2)
        #expect(matches[0].wordIndex == 0)
        #expect(matches[0].matchedText == "סבתא")
        #expect(matches[1].wordIndex == 2)
        #expect(matches[1].matchedText == "לסבתא")
    }

    @Test("a disabled alert never matches")
    func disabledAlertNeverMatches() {
        let matcher = KeywordAlertMatcher(alerts: [alert("סבתא", isEnabled: false)])
        #expect(matcher.matches(in: "היום סבתא הגיעה").isEmpty)
    }

    @Test("a blank phrase never matches")
    func blankPhraseNeverMatches() {
        let matcher = KeywordAlertMatcher(alerts: [alert("   ")])
        #expect(matcher.matches(in: "היום סבתא הגיעה").isEmpty)
    }

    @Test("matches from two different alerts in one caption are both reported in caption order")
    func twoDifferentAlertsBothMatch() throws {
        let grandma = alert("סבתא")
        let ambulance = alert("אמבולנס")
        let matcher = KeywordAlertMatcher(alerts: [ambulance, grandma])
        let matches = matcher.matches(in: "סבתא קראה לאמבולנס")
        try #require(matches.count == 2)
        #expect(matches[0].alertID == grandma.id)
        #expect(matches[0].wordIndex == 0)
        #expect(matches[1].alertID == ambulance.id)
        #expect(matches[1].wordIndex == 2)
    }

    @Test("a short name glued to a prefix that spells an everyday word does not fire; the name itself and other prefixes still do")
    func shortNamesSkipEverydayWords() {
        func hits(_ name: String, _ caption: String) -> Int {
            KeywordAlertMatcher(alerts: [KeywordAlert(phrase: name)]).matches(in: caption).count
        }
        #expect(hits("לי", "זה הספר שלי") == 0)
        #expect(hits("לי", "קפה בלי סוכר") == 0)
        #expect(hits("בן", "חולצה לבן") == 0)
        #expect(hits("שיר", "היא אוהבת לשיר") == 0)
        #expect(hits("גיל", "בגיל שמונים") == 0)
        #expect(hits("לי", "לי, בואי רגע") == 1)
        #expect(hits("לי", "תגידו לְלי שלום") == 1)
        #expect(hits("טל", "אמא וטל באו") == 1)
        #expect(hits("טל", "הטיסה בטל") == 0)
        #expect(hits("דן", "תגידו לדן") == 1)
        #expect(hits("גיל", "תביאו לגיל ולמיכל") == 0)
    }

    @Test("Sarah, Hana, David and Ron don't fire on job, kosher, the minister, camp, the uncle or Sharon; called by name they still do")
    func commonNamesSkipEverydayWords() {
        func hits(_ name: String, _ caption: String) -> Int {
            KeywordAlertMatcher(alerts: [KeywordAlert(phrase: name)]).matches(in: caption).count
        }
        #expect(hits("שרה", "היא מצאה משרה חדשה") == 0)
        #expect(hits("שרה", "המסעדה כשרה") == 0)
        #expect(hits("שרה", "השרה אמרה היום") == 0)
        #expect(hits("חנה", "מחנה קיץ בגליל") == 0)
        #expect(hits("דוד", "הדוד שלי בא") == 0)
        #expect(hits("רון", "שרון הגיעה") == 0)
        #expect(hits("שרה", "שרה, בואי לאכול") == 1)
        #expect(hits("שרה", "תגידו לשרה") == 1)
        #expect(hits("חנה", "אמא וחנה באו") == 1)
        #expect(hits("דוד", "תביאו לדוד") == 1)
        #expect(hits("רון", "רון הגיע") == 1)
    }

    @Test("names that real speech hid in everyday words: Avi in 'pains of', Leah in 'full', Beni in 'buildings of', Miriam after 'the'")
    func namesHiddenInRealSpeech() {
        func hits(_ name: String, _ caption: String) -> Int {
            KeywordAlertMatcher(alerts: [KeywordAlert(phrase: name)]).matches(in: caption).count
        }
        // Lines the home computer wrote from broadcast and lecture speech.
        #expect(hits("אבי", "באמת חוויה טראומטית של כאבי תופת כאן") == 0)
        #expect(hits("אבי", "יש לה כאבי ראש וכאבי גב") == 0)
        #expect(hits("לאה", "או לא לעבוד משרה מלאה, להכניס פחות.") == 0)
        #expect(hits("לאה", "הכוס שמלאה במים, ומלאה עד הסוף") == 0)
        #expect(hits("בני", "נזכיר את מבני השיעור ומבני הציבור") == 0)
        #expect(hits("מרים", "המרים, שקיבלה תשובה") == 0)
        #expect(hits("מרים", "והמרים מהמשקל, שהמרים") == 0)
        // Said to or about them, they still buzz.
        #expect(hits("אבי", "אבי, בוא לאכול") == 1)
        #expect(hits("אבי", "תתקשרו לאבי") == 1)
        #expect(hits("לאה", "אמא ולאה באו") == 1)
        #expect(hits("בני", "תגידו לבני שהגענו") == 1)
        #expect(hits("מרים", "מרים, את שומעת?") == 1)
    }

    @Test("a word a live pass cut off half way is not taken for a name")
    func cutOffWordIsNoName() {
        let matcher = KeywordAlertMatcher(alerts: [KeywordAlert(phrase: "טל"), KeywordAlert(phrase: "סבתא")])
        // Turbo Hebrew on a broadcast clip, one pass before it heard the
        // whole of "the phone" (ha-telefon).
        #expect(matcher.matches(inLiveText: "כדי שכשנלחץ על הטל...").isEmpty)
        #expect(matcher.matches(inLiveText: "על הטל…").isEmpty)
        #expect(matcher.matches(inLiveText: "על הטל ...").isEmpty)
        // Everything before the cut is still heard at once.
        #expect(matcher.matches(inLiveText: "סבתא, תראי את הטל...").map(\.phrase) == ["סבתא"])
        #expect(matcher.matches(inLiveText: "בוא הנה טל").map(\.phrase) == ["טל"])
        // A finished line is read whole, its last word included.
        #expect(matcher.matches(in: "בוא הנה טל...").map(\.phrase) == ["טל"])
    }

    @Test("the suggested words 'medicine' and 'doctor' also fire on their plural and feminine forms, with a prefix too")
    func suggestedWordsMatchTheirForms() {
        func hits(_ word: String, _ caption: String) -> Int {
            KeywordAlertMatcher(alerts: [KeywordAlert(phrase: word)]).matches(in: caption).count
        }
        #expect(hits("תרופה", "לקחת את התרופות?") == 1)
        #expect(hits("רופא", "הרופאה אמרה שזה בסדר") == 1)
        #expect(hits("רופא", "היינו אצל הרופאים") == 1)
        #expect(hits("רופא", "תור לרופאת משפחה") == 1)
        #expect(hits("תרופה", "איפה התרופה") == 1)
        #expect(hits("סבתא", "סבתות") == 0)
    }

    @Test("a two-part name matches whether the caption writes it as one word or two, and the other way round")
    func compoundNamesEitherSpelling() {
        func hits(_ name: String, _ caption: String) -> Int {
            KeywordAlertMatcher(alerts: [KeywordAlert(phrase: name)]).matches(in: caption).count
        }
        #expect(hits("בן ציון", "בנציון הגיע") == 1)
        #expect(hits("בן-ציון", "בנציון הגיע") == 1)
        #expect(hits("בנציון", "בן ציון הגיע") == 1)
        #expect(hits("בנציון", "בן-ציון הגיע") == 1)
        #expect(hits("בנציון", "תגידו לבן ציון") == 1)
        #expect(hits("בן ציון", "תגידו לבנציון") == 1)
        #expect(hits("בן ציון", "בן ציון הגיע") == 1)
        #expect(hits("בנציון", "בנציון הגיע") == 1)
        // Four letters is long enough to look for it split in two.
        #expect(hits("בתחן", "בת חן הגיעה") == 1)
        // Called on its own, a line of one word, shorter than the name saved as two.
        #expect(hits("בן ציון", "בנציון!") == 1)
        #expect(hits("בן-ציון", "בנציון") == 1)
        #expect(hits("בן", "בנציון הגיע") == 0)
        #expect(hits("ציון", "בנציון הגיע") == 0)
        #expect(hits("בן ציון", "בנציונה הגיעה") == 0)
        #expect(hits("שירלי", "תכתוב שיר לי") == 0)
        #expect(hits("שירלי", "שירלי באה") == 1)
    }

    @Test("both spellings of a two-part name on the list fire once for one mention, not twice")
    func bothSpellingsListedFireOnce() {
        let both = KeywordAlertMatcher(alerts: [KeywordAlert(phrase: "בנציון"), KeywordAlert(phrase: "בן ציון")])
        #expect(both.matches(in: "בנציון הגיע").count == 1)
        #expect(both.matches(in: "בן ציון הגיע").count == 1)
        let nested = KeywordAlertMatcher(alerts: [KeywordAlert(phrase: "סבתא"), KeywordAlert(phrase: "סבתא רחל")])
        #expect(nested.matches(in: "סבתא רחל באה").count == 2)
    }

    @Test("a doctor's title matches whether the caption writes it in full or abbreviated")
    func doctorTitleEitherSpelling() {
        func hits(_ name: String, _ caption: String) -> Int {
            KeywordAlertMatcher(alerts: [KeywordAlert(phrase: name)]).matches(in: caption).count
        }
        #expect(hits("ד״ר כהן", "דוקטור כהן אמר") == 1)
        #expect(hits("דוקטור כהן", "ד\"ר כהן אמר") == 1)
        #expect(hits("דוקטור כהן", "אצל ד״ר כהן") == 1)
        #expect(hits("ד״ר כהן", "תתקשרי לדוקטור כהן") == 1)
        #expect(hits("ד״ר כהן", "דוקטור לוי אמר") == 0)
        #expect(hits("דוקטור", "הדוקטור אמר") == 1)
        #expect(hits("דוקטור", "תתקשרי לד״ר כהן") == 1)
        #expect(hits("דוקטור", "הדר באה מחר") == 0)
        #expect(hits("דוקטור כהן", "הדר כהן באה מחר") == 0)
        #expect(hits("דוקטור", "גם והדר באה") == 0)
        #expect(hits("ד״ר", "הדר באה מחר") == 0)
    }
}

@Suite("KeywordAlertDeduplicator")
struct KeywordAlertDeduplicatorTests {
    @Test("repeated partial updates for the same utterance fire a match only once")
    func repeatedPartialUpdatesFireOnce() {
        let alert = KeywordAlert(phrase: "סבתא")
        let matcher = KeywordAlertMatcher(alerts: [alert])
        var deduplicator = KeywordAlertDeduplicator()
        let utteranceID = UUID()

        let firstMatches = matcher.matches(in: "היום")
        let firstReported = deduplicator.newMatches(utteranceID: utteranceID, matches: firstMatches)
        #expect(firstReported.isEmpty)

        let secondMatches = matcher.matches(in: "היום סבתא")
        let secondReported = deduplicator.newMatches(utteranceID: utteranceID, matches: secondMatches)
        #expect(secondReported.count == 1)

        let thirdMatches = matcher.matches(in: "היום סבתא אכלה")
        let thirdReported = deduplicator.newMatches(utteranceID: utteranceID, matches: thirdMatches)
        #expect(thirdReported.isEmpty)
    }

    @Test("a genuinely new occurrence later in the same utterance still fires")
    func newOccurrenceLaterInSameUtteranceFires() throws {
        let alert = KeywordAlert(phrase: "סבתא")
        let matcher = KeywordAlertMatcher(alerts: [alert])
        var deduplicator = KeywordAlertDeduplicator()
        let utteranceID = UUID()

        let firstMatches = matcher.matches(in: "סבתא הגיעה")
        let firstReported = deduplicator.newMatches(utteranceID: utteranceID, matches: firstMatches)
        #expect(firstReported.count == 1)

        let secondMatches = matcher.matches(in: "סבתא הגיעה וגם סבתא התקשרה")
        let secondReported = deduplicator.newMatches(utteranceID: utteranceID, matches: secondMatches)
        try #require(secondReported.count == 1)
        #expect(secondReported[0].wordIndex == 3)
    }

    @Test("a later pass that drops an earlier word moves the name, and it is still the same mention")
    func revisionThatShiftsTheWordIsNotANewMention() {
        let alert = KeywordAlert(phrase: "סבתא")
        let matcher = KeywordAlertMatcher(alerts: [alert])
        var deduplicator = KeywordAlertDeduplicator()
        let utteranceID = UUID()

        let first = deduplicator.newMatches(utteranceID: utteranceID, matches: matcher.matches(in: "אה בקיצור סבתא התקשרה"))
        #expect(first.count == 1)
        let revised = deduplicator.newMatches(utteranceID: utteranceID, matches: matcher.matches(in: "אה סבתא התקשרה"))
        #expect(revised.isEmpty)
        let longer = deduplicator.newMatches(utteranceID: utteranceID, matches: matcher.matches(in: "בקיצור אה סבתא התקשרה אתמול"))
        #expect(longer.isEmpty)
    }

    @Test("a different utterance fires again for the same keyword")
    func differentUtteranceFiresAgain() {
        let alert = KeywordAlert(phrase: "סבתא")
        let matcher = KeywordAlertMatcher(alerts: [alert])
        var deduplicator = KeywordAlertDeduplicator()

        let matches = matcher.matches(in: "סבתא הגיעה")
        let firstReported = deduplicator.newMatches(utteranceID: UUID(), matches: matches)
        let secondReported = deduplicator.newMatches(utteranceID: UUID(), matches: matches)
        #expect(firstReported.count == 1)
        #expect(secondReported.count == 1)
    }

    @Test("forget resets an utterance so its matches can fire again")
    func forgetResetsUtterance() {
        let alert = KeywordAlert(phrase: "סבתא")
        let matcher = KeywordAlertMatcher(alerts: [alert])
        var deduplicator = KeywordAlertDeduplicator()
        let utteranceID = UUID()

        let matches = matcher.matches(in: "סבתא הגיעה")
        let firstReported = deduplicator.newMatches(utteranceID: utteranceID, matches: matches)
        #expect(firstReported.count == 1)

        deduplicator.forget(utteranceID: utteranceID)

        let secondReported = deduplicator.newMatches(utteranceID: utteranceID, matches: matches)
        #expect(secondReported.count == 1)
    }

    @Test("forgetAll resets every utterance")
    func forgetAllResetsEveryUtterance() {
        let alert = KeywordAlert(phrase: "סבתא")
        let matcher = KeywordAlertMatcher(alerts: [alert])
        var deduplicator = KeywordAlertDeduplicator()
        let firstUtterance = UUID()
        let secondUtterance = UUID()
        let matches = matcher.matches(in: "סבתא הגיעה")

        _ = deduplicator.newMatches(utteranceID: firstUtterance, matches: matches)
        _ = deduplicator.newMatches(utteranceID: secondUtterance, matches: matches)
        deduplicator.forgetAll()

        #expect(deduplicator.newMatches(utteranceID: firstUtterance, matches: matches).count == 1)
        #expect(deduplicator.newMatches(utteranceID: secondUtterance, matches: matches).count == 1)
    }

    @Test("tracking is bounded to the 64 most recent utterances, evicting the oldest")
    func trackingIsBoundedAndEvictsOldest() {
        let alert = KeywordAlert(phrase: "סבתא")
        let matcher = KeywordAlertMatcher(alerts: [alert])
        var deduplicator = KeywordAlertDeduplicator()
        let matches = matcher.matches(in: "סבתא הגיעה")

        let firstUtterance = UUID()
        let firstReported = deduplicator.newMatches(utteranceID: firstUtterance, matches: matches)
        #expect(firstReported.count == 1)

        // 64 more distinct utterances push the tracker to 65 tracked ids,
        // one over the cap, which must evict `firstUtterance`.
        for _ in 0..<64 {
            _ = deduplicator.newMatches(utteranceID: UUID(), matches: matches)
        }

        let reportedAgain = deduplicator.newMatches(utteranceID: firstUtterance, matches: matches)
        #expect(reportedAgain.count == 1)
    }
}

@Suite("KeywordAlert decoding")
struct KeywordAlertDecodingTests {
    @Test("a saved alert with no isEnabled key decodes as enabled")
    func missingIsEnabledDecodesAsEnabled() throws {
        let json = """
        {"id":"\(UUID().uuidString)","phrase":"סבתא"}
        """.data(using: .utf8)!
        let alert = try JSONDecoder().decode(KeywordAlert.self, from: json)
        #expect(alert.isEnabled)
        #expect(alert.phrase == "סבתא")
    }

    @Test("hyphenated, maqaf-joined and spaced forms of a name match each other")
    func joinedForms() {
        let matcher = KeywordAlertMatcher(alerts: [KeywordAlert(phrase: "תל אביב")])
        #expect(matcher.matches(in: "נסענו לתל-אביב אתמול").count == 1)
        #expect(matcher.matches(in: "נסענו לתל\u{05BE}אביב אתמול").count == 1)
        let hyphenated = KeywordAlertMatcher(alerts: [KeywordAlert(phrase: "בן-דוד")])
        #expect(hyphenated.matches(in: "הגיע בן דוד שלי").count == 1)
        #expect(HebrewText.normalize("תל-אביב") == HebrewText.normalize("תל אביב"))
    }
}

@Suite("HebrewText.stripNiqqud")
struct HebrewTextStripNiqqudTests {
    @Test("niqqud vowel points and cantillation accents are stripped, but Hebrew punctuation in the same Unicode block is not")
    func preservesHebrewPunctuation() {
        // Niqqud actually comes off.
        #expect(HebrewText.stripNiqqud("שָׁלוֹם") == "שלום")
        // Maqaf (the Hebrew hyphen), Paseq, Sof Pasuq and Nun Hafukha are
        // punctuation, not vowels, and sit in the same Unicode block
        // (U+0591...U+05C7); stripping them outright would silently fuse
        // the words on either side together.
        #expect(HebrewText.stripNiqqud("תל\u{05BE}אביב") == "תל\u{05BE}אביב")
        #expect(HebrewText.stripNiqqud("א\u{05C0}ב") == "א\u{05C0}ב")
        #expect(HebrewText.stripNiqqud("א\u{05C3}") == "א\u{05C3}")
        #expect(HebrewText.stripNiqqud("א\u{05C6}ב") == "א\u{05C6}ב")
    }
}

@Suite("KeywordAttentionPolicy")
struct KeywordAttentionPolicyTests {
    private func hit(_ alertID: UUID, at timestamp: TimeInterval) -> KeywordHit {
        KeywordHit(segmentID: UUID(), match: KeywordMatch(alertID: alertID, phrase: "סבתא", matchedText: "סבתא", wordIndex: 0), timestamp: timestamp)
    }

    @Test("her name gets her attention, then not again for every mention right after")
    func repeatsInsideCooldownAreQuiet() {
        var policy = KeywordAttentionPolicy(cooldownSeconds: 15)
        let name = UUID()
        let atFirst = policy.claimAttention(for: hit(name, at: 100))
        #expect(atFirst)
        let fourSecondsLater = policy.claimAttention(for: hit(name, at: 104))
        #expect(!fourSecondsLater)
        let fourteenSecondsLater = policy.claimAttention(for: hit(name, at: 114))
        #expect(!fourteenSecondsLater)
    }

    @Test("said again once the cooldown has passed, it gets her attention again, counted from the last time it did")
    func afterCooldownAttentionAgain() {
        var policy = KeywordAttentionPolicy(cooldownSeconds: 15)
        let name = UUID()
        let atFirst = policy.claimAttention(for: hit(name, at: 100))
        #expect(atFirst)
        let tenSecondsLater = policy.claimAttention(for: hit(name, at: 110))
        #expect(!tenSecondsLater)
        // 15 s after the buzz, not after the quiet mention at 110.
        let fifteenSecondsAfterTheBuzz = policy.claimAttention(for: hit(name, at: 115))
        #expect(fifteenSecondsAfterTheBuzz)
    }

    @Test("a clock set back an hour doesn't hold back the next time her name is said")
    func clockSetBack() {
        var policy = KeywordAttentionPolicy(cooldownSeconds: 15)
        let name = UUID()
        let before = policy.claimAttention(for: hit(name, at: 10_000))
        #expect(before)
        let afterTheClockWentBack = policy.claimAttention(for: hit(name, at: 10_000 - 3_600 + 30))
        #expect(afterTheClockWentBack)
    }

    @Test("a different word is not held back by the first one")
    func wordsAreIndependent() {
        var policy = KeywordAttentionPolicy(cooldownSeconds: 15)
        let firstWord = policy.claimAttention(for: hit(UUID(), at: 100))
        #expect(firstWord)
        let otherWordASecondLater = policy.claimAttention(for: hit(UUID(), at: 101))
        #expect(otherWordASecondLater)
    }
}

@Suite("A word in other letters")
struct OtherLettersTests {
    @Test("a word with no Hebrew letters is flagged while the captions are Hebrew")
    func flagged() {
        #expect(HebrewText.isInOtherLetters("Sarah", captionLanguage: "he"))
        #expect(HebrewText.isInOtherLetters("Саша", captionLanguage: "he"))
        #expect(HebrewText.isInOtherLetters(" Dr. Cohen ", captionLanguage: "he"))
        #expect(HebrewText.isInOtherLetters("سارة", captionLanguage: "he"))
    }

    @Test("Hebrew letters anywhere, no letters at all, or captions in a language written in Latin letters are not flagged")
    func notFlagged() {
        #expect(!HebrewText.isInOtherLetters("שרה", captionLanguage: "he"))
        #expect(!HebrewText.isInOtherLetters("ד״ר Cohen", captionLanguage: "he"))
        #expect(!HebrewText.isInOtherLetters("שָׂרָה", captionLanguage: "he"))
        #expect(!HebrewText.isInOtherLetters("\u{FB2A}רה", captionLanguage: "he"))
        #expect(!HebrewText.isInOtherLetters("", captionLanguage: "he"))
        #expect(!HebrewText.isInOtherLetters("   ", captionLanguage: "he"))
        #expect(!HebrewText.isInOtherLetters("112", captionLanguage: "he"))
        #expect(!HebrewText.isInOtherLetters("Sarah", captionLanguage: "en"))
    }

    @Test("a word with none of the letters Arabic, Russian, Ukrainian, Amharic or Hindi captions use is flagged")
    func flaggedForOtherAlphabets() {
        #expect(HebrewText.isInOtherLetters("Dana", captionLanguage: "ar"))
        #expect(HebrewText.isInOtherLetters("דנה", captionLanguage: "ar"))
        #expect(HebrewText.isInOtherLetters("Dana", captionLanguage: "ru"))
        #expect(HebrewText.isInOtherLetters("Dana", captionLanguage: "uk"))
        #expect(HebrewText.isInOtherLetters("Dana", captionLanguage: "am"))
        #expect(HebrewText.isInOtherLetters("Dana", captionLanguage: "hi"))
        #expect(HebrewText.isInOtherLetters("Дана", captionLanguage: "ar"))
        #expect(HebrewText.isInOtherLetters("Dana١", captionLanguage: "ar"))
        #expect(HebrewText.isInOtherLetters("Dana، Ruti", captionLanguage: "ar"))
        #expect(HebrewText.isInOtherLetters("Dana।", captionLanguage: "hi"))
        #expect(!HebrewText.isInOtherLetters("دانا", captionLanguage: "ar"))
        #expect(!HebrewText.isInOtherLetters("Дана", captionLanguage: "ru"))
        #expect(!HebrewText.isInOtherLetters("Дана", captionLanguage: "uk"))
        #expect(!HebrewText.isInOtherLetters("ዳና", captionLanguage: "am"))
        #expect(!HebrewText.isInOtherLetters("दाना", captionLanguage: "hi"))
        #expect(!HebrewText.isInOtherLetters("Dr. دانا", captionLanguage: "ar"))
        #expect(!HebrewText.isInOtherLetters("112", captionLanguage: "ar"))
        #expect(!HebrewText.isInOtherLetters("١١٢", captionLanguage: "ar"))
        #expect(!HebrewText.isInOtherLetters("Dana", captionLanguage: "zh"))
        #expect(!HebrewText.isInOtherLetters("דנה", captionLanguage: "zh"))
        #expect(!HebrewText.isInOtherLetters("Dana", captionLanguage: "fr"))
    }
}

@Suite("Keyword matching: everyday words, Chinese, inflection")
struct KeywordMatchingRound2Tests {
    private func count(_ phrase: String, _ caption: String) -> Int {
        KeywordAlertMatcher(alerts: [KeywordAlert(phrase: phrase)]).matches(in: caption).count
    }

    @Test("an everyday word with a prefix is not a name")
    func everydayWordsAreNotNames() {
        #expect(count("אדם", "לאדם צעיר") == 0)
        #expect(count("אדם", "האדם בא") == 0)
        #expect(count("שני", "הילד השני") == 0)
        #expect(count("שחר", "בשחר") == 0)
        #expect(count("שחר", "השחר עלה") == 0)
        #expect(count("נועם", "בנועם") == 0)
        #expect(count("נועם", "הנועם") == 0)
        #expect(count("ליאור", "תן לי אור") == 0)
    }

    @Test("the name still matches where it is plausibly the person")
    func namesStillMatch() {
        #expect(count("אדם", "ואדם בא") == 1)
        #expect(count("שני", "אמרתי לשני") == 1)
        #expect(count("ליאור", "ליאור בא") == 1)
        #expect(count("ליאור", "ל יאור") == 1)
        #expect(count("ליאור", "אור לי") == 0)
    }

    @Test("A rare Chinese character from the extension planes still matches inside a sentence")
    func chineseExtensionPlaneInsideSentence() {
        #expect(count("\u{20BB7}\u{20BB7}", "我在\u{20BB7}\u{20BB7}家吃饭") == 1)
    }

    @Test("Chinese words match inside unspaced sentences")
    func chineseInsideSentence() {
        #expect(count("奶奶", "奶奶来了") == 1)
        #expect(count("医生", "我们去看医生吧") == 1)
        #expect(count("妈妈", "妈妈，你好") == 1)
        #expect(count("奶奶", "爷爷来了") == 0)
        #expect(count("奶奶", "奶奶来了，奶奶好") == 2)
        let match = KeywordAlertMatcher(alerts: [KeywordAlert(phrase: "医生")]).matches(in: "我们去看医生吧")
        #expect(match[0].matchedText == "医生")
        #expect(match[0].wordIndex == 0)
        let spaced = KeywordAlertMatcher(alerts: [KeywordAlert(phrase: "医生")]).matches(in: "我们 去看医生吧")
        #expect(spaced[0].wordIndex == 1)
    }

    @Test("other scripts are unchanged and a cut-off Chinese word is dropped")
    func otherScriptsUnchanged() {
        #expect(count("סבתא", "היום סבתא באה") == 1)
        #expect(count("Dan", "Dan came") == 1)
        #expect(count("Dan", "dance") == 0)
        let matcher = KeywordAlertMatcher(alerts: [KeywordAlert(phrase: "奶奶")])
        #expect(matcher.matches(inLiveText: "奶奶...").isEmpty)
        #expect(matcher.matches(inLiveText: "你好 奶奶来了").count == 1)
    }

    @Test("offered everyday words match inflected forms")
    func inflectedOfferedWords() {
        #expect(count("Мама", "Позвони маме") == 1)
        #expect(count("Бабушка", "Бабушке привет") == 1)
        #expect(count("Medicine", "did you take the medicines") == 1)
        #expect(count("Doctor", "two doctors came") == 1)
        #expect(count("Mom", "call Mum") == 1)
        #expect(count("Mom", "call Mommy") == 1)
    }

    @Test("inflection does not fire on look-alike words or typed names")
    func inflectionLookAlikes() {
        #expect(count("Мама", "мамонт") == 0)
        #expect(count("Dan", "dance") == 0)
        #expect(count("Doctor", "doctorate") == 0)
        #expect(count("Mark", "market") == 0)
        #expect(count("Anna", "annals") == 0)
        #expect(count("Anna", "annas") == 0)
    }

    @Test("everyday words that hide a short name do not match it")
    func everydayWordsHideShortNames() {
        for (stem, text) in [
            ("בר", "כבר אכלתי"), ("בר", "וכבר"), ("בר", "זה שבר"), ("שי", "ביום ששי"),
            ("נתן", "מה שנתן לי"), ("אלה", "דברים כאלה"), ("אלה", "האלה באו"), ("לאה", "ממחר והלאה"),
        ] {
            #expect(count(stem, text) == 0, "\(stem) in \(text)")
        }
    }

    @Test("the name itself with a prefix still matches")
    func shortNameWithPrefixStillMatches() {
        for (stem, text) in [
            ("בר", "אמרתי לבר"), ("בר", "ובר בא"), ("נתן", "נתן בא"), ("נתן", "ולנתן"), ("אלה", "ואלה באו"),
        ] {
            #expect(count(stem, text) == 1, "\(stem) in \(text)")
        }
    }

    @Test("accents, hamza and yo are folded")
    func accentsHamzaAndYoFolded() {
        #expect(count("Jose", "Hola José") == 1)
        #expect(count("Mama", "¡Hola, mamá!") == 1)
        #expect(count("Алена", "Алёна пришла") == 1)
        #expect(count("احمد", "قال أحمد") == 1)
        #expect(count("هبه", "جاءت هبة") == 1)
        #expect(count("مني", "قالت منى") == 1)
        #expect(count("محمد", "قال مُحَمَّد") == 1)
    }

    @Test("the Arabic word for 'on' is not the name Ali, however the name was typed")
    func arabicOnIsNotAli() {
        #expect(count("علي", "ضعه على الطاولة") == 0)
        #expect(count("على", "ضعه على الطاولة") == 0)
        #expect(count("علي", "ضعه عَلَى الطاولة") == 0)
        #expect(count("علي", "وعلى الطاولة") == 0)
        #expect(count("علي", "قال علي") == 1)
        #expect(count("على", "قال علي") == 1)
        #expect(count("علي", "قال علي، على الطاولة") == 1)
        #expect(count("على الباب", "أحد على الباب") == 1)
        #expect(count("على حسن", "قال علي حسن") == 1)
        #expect(count("علي حسن", "قال على حسن") == 0)
    }

    @Test("an Arabic word alerts with the article or a preposition glued on, as the Important words help promises")
    func arabicAttachedPrefixes() {
        #expect(count("طبيب", "ذهبت إلى الطبيب") == 1)
        #expect(count("طبيب", "قولوا للطبيب") == 1)
        #expect(count("طبيب", "وبالطبيب") == 1)
        #expect(count("جدتي", "قل لجدتي") == 1)
        #expect(count("جدتي", "أنا وجدتي") == 1)
        #expect(count("ماما", "قولوا لماما") == 1)
        #expect(count("الطبيب", "والطبيب قال") == 1)
        #expect(count("الطبيب", "طبيب جديد") == 0)
        #expect(count("علي", "قل لعلي") == 1)
        #expect(count("طبيب", "وكالطبيب") == 1)
        #expect(count("الطبيب", "قولوا للطبيب") == 1)
        #expect(count("إلياس", "قل لإلياس") == 1)
    }

    @Test("a short Arabic word, or a name that is also an everyday word, does not alert inside another word")
    func arabicPrefixesSkipShortAndEverydayWords() {
        #expect(count("ام", "كام") == 0)
        #expect(count("ام", "لام") == 0)
        #expect(count("علي", "هذا فعلي") == 0)
        #expect(count("عمر", "بعمر عشر سنوات") == 0)
        #expect(count("نور", "أطفئوا النور") == 0)
        #expect(count("سلام", "السلام عليكم") == 0)
        #expect(count("نور", "فالنور") == 0)
        #expect(count("عمر", "وكالعمر") == 0)
        #expect(count("إلياس", "لا مكان لليأس") == 0)
        #expect(count("نور", "قولوا لنور") == 1)
        #expect(count("Dan", "وDan") == 0)
    }

    @Test("the suggested Arabic doctor and medicine are the bare words, so every glued form alerts")
    func arabicSuggestionsAreBareWords() {
        #expect(AlertSuggestions.offeredWords(spoken: .arabic).contains("طبيب"))
        #expect(AlertSuggestions.offeredWords(spoken: .arabic).contains("دواء"))
        #expect(count("دواء", "خذ الدواء") == 1)
    }

    @Test("a Russian or Ukrainian name alerts in its case forms, above all the Ukrainian form she is called by")
    func cyrillicNameCaseForms() {
        #expect(count("Оксана", "Оксано, йди сюди") == 1)
        #expect(count("Іван", "Іване, де ти?") == 1)
        #expect(count("Марія", "Маріє!") == 1)
        #expect(count("Андрій", "Андрію, допоможи") == 1)
        #expect(count("Петро", "Петре, ходи") == 1)
        #expect(count("Маша", "скажи Маше") == 1)
        #expect(count("Иван", "у Ивана") == 1)
        #expect(count("Игорь", "с Игорем") == 1)
        #expect(count("Дарья", "у Дарьи") == 1)
        #expect(count("Наталія", "з Наталією") == 1)
    }

    @Test("a case form that spells a common word, a short name or a longer word does not alert")
    func cyrillicNameCaseFormsSkipEverydayWords() {
        #expect(count("Алла", "алло, слушаю") == 0)
        #expect(count("Коля", "коли прийдеш") == 0)
        #expect(count("Тома", "год тому назад") == 0)
        #expect(count("Мила", "это мило") == 0)
        #expect(count("Лев", "на левом берегу") == 0)
        #expect(count("Маша", "новая машина") == 0)
        #expect(count("Ян", "пришла Яна") == 0)
        #expect(count("Dan", "dance") == 0)
    }

    @Test("an Amharic word alerts with to, in, from or of glued on, as the Important words help promises")
    func amharicAttachedPrefixes() {
        #expect(count("አያት", "ለአያት ንገሩ") == 1)
        #expect(count("ሐኪም", "ከሐኪም ጋር") == 1)
        #expect(count("ሰው", "የሰው") == 0)
    }

    @Test("folding does not merge different words")
    func foldingKeepsDifferentWords() {
        #expect(count("Dan", "Dana") == 0)
        #expect(count("мои", "мой") == 0)
        #expect(count("nino", "niño") == 0)
    }

    @Test("hamza on waw and ya is folded like the one on alef, and a longer word stays apart")
    func hamzaOnWawAndYa() {
        #expect(count("مومن", "قال مؤمن") == 1)
        #expect(count("رايد", "قال رائد") == 1)
        #expect(count("روس", "رؤوس كثيرة") == 0)
    }

    @Test("a name typed with or without an accent is the same listed word")
    func listedWordIgnoresAccents() {
        #expect(HebrewText.normalize("José") == HebrewText.normalize("Jose"))
        #expect(HebrewText.normalize("دانة") == HebrewText.normalize("دانه"))
        #expect(HebrewText.normalize("niño") != HebrewText.normalize("nino"))
    }
}
