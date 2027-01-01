import SwiftUI
import OzenKit

struct KeywordAlertsView: View {
    @Bindable var viewModel: LiveCaptionViewModel
    @State private var newPhrase = ""
    /// A word waiting for "Delete" to be confirmed: losing the one that
    /// buzzes when someone says her name should take a second tap, as
    /// deleting a conversation or a voice does.
    @State private var pendingDelete: KeywordAlert?
    @FocusState private var isEditing: Bool

    static var turnOn: String { tr("הפעלה", "Turn on") }

    static func disabledHint(for phrase: String) -> String {
        tr("״%1״ כבר ברשימה, במצב כבוי. הקישו על ״%2״ כדי להפעיל אותה שוב.", "“%1” is already in the list, turned off. Tap “%2” to turn it back on.", args: ["\(phrase)", "\(turnOn)"])
    }

    var body: some View {
        List {
            Section {
                AlertPhraseEntry(
                    title: tr("מילה או שם, למשל: סבתא", "A word or name, e.g., grandma"), text: $newPhrase,
                    actionTitle: listed?.isEnabled == false ? Self.turnOn : tr("הוספה", "Add"),
                    canAdd: AlertSuggestions.canBeFound(newPhrase) && !typedWordIsOn,
                    focus: $isEditing, add: add
                )
                .announcing(otherLettersNote, whenTurningTrue: HebrewText.isInOtherLetters(newPhrase, captionLanguage: viewModel.settings.languageCode))
                .announcing(noLettersNote ?? "", whenTurningTrue: noLettersNote != nil)
                if let listed {
                    Text(listed.isEnabled ? tr("״%1״ כבר ברשימה.", "“%1” is already in the list.", args: ["\(shown(listed.phrase))"]) : Self.disabledHint(for: shown(listed.phrase)))
                        .font(.subheadline)
                        .foregroundStyle(.readable(.secondary))
                }
                if HebrewText.isInOtherLetters(newPhrase, captionLanguage: viewModel.settings.languageCode) {
                    Text(otherLettersNote)
                        .font(.subheadline)
                        .foregroundStyle(.readable(.secondary))
                }
                if let noLettersNote {
                    Text(noLettersNote)
                        .font(.subheadline)
                        .foregroundStyle(.readable(.secondary))
                }
            } footer: {
                Text(tr("כשמילה מהרשימה נאמרת, הטלפון ירטוט והשורה תסומן כחשובה. גם צורות כמו ״לסבתא״ או ״וסבתא״ נחשבות. כדאי לכתוב מילים בלי ה׳ הידיעה: ״רופא״ ולא ״הרופא״, כדי שגם ״לרופא״ ייחשב.", "When a word from the list is said, the phone will vibrate and the line will be marked as important. Forms like “to grandma” or “and grandma” count too. It’s best to write words without a leading “the”: “doctor” instead of “the doctor”, so “to the doctor” counts too."))
                    .foregroundStyle(.readable(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section(tr("הרשימה", "List")) {
                if viewModel.keywordAlerts.isEmpty {
                    Text(tr("עדיין אין מילים. הוסיפו את השם שלכם, שמות של הנכדים או מילים כמו ״תרופה״.", "No words yet. Add your name, grandchildren’s names, or words like “medicine”."))
                        .foregroundStyle(.readable(.secondary))
                }
                ForEach(viewModel.keywordAlerts) { alert in
                    Toggle(isOn: Binding(
                        get: { alert.isEnabled },
                        set: { viewModel.setKeywordAlert(id: alert.id, enabled: $0) }
                    )) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(shown(alert.phrase))
                                .fontWeight(alert.isEnabled ? .semibold : .regular)
                                .foregroundStyle(.readable(alert.isEnabled ? .primary : .secondary))
                                .fixedSize(horizontal: false, vertical: true)
                            // Added before the screen said so: it has never buzzed.
                            if HebrewText.isInOtherLetters(alert.phrase, captionLanguage: viewModel.settings.languageCode) {
                                Text(otherLettersNote)
                                    .font(.footnote)
                                    .foregroundStyle(.readable(.secondary))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    // A full swipe while scrolling deleted a name for good;
                    // now the swipe only shows the button (as in History).
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            pendingDelete = alert
                        } label: {
                            Text(tr("מחיקה", "Delete"))
                        }
                    }
                }
            }

            let suggestions = unusedSuggestions
            if !suggestions.isEmpty {
                Section(tr("הוספה", "Add")) {
                    ForEach(suggestions, id: \.self) { word in
                        let title = AlertSuggestions.label(for: word, in: viewModel.uiLanguage)
                        Button {
                            viewModel.addKeywordAlert(phrase: word)
                            Announcement.added(title)
                        } label: {
                            Text(title)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(OzenButtonStyle(kind: .row))
                        .accessibilityLabel(tr("הוספה: %1", "Add: %1", args: ["\(title)"]))
                    }
                }
            }

            if !viewModel.keywordHits.isEmpty {
                Section(tr("נשמעו לאחרונה", "Recently heard")) {
                    ForEach(viewModel.keywordHits.suffix(10).reversed()) { hit in
                        RecentKeywordRow(
                            phrase: AlertSuggestions.said(hit.match, in: viewModel.uiLanguage),
                            speaker: viewModel.speakerName(for: hit),
                            time: Date(timeIntervalSince1970: hit.timestamp).formatted(inAppLanguage: .omitted, time: .shortened)
                        )
                    }
                }
            }
        }
        .accessibilityIdentifier("keywordAlertsScreen")
        .navigationTitle(tr("מילים חשובות", "Important words"))
        .confirmationDialog(
            tr("למחוק את ״%1״?", "Delete “%1”?", args: ["\(shown(pendingDelete?.phrase ?? ""))"]),
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button(tr("למחוק", "Delete"), role: .destructive) {
                if let alert = pendingDelete { viewModel.removeKeywordAlert(id: alert.id) }
                pendingDelete = nil
            }
            Button(tr("ביטול", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("הטלפון יפסיק להתריע כשהמילה הזו תיאמר.", "The phone will stop alerting when this word is said."))
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private var listed: KeywordAlert? {
        viewModel.listedKeywordAlert(matching: newPhrase)
    }

    private var typedWordIsOn: Bool {
        listed?.isEnabled == true
    }

    /// Punctuation or symbols alone ("!!") leave nothing to find in a
    /// caption: such a word was listed, never buzzed, and could be listed
    /// twice, since no word on the list matches it either.
    private var noLettersNote: String? {
        AlertSuggestions.noLettersNote(for: newPhrase, in: viewModel.uiLanguage)
    }

    /// Her own Vocabulary words (see VocabularyView) first, since a name
    /// she already typed there to fix the captions is a stronger candidate
    /// than the generic list below it; then the generic list. Each set is
    /// de-duplicated against itself and against words already listed here.
    /// Capped: Vocabulary allows up to 200 words, far more than belongs in
    /// a suggestion row here.
    private var unusedSuggestions: [String] {
        var seen = Set<String>()
        let candidates = (viewModel.vocabulary + AlertSuggestions.offeredWords(spoken: viewModel.settings.spokenLanguage)).filter { word in
            let normalized = HebrewText.normalize(word)
            guard seen.insert(normalized).inserted else { return false }
            return !viewModel.keywordAlerts.contains { HebrewText.normalize($0.phrase) == normalized }
        }
        return Array(candidates.prefix(8))
    }

    private func shown(_ phrase: String) -> String {
        AlertSuggestions.shown(phrase, in: viewModel.uiLanguage)
    }

    private var otherLettersNote: String {
        tr("הכתוביות נכתבות באותיות של שפת הדיבור, ולכן ייתכן שמילה שנכתבה באותיות אחרות לא תימצא אף פעם.", "Captions are written in the letters of the spoken language, so a word written in other letters may never be found.")
    }

    private func add() {
        guard !typedWordIsOn else { return }
        guard AlertSuggestions.canBeFound(newPhrase) else {
            isEditing = true
            return
        }
        let phrase = newPhrase.trimmingCharacters(in: .whitespacesAndNewlines)
        viewModel.addKeywordAlert(phrase: newPhrase)
        newPhrase = ""
        isEditing = true
        // The word lands in the list further down, out of VoiceOver's
        // reach from the text field; say that it went in.
        if !phrase.isEmpty { Announcement.added(shown(phrase)) }
    }
}

struct RecentKeywordRow: View {
    let phrase: String
    let speaker: String?
    let time: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                words.fixedSize()
                Spacer(minLength: 0)
                timestamp.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                words
                timestamp
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(phrase).fontWeight(.medium)
            if let speaker {
                Text(speaker)
                    .font(.subheadline)
                    .foregroundStyle(.readable(.secondary))
            }
        }
    }

    private var timestamp: some View {
        Text(time)
            .font(.subheadline)
            .monospacedDigit()
            .foregroundStyle(.readable(.secondary))
    }
}
