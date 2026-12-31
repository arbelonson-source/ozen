import Foundation
import Testing
@testable import OzenKit

@Suite("A short silence after a hidden reader is shown again or deleted", .serialized)
@MainActor
struct HiddenVoicePauseTests {
    enum Ending: CaseIterable, Sendable {
        /// The recognizer ends the reader's only line after the silence.
        case endpoint
        /// The edit comes before the end of the sentence has been checked.
        case uncheckedEnd
        /// The reader paused earlier too, so a second line carries the rest.
        case newLine
        /// The first words were already waiting when the person made the edit.
        case heldPreview
        /// A guest's unfinished line is on screen and the reader's words join it.
        case guestLine
    }

    // Quiet enough that nobody is talking, with the odd louder sample every
    // real microphone has. A silence of exact zeros hides mistakes here.
    // Below zero, because the fake voice model takes the rest for the reader.
    private static let roomNoise = (0..<1_600).map { Float($0 % 10 == 0 ? -0.002 : -0.0003) }

    @Test("The recognizer returns a reader's earlier words after a short silence and only the guest appears",
          arguments: Ending.allCases, [true, false])
    func silenceAfterEdit(ending: Ending, timed: Bool) async throws {
        for delete in [false, true] {
            for guestFirst in ending == .guestLine ? [true] : [false, true] {
                for noisy in [false, true] {
                    try await check(ending, timed: timed, delete: delete, guestFirst: guestFirst, noisy: noisy)
                }
            }
        }
    }

    private func check(_ ending: Ending, timed: Bool, delete: Bool, guestFirst: Bool, noisy: Bool) async throws {
        let scenario: Comment = "\(ending), timed \(timed), delete \(delete), guest first \(guestFirst), noisy \(noisy)"
        let engine = FakeEngine()
        engine.reportsSpeechPositions = timed
        let clock = TestClock()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine], now: { clock.now })
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        settings.keywordAlerts = [KeywordAlert(phrase: "Dana")]
        await pipeline.start(settings: settings)

        var states: [[String]] = []
        var alerts: [String] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in states.append(pipeline?.segments.map(\.text) ?? []) }
        pipeline.onKeywordHits = { _, line in alerts.append(line.text) }
        var position = 0, chunks = 0, received = 0

        func hear(_ chunk: [Float], times: Int) async throws {
            for _ in 0..<times { audio.push(chunk) }
            position += chunk.count * times
            chunks += times
            try #require(await eventually {
                engine.samplesSeen.count == position && pipeline.stats.audioChunksReceived == chunks && !pipeline.isReadingVoice
            }, scenario)
        }
        func speak(_ level: Float) async throws -> Range<Int> {
            let start = position
            let before = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount }
            try await hear(Array(repeating: level, count: 24_000), times: 2)
            try #require(await eventually {
                pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + 2
            }, scenario)
            return start..<position
        }
        func silence() async throws {
            try await hear(noisy ? Self.roomNoise : Array(repeating: 0, count: 1_600), times: 8)
        }
        func write(_ text: String, _ speech: Range<Int>, id: UUID = UUID(), final: Bool = true) async throws {
            // The phone's recognizer ends a line 0.3 s into the silence after it.
            let end = min(speech.upperBound + 4_800, position)
            engine.emit(TranscriptToken(
                utteranceID: id, text: text, isFinal: final, timestamp: 1_000,
                speechStartSample: timed ? speech.lowerBound : nil, speechEndSample: timed ? end : nil
            ))
            received += 1
            try #require(await eventually { pipeline.stats.tokensReceived == received }, scenario)
        }

        let line = UUID()
        let question = "When is Dana coming to see us"
        var expected: [String] = []
        var earlier: Range<Int>?
        if guestFirst {
            let speech = try await speak(-0.5)
            if ending == .guestLine {
                try await write(question, speech, id: line, final: false)
                clock.advance(HiddenVoice.longestWait + 0.1)
                pipeline.commitStaleSegments()
                earlier = speech
            } else {
                try await silence()
                try await write(question, speech)
            }
            expected = [question]
        }
        try #require(pipeline.segments.map(\.text) == expected, scenario)
        states.removeAll()

        var first = try await speak(0.5)
        if ending == .uncheckedEnd {
            try await hear(Array(repeating: 0.5, count: 8_000), times: 1)
            first = first.lowerBound..<position
        }
        if ending == .heldPreview { try await write("Dana is", first, id: line, final: false) }
        var rest: Range<Int>?
        if ending == .newLine || ending == .heldPreview {
            try await silence()
            rest = try await speak(0.5)
        }
        if delete {
            settings.speakerProfiles.removeAll()
            pipeline.forgetSpeakerName("Reader")
        } else {
            settings.speakerProfiles[0].hidden = false
        }
        pipeline.setSpeakerProfiles(settings.speakerProfiles)
        try await silence()
        if let earlier {
            try await write("\(question) Dana is coming tomorrow", earlier.lowerBound..<first.upperBound, id: line)
        } else {
            try await write("Dana is coming tomorrow", first, id: line)
        }
        if let rest { try await write("Dana will bring the cake", rest) }
        #expect(pipeline.segments.map(\.text) == expected, scenario)

        let reply = "Tell Dana that lunch is ready"
        let answer = try await speak(-0.5)
        try await silence()
        try await write(reply, answer)
        let shown = expected + [reply]
        #expect(pipeline.segments.map(\.text) == shown, scenario)
        pipeline.pause()
        #expect(states.allSatisfy { $0 == expected || $0 == shown }, "\(scenario): \(states)")
        #expect(alerts == shown, scenario)
        #expect(pipeline.keywordHits.map(\.segmentID) == pipeline.segments.map(\.id), scenario)
        let record = TranscriptSessionRecord.make(
            from: pipeline.segments.filter { !pipeline.historyExcludedIDs.contains($0.id) },
            speakerName: { _ in nil }, id: UUID(), startedAt: 1_000, endedAt: 1_010,
            engine: .whisperKit, modelVariant: nil, inputName: nil
        )
        #expect(record.segments.map(\.text) == shown, scenario)
        #expect(pipeline.committedLineCount == shown.count, scenario)
    }
}
