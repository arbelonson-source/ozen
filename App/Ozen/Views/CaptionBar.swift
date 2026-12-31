import OzenKit
import SwiftUI

/// The bar under the captions: the state in words, the round button that
/// pauses and continues, and two named buttons on each side of it.
struct CaptionBar: View {
    enum Item: CaseIterable {
        case settings, say, history, microphone
    }

    let viewModel: LiveCaptionViewModel
    let current: PhasePresentation
    let microphone: AudioInputDescriptor?
    /// What the line under the state says.
    let detail: String?
    /// Read by VoiceOver with a fault, whose reason would otherwise only be a hint.
    let failureReason: String
    let theme: CaptionTheme
    /// Increase Contrast, Reduce Transparency and the yellow look ask for an edge.
    let solid: Bool
    /// Hidden, the bar must not keep the microphone's level coming.
    let isShown: Bool
    let secondly: SecondlySoundLevel
    let onPress: () -> Void
    let onOpen: (Item) -> Void
    let onClear: () -> Void
    /// Where each named button stands, for the layout tests.
    var onPlace: ((String, CGRect) -> Void)?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var width: CGFloat = 0
    /// Held sideways the words get two lines each; whether that cut some off.
    @State private var titleIsCut = false
    @State private var detailIsCut = false
    @State private var showingWholeText = false

    private var colors: CaptionBarColors { theme.bar }

    /// No named button is narrower: where four of them and the round one
    /// don't fit, the names go below it.
    static let buttonWidth: CGFloat = 60
    static let sideMargin: CGFloat = 3
    static let roundSize: CGFloat = 74

    // MARK: Which of the three shapes

    /// Held sideways, height is what the captions need.
    private var sideways: Bool { verticalSizeClass == .compact }
    private var disc: CGFloat { sideways ? 64 : Self.roundSize }
    private var textLines: Int? { sideways ? 2 : nil }

    /// Everything in one row then, the words at its leading end.
    private var inOneRow: Bool {
        sideways && width >= (dynamicTypeSize >= .xxLarge ? 700 : 560)
    }

    private var largeText: Bool { dynamicTypeSize.isAccessibilitySize && !sideways }

    /// How much smaller than the others a name may get before the row
    /// counts as too narrow for it.
    private var smallestName: CGFloat { dynamicTypeSize < .xLarge ? 0.7 : 0.84 }

    /// The state's words follow the text size further than the names under
    /// the buttons, but leave room for the newest caption on a narrow phone.
    private var largestWords: DynamicTypeSize {
        guard largeText else { return .xxxLarge }
        return horizontalSizeClass == .compact ? .accessibility1 : .accessibility5
    }

    var body: some View {
        Group {
            if inOneRow {
                oneRow
            } else if largeText {
                wordsBesideButton
            } else {
                ViewThatFits(in: .horizontal) {
                    wordsAboveButtons
                    wordsBesideButton
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("controlBar")
        .padding(.top, sideways ? 8 : 14)
        .padding(.bottom, sideways ? 4 : 6)
        .foregroundStyle(theme.chrome)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { proxy in proxy.size.width } action: { width = $0 }
        .background { surface }
        .task(id: runsSecondly) { if runsSecondly { await secondly.run() } }
        .alert(current.title, isPresented: $showingWholeText) {
            Button(tr("סגירה", "Close"), role: .cancel) {}
        } message: {
            Text(detail ?? "")
        }
    }

    private var runsSecondly: Bool {
        SecondlySoundLevel.runs(reduceMotion: reduceMotion, isShown: isShown && current.roundSign == .level, scenePhase: scenePhase)
    }

    private var surface: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)
        return shape.fill(Color(rgb: colors.surface))
            .overlay {
                // Only where the captions end: the rest of the line lies
                // outside the screen.
                if solid {
                    shape.stroke(theme.chrome, lineWidth: 1.5)
                        .padding(EdgeInsets(top: 0, leading: -3, bottom: -80, trailing: -3))
                }
            }
            .ignoresSafeArea(edges: [.bottom, .horizontal])
            .accessibilityHidden(true)
    }

    private var wordsAboveButtons: some View {
        VStack(spacing: sideways ? 4 : 10) {
            VStack(spacing: 3) {
                if canClear {
                    ViewThatFits(in: .horizontal) {
                        // As much room as Clear takes at the other end, so
                        // the state stands over the round button.
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            clearWord.frame(minWidth: 60).hidden()
                            standingTitle(alignment: .center)
                            clearButton(above: 30, below: 10)
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            standingTitle(alignment: .center)
                            clearButton(above: 30, below: 10)
                        }
                    }
                } else {
                    standingTitle(alignment: .center)
                }
                if let detail { detailText(detail, alignment: .center) }
            }
            .dynamicTypeSize(...largestWords)
            // Text can't be asked how wide it wants to be here: one long
            // line would look as if nothing fits.
            .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)
            .padding(.horizontal, 19)
            CaptionBarRow(least: Self.buttonWidth, smallest: smallestName) {
                item(.settings)
                item(.say)
                roundButton(size: disc)
                item(.history)
                item(.microphone)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .padding(.horizontal, Self.sideMargin)
        .frame(maxWidth: horizontalSizeClass == .regular ? 720 : .infinity)
    }

    private var wordsBesideButton: some View {
        // A short hint stands beside the button; a reason gets the whole width.
        let beside = detail.flatMap { $0.count <= PhasePresentation.statusDetailCapacity ? $0 : nil }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                roundButton(size: disc) {
                    VStack(alignment: .leading, spacing: 2) {
                        title(alignment: .leading)
                        if let beside { words(beside, alignment: .leading) }
                    }
                }
                if canClear { clearButton(above: 20, below: 20) }
            }
            if let detail, beside == nil { detailText(detail, alignment: .leading) }
            ViewThatFits(in: .horizontal) {
                CaptionBarRow(least: Self.buttonWidth, smallest: smallestName) {
                    item(.settings)
                    item(.say)
                    item(.history)
                    item(.microphone)
                }
                VStack(spacing: 4) {
                    CaptionBarRow { item(.settings, beside: true); item(.say, beside: true) }
                    CaptionBarRow { item(.history, beside: true); item(.microphone, beside: true) }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .dynamicTypeSize(...largestWords)
        .padding(.horizontal, 16)
        .frame(maxWidth: horizontalSizeClass == .regular ? 720 : .infinity)
    }

    private var oneRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                standingTitle(alignment: .leading)
                if let detail { detailText(detail, alignment: .leading) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            CaptionBarRow(least: 82, smallest: smallestName) {
                item(.settings)
                item(.say)
                roundButton(size: disc)
                item(.history)
                item(.microphone)
            }
            .fixedSize(horizontal: true, vertical: false)
            // As much room as short words, which keeps the buttons in the
            // middle; a reason, or large words, need more than half of it.
            let centered = (detail?.count ?? 0) <= PhasePresentation.statusDetailCapacity && dynamicTypeSize < .xLarge
            if canClear || centered {
                Group {
                    if canClear { clearButton(above: 20, below: 20) } else { Color.clear.frame(height: 1) }
                }
                .frame(maxWidth: centered ? .infinity : nil, alignment: .trailing)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 16)
    }

    // MARK: The words

    /// The round button says the same to VoiceOver, so words that stand by
    /// themselves are only for the eye. They can be tapped too, since they
    /// say "Tap to pause".
    private func standingTitle(alignment: Alignment) -> some View {
        title(alignment: alignment)
            .contentShape(Rectangle())
            .onTapGesture { pressWords() }
            .accessibilityHidden(true)
    }

    private func title(alignment: Alignment) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            mark
            CappedText(text: current.title, lines: textLines) { titleIsCut = $0 }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.chrome)
                .multilineTextAlignment(alignment == .leading ? .leading : .center)
        }
        .frame(maxWidth: .infinity, alignment: alignment)
    }

    private func words(_ detail: String, alignment: Alignment) -> some View {
        CappedText(text: hintOnItsOwnLine(detail), lines: textLines) { detailIsCut = $0 }
            .font(.footnote)
            .foregroundStyle(theme.pendingText)
            .multilineTextAlignment(alignment == .leading ? .leading : .center)
            .frame(maxWidth: .infinity, alignment: alignment)
    }

    /// What a tap does comes last, after a dot: it reads better below the
    /// reason than broken off in the middle of a line. Not with only two
    /// lines for both.
    private func hintOnItsOwnLine(_ detail: String) -> String {
        guard current.action != .none, !sideways,
              let dot = detail.range(of: " · ", options: .backwards) else { return detail }
        return detail.replacingCharacters(in: dot, with: "\n")
    }

    private func detailText(_ text: String, alignment: Alignment) -> some View {
        words(text, alignment: alignment)
            .contentShape(Rectangle())
            .onTapGesture { pressWords() }
            .accessibilityHidden(true)
    }

    /// Words cut short show the rest first; the round button still does what
    /// they say.
    private func pressWords() {
        if sideways, titleIsCut || detailIsCut {
            showingWholeText = true
        } else if current.action != .none {
            onPress()
        }
    }

    @ViewBuilder
    private var mark: some View {
        switch current.lineMark {
        case .none:
            EmptyView()
        case .dot:
            Circle()
                .fill(current.roundSign == .level ? Color(rgb: colors.accent) : theme.pendingText)
                .frame(width: 8, height: 8)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1.5 }
        case .spinner:
            if reduceMotion {
                Image(systemName: "hourglass").font(.footnote.weight(.semibold)).foregroundStyle(theme.pendingText)
            } else {
                ProgressView().controlSize(.mini).tint(theme.chrome)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
            }
        case .symbol(let name):
            Image(systemName: name)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(rgb: current.tint == .green ? colors.accent : colors.warning))
        }
    }

    // MARK: Clear

    private var canClear: Bool { !viewModel.segments.isEmpty }

    private var clearWord: some View {
        Text(tr("ניקוי", "Clear"))
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
            .fixedSize()
            .accessibilityHidden(true)
    }

    /// Wipes the captions off the screen and starts fresh, after asking;
    /// what was said is kept in History first when saving is on. It stands
    /// away from the other buttons, so its coming and going with the
    /// captions moves none of them under a finger.
    private func clearButton(above: CGFloat, below: CGFloat) -> some View {
        Button(action: onClear) {
            clearWord
                .foregroundStyle(theme.chrome)
                .frame(minWidth: 60, alignment: .trailing)
                .padding(.top, above)
                .padding(.bottom, below)
                .contentShape(Rectangle())
        }
        .buttonStyle(QuietPress())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onPlace?("clear", $0) }
        .padding(.top, -above)
        .padding(.bottom, -below)
        .accessibilityLabel(tr("ניקוי הכתוביות מהמסך", "Clear the captions from the screen"))
        .accessibilityShowsLargeContentViewer()
        .accessibilityIdentifier("clearButton")
    }

    // MARK: The round button

    private func roundButton(size: CGFloat) -> some View {
        roundButton(size: size) { EmptyView() }
    }

    @ViewBuilder
    private func roundButton(size: CGFloat, @ViewBuilder words: () -> some View) -> some View {
        let label = HStack(spacing: 14) {
            disc(size: size)
            words()
        }
        if current.action == .none {
            label
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(current.title)
                .accessibilityHint(current.stateDetail ?? "")
                .accessibilitySortPriority(1)
        } else {
            Button(action: onPress) { label.contentShape(Rectangle()) }
                .buttonStyle(QuietPress())
                .accessibilityLabel(current.actionLabel ?? current.title)
                .accessibilityValue(current.actionLabel == nil ? failureReason : current.title)
                .accessibilityHint(failureReason.isEmpty ? current.stateDetail ?? "" : "")
                .accessibilityShowsLargeContentViewer {
                    Label(current.actionLabel ?? current.title, systemImage: current.actionImage)
                }
                .accessibilitySortPriority(1)
        }
    }

    private func disc(size: CGFloat) -> some View {
        let look = colors.disc(current.roundTone)
        return ZStack {
            Circle().fill(Color(rgb: look.fill))
            if let progress = current.progress {
                Circle().stroke(theme.chrome.opacity(0.2), lineWidth: 5).padding(2.5)
                Circle().trim(from: 0, to: min(1, max(0, progress)))
                    .stroke(Color(rgb: colors.accent), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(2.5)
            }
            sign(Color(rgb: look.sign), size: size)
        }
        .frame(width: size, height: size)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: current.roundSign)
    }

    @ViewBuilder
    private func sign(_ color: Color, size: CGFloat) -> some View {
        switch current.roundSign {
        case .level:
            Group {
                if isShown {
                    LiveSoundLevel(viewModel: viewModel, secondly: secondly) { SoundLevelBars(level: $0).fill(color) }
                } else {
                    SoundLevelBars(level: 0).fill(color)
                }
            }
            .frame(width: 30, height: size * 0.42)
        case .spinner where !reduceMotion:
            ProgressView().controlSize(.large).tint(color)
        case .spinner:
            Image(systemName: current.systemImage).font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(color)
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: size * 0.36, weight: .bold))
                .foregroundStyle(color)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .offset(x: name == "play.fill" ? size * 0.03 : 0)
                .environment(\.layoutDirection, .leftToRight)
        }
    }

    // MARK: The four named buttons

    @ViewBuilder
    private func item(_ item: Item, beside: Bool = false) -> some View {
        switch item {
        case .settings:
            named(tr("הגדרות", "Settings"), "slider.horizontal.3", item, beside: beside)
                .accessibilityLabel(tr("הגדרות", "Settings"))
                .accessibilityIdentifier("settingsButton")
        case .say:
            // While the phone is speaking a typed reply, this same button
            // stops it at once instead of opening the sheet.
            let say = tr("להגיד", "Say"), stop = tr("עצירה", "Stop")
            let speaking = viewModel.isSpeaking
            // Room for both names: a button must never move under a finger
            // when the phone starts or stops speaking.
            named(speaking ? stop : say, speaking ? "stop.fill" : "text.bubble", item, beside: beside, roomFor: [say, stop])
                .accessibilityLabel(speaking ? tr("עצירת הדיבור", "Stop speaking") : tr("להגיד משהו בקול", "Say something out loud"))
                .accessibilityIdentifier("typeToSpeakButton")
        case .history:
            named(tr("היסטוריה", "History"), "clock.arrow.circlepath", item, beside: beside)
                .accessibilityLabel(tr("היסטוריה", "History"))
                .accessibilityIdentifier("historyButton")
        case .microphone:
            // A device can have any name. It gets the room of the word
            // "Microphone" and ends in "…", so it never moves the others.
            let word = tr("מיקרופון", "Microphone")
            named(microphone.map(MicPickerView.shortName) ?? word,
                  microphone.map { $0.portType == .builtInMic ? "mic" : MicPickerView.icon(for: $0.portType) } ?? "mic", item, beside: beside, roomFor: [word], smallest: microphone == nil ? 0.7 : 0.85)
                .accessibilityLabel(tr("בחירת מיקרופון", "Choose microphone"))
                .accessibilityValue(microphone?.portName ?? "")
                .accessibilityIdentifier("micPickerButton")
        }
    }

    private func named(_ name: String, _ symbol: String, _ item: Item, beside: Bool, roomFor names: [String]? = nil, smallest: CGFloat = 0.7) -> some View {
        let layout = beside ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 6))
        return Button { onOpen(item) } label: {
            layout {
                BarSymbol(name: symbol)
                // The hidden names decide the width and the line that the
                // shown one stands on, also when it is made smaller to fit.
                ZStack {
                    ForEach(names ?? [name], id: \.self) { Text($0) }
                }
                .hidden()
                .accessibilityHidden(true)
                .frame(maxWidth: .infinity)
                .overlay(alignment: Alignment(horizontal: beside ? .leading : .center, vertical: .firstTextBaseline)) {
                    Text(name).minimumScaleFactor(smallest)
                }
                .font(.footnote.weight(.medium))
                .lineLimit(1)
            }
            .foregroundStyle(theme.chrome)
            .padding(.horizontal, beside ? 10 : 2)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: beside ? .leading : .center)
            .contentShape(Rectangle())
        }
        .buttonStyle(QuietPress())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onPlace?("\(item)", $0) }
        .accessibilityShowsLargeContentViewer {
            Label(name, systemImage: symbol)
        }
    }
}

/// Equal room for the named buttons, with the round one, when there is one,
/// exactly in the middle. It asks for the room the longest name needs at its
/// smallest, and never less than `least` for a button, so `ViewThatFits` can
/// tell when they no longer fit.
struct CaptionBarRow: Layout {
    var least: CGFloat = 0
    var smallest: CGFloat = 1

    private func round(_ subviews: Subviews) -> Int? { subviews.count == 5 ? 2 : nil }

    private func natural(_ subviews: Subviews) -> CGFloat {
        let middle = round(subviews)
        let widest = subviews.indices.filter { $0 != middle }.map { subviews[$0].sizeThatFits(.unspecified).width * smallest }.max() ?? 0
        let named = CGFloat(subviews.count - (middle == nil ? 0 : 1))
        return max(least, widest) * named + (middle.map { subviews[$0].sizeThatFits(.unspecified).width } ?? 0)
    }

    private func widths(_ total: CGFloat, _ subviews: Subviews) -> [CGFloat] {
        let middle = round(subviews)
        let disc = middle.map { subviews[$0].sizeThatFits(.unspecified).width } ?? 0
        let each = max(0, (total - disc) / CGFloat(subviews.count - (middle == nil ? 0 : 1)))
        return subviews.indices.map { $0 == middle ? disc : each }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? natural(subviews)
        let heights = zip(subviews, widths(width, subviews)).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
        return CGSize(width: width, height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, width) in zip(subviews, widths(bounds.width, subviews)) {
            view.place(at: CGPoint(x: x + width / 2, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(width: width, height: nil))
            x += width
        }
    }
}

/// Text that says whether its line limit cut something off.
private struct CappedText: View {
    let text: String
    let lines: Int?
    let onCut: (Bool) -> Void
    @State private var whole: CGFloat = 0
    @State private var shown: CGFloat = 0

    private var isCut: Bool { lines != nil && whole > shown + 1 }

    var body: some View {
        Text(text)
            .lineLimit(lines)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { proxy in proxy.size.height } action: { shown = $0 }
            .background {
                if lines != nil {
                    Text(text)
                        .fixedSize(horizontal: false, vertical: true)
                        .hidden()
                        .onGeometryChange(for: CGFloat.self) { proxy in proxy.size.height } action: { whole = $0 }
                }
            }
            .onChange(of: isCut, initial: true) { _, cut in onCut(cut) }
    }
}

/// Every symbol in a box of the same height, which grows with the text: a
/// taller one, like the microphone, pushed its name below the others.
private struct BarSymbol: View {
    let name: String
    @ScaledMetric(relativeTo: .title2) private var height: CGFloat = 28
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: name)
            .font(.title2.weight(.medium))
            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            .frame(minWidth: 30)
            .frame(height: height)
    }
}

/// A press only dims: nothing in the bar grows, glows or moves.
struct QuietPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.55 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
