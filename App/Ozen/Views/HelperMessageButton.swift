import OzenKit
import SwiftUI

struct HelperMessageButton: View {
    let message: URL
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            openURL(message)
        } label: {
            Label(HelperContact.buttonTitle(), systemImage: "message.fill")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 32)
        }
        .ozenGlassButton()
        .controlSize(.large)
        .accessibilityIdentifier("helperMessageButton")
    }
}
