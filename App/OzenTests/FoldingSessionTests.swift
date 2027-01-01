import Testing
import SwiftUI
import UIKit
@testable import Ozen
@testable import OzenKit
import Foundation

@Suite("Caption screen on a foldable phone")
@MainActor
struct FoldingSessionTests {
    private let outer = CGSize(width: 375, height: 812)
    private let halfFolded = CGSize(width: 744, height: 560)
    private let unfolded = CGSize(width: 744, height: 1133)

    private func makeViewModel() -> LiveCaptionViewModel {
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("ozen-fold-test-\(UUID()).json")),
            pipeline: CaptionPipeline(
                audio: FakeAudioCapturer(),
                engineFactory: { settings in FakeEngine(kind: settings.engine) },
                embedder: FakeEmbedder()
            )
        )
        viewModel.pipeline.seedForScreenshots()
        return viewModel
    }

    private func settle(_ seconds: TimeInterval = 0.2) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    private struct Snapshot: Equatable {
        let ids: [UUID]
        let texts: [String]
        let committed: Int
        let listening: Bool
        let startedAt: TimeInterval?
        let phase: String
    }

    private func snapshot(_ viewModel: LiveCaptionViewModel) -> Snapshot {
        Snapshot(
            ids: viewModel.segments.map(\.id),
            texts: viewModel.segments.map(\.text),
            committed: viewModel.committedLineCount,
            listening: viewModel.isListening,
            startedAt: viewModel.pipeline.listeningStartedAt,
            phase: String(describing: viewModel.phase)
        )
    }

    @Test("folding, half folding and unfolding in the middle of a session leaves the lines, the count and the listening as they were")
    func sessionSurvivesFolding() async throws {
        let viewModel = makeViewModel()
        let before = snapshot(viewModel)
        #expect(before.listening)
        #expect(!before.ids.isEmpty)

        let window = UIWindow(frame: CGRect(origin: .zero, size: outer))
        let screen = UIHostingController(rootView: LiveCaptionView(viewModel: viewModel))
        window.rootViewController = screen
        window.isHidden = false
        await settle()

        let steps: [(String, CGSize)] = [
            ("outer", outer), ("half folded", halfFolded), ("unfolded", unfolded),
            ("outer", outer), ("unfolded", unfolded), ("half folded", halfFolded), ("outer", outer),
        ]
        for (name, size) in steps {
            window.frame = CGRect(origin: .zero, size: size)
            screen.view.frame = window.bounds
            screen.view.setNeedsLayout()
            screen.view.layoutIfNeeded()
            await settle()
            #expect(snapshot(viewModel) == before, "\(name): the session changed")
            #expect(screen.view.bounds.size == size, "\(name): the screen is \(screen.view.bounds.size), not \(size)")
        }
        window.isHidden = true
    }

    @Test("on the 5.4 inch outer screen the caption screen and settings are no wider than the screen, at three text sizes")
    func outerScreenFits() {
        let viewModel = makeViewModel()
        for textSize in [DynamicTypeSize.large, .xxxLarge, .accessibility5] {
            let captions = UIHostingController(rootView: LiveCaptionView(viewModel: viewModel).environment(\.dynamicTypeSize, textSize))
            let settings = UIHostingController(rootView: NavigationStack { SettingsView(viewModel: viewModel) }.environment(\.dynamicTypeSize, textSize))
            let control = CaptionSizeControl(viewModel: viewModel, identifier: "settingsTextSize")
                .environment(\.dynamicTypeSize, textSize)
            let row = UIHostingController(rootView: control)
            let room = CGSize(width: outer.width - 64, height: .infinity)
            #expect(row.sizeThatFits(in: room).width <= room.width + 0.5, "\(textSize): the text size slider is too wide")
            #expect(captions.sizeThatFits(in: outer).width <= outer.width + 0.5, "\(textSize): the caption screen is too wide")
            #expect(settings.sizeThatFits(in: outer).width <= outer.width + 0.5, "\(textSize): settings are too wide")
        }
    }
}
