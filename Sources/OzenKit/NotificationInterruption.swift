import Foundation

public enum NotificationInterruption: String, Sendable, Equatable {
    case passive
    case active
    case timeSensitive
}

extension AlertNotificationContent {
    public var interruption: NotificationInterruption {
        if isQuiet { return .passive }
        return isUrgent && threadIdentifier == "sounds" ? .timeSensitive : .active
    }
}
