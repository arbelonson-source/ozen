import Foundation

public struct NotificationSetup: Sendable, Equatable {
    public enum Authorization: String, Sendable, Equatable {
        case notDetermined
        case denied
        case authorized
        case provisional
        case ephemeral
    }

    public var authorization: Authorization
    public var banners: Bool
    public var lockScreen: Bool
    public var notificationCenter: Bool
    public var styleVisible: Bool
    public var sound: Bool

    public init(authorization: Authorization, banners: Bool, lockScreen: Bool, notificationCenter: Bool, sound: Bool, styleVisible: Bool) {
        self.styleVisible = styleVisible
        self.authorization = authorization
        self.banners = banners
        self.lockScreen = lockScreen
        self.notificationCenter = notificationCenter
        self.sound = sound
    }
}

public enum NotificationReach: String, Sendable, Equatable {
    case notAsked
    case off
    case hidden
    case provisional
    case quiet
    case unlockedOnly
    case quietUnlockedOnly
    case full

    public init(_ setup: NotificationSetup) {
        switch setup.authorization {
        case .notDetermined: self = .notAsked
        case .denied: self = .off
        case .provisional: self = .provisional
        case .authorized, .ephemeral:
            if !(setup.banners && setup.styleVisible) && !setup.lockScreen {
                self = .hidden
            } else if !setup.lockScreen {
                self = setup.sound ? .unlockedOnly : .quietUnlockedOnly
            } else {
                self = setup.sound ? .full : .quiet
            }
        }
    }

    public var report: String {
        switch self {
        case .notAsked: "not asked"
        case .off: "no"
        case .hidden: "yes (hidden)"
        case .provisional: "provisional (Notification Center only)"
        case .quiet: "yes (quiet)"
        case .unlockedOnly: "yes (hidden on Lock Screen)"
        case .quietUnlockedOnly: "yes (quiet, hidden on Lock Screen)"
        case .full: "yes"
        }
    }

    /// The test notification can still be seen, but delivery is limited.
    public var limitedDelivery: Bool { allowed == true && self != .full }

    public var allowed: Bool? {
        switch self {
        case .notAsked: return nil
        case .off, .hidden, .provisional: return false
        case .quiet, .unlockedOnly, .quietUnlockedOnly, .full: return true
        }
    }
}
