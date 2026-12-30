import Foundation

public enum ModelLoadCrash {
    public static func lighter(current: String, language: UILanguage, check: DeviceModelCheck?) -> String? {
        guard let running = WhisperModelCatalog.option(for: current) else { return nil }
        let candidates = WhisperModelCatalog.listed(for: language).filter {
            $0.sizeMB < running.sizeMB && !WhisperModelCatalog.isOffLimits($0, for: language, isSelected: false)
        }
        func fits(_ option: WhisperModelOption) -> Bool {
            check.map { DeviceModelAdvisor.fit(of: option, on: $0) != .tooSlow } ?? (option.speed > 1)
        }
        let best = candidates.max { a, b in
            (fits(a) ? 1 : 0, a.hebrewQuality, a.sizeMB) < (fits(b) ? 1 : 0, b.hebrewQuality, b.sizeMB)
        }
        return best?.variant
    }
}

public struct ModelLoadingMarker: Sendable {
    public struct Note: Sendable, Equatable {
        let file: URL
    }

    static let prefix = ".ozen-loading-"
    static let heldName = ".ozen-load-crash-offer"

    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    @discardableResult
    public func begin(_ variant: String, inBackground: Bool = false) -> Note? {
        guard !inBackground else { return nil }
        let file = folder.appendingPathComponent(Self.prefix + UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard (try? Data(variant.utf8).write(to: file, options: .atomic)) != nil else { return nil }
        return Note(file: file)
    }

    public func settle(_ note: Note?) {
        guard let note else { return }
        try? FileManager.default.removeItem(at: note.file)
    }

    public func setAside() {
        for file in notes() {
            try? FileManager.default.removeItem(at: file)
        }
    }

    public func takeAtLaunch(current: String, keepingMatch: Bool = false) -> Bool {
        let held = folder.appendingPathComponent(Self.heldName)
        let found = (notes() + [held]).contains { (try? String(contentsOf: $0, encoding: .utf8)) == current }
        if found && keepingMatch {
            hold(current)
        } else {
            try? FileManager.default.removeItem(at: held)
        }
        setAside()
        return found
    }

    public func hold(_ variant: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data(variant.utf8).write(to: folder.appendingPathComponent(Self.heldName), options: .atomic)
    }

    public func release() {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(Self.heldName))
    }

    private func notes() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix(Self.prefix) }.map { folder.appendingPathComponent($0) }
    }
}
