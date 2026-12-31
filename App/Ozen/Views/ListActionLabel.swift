import SwiftUI

struct ListActionLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                configuration.icon
                configuration.title
            }
            .fixedSize()
            configuration.title
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
