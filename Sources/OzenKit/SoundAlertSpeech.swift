import Foundation

extension SoundAlert {
    public var uncertainBang: Bool {
        confidence < 0.85 && (event.identifier == "gunshot_gunfire" || event.identifier == "artillery_fire")
    }

    public var displayName: String { uncertainBang ? tr("רעש חזק", "Loud bang") : event.name }

    public var explanation: String? {
        uncertainBang ? tr("יכול להיות ירי או פיצוץ", "Could be a shot or an explosion") : nil
    }

    public var spokenName: String { [displayName, explanation].compactMap { $0 }.joined(separator: ". ") }
}

public enum SoundAlertSpeech {
    public static func spoken(_ alert: SoundAlert) -> String {
        alert.uncertainBang ? tr("שימו לב! %1", "Attention! %1", args: ["\(alert.spokenName)"]) : spoken(alert.event)
    }

    public static func isUrgent(_ event: SoundEvent) -> Bool {
        event.importance == .critical
    }

    public static func spoken(_ event: SoundEvent) -> String {
        isUrgent(event)
            ? tr("שימו לב! %1", "Attention! %1", args: ["\(event.name)"])
            : tr("התראה: %1", "Alert: %1", args: ["\(event.name)"])
    }
}
