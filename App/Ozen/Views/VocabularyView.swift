import SwiftUI
import OzenKit

struct VocabularyView: View {
    private enum Destination: Hashable { case fixes }

    @Bindable var viewModel: LiveCaptionViewModel
    @State private var newTerm = ""
    @FocusState private var editing: Bool
    @AccessibilityFocusState private var fixesFocused: Bool
    @State private var editMode = EditMode.inactive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            entries(proxy)
        }
    }

    private func entries(_ proxy: ScrollViewProxy) -> some View {
        let note = entryNote
        let term = termToAdd
        return List {
            Section {
                nameEntry(term: term, note: note)
                if let note {
                    Label(note, systemImage: "info.circle")
                        .font(.subheadline)
                        .foregroundStyle(.readable(.secondary))
                        .fixedSize(horizontal: false, vertical: true)
                } else if let term, newTerm.trimmingCharacters(in: .whitespacesAndNewlines).count > VocabularyHints.maximumTermLength {
                    WordFixPreview(text: term, languageCode: viewModel.settings.languageCode)
                }
            } footer: {
                Text(tr("שמות של בני משפחה, שכנים ורופאים, שמות של תרופות ומקומות — כל מילה שהכתוביות מתקשות בה. המילים הראשונות ברשימה הן החשובות ביותר.", "Names of family members, neighbors, doctors, medicines, places — any word the captions struggle with. The first ones on the list matter most."))
                    .foregroundStyle(.readable(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
            }

            listActions(proxy)

            Section {
                if viewModel.vocabulary.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(tr("עדיין אין שמות", "No names yet"), systemImage: "character.book.closed")
                            .font(.headline)
                        Text(tr("הוסיפו את השמות שנאמרים הכי הרבה בבית.", "Add the names said most often at home."))
                            .font(.subheadline)
                            .foregroundStyle(.readable(.secondary))
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                } else {
                    ForEach(viewModel.vocabulary, id: \.self) { term in
                        Text(term)
                            .font(.title3)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .onDelete { offsets in
                        viewModel.removeVocabulary(at: offsets)
                    }
                    .onMove { from, to in
                        viewModel.moveVocabulary(from: from, to: to)
                    }
                }
            } header: {
                VocabularySectionHeader(title: tr("הרשימה", "List"), count: viewModel.vocabulary.count, limit: VocabularyHints.maximumTerms)
            } footer: {
                Text(tr("השינויים חלים מהמשפט הבא, בלי צורך להפעיל מחדש.", "Changes take effect from the next sentence, without restarting."))
                    .foregroundStyle(.readable(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
            }

            WordFixesSection(viewModel: viewModel, headerFocus: $fixesFocused)
                .id(Destination.fixes)
        }
        .scrollDismissesKeyboard(.interactively)
        .announcingEachChange(of: note)
        .environment(\.editMode, $editMode)
        .accessibilityIdentifier("vocabularyScreen")
        .navigationTitle(tr("שמות ומילים", "Names and words"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(editMode.isEditing ? tr("סיום", "Done") : tr("עריכה", "Edit")) {
                    editing = false
                    withAnimation(reduceMotion ? nil : .default) { editMode = editMode.isEditing ? .inactive : .active }
                }
                .disabled(!editMode.isEditing && viewModel.vocabulary.isEmpty && viewModel.wordFixes.isEmpty)
            }
        }
        .onAppear { editing = viewModel.vocabulary.isEmpty }
    }

    private func nameEntry(term: String?, note: String?) -> some View {
        let title = tr("שם או מילה", "Name or word")
        return WordEntryBox(title: title, focused: editing) {
            TextField("", text: $newTerm)
                .accessibilityLabel(title)
                .focused($editing)
                .submitLabel(.done)
                .onSubmit(add)
                .autocorrectionDisabled()
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
                .onTapGesture { editing = true }
            Button(action: add) {
                Image(systemName: "plus.circle.fill")
                    .font(.title2)
                    .frame(minWidth: 48, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(note != nil || term == nil)
            .accessibilityLabel(tr("הוספה", "Add"))
            .accessibilityHint(note ?? "")
        }
    }

    @ViewBuilder
    private func listActions(_ proxy: ScrollViewProxy) -> some View {
        let missing = speakerNamesMissing
        let longList = viewModel.vocabulary.count >= 8
        if missing || longList {
            Section {
                if missing {
                    Button {
                        viewModel.addSpeakerNamesToVocabulary()
                    } label: {
                        Label(tr("הוספת שמות הדוברים השמורים", "Add the saved speaker names"), systemImage: "person.2.badge.plus")
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: 48)
                    }
                }
                if longList {
                    Button {
                        editing = false
                        withAnimation(reduceMotion ? nil : .default, completionCriteria: .removed) {
                            proxy.scrollTo(Destination.fixes, anchor: .top)
                        } completion: {
                            fixesFocused = true
                        }
                    } label: {
                        Label(tr("תיקוני מילים", "Word fixes"), systemImage: "arrow.down.to.line")
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: 48)
                    }
                }
            }
        }
    }

    private var speakerNamesMissing: Bool {
        let vocabulary = viewModel.vocabulary
        let names = viewModel.settings.speakerProfiles.map(\.name)
        guard !names.isEmpty else { return false }
        return VocabularyHints.normalized(vocabulary + names) != vocabulary
    }

    private var termToAdd: String? {
        VocabularyHints.normalized([newTerm]).first
    }

    private var entryNote: String? {
        if let listed = VocabularyHints.listedEntry(matching: newTerm, in: viewModel.vocabulary) {
            return tr("״%1״ כבר ברשימה.", "“%1” is already in the list.", args: ["\(listed)"])
        }
        if viewModel.vocabulary.count >= VocabularyHints.maximumTerms {
            return tr("הרשימה מלאה. מחקו מילה כדי להוסיף אחרת.", "The list is full. Delete a word to add another.")
        }
        return nil
    }

    private func add() {
        guard entryNote == nil, let termToAdd else { return }
        viewModel.addVocabularyTerm(newTerm)
        Announcement.added(termToAdd)
        newTerm = ""
    }
}

struct VocabularySectionHeader: View {
    let title: String
    let count: Int
    let limit: Int

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title).fixedSize()
                Spacer(minLength: 0)
                tally.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                tally
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .textCase(nil)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var tally: some View {
        Text("\(count) / \(limit)")
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.readable(.secondary))
            .environment(\.layoutDirection, .leftToRight)
    }
}
