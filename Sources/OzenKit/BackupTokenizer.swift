import Foundation

public struct BackupTokenizer: Sendable {
    public static let downloadMegabytes = 3
    public let family: String
    private let directory: URL
    private let loadedModel: URL

    public init?(variant: String, cache: URL, model: URL) {
        switch variant {
        case "tiny", "base", "small", "medium": family = variant
        case "small_216MB": family = "small"
        case "large-v3", "large-v3_947MB", "large-v3-v20240930", "large-v3-v20240930_626MB",
             "ozen-turbo-hebrew-a3-8bit", "ivrit-large-v3-turbo-8bit":
            family = "large-v3"
        default: return nil
        }
        directory = cache.appendingPathComponent("models/openai/whisper-\(family)")
        loadedModel = model.appendingPathComponent(ModelLoadMarker.fileName)
    }

    private var marker: URL { directory.appendingPathComponent(".ozen-tokenizer-ready") }

    private func modified(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    private var files: [URL] {
        ["tokenizer.json", "tokenizer_config.json"].map { directory.appendingPathComponent($0) }
    }

    package static func hasCachedJSON(at file: URL) -> Bool {
        guard let data = try? Data(contentsOf: file) else { return false }
        if (try? JSONSerialization.jsonObject(with: data)) != nil { return true }
        try? FileManager.default.removeItem(at: file)
        return false
    }

    public func hasCachedFiles() -> Bool {
        // Check both so the next retry can replace every broken file.
        files.map { Self.hasCachedJSON(at: $0) }.allSatisfy { $0 }
    }

    public var ready: Bool {
        guard let checked = [modified(marker), modified(loadedModel)].compactMap({ $0 }).max() else { return false }
        return files.allSatisfy { file in
            guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true, let size = values.fileSize, size > 0,
                  let written = values.contentModificationDate else { return false }
            return written <= checked
        }
    }

    public func markPrepared() throws {
        try Data(family.utf8).write(to: marker, options: .atomic)
    }
}
