import Foundation

public enum CaptionSpeechLanguage {
    private static let nonLatin: Set<String> = [
        "he", "iw", "yi", "am", "ar", "fa", "ur", "ru", "uk", "bg", "sr", "el", "hi", "th", "zh", "ja", "ko", "ka", "hy",
    ]

    private static let ukrainianOnly: Set<UInt32> = [0x0404, 0x0406, 0x0407, 0x0454, 0x0456, 0x0457, 0x0490, 0x0491]

    private struct Script {
        let ranges: [ClosedRange<UInt32>]
        let tag: String
        let keeps: Set<String>
    }

    private static let scripts: [Script] = [
        Script(ranges: [0x05D0...0x05EA, 0xFB1D...0xFB4F], tag: "he", keeps: []),
        Script(ranges: [0x0600...0x06FF, 0x0750...0x077F, 0x08A0...0x08FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF], tag: "ar", keeps: ["ar", "fa", "ur"]),
        Script(ranges: [0x1200...0x139F, 0x2D80...0x2DDF, 0xAB00...0xAB2F], tag: "am", keeps: ["am"]),
        Script(ranges: [0x0900...0x097F, 0xA8E0...0xA8FF], tag: "hi", keeps: ["hi", "mr", "ne"]),
        Script(ranges: [0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F], tag: "ja", keeps: ["ja"]),
        Script(ranges: [0xAC00...0xD7AF, 0x1100...0x11FF, 0x3130...0x318F, 0xA960...0xA97F, 0xD7B0...0xD7FF], tag: "ko", keeps: ["ko"]),
        Script(ranges: [0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2A6DF], tag: "zh-Hans", keeps: ["zh", "ja", "ko"]),
        Script(ranges: [0x0400...0x052F, 0x1C80...0x1C8F, 0x2DE0...0x2DFF, 0xA640...0xA69F], tag: "ru", keeps: ["ru", "uk"]),
    ]

    public static func bcp47(forLine line: String, languageCode: String) -> String {
        let setting = languageCode.trimmingCharacters(in: .whitespaces)
        let fallback = setting.isEmpty ? "en" : setting
        let base = fallback.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { $0.lowercased() } ?? ""
        let letters = line.unicodeScalars.filter { $0.properties.isAlphabetic }
        if let script = scripts.first(where: { script in letters.contains { scalar in script.ranges.contains { $0.contains(scalar.value) } } }) {
            if script.keeps.contains(base) { return withScript(fallback) }
            if script.tag == "ru", letters.contains(where: { ukrainianOnly.contains($0.value) }) { return "uk" }
            return script.tag
        }
        guard letters.contains(where: isLatinLetter) else { return withScript(fallback) }
        if letters.contains(where: { !isLatinLetter($0) }) { return withScript(fallback) }
        return nonLatin.contains(base) ? "en" : fallback
    }

    private static func withScript(_ tag: String) -> String {
        tag.lowercased() == "zh" ? "zh-Hans" : tag
    }

    private static func isLatinLetter(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isAlphabetic && (scalar.value < 0x250 || (0x1E00...0x1EFF).contains(scalar.value))
    }
}
