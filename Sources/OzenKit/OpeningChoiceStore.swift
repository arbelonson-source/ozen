import Foundation

public final class OpeningChoiceStore {
    private struct Choice: Codable, Equatable {
        var pausedAt: TimeInterval?
        var soundsOnly = false
    }

    private let fileURL: URL
    private lazy var choice: Choice = read()

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public var pausedAt: TimeInterval? {
        get { choice.pausedAt }
        set { change { $0.pausedAt = newValue } }
    }

    public var soundsOnlyChosen: Bool {
        get { choice.soundsOnly }
        set { change { $0.soundsOnly = newValue } }
    }

    private func change(_ edit: (inout Choice) -> Void) {
        var next = choice
        edit(&next)
        guard next != choice else { return }
        choice = next
        write(next)
    }

    private func read() -> Choice {
        guard let data = try? Data(contentsOf: fileURL) else { return Choice() }
        return (try? JSONDecoder().decode(Choice.self, from: data)) ?? Choice()
    }

    private func write(_ choice: Choice) {
        guard choice != Choice() else {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }
        guard let data = try? JSONEncoder().encode(choice) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
        #if canImport(Darwin)
        var url = fileURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        #endif
    }
}
