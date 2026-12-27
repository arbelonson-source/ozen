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
        case .engineOptions: "gearshape"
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
            choices([.display, .alerts, .speech, .spokenLanguage, .appLanguage, .history])
            Divider()
            choices([.engine, .engineOptions(engine), .vocabulary, .speakers, .behavior, .shortcuts, .maintenance, .about])
        } label: {
            Label(tr("חלקי ההגדרות", "Settings sections"), systemImage: "list.bullet")
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
        }
        .menuOrder(.fixed)
        .accessibilityIdentifier("settingsSections")
    }
}
