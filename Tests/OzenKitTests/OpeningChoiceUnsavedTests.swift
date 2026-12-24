import Foundation
import Testing
@testable import OzenKit

final class RefusingDisk: @unchecked Sendable {
    private let lock = NSLock()
    private var refusing = false

    var refuses: Bool {
        get { lock.withLock { refusing } }
        set { lock.withLock { refusing = newValue } }
    }

    var disk: OpeningChoiceDisk {
        OpeningChoiceDisk(
            read: OpeningChoiceDisk.standard.read,
            write: { data, file in
                if self.refuses { throw CocoaError(.fileWriteNoPermission) }
                try OpeningChoiceDisk.standard.write(data, file)
            },
            remove: { file in
                if self.refuses { throw CocoaError(.fileWriteNoPermission) }
                try OpeningChoiceDisk.standard.remove(file)
            }
        )
    }
}

private final class Notes {
    var list: [String] = []
}

@Suite("Opening choice the phone could not save")
struct OpeningChoiceUnsavedTests {
    private let file = FileManager.default.temporaryDirectory
        .appendingPathComponent("ozen-opening-unsaved-\(UUID())", isDirectory: true)
        .appendingPathComponent("opening.json")
    private let refusing = RefusingDisk()
    private let notes = Notes()

    private func store() -> OpeningChoiceStore {
        let store = OpeningChoiceStore(fileURL: file, disk: refusing.disk)
        let notes = notes
        store.report = { notes.list.append($0) }
        return store
    }

    private func onDisk() -> OpeningChoiceStore {
        OpeningChoiceStore(fileURL: file)
    }

    @Test("the store says whether the pause reached the phone")
    func saysWhetherItLanded() {
        let store = store()
        #expect(store.savePause(at: 5))
        #expect(!store.isUnsaved)
        refusing.refuses = true
        #expect(!store.savePause(at: 6))
        #expect(store.isUnsaved)
        #expect(!store.saveSoundsOnly(true))
    }

    @Test("with nothing saved, removing the pause counts as done")
    func nothingToRemove() {
        let store = store()
        #expect(store.savePause(at: nil))
        #expect(store.saveSoundsOnly(false))
        #expect(!store.isUnsaved)
        #expect(notes.list.isEmpty)
    }

    @Test("a pause the phone could not save holds while Ozen stays open, is noted, and is written at the next chance")
    func failedWriteHoldsAndIsWrittenAgain() {
        let store = store()
        refusing.refuses = true
        #expect(!store.savePause(at: 100))
        #expect(store.pausedAt(now: 200) == 100)
        #expect(store.pauseHolds(now: 200))
        #expect(onDisk().pausedAt == nil)
        #expect(notes.list.count == 1)
        #expect(!store.saveAgain())
        #expect(notes.list.count == 1)

        refusing.refuses = false
        #expect(store.saveAgain())
        #expect(!store.isUnsaved)
        #expect(onDisk().pausedAt == 100)
        #expect(notes.list.count == 2)
        #expect(store.saveAgain())
        #expect(notes.list.count == 2)
    }

    @Test("a pause the phone could not remove counts as removed while Ozen stays open, and is removed at the next read")
    func failedRemovalIsRemovedAtTheNextRead() {
        let store = store()
        store.pausedAt = 100
        refusing.refuses = true
        #expect(!store.savePause(at: nil))
        #expect(store.pausedAt(now: 200) == nil)
        #expect(!store.pauseHolds(now: 200))
        #expect(onDisk().pausedAt == 100)
        #expect(notes.list.count == 1)

        refusing.refuses = false
        #expect(store.pausedAt(now: 201) == nil)
        #expect(!store.isUnsaved)
        #expect(onDisk().pausedAt == nil)
        #expect(notes.list.count == 2)
    }

    @Test("a pause made after a removal the phone refused is the one saved")
    func pauseAfterFailedRemoval() {
        let store = store()
        store.pausedAt = 100
        refusing.refuses = true
        store.pausedAt = nil
        refusing.refuses = false
        #expect(store.savePause(at: 300))
        #expect(!store.isUnsaved)
        #expect(onDisk().pausedAt == 300)
    }

    @Test("a sounds-only choice the phone could not save is written at the next chance, with the pause beside it left as it was")
    func soundsOnlyWrittenAgain() {
        let store = store()
        store.pausedAt = 100
        refusing.refuses = true
        #expect(!store.saveSoundsOnly(true))
        #expect(store.soundsOnlyChosen)
        #expect(onDisk().soundsOnlyChosen == false)

        refusing.refuses = false
        #expect(store.saveSoundsOnly(true))
        #expect(onDisk().soundsOnlyChosen)
        #expect(onDisk().pausedAt == 100)
    }

    @Test("a pause stamped after now, from a clock set back, keeps the microphone off and is counted from now on, so it ends within twelve hours")
    func futureStampIsCountedFromNow() {
        let now: TimeInterval = 1_800_000_000
        let store = store()
        store.pausedAt = now + 30 * 60 * 60
        #expect(store.pauseHolds(now: now))
        #expect(store.pausedAt(now: now) == now)
        #expect(onDisk().pausedAt == now)
        #expect(store.pauseHolds(now: now + FirstAppearanceStart.pauseHoldsSeconds - 1))
        #expect(!store.pauseHolds(now: now + FirstAppearanceStart.pauseHoldsSeconds))
    }

    @Test("a pause from the past is left as it was stamped")
    func pastStampIsLeft() {
        let store = store()
        store.pausedAt = 100
        #expect(store.pausedAt(now: 5_000) == 100)
        #expect(onDisk().pausedAt == 100)
    }
}
