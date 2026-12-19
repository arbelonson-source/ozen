import GameController
import SwiftUI

enum HardwareKeyboard {
    static var isConnected: Bool {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-uiTestScreenshots") { return arguments.contains("-uiTestHardwareKeyboard") }
        #endif
        return GCKeyboard.coalesced != nil
    }
}

struct HardwareKeyboardTracking: ViewModifier {
    @Binding var connected: Bool
    let onConnect: () -> Void

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidConnect)) { _ in
                connected = HardwareKeyboard.isConnected
                onConnect()
            }
            .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidDisconnect)) { _ in
                connected = HardwareKeyboard.isConnected
            }
    }
}
