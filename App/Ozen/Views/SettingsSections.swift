import SwiftUI
import OzenKit

enum SettingsSection: Hashable {
    case display, alerts, calls, speech, spokenLanguage, appLanguage, history
    case engine, engineOptions(TranscriptionEngineKind), vocabulary, speakers, behavior, shortcuts, maintenance, about

    var title: String {
        switch self {
        case .display: tr("תצוגה", "Display")
        case .alerts: tr("התראות", "Alerts")
        case .calls: CallText.section
        case .speech: tr("הקראה בקול של מה שמקלידים", "Say something (type to speak)")
        case .spokenLanguage: tr("שפת הדיבור", "Spoken language")
        case .appLanguage: tr("שפת האפליקציה", "App language")
        case .history: tr("היסטוריה", "History")
        case .engine: tr("מנוע תמלול", "Transcription engine")
        case .engineOptions(let kind): kind.displayName
        case .vocabulary: tr("שמות ומילים מיוחדות", "Names and special words")
        case .speakers: tr("דוברים שמורים", "Saved speakers")
        case .behavior: tr("התנהגות", "Behavior")
        case .shortcuts: tr("Siri וקיצורים", "Siri and shortcuts")
        case .maintenance: tr("תחזוקה", "Maintenance")
        case .about: tr("אודות", "About")
        }
    }

    var symbol: String {
        switch self {
        case .display: "textformat.size"
        case .alerts: "bell"
        case .calls: "phone"
        case .speech: "speaker.wave.2"
        case .spokenLanguage: "waveform"
        case .appLanguage: "globe"
        case .history: "clock.arrow.circlepath"
        case .engine: "cpu"
        case .engineOptions(.whisperKit): "internaldrive"
        case .engineOptions(.appleSpeech): "waveform.circle"
        case .engineOptions(.cloud): "cloud"
        case .engineOptions(.homeServer): "desktopcomputer"
        case .vocabulary: "character.book.closed"
        case .speakers: "person.2"
        case .behavior: "slider.horizontal.3"
        case .shortcuts: "square.stack.3d.up"
        case .maintenance: "wrench.and.screwdriver"
        case .about: "info.circle"
        }
    }
}

struct SettingsSectionsMenu: View {
    let engine: TranscriptionEngineKind
    let jump: (SettingsSection) -> Void
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var textSize

    private func choices(_ sections: [SettingsSection]) -> some View {
        ForEach(sections, id: \.self) { section in
            Button {
                jump(section)
            } label: {
                Label(section.title, systemImage: section.symbol)
            }
        }
    }

    var body: some View {
        Menu {
            choices([.display, .alerts, .calls, .speech, .spokenLanguage, .appLanguage, .history])
            Divider()
            choices([.engine, .engineOptions(engine), .vocabulary, .speakers])
            Divider()
            choices([.behavior, .shortcuts, .maintenance, .about])
        } label: {
            let label = Label(tr("חלקי ההגדרות", "Settings sections"), systemImage: "list.bullet")
            if horizontalSizeClass == .regular && textSize <= .large {
                label.labelStyle(.titleAndIcon)
                    .frame(minHeight: 44)
            } else {
                label.labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
            }
        }
        .menuOrder(.fixed)
        .accessibilityIdentifier("settingsSections")
    }
}

struct SettingsThemePicker: View {
    @Binding var selection: DisplayPreferences.Theme
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var ring

    private let themes = DisplayPreferences.Theme.allCases
    private var title: String { tr("צבעים", "Colors") }

    var body: some View {
        if textSize.isAccessibilitySize {
            Text(title).accessibilityAddTraits(.isHeader)
            ForEach(themes, id: \.self) { theme in
                choice(theme, columns: 1)
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                SettingsValueLabel(
                    title: title,
                    value: CaptionTheme.name(for: selection),
                    alternatives: themes.map { CaptionTheme.name(for: $0) }
                )
                .accessibilityElement(children: .combine)
                ViewThatFits(in: .horizontal) {
                    swatches(columns: themes.count)
                    swatches(columns: 3)
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.32), value: selection)
            }
            .padding(.vertical, 4)
        }
    }

    private func swatches(columns: Int) -> some View {
        let rows = (themes.count + columns - 1) / columns
        return Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(0..<rows, id: \.self) { row in
                GridRow {
                    ForEach(themes.dropFirst(row * columns).prefix(columns), id: \.self) { theme in
                        choice(theme, columns: columns)
                    }
                }
            }
        }
    }

    private func choice(_ theme: DisplayPreferences.Theme, columns: Int) -> some View {
        let selected = theme == selection
        let showsName = columns == 1
        let name = CaptionTheme.name(for: theme)
        return Button {
            selection = theme
        } label: {
            HStack(spacing: 12) {
                ThemeSwatch(theme: theme)
                    .padding(5)
                    .frame(width: showsName ? 58 : nil, height: 58)
                    .frame(minWidth: 58)
                    .overlay {
                        if selected {
                            selectionRing
                                .matchedGeometryEffect(id: columns, in: ring)
                        }
                    }
                    .accessibilityHidden(true)
                if showsName {
                    Text(name)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("settingsTheme-\(theme.rawValue)")
    }

    private var selectionRing: some View {
        RoundedRectangle(cornerRadius: 15, style: .continuous)
            .strokeBorder(OzenPalette.sheen, lineWidth: 2.5)
            .overlay(alignment: .topTrailing) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18, weight: .bold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color(uiColor: .systemBackground), OzenPalette.teal)
                    .background(Color(uiColor: .systemBackground), in: Circle())
            }
            .allowsHitTesting(false)
    }
}

private struct ThemeSwatch: View {
    let theme: DisplayPreferences.Theme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        // Following the phone can look identical to an explicit choice.
        // Show both halves with the same lettering and number accent.
        sample(theme == .matchPhone ? .dark : theme)
            .overlay {
                if theme == .matchPhone {
                    sample(.light)
                        .mask {
                            HStack(spacing: 0) {
                                Color.clear
                                Color.black
                            }
                        }
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.8 : 0.28)))
    }

    private func sample(_ option: DisplayPreferences.Theme) -> some View {
        let look = CaptionTheme(option, contrast: contrast)
        return VStack(spacing: 4) {
            Image(systemName: "textformat")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(look.text)
            HStack(spacing: 2) {
                Capsule().fill(look.text).frame(width: 18)
                Capsule().fill(look.numberText).frame(width: 10)
            }
            .frame(height: 3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(look.background)
    }
}
