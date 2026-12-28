import SwiftUI
import OzenKit

struct WordFixesSection: View {
    @Bindable var viewModel: LiveCaptionViewModel
    let headerFocus: AccessibilityFocusState<Bool>.Binding
    @State private var heard = ""
    @State private var written = ""
    @FocusState private var focus: WordFixField.Kind?
    @Environment(\.editMode) private var editMode

    var body: some View {
        let refusal = FixWordForm.refusal(WordFix(heard: heard, written: written), to: viewModel.wordFixes)
        let refusalNote = WordFixes.refusalNote(refusal)
        Section {
            WordFixField(title: tr("מה שנשמע", "Heard"), text: $heard, kind: .heard, focus: $focus)
            WordFixField(title: tr("מה שייכתב", "Written"), text: $written, kind: .written, focus: $focus)
            if let refusalNote {
                WordFixWarning(note: refusalNote)
            }
            Button {
                viewModel.addWordFix(WordFix(heard: heard, written: written))
                heard = ""
                written = ""
                focus = nil
                Announcement.post(tr("התיקון נוסף", "Fix added"))
            } label: {
                Label(tr("הוספת תיקון", "Add fix"), systemImage: "plus.circle.fill")
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .disabled(refusal != nil)
            .accessibilityHint(refusalNote ?? "")
            ForEach(viewModel.wordFixes, id: \.self) { fix in
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        Text(fix.heard).foregroundStyle(.readable(.secondary))
                        Image(systemName: "arrow.forward").foregroundStyle(.readable(.secondary))
                        Text(fix.written).fontWeight(.semibold)
                    }
                    .fixedSize()
                    VStack(alignment: .leading, spacing: 6) {
                        Text(fix.heard).foregroundStyle(.readable(.secondary))
                        Image(systemName: "arrow.down")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.readable(.secondary))
                        Text(fix.written).fontWeight(.semibold)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .font(.body)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(WordFixes.spokenLabel(fix, in: Localization.language))
                .accessibilityAction(named: tr("מחיקת התיקון %1", "Delete the fix %1", args: ["\(WordFixes.spokenLabel(fix, in: Localization.language))"])) {
                    if let index = viewModel.wordFixes.firstIndex(of: fix) {
                        viewModel.removeWordFixes(at: IndexSet(integer: index))
                    }
                }
            }
            .onDelete { viewModel.removeWordFixes(at: $0) }
        } header: {
            VocabularySectionHeader(title: tr("תיקוני מילים", "Word fixes"), count: viewModel.wordFixes.count, limit: WordFixes.maximumFixes)
                .accessibilityFocused(headerFocus)
        } footer: {
            Text(tr("מילה שזוהתה לא נכון תיכתב תמיד כפי שתכתבו כאן.", "A word heard wrongly is always written the way you set here."))
                .foregroundStyle(.readable(.secondary))
                .fixedSize(horizontal: false, vertical: true)
        }
        .announcingEachChange(of: refusalNote)
        .onChange(of: editMode?.wrappedValue.isEditing) { focus = nil }
    }
}
