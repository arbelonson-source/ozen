import SwiftUI
import OzenKit

struct NightAlertsView: View {
    @Binding var access: NightAlertsAccess
    @Binding var ozenAlerts: Bool
    @Binding var sounds: SoundAlertPreferences
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    private var notifications: NightAlertsChecklist.Notifications {
        NightAlertsChecklist.notifications(authorization: access.authorization, alerts: access.alerts, lockScreen: access.lockScreen, sound: access.sound, ozenAlerts: ozenAlerts)
    }

    private var notificationsDone: Bool { notifications == .allowed }

    private var notificationsButton: String {
        switch notifications {
        case .notAsked: tr("לאשר התראות", "Approve notifications")
        case .offInOzen: tr("הפעלה", "Turn on")
        default: tr("פתיחת הגדרות הטלפון", "Open the phone’s settings")
        }
    }

    private var notificationsText: String {
        switch notifications {
        case .allowed:
            tr("אוזן יכולה להציג התראות גם כשהטלפון נעול.", "Ozen can show alerts on the locked phone.")
        case .notAsked:
            tr("אוזן עוד לא קיבלה אישור להציג התראות, ולכן כשהמסך כבוי לא תגיע שום התראה.", "Ozen hasn’t been allowed to show notifications yet, so no alert will arrive when the screen is off.")
        case .off:
            tr("ההתראות של אוזן כבויות בהגדרות הטלפון, ולכן כשהמסך כבוי לא תגיע שום התראה.", "Ozen’s notifications are turned off in the phone’s settings, so no alert will arrive when the screen is off.")
        case .hidden:
            NotificationReachText.hidden
        case .hiddenWhenLocked:
            NotificationReachText.hiddenWhenLocked
        case .quietUnlockedOnly:
            AwayAlertsNotice.detail(for: .quietUnlockedOnly)
        case .quiet:
            NotificationReachText.quiet
        case .provisional:
            NotificationReachText.provisional
        case .offInOzen:
            tr("האפשרות ״התראה בטלפון כשהמסך כבוי״ כבויה בהגדרות של אוזן, ולכן כשהמסך כבוי לא תגיע שום התראה.", "“Alert on phone when the screen is off” is turned off in Ozen’s settings, so no alert will arrive when the screen is off.")
        }
    }

    var body: some View {
        List {
            if let warning = NightAlertsChecklist.warning(sounds) {
                Section {
                    NightAlertStep(title: tr("צלילים בבית", "Sounds at home"), text: warning, image: "bell.slash", done: false)
                    if !sounds.isEnabled {
                        Toggle(tr("התראות על צלילים", "Sound alerts"), isOn: $sounds.isEnabled)
                    } else {
                        ForEach(NightAlertsChecklist.mutedDangers(sounds)) { event in
                            Button(tr("להפעיל: %1", "Turn on: %1", args: ["\(event.name)"])) {
                                sounds.setMuted(event.identifier, false)
                            }
                        }
                    }
                }
            }
            Section {
                NightAlertStep(
                    title: tr("התראות", "Notifications"),
                    text: notificationsText,
                    image: "bell.badge",
                    done: notificationsDone
                )
                if !notificationsDone {
                    Button(action: allowNotifications) {
                        Text(notificationsButton)
                            .font(.headline)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("nightAlertsOpenSettings")
                }
            }
            Section {
                if let advice = SoundAlertsView.focusAdvice(for: sounds, canNotify: notifications.canNotify) {
                    NightAlertStep(
                        title: tr("שינה ו״נא לא להפריע״", "Sleep and Do Not Disturb"),
                        text: advice,
                        image: "bed.double"
                    )
                }
                NightAlertStep(
                    title: tr("אור", "Light"),
                    text: FlashAlertsHint.nightChecklist(),
                    image: "flashlight.on.fill"
                )
                NightAlertStep(
                    title: tr("רטט", "Vibration"),
                    text: tr("בהגדרות ← צלילים ורטט אינטראקטיבי ← רטט אינטראקטיבי, בחרו ״להשמיע במצב שקט״, כדי שיהיה רטט גם במצב שקט.", "In Settings > Sounds & Haptics > Haptics, choose Play in Silent Mode, so the phone vibrates in Silent Mode too."),
                    image: "iphone.radiowaves.left.and.right"
                )
                NightAlertStep(
                    title: tr("טעינה ואפליקציה פתוחה", "Charging and keeping Ozen open"),
                    text: tr("השאירו את הטלפון בטעינה, קרוב אליכם. השאירו את אוזן פתוחה: סגירה שלה בחלון האפליקציות עוצרת את ההתראות.", "Keep the phone charging, near you. Leave Ozen open: swiping it away in the app switcher stops alerts."),
                    image: "battery.100.bolt"
                )
            }
            Section {
                NightAlertStep(
                    title: tr("ניסיון", "Try it"),
                    text: tr("נעלו את הטלפון וחכו להתראה.", "Lock the phone and wait for it."),
                    image: "lock.iphone"
                )
                if let warning = NightAlertsChecklist.warning(sounds) {
                    Text(warning).fixedSize(horizontal: false, vertical: true)
                }
                LockScreenTestButton()
                    .font(.headline)
                    .accessibilityIdentifier("nightAlertsTest")
            }
        }
        .ozenRows()
        .accessibilityIdentifier("nightAlertsScreen")
        .navigationTitle(tr("התראות במהלך הלילה", "Alerts through the night"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            access = await NightAlertsAccess.current()
        }
    }

    private func allowNotifications() {
        Task {
            if notifications == .offInOzen {
                ozenAlerts = true
                if access.authorization == .notDetermined {
                    _ = await AlertNotifier.shared.requestAuthorization()
                }
                access = await NightAlertsAccess.current()
            } else if access.authorization == .notDetermined {
                _ = await AlertNotifier.shared.requestAuthorization()
                access = await NightAlertsAccess.current()
            } else if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                openURL(url)
            }
        }
    }
}

struct NightAlertStep: View {
    let title: String
    let text: String
    let image: String
    var done: Bool? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if dynamicTypeSize.isAccessibilitySize {
                Text(title).font(.headline)
            } else {
                Text(title)
                    .font(.headline)
            }
            if let done {
                Text(
                    done ? tr("בוצע", "Item done") : tr("דורש טיפול", "Needs attention")
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(done ? OzenPalette.ink : OzenPalette.amber)
            }
            Text(text)
                .foregroundStyle(.readable(.secondary))
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
