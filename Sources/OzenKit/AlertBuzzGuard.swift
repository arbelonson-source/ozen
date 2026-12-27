import Foundation

public struct AlertBuzzGuard: Sendable, Equatable {
    private var importance: SoundEvent.Importance = .low
    private var from: TimeInterval = 0
    private var until: TimeInterval = 0

    public init() {}

    public func mayBuzz(_ importance: SoundEvent.Importance, at: TimeInterval) -> Bool {
        !(from..<until).contains(at) || importance > self.importance
    }

    public func mayLight(_ importance: SoundEvent.Importance, at: TimeInterval) -> Bool {
        !(from..<until).contains(at) || importance >= self.importance
    }

    public mutating func started(_ importance: SoundEvent.Importance, vibration: AlertVibration, at: TimeInterval) {
        self.importance = importance
        from = at
        until = at + vibration.totalSeconds
    }
}
