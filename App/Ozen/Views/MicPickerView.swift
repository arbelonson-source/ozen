import SwiftUI
import OzenKit

/// Explicit input selection — the single most concrete gap in the apps
/// this replaces. Every available input is listed and tappable, nothing is
/// hidden behind an automatic default, and a live level meter shows
/// whether the selected mic is actually hearing anything.
struct MicPickerView: View {
    let viewModel: LiveCaptionViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var attempt = SwitchAttempt()
    @State private var settled: SwitchCheck?

    var microphoneActive: Bool {
        !viewModel.isInterruptedBySystem && (viewModel.isListening || viewModel.isListeningForSoundsOnly)
    }

    struct SwitchCheck: Equatable {
        let tapNumber: Int
        let selectedUID: String?
        let message: String?

        func warning(ifCurrent current: Self?) -> String? {
            self == current ? message : nil
        }
    }

    struct SwitchAttempt {
        private var tapped: AudioInputDescriptor?
        private var tapNumber = 0
        private(set) var settleAt = ContinuousClock.now

        mutating func tap(_ input: AudioInputDescriptor, now: ContinuousClock.Instant = .now) {
            tapNumber += 1
            settleAt = now + .seconds(RoutedElsewhere.settleSeconds)
            tapped = input
        }

        // A matching check mark can be provisional until Bluetooth finishes connecting.
        func check(selected: AudioInputDescriptor?, selectedUID: String?, listening: Bool) -> SwitchCheck? {
            guard let tapped else { return nil }
            let message = MicPickerView.warning(tapped: tapped, selected: selected, listening: listening)
            return SwitchCheck(tapNumber: tapNumber, selectedUID: selectedUID, message: message)
        }

        mutating func settle(_ check: SwitchCheck, now: ContinuousClock.Instant = .now) -> String? {
            guard tapped != nil, check.tapNumber == tapNumber, now >= settleAt else { return nil }
            if check.message == nil { tapped = nil }
            return check.message
        }
    }

    private var switchCheck: SwitchCheck? {
        attempt.check(selected: viewModel.selectedInput, selectedUID: viewModel.selectedInputUID, listening: microphoneActive)
    }

    static func warning(tapped: AudioInputDescriptor?, selected: AudioInputDescriptor?, listening: Bool) -> String? {
        guard let tapped, tapped.uid != selected?.uid else { return nil }
        guard listening, let selected else {
            return tr("הטלפון לא עבר ל־״%1״. נסו לחבר אותו מחדש.", "The phone did not switch to “%1”. Try reconnecting it.", args: ["\(tapped.portName)"])
        }
        return MicSwitchCheck.warning(tapped: tapped, recording: selected)
    }

    var body: some View {
        let check = switchCheck
        NavigationStack {
            List {
                Section {
                    // A row of the list rather than a cover over it: the
                    // tips below (USB-C, AirPods) are what helps when the
                    // list is empty, and at large text the message scrolls
                    // with everything else instead of overlapping it.
                    if viewModel.availableInputs.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(tr("אין מיקרופונים זמינים", "No microphones available"), systemImage: "mic.slash")
                                .font(.headline)
                            Text(tr("אם האפליקציה עדיין עולה, חכו רגע. אחרת, חברו אוזניות או מיקרופון חיצוני והקישו על רענון.", "If the app is still starting up, wait a moment. Otherwise, connect headphones or an external microphone and tap refresh."))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("noMicrophonesMessage")
                        Button {
                            viewModel.refreshInputs()
                        } label: {
                            Label(tr("רענון", "Refresh"), systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("noMicrophonesRefresh")
                    }
                    ForEach(viewModel.availableInputs) { input in
                        choice(input)
                    }
                    if let switchWarning = settled?.warning(ifCurrent: check) {
                        Label(switchWarning, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.readable(.orange))
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if microphoneActive && viewModel.selectedInput == nil {
                        LiveInputMeter(viewModel: viewModel)
                    }
                } header: {
                    Text(tr("מיקרופונים זמינים", "Available microphones"))
                } footer: {
                    meterNote
                }

                Section(tr("טיפים", "Tips")) {
                    tip(tr("מיקרופון USB‑C צריך להיות מסוג ״USB Audio״ (כמו רוב מיקרופוני הדש). אם הוא לא מופיע ברשימה, ה־%1 עצמו לא מזהה אותו, ולא רק האפליקציה.", "A USB‑C microphone needs to be of the “USB Audio” type (like most lapel mics). If it doesn’t appear in the list, the %1 isn’t recognizing it at all, not just the app.", args: ["\(DeviceWord.brand)"]), symbol: "cable.connector")
                    tip(tr("AirPods מופיעים כשהם באוזניים ומחוברים. איכות ההקלטה דרכם נמוכה יותר מאשר במיקרופון חוטי.", "AirPods appear when they’re in your ears and connected. Recording quality through them is lower than through a wired microphone."), symbol: "airpodspro")
                }
                .font(.subheadline)
            }
            // Opened before captions ever set up the microphone, the list
            // would otherwise be empty until someone found the refresh button.
            .onAppear { viewModel.refreshInputs() }
            // Bluetooth can still be connecting. A new tap (even on the
            // same row), a route change or closing the sheet cancels this.
            .task(id: check) {
                settled = nil
                guard let check else { return }
                do { try await Task.sleep(until: attempt.settleAt, clock: .continuous) } catch { return }
                guard !Task.isCancelled, check == switchCheck else { return }
                // The route callback and this timer can arrive together.
                if microphoneActive { viewModel.refreshInputs() }
                guard check == switchCheck, let warning = attempt.settle(check) else { return }
                settled = check
                Announcement.post(warning)
            }
            .accessibilityIdentifier("micPickerScreen")
            .navigationTitle(tr("בחירת מיקרופון", "Choose microphone"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("סגירה", "Close")) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        viewModel.refreshInputs()
                    } label: {
                        Label(tr("רענון", "Refresh"), systemImage: "arrow.clockwise")
                    }
                }
            }
        }
    }

    private func choice(_ input: AudioInputDescriptor) -> some View {
        let isSelected = input.uid == viewModel.selectedInputUID
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                attempt.tap(input)
                viewModel.selectInput(uid: input.uid)
            } label: {
                InputRow(input: input, isSelected: isSelected)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            if isSelected && microphoneActive {
                LiveInputMeter(viewModel: viewModel)
                    .padding(.bottom, 4)
            }
        }
        .accessibilityElement(children: .contain)
        .listRowBackground(isSelected ? OzenPalette.teal.opacity(contrast == .increased ? 0.18 : 0.09) : nil)
    }

    private var meterNote: some View {
        VStack(alignment: .leading, spacing: 8) {
            if microphoneActive {
                Text(tr("דברו ובדקו שהפס זז. אם הוא לא זז, המיקרופון שנבחר לא קולט כלום.", "Speak and watch the bar move. If it doesn’t move, the selected microphone isn’t hearing anything."))
            } else if !viewModel.availableInputs.isEmpty {
                Text(tr("מד העוצמה פועל רק בזמן ההאזנה.", "The meter is only active while listening."))
            }
            if viewModel.selectedInput != nil {
                if microphoneActive {
                    Text(tr("המיקרופון המסומן הוא זה שמקליט עכשיו. אוזניות או מיקרופון שיתחברו יופיעו כאן אוטומטית.", "The marked microphone is the one recording now. Headphones or a microphone that connect will appear here automatically."))
                } else if viewModel.settings.preferredInputUID == nil || viewModel.settings.preferredInputUID == viewModel.selectedInputUID {
                    Text(tr("המיקרופון המסומן הוא זה שהכתוביות ישתמשו בו. אוזניות או מיקרופון שיתחברו יופיעו כאן אוטומטית.", "The marked microphone is the one captions will use. Headphones or a microphone that connect will appear here automatically."))
                }
            }
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func tip(_ title: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if !dynamicTypeSize.isAccessibilitySize {
                Image(systemName: symbol)
                    .foregroundStyle(.secondary)
                    .frame(width: 28)
                    .accessibilityHidden(true)
            }
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    static func icon(for type: AudioPortType) -> String {
        switch type {
        case .builtInMic: return "iphone"
        case .bluetooth: return "airpodspro"
        case .wired: return "headphones"
        case .usb: return "cable.connector"
        case .hearingAid: return "ear"
        case .remoteMic: return "mic.badge.plus"
        case .other: return "mic"
        }
    }

    static func typeName(for type: AudioPortType) -> String {
        switch type {
        case .builtInMic: return tr("מובנה", "Built-in")
        case .bluetooth: return "Bluetooth"
        case .wired: return tr("חוטי", "Wired")
        case .usb: return "USB"
        case .hearingAid: return tr("מכשיר שמיעה", "Hearing aid")
        case .remoteMic: return tr("מיקרופון מרוחק", "Remote microphone")
        case .other: return tr("אחר", "Other")
        }
    }

    /// What fits in the control bar: the system's own name for the port
    /// is fine for accessories ("Grandma's AirPods"), but the built-in one
    /// is called "iPhone Microphone", which is too long and says nothing.
    static func shortName(for input: AudioInputDescriptor) -> String {
        switch input.portType {
        case .builtInMic: return DeviceWord.brand
        default: return input.portName
        }
    }
}

private struct InputRow: View {
    let input: AudioInputDescriptor
    let isSelected: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    name
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        type
                        selection
                    }
                }
            } else {
                HStack(spacing: 12) {
                    Image(systemName: MicPickerView.icon(for: input.portType))
                        .font(.title3)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        name
                        type
                    }
                    selection
                }
            }
        }
        .multilineTextAlignment(.leading)
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var name: some View {
        Text(input.portName)
            .font(.body.weight(isSelected ? .semibold : .regular))
    }

    private var type: some View {
        Text(MicPickerView.typeName(for: input.portType))
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var selection: some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            .foregroundStyle(isSelected ? AnyShapeStyle(ReadableColor.readable(.green)) : AnyShapeStyle(.secondary))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isSelected)
            .font(.title2)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .fixedSize()
            .accessibilityHidden(true)
    }
}

/// Keep frequent level changes local to the meter in both sheets.
struct LiveInputMeter: View {
    let viewModel: LiveCaptionViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tr("עוצמת קליטה", "Input level"))
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            LevelMeter(level: viewModel.inputLevel, isActive: true)
                .id(viewModel.selectedInputUID)
        }
    }
}

struct LevelMeter: View {
    let level: Float
    let isActive: Bool
    @State private var window = PeakWindow()
    @State private var lastSecond: Float = 0
    @State private var spokenLevel: String?
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .body) private var meterHeight: CGFloat = 16
    private static let tickWidth: CGFloat = 2

    static func peakTickOffset(width: CGFloat, peak: Float, rightToLeft: Bool) -> CGFloat {
        let distance = max(0, min(width - tickWidth, width * CGFloat(peak) - tickWidth / 2))
        return rightToLeft ? -distance : distance
    }

    struct PeakWindow {
        private(set) var peak: Float = 0
        private(set) var latest: Float = 0
        private(set) var rising = false

        mutating func hear(_ level: Float) {
            rising = level > latest
            latest = level
            peak = max(peak, level)
        }

        mutating func finishSecond() -> Float {
            defer { peak = 0 }
            return max(peak, latest)
        }
    }

    var body: some View {
        let shown = isActive ? (reduceMotion ? lastSecond : window.latest) : 0
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                LevelMarks()
                    .fill(Color.primary.opacity(contrast == .increased ? 0.65 : 0.32))
                    .frame(height: geometry.size.height / 4)
                LevelMarks()
                    .fill(signalColors)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: geometry.size.width * CGFloat(shown))
                            .animation(reduceMotion ? nil : .easeOut(duration: window.rising ? 0.055 : 0.16), value: shown)
                    }
                if isActive && !reduceMotion && window.peak > shown {
                    Rectangle()
                        .fill(Color.primary)
                        .frame(width: Self.tickWidth)
                        .offset(x: Self.peakTickOffset(width: geometry.size.width, peak: window.peak, rightToLeft: layoutDirection == .rightToLeft))
                }
            }
        }
        .frame(height: min(28, max(16, meterHeight)))
        .wantsLiveInputLevel()
        .onChange(of: level) { _, value in
            guard isActive else { return }
            window.hear(value)
        }
        // VoiceOver and Reduce Motion get the loudest sample once a second.
        // Advance even through repeated zeroes, when onChange stops firing.
        .task(id: isActive) {
            // A route change can leave the previous input's value in level.
            // Start silent until the next change from the audio layer.
            window = PeakWindow()
            lastSecond = 0
            spokenLevel = Self.spoken(0)
            guard isActive else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                lastSecond = window.finishSecond()
                spokenLevel = Self.spoken(lastSecond)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("עוצמת קליטה", "Input level"))
        .accessibilityValue(spokenLevel ?? Self.spoken(0))
    }

    private static func spoken(_ level: Float) -> String {
        let percent = NumberText.numeral(Int((level * 100).rounded()))
        return tr("%1 אחוז", "%1 percent", args: ["\(percent)"])
    }

    private var signalColors: LinearGradient {
        let teal = colorScheme == .light ? Color(red: 0, green: 0.41, blue: 0.45) : Color.teal
        let green = Color.green.readable(on: colorScheme)
        return LinearGradient(stops: [
            .init(color: teal, location: 0),
            .init(color: green, location: 0.52),
            .init(color: green, location: 0.82),
            .init(color: Color.orange.readable(on: colorScheme), location: 0.88)
        ], startPoint: .leading, endPoint: .trailing)
    }
}

/// Separate marks distinguish sound from the recording's solid time bar.
private struct LevelMarks: Shape {
    nonisolated func path(in rect: CGRect) -> Path {
        let count = max(1, Int(rect.width / 10))
        let step = rect.width / CGFloat(count)
        var path = Path()
        for index in 0..<count {
            let x = rect.minX + step * (CGFloat(index) + 0.15)
            let mark = CGRect(x: x, y: rect.minY, width: step * 0.7, height: rect.height)
            path.addRoundedRect(in: mark, cornerSize: CGSize(width: 2, height: 2))
        }
        return path
    }
}
