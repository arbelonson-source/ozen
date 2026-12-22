import Foundation

struct ScratchState {
    var withdrawn: Set<UUID> = []
    var generations: [UUID: Int] = [:]
}

final class ScratchGate: @unchecked Sendable {
    private let lock = NSLock()
    private var state = ScratchState()

    func locked<T>(_ body: (inout ScratchState) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&state)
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

    public func beginShare(key: UUID) -> Int {
        gate.locked { state in
            let next = (state.generations[key] ?? 0) + 1
            state.generations[key] = next
            return next
        }
    }

    @discardableResult
    public func writeShare(_ text: String, name: String, fileExtension: String, key: UUID) -> URL? {
        writeShare(text, name: name, fileExtension: fileExtension, key: key, generation: beginShare(key: key))
    }

    @discardableResult
    public func writeShare(_ text: String, name: String, fileExtension: String, key: UUID, generation: Int) -> URL? {
        gate.locked { state in
            guard !state.withdrawn.contains(key), state.generations[key] == generation else { return nil }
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
        gate.locked { state in
            state.withdrawn.formUnion(keys)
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

    public func afterExpirySweep(deleted: Set<UUID>, onScreenAtStart: Set<UUID>, openNow: Set<UUID>) {
        withdraw(deleted)
        clear(keeping: onScreenAtStart.union(openNow).subtracting(deleted))
    }
}
