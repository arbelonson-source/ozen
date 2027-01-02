import SwiftUI
import UserNotifications
import OzenKit

struct NightAlertsRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @Binding var ozenAlerts: Bool
    @Binding var sounds: SoundAlertPreferences
    @State private var access = NightAlertsAccess()

    private var value: String {
        switch access.summary(ozenAlerts: ozenAlerts, sounds: sounds) {
        case .allSet: tr("הכול מוכן", "All set")
        case .checkNotifications: tr("בדקו את ההתראות", "Check notifications")
        case .checkSounds(let warning): warning
        }
    }

    private var title: String { tr("התראות במהלך הלילה", "Alerts through the night") }

    var body: some View {
        NavigationLink {
            NightAlertsView(access: $access, ozenAlerts: $ozenAlerts, sounds: $sounds)
        } label: {
            if dynamicTypeSize.isAccessibilitySize || NightAlertsChecklist.warning(sounds) != nil {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                    Text(value).foregroundStyle(.secondary)
                }
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                LabeledContent {
                    Text(value).foregroundStyle(.secondary)
                } label: {
                    Text(title)
                }
            }
        }
        .ozenRowLabel()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("nightAlertsRow")
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            access = await NightAlertsAccess.current()
        }
    }
}

struct NightAlertsAccess {
    var authorization = NightAlertsChecklist.Authorization.notDetermined
    var alerts = NightAlertsChecklist.Setting.enabled
    var lockScreen = NightAlertsChecklist.Setting.enabled
    var sound = NightAlertsChecklist.Setting.enabled

    func summary(ozenAlerts: Bool, sounds: SoundAlertPreferences) -> NightAlertsChecklist.Summary {
        NightAlertsChecklist.summary(authorization: authorization, alerts: alerts, lockScreen: lockScreen, sound: sound, ozenAlerts: ozenAlerts, sounds: sounds)
    }

    static func current() async -> NightAlertsAccess {
        var access = NightAlertsAccess()
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: access.authorization = .notDetermined
        case .denied: access.authorization = .denied
        case .provisional: access.authorization = .provisional
        case .ephemeral: access.authorization = .ephemeral
        default: access.authorization = .authorized
        }
        access.alerts = settings.alertSetting == .enabled && settings.alertStyle != .none ? .enabled : .disabled
        switch settings.lockScreenSetting {
        case .notSupported: access.lockScreen = .notSupported
        case .disabled: access.lockScreen = .disabled
        default: access.lockScreen = .enabled
        }
        switch settings.soundSetting {
        case .notSupported: access.sound = .notSupported
        case .disabled: access.sound = .disabled
        default: access.sound = .enabled
        }
        return access
    }
}
