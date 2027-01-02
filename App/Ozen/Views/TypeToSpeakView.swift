import SwiftUI
import OzenKit
import OzenPlatform

private enum ReplyField: Hashable { case draft, newPhrase }

/// The other direction of the conversation: the reader types a reply (or
/// taps one they use all the time) and the phone says it. Captions pause
/// while the phone talks so it doesn't caption itself.
struct TypeToSpeakView: View {
    private static let actionRadius: CGFloat = 14
    @Bindable var viewModel: LiveCaptionViewModel
    /// Kept on the view model, not here: a swipe down, "Close", or a
    /// Shortcut opening the big-letters pad threw away a reply they had
    /// typed but not yet said.
    private var text: String { viewModel.typeToSpeakDraft }
    /// Keep the last spoken draft available even while typing the next one.
    @State private var lastTyped: String?
    @State private var replayShown = false
    @State private var editingPhrases = false
    @State private var showingBigText = false
    /// Read once a second while the screen is open: phrases are said on
    /// the media volume, which a deaf person's phone often keeps at zero,
    /// and Play then looks exactly as if it had worked.
    @State private var mediaVolume: Float?
    private var silentNotice: String? { mediaVolume.flatMap { SpeakingVolume.notice(outputVolume: $0) } }
    /// Where replies would come out, read once a second like the volume: a
    /// headset or hearing aid takes them, and the person across the table
    /// hears nothing.
    @State private var outputs: [SpeakingOutput] = []
    @State private var speakerPending = false
    private var routeNotice: String? { SpeakingRoute.notice(outputs: outputs) }
    @FocusState private var focus: ReplyField?
    @State private var focusOnAppearance: ReplyField? = .draft
    @State private var keyboardVisible = false
    /// The reply without the new line that the Send key made of itself.
    @State private var beforeSend: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        NavigationStack {
            List {
                Section {
                    // Keep the action row independent of list height rounding
                    // when Replay or a route notice appears below it.
                    VStack(alignment: .leading, spacing: 12) {
                        draftField
                        replyActions
                    }
                    .padding(.vertical, 12)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)

                    VStack(spacing: 0) {
                        composerDetails
                            .padding(.bottom, 12)

                        // On this leaf view, not the VStack that wraps the
                        // composer: putting it there made the VStack swallow
                        // the accessibility identifier of everything nested
                        // inside it, including "bigTextButton" -- XCUITest
                        // could no longer find it at all, even though it
                        // rendered fine.
                        Divider()
                            .accessibilityIdentifier("typeToSpeakScreen")
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .environment(\.defaultMinListRowHeight, 0)
                }

                Section {
                    if editingPhrases {
                        QuickPhrasesEditor(viewModel: viewModel, focus: $focus)
                    } else {
                        quickPhrases
                    }
                } header: {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            phrasesTitle
                            Spacer(minLength: 12)
                            editButton
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            phrasesTitle
                            editButton
                        }
                    }
                    .textCase(nil)
                }
            }
            // Without edit mode the editor's rows had no delete or move
            // handles: reordering needed a hidden long-press drag, and
            // VoiceOver offered no way to move a phrase at all.
            .environment(\.editMode, .constant(editingPhrases ? .active : .inactive))
            // At the largest text sizes the composer fills the sheet, so
            // the whole sheet scrolls, and dragging it down puts the
            // keyboard away.
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(tr("להגיד משהו", "Say something"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { replyToolbar }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                keyboardVisible = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardVisible = false
            }
            .onAppear {
                focus = focusOnAppearance
                focusOnAppearance = nil
            }
            .onDisappear {
                if !showingBigText { viewModel.forgetRemovedQuickPhrases() }
            }
            // Left to the big-letters view while it is up, so the warning
            // isn't announced twice.
            .watchingMediaVolume(while: !showingBigText) { mediaVolume = $0 }
            .announcing(silentNotice ?? "", whenTurningTrue: silentNotice != nil)
            .watchingSpeakingRoute(while: !showingBigText) {
                outputs = $0
                speakerPending = SpeakingOutputRoute.pendingChoice
            }
            .onChange(of: routeNotice) { _, notice in
                if let notice, !showingBigText { Announcement.post(notice) }
            }
        }
        .presentationBackground(Color(uiColor: .systemGroupedBackground))
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .fullScreenCover(isPresented: $showingBigText) {
            BigTextView(
                text: $viewModel.typeToSpeakDraft,
                display: viewModel.display,
                canSpeak: viewModel.canSay(text),
                // lastTyped drives "Play again", so it has to track whatever
                // was actually spoken last, not just what speakTyped() sent
                // -- otherwise "Play again" can replay a stale, unrelated
                // phrase after this screen speaks a different one.
                onSpeak: { phrase in
                    if viewModel.speak(phrase) {
                        lastTyped = phrase
                    }
                }
            )
            .alertOverlay(for: viewModel)
        }
    }

    @ToolbarContentBuilder
    private var replyToolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            ViewThatFits(in: .horizontal) {
                Text(tr("להגיד משהו", "Say something")).fixedSize()
                Text(tr("להגיד", "Say")).fixedSize()
            }
            .font(.headline)
            .accessibilityLabel(tr("להגיד משהו", "Say something"))
            .accessibilityAddTraits(.isHeader)
        }
        ToolbarItem(placement: .cancellationAction) {
            Button(tr("סגירה", "Close")) { dismiss() }
                .buttonStyle(OzenButtonStyle(kind: .toolbar))
                .fixedSize()
                .accessibilityLabel(tr("סגירה", "Close"))
                .keyboardShortcut(.cancelAction)
        }
        if keyboardVisible && focus != nil {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    focus = nil
                } label: {
                    Text(tr("הסתרה", "Hide"))
                        .labelStyle(.titleOnly)
                }
                .buttonStyle(OzenButtonStyle(kind: .toolbar))
                .fixedSize()
                .accessibilityLabel(spokenButton(tr("הסתרה", "Hide"), tr("הסתרת המקלדת", "Hide keyboard")))
                .accessibilityIdentifier("hideReplyKeyboard")
                .accessibilityShowsLargeContentViewer()
            }
        }
    }

    private var phrasesTitle: some View {
        Text(editingPhrases ? tr("עריכת המשפטים", "Edit phrases") : tr("משפטים מוכנים", "Quick phrases"))
            .font(.headline)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("quickPhrasesHeader")
    }

    private var editButton: some View {
        Button {
            focus = nil
            editingPhrases.toggle()
        } label: {
            Text(editingPhrases ? tr("סיום", "Done") : tr("עריכה", "Edit"))
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 48, minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(OzenButtonStyle())
    }

    private var quickPhrases: some View {
        ForEach(viewModel.quickPhrases, id: \.self) { phrase in
            let canSay = viewModel.canSay(phrase)
            Button {
                viewModel.speak(phrase)
            } label: {
                HStack {
                    Text(phrase)
                        .font(.title3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(OzenButtonStyle(kind: .row))
            .foregroundStyle(canSay ? .primary : .secondary)
            .disabled(!canSay)
            .accessibilityLabel(phrase)
            .accessibilityHint(tr("השמעה", "Play"))
        }
    }

    private var composerDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let silentNotice {
                MediaVolumeNotice(notice: silentNotice)
            }

            if let routeNotice {
                SpeakingRouteNotice(notice: routeNotice, pending: speakerPending) {
                    if speakerPending {
                        SpeakingOutputRoute.cancelPendingChoice()
                    } else {
                        SpeakingOutputRoute.useSpeaker { Announcement.post(SpeakingRoute.speakerChosenAnnouncement) }
                    }
                    speakerPending = SpeakingOutputRoute.pendingChoice
                    outputs = SpeakingOutputRoute.outputs()
                }
            }

            if let lastTyped {
                sayAgainRow(lastTyped)
            }

            if UILanguage.isUnreadable(text, otherwise: Localization.language) {
                Text(MissingVoiceHint.unreadableText)
                    .font(.footnote)
                    .foregroundStyle(.readable(.orange))
            }
            if !viewModel.hasVoiceForAppLanguage {
                Text(MissingVoiceHint.appLanguage(viewModel.uiLanguage.nativeName))
                    .font(.footnote)
                    .foregroundStyle(.readable(.orange))
            }
            if !viewModel.hasHebrewVoice {
                Text(MissingVoiceHint.hebrewShort())
                    .font(.footnote)
                    .foregroundStyle(.readable(.orange))
            }
        }
    }

    private var draftField: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let focused = focus == .draft
        let shortOnSpace = verticalSizeClass == .compact || dynamicTypeSize.isAccessibilitySize
        let lines = shortOnSpace && keyboardVisible ? 2 : 4
        let prompt = tr("הקלידו מה להגיד…", "Type what to say…")
        // Asked at every edit: iOS corrects the last word as Send is pressed,
        // and compared only as they are drawn the two look like one change.
        let typed = Binding { viewModel.typeToSpeakDraft } set: { edited in
            if beforeSend == nil, Self.isReturn(from: viewModel.typeToSpeakDraft, to: edited) { beforeSend = viewModel.typeToSpeakDraft }
            viewModel.typeToSpeakDraft = edited
        }
        return TextField(prompt, text: typed, axis: .vertical)
            .accessibilityLabel(prompt)
            .font(.title2)
            .lineLimit(1...lines)
            .focused($focus, equals: .draft)
            .submitLabel(.send)
            .onSubmit(speakTyped)
            // A field that grows over several lines gets the Send key as a
            // new line, and onSubmit never hears of it.
            .onChange(of: beforeSend) { _, before in
                guard let before else { return }
                beforeSend = nil
                viewModel.typeToSpeakDraft = before
                speakTyped()
            }
            .textFieldStyle(.plain)
            .frame(minHeight: 44)
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            .background {
                shape.fill(Color(.secondarySystemGroupedBackground))
                    .onTapGesture { focus = .draft }
                    .accessibilityHidden(true)
            }
            .overlay {
                shape.strokeBorder(focused ? Color.primary : Color.clear, lineWidth: focused ? 2 : 1)
                    .allowsHitTesting(false)
            }
    }

    private static func isReturn(from before: String, to after: String) -> Bool {
        after.indices.contains { after[$0] == "\n" && after[..<$0] + after[after.index(after: $0)...] == before[...] }
    }

    // Never swap Play for Stop under a finger, or push Big Letters down
    // when a previous reply or an audio warning appears.
    private var replyActions: some View {
        let canPlay = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && viewModel.canSay(text)
        return ViewThatFits(in: .horizontal) {
            ReplyColumns {
                playbackButtons(canPlay: canPlay, stacked: false)
                bigTextButton(inline: true)
            }
            VStack(spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    ReplyColumns {
                        playbackButtons(canPlay: canPlay, stacked: false)
                    }
                    VStack(spacing: 8) {
                        playbackButtons(canPlay: canPlay, stacked: true)
                    }
                }
                bigTextButton(inline: false)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .labelStyle(ListActionLabel())
        .controlSize(.large)
        .buttonBorderShape(.roundedRectangle(radius: Self.actionRadius))
        .font(.headline)
        .multilineTextAlignment(.center)
    }

    private func bigTextButton(inline: Bool) -> some View {
        Button {
            focusOnAppearance = focus
            focus = nil
            showingBigText = true
        } label: {
            Text(tr("מסך מלא באותיות גדולות", "Full screen, big letters"))
                .fixedSize(horizontal: inline, vertical: true)
                .frame(maxWidth: inline ? nil : .infinity)
        }
        .buttonStyle(OzenButtonStyle(kind: .grey, wide: true, height: 52))
        .accessibilityHint(tr("כדי שמישהו יוכל לכתוב לכם, או כדי להראות למי שמולכם מה כתבתם", "Let someone write to you, or show the person you’re talking with what you wrote"))
        .accessibilityIdentifier("bigTextButton")
    }

    @ViewBuilder
    private func playbackButtons(canPlay: Bool, stacked: Bool) -> some View {
        let speaking = viewModel.isSpeaking
        Button(action: speakTyped) {
            Text(tr("השמעה", "Play"))
                .fixedSize(horizontal: !stacked, vertical: true)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(OzenButtonStyle(kind: .main, wide: true, height: 52))
        .disabled(!canPlay)
        Button {
            viewModel.stopSpeaking()
        } label: {
            Text(tr("עצירה", "Stop"))
            .fixedSize(horizontal: !stacked, vertical: true)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(OzenButtonStyle(kind: .grey, wide: true, height: 52))
        .disabled(!speaking)
        .accessibilityLabel(spokenButton(tr("עצירה", "Stop"), tr("עצירת הדיבור", "Stop speaking")))
        .accessibilityIdentifier("stopSpeakingButton")
    }

    private func sayAgainRow(_ phrase: String) -> some View {
        let stacked = true
        let shown = reduceMotion || replayShown
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        let addLabel = tr("הוספה למשפטים המוכנים", "Add to quick phrases")
        return layout {
            Button {
                guard viewModel.speak(phrase) else { return }
            } label: {
                Group {
                    Text(tr("השמעה חוזרת: %1", "Play again: %1", args: ["\(phrase)"]))
                        .contentTransition(reduceMotion ? .identity : .opacity)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: phrase)
                }
                .lineLimit(stacked ? nil : 2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            }
            .buttonStyle(OzenButtonStyle(kind: .grey, wide: true, height: 52))
            .disabled(!viewModel.canSay(phrase))
            .accessibilityLabel(tr("השמעה חוזרת: %1", "Play again: %1", args: ["\(phrase)"]))

            if !viewModel.quickPhrases.contains(phrase) {
                Button {
                    viewModel.addQuickPhrase(phrase)
                    Announcement.added(phrase)
                } label: {
                    HStack {
                        Text(addLabel)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(minWidth: 48, minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(OzenButtonStyle())
                .accessibilityLabel(addLabel)
                .accessibilityValue(phrase)
                .accessibilityShowsLargeContentViewer()
            }
        }
        .opacity(shown ? 1 : 0)
        .offset(y: shown ? 0 : 6)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: shown)
        .onAppear { replayShown = true }
    }

    private func speakTyped() {
        let phrase = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phrase.isEmpty else { return }
        guard viewModel.speak(phrase) else { return }
        lastTyped = phrase
        // Left in the field, editable, rather than cleared: a typo caught
        // right after speaking otherwise meant retyping the whole
        // sentence. Matches the full-screen big-text pad, which never
        // clears itself either (see `BigTextView`).
    }
}

private struct QuickPhrasesEditor: View {
    @Bindable var viewModel: LiveCaptionViewModel
    let focus: FocusState<ReplyField?>.Binding
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var newPhrase = ""
    @State private var confirmingReset = false

    var body: some View {
        let prompt = tr("משפט חדש", "New phrase")
        Group {
            HStack {
                TextField(prompt, text: $newPhrase)
                    .accessibilityLabel(prompt)
                    .focused(focus, equals: .newPhrase)
                    .frame(minHeight: 48)
                    .onSubmit(add)
                Button(action: add) {
                    Text(tr("הוספה", "Add"))
                        .font(.title2)
                        .frame(minWidth: 48, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(OzenButtonStyle())
                .accessibilityLabel(tr("הוספה", "Add"))
                .disabled(newPhrase.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !viewModel.removedQuickPhrases.isEmpty {
                undoRow
            }
            ForEach(viewModel.quickPhrases, id: \.self) { phrase in
                Text(phrase)
            }
            .onDelete { offsets in
                viewModel.removeQuickPhrases(at: offsets)
                let removed = viewModel.removedQuickPhrases.map(\.phrase).joined(separator: ", ")
                if !removed.isEmpty {
                    Announcement.post(QuickPhraseUndo.deletedAnnouncement(removed))
                }
            }
            .onMove { from, to in
                viewModel.moveQuickPhrases(from: from, to: to)
            }
            Button(tr("שחזור ברירת המחדל", "Restore defaults"), role: .destructive) {
                confirmingReset = true
            }
            .disabled(viewModel.quickPhrases == AppSettings.defaultQuickPhrases(for: viewModel.uiLanguage))
            .confirmationDialog(tr("לחזור למשפטים המוכנים המקוריים?", "Restore the default phrases?"), isPresented: $confirmingReset, titleVisibility: .visible) {
                Button(tr("שחזור", "Restore"), role: .destructive) {
                    viewModel.resetQuickPhrases()
                }
                Button(tr("ביטול", "Cancel"), role: .cancel) {}
            } message: {
                Text(tr("המשפטים שנוספו או שונו יימחקו.", "Phrases that were added or changed will be deleted."))
            }
        }
    }

    private var removedList: String {
        viewModel.removedQuickPhrases.map(\.phrase).joined(separator: ", ")
    }

    private var undoRow: some View {
        let stacked = true
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Text(tr("נמחק: %1", "Deleted: %1", args: ["\(removedList)"]))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                viewModel.undoRemovedQuickPhrases()
            } label: {
                Text(tr("החזרה", "Undo"))
                    .fontWeight(.semibold)
                    .fixedSize(horizontal: !stacked, vertical: true)
                    .frame(minWidth: 48, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(OzenButtonStyle())
            .accessibilityIdentifier("undoDeletedPhrase")
        }
        .task(id: viewModel.removedQuickPhrases) {
            // With VoiceOver on, Undo waits for the next edit or for the screen to close.
            guard let seconds = QuickPhraseUndo.keepSeconds(screenReaderOn: UIAccessibility.isVoiceOverRunning) else { return }
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { viewModel.forgetRemovedQuickPhrases() }
        }
    }

    private func add() {
        let phrase = newPhrase.trimmingCharacters(in: .whitespacesAndNewlines)
        let isNew = !phrase.isEmpty && !viewModel.quickPhrases.contains(phrase)
        viewModel.addQuickPhrase(newPhrase)
        newPhrase = ""
        if isNew { Announcement.added(phrase) }
    }
}

// ViewThatFits asks for the ideal width. A sum of unequal ideals can fit
// even though the longest label would overrun its equal share.
private struct ReplyColumns: Layout {
    private let spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let column = ceil(sizes.map(\.width).max() ?? 0)
        let minimum = (column + spacing) * CGFloat(sizes.count) - spacing
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? minimum
        return CGSize(width: max(minimum, width), height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let stride = (bounds.width + spacing) / CGFloat(subviews.count)
        for (index, child) in subviews.enumerated() {
            child.place(at: CGPoint(x: bounds.minX + CGFloat(index) * stride, y: bounds.minY),
                        proposal: ProposedViewSize(width: stride - spacing, height: bounds.height))
        }
    }
}
