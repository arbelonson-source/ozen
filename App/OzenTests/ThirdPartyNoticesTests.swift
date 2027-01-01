import Foundation
import Testing

struct ThirdPartyNoticesTests {
    @Test func theAppCarriesReadableLicenses() throws {
        let file = try #require(Bundle.main.url(forResource: "THIRD-PARTY-NOTICES", withExtension: "txt"))
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(!text.contains("LiteRT"))
        #expect(!text.contains("whisper.cpp"))
        for name in ["WhisperKit", "WeSpeaker", "Silero", "MIT License", "Apache License"] {
            #expect(text.contains(name))
        }
    }
}
