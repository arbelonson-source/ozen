import Foundation

final class ScratchGate: @unchecked Sendable {
    private let lock = NSLock()
    private var withdrawn: Set<UUID> = []

    func locked<T>(_ body: (inout Set<UUID>) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&withdrawn)
    }
}

public struct ExportScratchFolder: Sendable {
    public let root: URL
    private let gate = ScratchGate()

    public init(root: URL) {
        self.root = root
    }

    public static let standard = ExportScratchFolder(
        root: FileManager.default.temporaryDirectory.appendingPathComponent("ozen-exports", isDirectory: true)
    )

    static func folderName(for key: UUID) -> String {
        "shared-\(key.uuidString)"
    }

    public func makeFolder() throws -> URL {
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @discardableResult
    public func writeShare(_ text: String, name: String, fileExtension: String, key: UUID) -> URL? {
        gate.locked { withdrawn in
            guard !withdrawn.contains(key) else { return nil }
            let folder = root.appendingPathComponent(Self.folderName(for: key), isDirectory: true)
            let url = folder.appendingPathComponent("\(SharedFileName.make(from: name)).\(fileExtension)")
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try text.write(to: url, atomically: true, encoding: .utf8)
                let others = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
                for other in others where other != url.lastPathComponent {
                    try? FileManager.default.removeItem(at: folder.appendingPathComponent(other))
                }
                return url
            } catch {
                return nil
            }
        }
    }

    public func withdraw(_ keys: Set<UUID>) {
        gate.locked { withdrawn in
            withdrawn.formUnion(keys)
            for key in keys {
                try? FileManager.default.removeItem(at: root.appendingPathComponent(Self.folderName(for: key), isDirectory: true))
            }
        }
    }

    public func clear(keeping keys: Set<UUID> = []) {
        gate.locked { _ in
            guard !keys.isEmpty else {
                try? FileManager.default.removeItem(at: root)
                return
            }
            let kept = Set(keys.map(Self.folderName(for:)))
            for entry in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] where !kept.contains(entry) {
                try? FileManager.default.removeItem(at: root.appendingPathComponent(entry))
            }
        }
    }
}
