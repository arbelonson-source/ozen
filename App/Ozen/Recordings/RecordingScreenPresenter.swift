import OzenKit
import SwiftUI
import UIKit

@MainActor
enum RecordingScreenPresenter {
    private static var opening = Set<URL>()

    static func open(_ url: URL, viewModel: LiveCaptionViewModel, dialogChecks: Int = 240) async {
        guard opening.insert(url).inserted else { return }
        defer { opening.remove(url) }
        if let busy = FileTranscriptionProblem.forNewShare(isTranscribing: viewModel.pipeline.isTranscribingRecording) {
            alert(busy.message)
            return
        }
        do {
            let file = try await RecordingFiles.open(url)
            await waitForDialogToClear(checks: dialogChecks)
            if let busy = FileTranscriptionProblem.forNewShare(isTranscribing: viewModel.pipeline.isTranscribingRecording) {
                file.finish()
                alert(busy.message)
                return
            }
            let model = TranscribeRecordingModel(file: file, host: LiveRecordingHost(viewModel: viewModel))
            present(model, over: viewModel)
        } catch {
            alert(FileTranscriptionProblem.couldNotRead.message)
        }
    }

    /// A confirmation dialog on top can't show a new screen and would be
    /// closed by trying: the file is kept and shown once the dialog is gone.
    private static func waitForDialogToClear(checks: Int) async {
        guard topController() is UIAlertController else { return }
        RecordingShareNotice.show(RecordingShareNotice.waiting, on: topController())
        for _ in 0..<checks {
            try? await Task.sleep(for: .milliseconds(500))
            if !(topController() is UIAlertController) { return }
        }
    }

    private static func present(_ model: TranscribeRecordingModel, over viewModel: LiveCaptionViewModel) {
        guard let top = topController(), !(top is UIAlertController) else {
            RecordingShareNotice.show(tr("סגרו קודם את המסך הזה ואז שתפו את הקובץ שוב.", "Close this screen first, then share the file again."), on: topController())
            Task { await model.close() }
            return
        }
        let controller = UIHostingController(rootView: AnyView(EmptyView()))
        controller.rootView = AnyView(
            NavigationStack {
                TranscribeRecordingView(model: model, onClose: { [weak controller] in controller?.dismiss(animated: true) })
            }
            .alertOverlay(for: viewModel)
            .environment(\.ozenDisplay, viewModel.display)
            .buttonStyle(OzenButtonStyle())
        )
        top.present(controller, animated: true)
    }

    #if DEBUG
    static func openSeededForScreenshots(viewModel: LiveCaptionViewModel) {
        present(VoiceOverWalkFixtures.recordingModel(viewModel, partway: false), over: viewModel)
    }
    #endif

    static func alert(_ message: String) {
        guard let top = topController(), !(top is UIAlertController) else {
            RecordingShareNotice.show(message, on: topController())
            return
        }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: tr("סגירה", "Close"), style: .cancel))
        top.present(alert, animated: true)
    }

    private static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var top = scene?.keyWindow?.rootViewController ?? scene?.windows.first?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}
