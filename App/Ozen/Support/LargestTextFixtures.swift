#if DEBUG
import Foundation
import OzenKit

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
        if arguments.contains("-uiTestPaused") {
            viewModel.pipeline.pauseForScreenshots()
            _ = viewModel.takeFirstAppearance()
        }
        if arguments.contains("-uiTestBackupQuestion") {
            viewModel.backupOfferedAfterPairing = true
        }
        return viewModel
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }
}
#endif
