import Foundation

public enum SpeakerLine {
    static let rightToLeftMark = "\u{200F}"
    static let leftToRightMark = "\u{200E}"

    public static func joined(_ name: String?, _ text: String) -> String {
        let split = parts(name, text)
        return split.mark + split.name + split.text
    }

    public static func parts(_ name: String?, _ text: String) -> (mark: String, name: String, text: String) {
        guard let name, !name.isEmpty else { return ("", "", text) }
        let lead = text.unicodeScalars.first == "\u{200F}" ? rightToLeftMark : ""
        let body = lead.isEmpty ? text : String(text.unicodeScalars.dropFirst())
        guard let rightToLeft = lead.isEmpty ? direction(of: body) : true else { return (lead, name + ": ", body) }
        let letters = name.unicodeScalars.filter(\.properties.isAlphabetic)
        let foreign = letters.contains { CaptionLayout.isRightToLeftLetter($0) != rightToLeft }
        let mixed = foreign && letters.contains { CaptionLayout.isRightToLeftLetter($0) == rightToLeft }
        let loose = name.unicodeScalars.contains { !$0.properties.isAlphabetic && !$0.properties.isWhitespace && $0.properties.generalCategory != .nonspacingMark }
        let isolated = foreign && (mixed || loose)
        let shown = isolated ? "\u{2068}" + name + "\u{2069}" : name
        let opens = firstLetterReadsRightToLeft(name + body)
        let mark = isolated || (opens != nil && opens != rightToLeft) ? (rightToLeft ? rightToLeftMark : leftToRightMark) : lead
        return (mark, shown + ": ", body)
    }

    private static func direction(of text: String) -> Bool? {
        if text.unicodeScalars.contains(where: { $0.properties.isAlphabetic && CaptionLayout.isRightToLeftLetter($0) }) { return true }
        return text.unicodeScalars.contains(where: \.properties.isAlphabetic) ? false : nil
    }

    private static func firstLetterReadsRightToLeft(_ text: String) -> Bool? {
        text.unicodeScalars.first(where: \.properties.isAlphabetic).map(CaptionLayout.isRightToLeftLetter)
    }
}
