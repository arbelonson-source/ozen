import SwiftUI
import OzenKit

/// Explicit input selection — the single most concrete gap in the apps
/// this replaces. Every available input is listed and tappable, nothing is
/// hidden behind an automatic default, and a live level meter shows
/// whether the selected mic is actually hearing anything.
struct MicPickerView: View {
    let viewModel: LiveCaptionViewModel
    @Environment(\.dismiss) private var dismiss
    /// The microphone last tapped; the warning follows whether the phone
    /// is recording from it (see `MicSwitchCheck`).
    @State private var tapped: AudioInputDescriptor?

    private var switchWarning: String? {
        Self.warning(tapped: tapped, selected: viewModel.selectedInput, listening: viewModel.captionsAreRunning)
    }

    static func warning(tapped: AudioInputDescriptor?, selected: AudioInputDescriptor?, listening: Bool) -> String? {
        guard let tapped, tapped.uid != selected?.uid else { return nil }
        guard listening, let selected else {
            return tr("הטלפון לא עבר ל־״%1״. נסו לחבר אותו מחדש.", "The phone did not switch to “%1”. Try reconnecting it.", args: ["\(tapped.portName)"])
        }
        return MicSwitchCheck.warning(tapped: tapped, recording: selected)
    }

    var body: some View {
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
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("noMicrophonesMessage")
                        Button {
                            viewModel.refreshInputs()
                        } label: {
                            Label(tr("רענון", "Refresh"), systemImage: "arrow.clockwise")
                        }
                        .accessibilityIdentifier("noMicrophonesRefresh")
                    }
                    ForEach(viewModel.availableInputs) { input in
                        let isSelected = input.uid == viewModel.selectedInputUID
                        Button {
                            let before = switchWarning
                            tapped = input
                            viewModel.selectInput(uid: input.uid)
                            // The same refusal again isn't a change, so
                            // the announcement below wouldn't repeat it.
                            if let warning = switchWarning, warning == before {
                                Announcement.post(warning)
                            }
                        } label: {
                            InputRow(input: input, isSelected: isSelected)
                        }
                        .foregroundStyle(.primary)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                    if let switchWarning {
                        Label(switchWarning, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.readable(.orange))
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } header: {
                    Text(tr("מיקרופונים זמינים", "Available microphones"))
                } footer: {
                    // With none listed, nothing is marked or recording; the
                    // message above already says what to connect.
                    if viewModel.selectedInput != nil {
                        if viewModel.captionsAreRunning {
                            Text(tr("המיקרופון המסומן הוא זה שמקליט עכשיו. אוזניות או מיקרופון שיתחברו יופיעו כאן אוטומטית.", "The marked microphone is the one recording now. Headphones or a microphone that connect will appear here automatically."))
                        } else if viewModel.settings.preferredInputUID == nil || viewModel.settings.preferredInputUID == viewModel.selectedInputUID {
                            Text(tr("המיקרופון המסומן הוא זה שהכתוביות ישתמשו בו. אוזניות או מיקרופון שיתחברו יופיעו כאן אוטומטית.", "The marked microphone is the one captions will use. Headphones or a microphone that connect will appear here automatically."))
                        }
                    }
                }

                Section(tr("עוצמת קליטה", "Input level")) {
                    VStack(alignment: .leading, spacing: 12) {
                        if viewModel.captionsAreRunning {
                            // A new input must not inherit the last microphone's peak.
                            LevelMeter(level: viewModel.inputLevel, isActive: true)
                                .id(viewModel.selectedInputUID)
                            Text(tr("דברו ובדקו שהפס זז. אם הוא לא זז, המיקרופון שנבחר לא קולט כלום.", "Speak and watch the bar move. If it doesn’t move, the selected microphone isn’t hearing anything."))
                        } else {
                            Text(tr("מד העוצמה פועל רק בזמן ההאזנה.", "The meter is only active while listening."))
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }

                Section(tr("טיפים", "Tips")) {
                    Label {
                        Text(tr("מיקרופון USB‑C צריך להיות מסוג ״USB Audio״ (כמו רוב מיקרופוני הדש). אם הוא לא מופיע ברשימה, ה־%1 עצמו לא מזהה אותו, ולא רק האפליקציה.", "A USB‑C microphone needs to be of the “USB Audio” type (like most lapel mics). If it doesn’t appear in the list, the %1 isn’t recognizing it at all, not just the app.", args: ["\(DeviceWord.brand)"]))
                    } icon: {
                        Image(systemName: "cable.connector")
                    }
                    Label {
                        Text(tr("AirPods מופיעים כשהם באוזניים ומחוברים. איכות ההקלטה דרכם נמוכה יותר מאשר במיקרופון חוטי.", "AirPods appear when they’re in your ears and connected. Recording quality through them is lower than through a wired microphone."))
                    } icon: {
                        Image(systemName: "airpodspro")
                    }
                }
                .font(.footnote)
            }
            // Opened before captions ever set up the microphone, the list
            // would otherwise be empty until someone found the refresh button.
            .onAppear { viewModel.refreshInputs() }
            // Refused at the tap, or taken back seconds later: VoiceOver
            // focus stays on the row, which just doesn't become selected,
            // and nothing else told a VoiceOver or braille user.
            .onChange(of: switchWarning) { _, warning in
                if let warning { Announcement.post(warning) }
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

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if !dynamicTypeSize.isAccessibilitySize {
                Image(systemName: MicPickerView.icon(for: input.portType))
                    .accessibilityHidden(true)
                    .font(.title3)
                    .frame(width: 28)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(input.portName)
                    .font(.body.weight(isSelected ? .semibold : .regular))
                Text(MicPickerView.typeName(for: input.portType))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .accessibilityHidden(true)
                .foregroundStyle(isSelected ? AnyShapeStyle(ReadableColor.readable(.green)) : AnyShapeStyle(.secondary))
                .font(.title3)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// A plain horizontal level bar with a peak-hold tick, refreshed as fast
/// as the audio layer publishes (about 20 Hz). It asks the audio layer for
/// the level only while it is on screen.
struct LevelMeter: View {
    let level: Float
    let isActive: Bool
    @State private var peak: Float = 0
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let tickWidth: CGFloat = 2

    static func peakTickOffset(width: CGFloat, peak: Float, rightToLeft: Bool) -> CGFloat {
        let distance = max(0, min(width - tickWidth, width * CGFloat(peak) - tickWidth / 2))
        return rightToLeft ? -distance : distance
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.secondary.opacity(0.2))
                Capsule()
                    .fill(.readable(isActive ? meterColor : Color.secondary))
                    .frame(width: geometry.size.width * CGFloat(isActive ? level : 0))
                    .animation(reduceMotion ? nil : .linear(duration: 0.05), value: level)
                if isActive && peak > 0 {
                    Rectangle()
                        .fill(Color.primary.opacity(0.7))
                        .frame(width: Self.tickWidth)
                        .offset(x: Self.peakTickOffset(width: geometry.size.width, peak: peak, rightToLeft: layoutDirection == .rightToLeft))
                }
            }
        }
        .frame(height: 14)
        .wantsLiveInputLevel()
        .onChange(of: level) { _, newLevel in
            if newLevel >= peak {
                peak = newLevel
            } else {
                peak = max(newLevel, peak - 0.02)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("עוצמת קליטה", "Input level"))
        .accessibilityValue(tr("%1 אחוז", "%1 percent", args: ["\(Int(level * 100))"]))
    }

    private var meterColor: Color {
        switch level {
        case ..<0.15: return .gray
        case ..<0.85: return .green
        default: return .orange
        }
    }
}
