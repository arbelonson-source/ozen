import OzenKit
import SwiftUI

/// The VoiceOver rotors on the caption list (see `CaptionRotor`).
struct CaptionRotors: ViewModifier {
    let starred: [CaptionRotor.Entry]
    let turns: [CaptionRotor.Entry]

    func body(content: Content) -> some View {
        content
            .accessibilityRotor(tr("שורות מסומנות", "Starred lines")) { entries(starred) }
            .accessibilityRotor(tr("חילופי דוברים", "Speaker turns")) { entries(turns) }
    }

    private func entries(_ lines: [CaptionRotor.Entry]) -> some AccessibilityRotorContent {
        ForEach(lines) { AccessibilityRotorEntry($0.label, id: $0.id) }
    }
}
