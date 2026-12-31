import SwiftUI
import OzenKit

/// Pending speech is grey, and keeps a stroke in the reading margin where
/// Increase Contrast gives it the same colour as finished speech. The words
/// keep their weight and width when the stroke goes away, or when the line
/// becomes an important one.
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
    /// Tapping the question mark; nil where the phone can't say it aloud.
    var onAskToRepeat: (() -> Void)?
    @Environment(\.openURL) private var openURL
    @ScaledMetric(relativeTo: .subheadline) private var nameSize: Double = 15
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColor
    @State private var starPulse = false

    /// What the scroll view leaves free on each side of the captions. The
    /// line beside an important caption hangs in it, so the words stay where
    /// they are when it comes or goes.
    static let gutter: CGFloat = 22
    private static let margin: CGFloat = 16
    private static let markRoom: CGFloat = 6
    /// The question mark is 14 to 24 points; a finger gets 44.
    private static let markReach: CGFloat = 15

    private var heading: String? { showsSpeakerLabel ? speakerName : nil }

    private var headingSize: Double {
        let preferred = max(15, nameSize, display.fontSize * 0.46)
        return min(preferred, display.fontSize * 0.8, 32)
    }

    private var isImportant: Bool { isKeywordHit || isStarred }
    private var importantColor: Color { Color(rgb: theme.bar.important) }

    private var markCount: Int {
        (isStarred ? 1 : 0) + (isKeywordHit ? 1 : 0) + (isUncertain ? 1 : 0)
    }

    @ViewBuilder
    private var marks: some View {
        if isStarred {
            Image(systemName: "star.fill")
                .foregroundStyle(importantColor)
                .symbolEffect(.bounce, value: starPulse)
        }
        if isKeywordHit {
            Image(systemName: "bell.fill")
                .foregroundStyle(importantColor)
        }
        if isUncertain {
            // One tap where the doubt is: the hold menu has the same request,
            // but a shaky hand misses it and nothing on screen tells of it.
            if let onAskToRepeat {
                Button(action: onAskToRepeat) {
                    uncertainMark
                        .padding(Self.markReach)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(-Self.markReach)
            } else {
                uncertainMark
            }
        }
    }

    private var uncertainMark: some View {
        Image(systemName: "questionmark.circle")
            .foregroundStyle(theme.pendingText)
    }

    /// The marks stand right after the name; a long name wraps before them.
    private func speakerHeading(_ name: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(name)
                .font(.system(size: headingSize, weight: .semibold))
                .multilineTextAlignment(.leading)
                .lineSpacing(headingSize * 0.1)
                .fixedSize(horizontal: false, vertical: true)
            if markCount > 0 {
                HStack(spacing: 6) { marks }
                    .font(.system(size: max(13, min(20, headingSize * 0.76)), weight: .semibold))
                    .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(SpeakerColor.color(forClusterID: segment.speakerClusterID, speakerName: name, slots: speakerSlots, on: theme.colorScheme))
    }

    /// Words just heard fade in; those already read stay as they are.
    private var fadesNewWords: Bool { !segment.isSettled && !reduceMotion }

    private var words: some View {
        Text(
            caption: CaptionLayout.displayText(segment.text, languageCode: languageCode),
            emphasizingNumbers: display.emphasizeNumbers,
            languageCode: languageCode,
            size: display.fontSize,
            numberColor: segment.isSettled ? theme.numberText : nil,
            uncertainWords: marksUncertainWords && segment.isCommitted ? segment.uncertainWords : [],
            linkingPhoneNumbers: segment.isSettled,
            boxingNumbers: theme.boxesNumbers
        )
        .font(.system(size: display.fontSize, weight: display.boldText ? .bold : .semibold))
        .contentTransition(fadesNewWords ? .interpolate : .identity)
        .animation(fadesNewWords ? .easeOut(duration: 0.25) : nil, value: segment.text)
        // Quiet alone commits a line that the recognizer can still change:
        // it stays grey until it is really finished.
        .foregroundStyle(segment.isSettled ? theme.text : theme.pendingText)
        .tint(theme.numberText)
        .boxingNumbers(theme.boxesNumbers, color: theme.numberText, fontSize: display.fontSize)
        .multilineTextAlignment(.leading)
        .lineSpacing(display.fontSize * 0.15)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// A line in the margin means important. A thinner one stands beside
    /// words still being heard only where their grey doesn't tell: Increase
    /// Contrast draws them as strongly as finished ones, and Differentiate
    /// Without Color asks for a shape.
    static func marksPending(settled: Bool, sameColor: Bool, withoutColor: Bool) -> Bool {
        !settled && (sameColor || withoutColor)
    }

    private var marksPending: Bool {
        Self.marksPending(settled: segment.isSettled, sameColor: theme.pendingText == theme.text, withoutColor: withoutColor)
    }

    @ViewBuilder
    private var gutterLine: some View {
        if marksPending {
            Capsule()
                .fill(display.theme == .highContrast ? Color.white : Color(rgb: theme.bar.accent))
                .frame(width: 3)
                .frame(width: Self.markRoom)
                .padding(.vertical, 2)
                .transition(.identity)
        } else if isImportant {
            Capsule()
                .fill(importantColor)
                .frame(width: 4)
                .frame(width: Self.markRoom)
                .padding(.vertical, 2)
                .transition(reduceMotion ? .identity : .opacity)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: max(5, display.fontSize * 0.12)) {
            if let heading { speakerHeading(heading) }
            HStack(alignment: markCount > 1 ? .top : .firstTextBaseline, spacing: 8) {
                // A repeated speaker has no heading. Keep all the marks
                // in one narrow column beside those words.
                if heading == nil, markCount > 0 {
                    VStack(spacing: 2) { marks }
                        .font(.system(size: min(24, max(14, display.fontSize * 0.5))))
                        .frame(width: min(30, max(18, display.fontSize * 0.65)))
                        .fixedSize()
                }
                words
            }
        }
        .padding(.leading, Self.margin)
        .background(alignment: .leading) { gutterLine }
        .padding(.leading, -Self.margin)
        // A little more air where someone else begins to speak.
        .padding(.top, heading == nil ? 0 : display.fontSize * 0.16)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .onChange(of: isStarred) { _, starred in
            if starred && !reduceMotion { starPulse.toggle() }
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
                                Label(saved, systemImage: chosen ? "checkmark.circle.fill" : "person.wave.2")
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
                        .disabled(!canSave)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("ביטול", "Cancel")) { dismiss() }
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

// Alerts can sit over a sheet. Keep the theme's tint over a solid base
// so text behind an alert never shows through its words.
private struct CaptionAlertBackground: View {
    let tint: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        shape.fill(Color(uiColor: .systemBackground))
            .overlay(shape.fill(tint))
    }
}

/// The sound-event banner: big icon, the Hebrew name, importance colour.
/// Tapping dismisses. Critical alerts (sirens, smoke detector) are red and
/// stay longer; everything else is calm.
struct SoundAlertBanner: View {
    let alert: SoundAlert
    /// The time a sound heard while the app was away was heard: said
    /// instead of "Heard just now", and it doesn't hop.
    var heardAt: String? = nil
    let onDismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title3) private var iconSize: CGFloat = 30
    @State private var rung = false

    private var heardWhileAway: String? {
        heardAt.map(Self.heardWhileAway(at:))
    }

    static func heardWhileAway(at time: String) -> String {
        TimeArticle.agreeing(tr("נשמע ב־%1, כשהאפליקציה לא הייתה על המסך", "Heard at %1, while the app wasn’t on the screen", args: ["\(time)"]), time: time)
    }

    /// The banner and the announcement VoiceOver makes as it arrives.
    static func spoken(_ alert: SoundAlert) -> String {
        SoundAlertSpeech.spoken(alert.event)
    }

    private var soundAndTime: some View {
        let layout = BannerIconLayout.layout(at: dynamicTypeSize)
        return layout {
            Image(systemName: alert.event.systemImage)
                .font(.system(size: min(iconSize, 40), weight: .semibold))
                .frame(minHeight: 32)
                .symbolEffect(.bounce, value: rung)
                .onAppear { if !reduceMotion, heardAt == nil { rung = true } }
            VStack(alignment: .leading, spacing: 4) {
                BannerTitle(alert.event.name, style: .sound)
                Text(heardWhileAway ?? (alert.event.importance == .critical ? tr("שימו לב!", "Attention!") : tr("נשמע עכשיו", "Heard just now")))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(BannerPalette.subtitleOpacity)
            }
            .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        Button(action: onDismiss) {
            BannerFrame {
                soundAndTime
            } close: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(width: 44, height: 44)
                    .padding(.trailing, 6)
                    .opacity(BannerPalette.subtitleOpacity)
            }
            .frame(maxWidth: .infinity)
            // White on the system orange of a doorbell alert is under 3:1;
            // the deeper shade keeps the words readable at a glance.
            .background(CaptionAlertBackground(tint: SoundAlertsView.tint(alert.event.importance).deepShade.opacity(BannerPalette.fillAlpha)))
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(heardWhileAway.map { "\(alert.event.name). \($0)" } ?? Self.spoken(alert))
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
            .announcing("\(heard.alert.event.name). \(SoundAlertBanner.heardWhileAway(at: time))", whenTurningTrue: true, alsoWhenFirstShown: true)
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
            Label(text, systemImage: "text.badge.star")
                .font(.headline)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .background(CaptionAlertBackground(tint: Color(rgb: CaptionColors.keywordHighlight).opacity(CaptionColors.keywordPillAlpha)))
                .foregroundStyle(.black)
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
