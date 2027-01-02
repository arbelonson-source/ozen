import SwiftUI
import OzenKit

/// The margin mark distinguishes unfinished words without relying on color.
struct CaptionRow: View {
    let segment: TranscriptSegment
    let speakerName: String?
    var speakerSlots: SpeakerColorSlots?
    let showsSpeakerLabel: Bool
    let display: DisplayPreferences
    let theme: CaptionTheme
    let isKeywordHit: Bool
    let isStarred: Bool
    let isUncertain: Bool
    var marksUncertainWords = false
    /// The spoken language's code, for a line with no letters of its own.
    let languageCode: String
    /// Tapping the uncertainty label; nil where the phone can't say it aloud.
    var onAskToRepeat: (() -> Void)?
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.colorSchemeContrast) private var contrast

    private var grey: Color { Color(white: theme.colorScheme == .dark ? 0.74 : 0.32) }

    @ScaledMetric(relativeTo: .subheadline) private var nameSize: Double = 16

    private var headingSize: Double {
        max(15, min(max(16, nameSize, display.fontSize * 0.5), display.fontSize * 0.8, 32))
    }

    private var heading: String {
        var parts: [String] = []
        if showsSpeakerLabel, let speakerName { parts.append(speakerName) }
        if isKeywordHit { parts.append(tr("חשוב", "Important")) }
        if isStarred { parts.append(tr("מסומן", "Starred")) }
        return parts.joined(separator: " · ")
    }

    private var headingColor: Color {
        guard display.colorEachSpeaker, showsSpeakerLabel, let speakerName else { return grey }
        return SpeakerColor.color(forClusterID: segment.speakerClusterID, speakerName: speakerName, slots: speakerSlots, on: theme.colorScheme)
    }

    private var words: some View {
        Text(
            caption: CaptionLayout.displayText(segment.text, languageCode: languageCode),
            emphasizingNumbers: display.emphasizeNumbers,
            languageCode: languageCode,
            size: display.fontSize,
            numberColor: nil,
            uncertainWords: marksUncertainWords && segment.isCommitted ? segment.uncertainWords : [],
            linkingPhoneNumbers: segment.isSettled,
            boxingNumbers: false
        )
        .font(.system(size: display.fontSize, weight: display.boldText ? .bold : .medium))
        .contentTransition(.identity)
        .foregroundStyle(segment.isSettled ? theme.text : grey)
        .tint(segment.isSettled ? theme.text : grey)
        .multilineTextAlignment(.leading)
        .lineSpacing(display.fontSize * 0.15)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var speaker: some View {
        Text(heading)
            .font(.system(size: headingSize, weight: isKeywordHit ? .bold : .semibold))
            .foregroundStyle(isKeywordHit ? theme.text : headingColor)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func uncertainty(at size: Double) -> some View {
        Button {
            onAskToRepeat?()
        } label: {
            Text(tr("לא ברור", "Unclear")).font(.system(size: size)).fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(OzenButtonStyle(kind: .uncertainty, frameInset: unnamed ? max(0, (44 - size * 1.25 - 6) / 2) : 0))
        .allowsHitTesting(onAskToRepeat != nil)
    }

    private var unnamed: Bool { !showsSpeakerLabel || speakerName == nil }

    // Use part of the gap between captions for the heading. The first
    // visible row has no preceding gap, so its caller restores that inset.
    var headingInset: CGFloat {
        guard unnamed, isUncertain || !heading.isEmpty else { return 0 }
        return min(max(12, display.fontSize * 0.6) - 5, headingSize * 1.25 - 9)
    }

    private func marks(at size: Double) -> some View {
        HStack(spacing: 6) {
            if !heading.isEmpty {
                Text(heading)
                    .font(.system(size: size, weight: isKeywordHit ? .bold : .semibold))
                    .foregroundStyle(isKeywordHit ? theme.text : grey)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if isUncertain {
                uncertainty(at: size)
                    .padding(.vertical, -max(0, (44 - size * 1.25) / 2))
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if unnamed && (isUncertain || !heading.isEmpty) {
                ViewThatFits(in: .horizontal) {
                    marks(at: headingSize)
                    marks(at: max(15, headingSize * 0.8))
                    marks(at: max(15, headingSize * 0.6))
                    marks(at: 15)
                }
                .frame(minHeight: headingSize * 1.25)
                .padding(.top, -headingInset)
            } else if isUncertain {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        if !heading.isEmpty { speaker.fixedSize() }
                        Spacer(minLength: 8)
                        uncertainty(at: headingSize).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        if !heading.isEmpty { speaker }
                        uncertainty(at: headingSize).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            } else if !heading.isEmpty {
                speaker.frame(minHeight: 32)
            }
            words
                .overlay(alignment: .leading) {
                    if !segment.isSettled && (differentiate || contrast == .increased || display.theme == .highContrast) {
                        Rectangle().fill(theme.text).frame(width: 3).padding(.leading, -10)
                    }
                }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .overlay(alignment: .leading) {
            if isKeywordHit {
                Rectangle().fill(theme.text).frame(width: 4).padding(.leading, -12)
            }
        }
        // Each line reads the way its own words do, whatever language the
        // buttons around it are in: Hebrew from the right, English from
        // the left.
        .environment(\.layoutDirection, CaptionLayout.readsRightToLeft(segment.text, languageCode: languageCode) ? .rightToLeft : .leftToRight)
        .accessibilityElement(children: .ignore)
        // VoiceOver reads the speaker on every line, even where the
        // screen leaves the repeated name out.
        .accessibilityLabel(Text(accessibilityLabelText))
        .accessibilityIdentifier("captionRow")
        .accessibilityHint(isKeywordHit ? tr("מכילה מילה חשובה", "Contains an important word") : "")
        // The line is one element for VoiceOver, so the tappable number in
        // it is offered as an action instead.
        .accessibilityActions {
            if segment.isSettled {
                ForEach(PhoneNumbers.matches(in: segment.text), id: \.dialable) { phone in
                    if let url = phone.url {
                        Button(tr("להתקשר ל־%1", "Call %1", args: ["\(PhoneNumbers.spokenForm(phone, in: segment.text))"])) { openURL(url) }
                    }
                }
            }
        }
    }

    private var accessibilityLabelText: AttributedString {
        var before = ""
        if isStarred { before += tr("מסומנת כחשובה. ", "Marked as important. ") }
        if isUncertain { before += tr("ייתכן שלא נשמעה נכון. ", "May not have been heard correctly. ") }
        if let speakerName { before += "\(speakerName): " }
        var after = ""
        let doubtful = UncertainWords.spoken(in: segment.text, words: marksUncertainWords && segment.isCommitted ? segment.uncertainWords : [])
        if !doubtful.isEmpty {
            after = " " + tr("מילים שאולי לא נשמעו נכון: %1", "Words that may be wrong: %1", args: ["\(doubtful.joined(separator: ", "))"])
        }
        return CaptionSpeechText.label(before: before, caption: segment.text, after: after, languageCode: languageCode)
    }
}

struct NameSpeakerSheet: View {
    let segment: TranscriptSegment
    let viewModel: LiveCaptionViewModel
    @State private var name = ""
    @State private var tooOld = false
    @State private var renaming: String?
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var tooOldText: String {
        tr("השורה הזו ישנה מדי כדי לזהות ממנה את הקול. אפשר ללחוץ לחיצה ארוכה על שורה חדשה יותר של אותו אדם.", "This line is too old to recognize the voice from. Press and hold a newer line by the same person.")
    }

    private var currentName: String? {
        segment.speakerClusterID.flatMap { id in viewModel.pipeline.speakerClusters.first(where: { $0.id == id })?.name }
    }

    private var savedSpeakers: [SavedSpeaker] { SavedSpeaker.grouping(viewModel.settings.speakerProfiles) }
    private var trimmedName: String { SavedPersonMerge.submitted(name, savedNames: savedSpeakers.map(\.name)) }
    private var canSave: Bool { !trimmedName.isEmpty && segment.speakerClusterID != nil }

    private var hiddenStatus: String {
        tr("לא להציג בכתוביות את המילים של האדם הזה", "Don't caption this person") + " — " + tr("פעיל", "On")
    }

    /// Someone already saved, split off as a new "speaker 3": one tap puts
    /// the right name in the field instead of typing it again. It used to
    /// save and close at once, and a near-miss on the next row filed this
    /// voice under the wrong person, with deleting that person the only way
    /// back; Save still commits it.
    private func savedChoice<Title: View>(_ speaker: SavedSpeaker, @ViewBuilder title: () -> Title) -> some View {
        Button {
            name = speaker.name
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                title()
                if speaker.isHidden {
                    Text(hiddenStatus)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
        }
        .buttonStyle(OzenButtonStyle(kind: .row))
        .accessibilityLabel(Text(verbatim: speaker.name))
        .accessibilityValue(Text(verbatim: speaker.isHidden ? hiddenStatus : ""))
    }

    var body: some View {
        let speakers = savedSpeakers
        let current = currentName
        let chosenName = SavedPersonMerge.destination(renaming: current, to: trimmedName, savedNames: speakers.map(\.name))
        // A spelling change like Dana to dana keeps the current person's
        // setting unless Save would land on a different saved person.
        let target = speakers.first { $0.name == chosenName }
        let hidden = target?.isHidden ?? speakers.contains {
            $0.name == current && $0.isHidden && SavedPersonMerge.isSamePerson($0.name, name)
        }
        NavigationStack {
            Form {
                Section {
                    Text(CaptionLayout.displayText(segment.text, languageCode: segment.languageCode(orCurrent: viewModel.settings.languageCode)))
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .accessibilityLabel(Text(CaptionSpeechText.label(before: "", caption: segment.text, languageCode: segment.languageCode(orCurrent: viewModel.settings.languageCode))))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .environment(\.layoutDirection, CaptionLayout.readsRightToLeft(segment.text, languageCode: segment.languageCode(orCurrent: viewModel.settings.languageCode)) ? .rightToLeft : .leftToRight)
                } header: {
                    Text(tr("מי אמר את זה?", "Who said this?"))
                }
                Section {
                    TextField(tr("שם", "Name"), text: $name)
                        // A filled field is read as its value alone, with no name.
                        .accessibilityLabel(tr("שם", "Name"))
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .focused($typing)
                        .submitLabel(.done)
                        .onSubmit { if canSave { askOrSave() } }
                } footer: {
                    if tooOld {
                        Text(tooOldText)
                            .font(.body)
                            .foregroundStyle(.readable(.orange))
                    } else if segment.speakerClusterID == nil {
                        Text(tr("עדיין לא זוהה קול לשורה הזו. נסו שוב אחרי שהאדם ידבר עוד קצת.", "No voice has been identified for this line yet. Try again after the person talks a bit more."))
                    } else if hidden {
                        Text(hiddenStatus)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(tr("מעכשיו כל מה שהקול הזה יגיד יופיע עם השם הזה.", "From now on, everything this voice says will show with this name."))
                    }
                }
                if segment.speakerClusterID != nil, !speakers.isEmpty {
                    Section(tr("דוברים שמורים", "Saved speakers")) {
                        ForEach(speakers) { speaker in
                            let saved = speaker.name
                            let chosen = saved == chosenName
                            savedChoice(speaker) {
                                Text(chosen ? saved + " · " + tr("נבחר", "Selected") : saved)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityAddTraits(chosen ? .isSelected : [])
                        }
                    }
                }
            }
            .navigationTitle(tr("שם לדובר", "Name the speaker"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("שמירה", "Save"), action: askOrSave)
                        .buttonStyle(OzenButtonStyle(kind: .toolbar))
                        .fixedSize()
                        .disabled(!canSave)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("ביטול", "Cancel")) { dismiss() }
                        .buttonStyle(OzenButtonStyle(kind: .toolbar))
                        .fixedSize()
                }
            }
        }
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .confirmationDialog(renamingTitle, isPresented: askingAboutRename, titleVisibility: .visible) {
            Button(tr("לשנות בכל מקום", "Change everywhere")) { save(onlyThisLine: false) }
            Button(tr("רק בשורה הזו", "Only this line")) { save(onlyThisLine: true) }
            Button(tr("ביטול", "Cancel"), role: .cancel) {}
        }
        .task {
            // Focus asked for while the sheet is still sliding up is often
            // dropped: wait for it to settle.
            try? await Task.sleep(for: .milliseconds(400))
            typing = segment.speakerClusterID != nil && savedSpeakers.isEmpty
        }
    }

    /// A name one letter from the saved person's this voice carries (Noa
    /// and Noam) was taken as a spelling fix: that person was renamed in
    /// every saved conversation, and dropped from the saved speakers, with
    /// nothing said. Only the person typing knows which was meant, so the
    /// sheet asks, in a question VoiceOver and braille read out.
    private func askOrSave() {
        if let saved = viewModel.savedPersonRenamed(byNaming: segment, as: trimmedName) {
            renaming = saved
        } else {
            save(onlyThisLine: false)
        }
    }

    private var askingAboutRename: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private var renamingTitle: String {
        tr("לשנות את ״%1״ ל־״%2״ בכל מקום, גם בשיחות השמורות?", "Change “%1” to “%2” everywhere, also in saved conversations?", args: ["\(renaming ?? "")", "\(trimmedName)"])
    }

    /// Closes only when the name was saved, and says which way it went:
    /// an older line could do nothing while the sheet closed as if it had
    /// worked, and VoiceOver heard the same either way.
    private func save(onlyThisLine: Bool) {
        if viewModel.nameSpeaker(of: segment, name: trimmedName, onlyThisLine: onlyThisLine) {
            Announcement.post(tr("הקול נשמר: %1", "Voice saved: %1", args: ["\(trimmedName)"]))
            dismiss()
        } else {
            tooOld = true
            Announcement.post(tooOldText)
        }
    }
}

private extension View {
    func alertBand(critical: Bool) -> some View {
        bold()
            .foregroundStyle(critical ? Color.white : OzenPalette.ink)
            .background(critical ? OzenPalette.alarm : OzenPalette.paper)
            .overlay(alignment: .top) {
                if !critical { Rectangle().fill(OzenPalette.ink).frame(height: 4) }
            }
            .overlay(alignment: .bottom) {
                if !critical { Rectangle().fill(OzenPalette.ink).frame(height: 4) }
            }
    }
}

extension EnvironmentValues {
    @Entry var soundBannerRoom: CGFloat = .infinity
    @Entry var currentAlarmSize = DynamicTypeSize.accessibility5
}

struct AlarmHeaderHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

extension View {
    func alarmHeader(topInset: CGFloat?) -> some View {
        background {
            if let topInset {
                GeometryReader { proxy in
                    Color.clear.preference(key: AlarmHeaderHeight.self, value: ceil(proxy.size.height + topInset + 8))
                }
            }
        }
    }
}

struct AlarmSizeKey: PreferenceKey {
    static let defaultValue = DynamicTypeSize.accessibility5
    static func reduce(value: inout DynamicTypeSize, nextValue: () -> DynamicTypeSize) {
        value = min(value, nextValue())
    }
}

// Offer the real room to ViewThatFits, but report only the chosen
// child's height. A hidden jump button must take no space.
struct HeightProposal: Layout {
    let room: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews[0].sizeThatFits(.init(width: proposal.width, height: room.isFinite ? room : nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, anchor: .topLeading,
                          proposal: .init(width: bounds.width, height: room.isFinite ? room : nil))
    }
}

struct SoundScale: Hashable {
    let title: DynamicTypeSize
    let detail: DynamicTypeSize
    var separateClose = false

    static func choices(at size: DynamicTypeSize, minimum: DynamicTypeSize, together: Bool = false) -> [Self] {
        let sizes = DynamicTypeSize.allCases.reversed().filter { $0 <= size && $0 >= min(size, .large) }
        if together { return sizes.map { Self(title: $0, detail: $0) } }
        let details = sizes.map { Self(title: size, detail: $0) }
        let names = sizes.filter { $0 < size && $0 >= minimum }.map { Self(title: $0, detail: .large) }
        let full = size.isAccessibilitySize && minimum == .accessibility2
            ? [Self(title: size, detail: size, separateClose: true)] : []
        return full + details + names
    }
}

struct SoundAlertBanner: View {
    let alert: SoundAlert
    /// The time a sound heard while the app was away was heard: said
    /// instead of "Heard just now", and it doesn't hop.
    var heardAt: String? = nil
    let onDismiss: () -> Void
    var heardWhileAway: String? {
        heardAt.map(Self.heardWhileAway(at:))
    }

    static func heardWhileAway(at time: String) -> String {
        TimeArticle.agreeing(tr("נשמע ב־%1, כשהאפליקציה לא הייתה על המסך", "Heard at %1, while the app wasn’t on the screen", args: ["\(time)"]), time: time)
    }

    /// The banner and the announcement VoiceOver makes as it arrives.
    static func spoken(_ alert: SoundAlert) -> String {
        SoundAlertSpeech.spoken(alert)
    }

    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.soundBannerRoom) private var room
    @Environment(\.currentAlarmSize) private var currentSize

    var stackedName: some View {
        Text(alert.displayName).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
    }

    var explanation: some View {
        Text(alert.explanation ?? tr("שימו לב!", "Attention!")).font(.subheadline).fixedSize(horizontal: false, vertical: true)
    }

    func timeText(_ time: String) -> some View {
        Text(time).font(.subheadline).fixedSize(horizontal: false, vertical: true)
    }

    // The ideal width is the longest word. ViewThatFits can then wrap
    // between words, try a smaller size, or put Close on its own row.
    private func wordWidth(_ text: String, style: UIFont.TextStyle, size: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        let font = UIFont.boldSystemFont(ofSize: UIFont.preferredFont(forTextStyle: style, compatibleWith: traits).pointSize)
        let width = BannerIconLayout.words(of: text).map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return ceil(width / 0.97)
    }

    func wholeWords(_ text: String, style: UIFont.TextStyle, size: DynamicTypeSize,
                            minimum: DynamicTypeSize = .large) -> some View {
        let sizes = DynamicTypeSize.allCases.reversed().filter { $0 <= size && $0 >= min(size, minimum) }
        return ViewThatFits(in: .horizontal) {
            ForEach(sizes, id: \.self) { choice in
                Text(text).font(style == .title2 ? .title2 : style == .headline ? .headline : .subheadline)
                    .dynamicTypeSize(choice)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(idealWidth: wordWidth(text, style: style, size: choice))
                    .preference(key: AlarmSizeKey.self, value: style == .title2 && heardAt == nil ? choice : .accessibility5)
            }
        }
    }

    private func danger(_ scale: SoundScale) -> some View {
        let close = tr("סגירה", "Close")
        let name = wholeWords(alert.displayName, style: .title2, size: scale.title,
                              minimum: heardAt == nil ? .accessibility2 : .large)
        return VStack(alignment: .leading, spacing: 2) {
            ViewThatFits(in: .horizontal) {
                if !scale.separateClose {
                    HStack(alignment: .top, spacing: 8) {
                        stackedName.dynamicTypeSize(scale.title)
                            .frame(idealWidth: wordWidth(alert.displayName, style: .title2, size: scale.title),
                                   maxWidth: .infinity, alignment: .leading)
                            .preference(key: AlarmSizeKey.self, value: heardAt == nil ? scale.title : .accessibility5)
                        Text(close).font(.headline.bold()).dynamicTypeSize(scale.detail).fixedSize()
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    name
                    wholeWords(close, style: .headline, size: scale.detail)
                        .padding(.vertical, scale.separateClose ? 8 : 0)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .alarmHeader(topInset: scale.separateClose ? 12 : 5)
            if let heardWhileAway { wholeWords(heardWhileAway, style: .subheadline, size: scale.detail) }
            if heardAt == nil || alert.explanation != nil {
                wholeWords(alert.explanation ?? tr("שימו לב!", "Attention!"), style: .subheadline, size: scale.detail)
            }
        }
        .bold()
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 16)
        .padding(.vertical, scale.separateClose ? 12 : 5)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder func fitted(_ scale: SoundScale) -> some View {
        if alert.event.importance == .critical {
            danger(scale)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                if let heardWhileAway {
                    HStack(alignment: .top, spacing: 4) {
                        timeText(heardWhileAway).frame(maxWidth: .infinity, alignment: .leading)
                        Text(tr("סגירה", "Close")).font(.headline.bold()).fixedSize(horizontal: false, vertical: true)
                    }
                }
                stackedName.dynamicTypeSize(scale.title)
                if alert.explanation != nil { explanation }
            }
            .bold()
            .dynamicTypeSize(scale.detail)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 5)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var fittedSound: some View {
        HeightProposal(room: room) {
            ViewThatFits(in: .vertical) {
                ForEach(SoundScale.choices(at: size, minimum: heardAt == nil ? .accessibility2 : .large), id: \.self) { scale in
                    fitted(SoundScale(title: heardAt == nil ? scale.title : min(scale.title, currentSize),
                                      detail: scale.detail, separateClose: scale.separateClose))
                }
            }
        }
    }

    private var soundAndTime: some View {
        Group {
            VStack(alignment: .leading, spacing: 4) {
                BannerTitle(alert.displayName, style: .sound)
                if let explanation = alert.explanation {
                    Text(explanation).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
                if alert.explanation == nil {
                    Text((alert.event.importance == .critical ? tr("שימו לב!", "Attention!") : tr("נשמע עכשיו", "Heard just now")))
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .opacity(BannerPalette.subtitleOpacity)
                }
            }
            .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        Button(action: onDismiss) {
            let close = Text(tr("סגירה", "Close")).font(.headline.bold()).padding(.horizontal, 12).padding(.vertical, 8)
            Group {
                if heardAt != nil || alert.event.importance == .critical {
                    fittedSound
                } else {
                    BannerFrame { soundAndTime } close: { close }
                }
            }
            .frame(maxWidth: .infinity)
            .alertBand(critical: alert.event.importance == .critical)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel((heardWhileAway.map { "\(alert.spokenName). \($0)" } ?? Self.spoken(alert)) + ", " + tr("סגירה", "Close"))
        .accessibilityHint(tr("הקישו לסגירה", "Tap to close"))
    }
}

/// A sound heard while the app was away, on the caption screen once she is
/// back (see `AwaySound`): when it was heard, read to a screen reader once,
/// with no hop, buzz or flash.
struct AwaySoundBanner: View {
    let heard: AwaySound.Heard
    let onDismiss: () -> Void

    private var time: String {
        Date(timeIntervalSince1970: heard.at).formatted(inAppLanguage: .omitted, time: .shortened)
    }

    var body: some View {
        SoundAlertBanner(alert: heard.alert, heardAt: time, onDismiss: onDismiss)
            .accessibilityIdentifier("awaySoundBanner")
            .announcing("\(heard.alert.spokenName). \(SoundAlertBanner.heardWhileAway(at: time))", whenTurningTrue: true, alsoWhenFirstShown: true)
    }
}

/// Flashes the edge of the whole screen when a safety or door sound is
/// heard (see `AlertFlash`), so it's noticed without looking at the
/// banner, and in place of a buzz the device can't give (`standIn`: her
/// name, or talk starting again, on an iPad, which has no vibration
/// motor). Only new alerts flash, not one that was already there when the
/// screen appeared. Takes no touches, and is invisible when dark.
struct AlertFlashOverlay: View {
    let alert: SoundAlert?
    var standIn: BuzzStandIn? = nil
    var onFlash: (Bool) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var flashing: Run?
    /// Kept after a flash ends, so its last fade doesn't change colour.
    @State private var tint = Tint.sound(.critical)
    @State private var isLit = false

    private enum Tint: Equatable {
        case sound(SoundEvent.Importance)
        /// Her name or talk heard, in the yellow of the name's pill.
        case heard
    }

    /// One alert's flashing. A stand-in for a buzz has no importance: it
    /// never cuts a sound's flash short, and any sound that flashes cuts
    /// it short.
    private struct Run: Equatable {
        let id: UUID
        let flash: AlertFlash
        let tint: Tint
        let importance: SoundEvent.Importance?
    }

    private var colour: Color {
        if colorScheme == .light {
            switch tint {
            case .sound(let importance): return Color(rgb: AlertFlash.lightScreenTint(for: importance))
            case .heard: return Color(rgb: AlertFlash.standInLightScreenTint)
            }
        }
        switch tint {
        case .sound(let importance): return SoundAlertsView.tint(importance)
        case .heard: return Color.systemTint(AlertFlash.standInHue)
        }
    }

    var body: some View {
        Rectangle()
            .strokeBorder(colour, lineWidth: 22)
            .background(colour.opacity(0.2))
            .ignoresSafeArea()
            .opacity(isLit ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: alert?.id) { _, _ in
                // A kettle, or the door, heard during a siren's flash doesn't
                // cut it short.
                guard let alert,
                      AlertFlash.takesOver(from: flashing?.importance, with: alert.event.importance, reduceMotion: reduceMotion),
                      let flash = AlertFlash.pattern(for: alert.event.importance, reduceMotion: reduceMotion)
                else { return }
                start(Run(id: alert.id, flash: flash, tint: .sound(alert.event.importance), importance: alert.event.importance))
            }
            .onChange(of: standIn?.id) { _, _ in
                guard let standIn, flashing?.importance == nil,
                      let flash = AlertFlash.insteadOfBuzz(for: standIn.vibration, reduceMotion: reduceMotion)
                else { return }
                start(Run(id: standIn.id, flash: flash, tint: .heard, importance: nil))
            }
            .onChange(of: flashing != nil) { _, running in onFlash(running) }
            .onDisappear { onFlash(false) }
            .task(id: flashing?.id) {
                guard let run = flashing else { return }
                let flash = run.flash
                // A newer alert cancels this run, but a cancelled task still
                // wakes up: only the run for the alert still flashing may
                // touch the light, or this one's "off" could land on the
                // newer one's first flash.
                let id = run.id
                // Over, or the screen went away: the next alert flashes
                // whatever it is, and coming back doesn't replay this one.
                defer { if flashing?.id == id { flashing = nil } }
                for _ in 0..<flash.count {
                    guard flashing?.id == id else { return }
                    withAnimation(.easeOut(duration: 0.08)) { isLit = true }
                    try? await Task.sleep(for: .seconds(flash.litSeconds))
                    guard flashing?.id == id else { return }
                    withAnimation(.easeIn(duration: 0.15)) { isLit = false }
                    if Task.isCancelled { return }
                    try? await Task.sleep(for: .seconds(flash.darkSeconds))
                    if Task.isCancelled { return }
                }
            }
    }

    private func start(_ run: Run) {
        flashing = run
        tint = run.tint
    }
}

/// A small, quiet confirmation that a keyword was heard, so the buzz has
/// a visible explanation.
struct KeywordHitPill: View {
    let hit: KeywordHit
    let speakerName: String?
    /// The caption line the word was heard in, and its language.
    let line: String?
    let languageCode: String
    let onDismiss: () -> Void

    var body: some View {
        Button(action: onDismiss) {
            Text(text)
                .font(.headline)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 44)
                .alertBand(critical: false)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(Self.spokenLabel(hit.match, speaker: speakerName, line: line, languageCode: languageCode)))
        .accessibilityHint(tr("הקישו לסגירה", "Tap to close"))
        .accessibilityIdentifier("keywordHitPill")
    }

    static func spokenLabel(_ match: KeywordMatch, speaker: String?, line: String?, languageCode: String, in language: UILanguage = Localization.language) -> AttributedString {
        let said = CaptionSpeechText.quote(match, speaker: speaker, line: line, in: language)
        guard !said.quote.isEmpty else { return AttributedString(said.before) }
        return CaptionSpeechText.label(before: said.before, caption: said.quote, after: said.after, languageCode: languageCode)
    }

    // A dash, not "X said" -- Hebrew's "said" is gendered and speakers
    // aren't tracked by gender.
    private var text: String {
        KeywordPill.text(for: hit, speaker: speakerName)
    }
}
