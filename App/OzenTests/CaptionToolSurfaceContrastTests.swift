import OzenKit
import Testing
@testable import Ozen

@MainActor
struct CaptionToolSurfaceContrastTests {
    @Test("The size readout, control handle and both jump buttons stay legible over light or dark words")
    func floatingToolsKeepContrast() {
        let opacity = CaptionToolSurface.backingOpacity
        for theme in DisplayPreferences.Theme.allCases {
            let look = CaptionColors.look(for: theme)
            for behind in [CaptionColors.white, CaptionColors.black] {
                let surface: CaptionColors.RGB = (
                    look.background.red * opacity + behind.red * (1 - opacity),
                    look.background.green * opacity + behind.green * (1 - opacity),
                    look.background.blue * opacity + behind.blue * (1 - opacity)
                )
                #expect(ContrastRatio.between(look.chrome, surface) >= 4.5, "\(theme) over \(behind)")
            }
        }
    }
}
