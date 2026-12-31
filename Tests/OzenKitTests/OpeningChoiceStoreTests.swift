import Foundation
import Testing
@testable import OzenKit

@Suite("Opening choice kept on the phone")
struct OpeningChoiceStoreTests {
    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ozen-opening-\(UUID())", isDirectory: true)
    }

    @Test("a pause by hand is on disk as soon as it is made, so an app ended right after still knows it")
    func pauseOnDisk() {
        let file = folder().appendingPathComponent("opening.json")
        OpeningChoiceStore(fileURL: file).pausedAt = 1_800_000_000
        let afterEnd = OpeningChoiceStore(fileURL: file)
        #expect(afterEnd.pausedAt == 1_800_000_000)
        afterEnd.pausedAt = nil
        #expect(OpeningChoiceStore(fileURL: file).pausedAt == nil)
    }

    @Test("a night of sounds only is on disk as soon as it is chosen, and leaving it is too")
    func soundsOnlyOnDisk() {
        let file = folder().appendingPathComponent("opening.json")
        OpeningChoiceStore(fileURL: file).soundsOnlyChosen = true
        #expect(OpeningChoiceStore(fileURL: file).soundsOnlyChosen)
        OpeningChoiceStore(fileURL: file).soundsOnlyChosen = false
        #expect(OpeningChoiceStore(fileURL: file).soundsOnlyChosen == false)
    }

    @Test("the pause and the sounds-only choice are kept apart")
    func keptApart() {
        let file = folder().appendingPathComponent("opening.json")
        let store = OpeningChoiceStore(fileURL: file)
        store.soundsOnlyChosen = true
        store.pausedAt = 42
        store.soundsOnlyChosen = false
        let reread = OpeningChoiceStore(fileURL: file)
        #expect(reread.pausedAt == 42)
        #expect(reread.soundsOnlyChosen == false)
    }

    @Test("a phone that never paused or chose sounds only has nothing saved, and an unreadable file counts as nothing")
    func nothingSaved() throws {
        let directory = folder()
        let file = directory.appendingPathComponent("opening.json")
        let fresh = OpeningChoiceStore(fileURL: file)
        #expect(fresh.pausedAt == nil)
        #expect(fresh.soundsOnlyChosen == false)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file)
        let broken = OpeningChoiceStore(fileURL: file)
        #expect(broken.pausedAt == nil)
        #expect(broken.soundsOnlyChosen == false)
    }

    @Test("with nothing left to keep, the file is removed")
    func emptyRemovesFile() {
        let file = folder().appendingPathComponent("opening.json")
        let store = OpeningChoiceStore(fileURL: file)
        store.pausedAt = 7
        #expect(FileManager.default.fileExists(atPath: file.path))
        store.pausedAt = nil
        #expect(FileManager.default.fileExists(atPath: file.path) == false)
    }

    #if canImport(Darwin)
    @Test("the saved choice stays on this phone: no iCloud or computer backup")
    func notBackedUp() throws {
        let file = folder().appendingPathComponent("opening.json")
        OpeningChoiceStore(fileURL: file).pausedAt = 5
        let values = try file.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }
    #endif
}
