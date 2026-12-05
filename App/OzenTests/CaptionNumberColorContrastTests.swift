import SwiftUI
import Testing
@testable import Ozen
@testable import OzenKit

@Suite("Caption number colour contrast")
@MainActor
struct CaptionNumberColorContrastTests {
    private func rgb(_ color: Color) -> (red: Double, green: Double, blue: Double) {
        let resolved = color.resolve(in: EnvironmentValues())
        return (Double(resolved.red), Double(resolved.green), Double(resolved.blue))
    }

    @Test("yellow on black: numbers are 3:1 apart from the yellow text and from the black")
    func highContrastNumbers() {
        let theme = CaptionTheme(.highContrast)
        #expect(ContrastRatio.between(rgb(theme.numberText), rgb(theme.text)) >= 3.0)
        #expect(ContrastRatio.between(rgb(theme.numberText), rgb(theme.background)) >= 3.0)
    }
}
