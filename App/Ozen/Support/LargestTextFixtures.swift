#if DEBUG
import Foundation
import OzenKit
import OzenPlatform

enum LargestTextFixtures {
    @MainActor
    static func viewModel(variant: ScreenshotFixtures.Variant) -> LiveCaptionViewModel {
        let viewModel = ScreenshotFixtures.viewModel(variant: variant)
        let arguments = ProcessInfo.processInfo.arguments
        if let language = value(after: "-uiTestUILanguage", in: arguments).flatMap(AppLanguage.init(rawValue:)) {
            viewModel.setAppLanguage(language)
            viewModel.pipeline.seedForScreenshots()
        }
        if let spoken = value(after: "-uiTestSpokenLanguage", in: arguments).flatMap(UILanguage.init(rawValue:)) {
            viewModel.pipeline.pauseForScreenshots()
            _ = viewModel.takeFirstAppearance()
            Task { await viewModel.setSpokenLanguage(spoken) }
        }
        if arguments.contains("-uiTestSecureLinkFailed") {
            viewModel.pipeline.pauseForScreenshots()
            _ = viewModel.takeFirstAppearance()
            Task {
                try? await Task.sleep(for: .seconds(4))
                viewModel.pipeline.failSecureLinkForScreenshots()
            }
        }
        if arguments.contains("-uiTestFirstPairingWriteFails") {
            var firstWrite = true
            viewModel.saveHomeServerCode = { _ in
                defer { firstWrite = false }
                return !firstWrite
            }
        }
        if arguments.contains("-uiTestPaused") {
            viewModel.pipeline.pauseForScreenshots()
            _ = viewModel.takeFirstAppearance()
        }
        if let sound = value(after: "-uiTestAwaySound", in: arguments), let event = SoundEventCatalog.event(for: sound) {
            let heardAt = Date().timeIntervalSince1970 - 600
            viewModel.seedAwaySoundForScreenshots(SoundAlert(event: event, confidence: 0.9, timestamp: heardAt), heardAt: heardAt)
        }
        if let problem = value(after: "-uiTestHomeComputer", in: arguments) {
            showHomeComputerProblem(problem, on: viewModel)
        }
        if arguments.contains("-uiTestBackupQuestion") {
            viewModel.backupOfferedAfterPairing = true
        }
        if arguments.contains("-uiTestPairingLink"), let link = URL(string: "ozen://pair?address=wss%3A%2F%2F192.168.1.20%3A8766&code=example-code-123&pin=EqUZTsqNgJ8Ol0fkhpLbMwToY-7X9n7_oEzJ2hZACBk") {
            viewModel.pipeline.pauseForScreenshots()
            _ = viewModel.takeFirstAppearance()
            viewModel.openURL(link)
        }
        return viewModel
    }

    @MainActor
    static func showHomeComputerProblem(_ problem: String, on viewModel: LiveCaptionViewModel) {
        let busy = problem == "busy"
        HomeServerCodeStore.showForScreenshots("example-code-123")
        viewModel.pipeline.pauseForScreenshots()
        _ = viewModel.takeFirstAppearance()
        viewModel.seedHomeComputerProblemForScreenshots(busy ? .busy : .answeredWrongly)
        Task {
            try? await Task.sleep(for: .seconds(4))
            viewModel.pipeline.failHomeComputerForScreenshots(busy: busy)
        }
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }
}
#endif
