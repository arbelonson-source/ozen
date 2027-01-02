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
            "ההתראות של אוזן מאושרות, אבל ההצגה שלהן במסך הנעילה וכבאנרים כבויה בהגדרות הטלפון, ולכן כשהמסך כבוי שום התראה לא תופיע.",
            "Ozen’s notifications are allowed, but the lock screen and banners are turned off in the phone’s settings, so no alert will show when the screen is off."
        )
    }

    public static var provisional: String {
        tr(
            "ההתראות של אוזן מופיעות בשקט במרכז העדכונים בלבד. הן לא יופיעו במסך הנעילה או כבאנרים.",
            "Ozen’s notifications appear quietly in Notification Center only. They won’t show on the lock screen or as banners."
        )
    }

    public static var hiddenWhenLocked: String {
        tr("בהגדרות הטלפון, ההתראות של אוזן לא מוצגות במסך הנעילה, ולכן כשהטלפון נעול לא תראו אותן.", "In the phone’s settings, Ozen’s notifications are hidden on the Lock Screen, so you won’t see them while the phone is locked.")
    }

    public static var quiet: String {
        tr(
            "ההתראות של אוזן מגיעות בשקט, בלי צליל ורטט, ולכן קל לפספס התראה כשהמסך כבוי.",
            "Ozen’s notifications arrive quietly, without sound or vibration, so an alert is easy to miss when the screen is off."
        )
    }

    public static func summary(_ reach: NotificationReach?, working: Bool) -> String {
        let failed = tr("השליחה האחרונה נכשלה", "Last one failed to send")
        switch reach {
        case .off?: return tr("כבויות בהגדרות של iOS", "Turned off in iOS Settings")
        case .hidden?:
            let status = tr("מאושרות, אבל לא מוצגות במסך הנעילה ובבאנרים", "Allowed, but not shown on the lock screen or as banners")
            return working ? status : status + " · " + failed
        case .unlockedOnly?, .quietUnlockedOnly?:
            let status = reach == .quietUnlockedOnly ? hiddenWhenLocked + " " + quiet : hiddenWhenLocked
            return working ? status : status + " · " + failed
        case .provisional?, .quiet?:
            let status = reach == .provisional ? provisional : tr("מאושרות, אבל מגיעות בשקט", "Allowed, but arrive quietly")
            return working ? status : status + " · " + failed
        case nil, .notAsked?: return tr("עוד לא ביקשנו אישור", "Not asked yet")
        case .full?: return working ? tr("תקינות", "Working") : failed
        }
    }
}
