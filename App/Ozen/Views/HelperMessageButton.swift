import OzenKit
import SwiftUI

/// The status line says to ask whoever set up the phone; this writes to
/// them. It stays until the problem is gone.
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
