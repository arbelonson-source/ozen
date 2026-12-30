import Foundation
import Testing
@testable import Ozen
import OzenKit

@MainActor
@Suite("Recordings that keep their screen")
struct RecordingOnScreenTests {
    private func model() -> TranscribeRecordingModel {
        let host = RecordingHostFake()
        host.installed = [WhisperModelCatalog.recommendedVariant]
        host.savesHistory = false
        let file = RecordingFile(url: URL(fileURLWithPath: "/tmp/Voice.m4a"), displayName: "Voice.m4a", cleanups: [])
        let transcriber = RecordingTranscriberFake { _, _ in
            .finished(lines: [TranscribedLine(startSeconds: 0, endSeconds: 1, text: "Hello")], endMissing: false)
        }
        return TranscribeRecordingModel(
            file: file, host: host, transcriber: transcriber, awake: RecordingAwakeFake(), background: RecordingBackgroundFake()
        )
    }

    @Test("a second recording still in setup cannot hide unsaved text underneath")
    func unsaved() async {
        let tracker = RecordingOnScreen()
        let first = model()
        await first.load()
        first.start()
        await first.runFinished()
        tracker.appeared(first, leave: {})
        let second = model()
        var closed = false
        tracker.appeared(second) { closed = true }
        #expect(tracker.keepsItsScreen)
        tracker.close(in: [.settings, .recording])
        #expect(!closed)
        tracker.disappeared(second)
        #expect(tracker.keepsItsScreen)
        tracker.disappeared(first)
        #expect(!tracker.isOpen)
    }

    @Test("asking for captions or Big Letters also closes a recording over Settings")
    func recordingOverSettings() throws {
        let tracker = RecordingOnScreen()
        var closed = 0
        tracker.appeared(model()) { closed += 1 }
        tracker.close(in: [.settings, .confirmation])
        #expect(closed == 0)
        let open: Set<CaptionCover> = [.settings, .recording]
        tracker.close(in: CaptionCover.closingForCaptions(open, recordingKeepsItsScreen: tracker.keepsItsScreen, bigLettersWritten: false))
        #expect(closed == 1)
        let closing = try #require(CaptionCover.closingForBigLetters(open, recordingKeepsItsScreen: tracker.keepsItsScreen))
        tracker.close(in: closing)
        #expect(closed == 2)
    }

    @Test("close leaves the top recording, then the one opened from History")
    func topmost() {
        let tracker = RecordingOnScreen()
        let history = model()
        let shared = model()
        var closed: [String] = []
        tracker.appeared(history) { closed.append("history") }
        tracker.appeared(shared) { closed.append("shared") }
        tracker.close(in: [.recording])
        #expect(closed == ["shared"])
        tracker.disappeared(shared)
        tracker.close(in: [.recording])
        #expect(closed == ["shared", "history"])
    }
}
