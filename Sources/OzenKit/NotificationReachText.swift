import Foundation

public enum NotificationReachText {
    public static var off: String {
        tr(
            "ההתראות של אוזן כבויות בהגדרות הטלפון, ולכן כשהמסך כבוי לא תגיע שום התראה.",
            "Ozen’s notifications are turned off in the phone’s settings, so no alert will arrive when the screen is off."
        )
    }

    public static var hidden: String {
        tr(
            "ההתראות של אוזן מאושרות, אבל מסך הנעילה והבאנרים כבויים בהגדרות הטלפון, ולכן כשהמסך כבוי שום התראה לא תופיע.",
            "Ozen’s notifications are allowed, but the lock screen and banners are turned off in the phone’s settings, so no alert will show when the screen is off."
        )
    }

    public static var quiet: String {
        tr(
            "ההתראות של אוזן מגיעות בשקט, בלי צליל ורטט, ולכן קל לפספס התראה כשהמסך כבוי.",
            "Ozen’s notifications arrive quietly, without sound or vibration, so an alert is easy to miss when the screen is off."
        )
    }

    public static func summary(_ reach: NotificationReach?, working: Bool) -> String {
        switch reach {
        case .off?: return tr("כבויות בהגדרות של iOS", "Turned off in iOS Settings")
        case .hidden?: return tr("מאושרות, אבל לא מוצגות במסך הנעילה ובבאנרים", "Allowed, but not shown on the lock screen or as banners")
        case .quiet?: return tr("מאושרות, אבל מגיעות בשקט", "Allowed, but arrive quietly")
        case nil, .notAsked?: return tr("עוד לא נשאל", "Not asked yet")
        case .full?: return working ? tr("תקינות", "Working") : tr("השליחה האחרונה נכשלה", "Last one failed to send")
        }
    }
}
