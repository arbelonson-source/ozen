import Foundation
import Testing
import UIKit
@testable import Ozen

@Suite("Copied captions stay on this device and don't stay for good")
@MainActor
struct PrivateClipboardCopyTests {
    @Test("the copy is for this device only and goes after ten minutes")
    func options() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let options = PrivateClipboard.options(now: now)
        #expect(options[.localOnly] as? Bool == true)
        #expect(options[.expirationDate] as? Date == now.addingTimeInterval(600))
    }

    @Test("what was copied pastes as the same text, Hebrew and long reports too")
    func pastesAsText() {
        let board = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: board.name) }
        for text in ["התור ב־10:30, 050-123-4567", String(repeating: "report line\n", count: 5_000)] {
            PrivateClipboard.copy(text, to: board)
            #expect(board.string == text)
            #expect(board.hasStrings)
        }
    }
}
