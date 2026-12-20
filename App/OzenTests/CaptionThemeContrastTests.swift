import Testing
@testable import OzenKit

@Suite("Caption theme contrast")
@MainActor
struct CaptionThemeContrastTests {
    private let minimumPendingTextContrast = 7.0

    private func pendingRatio(_ theme: DisplayPreferences.Theme) -> Double {
        let look = CaptionColors.look(for: theme)
        return ContrastRatio.ratio(foreground: look.pendingText, alpha: look.pendingAlpha, overBackground: look.background)
    }

    @Test("dark theme: pending text on black")
    func dark() {
        #expect(pendingRatio(.dark) >= minimumPendingTextContrast)
    }

    @Test("high-contrast theme: pending text on black")
    func highContrast() {
        #expect(pendingRatio(.highContrast) >= minimumPendingTextContrast)
    }

    @Test("light theme: pending text on white")
    func light() {
        #expect(pendingRatio(.light) >= minimumPendingTextContrast)
    }
}
