public enum OnboardingNotificationAdvice {
    public static func message(_ reach: NotificationReach) -> String {
        switch reach {
        case .full: tr("ההתראות מאושרות", "Notifications approved")
        case .hidden, .provisional, .quiet, .unlockedOnly, .quietUnlockedOnly, .notAsked: AwayAlertsNotice.detail(for: reach)
        case .off: tr("ההתראות לא אושרו. אפשר לשנות את זה בהגדרות.", "No notifications. This can be changed in Settings.")
        }
    }

    public static func showsSettingsButton(allowed: Bool?) -> Bool {
        allowed == false
    }

    public static func statusOnReturn(current: NotificationReach?, known: NotificationReach?, fixtureForcesDenial: Bool) -> NotificationReach? {
        if fixtureForcesDenial { return .off }
        guard let current, current != .notAsked else { return known }
        return current
    }
}
