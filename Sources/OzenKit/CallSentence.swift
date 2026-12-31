import Foundation

/// How large the newest sentence stands on the simple call screen, so that
/// all of it can be read at once. It starts at the screen's largest size
/// and only steps down while it grows: words that jump up and down in size
/// are hard to follow. Too long even at the smallest size, it is shown in
/// parts from its beginning, turned at a calm reading pace. The numbers and
/// cases are shared with Android (Tests/Fixtures/logic/call-sentence.json).
public struct CallSentence: Equatable, Sendable {
    public static let smallest = 30.0
    public static let step = 0.93
    public static let wordsPerSecond = 2.0

    public private(set) var size: Double
    /// Not even the smallest size holds it.
    public private(set) var isInParts = false

    public init(top: Double) { size = top }

    /// After every change of the words: `fits` says whether all of them
    /// have room at a size.
    public mutating func update(fits: (Double) -> Bool) {
        let sizes = Self.sizes(from: size)
        let next = sizes.first(where: fits)
        size = next ?? sizes.last ?? size
        isInParts = next == nil
    }

    public static func sizes(from top: Double) -> [Double] {
        var sizes = [top]
        while let last = sizes.last, last > smallest { sizes.append(max(smallest, last * step)) }
        return sizes
    }

    /// The sentence in as few parts as hold it, in order. `fits` says
    /// whether some of its words have room at the smallest size.
    public static func parts(of text: String, fits: (String) -> Bool) -> [String] {
        let words = text.split(whereSeparator: \.isWhitespace)
        var parts: [String] = []
        var start = 0
        while start < words.count {
            var low = start + 1, high = words.count
            while low < high {
                let middle = (low + high + 1) / 2
                if fits(words[start..<middle].joined(separator: " ")) { low = middle } else { high = middle - 1 }
            }
            parts.append(words[start..<low].joined(separator: " "))
            start = low
        }
        return parts
    }

    /// How long a part stays before the next one takes its place.
    public static func seconds(for part: String) -> TimeInterval {
        Double(part.split(whereSeparator: \.isWhitespace).count) / wordsPerSecond
    }
}
