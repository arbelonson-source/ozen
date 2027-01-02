import SwiftUI
import OzenKit

enum SettingsSection: Hashable {
    case display, alerts, speech, spokenLanguage, appLanguage, history
    case engine, engineOptions(TranscriptionEngineKind), vocabulary, speakers, behavior, shortcuts, maintenance, about

    var title: String {
        switch self {
        case .display: tr("תצוגה", "Display")
        case .alerts: tr("התראות", "Alerts")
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
    @Environment(\.ozenDisplay) private var display
    @Environment(\.colorSchemeContrast) private var contrast
    let jump: (SettingsSection) -> Void
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var textSize

    private func choices(_ sections: [SettingsSection]) -> some View {
        ForEach(sections, id: \.self) { section in
            Button {
                jump(section)
            } label: {
                Text(section.title)
            }
            .accessibilityIdentifier("settingsSection-\(section)")
        }
    }

    var body: some View {
        let strong = display.usesHighContrastButtons(system: contrast == .increased)
        Menu {
            choices([.display, .alerts, .speech, .spokenLanguage, .appLanguage, .history])
            Divider()
            choices([.engine, .engineOptions(engine), .vocabulary, .speakers])
            Divider()
            choices([.behavior, .shortcuts, .maintenance, .about])
        } label: {
            Text(tr("תפריט", "Menu"))
                .font(.subheadline)
                .bold(strong)
        }
        .buttonStyle(OzenButtonStyle(kind: .toolbar))
        .fixedSize()
        .menuOrder(.fixed)
        .accessibilityLabel(spokenButton(tr("תפריט", "Menu"), tr("חלקי ההגדרות", "Settings sections")))
        .accessibilityIdentifier("settingsSections")
    }
}

struct SettingsThemePicker: View {
    @Binding var selection: DisplayPreferences.Theme

    var body: some View {
        let title = tr("צבעים", "Colors")
        NavigationLink {
            List(DisplayPreferences.Theme.allCases, id: \.self) { theme in
                let name = CaptionTheme.name(for: theme)
                let selected = theme == selection
                Button {
                    selection = theme
                } label: {
                    HStack {
                        Text(name).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Image(systemName: "checkmark")
                            .opacity(selected ? 1 : 0)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(OzenButtonStyle(kind: .row, height: 48))
                .accessibilityLabel(name)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("settingsTheme-\(theme.rawValue)")
            }
            .accessibilityIdentifier("themeChoices")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        } label: {
            LabeledContent(title, value: CaptionTheme.name(for: selection))
                .ozenRowLabel()
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 44)
        }
        .accessibilityIdentifier("themePicker")
    }
}
