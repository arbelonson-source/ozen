import Foundation

public protocol AwaySoundRecordStore: Sendable {
    func read() -> String?
    func write(_ value: String?)
}

public enum AwaySoundRecord {
    public static let keptSeconds: TimeInterval = 12 * 3_600

    public static func encode(_ heard: AwaySound.Heard) -> String {
        ["v2", heard.alert.event.identifier, String(heard.at), heard.alert.id.uuidString, String(heard.alert.confidence)].joined(separator: "\t")
    }

    public static func encode(_ heard: [AwaySound.Heard]) -> String {
        heard.map { encode($0) }.joined(separator: "\n")
    }

    public static func decodeAll(_ record: String?, now: TimeInterval) -> [AwaySound.Heard] {
        (record?.components(separatedBy: "\n") ?? []).compactMap { decode($0, now: now) }
    }

    public static func decode(_ record: String?, now: TimeInterval) -> AwaySound.Heard? {
        guard let parts = record?.components(separatedBy: "\t"), (parts.count == 4 && parts[0] == "v1") || (parts.count == 5 && parts[0] == "v2"),
              let score = Double(parts.count == 5 ? parts[4] : "1"), (0...1).contains(score),
              let event = SoundEventCatalog.event(for: parts[1]),
              let at = TimeInterval(parts[2]), at.isFinite,
              let id = UUID(uuidString: parts[3]),
              at <= now + 300, now - at <= keptSeconds
        else { return nil }
        return AwaySound.Heard(alert: SoundAlert(id: id, event: event, confidence: score, timestamp: at), at: at)
    }
}

extension SoundAlert {
    public var inCurrentLanguage: SoundAlert {
        SoundEventCatalog.event(for: event.identifier).map { SoundAlert(id: id, event: $0, confidence: confidence, timestamp: timestamp) } ?? self
    }
}
