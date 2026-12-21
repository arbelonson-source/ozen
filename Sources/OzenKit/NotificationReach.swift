import Foundation

public struct NotificationSetup: Sendable, Equatable {
    public enum Authorization: Sendable, Equatable {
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
    public var sound: Bool

    public init(authorization: Authorization, banners: Bool, lockScreen: Bool, notificationCenter: Bool, sound: Bool) {
        self.authorization = authorization
        self.banners = banners
        self.lockScreen = lockScreen
        self.notificationCenter = notificationCenter
        self.sound = sound
    }
}

public enum NotificationReach: Sendable, Equatable {
    case notAsked
    case off
    case hidden
    case quiet
    case full

    public init(_ setup: NotificationSetup) {
        switch setup.authorization {
        case .notDetermined: self = .notAsked
        case .denied: self = .off
        case .provisional: self = .quiet
        case .authorized, .ephemeral:
            if !setup.banners && !setup.lockScreen {
                self = .hidden
            } else {
                self = setup.sound ? .full : .quiet
            }
        }
    }

    public var allowed: Bool? {
        switch self {
        case .notAsked: return nil
        case .off, .hidden: return false
        case .quiet, .full: return true
        }
    }
}
