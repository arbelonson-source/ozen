import Testing
@testable import OzenKit
import Foundation

@Suite("CaptionPipeline voice for a line that appears late")
@MainActor
struct LateLineVoiceTests {
    private final class Clock: @unchecked Sendable {
        var time: TimeInterval = 1_000
    }

    private final class Room {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let embedder = ProvisionalVoiceGate()
        let clock = Clock()
        let pipeline: CaptionPipeline
        private var windows = 0
        private var chunks = 0

        @MainActor
        init() async {
            let engine = self.engine
            let clock = self.clock
            pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: embedder, recovery: .disabled, now: { clock.time })
            await pipeline.start(settings: .default)
        }

        @MainActor
        private func received() async {
            let expected = chunks
            let pipeline = self.pipeline
            #expect(await eventually { pipeline.stats.audioChunksReceived == expected })
        }

        @MainActor
        func startWindow(_ level: Float) async {
            audio.push([Float](repeating: level, count: 24_000))
            windows += 1
            chunks += 1
            let expected = windows
            let embedder = self.embedder
            #expect(await eventually { embedder.callsStarted == expected })
        }

        @MainActor
        func finishWindow() async {
            embedder.release()
            audio.push([0])
            chunks += 1
            await received()
        }

        @MainActor
        func queueWindow(_ level: Float) {
            audio.push([Float](repeating: level, count: 24_000))
            windows += 1
            chunks += 1
        }

        @MainActor
        func silence() async {
            audio.push([Float](repeating: 0, count: 24_000))
            chunks += 1
            await received()
        }

        @MainActor
        func hear(_ level: Float) async -> Int? {
            await startWindow(level)
            await finishWindow()
            return pipeline.speakerClusters.map(\.id).max()
        }

        @MainActor
        func line(_ text: String, from: Int, to: Int, final: Bool = true) async {
            let count = pipeline.segments.count
            engine.emit(TranscriptToken(
                utteranceID: UUID(), text: text, isFinal: final, timestamp: clock.time,
                speechStartSample: from, speechEndSample: to
            ))
            let pipeline = self.pipeline
            #expect(await eventually { pipeline.segments.count == count + 1 })
        }

        @MainActor
        func say(_ id: UUID, _ text: String, from: Int, to: Int, final: Bool) async {
            let pipeline = self.pipeline
            engine.emit(TranscriptToken(
                utteranceID: id, text: text, isFinal: final, timestamp: clock.time,
                speechStartSample: from, speechEndSample: to
            ))
            #expect(await eventually { pipeline.segments.contains { $0.id == id && $0.text == text && $0.isCommitted == final } })
        }

        @MainActor
        func close() async {
            for _ in 0..<4 { embedder.release() }
            pipeline.stop()
        }
    }

    @Test("a line that appears long after its words takes the voice heard during them", .timeLimit(.minutes(1)))
    func lateLineKeepsItsVoice() async {
        let room = await Room()
        let a = await room.hear(0.5)
        room.clock.time += 12
        await room.line("see you at eight", from: 0, to: 24_000)
        #expect(a != nil)
        #expect(room.pipeline.segments.first?.speakerClusterID == a)
        await room.close()
    }

    @Test("a late line does not take the voice of the person who spoke after it", .timeLimit(.minutes(1)))
    func lateLineNotTheNextSpeaker() async {
        let room = await Room()
        let a = await room.hear(0.5)
        let b = await room.hear(-0.5)
        #expect(a != b)
        room.clock.time += 2
        await room.line("see you at eight", from: 0, to: 24_000)
        await room.line("make it nine", from: 24_001, to: 48_001)
        #expect(room.pipeline.segments.map(\.speakerClusterID) == [a, b])
        await room.close()
    }

    @Test("a later voice that runs past the line does not outvote the voice heard through it", .timeLimit(.minutes(1)))
    func overlapDecides() async {
        let room = await Room()
        let a = await room.hear(0.5)
        _ = await room.hear(-0.5)
        await room.line("see you at eight", from: 0, to: 37_000)
        #expect(room.pipeline.segments.first?.speakerClusterID == a)
        await room.close()
    }

    @Test("a voice still being read when a late line appears stays off it when it was said later", .timeLimit(.minutes(1)))
    func laterVoiceNotClaimed() async {
        let room = await Room()
        await room.silence()
        await room.startWindow(-0.5)
        await room.line("see you at eight", from: 0, to: 24_000)
        await room.finishWindow()
        #expect(room.pipeline.segments.first?.speakerClusterID == nil)
        await room.close()
    }

    @Test("a voice read late goes to its own line, not to the line open by then", .timeLimit(.minutes(1)))
    func lateReadingGoesToItsLine() async {
        let room = await Room()
        await room.startWindow(0.5)
        room.queueWindow(0.5)
        await room.line("see you at eight", from: 0, to: 48_000)
        await room.line("make it", from: 60_000, to: 70_000, final: false)
        room.embedder.release()
        await room.finishWindow()
        #expect(room.pipeline.segments.first?.speakerClusterID != nil)
        #expect(room.pipeline.segments.last?.speakerClusterID == nil)
        await room.close()
    }

    @Test("a line still open while the next person talks does not take their voice", .timeLimit(.minutes(1)))
    func openLineNotTheNextSpeaker() async {
        let room = await Room()
        let first = UUID()
        await room.say(first, "see you", from: 0, to: 24_000, final: false)
        await room.silence()
        let b = await room.hear(-0.5)
        await room.say(first, "see you at eight", from: 0, to: 24_000, final: true)
        await room.line("make it nine", from: 24_000, to: 48_000)
        #expect(b != nil)
        #expect(room.pipeline.segments.map(\.speakerClusterID) == [nil, b])
        await room.close()
    }

    @Test("a named line still open while the next person talks keeps its own voice", .timeLimit(.minutes(1)))
    func namedOpenLineKeepsItsVoice() async {
        let room = await Room()
        let first = UUID()
        let a = await room.hear(0.5)
        await room.say(first, "see you", from: 0, to: 24_000, final: false)
        let b = await room.hear(-0.5)
        let c = await room.hear(-0.5)
        await room.say(first, "see you at eight", from: 0, to: 24_000, final: true)
        await room.line("make it nine", from: 24_000, to: 72_000)
        #expect(a != b)
        #expect(b == c)
        #expect(room.pipeline.segments.map(\.speakerClusterID) == [a, b])
        await room.close()
    }

    @Test("a voice heard past an open line counts once the line's audio reaches it", .timeLimit(.minutes(1)))
    func openLineTakesItsVoiceWhenItsAudioGetsThere() async {
        let room = await Room()
        let first = UUID()
        await room.say(first, "see you", from: 0, to: 24_000, final: false)
        await room.silence()
        let a = await room.hear(0.5)
        #expect(room.pipeline.segments.first?.speakerClusterID == nil)
        await room.say(first, "see you at eight", from: 0, to: 48_000, final: true)
        #expect(a != nil)
        #expect(room.pipeline.segments.first?.speakerClusterID == a)
        await room.close()
    }

    @Test("a line too short at first to hold its voice takes it when its audio grows", .timeLimit(.minutes(1)))
    func grownLineTakesItsVoice() async {
        let room = await Room()
        await room.silence()
        let a = await room.hear(0.5)
        let first = UUID()
        await room.say(first, "see you", from: 16_000, to: 32_000, final: false)
        #expect(room.pipeline.segments.first?.speakerClusterID == nil)
        await room.say(first, "see you at eight", from: 16_000, to: 52_800, final: true)
        #expect(a != nil)
        #expect(room.pipeline.segments.first?.speakerClusterID == a)
        await room.close()
    }
}
