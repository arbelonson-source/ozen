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

    public static func keeping(
        rows: [HistoryPlace],
        firstID: UUID?,
        firstRestTop: Double = 0,
        viewportHeight: Double,
        tolerance: Double = topTolerance
    ) -> HistoryPlace? {
        let onScreen = rows.filter { $0.top + $0.height > tolerance }.sorted { $0.top < $1.top }
        guard let reading = onScreen.first else { return nil }
        if reading.id == firstID, reading.top >= firstRestTop - tolerance { return nil }
        return onScreen.first { $0.restoresExactly(in: viewportHeight) } ?? reading
    }

    public func restoresExactly(in viewportHeight: Double) -> Bool {
        let room = viewportHeight - height
        guard abs(room) > 1 else { return false }
        let fraction = top / room
        return fraction >= 0 && fraction <= 1
    }

    public func anchorY(viewportHeight: Double) -> Double {
        let room = viewportHeight - height
        guard abs(room) > 1 else { return 0 }
        return min(max(top / room, 0), 1)
    }
}
