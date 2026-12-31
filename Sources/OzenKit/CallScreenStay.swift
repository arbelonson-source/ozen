import Foundation

public enum CallScreenStay {
    public static let untilClosed = -1
    public static let standard = 5
    public static let choices = [0, standard, 10, 30, 60, untilClosed]
    public static let closeWaits: TimeInterval = 0.5

    public static func known(_ saved: Int?) -> Int {
        saved.flatMap { choices.contains($0) ? $0 : nil } ?? standard
    }

    public static func seconds(_ choice: Int) -> TimeInterval? {
        let choice = known(choice)
        return choice == untilClosed ? nil : max(closeWaits, TimeInterval(choice))
    }

    public static func name(_ choice: Int) -> String {
        switch known(choice) {
        case untilClosed: CallText.staysUntilClosed
        case 0: CallText.staysNot
        case 10: CallText.staysTen
        case 30: CallText.staysThirty
        case 60: CallText.staysMinute
        default: CallText.staysFive
        }
    }
}

public struct CallEndTimer: Sendable, Equatable {
    private let seconds: TimeInterval?
    private let goesWithTheLastWords: Bool
    private var lastWordAt: TimeInterval = 0
    private var wordsInAt: TimeInterval?

    public init(_ ending: CallEnding, simple: Bool, stays: Int, wordsMayCome: Bool) {
        seconds = ending.hidesAfter(simple: simple, stays: stays)
        goesWithTheLastWords = ending.followsTheChoice && CallScreenStay.known(stays) == 0
        wordsInAt = wordsMayCome ? nil : 0
    }

    public mutating func wordsCame(at time: TimeInterval) { lastWordAt = max(lastWordAt, time) }
    public mutating func wordsAreIn(at time: TimeInterval) { wordsInAt = wordsInAt ?? time }

    public var goesAt: TimeInterval? {
        guard let seconds else { return nil }
        guard goesWithTheLastWords else { return lastWordAt + seconds }
        return wordsInAt.map { max($0, lastWordAt, seconds) } ?? lastWordAt + TimeInterval(CallScreenStay.standard)
    }
}
