import Foundation
import Testing
@testable import OzenKit

@MainActor
@Suite("Hidden voices across two handovers")
struct HiddenVoiceSecondHandoverTests {
    @Test("The home computer keeps the reader hidden when the phone model could not load")
    func readerStaysHiddenAfterPhoneLoadFailure() async throws {
        let clock = TestClock()
        let cloud = FakeEngine(kind: .cloud)
        let phone = FakeEngine(kind: .whisperKit, availability: .unavailable(.modelLoadFailed, "load failed"))
        let home = FakeEngine(kind: .homeServer)
        home.reportsSpeechPositions = true
        let (pipeline, audio, _) = makePipeline(
            engines: [.cloud: cloud, .whisperKit: phone, .homeServer: home], now: { clock.now }
        )
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.engine = .cloud
        settings.homeServerAddress = "wss://192.168.1.20:8765"
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        settings.keywordAlerts = [KeywordAlert(phrase: "Avi")]
        var shown: [String] = []
        var alerts: [String] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            shown.append(contentsOf: pipeline?.segments.map(\.text) ?? [])
        }
        pipeline.onKeywordHits = { _, line in alerts.append(line.text) }
        await pipeline.start(settings: settings)
        try #require(pipeline.phase.isListening && pipeline.activeEngineKind == .cloud)

        cloud.emit(token(UUID(), "Avi is coming", at: clock.now))
        try #require(await eventually { pipeline.stats.tokensReceived == 1 })
        let reader = [Float](repeating: 0.5, count: 24_000)
        audio.push(reader)
        audio.push(reader)
        try #require(await eventually { pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == 2 })
        clock.advance(HiddenVoice.longestWait + 0.1)
        pipeline.commitStaleSegments()

        cloud.availability = .unavailable(.noInternet, "still offline")
        cloud.endStream(throwing: EngineUnavailability(kind: .noInternet, detail: "connection lost"))
        try #require(await eventually {
            pipeline.phase.isListening && pipeline.activeEngineKind == .homeServer && home.samplesSeen.count == 48_000
        })
        #expect(phone.prepareCount == 1)
        #expect(phone.samplesSeen.isEmpty)
        #expect(shown.isEmpty)

        // Only the home recognizer heard the replay. Its new ID needs the
        // voice windows captured before either handover.
        let before = pipeline.stats.tokensReceived
        home.emit(TranscriptToken(
            utteranceID: UUID(), text: "Avi is coming tomorrow", isFinal: true, timestamp: clock.now,
            speechStartSample: 0, speechEndSample: 48_000
        ))
        try #require(await eventually { pipeline.stats.tokensReceived > before })
        clock.advance(HiddenVoice.longestWait + 0.1)
        pipeline.commitStaleSegments()
        #expect(pipeline.segments.isEmpty)
        #expect(shown.isEmpty)
        #expect(alerts.isEmpty)

        let guestID = UUID()
        let guest = "Avi is already here"
        audio.push([Float](repeating: -0.5, count: 24_000))
        try #require(await eventually { home.samplesSeen.count == 72_000 })
        home.emit(TranscriptToken(
            utteranceID: guestID, text: guest, isFinal: true, timestamp: clock.now,
            speechStartSample: 48_000, speechEndSample: 72_000
        ))
        try #require(await eventually { pipeline.segments.last?.text == guest })
        #expect(pipeline.segments.map(\.id) == [guestID])
        #expect(pipeline.segments.map(\.text) == [guest])
        #expect(alerts == [guest])
    }
}
