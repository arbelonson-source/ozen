import Foundation
import Testing
@testable import OzenKit
@testable import OzenPlatform

@MainActor
struct FreshReadingTests {
    @Test func onlyFreshReadingsConfirmWords() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/logic/fresh-readings.json")
        for words in try JSONDecoder().decode([[String]].self, from: Data(contentsOf: file)) {
            let pipeline = CaptionPipeline(
                audio: AVAudioInputManager(), engineFactory: { _ in WhisperKitEngine() }, embedder: MFCCSpeakerEmbedder()
            )
            let id = UUID()
            var previous: TranscriptToken?
            for (index, text) in words.prefix(3).enumerated() {
                let pass = TranscriptToken(
                    utteranceID: id, text: text, isFinal: false, timestamp: Double(index + 1),
                    speechEndSample: (index + 1) * 16_000
                )
                let token = try #require(WhisperKitEngine.reportedToken(
                    pass, lastText: previous?.text ?? "", lastConfidence: previous?.confidence
                ))
                #expect(token.reusesPreview == text.isEmpty)
                #expect(token.speechEndSample == pass.speechEndSample)
                pipeline.handle(token: token)
                #expect(pipeline.segments.first?.text == (index == 2 ? words[3] : words[0]))
                previous = token
            }
            let final = TranscriptToken(utteranceID: id, text: "", isFinal: true, timestamp: 4)
            let fallback = try #require(WhisperKitEngine.reportedToken(
                final, lastText: previous?.text ?? "", lastConfidence: previous?.confidence
            ))
            #expect(fallback.reusesPreview)
            pipeline.handle(token: fallback)
            #expect(pipeline.segments.first?.isCommitted == true)
            #expect(pipeline.segments.first?.text == words[2])
        }
    }
}
