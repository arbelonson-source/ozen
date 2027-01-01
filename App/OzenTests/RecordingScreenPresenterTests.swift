import Testing
import UIKit
@testable import Ozen
import OzenKit

@MainActor
struct RecordingScreenPresenterTests {
    @Test("a share notice can be read once alongside the original question")
    func visibleNotice() async throws {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = try #require(scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)
        let previous = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            previous?.makeKey()
        }
        let dialog = UIAlertController(title: "Question", message: "Keep this?", preferredStyle: .alert)
        dialog.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        await withCheckedContinuation { continuation in
            root.present(dialog, animated: false) { continuation.resume() }
        }
        let folder = RecordingFiles.copiesFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("\(UUID()).wav")
        try Data().write(to: file)
        let settings = file.appendingPathExtension("json")
        defer {
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: settings)
        }
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { FakeEngine(kind: $0.engine) }, embedder: FakeEmbedder())
        let model = LiveCaptionViewModel(settingsStore: SettingsStore(fileURL: settings), pipeline: pipeline)
        let blocked = folder.appendingPathComponent("\(UUID()).wav")
        try Data().write(to: blocked)
        defer { try? FileManager.default.removeItem(at: blocked) }
        await RecordingScreenPresenter.open(blocked, viewModel: model, dialogChecks: 0)
        let retry = tr("סגרו קודם את המסך הזה ואז שתפו את הקובץ שוב.", "Close this screen first, then share the file again.")
        #expect(dialog.message == "Keep this?\n\n" + retry)
        #expect(dialog.presentedViewController == nil)
        dialog.message = "Keep this?"
        RecordingScreenPresenter.alert("Share again")
        RecordingScreenPresenter.alert("Share again")
        #expect(dialog.message == "Keep this?\n\nShare again")
        dialog.message = "Keep this?"
        let share = Task { await RecordingScreenPresenter.open(file, viewModel: model) }
        let waiting = tr("הקובץ ייפתח אחרי שהחלון הפתוח ייסגר.", "The file will open once the open dialog is closed.")
        for _ in 0..<100 where dialog.message == "Keep this?" { try await Task.sleep(for: .milliseconds(10)) }
        #expect(dialog.message == "Keep this?\n\n" + waiting)
        #expect(root.presentedViewController === dialog)
        #expect(dialog.actions.count == 1)
        await RecordingScreenPresenter.open(file, viewModel: model, dialogChecks: 0)
        #expect(dialog.message == "Keep this?\n\n" + waiting)
        #expect(FileManager.default.fileExists(atPath: file.path))
        dialog.dismiss(animated: false)
        await share.value
        let sheet = try #require(root.presentedViewController)
        #expect(!(sheet is UIAlertController))
        #expect(sheet.presentedViewController == nil)
        root.dismiss(animated: false)
    }
}
