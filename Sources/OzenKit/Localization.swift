import Foundation

public enum UILanguage: String, Codable, Sendable, CaseIterable {
    case hebrew
    case english
    case arabic
    case russian
    case amharic
    case french
    case spanish
    case ukrainian
    case german
    case portuguese
    case chineseSimplified
    case hindi

    public var isRightToLeft: Bool { self == .hebrew || self == .arabic }

    /// Which voice should read `text` aloud, from its letters. A script
    /// only one app language uses decides by itself; Cyrillic picks
    /// Ukrainian when it has letters Russian lacks; Latin letters keep the
    /// app's language when that is written in Latin letters (a French
    /// phrase gets the French voice), and are English otherwise. Text with
    /// no letters at all (a time, a number) follows the app's language.
    /// Letters of a script none of these voices read (Korean, Greek, Thai)
    /// give nil: any voice would read them as noise.
    public static func forSpeaking(_ text: String, otherwise fallback: UILanguage) -> UILanguage? {
        let hebrew = [0x0590...0x05FF, 0xFB1D...0xFB4F] as [ClosedRange<UInt32>]
        // Not U+FEFF at the end of that block: an invisible byte order
        // mark pasted along with a time is no Arabic letter.
        let arabic = [0x0600...0x06FF, 0x0750...0x077F, 0x08A0...0x08FF, 0xFB50...0xFDFF, 0xFE70...0xFEFC] as [ClosedRange<UInt32>]
        let amharic = [0x1200...0x139F, 0x2D80...0x2DDF] as [ClosedRange<UInt32>]
        let hindi = [0x0900...0x097F] as [ClosedRange<UInt32>]
        let chinese = [0x3400...0x4DBF, 0x4E00...0x9FFF, 0x20000...0x323AF] as [ClosedRange<UInt32>]
        let cyrillic = [0x0400...0x04FF] as [ClosedRange<UInt32>]
        let otherLatin = [0x1E00...0x1EFF, 0xFF21...0xFF3A, 0xFF41...0xFF5A] as [ClosedRange<UInt32>]
        let known = hebrew + arabic + amharic + hindi + chinese + cyrillic + otherLatin
        let letters: Set<Unicode.GeneralCategory> = [.uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter]
        let scalars = text.unicodeScalars
        let hasUnknownLetter = scalars.contains { scalar in
            scalar.value >= 0x250 && letters.contains(scalar.properties.generalCategory)
                && !known.contains { $0.contains(scalar.value) }
        }
        func has(_ ranges: [ClosedRange<UInt32>]) -> Bool {
            scalars.contains { scalar in
                ranges.contains { $0.contains(scalar.value) }
                    && (!hasUnknownLetter || letters.contains(scalar.properties.generalCategory))
            }
        }
        if has(hebrew) { return .hebrew }
        if has(arabic) { return .arabic }
        if has(amharic) { return .amharic }
        if has(hindi) { return .hindi }
        if has(chinese) { return .chineseSimplified }
        if has(cyrillic) {
            if fallback == .ukrainian || text.contains(where: { "іїєґІЇЄҐ".contains($0) }) { return .ukrainian }
            return .russian
        }
        // Letters only: × and ÷ sit among the accented Latin letters, and
        // read "3 × 4" in English to a Hebrew speaker.
        if text.unicodeScalars.contains(where: { scalar in
            let value = scalar.value
            return (0x41...0x5A).contains(value) || (0x61...0x7A).contains(value)
                || ((0xC0...0x24F).contains(value) && scalar.properties.isAlphabetic)
        }) {
            return fallback.writesInLatinLetters ? fallback : .english
        }
        return hasUnknownLetter ? nil : fallback
    }

    /// Text with something to say in a script no voice reads.
    public static func isUnreadable(_ text: String, otherwise fallback: UILanguage) -> Bool {
        forSpeaking(text, otherwise: fallback) == nil
            && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var writesInLatinLetters: Bool {
        switch self {
        case .english, .french, .spanish, .german, .portuguese: return true
        default: return false
        }
    }

    /// Dates and weekdays in this language, however the phone is set.
    var formattingLocale: Locale {
        Locale(identifier: self == .chineseSimplified ? "zh-Hans" : languageCode.identifier)
    }

    /// A language's name in this one: "he" is "Hebrew" in English.
    public func name(ofLanguageCode code: String) -> String {
        formattingLocale.localizedString(forLanguageCode: code) ?? code
    }

    /// The code the phone's voice list is searched with.
    public var speechVoiceCode: String {
        switch self {
        case .hebrew: return "he-IL"
        case .english: return "en-US"
        case .arabic: return "ar-SA"
        case .russian: return "ru-RU"
        case .amharic: return "am-ET"
        case .french: return "fr-FR"
        case .spanish: return "es-ES"
        case .ukrainian: return "uk-UA"
        case .german: return "de-DE"
        case .portuguese: return "pt-PT"
        case .chineseSimplified: return "zh-CN"
        case .hindi: return "hi-IN"
        }
    }

    /// The two-letter code the platform's locale APIs expect. Simplified
    /// Chinese also needs the "Hans" script, since "zh" alone is ambiguous
    /// between scripts.
    var languageCode: Locale.LanguageCode {
        switch self {
        case .hebrew: return "he"
        case .english: return "en"
        case .arabic: return "ar"
        case .russian: return "ru"
        case .amharic: return "am"
        case .french: return "fr"
        case .spanish: return "es"
        case .ukrainian: return "uk"
        case .german: return "de"
        case .portuguese: return "pt"
        case .chineseSimplified: return "zh"
        case .hindi: return "hi"
        }
    }

    var script: Locale.Script? {
        self == .chineseSimplified ? "Hans" : nil
    }

    /// Every language's own name for itself, for the Settings picker: a
    /// reader picks "العربية" by recognizing it, not by reading English or
    /// Hebrew about it.
    public var nativeName: String {
        switch self {
        case .hebrew: return "עברית"
        case .english: return "English"
        case .arabic: return "العربية"
        case .russian: return "Русский"
        case .amharic: return "አማርኛ"
        case .french: return "Français"
        case .spanish: return "Español"
        case .ukrainian: return "Українська"
        case .german: return "Deutsch"
        case .portuguese: return "Português"
        case .chineseSimplified: return "简体中文"
        case .hindi: return "हिन्दी"
        }
    }

    /// Its name as a spoken language: the menus name Chinese by its
    /// simplified writing, which speech doesn't have.
    public var spokenName: String {
        self == .chineseSimplified ? "中文" : nativeName
    }

    public func locale(keepingRegionOf base: Locale) -> Locale {
        var components = Locale.Components(locale: base)
        components.languageComponents = Locale.Language.Components(
            languageCode: languageCode,
            script: script,
            region: base.region
        )
        return Locale(components: components)
    }

    /// Matches a phone preferred-language tag (`"pt-BR"`, `"zh-Hans-US"`,
    /// `"iw"`...) to a supported language by its leading subtag, ignoring
    /// script and region. `nil` when nothing supported matches.
    public static func match(languageTag: String) -> UILanguage? {
        let code = languageTag.lowercased().split(separator: "-", omittingEmptySubsequences: false).first.map(String.init) ?? languageTag.lowercased()
        switch code {
        case "he", "iw": return .hebrew
        case "en": return .english
        case "ar": return .arabic
        case "ru": return .russian
        case "am": return .amharic
        case "fr": return .french
        case "es": return .spanish
        case "uk": return .ukrainian
        case "de": return .german
        case "pt": return .portuguese
        case "zh": return .chineseSimplified
        case "hi": return .hindi
        default: return nil
        }
    }
}

public enum AppLanguage: String, Codable, Sendable, CaseIterable {
    case system
    case hebrew
    case english
    case arabic
    case russian
    case amharic
    case french
    case spanish
    case ukrainian
    case german
    case portuguese
    case chineseSimplified
    case hindi

    /// `.system` walks the phone's preferred languages in order and uses
    /// the first one a supported language matches. A phone that names only
    /// other languages gets English; one that names none gets Hebrew.
    public func resolved(preferredLanguages: [String]) -> UILanguage {
        switch self {
        case .system:
            for tag in preferredLanguages {
                if let match = UILanguage.match(languageTag: tag) { return match }
            }
            return preferredLanguages.isEmpty ? .hebrew : .english
        case .hebrew: return .hebrew
        case .english: return .english
        case .arabic: return .arabic
        case .russian: return .russian
        case .amharic: return .amharic
        case .french: return .french
        case .spanish: return .spanish
        case .ukrainian: return .ukrainian
        case .german: return .german
        case .portuguese: return .portuguese
        case .chineseSimplified: return .chineseSimplified
        case .hindi: return .hindi
        }
    }
}

public enum Localization {
    @TaskLocal public static var override: UILanguage?

    public static var language: UILanguage {
        get { override ?? store.value }
        set { store.value = newValue }
    }

    @TaskLocal static var localeOverride: Locale?

    public static var locale: Locale { language.locale(keepingRegionOf: localeOverride ?? .current) }

    private static let store = LanguageStore()
}

public extension Date {
    func formatted(inAppLanguage date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> String {
        formatted(Date.FormatStyle(date: date, time: time, locale: Localization.locale))
    }

    /// As above, read in the zone a conversation happened in when it kept one.
    func formatted(inAppLanguage date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle, utcOffsetSeconds: Int?) -> String {
        guard let utcOffsetSeconds, let zone = TimeZone(secondsFromGMT: utcOffsetSeconds) else { return formatted(inAppLanguage: date, time: time) }
        return formatted(Date.FormatStyle(date: date, time: time, locale: Localization.locale, timeZone: zone))
    }
}

private final class LanguageStore: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = UILanguage.hebrew

    var value: UILanguage {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

public func tr(_ hebrew: String, _ english: String) -> String {
    tr(hebrew, english, in: Localization.language)
}

public func tr(_ hebrew: String, _ english: String, in language: UILanguage) -> String {
    let text: String
    switch language {
    case .hebrew: text = hebrew
    case .english: text = english
    default: text = TranslationTable.shared.lookup(english, language: language) ?? english
    }
    return readingInOrder(keepingAddressesInOrder(text, in: language), in: language)
}

/// iOS lays a line out in the direction of its first letter, so a Hebrew
/// or Arabic line opening with "VoiceOver", "Turbo" or "812 MB" came out
/// left to right: the English word sat at the far left, the last thing a
/// right-to-left reader reaches. English opening with a Hebrew name
/// ("סבתא said: two pills") was turned around the same way. A direction
/// mark in front keeps the line in its language's direction, as
/// `CaptionLayout` does for caption lines.
private func readingInOrder(_ text: String, in language: UILanguage) -> String {
    let leftToRightMark = "\u{200E}"
    guard !text.hasPrefix(leftToRightMark), !text.hasPrefix(CaptionLayout.rightToLeftMark) else { return text }
    let opensLeftToRight = CaptionLayout.opensLeftToRight(text)
    if language.isRightToLeft {
        return opensLeftToRight ? CaptionLayout.rightToLeftMark + text : text
    }
    let hasLetter = text.unicodeScalars.contains { $0.properties.isAlphabetic }
    return hasLetter && !opensLeftToRight ? leftToRightMark + text : text
}

/// The "://" of an address has no direction of its own, and in a Hebrew or
/// Arabic sentence it took the sentence's: it was drawn on the far side of
/// the letters before it, so "wss://" read "//:wss", and whoever typed the
/// address from the screen got it wrong. Each address in the app's own
/// sentence is kept whole, left to right, in an isolate; values put into
/// it are left alone.
private func keepingAddressesInOrder(_ text: String, in language: UILanguage) -> String {
    guard language.isRightToLeft, text.contains("://"), let addressPattern else { return text }
    let whole = NSRange(text.startIndex..., in: text)
    var result = ""
    var rest = text.startIndex
    for match in addressPattern.matches(in: text, range: whole).compactMap({ Range($0.range, in: text) }) {
        guard match.lowerBound == text.startIndex || text[text.index(before: match.lowerBound)] != "\u{2066}" else { continue }
        var end = match.upperBound
        while let last = text[match.lowerBound..<end].last, closingPunctuation.contains(last) {
            end = text.index(before: end)
        }
        result += text[rest..<match.lowerBound] + "\u{2066}" + text[match.lowerBound..<end] + "\u{2069}"
        rest = end
    }
    return result + text[rest...]
}

private let addressPattern = try? NSRegularExpression(pattern: #"[A-Za-z][A-Za-z0-9+.-]*://\S*"#)
private let closingPunctuation: Set<Character> = [".", ",", ";", ":", "!", "?", ")", "]", "\"", "'", "״", "׳"]

/// For a string built from `\(...)` interpolation, which can't be looked up
/// by its finished text: `hebrewTemplate`/`englishTemplate` hold `%1`,
/// `%2`... in place of each value, and `args` gives those values in that
/// order (as text; the caller interpolates them the same way it always
/// did). The translation table is keyed by `englishTemplate`, same as the
/// plain `tr`, so a translated template can freely reorder its placeholders
/// for its own grammar without touching the call site.
public func tr(_ hebrewTemplate: String, _ englishTemplate: String, args: [String]) -> String {
    tr(hebrewTemplate, englishTemplate, args: args, in: Localization.language)
}

public func tr(_ hebrewTemplate: String, _ englishTemplate: String, args: [String], in language: UILanguage) -> String {
    let template: String
    switch language {
    case .hebrew: template = hebrewTemplate
    case .english: template = englishTemplate
    default: template = TranslationTable.shared.lookup(englishTemplate, language: language) ?? englishTemplate
    }
    return readingInOrder(substitutingPlaceholders(in: keepingAddressesInOrder(template, in: language), with: args), in: language)
}

/// Replaces `%1`, `%2`... with `args[0]`, `args[1]`... in one pass from
/// the left: replacing each number in turn over the whole result read the
/// text already put in, so a caption line saying "50%1" in a shared
/// conversation became "50" plus its heading. The longest number that has
/// an argument wins, so `%10` (if it ever comes up) isn't read as `%1`.
private func substitutingPlaceholders(in template: String, with args: [String]) -> String {
    guard !args.isEmpty else { return template }
    var result = ""
    var rest = Substring(template)
    while let percent = rest.firstIndex(of: "%") {
        result += rest[..<percent]
        let afterPercent = rest.index(after: percent)
        var digits = rest[afterPercent...].prefix { $0.isASCII && $0.isNumber }
        while digits.count > 1, let number = Int(digits), number > args.count {
            digits = digits.dropLast()
        }
        if let number = Int(digits), (1...args.count).contains(number) {
            result += args[number - 1]
            rest = rest[digits.endIndex...]
        } else {
            result += "%"
            rest = rest[afterPercent...]
        }
    }
    result += rest
    return result
}
