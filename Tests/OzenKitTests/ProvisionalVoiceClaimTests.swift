import Testing
@testable import OzenKit
import Foundation

final class ProvisionalVoiceGate: SpeakerEmbedding, @unchecked Sendable {
    private let gate = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var entered = 0
    var callsStarted: Int { lock.withLock { entered } }

    func embed(samples: [Float], sampleRate: Double) -> [Float]? {
        lock.withLock { entered += 1 }
        gate.wait()
        guard let last = samples.last else { return nil }
        if last == 0.3 { return [0.3, 0, 0.95] }
        if last == 0.25 { return [0, 0, 1] }
        return last > 0 ? [1, 0, 0] : [0, 1, 0]
    }

    func release() { gate.signal() }
}

@Suite("CaptionPipeline voice claimed by a line that opened while it was being read")
@MainActor
struct ProvisionalVoiceClaimTests {
    private let voiceA = [Float](repeating: 0.5, count: 24_000)
    private let voiceB = [Float](repeating: -0.5, count: 24_000)
    private let voiceC = [Float](repeating: 0.25, count: 24_000)
    private let looseVoice = [Float](repeating: 0.3, count: 24_000)

    private struct Room {
        let pipeline: CaptionPipeline
        let engine: FakeEngine
        let audio: FakeAudioCapturer
        let embedder: ProvisionalVoiceGate
        var windows = 0
        var chunks = 0
    }

    private func token(_ id: UUID, _ text: String, final: Bool = false) -> TranscriptToken {
        TranscriptToken(utteranceID: id, text: text, isFinal: final, timestamp: 1_000)
    }

    private func room() async -> Room {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let embedder = ProvisionalVoiceGate()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: embedder, recovery: .disabled, audioWatchdog: .disabled, now: { 1_000 })
        await pipeline.start(settings: .default)
        var room = Room(pipeline: pipeline, engine: engine, audio: audio, embedder: embedder)
        for _ in 0..<2 { embedder.release() }
        let hello = UUID()
        engine.emit(token(hello, "hello"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push(voiceA)
        #expect(await eventually { pipeline.segments[safe: 0]?.speakerClusterID != nil })
        engine.emit(token(hello, "hello", final: true))
        #expect(await eventually { pipeline.segments[safe: 0]?.isCommitted == true })
        let reply = UUID()
        engine.emit(token(reply, "hi"))
        #expect(await eventually { pipeline.segments.count == 2 })
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments[safe: 1]?.speakerClusterID != nil })
        engine.emit(token(reply, "hi", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })
        room.windows = 2
        room.chunks = pipeline.stats.audioChunksReceived
        return room
    }

    private func window(_ room: inout Room, _ samples: [Float]) async {
        room.audio.push(samples)
        room.windows += 1
        room.chunks += 1
        #expect(await eventually { room.embedder.callsStarted == room.windows })
        room.embedder.release()
        room.audio.push([0])
        room.chunks += 1
        let expected = room.chunks
        #expect(await eventually { room.pipeline.stats.audioChunksReceived == expected })
    }

    private func say(_ room: Room, _ id: UUID, _ text: String) async {
        room.engine.emit(token(id, text))
        #expect(await eventually { room.pipeline.segments.dropFirst(2).first?.text == text })
    }

    private func openLineWhileReading(_ room: inout Room, interjection: [Float]) async -> UUID {
        room.audio.push(interjection)
        room.windows += 1
        room.chunks += 1
        #expect(await eventually { room.embedder.callsStarted == room.windows })
        let id = UUID()
        room.engine.emit(token(id, "how are you"))
        #expect(await eventually { room.pipeline.segments.count == 3 })
        room.embedder.release()
        #expect(await eventually { room.pipeline.segments[safe: 2]?.speakerClusterID != nil })
        return id
    }

    @Test("a doubtful window after the interjection does not make it the line's voice for good", .timeLimit(.minutes(1)))
    func doubtfulWindowKeepsTheClaimProvisional() async throws {
        var room = await room()
        defer { room.pipeline.stop() }
        let a = room.pipeline.segments[safe: 0]?.speakerClusterID
        let b = room.pipeline.segments[safe: 1]?.speakerClusterID
        let id = await openLineWhileReading(&room, interjection: voiceA)
        #expect(room.pipeline.segments[safe: 2]?.speakerClusterID == a)
        await say(room, id, "how are you and you")
        await window(&room, looseVoice)
        await window(&room, voiceB)

        #expect(room.pipeline.segments.count == 3)
        #expect(room.pipeline.segments[safe: 2]?.speakerClusterID == b)
        #expect(room.pipeline.nameSpeaker(of: try room.pipeline.segment(at: 2), name: "Dana") == [0, 1, 0])
    }

    @Test("a claim made on a doubtful window does not pull the whole line to the third voice later", .timeLimit(.minutes(1)))
    func doubtfulClaimLeavesNoStaleStart() async throws {
        var room = await room()
        defer { room.pipeline.stop() }
        let b = room.pipeline.segments[safe: 1]?.speakerClusterID
        let id = await openLineWhileReading(&room, interjection: looseVoice)
        await say(room, id, "how are you and you")
        await window(&room, voiceB)
        #expect(room.pipeline.segments[safe: 2]?.speakerClusterID == b)
        await say(room, id, "how are you and you too then")
        await window(&room, voiceC)
        await window(&room, voiceC)

        #expect(room.pipeline.segments.count == 4)
        #expect(room.pipeline.segments[safe: 2]?.speakerClusterID == b)
        #expect(room.pipeline.segments.dropFirst(3).first?.speakerClusterID != b)
        #expect(room.pipeline.segments.dropFirst(3).first?.speakerClusterID != nil)
    }

    @Test("when the interjection's own voice is heard again on the line, a later second voice still splits off", .timeLimit(.minutes(1)))
    func confirmedClaimStillSplits() async throws {
        var room = await room()
        defer { room.pipeline.stop() }
        let a = room.pipeline.segments[safe: 0]?.speakerClusterID
        let b = room.pipeline.segments[safe: 1]?.speakerClusterID
        let id = await openLineWhileReading(&room, interjection: voiceA)
        await window(&room, voiceA)
        await say(room, id, "how are you and you")
        await window(&room, voiceB)
        await window(&room, voiceB)

        #expect(room.pipeline.segments.count == 4)
        #expect(room.pipeline.segments[safe: 2]?.speakerClusterID == a)
        #expect(room.pipeline.segments.dropFirst(3).first?.speakerClusterID == b)
    }
}
