import SwiftUI
import OzenKit

struct WordFixesSection: View {
    @Bindable var viewModel: LiveCaptionViewModel
    @State private var heard = ""
    @State private var written = ""
    @FocusState private var focus: WordFixField.Kind?

    private var refusal: WordFixes.Refusal? {
        FixWordForm.refusal(WordFix(heard: heard, written: written), to: viewModel.wordFixes)
    }

    private var canAdd: Bool { refusal == nil }

    private var refusalNote: String? { WordFixes.refusalNote(refusal) }

    var body: some View {
        Section {
            ForEach(viewModel.wordFixes, id: \.self) { fix in
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        Text(fix.heard)
                        Image(systemName: "arrow.forward").foregroundStyle(.readable(.secondary))
                        Text(fix.written).fontWeight(.semibold)
                    }
                    .fixedSize()
                    VStack(alignment: .leading, spacing: 6) {
                        Text(fix.heard)
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "arrow.down").foregroundStyle(.readable(.secondary))
                            Text(fix.written).fontWeight(.semibold)
                        }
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
            WordFixField(title: tr("מה שנשמע", "Heard"), text: $heard, kind: .heard, focus: $focus)
            WordFixField(title: tr("מה שייכתב", "Written"), text: $written, kind: .written, focus: $focus)
            Button {
                viewModel.addWordFix(WordFix(heard: heard, written: written))
                heard = ""
                written = ""
                focus = nil
                Announcement.post(tr("התיקון נוסף", "Fix added"))
            } label: {
                Text(tr("הוספת תיקון", "Add fix"))
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .disabled(!canAdd)
            .accessibilityHint(refusalNote ?? "")
            if let refusalNote {
                Text(refusalNote)
                    .font(.subheadline)
                    .foregroundStyle(.readable(.secondary))
            }
        } header: {
            HStack {
                Text(tr("תיקוני מילים", "Word fixes"))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Text("\(viewModel.wordFixes.count) / \(WordFixes.maximumFixes)")
                    .monospacedDigit()
            }
        } footer: {
            Text(tr("מילה שזוהתה לא נכון תיכתב תמיד כפי שתכתבו כאן.", "A word heard wrongly is always written the way you set here."))
        }
        .announcingEachChange(of: refusalNote)
    }
}
