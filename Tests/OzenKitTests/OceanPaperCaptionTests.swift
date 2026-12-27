import Foundation
import Testing
@testable import OzenKit

struct OceanPaperCaptionTests {
    @Test("The two extra looks keep their settings names and leave automatic text size alone")
    func savedThemeDoesNotPinThePhoneSize() throws {
        let presets: [(String, DisplayPreferences.Theme)] = [("ocean", .ocean), ("paper", .paper)]
        for (name, theme) in presets {
            let data = Data(#"{"display":{"theme":"\#(name)","boldText":true}}"#.utf8)
            let settings = try JSONDecoder().decode(AppSettings.self, from: data)
            #expect(settings.display.theme == theme)
            #expect(settings.display.boldText)
            #expect(!settings.display.fontSizeChosen)
            let saved = try JSONEncoder().encode(settings)
            let loaded = try JSONDecoder().decode(AppSettings.self, from: saved)
            #expect(loaded.display == settings.display)
            #expect(loaded.display.drawn(bodySize: 53).fontSize == DisplayPreferences.fontSize(followingBodySize: 53))
        }
    }

    @Test("Named and unnamed speaker labels stay readable on both tinted backgrounds")
    func speakerContrastOnTintedSurfaces() {
        for theme in [DisplayPreferences.Theme.ocean, .paper] {
            let look = CaptionColors.look(for: theme)
            let names = look.isLight ? CaptionColors.speakerOnLight : CaptionColors.speakerOnDark
            let unnamed = look.isLight ? CaptionColors.unnamedSpeakerOnLight : CaptionColors.unnamedSpeakerOnDark
            for color in names + [unnamed] {
                #expect(ContrastRatio.between(color, look.background) >= 4.5, "\(theme) speaker \(color)")
            }
        }
    }
}
