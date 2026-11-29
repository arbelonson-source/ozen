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

    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    private func file(for variant: String) -> URL {
        folder.appendingPathComponent(Self.prefix + variant)
    }

    @discardableResult
    public func begin(_ variant: String, inBackground: Bool = false) -> Note? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data(variant.utf8).write(to: file(for: variant), options: .atomic)
        return Note(file: file(for: variant))
    }

    public func settle(_ note: Note?) {
        guard let note else { return }
        try? FileManager.default.removeItem(at: note.file)
    }

    public func setAside() {}

    public func takeAtLaunch(current: String) -> Bool {
        let found = FileManager.default.fileExists(atPath: file(for: current).path)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(Self.prefix) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        return found
    }
}
