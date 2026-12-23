import Foundation

/// How the opening choice reaches the phone's storage. A test swaps it for
/// one that refuses, to show what a failed write leaves behind.
public struct OpeningChoiceDisk: Sendable {
    public var read: @Sendable (URL) -> Data?
    public var write: @Sendable (Data, URL) throws -> Void
    public var remove: @Sendable (URL) throws -> Void

    public init(
        read: @escaping @Sendable (URL) -> Data?,
        write: @escaping @Sendable (Data, URL) throws -> Void,
        remove: @escaping @Sendable (URL) throws -> Void
    ) {
        self.read = read
        self.write = write
        self.remove = remove
    }

    public static let standard = OpeningChoiceDisk(
        read: { try? Data(contentsOf: $0) },
        write: { data, file in
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            #if canImport(Darwin)
            var url = file
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
            #endif
        },
        remove: { file in
            guard FileManager.default.fileExists(atPath: file.path) else { return }
            try FileManager.default.removeItem(at: file)
        }
    )
}

/// What the first opening after iOS ended the app goes by: the pause made by
/// hand, with its time, and the sounds-only choice (`FirstAppearanceStart`).
///
/// A write the phone refused is kept here: the pause (or its removal) holds
/// while Ozen stays open, `report` gets a line for the diagnostics notes,
/// and the write is tried again at every later read or change and whenever
/// `saveAgain` is called (the app coming to the front or leaving it).
public final class OpeningChoiceStore {
    private struct Choice: Codable, Equatable {
        var pausedAt: TimeInterval?
        var soundsOnly = false
    }

    private let fileURL: URL
    private let disk: OpeningChoiceDisk
    private lazy var choice: Choice = read()
    public var report: (String) -> Void = { _ in }
    /// The phone refused the last write: what is in memory is not what the
    /// next run of the app would read.
    public private(set) var isUnsaved = false

    public init(fileURL: URL, disk: OpeningChoiceDisk = .standard) {
        self.fileURL = fileURL
        self.disk = disk
    }

    public var pausedAt: TimeInterval? {
        get { choice.pausedAt }
        set { savePause(at: newValue) }
    }

    public var soundsOnlyChosen: Bool {
        get { choice.soundsOnly }
        set { saveSoundsOnly(newValue) }
    }

    /// Whether the pause (nil removes it) reached the phone.
    @discardableResult
    public func savePause(at pausedAt: TimeInterval?) -> Bool {
        change { $0.pausedAt = pausedAt }
    }

    @discardableResult
    public func saveSoundsOnly(_ chosen: Bool) -> Bool {
        change { $0.soundsOnly = chosen }
    }

    /// The pause as the rule should see it at `now`. A stamp from after
    /// now, left by a clock that was set back, still keeps the microphone
    /// off; it is written again as made now, so the pause ends within
    /// `FirstAppearanceStart.pauseHoldsSeconds` of being seen.
    public func pausedAt(now: TimeInterval) -> TimeInterval? {
        saveAgain()
        let read = FirstAppearanceStart.pauseAsRead(choice.pausedAt, now: now)
        if read != choice.pausedAt { savePause(at: read) }
        return read
    }

    public func pauseHolds(now: TimeInterval) -> Bool {
        FirstAppearanceStart.pauseHolds(pausedAt: pausedAt(now: now), now: now)
    }

    /// Tries a refused write once more. True when nothing is left unsaved.
    @discardableResult
    public func saveAgain() -> Bool {
        guard isUnsaved else { return true }
        guard write(choice) else { return false }
        isUnsaved = false
        report("The pause or sounds-only choice for the next opening is now saved on the phone")
        return true
    }

    private func change(_ edit: (inout Choice) -> Void) -> Bool {
        var next = choice
        edit(&next)
        guard next != choice else { return saveAgain() }
        choice = next
        if write(next) {
            if isUnsaved { report("The pause or sounds-only choice for the next opening is now saved on the phone") }
            isUnsaved = false
            return true
        }
        isUnsaved = true
        report("The phone could not save the pause or sounds-only choice for the next opening: it holds while Ozen stays open, and is tried again")
        return false
    }

    private func read() -> Choice {
        guard let data = disk.read(fileURL) else { return Choice() }
        return (try? JSONDecoder().decode(Choice.self, from: data)) ?? Choice()
    }

    private func write(_ choice: Choice) -> Bool {
        do {
            if choice == Choice() {
                try disk.remove(fileURL)
            } else {
                try disk.write(JSONEncoder().encode(choice), fileURL)
            }
            return true
        } catch {
            return false
        }
    }
}
