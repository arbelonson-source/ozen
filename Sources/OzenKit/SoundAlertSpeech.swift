import Foundation

public enum SoundAlertSpeech {
    public static func isUrgent(_ event: SoundEvent) -> Bool {
        event.importance == .critical
    }

    public static func spoken(_ event: SoundEvent) -> String {
        isUrgent(event)
            ? tr("שימו לב! %1", "Attention! %1", args: ["\(event.name)"])
            : tr("התראה: %1", "Alert: %1", args: ["\(event.name)"])
    }
}
