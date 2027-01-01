import SwiftUI

struct ListActionLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.title
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }
}
