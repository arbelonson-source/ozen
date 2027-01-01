import SwiftUI
import OzenKit

/// Keep the example visible while typing. A single-line placeholder clips
/// long translations, especially beside the action in a narrow list row.
struct AlertPhraseEntry: View {
    let title: String
    @Binding var text: String
    let actionTitle: String
    let canAdd: Bool
    var focus: FocusState<Bool>.Binding? = nil
    let add: () -> Void
    @FocusState private var fieldFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var stacked: Bool { dynamicTypeSize >= .xLarge }

    private var layout: AnyLayout {
        stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .onTapGesture { (focus ?? $fieldFocused).wrappedValue = true }
                .accessibilityHidden(true)
            layout {
                TextField("", text: $text)
                    .autocorrectionDisabled()
                    .accessibilityLabel(title)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .focused(focus ?? $fieldFocused)
                    .submitLabel(.done)
                    .onSubmit(add)
                Button(action: add) {
                    Text(actionTitle)
                        .labelStyle(ListActionLabel())
                        .lineLimit(nil)
                        .fixedSize(horizontal: !stacked, vertical: true)
                        .frame(maxWidth: stacked ? .infinity : nil)
                }
                .buttonStyle(OzenButtonStyle(kind: .main))
                .controlSize(.large)
                .disabled(!canAdd)
            }
        }
    }
}

struct NameAlertForm: View {
    let viewModel: LiveCaptionViewModel
    @State private var nameDraft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            AlertPhraseEntry(
                title: tr("השם שלכם", "Your name"), text: $nameDraft,
                actionTitle: tr("הוספה", "Add"), canAdd: AlertSuggestions.canBeFound(nameDraft),
                add: { addName() }
            )
            .announcing(otherLettersNote, whenTurningTrue: HebrewText.isInOtherLetters(nameDraft, captionLanguage: viewModel.settings.languageCode))
            .announcing(severalWordsNote ?? "", whenTurningTrue: severalWordsNote != nil)
            .announcing(noLettersNote ?? "", whenTurningTrue: noLettersNote != nil)
            if HebrewText.isInOtherLetters(nameDraft, captionLanguage: viewModel.settings.languageCode) || viewModel.settings.keywordAlerts.contains(where: { $0.isEnabled && HebrewText.isInOtherLetters($0.phrase, captionLanguage: viewModel.settings.languageCode) }) {
                guidance(otherLettersNote)
            }
            if let severalWordsNote {
                guidance(severalWordsNote)
            }
            if let noLettersNote {
                guidance(noLettersNote)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { suggestions }
                    .fixedSize()
                VStack(spacing: 10) { suggestions }
            }
            if let addedText = AlertSuggestions.vibrationNote(for: viewModel.settings.keywordAlerts, in: viewModel.uiLanguage, captionLanguage: viewModel.settings.languageCode) {
                Text(addedText)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // A name typed and then "Next" or "Done" instead of "Add" was
        // dropped, and the name alert never came.
        .onDisappear { addName(announcing: false) }
    }

    private var severalWordsNote: String? {
        AlertSuggestions.severalWordsNote(for: nameDraft, in: viewModel.uiLanguage)
    }

    private var noLettersNote: String? {
        AlertSuggestions.noLettersNote(for: nameDraft, in: viewModel.uiLanguage)
    }

    private var otherLettersNote: String {
        tr("הכתוביות נכתבות באותיות של שפת הדיבור, ולכן ייתכן שמילה שנכתבה באותיות אחרות לא תימצא אף פעם.", "Captions are written in the letters of the spoken language, so a word written in other letters may never be found.")
    }

    private func guidance(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.readable(.secondary))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var suggestions: some View {
        ForEach(AlertSuggestions.offeredNames(spoken: viewModel.settings.spokenLanguage), id: \.self) { word in
            suggestionButton(word)
        }
    }

    private func suggestionButton(_ word: String) -> some View {
        let added = viewModel.settings.keywordAlerts.contains {
            $0.isEnabled && HebrewText.normalize($0.phrase) == HebrewText.normalize(word)
        }
        return Button {
            viewModel.addKeywordAlert(phrase: word)
            Announcement.added(AlertSuggestions.label(for: word, in: viewModel.uiLanguage))
        } label: {
            Text(AlertSuggestions.label(for: word, in: viewModel.uiLanguage) + (added ? " · " + tr("נבחר", "Selected") : ""))
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(OzenButtonStyle(kind: .grey))
        .controlSize(.large)
        .disabled(added)
        .accessibilityAddTraits(added ? .isSelected : [])
    }

    /// Said aloud only when the person added it here: on the way out of the
    /// page, the next page is what VoiceOver should be reading.
    private func addName(announcing: Bool = true) {
        let name = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard AlertSuggestions.canBeFound(name) else { return }
        let wasOn = viewModel.listedKeywordAlert(matching: name)?.isEnabled == true
        viewModel.addKeywordAlert(phrase: name)
        // A name the engine has never heard is spelled some other way, and
        // then never matches; on the names list, every engine expects it.
        viewModel.addVocabularyTerm(name)
        nameDraft = ""
        if announcing, !wasOn { Announcement.added(name) }
    }
}

/// The caption screen's offer, as a sheet: the form, and a way out.
struct NameAlertSheet: View {
    let viewModel: LiveCaptionViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(tr("כשמישהו אומר את השם שלכם, הטלפון רוטט והשורה מסומנת, גם כשלא מסתכלים על המסך.", "When someone says your name, the phone vibrates and the line is marked, even when you’re not looking at the screen."))
                    NameAlertForm(viewModel: viewModel)
                    Text(tr("אפשר להוסיף עוד מילים או למחוק מילים בהגדרות ← התראות ← מילים חשובות.", "You can add more words, or delete them, in Settings → Alerts → Important words."))
                        .font(.footnote)
                        .foregroundStyle(.readable(.secondary))
                }
                .font(.title3)
                .padding(24)
            }
            .navigationTitle(tr("כשקוראים לכם", "When your name is called"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("סיום", "Done")) { dismiss() }
                        .buttonStyle(OzenButtonStyle(kind: .toolbar))
                        .fixedSize()
                }
            }
        }
    }
}
