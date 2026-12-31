import SwiftUI

@MainActor
final class KeptTyping {
    static let shared = KeptTyping()
    private static let closingSeconds: TimeInterval = 2
    private var texts: [String: String] = [:]
    private var closedAt: TimeInterval?
    private let now: () -> TimeInterval

    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) { self.now = now }

    func closingForCall() { closedAt = now() }

    func left(_ text: String, in form: String) {
        guard let closedAt, now() - closedAt < Self.closingSeconds, !text.isEmpty else { return }
        texts[form] = text
    }

    func take(from form: String) -> String? { texts.removeValue(forKey: form) }
}

extension View {
    func keepsTyping(_ text: Binding<String>, in form: String) -> some View {
        task { if let kept = KeptTyping.shared.take(from: form) { text.wrappedValue = kept } }
            .onDisappear { KeptTyping.shared.left(text.wrappedValue, in: form) }
    }
}
