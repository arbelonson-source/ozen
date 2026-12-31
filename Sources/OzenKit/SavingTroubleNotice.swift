import Foundation

public struct SavingTroubleNotice: Sendable, Equatable {
    public private(set) var isFailing = false
    public private(set) var settingsUnreadable = false
    public private(set) var onlyUnreadable = false
    private var isDismissed = false
    private var settingsWereReset = false
    private var isResetDismissed = false

    public init() {}

    public var shouldShow: Bool { isFailing ? !isDismissed : showsReset && !isResetDismissed }

    private var showsReset: Bool { settingsWereReset && !isFailing }

    public mutating func update(settingsFailed: Bool, historyFailed: Bool, settingsUnreadable: Bool = false, settingsWereReset: Bool = false) {
        self.settingsWereReset = settingsWereReset
        let failing = settingsFailed || historyFailed || settingsUnreadable
        if !failing { isDismissed = false }
        isFailing = failing
        self.settingsUnreadable = settingsUnreadable && !historyFailed
        onlyUnreadable = self.settingsUnreadable && !settingsFailed
    }

    public var shownTitle: String {
        if showsReset { return Self.resetTitle }
        return onlyUnreadable ? Self.unreadableSettingsTitle : Self.title
    }

    public var shownDetail: String {
        if showsReset { return Self.resetDetail }
        return settingsUnreadable ? Self.unreadableSettingsDetail : Self.detail
    }

    public var spoken: String? { shouldShow ? shownTitle + ". " + shownDetail : nil }

    public mutating func dismiss() {
        if showsReset {
            isResetDismissed = true
        } else {
            isDismissed = true
        }
    }

    public static var resetTitle: String { tr("ההגדרות אופסו", "Settings were reset") }

    public static var resetDetail: String {
        tr(
            "לא ניתן היה לפתוח את ההגדרות השמורות. כדאי לבדוק את הקולות וההתראות. ייתכן ששוב יופיעו כתוביות של קולות שהוסתרו.",
            "Ozen couldn’t open your saved settings. Check voices and alerts. Hidden voices may appear in captions again."
        )
    }

    public static var title: String { tr("השמירה בטלפון נכשלה", "Saving on the phone failed") }
    public static var detail: String {
        tr(
            "כנראה שהטלפון מלא. שיחות והגדרות חדשות לא יישמרו עד שיתפנה מקום. בקשו ממי שעוזר לכם עם הטלפון לפנות מקום (הגדרות ← כללי ← אחסון ב-%1).",
            "The phone is probably full. New conversations and settings won’t be saved until space frees up. Ask whoever helps you with the phone to free some (Settings → General → %1 Storage).",
            args: ["\(DeviceWord.brand)"]
        )
    }

    public static var unreadableSettingsTitle: String { tr("כרגע אי אפשר לקרוא את ההגדרות השמורות", "Saved settings can’t be read right now") }

    public static var unreadableSettingsDetail: String {
        tr(
            "האפליקציה לא מצליחה לקרוא כרגע את ההגדרות השמורות. הן לא אבדו: עד שאפשר יהיה לקרוא אותן, האפליקציה משתמשת בהגדרות הרגילות. שינויים שעושים עכשיו נשארים כל עוד האפליקציה פתוחה, ונשמרים עם השינוי הבא כשאפשר יהיה לקרוא אותן.",
            "Ozen can’t read its saved settings right now. They aren’t lost: until it can, Ozen uses the standard settings. Changes made now stay while Ozen is open, and are saved with the next change once it can read them."
        )
    }
}
