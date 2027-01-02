public enum NightAlertsChecklist {
    public enum Authorization: Sendable, Equatable {
        case notDetermined, denied, authorized, provisional, ephemeral
    }

    public enum Setting: Sendable, Equatable {
        case notSupported, disabled, enabled
    }

    public enum Summary: Sendable, Equatable {
        case allSet, checkNotifications, checkSounds(String)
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

    public static func mutedDangers(_ sounds: SoundAlertPreferences) -> [SoundEvent] {
        guard !sounds.mutedIdentifiers.isEmpty else { return [] }
        return SoundEventCatalog.listed.filter { $0.importance == .critical && sounds.isMuted($0.identifier) }
    }

    public static func warning(_ sounds: SoundAlertPreferences) -> String? {
        var names = mutedDangers(sounds).map(\.name)
        if !sounds.isEnabled { names.insert(tr("התראות על צלילים", "Sound alerts"), at: 0) }
        guard !names.isEmpty else { return nil }
        return tr("כבוי", "Off") + ": " + names.joined(separator: ", ")
    }

    public static func summary(authorization: Authorization, alerts: Setting, lockScreen: Setting = .enabled, sound: Setting = .enabled, ozenAlerts: Bool = true, sounds: SoundAlertPreferences = .init()) -> Summary {
        if let warning = warning(sounds) { return .checkSounds(warning) }
        return notifications(authorization: authorization, alerts: alerts, lockScreen: lockScreen, sound: sound, ozenAlerts: ozenAlerts) == .allowed ? .allSet : .checkNotifications
    }
}
