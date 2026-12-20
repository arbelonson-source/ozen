import Foundation

public struct ExportScratchFolder: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public static let standard = ExportScratchFolder(
        root: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-exports", isDirectory: true)
    )

    public func makeFolder() throws -> URL {
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @discardableResult
    public func writeShare(_ text: String, name: String, fileExtension: String, key: UUID) -> URL? {
        let folder = root.appendingPathComponent("shared-\(key.uuidString)", isDirectory: true)
        let url = folder.appendingPathComponent("\(SharedFileName.make(from: name)).\(fileExtension)")
        do {
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    public func clear() {
        try? FileManager.default.removeItem(at: root)
    }
}
