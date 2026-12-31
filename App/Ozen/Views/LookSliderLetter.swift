import SwiftUI
import OzenKit

struct LookSliderLetter: View {
    let large: Bool

    var body: some View {
        Text(tr("א", "A"))
            .font((large ? Font.largeTitle : .title3).weight(.semibold))
            .foregroundStyle(OzenPalette.ink)
            .accessibilityHidden(true)
    }
}
