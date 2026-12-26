import SwiftUI
import OzenKit

struct FixWordSheet: View {
    let text: String
    let languageCode: String
    /// The saved word fixes, so Fix it every time can tell when the list
    /// has no room left, as the Words screen does.
    let fixes: [WordFix]
    /// Returns what became of the fix.
    let onSave: (WordFix, Bool) -> WordFixResult
    @State private var picked: ClosedRange<Int>?
    @State private var heard = ""
    @State private var written = ""
    @State private var always = false
    /// Save closed the sheet whether or not the line changed, so a fix that
    /// never landed looked done. The sheet now stays open and says why
    /// (`WordFixResult.note`), on the caption screen and in History alike,
    /// as on Android: the line is gone from the captions, is being heard
    /// again, or no longer has the word because its words changed since the
    /// sheet opened. Before, the caption screen said the line had left the
    /// screen while it was still there, and History said to try again when
    /// trying again could not help. Trying again helps only when History
    /// couldn't read the conversation just now, and that note says so.
    @State private var refused: WordFixResult?
    /// Picking a word moves typing to the replacement, which may be
    /// below the visible part of the form at large text sizes.
    @FocusState private var focus: WordFixField.Kind?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    /// As on Android: a comma or full stop after a word stays off its tile,
    /// and a name's ending geresh stays on it and in what Save keeps.
    private var words: [String] { WordFixes.wordsOf(text) }
    private var fix: WordFix { WordFix(heard: heard, written: written) }
    /// Saving needs a fix that changes this line: a typed word the line
    /// doesn't have changed nothing, yet Save closed the sheet as if it had
    /// worked and the word still went into the list. As on Android.
    private var canSave: Bool { FixWordForm.changes(line: text, heard: heard, written: written) }
    private var note: FixWordForm.Note? { FixWordForm.note(line: text, heard: heard, written: written) }
    private var lengthNote: String? {
        let tooLong = [heard, written].contains {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).count > WordFixes.maximumLength
        }
        return tooLong ? WordFixes.refusalNote(.tooLong) : nil
    }
    /// With the list full, a new fix kept for next time pushed another one
    /// off the end without a word. The toggle now stays off and says why,
    /// and Save still fixes this line.
    private var keepNote: String? { WordFixes.refusalNote(FixWordForm.keepRefusal(line: text, heard: heard, written: written, to: fixes)) }
    private var keeps: Bool { always && keepNote == nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    FixWordFlow {
                        ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                            wordButton(index, word)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection, CaptionLayout.readsRightToLeft(text, languageCode: languageCode) ? .rightToLeft : .leftToRight)
                } header: {
                    Text(tr("הקישו על המילים שנכתבו לא נכון", "Tap the words that came out wrong"))
                        .textCase(nil)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Section {
                    WordFixField(title: tr("או הקלידו את המילה השגויה", "Or type the wrong word"), text: $heard, kind: .heard, focus: $focus)
                    WordFixField(title: tr("איך זה צריך להיכתב", "How it should be written"), text: $written, kind: .written, focus: $focus)
                    if let note {
                        Text(noteText(note))
                            .font(.subheadline)
                            .foregroundStyle(ReadableColor(color: note == .notInLine ? .red : .secondary))
                    }
                    if let lengthNote {
                        Text(lengthNote)
                            .font(.subheadline)
                            .foregroundStyle(.readable(.red))
                    }
                    if let note = refused?.note {
                        Text(note)
                            .foregroundStyle(.readable(.red))
                            .accessibilityIdentifier("fixWordNotSaved")
                    }
                }
                Section {
                    Toggle(tr("תיקון בכל פעם", "Fix it every time"), isOn: Binding(get: { keeps }, set: { always = $0 }))
                        .disabled(keepNote != nil)
                        .accessibilityHint(keepNote ?? "")
                    if let keepNote {
                        Text(keepNote)
                            .font(.subheadline)
                            .foregroundStyle(ReadableColor(color: .secondary))
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(tr("תיקון מילה", "Fix a word"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("שמירה", "Save")) {
                        let result = onSave(fix, keeps)
                        if let note = result.note {
                            focus = nil
                            refused = result
                            Announcement.post(note)
                        } else {
                            Announcement.post(tr("השורה תוקנה", "Line fixed"))
                            dismiss()
                        }
                    }
                    .disabled(!canSave)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("ביטול", "Cancel")) { dismiss() }
                }
            }
        }
        // Typed text that no longer matches the picked words takes over,
        // so no word still reads as selected while another is fixed.
        .onChange(of: heard) { _, typed in
            if let picked, typed != pickedText(picked) { self.picked = nil }
        }
        // VoiceOver heard neither why Save stayed grey nor that a typed
        // word isn't in the line; Android's note is a live region.
        .onChange(of: note) { _, note in
            if let note { Announcement.post(noteText(note)) }
        }
        .announcingEachChange(of: lengthNote)
        .announcingEachChange(of: keepNote)
        // Half the screen left Fix it every time below the edge of an
        // iPhone SE; seven tenths still shows the caption above the sheet.
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.fraction(0.7), .large])
    }

    private func noteText(_ note: FixWordForm.Note) -> String {
        note == .notInLine
            ? tr("המילה הזו לא מופיעה בשורה", "This word is not in the line")
            : tr("עכשיו כתבו איך זה צריך להיכתב", "Now type how it should be written")
    }

    private func pickedText(_ range: ClosedRange<Int>) -> String {
        FixWordForm.pickedText(range, words: words)
    }

    private func wordButton(_ index: Int, _ word: String) -> some View {
        let selected = picked?.contains(index) == true
        return Button { tap(index) } label: {
            Text(word)
                .font(.body.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                // 44 points is the smallest target a shaky finger hits
                // reliably; the padding alone left about 34. iOS 26 draws
                // the sheet at its seven-tenths height floating inside the
                // screen's edges, scaled to 96%: a 44-point word came out
                // 42.25 points under the finger. At 48, as Android's words
                // to tap, it stays above 44 on every iPhone.
                .frame(minWidth: 48, minHeight: 48)
                .background(selected ? Color.accentColor.opacity(0.18) : Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                // The tint alone was hard to see with low vision or in a
                // bright room.
                .overlay {
                    if selected {
                        RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 3)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(CaptionSpeechText.label(before: "", caption: word, languageCode: languageCode)))
        .accessibilityHint(tr("סימון המילה לתיקון", "Marks the word to fix"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// As on Android: a picked word tapped again is let go (the end of a
    /// run, or the only word), so a neighbour joined by a near-miss can be
    /// taken off again; before, a pick could only grow or move.
    private func tap(_ index: Int) {
        picked = FixWordForm.tapped(picked, index: index, line: text)
        if let picked {
            heard = pickedText(picked)
            if written.isEmpty { focus = .written }
        } else {
            heard = ""
        }
    }
}

struct WordFixField: View {
    enum Kind: Hashable { case heard, written }

    let title: String
    @Binding var text: String
    let kind: Kind
    let focus: FocusState<Kind?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            TextField("", text: $text)
                .accessibilityLabel(title)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused(focus, equals: kind)
                .submitLabel(kind == .heard ? .next : .done)
                .onSubmit { focus.wrappedValue = kind == .heard ? .written : nil }
        }
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = kind }
    }
}

private struct FixWordFlow: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? 300, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let laid = arrange(bounds.width, subviews)
        for (subview, point) in zip(subviews, laid.points) {
            let size = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            subview.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
        }
    }

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            size.width = min(size.width, width)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + 8
                rowHeight = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width
            widest = max(widest, x)
            x += 8
            rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: widest, height: y + rowHeight), points)
    }
}
