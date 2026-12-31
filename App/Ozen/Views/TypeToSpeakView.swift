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
    @State private var last = LastReply()
    @State private var replayShown = false
    @State private var replayTurns = 0
    @State private var editingPhrases = false
    @State private var showingBigText = false
    /// Read once a second while the screen is open: phrases are said on
    /// the media volume, which a deaf person's phone often keeps at zero,
    /// and Play then looks exactly as if it had worked.
    @State private var mediaVolume: Float?
    private var silentNotice: String? { sendsToCaller ? nil : mediaVolume.flatMap { SpeakingVolume.notice(outputVolume: $0) } }
    /// Typed words go to the caller's page, not to the phone's speaker.
    private var sendsToCaller: Bool { viewModel.replyDestination != .aloud }
    private var isTooLong: Bool { sendsToCaller && !CallsModel.fits(text) }
    /// Where replies would come out, read once a second like the volume: a
    /// headset or hearing aid takes them, and the person across the table
    /// hears nothing.
    @State private var outputs: [SpeakingOutput] = []
    @State private var speakerPending = false
    private var routeNotice: String? { sendsToCaller ? nil : SpeakingRoute.notice(outputs: outputs) }
    @FocusState private var focus: ReplyField?
    @State private var focusOnAppearance: ReplyField? = .draft
    @State private var keyboardVisible = false
    @State private var sendKeyPresses = 0
    /// Sideways with the keyboard up and a call above: the field and the
    /// button that sends keep the little height there is.
    private var isTight: Bool { keyboardVisible && focus == .draft && verticalSizeClass == .compact && viewModel.calls.takesRoom }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.screenIsLow) private var screenIsLow

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 0) {
                        composer
                            .padding(.vertical, isTight ? 2 : 12)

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
                    .id(ComposerInView.composer)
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
            .navigationTitle(viewModel.calls.isConnected ? CallText.sayTitle : tr("להגיד משהו", "Say something"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { replyToolbar }
            .toolbar(isTight ? .hidden : .automatic, for: .navigationBar)
            .contentMargins(.top, isTight ? 4 : nil, for: .scrollContent)
            .modifier(ComposerInView(isTight: isTight))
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
            .onChange(of: sendsToCaller) { _, _ in last = LastReply() }
            // An ordinary call too: said again with one tap, the last answer
            // would reach the next caller through the microphone.
            .onChange(of: viewModel.calls.currentCall?.id) { _, _ in last = LastReply() }
            .announcing(CallText.writtenInEndedCall, whenTurningTrue: viewModel.draftIsForEndedCall, alsoWhenFirstShown: true)
            .onChange(of: routeNotice) { _, notice in
                if let notice, !showingBigText { Announcement.post(notice) }
            }
        }
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .fullScreenCover(isPresented: $showingBigText) {
            let destination = viewModel.replyDestination
            BigTextView(
                text: $viewModel.typeToSpeakDraft,
                display: viewModel.display,
                canSpeak: !viewModel.draftIsForEndedCall && (sendsToCaller ? !isTooLong : viewModel.canSay(text)),
                // `last` drives "Play again", so it has to track whatever
                // was actually spoken last, not just what speakTyped() sent
                // -- otherwise "Play again" can replay a stale, unrelated
                // phrase after this screen speaks a different one.
                onSpeak: { if !viewModel.draftIsForEndedCall { reply($0, to: destination) } },
                sendsToCaller: destination != .aloud,
                waits: viewModel.calls.repliesWait,
                notSent: viewModel.draftIsForEndedCall ? CallText.writtenInEndedCall : nil
            )
            .alertOverlay(for: viewModel)
        }
    }

    @ToolbarContentBuilder
    private var replyToolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(tr("סגירה", "Close")) { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        if keyboardVisible && focus != nil {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    focus = nil
                } label: {
                    Label(tr("הסתרת המקלדת", "Hide keyboard"), systemImage: "keyboard.chevron.compact.down")
                        .labelStyle(.iconOnly)
                }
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
    }

    private var quickPhrases: some View {
        ForEach(viewModel.quickPhrases, id: \.self) { phrase in
            let canSay = !viewModel.calls.repliesWait && (sendsToCaller || viewModel.canSay(phrase))
            let destination = viewModel.replyDestination
            Button {
                reply(phrase, to: destination, keeps: destination != .aloud)
            } label: {
                HStack {
                    Text(phrase)
                        .font(.title3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    Image(systemName: sendsToCaller ? "paperplane" : "speaker.wave.2")
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .foregroundStyle(canSay ? .primary : .secondary)
            .disabled(!canSay)
            .accessibilityLabel(phrase)
            .accessibilityHint(sendsToCaller ? CallText.send : tr("השמעה", "Play"))
        }
    }

    private var composer: some View {
        // One layout or the other around the same field, which would lose
        // the keyboard if it were another one.
        let layout = isTight ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        return layout {
            if viewModel.draftIsForEndedCall, !isTight {
                Label(CallText.writtenInEndedCall, systemImage: "phone.down.fill")
                    .font(.subheadline.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .foregroundStyle(.readable(.orange))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sayEndedCallNote")
            } else if viewModel.calls.isConnected, !isTight, !(screenIsLow && keyboardVisible && dynamicTypeSize.isAccessibilitySize) {
                let reaches = sendsToCaller || viewModel.callHearsMicrophone
                Label(Self.callNote(sendsToCaller: sendsToCaller, microphoneIsOn: viewModel.callHearsMicrophone), systemImage: reaches ? "phone.fill" : "mic.slash.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.readable(reaches ? .green : .orange))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("sayInCallNote")
            }
            draftField
            if isTight { tightActions } else { besidesTyping }
        }
    }

    /// Only what somebody needs who is typing: send it, or put the keyboard
    /// away and have the rest back.
    @ViewBuilder
    private var tightActions: some View {
        let destination = viewModel.replyDestination
        Button { speakTyped(to: destination) } label: {
            Label(sendsToCaller ? CallText.send : tr("השמעה", "Play"), systemImage: sendsToCaller ? "paperplane.fill" : "speaker.wave.3.fill")
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: Self.actionRadius))
        // Pressed, it puts the keyboard away, and there is room to say why.
        .disabled(!viewModel.draftCanGo && !viewModel.draftIsForEndedCall)
        .accessibilityIdentifier("tightSend")
        .accessibilityShowsLargeContentViewer()
        Button { focus = nil } label: {
            Label(tr("הסתרת המקלדת", "Hide keyboard"), systemImage: "keyboard.chevron.compact.down")
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: Self.actionRadius))
        .accessibilityIdentifier("hideReplyKeyboard")
        .accessibilityShowsLargeContentViewer()
    }

    @ViewBuilder
    private var besidesTyping: some View {
        if isTooLong {
            Label(CallText.tooLong("\(CallPresentation.typedLimit)"), systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.readable(.orange))
                .announcing(CallText.tooLong("\(CallPresentation.typedLimit)"), whenTurningTrue: true, alsoWhenFirstShown: true)
        }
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

        if let text = last.text {
            sayAgainRow(text)
        }

        if !sendsToCaller, UILanguage.isUnreadable(text, otherwise: Localization.language) {
            Label(MissingVoiceHint.unreadableText, systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.readable(.orange))
        }
        if !sendsToCaller, !viewModel.hasVoiceForAppLanguage {
            Label(MissingVoiceHint.appLanguage(viewModel.uiLanguage.nativeName), systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.readable(.orange))
        }
        if !sendsToCaller, !viewModel.hasHebrewVoice {
            Label(MissingVoiceHint.hebrewShort(), systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.readable(.orange))
        }
    }

    private var draftField: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let focused = focus == .draft
        let shortOnSpace = verticalSizeClass == .compact || dynamicTypeSize.isAccessibilitySize
        // One whole line reads better than two with one cut in half.
        let lines = isTight && dynamicTypeSize >= .accessibility4 ? 1 : shortOnSpace && keyboardVisible ? 2 : 4
        let destination = viewModel.replyDestination
        let prompt = destination != .aloud ? CallText.sayPrompt : tr("הקלידו מה להגיד…", "Type what to say…")
        // Told of every edit by itself: iOS may correct a word and press
        // Send within one frame, and compared only as drawn that is neither.
        let typed = Binding { viewModel.typeToSpeakDraft } set: { if viewModel.typed($0) { sendKeyPresses += 1 } }
        return TextField(prompt, text: typed, axis: .vertical)
            .accessibilityLabel(prompt)
            .font(.title2)
            .lineLimit(1...lines)
            .focused($focus, equals: .draft)
            .submitLabel(.send)
            .onSubmit { speakTyped(to: destination) }
            // A field that grows over several lines gets the Send key as a
            // new line, and onSubmit never hears of it.
            .onChange(of: sendKeyPresses) {
                viewModel.takeBackSendKey()
                speakTyped(to: destination)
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
                shape.strokeBorder(focused ? Color.accentColor : Color(.separator), lineWidth: focused ? 2 : 1)
                    .allowsHitTesting(false)
            }
    }

    // Never swap Play for Stop under a finger, or push Big Letters down
    // when a previous reply or an audio warning appears.
    private var replyActions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                playbackButtons(canPlay: viewModel.draftCanGo, stacked: false)
                bigTextButton(inline: true)
            }
            VStack(spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        playbackButtons(canPlay: viewModel.draftCanGo, stacked: false)
                    }
                    VStack(spacing: 8) {
                        playbackButtons(canPlay: viewModel.draftCanGo, stacked: true)
                    }
                }
                bigTextButton(inline: false)
            }
        }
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
            Label(tr("מסך מלא באותיות גדולות", "Full screen, big letters"), systemImage: "textformat.size.larger")
                .fixedSize(horizontal: inline, vertical: true)
                .frame(maxWidth: inline ? nil : .infinity)
        }
        .buttonStyle(.bordered)
        .accessibilityHint(tr("כדי שמישהו יוכל לכתוב לכם, או כדי להראות למי שמולכם מה כתבתם", "Let someone write to you, or show the person you’re talking with what you wrote"))
        .accessibilityIdentifier("bigTextButton")
    }

    @ViewBuilder
    private func playbackButtons(canPlay: Bool, stacked: Bool) -> some View {
        let speaking = viewModel.isSpeaking
        let destination = viewModel.replyDestination
        Button { speakTyped(to: destination) } label: {
            Label(sendsToCaller ? CallText.send : tr("השמעה", "Play"), systemImage: sendsToCaller ? "paperplane.fill" : "speaker.wave.3.fill")
                .fixedSize(horizontal: !stacked, vertical: true)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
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
        .buttonStyle(.bordered)
        .tint(Color.red.readable(on: colorScheme))
        .overlay {
            RoundedRectangle(cornerRadius: Self.actionRadius, style: .continuous)
                .strokeBorder(.readable(.red), lineWidth: 2)
                .opacity(speaking ? 1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: speaking)
                .allowsHitTesting(false)
        }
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
                // To where it went the first time, or nowhere.
                guard let destination = last.destination, viewModel.reply(phrase, to: destination) else { return }
                if !reduceMotion { replayTurns += 1 }
            } label: {
                Label {
                    Text(last.wentToCaller ? CallText.sent(phrase) : phrase)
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
            .buttonStyle(.bordered)
            .disabled(last.destination != viewModel.replyDestination || viewModel.calls.repliesWait || (!last.wentToCaller && !viewModel.canSay(phrase)))
            .accessibilityLabel(last.wentToCaller ? CallText.sendAgain(phrase) : tr("השמעה חוזרת: %1", "Play again: %1", args: ["\(phrase)"]))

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

    /// The button and the keyboard's Send key. Said aloud, the words are left
    /// in the field, editable: a typo caught right after speaking otherwise
    /// meant retyping the whole sentence. The big-letters pad never clears
    /// itself either.
    private func speakTyped(to destination: LiveCaptionViewModel.ReplyDestination) {
        switch viewModel.giveDraft(to: destination) {
        case .gave(let words):
            last.gave(words, to: destination)
            if destination != .aloud { Announcement.post(CallText.sent(words)) }
        case .callHasEnded:
            focus = nil
            Announcement.post(CallText.writtenInEndedCall)
        case .nothing: break
        }
    }
}

/// The last reply, given again with one tap to where it went the first time:
/// what was sent to a caller is never said aloud in the room, nor the other
/// way round. Forgotten as any call begins and ends.
struct LastReply: Equatable {
    private(set) var text: String?
    private(set) var destination: LiveCaptionViewModel.ReplyDestination?
    var wentToCaller: Bool { destination != nil && destination != .aloud }

    mutating func gave(_ text: String, to destination: LiveCaptionViewModel.ReplyDestination) {
        self.text = text
        self.destination = destination
    }
}

extension TypeToSpeakView {
    static func callNote(sendsToCaller: Bool, microphoneIsOn: Bool) -> String {
        if sendsToCaller { return CallText.sayNote }
        return microphoneIsOn ? CallText.sayNoteLine : CallText.sayNoteLineMuted
    }

    /// False when the call it was meant for is over: the words stay in the
    /// field, and nothing is said aloud instead.
    @discardableResult
    private func reply(_ phrase: String, to destination: LiveCaptionViewModel.ReplyDestination, keeps: Bool = true) -> Bool {
        guard !viewModel.calls.repliesWait, viewModel.reply(phrase, to: destination) else { return false }
        if keeps { last.gave(phrase, to: destination) }
        if destination != .aloud { Announcement.post(CallText.sent(phrase)) }
        return true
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

/// A list that was scrolled stays where it was as everything above the field
/// gives way, and the field would be over the edge. So it is brought back,
/// and once more when the keyboard has arrived.
private struct ComposerInView: ViewModifier {
    static let composer = "composer"
    let isTight: Bool

    func body(content: Content) -> some View {
        ScrollViewReader { reader in
            content.task(id: isTight) {
                guard isTight else { return }
                for wait in [0, 400] {
                    try? await Task.sleep(for: .milliseconds(wait))
                    guard !Task.isCancelled else { return }
                    reader.scrollTo(Self.composer, anchor: .top)
                }
            }
        }
    }
}
