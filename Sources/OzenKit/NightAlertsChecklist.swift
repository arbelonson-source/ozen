public enum NightAlertsChecklist {
    public enum Authorization: Sendable, Equatable {
        case notDetermined, denied, authorized, provisional, ephemeral
    }

    public enum Setting: Sendable, Equatable {
        case notSupported, disabled, enabled
    }

    public enum Summary: Sendable, Equatable {
        case allSet, checkNotifications
    }

    public enum Notifications: Sendable, Equatable {
        case allowed, notAsked, off, hidden, hiddenWhenLocked, quietUnlockedOnly, quiet, provisional, offInOzen
    }

    public static func notificationsAllowed(authorization: Authorization, alerts _: Setting, lockScreen: Setting = .enabled) -> Bool {
        switch authorization {
        case .notDetermined, .denied, .provisional: return false
        case .authorized, .ephemeral: return lockScreen == .enabled
        }
    }

    public static func notifications(authorization: Authorization, alerts: Setting, lockScreen: Setting = .enabled, sound: Setting = .enabled, ozenAlerts: Bool = true) -> Notifications {
        if !ozenAlerts { return .offInOzen }
        if authorization == .notDetermined { return .notAsked }
        if authorization == .denied { return .off }
        if authorization == .provisional { return .provisional }
        if notificationsAllowed(authorization: authorization, alerts: alerts, lockScreen: lockScreen) {
            return sound == .enabled ? .allowed : .quiet
        }
        guard alerts == .enabled else { return .hidden }
        return sound == .enabled ? .hiddenWhenLocked : .quietUnlockedOnly
    }

    public static func summary(authorization: Authorization, alerts: Setting, lockScreen: Setting = .enabled, sound: Setting = .enabled, ozenAlerts: Bool = true) -> Summary {
        notifications(authorization: authorization, alerts: alerts, lockScreen: lockScreen, sound: sound, ozenAlerts: ozenAlerts) == .allowed ? .allSet : .checkNotifications
    }
}
