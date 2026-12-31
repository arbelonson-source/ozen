import Foundation

public enum AwayAlertsNotice {
    public static func blocked(awayAlertsOn: Bool, notificationsAllowed: Bool) -> Bool {
        awayAlertsOn && !notificationsAllowed
    }

    public static func title(for reach: NotificationReach) -> String {
        reach == .off ? title : tr("התראות", "Notifications")
    }

    public static func detail(for reach: NotificationReach) -> String {
        switch reach {
        case .hidden: NotificationReachText.hidden
        case .provisional: NotificationReachText.provisional
        case .quiet: NotificationReachText.quiet
        case .unlockedOnly: NotificationReachText.hiddenWhenLocked
        case .quietUnlockedOnly: NotificationReachText.hiddenWhenLocked + " " + NotificationReachText.quiet
        case .notAsked: tr("אוזן עוד לא קיבלה אישור להציג התראות, ולכן כשהמסך כבוי לא תגיע שום התראה.", "Ozen hasn’t been allowed to show notifications yet, so no alert will arrive when the screen is off.")
        case .off: detail
        case .full: ""
        }
    }

    public static var title: String {
        tr("ההתראות כבויות", "Notifications are off")
    }

    public static var detail: String {
        tr(
            "התראות לא יגיעו אליכם כשאוזן לא על המסך. הקישו כדי לפתוח את הגדרות הטלפון.",
            "Alerts won’t reach you when Ozen isn’t on the screen. Tap to open the phone’s settings."
        )
    }
}
