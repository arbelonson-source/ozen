import SwiftUI
import OzenKit
import OzenPlatform

private enum ReplyField: Hashable { case draft, newPhrase }

/// The other direction of the conversation: the reader types a reply (or
/// taps one they use all the time) and the phone says it. Captions pause
/// while the phone talks so it doesn't caption itself.
struct TypeToSpeakView: View {
    @ScaledMetric private var draftSize: CGFloat = 26
    @ScaledMetric private var tileSize: CGFloat = 18
    @Bindable var viewModel: LiveCaptionViewModel
    /// Kept on the view model, not here: a swipe down, "Close", or a
    /// Shortcut opening the big-letters pad threw away a reply they had
    /// typed but not yet said.
    private var text: String { viewModel.typeToSpeakDraft }
    /// Keep the last spoken draft available even while typing the next one.
    @State private var lastTyped: String?
    @State private var replayShown = false
    @State private var replayTurns = 0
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
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        NavigationStack {
            List {
                Section {
                    composer
                        .padding(.vertical, 4)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }

                Section {
                    if editingPhrases {
                        QuickPhrasesEditor(viewModel: viewModel, focus: $focus)
                    } else {
                        quickPhrases
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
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
                    .listRowInsets(EdgeInsets(top: 0, leading: 6, bottom: 8, trailing: 6))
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
            .scrollContentBackground(.hidden)
            .background(OzenPalette.page)
            .listSectionSpacing(16)
            .contentMargins(.horizontal, 18, for: .scrollContent)
            .contentMargins(.top, 0, for: .scrollContent)
            .safeAreaInset(edge: .top, spacing: 0) {
                SheetHeading(title: tr("להגיד", "Say")) {
                    if keyboardVisible && focus != nil {
                        Button { focus = nil } label: {
                            Label(tr("הסתרת המקלדת", "Hide keyboard"), systemImage: "keyboard.chevron.compact.down")
                                .labelStyle(.iconOnly)
                                .foregroundStyle(OzenPalette.teal)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityIdentifier("hideReplyKeyboard")
                        .accessibilityShowsLargeContentViewer()
                    }
                    SheetClose { dismiss() }
                }
                .accessibilityLabel(tr("להגיד משהו", "Say something"))
                .padding(.leading, 22)
                .padding(.trailing, 18)
                .padding(.top, verticalSizeClass == .compact ? 2 : 22)
                .padding(.bottom, 12)
                .background(OzenPalette.page)
            }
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
        .presentationDetents([.large])
        .presentationCornerRadius(34)
        .tint(OzenPalette.teal)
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

    private var phrasesTitle: some View {
        Text(editingPhrases ? tr("עריכת המשפטים", "Edit phrases") : tr("משפטים מוכנים", "Quick phrases"))
            .font(.title3.bold())
            .foregroundStyle(OzenPalette.ink)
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
                .foregroundStyle(OzenPalette.teal)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 48, minHeight: 48)
                .contentShape(Rectangle())
        }
    }

    private var quickPhrases: some View {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: count), spacing: 12) {
            ForEach(viewModel.quickPhrases, id: \.self) { phrase in
                let canSay = viewModel.canSay(phrase)
                Button {
                    viewModel.speak(phrase)
                } label: {
                    Text(phrase)
                        .font(.system(size: tileSize, weight: .medium))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(8)
                        .frame(maxWidth: .infinity, minHeight: 66)
                        .background(OzenPalette.card, in: .rect(cornerRadius: 18, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(canSay ? OzenPalette.ink : OzenPalette.soft)
                .disabled(!canSay)
                .accessibilityLabel(phrase)
                .accessibilityHint(tr("השמעה", "Play"))
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 12) {
            draftField
            replyActions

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
                Label(MissingVoiceHint.unreadableText, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.readable(.orange))
            }
            if !viewModel.hasVoiceForAppLanguage {
                Label(MissingVoiceHint.appLanguage(viewModel.uiLanguage.nativeName), systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.readable(.orange))
            }
            if !viewModel.hasHebrewVoice {
                Label(MissingVoiceHint.hebrewShort(), systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.readable(.orange))
            }
        }
    }

    private var draftField: some View {
        let compact = verticalSizeClass == .compact || dynamicTypeSize.isAccessibilitySize
        let lines = compact ? 1...2 : 3...5
        let prompt = tr("הקלידו מה להגיד…", "Type what to say…")
        return ZStack(alignment: .topLeading) {
            Text(prompt)
                .font(dynamicTypeSize.isAccessibilitySize ? .body : .system(size: draftSize, weight: .medium))
                .foregroundStyle(OzenPalette.soft)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(text.isEmpty ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            TextField(prompt, text: $viewModel.typeToSpeakDraft, prompt: Text(""), axis: .vertical)
                .accessibilityLabel(prompt)
                .font(dynamicTypeSize.isAccessibilitySize ? .title3.weight(.medium) : .system(size: draftSize, weight: .medium))
                .foregroundStyle(OzenPalette.ink)
                .lineLimit(lines)
                .accessibilityIdentifier("typeToSpeakScreen")
                .focused($focus, equals: .draft)
                .submitLabel(.send)
                .onSubmit(speakTyped)
                // A field that grows over several lines gets the Send key as a
                // new line, and onSubmit never hears of it. The big-letters pad
                // writes to the same draft, so only this field's own typing counts.
                .onChange(of: viewModel.typeToSpeakDraft) { before, after in
                    guard focus == .draft, !showingBigText, Self.isReturn(from: before, to: after) else { return }
                    viewModel.typeToSpeakDraft = before
                    speakTyped()
                }
                .textFieldStyle(.plain)
                .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(compact ? 12 : 20)
        .background(OzenPalette.card, in: .rect(cornerRadius: 22, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { focus = .draft }
    }

    private static func isReturn(from before: String, to after: String) -> Bool {
        after.indices.contains { after[$0] == "\n" && after[..<$0] + after[after.index(after: $0)...] == before[...] }
    }

    // Never swap Play for Stop under a finger, or push Big Letters down
    // when a previous reply or an audio warning appears.
    private var replyActions: some View {
        let canPlay = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && viewModel.canSay(text)
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 12) {
                    playbackButtons(canPlay: canPlay, stacked: true)
                    bigTextButton(inline: false)
                        .labelStyle(.titleOnly)
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        playbackButtons(canPlay: canPlay, stacked: false)
                        bigTextButton(inline: true)
                    }
                    VStack(spacing: 8) {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                playbackButtons(canPlay: canPlay, stacked: false)
                            }
                            VStack(spacing: 8) {
                                playbackButtons(canPlay: canPlay, stacked: true)
                            }
                        }
                        bigTextButton(inline: false)
                    }
                }
            }
        }
        .labelStyle(ListActionLabel())
        .controlSize(.large)
        .font(.headline)
        .multilineTextAlignment(.center)
    }

    private func bigTextButton(inline: Bool) -> some View {
        Button {
            focusOnAppearance = focus
            focus = nil
            showingBigText = true
        } label: {
            Label(tr("מסך מלא באותיות גדולות", "Full screen, big letters"), systemImage: "arrow.up.left.and.arrow.down.right")
                .fixedSize(horizontal: inline, vertical: true)
                .frame(maxWidth: inline ? nil : .infinity)
        }
        .buttonStyle(ReplyActionStyle())
        .accessibilityHint(tr("כדי שמישהו יוכל לכתוב לכם, או כדי להראות למי שמולכם מה כתבתם", "Let someone write to you, or show the person you’re talking with what you wrote"))
        .accessibilityIdentifier("bigTextButton")
    }

    @ViewBuilder
    private func playbackButtons(canPlay: Bool, stacked: Bool) -> some View {
        let speaking = viewModel.isSpeaking
        Button(action: speakTyped) {
            Label(tr("השמעה", "Play"), systemImage: "speaker.wave.3.fill")
                .fixedSize(horizontal: !stacked, vertical: true)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(ReplyActionStyle(primary: true))
        .disabled(!canPlay)
        Button {
            viewModel.stopSpeaking()
        } label: {
            Label {
                Text(tr("עצירה", "Stop"))
            } icon: {
                // Reserve the larger symbol before playback so a change of
                // state cannot make the button row switch layouts.
                ZStack {
                    Image(systemName: speaking ? "stop.fill" : "stop.circle.fill").hidden()
                    Image(systemName: speaking ? "stop.circle.fill" : "stop.fill")
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: speaking)
                }
                .overlay {
                    if speaking && !reduceMotion { ReplySpeechPulse() }
                }
                .accessibilityHidden(true)
            }
            .fixedSize(horizontal: !stacked, vertical: true)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(ReplyActionStyle())
        .disabled(!speaking)
        .accessibilityLabel(tr("עצירת הדיבור", "Stop speaking"))
        .accessibilityIdentifier("stopSpeakingButton")
    }

    private func sayAgainRow(_ phrase: String) -> some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let shown = reduceMotion || replayShown
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        let addLabel = tr("הוספה למשפטים המוכנים", "Add to quick phrases")
        return layout {
            Button {
                guard viewModel.speak(phrase) else { return }
                if !reduceMotion { replayTurns += 1 }
            } label: {
                Label {
                    Text(phrase)
                        .contentTransition(reduceMotion ? .identity : .opacity)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: phrase)
                } icon: {
                    Image(systemName: "arrow.counterclockwise")
                        .rotationEffect(.degrees(shown ? -360 * Double(replayTurns) : 85))
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.36), value: replayTurns)
                }
                .lineLimit(stacked ? nil : 2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            }
            .buttonStyle(ReplyActionStyle())
            .disabled(!viewModel.canSay(phrase))
            .accessibilityLabel(tr("השמעה חוזרת: %1", "Play again: %1", args: ["\(phrase)"]))

            if !viewModel.quickPhrases.contains(phrase) {
                Button {
                    viewModel.addQuickPhrase(phrase)
                    Announcement.added(phrase)
                } label: {
                    HStack {
                        Image(systemName: "plus.bubble")
                        if stacked {
                            Text(addLabel)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(minWidth: 48, minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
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

private struct ReplyActionStyle: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 58)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(primary ? Color.white : enabled ? OzenPalette.teal : OzenPalette.soft)
            .background(primary ? OzenPalette.tealFill : OzenPalette.card, in: .rect(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

private struct ReplySpeechPulse: View {
    @State private var expanded = false

    var body: some View {
        Circle()
            .strokeBorder(lineWidth: 1.5)
            .scaleEffect(expanded ? 1.55 : 0.8)
            .opacity(expanded ? 0 : 0.85)
            .allowsHitTesting(false)
            .onAppear {
                withAnimation(.easeOut(duration: 0.32)) { expanded = true }
            }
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
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                        .frame(minWidth: 48, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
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
        let stacked = dynamicTypeSize.isAccessibilitySize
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
            .buttonStyle(.borderless)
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
