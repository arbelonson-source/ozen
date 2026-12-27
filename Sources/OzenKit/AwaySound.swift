import Foundation

public struct AwaySound: Sendable, Equatable {
    public struct Heard: Sendable, Equatable {
        public let alert: SoundAlert
        public let at: TimeInterval
        fileprivate var key: String { SoundEventCatalog.alertKey(for: alert.event) }

        public init(alert: SoundAlert, at: TimeInterval) {
            self.alert = alert
            self.at = at
        }
    }

    public static let keptAtMost = 3

    private var waiting: [Heard] = []
    public private(set) var shownSounds: [Heard] = []
    public var shown: Heard? { shownSounds.first }

    public init() {}

    public mutating func heard(_ alert: SoundAlert, at time: TimeInterval, appIsActive: Bool) {
        let key = SoundEventCatalog.alertKey(for: alert.event)
        guard !appIsActive else {
            shownSounds.removeAll { $0.key == key }
            return
        }
        waiting.removeAll { $0.key == key }
        waiting = Self.kept(waiting + [Heard(alert: alert, at: time)])
    }

    public mutating func screenReturned(bannerStillUp: (SoundAlert) -> Bool) {
        defer { waiting = [] }
        guard !waiting.isEmpty else { return }
        let updated = Set(waiting.map(\.key))
        let earlier = shownSounds.filter { !updated.contains($0.key) }
        let missed = waiting.filter { !bannerStillUp($0.alert) }
        shownSounds = Self.kept(missed + earlier).map { Heard(alert: $0.alert.inCurrentLanguage, at: $0.at) }
    }

    public mutating func close() {
        shownSounds = []
    }

    public mutating func close(id: UUID) {
        shownSounds.removeAll { $0.alert.id == id }
    }

    public var waitingRecord: String? {
        waiting.isEmpty ? nil : AwaySoundRecord.encode(waiting)
    }

    public mutating func restore(_ record: String?, now: TimeInterval) {
        guard waiting.isEmpty else { return }
        waiting = Self.kept(AwaySoundRecord.decodeAll(record, now: now))
    }

    static func kept(_ heard: [Heard]) -> [Heard] {
        Array(heard.sorted { ($0.alert.event.importance, $0.at) > ($1.alert.event.importance, $1.at) }.prefix(keptAtMost))
    }
}
