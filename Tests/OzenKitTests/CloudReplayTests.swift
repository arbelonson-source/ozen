import Foundation
import Testing
@testable import OzenKit

@Suite("Cloud captions that fail hand the lost speech to the phone's model")
@MainActor
struct CloudReplayTests {
    private func rig() -> (CaptionPipeline, FakeAudioCapturer, FakeEngine, FakeEngine) {
        let cloud = FakeEngine(kind: .cloud)
        let phone = FakeEngine(kind: .whisperKit)
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(
            audio: audio,
            engineFactory: { $0.engine == .cloud ? cloud : phone },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        return (pipeline, audio, cloud, phone)
    }

    private var cloudSettings: AppSettings {
        var settings = AppSettings.default
        settings.engine = .cloud
        return settings
    }

    private func speech(seconds: Double, level: Float) -> [[Float]] {
        (0..<Int(seconds * 10)).map { _ in
            (0..<1_600).map { $0 % 2 == 0 ? level : -level }
        }
    }

    private func said(_ pipeline: CaptionPipeline, _ audio: FakeAudioCapturer, seconds: Double, level: Float) async {
        let before = pipeline.stats.audioSecondsReceived
        for chunk in speech(seconds: seconds, level: level) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= before + seconds - 0.01 })
    }

    private func fail(_ cloud: FakeEngine, _ pipeline: CaptionPipeline, _ kind: EngineUnavailability.Kind) async {
        cloud.endStream(throwing: EngineUnavailability(kind: kind, detail: "gone"))
        #expect(await eventually { pipeline.isCoveringForCloud && pipeline.phase.isListening })
    }

    private func finishedLineA(_ pipeline: CaptionPipeline, _ audio: FakeAudioCapturer, _ cloud: FakeEngine) async {
        await pipeline.start(settings: cloudSettings)
        #expect(pipeline.phase.isListening)
        await said(pipeline, audio, seconds: 3, level: 0.1)
        cloud.emit(TranscriptToken(utteranceID: UUID(), text: "line A is done", isFinal: true, timestamp: 1_000))
        #expect(await eventually { pipeline.segments.count == 1 })
    }

    @Test("a cloud that finished line A and fails in the middle of line B: the phone hears B and not A again")
    func replaysTheSentenceThatWasCutOff() async {
        for kind in [EngineUnavailability.Kind.noInternet, .cloudKeyNeeded, .cloudOutOfCredit] {
            let (pipeline, audio, cloud, phone) = rig()
            await finishedLineA(pipeline, audio, cloud)
            await said(pipeline, audio, seconds: 6, level: 0.2)
            await fail(cloud, pipeline, kind)
            audio.push([Float](repeating: 0.5, count: 1_600))
            #expect(await eventually { phone.samplesSeen.contains(0.5) }, "\(kind)")

            let heard = phone.samplesSeen
            let live = heard.firstIndex(of: 0.5) ?? 0
            #expect(heard[..<live].filter { abs($0) == 0.2 }.count == 96_000, "\(kind)")
            #expect(heard[..<live].filter { abs($0) == 0.1 }.count <= 32_000, "\(kind)")
            phone.emit(TranscriptToken(utteranceID: UUID(), text: "line B is done", isFinal: true, timestamp: 2_000))
            #expect(await eventually { pipeline.segments.count == 2 }, "\(kind)")
            #expect(pipeline.segments.map(\.text) == ["line A is done", "line B is done"], "\(kind)")
        }
    }

    /// The cloud hears `cutOff`, fails, and the phone writes `rewritten`, a
    /// line each. The names told, the ones still in the list, and the pipeline.
    private func afterAFailure(cutOff: String, rewritten: [String], liveAfter: Double = 0, positions: Bool = false) async -> (told: [String], pipeline: CaptionPipeline) {
        let (pipeline, audio, cloud, phone) = rig()
        phone.reportsSpeechPositions = positions
        var settings = cloudSettings
        settings.keywordAlerts = [KeywordAlert(phrase: "Dana")]
        var told: [String] = []
        pipeline.onKeywordHits = { hits, line in told += hits.map { _ in line.text } }
        await pipeline.start(settings: settings)
        await said(pipeline, audio, seconds: 1, level: 0.2)
        cloud.emit(TranscriptToken(utteranceID: UUID(), text: cutOff, isFinal: false, timestamp: 1_000))
        #expect(await eventually { pipeline.segments.count == 1 })
        await said(pipeline, audio, seconds: 1, level: 0.2)
        await fail(cloud, pipeline, .noInternet)
        audio.push([Float](repeating: 0.5, count: 1_600))
        #expect(await eventually { phone.samplesSeen.contains(0.5) })
        let replayed = phone.samplesSeen.firstIndex(of: 0.5) ?? 0
        for (index, words) in rewritten.enumerated() {
            if index > 0, liveAfter > 0 {
                let before = phone.samplesSeen.count
                await said(pipeline, audio, seconds: liveAfter, level: 0.3)
                #expect(await eventually { phone.samplesSeen.count >= before + Int(liveAfter * 16_000) })
            }
            let heard = pipeline.stats.tokensReceived
            phone.emit(TranscriptToken(
                utteranceID: UUID(), text: words, isFinal: true, timestamp: 2_000 + Double(index),
                speechStartSample: positions ? index * replayed : nil, speechEndSample: positions ? (index + 1) * replayed : nil
            ))
            #expect(await eventually { pipeline.stats.tokensReceived == heard + 1 })
        }
        #expect(pipeline.segments.map(\.text) == rewritten)
        return (told, pipeline)
    }

    @Test("a name told before the cloud failed is not told again when the phone rewrites the line")
    func aRewrittenLineIsNotToldAgain() async throws {
        let (told, pipeline) = await afterAFailure(cutOff: "tell Dana to", rewritten: ["please tell Dana to come"])
        #expect(told == ["tell Dana to"])
        let hit = try #require(pipeline.keywordHits.first)
        #expect(pipeline.keywordHits.count == 1)
        #expect(hit.segmentID == pipeline.segments.first?.id)
        #expect(hit.match.wordIndex == 2)
        #expect(pipeline.keywordHitSegmentIDs == Set(pipeline.segments.map(\.id)))
        pipeline.stop()
    }

    @Test("a name the line did not say before the failure, or says once more, is told")
    func aNewCallInTheRewrittenLineIsTold() async {
        for (cutOff, rewritten, wanted) in [
            ("tell her to", ["tell Dana to come"], ["tell Dana to come"]),
            ("tell Dana to", ["tell Dana to come now Dana"], ["tell Dana to", "tell Dana to come now Dana"]),
            ("tell Dana to", ["tell her to come", "Dana come", "Dana"], ["tell Dana to", "Dana"]),
        ] {
            let (told, pipeline) = await afterAFailure(cutOff: cutOff, rewritten: rewritten)
            #expect(told == wanted, "\(rewritten)")
            pipeline.stop()
        }
    }

    @Test("a live call after the replay is told, also when the replay never wrote the name")
    func aLiveCallAfterTheReplayIsTold() async {
        for positions in [false, true] {
            let (told, pipeline) = await afterAFailure(
                cutOff: "tell Dana to", rewritten: ["tell her to come", "Dana come here"],
                liveAfter: positions ? 0 : CaptionPipeline.replayWordsGraceSeconds + 1, positions: positions
            )
            #expect(told == ["tell Dana to", "Dana come here"], "\(positions)")
            pipeline.stop()
        }
    }

    @Test("a failure with nothing finished replays at most the replay window")
    func nothingFinishedIsCapped() async {
        let (pipeline, audio, cloud, phone) = rig()
        await pipeline.start(settings: cloudSettings)
        await said(pipeline, audio, seconds: 40, level: 0.2)
        await fail(cloud, pipeline, .noInternet)
        audio.push([Float](repeating: 0.5, count: 1_600))
        #expect(await eventually { phone.samplesSeen.count >= 1_600 + 320_000 })
        try? await Task.sleep(for: .milliseconds(100))

        #expect(phone.samplesSeen.count == 320_000 + 1_600)
    }
}
