import Testing
@testable import OzenKit

@Suite("WhisperResultFilter")
struct WhisperResultFilterTests {
    let filter = WhisperResultFilter()

    private func segment(
        _ text: String,
        noSpeech: Float = 0.1,
        logprob: Float = -0.3,
        compression: Float = 1.2
    ) -> WhisperSegmentSummary {
        WhisperSegmentSummary(text: text, noSpeechProb: noSpeech, avgLogprob: logprob, compressionRatio: compression)
    }

    @Test("a confident, ordinary Hebrew sentence passes")
    func ordinarySentencePasses() {
        #expect(filter.accepts(segment("מה שלומך היום")))
        #expect(filter.acceptedText(from: [segment("מה שלומך היום")]) == "מה שלומך היום")
    }

    @Test("known silence hallucinations are dropped regardless of punctuation or brackets")
    func knownHallucinationsDropped() {
        #expect(!filter.accepts(segment("תודה שצפיתם.")))
        #expect(!filter.accepts(segment("[תודה על הצפייה]")))
        #expect(!filter.accepts(segment("  תודה   שצפיתם!  ")))
        #expect(!filter.accepts(segment("Thank you for watching")))
        #expect(!filter.accepts(segment("Subtitles by the Amara.org community")))
        #expect(!filter.accepts(segment("[מוזיקה]")))
    }

    @Test("a known hallucination is still caught with a bidi mark glued onto it")
    func hallucinationWithBidiMarkDropped() {
        #expect(!filter.accepts(segment("\u{200F}תודה שצפיתם")))
        #expect(WhisperResultFilter.normalize("\u{200F}תודה\u{200F} שצפיתם\u{200E}") == "תודה שצפיתם")
    }

    @Test("'toda' (thanks) inside a real sentence is not a hallucination")
    func thanksInsideSentenceKept() {
        #expect(filter.accepts(segment("תודה רבה על העזרה עם הקניות")))
    }

    @Test("YouTube-inherited outro lines and the model's own uncertainty tag are dropped")
    func outroAndForeignLanguageTagDropped() {
        #expect(!filter.accepts(segment("(speaking in a foreign language)")))
        #expect(!filter.accepts(segment("[Speaking in a foreign language]")))
        #expect(!filter.accepts(segment("Please subscribe")))
        #expect(!filter.accepts(segment("Don't forget to subscribe")))
        #expect(!filter.accepts(segment("Like and subscribe")))
    }

    @Test("a clearly heard farewell is kept; one the model barely heard is dropped as invented")
    func farewellAmbiguousLikeThanks() {
        #expect(filter.accepts(segment("see you next time", noSpeech: 0.1)))
        #expect(!filter.accepts(segment("see you next time", noSpeech: 0.5, logprob: -0.95)))
    }

    @Test("high no-speech probability only rejects when the model was also unsure of its tokens")
    func noSpeechNeedsLowLogprobToo() {
        #expect(!filter.accepts(segment("משהו", noSpeech: 0.9, logprob: -1.5)))
        #expect(filter.accepts(segment("משהו", noSpeech: 0.9, logprob: -0.2)))
        #expect(filter.accepts(segment("משהו", noSpeech: 0.3, logprob: -1.5)))
    }

    @Test("a repetitive decoding loop is caught by the compression ratio")
    func compressionLoopRejected() {
        #expect(!filter.accepts(segment("תודה תודה תודה תודה תודה תודה", compression: 3.1)))
    }

    @Test("empty and whitespace-only segments never make it through")
    func emptyRejected() {
        #expect(!filter.accepts(segment("")))
        #expect(!filter.accepts(segment("   \n")))
        #expect(filter.acceptedText(from: [segment("  ")]) == "")
    }

    @Test("a segment that is only punctuation or symbols carries no real word")
    func punctuationOnlyRejected() {
        #expect(!filter.accepts(segment("...")))
        #expect(!filter.accepts(segment("-")))
        #expect(!filter.accepts(segment("—")))
        #expect(!filter.accepts(segment("♪♪")))
        // Digits survive normalize(), so a lone number is still real content.
        #expect(filter.accepts(segment("3.")))
    }

    @Test("accepted text joins surviving segments and skips the junk between them")
    func joinsSurvivors() {
        let text = filter.acceptedText(from: [
            segment("בוקר טוב"),
            // Invented on a noisy stretch: the model barely heard it.
            segment("תודה רבה", noSpeech: 0.5, logprob: -0.4),
            segment("איך ישנת", noSpeech: 0.2),
        ])
        #expect(text == "בוקר טוב איך ישנת")
    }

    @Test("accepted(from:) returns exactly the segments acceptedText was built from")
    func acceptedReturnsSurvivingSegments() {
        let kept = segment("בוקר טוב")
        let rejected = segment("תודה שצפיתם")
        let alsoKept = segment("איך ישנת")
        #expect(filter.accepted(from: [kept, rejected, alsoKept]) == [kept, alsoKept])
    }

    @Test("a punctuation-only segment between two real ones is dropped, not joined as a word")
    func punctuationOnlyJoinDropped() {
        let text = filter.acceptedText(from: [
            segment("בוקר טוב"),
            segment("..."),
            segment("איך ישנת"),
        ])
        #expect(text == "בוקר טוב איך ישנת")
    }

    @Test("Whisper control tokens never reach the screen")
    func specialTokensStripped() {
        #expect(WhisperResultFilter.stripSpecialTokens("<|startoftranscript|><|he|><|transcribe|><|0.00|>שלום<|2.40|>") == "שלום")
        #expect(WhisperResultFilter.stripSpecialTokens("no tokens here") == "no tokens here")
        #expect(WhisperResultFilter.stripSpecialTokens("<|unterminated") == "<|unterminated")
        #expect(filter.acceptedText(from: [segment("<|0.00|> מה נשמע <|1.20|>")]) == "מה נשמע")
        // A segment that is nothing but tokens is empty, hence rejected.
        #expect(!filter.accepts(segment("<|nospeech|><|endoftext|>")))
    }

    @Test("normalization strips punctuation, symbols and case")
    func normalization() {
        #expect(WhisperResultFilter.normalize("  Thank You!!  ") == "thank you")
        #expect(WhisperResultFilter.normalize("♪ תודה ♪") == "תודה")
    }

    @Test("normalization strips Hebrew niqqud, matching HebrewText")
    func normalizationStripsNiqqud() {
        #expect(WhisperResultFilter.normalize("תּוֹדָה רַבָּה!") == "תודה רבה")
    }

    @Test("a known silence hallucination is caught even when the engine emitted it with niqqud")
    func pointedKnownHallucinationIsCaught() {
        let filter = WhisperResultFilter()
        #expect(filter.isKnownHallucination("תּוֹדָה שֶׁצְּפִיתֶם"))
    }

    @Test("invented credit lines with a name attached are dropped")
    func creditLines() {
        let filter = WhisperResultFilter()
        #expect(filter.isKnownHallucination("כתוביות על ידי ישראל ישראלי"))
        #expect(filter.isKnownHallucination("כתוביות: אבי כהן"))
        #expect(filter.isKnownHallucination("תורגם על ידי: קהילת עמרה"))
        #expect(filter.isKnownHallucination("Subtitles by Jane Doe."))
        #expect(filter.isKnownHallucination("[תרגום: מיכל]"))
    }

    @Test("a credit label is still one behind a direction mark or with vowel points")
    func creditLabelsUnderMarks() {
        let filter = WhisperResultFilter()
        #expect(filter.isKnownHallucination("\u{200F}תרגום: ישראל ישראלי"))
        #expect(filter.isKnownHallucination("כתוּביות: ישראל ישראלי"))
        #expect(filter.isKnownHallucination("\u{200F}כתוביות - ישראל ישראלי"))
        #expect(filter.isKnownHallucination("\u{200F}עריכה - זה היה ממש נחמד היום") == false)
    }

    @Test("credit lines in the abbreviated written form, and translated-and-synced credits, are dropped")
    func abbreviatedCreditLines() {
        let filter = WhisperResultFilter()
        #expect(filter.isKnownHallucination("כתוביות ע״י ישראל ישראלי"))
        #expect(filter.isKnownHallucination("תורגם ע\"י: דנה"))
        #expect(filter.isKnownHallucination("תורגם וסונכרן ע\"י אבי"))
        #expect(filter.isKnownHallucination("סונכרן על ידי: הצוות"))
        #expect(filter.isKnownHallucination("סנכרון: מיכל"))
        // Somebody talking about syncing something is still somebody talking.
        #expect(filter.isKnownHallucination("סנכרון של הטלפון לקח המון זמן") == false)
    }

    @Test("a bare credit label followed by a dash, not just a colon, is dropped when it's short")
    func dashCreditLinesDropped() {
        let filter = WhisperResultFilter()
        #expect(filter.isKnownHallucination("כתוביות - ישראל ישראלי"))
        #expect(filter.isKnownHallucination("Translation - John Doe"))
        #expect(filter.isKnownHallucination("עריכה — דנה"))
    }

    @Test("a real sentence that happens to pause on a dash after a credit word stays past the tighter dash cap")
    func longSentenceWithDashKept() {
        let filter = WhisperResultFilter()
        #expect(filter.isKnownHallucination("עריכה - זה היה ממש נחמד היום") == false)
    }

    @Test("real speech that merely starts with a credit word passes")
    func creditWordsInRealSpeech() {
        let filter = WhisperResultFilter()
        // Longer than a credit line: somebody is talking.
        #expect(filter.isKnownHallucination("תרגום של הספר הזה לקח לה שלוש שנים שלמות בערך") == false)
        // The word is inside the sentence, not opening it.
        #expect(filter.isKnownHallucination("אני צריכה כתוביות בטלוויזיה") == false)
        // A different word that shares letters.
        #expect(filter.isKnownHallucination("תרגומים חדשים") == false)
        #expect(filter.isKnownHallucination("תרגומים: חדשים") == false)
        // Bare labels are ordinary words without a colon.
        #expect(filter.isKnownHallucination("כתוביות בבקשה") == false)
        #expect(filter.isKnownHallucination("תרגום לאנגלית בבקשה") == false)
        #expect(filter.isKnownHallucination("הפקה של הצגה בבית הספר") == false)
    }

    @Test("a clearly heard 'toda raba' (thank you very much) is real conversation and is kept")
    func clearThanksKept() {
        #expect(filter.accepts(segment("תודה רבה.", noSpeech: 0.05, logprob: -0.35)))
        #expect(filter.accepts(segment("תודה!", noSpeech: 0.1, logprob: -0.5)))
    }

    @Test("'Shira' called across the room, or 'music' and 'laughter' said aloud, are kept when heard clearly; as bracketed sound tags or barely heard they go")
    func soundTagWordsSaidAloud() {
        #expect(filter.accepts(segment("שירה!")))
        #expect(filter.accepts(segment("מוזיקה.")))
        #expect(filter.accepts(segment("צחוק")))
        #expect(!filter.accepts(segment("(צחוק)")))
        #expect(!filter.accepts(segment("[שירה]")))
        #expect(!filter.accepts(segment("שירה", noSpeech: 0.5, logprob: -0.4)))
        #expect(!filter.accepts(segment("מוזיקה", noSpeech: 0.1, logprob: -1.2)))
    }

    @Test("'toda raba' (thank you very much) that the model barely heard or guessed at is dropped as invented")
    func doubtfulThanksDropped() {
        #expect(!filter.accepts(segment("תודה רבה.", noSpeech: 0.45, logprob: -0.4)))
        #expect(!filter.accepts(segment("[תודה רבה]", noSpeech: 0.1, logprob: -1.0)))
        #expect(!filter.accepts(segment("Thank you.", noSpeech: 0.6, logprob: -0.3)))
    }

    @Test("an invented phrase looped two or three times is judged as the phrase itself")
    func loopedHallucinations() {
        #expect(!filter.accepts(segment("תודה רבה. תודה רבה.", noSpeech: 0.45, logprob: -0.4)))
        #expect(!filter.accepts(segment("תודה שצפיתם תודה שצפיתם תודה שצפיתם")))
        #expect(filter.accepts(segment("תודה רבה, תודה רבה!", noSpeech: 0.05, logprob: -0.35)))
        #expect(filter.accepts(segment("לא לא לא")))
    }

    @Test("Hebrew YouTube outros drop like their English twins; 'enjoy watching' only when the model was unsure")
    func hebrewOutros() {
        let filter = WhisperResultFilter()
        func kept(_ text: String, noSpeech: Float = 0.1) -> Bool {
            filter.accepts(WhisperSegmentSummary(text: text, noSpeechProb: noSpeech, avgLogprob: -0.3, compressionRatio: 1.2))
        }
        for text in ["תודה רבה שצפיתם", "תודה רבה לכם שצפיתם!", "תודה שצפיתם בסרטון", "הירשמו לערוץ", "אל תשכחו להירשם לערוץ"] {
            #expect(!kept(text), "\(text)")
        }
        #expect(kept("צפייה מהנה!"))
        #expect(!kept("צפייה מהנה!", noSpeech: 0.5))
        #expect(!kept("נתראה בסרטון הבא", noSpeech: 0.5))
        #expect(kept("תודה רבה שבאתם"))
        #expect(kept("הוא נרשם לערוץ של הנכד"))
    }

    @Test("stock credit and outro lines in other spoken languages are dropped")
    func otherLanguageCreditLinesDropped() {
        let lines = [
            "ترجمة نانسي قنقر", "تمت الترجمة بواسطة فلان", "اشتركوا في القناة", "اشترك في القناة",
            "شكرا على المشاهدة", "شكرا لمشاهدتكم",
            "Subtítulos realizados por la comunidad de Amara.org",
            "Sous-titres réalisés par la communauté d'Amara.org",
            "Untertitel der Amara.org-Community",
            "Legendas pela comunidade Amara.org",
            "Субтитры сделал DimaTorzok", "Продолжение следует...",
        ]
        for line in lines {
            #expect(filter.acceptedText(from: [segment(line)]) == "", "\(line)")
        }
    }

    @Test("a bare Arabic thanks drops only when the model was unsure")
    func arabicThanksAmbiguous() {
        #expect(!filter.accepts(segment("شكرا", noSpeech: 0.9)))
        #expect(!filter.accepts(segment("شكرا لكم", noSpeech: 0.9)))
        #expect(filter.accepts(segment("شكرا")))
    }

    @Test("a bare thanks in another language is kept on a clean score")
    func otherThanksKept() {
        for word in ["Gracias", "Merci", "Danke", "Obrigado", "Спасибо"] {
            #expect(filter.accepts(segment(word)), "\(word)")
            #expect(!filter.accepts(segment(word, noSpeech: 0.9)), "\(word)")
        }
    }

    @Test("Arabic vowel marks and tatweel do not hide a phrase")
    func arabicDiacriticsNormalized() {
        #expect(WhisperResultFilter.normalize("شُكْرًا") == WhisperResultFilter.normalize("شكرا"))
        #expect(WhisperResultFilter.normalize("شكــرا") == "شكرا")
    }

    @Test("a short spoken sentence starting with the Arabic word for translation is kept")
    func shortArabicSentenceKept() {
        #expect(filter.accepts(segment("ترجمة هذا النص صعبة")))
        #expect(filter.accepts(segment("ترجمة هذا الكتاب جيدة")))
        #expect(!filter.accepts(segment("ترجمة: نانسي")))
    }

    @Test("the Arabic superscript alef does not hide a phrase")
    func arabicSuperscriptAlefNormalized() {
        #expect(WhisperResultFilter.normalize("عَلَىٰ") == WhisperResultFilter.normalize("على"))
        #expect(filter.acceptedText(from: [segment("شكرا عَلَىٰ المشاهدة")]) == "")
    }

    @Test("a long real sentence starting with the Arabic word for translation is kept")
    func longArabicSentenceKept() {
        let sentence = "ترجمة هذا الكتاب إلى العربية استغرقت منا ثلاث سنوات كاملة"
        #expect(filter.accepts(segment(sentence)))
    }

    @Test("in English 'music', 'applause' and 'laughter' said aloud are kept when heard clearly; as sound tags or barely heard they go")
    func englishSoundWordsSaidAloud() {
        let english = filter.forSpeech(in: "en")
        #expect(english.accepts(segment("Music.", logprob: -0.2)))
        #expect(english.accepts(segment("Applause!", logprob: -0.2)))
        #expect(english.accepts(segment("Laughter", logprob: -0.2)))
        #expect(!english.accepts(segment("[Music]", logprob: -0.2)))
        #expect(!english.accepts(segment("(Applause)", logprob: -0.2)))
        #expect(!english.accepts(segment("(laughter)", logprob: -0.2)))
        #expect(!english.accepts(segment("Music", logprob: -1.2)))
        #expect(!english.accepts(segment("Music", noSpeech: 0.5, logprob: -0.2)))
        #expect(english.isUnvoicedPhrase("Music.", voicedChunks: 1))
        #expect(!english.isUnvoicedPhrase("Music.", voicedChunks: 2))
    }

    @Test("outside English a lone 'Music', 'Applause' or 'Laughter' is still Whisper's sound tag")
    func soundWordsOutsideEnglish() {
        for word in ["Music.", "Applause!", "Laughter", "[Music]"] {
            #expect(!filter.accepts(segment(word, logprob: -0.2)), "\(word)")
            #expect(!filter.forSpeech(in: "he").accepts(segment(word, logprob: -0.2)), "\(word)")
            #expect(!filter.forSpeech(in: "de").accepts(segment(word, logprob: -0.2)), "\(word)")
        }
    }

    @Test("a native Amara credit line is dropped at a confident score")
    func nativeCreditLinesDropped() {
        let lines = [
            "de": "Untertitel der Amara.org-Community",
            "fr": "Sous-titres réalisés para la communauté d'Amara.org",
            "es": "Subtítulos realizados por la comunidad de Amara.org",
            "pt": "Legendas pela comunidade Amara.org",
            "ru": "Субтитры сделаны сообществом Amara.org",
            "uk": "Субтитри створені спільнотою Amara.org",
            "zh": "字幕由Amara.org社群提供",
            "ar": "ترجمة نانسي قنقر",
        ]
        for (language, line) in lines {
            #expect(!filter.forSpeech(in: language).accepts(segment(line, logprob: -0.2)), "\(language)")
        }
    }

    @Test("other stock credits and outros are dropped in their language")
    func stockCreditsDroppedInTheirLanguage() {
        #expect(!filter.forSpeech(in: "de").accepts(segment("Untertitel im Auftrag des ZDF für funk, 2017", logprob: -0.2)))
        #expect(!filter.forSpeech(in: "ru").accepts(segment("Субтитры сделал DimaTorzok", logprob: -0.2)))
        #expect(!filter.forSpeech(in: "zh").accepts(segment("请不吝点赞 订阅 转发 打赏支持明镜与点点栏目", logprob: -0.2)))
        #expect(!filter.forSpeech(in: "ar").accepts(segment("اشتركوا في القناة", logprob: -0.2)))
    }

    @Test("a plain thank you is dropped only when the model was unsure")
    func plainThanksInItsLanguage() {
        let german = filter.forSpeech(in: "de")
        #expect(german.accepts(segment("Vielen Dank", noSpeech: 0.05, logprob: -0.2)))
        #expect(!german.accepts(segment("Vielen Dank", noSpeech: 0.05, logprob: -1.2)))
        #expect(!german.accepts(segment("Danke", noSpeech: 0.4, logprob: -0.2)))
        #expect(filter.forSpeech(in: "fr").accepts(segment("Merci", logprob: -0.2)))
        #expect(!filter.forSpeech(in: "fr").accepts(segment("Merci", logprob: -1.2)))
        #expect(filter.forSpeech(in: "es").accepts(segment("Gracias", logprob: -0.2)))
        #expect(!filter.forSpeech(in: "es").accepts(segment("Gracias", logprob: -1.2)))
        #expect(!filter.forSpeech(in: "ru").accepts(segment("Спасибо", logprob: -1.2)))
        #expect(!filter.forSpeech(in: "zh").accepts(segment("谢谢", logprob: -1.2)))
        #expect(!filter.forSpeech(in: "ar").accepts(segment("شكرا", logprob: -1.2)))
        #expect(!filter.forSpeech(in: "pt").accepts(segment("Obrigado", logprob: -1.2)))
    }

    @Test("a German farewell and everyday subtitle talk are kept at a confident score")
    func germanEverydayTalkKept() {
        let german = filter.forSpeech(in: "de")
        #expect(german.accepts(segment("Bis zum nächsten Mal", logprob: -0.2)))
        #expect(!german.accepts(segment("Bis zum nächsten Mal", logprob: -1.2)))
        #expect(german.accepts(segment("Untertitel der Sendung fehlen", logprob: -0.2)))
        #expect(german.accepts(segment("Untertitel von Filmen helfen mir", logprob: -0.2)))
        #expect(german.accepts(segment("Untertitelung ist wichtig", logprob: -0.2)))
        #expect(!german.accepts(segment("Untertitel der Amara.org-Community 2020", logprob: -0.2)))
        #expect(!german.accepts(segment("Untertitelung des ZDF, 2020", logprob: -0.2)))
    }

    @Test("a Spanish request for subtitles is kept at a confident score")
    func spanishSubtitleRequestKept() {
        let spanish = filter.forSpeech(in: "es")
        #expect(spanish.accepts(segment("Subtítulos en español, por favor", logprob: -0.2)))
        #expect(!spanish.accepts(segment("Subtítulos en español de España", logprob: -0.2)))
    }

    @Test("ordinary sentences with a thank you in them are kept")
    func thanksInsideSentencesKept() {
        #expect(filter.forSpeech(in: "de").accepts(segment("Danke, dass du gekommen bist", logprob: -1.2)))
        #expect(filter.forSpeech(in: "fr").accepts(segment("Merci pour ton aide hier soir", logprob: -1.2)))
        #expect(filter.forSpeech(in: "es").accepts(segment("Gracias por venir a la fiesta", logprob: -1.2)))
    }

    @Test("the Arabic thanks-for-watching outros are dropped in Arabic at a confident score")
    func arabicOutrosDroppedInArabic() {
        let arabic = filter.forSpeech(in: "ar")
        #expect(!arabic.accepts(segment("شكرا على المشاهدة", logprob: -0.2)))
        #expect(!arabic.accepts(segment("شكرا لمشاهدتكم", logprob: -0.2)))
        #expect(arabic.accepts(segment("شكرا على الهدية الجميلة", logprob: -0.2)))
    }

    @Test("French subtitle credits that name who made them are dropped, an ordinary sentence opening with sous-titrage is kept")
    func frenchSubtitlingCredits() {
        let french = filter.forSpeech(in: "fr")
        #expect(!french.accepts(segment("Sous-titrage Société Radio-Canada", logprob: -0.2)))
        #expect(!french.accepts(segment("Sous-titrage ST' 501", logprob: -0.2)))
        #expect(!french.accepts(segment("Sous-titrage MFP.", logprob: -0.2)))
        #expect(!french.accepts(segment("Sous-titrage FR 2021", logprob: -0.2)))
        #expect(french.accepts(segment("Sous-titrage accessible aux malentendants", logprob: -0.2)))
        #expect(french.accepts(segment("Sous-titrage en direct pour la réunion", logprob: -0.2)))
    }

    @Test("every spoken language beyond Hebrew and English has its own list in use")
    func everyLanguageListInUse() {
        let lines = [
            "de": "Untertitelung des ZDF",
            "fr": "Sous-titres par la communauté d'Amara.org",
            "es": "Subtítulos por la comunidad de Amara.org",
            "pt": "Legendas da comunidade Amara.org",
            "ru": "Субтитры сделаны сообществом Amara.org",
            "uk": "Субтитри зроблені спільнотою Amara.org",
            "zh": "由Amara.org社区提供的字幕",
            "ar": "لا تنسوا الاشتراك في القناة",
        ]
        for (language, line) in lines {
            #expect(!filter.forSpeech(in: language).accepts(segment(line, logprob: -0.2)), "\(language)")
            #expect(filter.forSpeech(in: "he").accepts(segment(line, logprob: -0.2)), "\(language)")
        }
        let hebrew = filter.forSpeech(in: "he")
        #expect(filter.knownHallucinations.subtracting(hebrew.knownHallucinations) == ["כתוביות", "תרגום"])
        #expect(hebrew.ambiguousHallucinations.subtracting(filter.ambiguousHallucinations) == ["כתוביות", "תרגום"])
        #expect(hebrew.hallucinatedCreditPrefixes == filter.hallucinatedCreditPrefixes)
        #expect(filter.forSpeech(in: "hi") == filter)
        #expect(filter.forSpeech(in: "am") == filter)
    }
}

@Suite("Whisper repeated-word loops")
struct WhisperRepeatCollapseTests {
    @Test("a word said up to three times is left alone, exactly as written")
    func naturalRepeatsKept() {
        #expect(WhisperResultFilter.collapsingRepeats("לא, לא, לא") == "לא, לא, לא")
        #expect(WhisperResultFilter.collapsingRepeats("כן  כן כן") == "כן  כן כן")
        #expect(WhisperResultFilter.collapsingRepeats("שלום מה שלומך היום") == "שלום מה שלומך היום")
        #expect(WhisperResultFilter.collapsingRepeats(" שלום  מה שלומך היום ") == " שלום  מה שלומך היום ")
    }

    @Test("a word looped more than three times is cut to three, keeping the closing punctuation")
    func wordLoop() {
        #expect(WhisperResultFilter.collapsingRepeats("אני לא יכול לבוא לבוא לבוא לבוא לבוא לבוא") == "אני לא יכול לבוא לבוא לבוא")
        #expect(WhisperResultFilter.collapsingRepeats("כן, כן, כן, כן, כן.") == "כן, כן, כן.")
    }

    @Test("a short phrase looped over and over is cut the same way")
    func phraseLoop() {
        #expect(WhisperResultFilter.collapsingRepeats("אני הולך אני הולך אני הולך אני הולך אני הולך הביתה") == "אני הולך אני הולך אני הולך הביתה")
        #expect(WhisperResultFilter.collapsingRepeats("מה? מה? מה? מה? טוב") == "מה? מה? מה? טוב")
    }

    @Test("repeats that aren't back to back aren't touched")
    func notConsecutive() {
        let text = "כן אמרתי כן אמרתי לו כן ואז כן"
        #expect(WhisperResultFilter.collapsingRepeats(text) == text)
    }

    @Test("accepted text from Whisper comes out collapsed")
    func appliedToAcceptedText() {
        let filter = WhisperResultFilter()
        let segment = WhisperSegmentSummary(text: "תבואי תבואי תבואי תבואי תבואי מחר", noSpeechProb: 0.01, avgLogprob: -0.2, compressionRatio: 1.5)
        #expect(filter.acceptedText(from: [segment]) == "תבואי תבואי תבואי מחר")
    }

    @Test("a word called out four or five times and nothing else is shown cut to three, though the phone scores it past the loop line")
    func calledOutWordKept() {
        let filter = WhisperResultFilter()
        // The phone's engine scores repetition over its token numbers, not
        // the letters; these are that score for these exact lines. The
        // last but one is a line from a broadcast, as transcribed by hand.
        let called: [(said: String, ratio: Float, shown: String)] = [
            ("די די די די", 2.46, "די די די"),
            ("די, די, די, די!", 2.67, "די, די, די!"),
            ("סבתא סבתא סבתא סבתא", 2.82, "סבתא סבתא סבתא"),
            ("די די די די די", 3.08, "די די די"),
            ("לא עדני עדני עדני עדני", 3.25, "לא עדני עדני עדני"),
            ("זה מלא מלא מלא מלא", 2.57, "זה מלא מלא מלא"),
        ]
        for line in called {
            let segment = WhisperSegmentSummary(text: line.said, noSpeechProb: 0.0, avgLogprob: -0.1, compressionRatio: line.ratio)
            #expect(filter.acceptedText(from: [segment]) == line.shown, "\(line.said)")
        }
        // A word looped on and on scores far higher on the same scale.
        for (copies, ratio) in [(8, Float(4.92)), (10, 7.06), (75, 39.1)] {
            let loop = WhisperSegmentSummary(text: Array(repeating: "פאק", count: copies).joined(separator: " "), noSpeechProb: 0.0, avgLogprob: -0.1, compressionRatio: ratio)
            #expect(!filter.accepts(loop), "\(copies) copies")
        }
    }

    // A phone number, a code or an amount read out one digit at a time has
    // the same digit several times in a row. That is what was said, not a
    // decoding loop, and a reader who sees fewer digits than were spoken
    // has no way to know.
    private func repeated(_ word: String, _ count: Int) -> String {
        Array(repeating: word, count: count).joined(separator: " ")
    }

    private func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }

    @Test("a phone number said digit by digit keeps every digit, however the engine wrote it")
    func digitByDigitNumbersKept() {
        let kept = [
            "המספר שלי הוא אפס חמש אפס " + repeated("חמש", 6),
            "050 5 5 5 5 5 5",
            "0 0 0 0 0",
            repeated("אחת", 5),
            "5, 5, 5, 5, 5, 5.",
            "0 5 0 5 0 5 0 5 0 5",
            repeated("٥", 6),
            "5-5 5-5 5-5 5-5",
        ]
        for said in kept {
            #expect(WhisperResultFilter.collapsingRepeats(said) == said, "\(said)")
        }
    }

    @Test("a run of one digit is kept up to ten copies and not one more")
    func digitRunBound() {
        let shown = (1...40).map { wordCount(WhisperResultFilter.collapsingRepeats(repeated("5", $0))) }
        #expect(shown == (1...40).map { min($0, 10) })
        #expect(WhisperResultFilter.collapsingRepeats(repeated("5", 14)) == repeated("5", 10))
        #expect(WhisperResultFilter.collapsingRepeats(repeated("חצי", 12)) == repeated("חצי", 10))
        #expect(WhisperResultFilter.collapsingRepeats(repeated("אחד", 25)) == repeated("אחד", 10))
    }

    @Test("other words, and a number mixed with a word, are still cut to three")
    func nonNumbersStillCut() {
        #expect(WhisperResultFilter.collapsingRepeats(repeated("לבוא", 12)) == repeated("לבוא", 3))
        #expect(WhisperResultFilter.collapsingRepeats(repeated("5kg", 5)) == repeated("5kg", 3))
        #expect(WhisperResultFilter.collapsingRepeats(repeated("5 לבוא", 5)) == repeated("5 לבוא", 3))
        #expect(WhisperResultFilter.collapsingRepeats(repeated("5 לבוא", 3)) == repeated("5 לבוא", 3))
    }

    @Test("an ordinal that reads like a prefixed counting word is a loop when repeated, cut to three")
    func ordinalRepeatsCut() {
        #expect(WhisperResultFilter.collapsingRepeats(repeated("השני", 12)) == repeated("השני", 3))
        #expect(WhisperResultFilter.collapsingRepeats(repeated("השנייה", 8)) == repeated("השנייה", 3))
        #expect(WhisperResultFilter.collapsingRepeats(repeated("בשני", 6)) == repeated("בשני", 3))
        #expect(WhisperResultFilter.collapsingRepeats(repeated("והשתיים", 6)) == repeated("והשתיים", 6))
    }

    @Test("a run is only a number when every word in it is one: a bare dash among the digits makes it an ordinary repeat")
    func bareDashAmongDigitsIsOrdinaryRepeat() {
        #expect(WhisperResultFilter.collapsingRepeats("5 - 5 - 5 - 5 - 5 -") == "5 - 5 - 5 -")
    }

    @Test("the number allowance can be changed, and never drops below the one for other words")
    func numberAllowanceIsAdjustable() {
        #expect(WhisperResultFilter.collapsingRepeats(repeated("5", 12), maxNumberRepeats: 6) == repeated("5", 6))
        #expect(WhisperResultFilter.collapsingRepeats(repeated("5", 12), maxNumberRepeats: 2) == repeated("5", 3))
        #expect(WhisperResultFilter.collapsingRepeats(repeated("לבוא", 12), maxNumberRepeats: 20) == repeated("לבוא", 3))
    }

    @Test("a counting word with a prefix attached is still a number in a run")
    func prefixedCountingWordRunKeepsNumberAllowance() {
        #expect(WhisperResultFilter.collapsingRepeats(repeated("בשלושה", 8)) == repeated("בשלושה", 8))
        #expect(WhisperResultFilter.collapsingRepeats(repeated("ובשלושה", 12)) == repeated("ובשלושה", 10))
        #expect(WhisperResultFilter.collapsingRepeats(repeated("בלבוא", 8)) == repeated("בלבוא", 3))
    }

    @Test("asked for a single copy, a number gets a single copy too")
    func singleCopyAppliesToNumbers() {
        #expect(WhisperResultFilter.collapsingRepeats("5 5 5 5 5", maxRepeats: 1) == "5")
        #expect(WhisperResultFilter.collapsingRepeats("0 0 0 0 0", maxRepeats: 1) == "0")
        #expect(WhisperResultFilter.collapsingRepeats(repeated("אחת", 5), maxRepeats: 1) == "אחת")
    }

    @Test("a number said digit by digit reaches the screen whole, from the phone and from the cloud")
    func digitByDigitNumberShown() {
        let filter = WhisperResultFilter()
        let said = "המספר שלי הוא אפס חמש אפס " + repeated("חמש", 6)
        let segment = WhisperSegmentSummary(text: said, noSpeechProb: 0.01, avgLogprob: -0.2, compressionRatio: 1.5)
        #expect(filter.acceptedText(from: [segment]) == said)
        #expect(CloudSpeech.turns(in: "A: 050 5 5 5 5 5 5") == ["050 5 5 5 5 5 5"])
        // The model's line break can fall in the middle of the number.
        let merged = CloudSpeech.turns(in: "A: 050 5 5 5\nA: 5 5 5")
        #expect(merged == ["050 5 5 5 5 5 5"])
        #expect(merged.map(wordCount) == [7])
    }

    @Test("a phone number with a repeated digit stays one the reader can tap to dial")
    func repeatedDigitNumberStaysDialable() {
        let filter = WhisperResultFilter()
        let said = "052 1 1 1 1 2 3 4"
        let segment = WhisperSegmentSummary(text: said, noSpeechProb: 0.01, avgLogprob: -0.2, compressionRatio: 1.5)
        let shown = filter.acceptedText(from: [segment])
        #expect(shown == said)
        #expect(PhoneNumbers.matches(in: shown).map(\.dialable) == ["0521111234"])
    }

    @Test("a line with a number and a stuck word keeps the number whole and cuts the word")
    func numberAndStuckWordInOneLine() {
        let said = "5 5 5 5 5 5 " + repeated("לבוא", 5)
        #expect(WhisperResultFilter.collapsingRepeats(said) == "5 5 5 5 5 5 " + repeated("לבוא", 3))
    }

    // The phone's engine scores a run of one word past the loop line (see
    // calledOutWordKept), and the run is then shown cut like any repeat.
    @Test("a run of one digit the phone scores past the loop line is shown to ten")
    func scoredDigitRunBound() {
        let run = WhisperSegmentSummary(text: repeated("5", 20), noSpeechProb: 0.0, avgLogprob: -0.1, compressionRatio: 3.0)
        #expect(wordCount(WhisperResultFilter().acceptedText(from: [run])) == 10)
    }

    @Test("a run of one word the phone scores past the loop line is still shown cut to three")
    func scoredWordRunCut() {
        let run = WhisperSegmentSummary(text: repeated("די", 20), noSpeechProb: 0.0, avgLogprob: -0.1, compressionRatio: 3.0)
        #expect(wordCount(WhisperResultFilter().acceptedText(from: [run])) == 3)
    }
}

@Suite("A sentence said twice in one line")
struct WhisperRepeatedSentenceTests {
    let filter = WhisperResultFilter()
    let cave = "המערה שוכנת בפסגת אחד ההרים מצפון למכה והיא מבודדת לחלוטין מכל שאר העולם."

    private func segment(_ text: String, compression: Float) -> WhisperSegmentSummary {
        WhisperSegmentSummary(text: text, noSpeechProb: 0.0, avgLogprob: -0.03, compressionRatio: compression)
    }

    @Test("the same sentence written twice is kept, once, though the repeat pushes the compression past the loop line")
    func exactRepeatKeptOnce() {
        let twice = segment("\(cave) \(cave)", compression: 2.67)
        #expect(filter.accepts(twice))
        #expect(filter.acceptedText(from: [twice]) == cave)
    }

    @Test("a second copy heard a word differently still counts as the same sentence, and both copies show: which word was right isn't known")
    func nearRepeatKeptOnce() {
        let other = cave.replacingOccurrences(of: "ההרים", with: "הערים")
        let twice = segment("\(cave) \(other)", compression: 2.6)
        #expect(filter.accepts(twice))
        #expect(filter.acceptedText(from: [twice]) == "\(cave) \(other)")
        #expect(filter.acceptedText(from: [segment("\(cave) \(cave) \(cave)", compression: 4.1)]) == cave)
    }

    @Test("a sentence said again that doubles a word itself, as 'slowly, slowly' and 'yes, yes' do, is kept once")
    func repeatWithADoubledWordKeptOnce() {
        // Compression ratios measured with zlib on these exact strings.
        let slowly = "סבתא, תלכי לאט לאט כשאת יורדת במדרגות כי הן עדיין רטובות מהגשם."
        let twice = segment("\(slowly) \(slowly)", compression: 2.55)
        #expect(filter.accepts(twice))
        #expect(filter.acceptedText(from: [twice]) == slowly)
        let yes = "כן כן, התור לרופא המשפחה נקבע ליום שלישי הבא בעשר וחצי בבוקר."
        #expect(filter.acceptedText(from: [segment("\(yes) \(yes)", compression: 2.46)]) == yes)
        let wait = "רגע רגע, התור לרופא הוא ביום שלישי בבוקר."
        #expect(filter.acceptedText(from: [segment("\(wait) \(wait) \(wait)", compression: 3.07)]) == wait)
    }

    @Test("a loop of four or more copies, a short phrase looped, or repetitive text that is not copies is still dropped")
    func loopsStillDropped() {
        #expect(!filter.accepts(segment(Array(repeating: cave, count: 4).joined(separator: " "), compression: 5.4)))
        #expect(!filter.accepts(segment("\(cave) והיא מבודדת לחלוטין והיא מבודדת לחלוטין והיא מבודדת", compression: 2.9)))
        #expect(!filter.accepts(segment("Subtitles by the Amara.org community. Subtitles by the Amara.org community.", compression: 2.5)))
        // Loops the models wrote on dripping water and on silence.
        #expect(!filter.accepts(segment(Array(repeating: "פאק", count: 75).joined(separator: " "), compression: 21.9)))
        #expect(!filter.accepts(segment(Array(repeating: "התקדם בנושא הזה", count: 4).joined(separator: " "), compression: 2.9)))
        #expect(!filter.accepts(segment(Array(repeating: "התקדם בנושא הזה", count: 20).joined(separator: " "), compression: 13.2)))
    }

    @Test("a short sentence a person says three times over is kept, from a model that was sure of it")
    func shortSentenceThreeTimes() {
        let said = "אני לא יודע אני לא יודע אני לא יודע"
        #expect(filter.acceptedText(from: [segment(said, compression: 3.0)]) == said)
        #expect(!filter.accepts(WhisperSegmentSummary(text: said, noSpeechProb: 0, avgLogprob: -1, compressionRatio: 3)))
    }

    @Test("a sentence said once is shown exactly as written")
    func singleUntouched() {
        #expect(filter.acceptedText(from: [segment(cave, compression: 1.5)]) == cave)
    }
}

@Suite("Room for a line on the phone's engine")
struct WhisperKitDecodeRoomTests {
    @Test("the longest line leaves room for its words after the names, at the fastest rate real speech needed")
    func longestLineFits() {
        let fastestTokensPerSecond = 8.3
        for prompt in 0...WhisperKitDecodeRoom.maxPromptTokens {
            let seconds = WhisperKitDecodeRoom.longestLineSeconds(promptTokens: prompt, upTo: 28)
            let opening = 4 + (prompt > 0 ? prompt + 1 : 0)
            #expect(Double(opening) + seconds * fastestTokensPerSecond <= 223, "\(prompt) prompt tokens")
        }
    }

    @Test("with no names a line runs about as long as before; a full list shortens it, never past the cap")
    func shorterWithMoreNames() {
        let none = WhisperKitDecodeRoom.longestLineSeconds(promptTokens: 0, upTo: 28)
        let full = WhisperKitDecodeRoom.longestLineSeconds(promptTokens: WhisperKitDecodeRoom.maxPromptTokens, upTo: 28)
        #expect(none > 25 && none <= 28)
        #expect(full > 15 && full < none)
        #expect(WhisperKitDecodeRoom.longestLineSeconds(promptTokens: 0, upTo: 20) == 20)
    }

    @Test("the names are cut before WhisperKit would cut them from the front, where the most important are")
    func promptUnderWhisperKitsOwnLimit() {
        #expect(WhisperKitDecodeRoom.maxPromptTokens <= 111)
    }

    @Test("a live pass has room to spare for the most words real speech wrote in that much audio")
    func livePassFitsRealSpeech() {
        let fastest: [(seconds: Double, tokens: Int)] = [(0.6, 12), (1.2, 20), (1.8, 26), (2.4, 30), (3.0, 33), (4.8, 50)]
        for pass in fastest {
            let room = WhisperKitDecodeRoom.livePassTokens(seconds: pass.seconds)
            #expect(room >= pass.tokens + 16, "\(pass.seconds) s")
            #expect(!WhisperKitDecodeRoom.livePassRanOut(wordTokens: pass.tokens, seconds: pass.seconds))
        }
        for tenths in 6...280 {
            let seconds = Double(tenths) / 10
            #expect(Double(WhisperKitDecodeRoom.livePassTokens(seconds: seconds)) >= min(223, seconds * 17.4), "\(seconds) s")
        }
    }

    @Test("a pass looping on a long sound in the first second stops long before the decoder's end, and is dropped")
    func loopStopsEarly() {
        let room = WhisperKitDecodeRoom.livePassTokens(seconds: 0.6)
        #expect(room <= 32)
        #expect(WhisperKitDecodeRoom.livePassTokens(seconds: 1.2) <= 48)
        #expect(WhisperKitDecodeRoom.livePassRanOut(wordTokens: room, seconds: 0.6))
        #expect(!WhisperKitDecodeRoom.livePassRanOut(wordTokens: room - 1, seconds: 0.6))
    }

    @Test("a long window keeps the whole decoder, so what stops it is the same as before")
    func longWindowUncapped() {
        #expect(WhisperKitDecodeRoom.livePassTokens(seconds: 28) == WhisperKitDecodeRoom.positions)
        #expect(!WhisperKitDecodeRoom.livePassRanOut(wordTokens: 218, seconds: 28))
    }
}

@Suite("A thank-you on its own needs more than a moment of voice")
struct UnvoicedPhraseTests {
    let filter = WhisperResultFilter()

    @Test("a lone thank-you heard in one voiced chunk is dropped; in two it is shown")
    func loneThanks() {
        #expect(filter.isUnvoicedPhrase("תודה רבה.", voicedChunks: 1))
        #expect(filter.isUnvoicedPhrase("\u{202B}תודה", voicedChunks: 0))
        #expect(!filter.isUnvoicedPhrase("תודה רבה", voicedChunks: 2))
    }

    @Test("a thank-you inside a longer line, or any other short word, is never touched")
    func otherLines() {
        #expect(!filter.isUnvoicedPhrase("תודה רבה, סבתא", voicedChunks: 1))
        #expect(!filter.isUnvoicedPhrase("כן", voicedChunks: 1))
        #expect(!filter.isUnvoicedPhrase("", voicedChunks: 0))
    }

    @Test("without a count (no voice model, or captions stopping) nothing is dropped")
    func unknownCount() {
        #expect(!filter.isUnvoicedPhrase("תודה רבה", voicedChunks: nil))
    }

    @Test("the phrase said twice over is still the phrase")
    func repeated() {
        #expect(filter.isUnvoicedPhrase("תודה תודה", voicedChunks: 1))
    }
}
