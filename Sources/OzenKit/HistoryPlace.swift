import Foundation

public struct HistoryPlace: Equatable, Sendable {
    public let id: UUID
    public let top: Double
    public let height: Double

    public init(id: UUID, top: Double, height: Double) {
        self.id = id
        self.top = top
        self.height = height
    }

    public static let topTolerance = 2.0

    public static func keeping(rows: [HistoryPlace], firstID: UUID?, tolerance: Double = topTolerance) -> HistoryPlace? {
        let onScreen = rows.filter { $0.top + $0.height > tolerance }
        guard let reading = onScreen.min(by: { $0.top < $1.top }) else { return nil }
        if reading.id == firstID, abs(reading.top) <= tolerance { return nil }
        return reading
    }

    public func anchorY(viewportHeight: Double) -> Double {
        let room = viewportHeight - height
        guard abs(room) > 1 else { return 0 }
        return min(max(top / room, 0), 1)
    }
}
