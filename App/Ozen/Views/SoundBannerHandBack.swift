import SwiftUI
import OzenKit

private struct SoundBannerHandBack: ViewModifier {
    let isCovered: Bool
    let viewModel: LiveCaptionViewModel
    @Binding var banner: SoundAlert?
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverRunning
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.onChange(of: isCovered) { _, covered in
            guard !covered, let alert = viewModel.bannerSoundAlert,
                  viewModel.soundAlerts.contains(where: { $0.id == alert.id }),
                  AlertBannerTimer.handsBack(secondsLeft: viewModel.bannerSecondsLeft(for: alert), voiceOverRunning: voiceOverRunning),
                  alert.takesBanner(from: banner)
            else { return }
            withAnimation(reduceMotion ? nil : .default) { banner = alert }
        }
    }
}

extension View {
    func handsBackSoundBanner(afterCovering isCovered: Bool, viewModel: LiveCaptionViewModel, banner: Binding<SoundAlert?>) -> some View {
        modifier(SoundBannerHandBack(isCovered: isCovered, viewModel: viewModel, banner: banner))
    }
}
