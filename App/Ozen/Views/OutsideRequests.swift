import SwiftUI
import OzenKit

struct OutsideRequests: ViewModifier {
    let viewModel: LiveCaptionViewModel
    let showBigText: () -> Void
    let showCaptions: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: viewModel.isShowingBigText, initial: true) { _, asked in
                if asked { showBigText() }
            }
            .onChange(of: viewModel.captionsAskedToFront, initial: true) { _, asked in
                if asked { showCaptions() }
            }
    }
}
