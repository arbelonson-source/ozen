import Foundation

public enum HomeServerRelease {
    public static let oldestCurrent = "v0.4.129"

    public static func isOutOfDate(_ release: String?) -> Bool {
        let release = release?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if release.isEmpty { return true }
        guard let found = numbers(release), let needed = numbers(oldestCurrent) else { return false }
        return found.lexicographicallyPrecedes(needed)
    }

    private static func numbers(_ release: String) -> [Int]? {
        var text = Substring(release)
        if text.hasPrefix("v") { text = text.dropFirst() }
        let parts = text.prefix { $0 != "-" }.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { Int($0) }
        return parts.count == 3 && numbers.count == 3 ? numbers : nil
    }
}

public struct HomeServerUpdateNotice: Sendable, Equatable {
    private var outOfDate: Set<String> = []
    private var dismissed: Set<String> = []
    private var announced: Set<String> = []

    public init() {}

    public mutating func heard(address: String, release: String?) {
        if HomeServerRelease.isOutOfDate(release) {
            outOfDate.insert(address)
        } else {
            outOfDate.remove(address)
            dismissed.remove(address)
            announced.remove(address)
        }
    }

    public func isOutOfDate(address: String) -> Bool { outOfDate.contains(address) }

    public func showsBanner(engine: TranscriptionEngineKind, address: String) -> Bool {
        engine == .homeServer && isOutOfDate(address: address) && !dismissed.contains(address)
    }

    public mutating func dismiss(address: String) {
        dismissed.insert(address)
    }

    public mutating func claimAnnouncement(address: String, behindSettings: Bool = false) -> Bool {
        !behindSettings && isOutOfDate(address: address) && announced.insert(address).inserted
    }

    public static let helpURL = URL(string: "https://github.com/arbelonson-source/ozen/blob/master/docs/home-computer.md#keeping-it-updated")!

    public static func title(in language: UILanguage = Localization.language) -> String {
        tr("התוכנה של אוזן במחשב בבית לא מעודכנת. צריך להוריד שוב את קובץ ההתקנה ולהריץ אותו.", "Your home computer’s Ozen is out of date. Download the setup again and run it.", in: language)
    }

    public static func detail(in language: UILanguage = Localization.language) -> String {
        tr("אם מישהו עזר בהתקנה, כדאי לבקש עזרה שוב. ב־Linux מורידים קודם את הקבצים החדשים.", "If someone else set it up, ask them. On Linux, get the newer files first.", in: language)
    }

    public static func helpButton(in language: UILanguage = Localization.language) -> String {
        tr("איך מעדכנים את המחשב", "How to update the computer", in: language)
    }

    public static func spoken(in language: UILanguage = Localization.language) -> String {
        title(in: language) + " " + detail(in: language)
    }
}
