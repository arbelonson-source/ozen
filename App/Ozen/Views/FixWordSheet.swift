import SwiftUI
import OzenKit

// Leave the caption above the sheet when both fields and the switch fit.
// On a short phone, offer only the full-height sheet.
private nonisolated struct WordFixDetent: CustomPresentationDetent {
    static func height(in context: Context) -> CGFloat? {
        let height = context.maxDetentValue * 0.7
        return height >= 560 ? height : nil
    }
}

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
    @State private var revealedPreview = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass

    /// As on Android: a comma or full stop after a word stays off its tile,
    /// and a name's ending geresh stays on it and in what Save keeps.
    private var words: [String] { WordFixes.wordsOf(text) }
    private var fix: WordFix { WordFix(heard: heard, written: written) }

    private func correctionForm(_ feedback: WordFixFeedback, keeps: Bool) -> some View {
        ScrollViewReader { proxy in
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
                        .id(WordFixField.Kind.written)
                    correctionStatus(feedback)
                }
                Section {
                    Toggle(isOn: Binding(get: { keeps }, set: { always = $0 })) {
                        Text(tr("תיקון בכל פעם", "Fix it every time"))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(minHeight: 48)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    .disabled(feedback.keepNote != nil)
                    .accessibilityHint(feedback.keepNote ?? "")
                    if let keepNote = feedback.keepNote {
                        Text(keepNote)
                            .font(.subheadline)
                            .foregroundStyle(.readable(.secondary))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: focus) { _, field in
                if field != .written { revealedPreview = false }
            }
            .onChange(of: focus == .written && feedback.preview != nil && refused == nil) { _, ready in
                guard ready, !revealedPreview else { return }
                guard heightClass != .compact || !typeSize.isAccessibilitySize else { return }
                revealedPreview = true
                proxy.scrollTo(WordFixField.Kind.written, anchor: .top)
            }
        }
    }

    var body: some View {
        let feedback = WordFixFeedback(line: text, fix: fix, fixes: fixes)
        let keeps = always && feedback.keepNote == nil
        NavigationStack {
            correctionForm(feedback, keeps: keeps)
                .keepsTyping($heard, in: "fixWord heard \(text)")
                .keepsTyping($written, in: "fixWord written \(text)")
                .navigationTitle(tr("תיקון מילה", "Fix a word"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(tr("שמירה", "Save")) {
                            let result = onSave(feedback.fix, keeps)
                            if let note = result.note {
                                focus = nil
                                refused = result
                                Announcement.post(note)
                            } else {
                                Announcement.post(tr("השורה תוקנה", "Line fixed"))
                                dismiss()
                            }
                        }
                        .disabled(!feedback.canSave)
                        .accessibilityHint(feedback.problem ?? feedback.prompt ?? "")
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
        .onChange(of: fix) { refused = nil }
        .announcingEachChange(of: feedback.problem ?? feedback.prompt)
        .announcingEachChange(of: feedback.keepNote)
        .presentationDetents(typeSize >= .xxLarge ? [.large] : [.custom(WordFixDetent.self), .large])
    }

    @ViewBuilder
    private func correctionStatus(_ feedback: WordFixFeedback) -> some View {
        if let note = refused?.note {
            WordFixWarning(note: note)
                .accessibilityIdentifier("fixWordNotSaved")
        } else if let preview = feedback.preview {
            WordFixPreview(text: preview, languageCode: languageCode)
        } else if let problem = feedback.problem {
            WordFixWarning(note: problem)
        } else if let prompt = feedback.prompt {
            Text(prompt)
                .font(.subheadline)
                .foregroundStyle(.readable(.secondary))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func pickedText(_ range: ClosedRange<Int>) -> String {
        FixWordForm.pickedText(range, words: words)
    }

    static func wordHint(index: Int, picked: ClosedRange<Int>?, in language: UILanguage = Localization.language) -> String {
        guard let picked, picked.contains(index) else { return tr("סימון המילה לתיקון", "Marks the word to fix", in: language) }
        if picked.lowerBound < index, index < picked.upperBound {
            return tr("ביטול הסימון מהמילה הזו ואילך", "Remove marks from this word onward", in: language)
        }
        return tr("ביטול הסימון", "Remove mark", in: language)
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
                        RoundedRectangle(cornerRadius: 12).strokeBorder(.readable(.blue), lineWidth: 3)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(CaptionSpeechText.label(before: "", caption: word, languageCode: languageCode)))
        .accessibilityHint(Self.wordHint(index: index, picked: picked))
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

struct WordFixFeedback {
    let fix: WordFix
    let canSave: Bool
    let preview: String?
    let keepNote: String?
    let problem: String?
    let prompt: String?

    init(line: String, fix input: WordFix, fixes: [WordFix]) {
        let fix = WordFix(heard: FixWordForm.cleaned(input.heard), written: input.written.trimmingCharacters(in: .whitespacesAndNewlines))
        self.fix = fix
        canSave = FixWordForm.changes(line: line, heard: fix.heard, written: fix.written)
        if canSave {
            let corrected = WordFixes.apply([fix], to: line)
            preview = corrected == line ? nil : corrected
            keepNote = WordFixes.refusalNote(FixWordForm.keepRefusal(line: line, heard: fix.heard, written: fix.written, to: fixes))
            problem = nil
            prompt = nil
            return
        }

        preview = nil
        keepNote = nil
        let note = FixWordForm.note(line: line, heard: fix.heard, written: fix.written)
        // An empty replacement masks a malformed phrase as a missing field.
        // Probe the heard words as FixWordForm.note does, only for feedback.
        let probe = fix.written.isEmpty ? WordFix(heard: fix.heard, written: "_") : fix
        let refusal = FixWordForm.refusal(probe, to: [])
        let tooLong = [fix.heard, fix.written].contains {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).count > WordFixes.maximumLength
        }
        if tooLong {
            problem = WordFixes.refusalNote(.tooLong)
        } else if refusal == .heardWords {
            problem = WordFixes.refusalNote(.heardWords)
        } else if note == .notInLine {
            problem = tr("המילה הזו לא מופיעה בשורה", "This word is not in the line")
        } else {
            problem = WordFixes.refusalNote(refusal)
        }
        prompt = note == .nowWrite ? tr("עכשיו כתבו איך זה צריך להיכתב", "Now type how it should be written") : nil
    }
}

struct WordFixPreview: View {
    let text: String
    let languageCode: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(tr("מה שייכתב", "Written"), systemImage: "captions.bubble")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.readable(.secondary))
            Text(CaptionSpeechText.preview(text, languageCode: languageCode))
                .font(.body.weight(.medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, CaptionLayout.readsRightToLeft(text, languageCode: languageCode) ? .rightToLeft : .leftToRight)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

struct WordFixWarning: View {
    let note: String

    var body: some View {
        Label(note, systemImage: "exclamationmark.circle")
            .font(.subheadline)
            .foregroundStyle(.readable(.red))
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct WordFixField: View {
    enum Kind: Hashable { case heard, written }

    let title: String
    @Binding var text: String
    let kind: Kind
    let focus: FocusState<Kind?>.Binding

    var body: some View {
        WordEntryBox(title: title, focused: focus.wrappedValue == kind) {
            TextField("", text: $text)
                .accessibilityLabel(title)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused(focus, equals: kind)
                .submitLabel(kind == .heard ? .next : .done)
                .onSubmit { focus.wrappedValue = kind == .heard ? .written : nil }
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 48)
            if !text.isEmpty && focus.wrappedValue == kind {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.readable(.secondary))
                        .frame(minWidth: 48, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(tr("ניקוי", "Clear"))
                .accessibilityValue(title)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = kind }
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
    }
}

struct WordEntryBox<Content: View>: View {
    let title: String
    let focused: Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            HStack(spacing: 0) {
                content
            }
            .textFieldStyle(.plain)
            .font(.body)
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .frame(minHeight: 48)
            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(.readable(focused ? .blue : Color(.separator)), lineWidth: focused ? 2 : 1)
                    .allowsHitTesting(false)
            }
        }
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
