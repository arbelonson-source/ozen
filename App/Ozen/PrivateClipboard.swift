import UIKit
import UniformTypeIdentifiers

@MainActor
enum PrivateClipboard {
    static let secondsKept: TimeInterval = 600

    static func copy(_ text: String, to board: UIPasteboard = .general) {
        board.setItems([[UTType.utf8PlainText.identifier: text]], options: options(now: Date()))
    }

    static func options(now: Date) -> [UIPasteboard.OptionsKey: Any] {
        [.localOnly: true, .expirationDate: now.addingTimeInterval(secondsKept)]
    }
}
