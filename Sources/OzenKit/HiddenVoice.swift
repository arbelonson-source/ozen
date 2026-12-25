import Foundation

public enum HiddenVoice {
    public static let hiddenFrom: Float = 0.50
    public static let lead: Float = 0.15
    public static let someoneElseBelow: Float = 0.35
    public static let windowsInARow = 2
    public static let longestWait = 4.0

    public enum Window: String, Sendable, Equatable {
        case hidden, someoneElse, unsure
    }

    public enum Line: String, Sendable, Equatable {
        case hide, show, wait, unsure
    }

    public static func window(_ embedding: [Float], saved: [SpeakerProfile], unnamed: [[Float]] = []) -> Window {
        let hiddenNames = Set(SavedSpeaker.grouping(saved).filter(\.isHidden).map(\.name))
        var hidden: Float?
        var other: Float?
        for profile in saved {
            let likeness = cosineSimilarity(embedding, profile.embedding)
            if hiddenNames.contains(profile.name) {
                hidden = max(hidden ?? likeness, likeness)
            } else {
                other = max(other ?? likeness, likeness)
            }
        }
        for voice in unnamed {
            let likeness = cosineSimilarity(embedding, voice)
            other = max(other ?? likeness, likeness)
        }
        guard let hidden else { return .someoneElse }
        return window(hidden: hidden, other: other)
    }

    public static func window(hidden: Float, other: Float?) -> Window {
        guard hidden >= someoneElseBelow else { return .someoneElse }
        if let other, other > hidden { return .someoneElse }
        if hidden >= hiddenFrom, other.map({ hidden - $0 >= lead }) ?? true { return .hidden }
        return .unsure
    }

    public static func line(_ windows: [Window], ended: Bool, waited: Double) -> Line {
        if windows.contains(.someoneElse) { return .show }
        if windows.count >= windowsInARow, windows.allSatisfy({ $0 == .hidden }) { return .hide }
        return ended || waited >= longestWait ? .unsure : .wait
    }
}
