import Foundation
import Testing
import OzenKit

struct HighContrastButtonsTests {
    private struct Example: Decodable {
        let display: DisplayPreferences
        let system, saved, effective: Bool
    }

    @Test func sharedCases() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/logic/high-contrast-buttons.json")
        let examples = try JSONDecoder().decode([Example].self, from: Data(contentsOf: url))
        #expect(examples.count >= 7)
        for example in examples {
            #expect(example.display.usesHighContrastButtons(system: example.system) == example.effective)
            #expect(example.display.highContrastButtons == example.saved)
            var settings = AppSettings.default
            settings.display = example.display
            settings.display.colorEachSpeaker = true
            let data = try JSONEncoder().encode(settings)
            let restored = try JSONDecoder().decode(AppSettings.self, from: data)
            #expect(restored.display.highContrastButtons == example.saved)
            #expect(restored.display.colorEachSpeaker)
            #expect(!example.display.colorEachSpeaker)
        }
    }
}
