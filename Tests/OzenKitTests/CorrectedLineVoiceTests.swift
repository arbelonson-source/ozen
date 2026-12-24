import Foundation
import Testing
@testable import OzenKit

private struct LevelVoices: SpeakerEmbedding {
    static let voices: [Float: [Float]] = [
        0.5: [1, 0, 0], 0.4: [0.8, 0.6, 0], 0.3: [0.3, 0, 0.95], 0.25: [0, 0, 1], -0.5: [0, 1, 0],
    ]

    func embed(samples: [Float], sampleRate: Double) -> [Float]? {
        samples.last.flatMap { Self.voices[$0] }
    }
}

@Suite("Correcting who said a line never saves another person's voice", .timeLimit(.minutes(2)))
@MainActor
struct CorrectedLineVoiceTests {
    private let dana: Float = 0.5
    private let nearDana: Float = 0.4
    private let doubtful: Float = 0.3
    private let third: Float = 0.25
    private let yossi: Float = -0.5

    @MainActor
    private final class Room {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let pipeline: CaptionPipeline
        private var chunks = 0
        private var tokens = 0

        init(_ people: [String: [Float]]) async {
            let engine = self.engine
            pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: LevelVoices(), recovery: .disabled, audioWatchdog: .disabled, now: { 1_000 })
            for (name, voice) in people.sorted(by: { $0.key < $1.key }) {
                pipeline.enroll(profile: SpeakerProfile(name: name, embedding: voice))
            }
            await pipeline.start(settings: .default)
        }

        func hear(_ level: Float) async {
            audio.push([Float](repeating: level, count: 24_000))
            audio.push([0])
            chunks += 2
            let (pipeline, expected) = (self.pipeline, chunks)
            #expect(await eventually { pipeline.stats.audioChunksReceived == expected })
        }

        @discardableResult
        func say(_ text: String, on id: UUID = UUID(), final: Bool = false, from: Int? = nil, to: Int? = nil) async -> UUID {
            engine.emit(TranscriptToken(utteranceID: id, text: text, isFinal: final, timestamp: 1_000, speechStartSample: from, speechEndSample: to))
            tokens += 1
            let (pipeline, expected) = (self.pipeline, tokens)
            #expect(await eventually { pipeline.stats.tokensReceived >= expected })
            tokens = pipeline.stats.tokensReceived
            return id
        }

        func name(at index: Int) -> String? {
            pipeline.segments[safe: index].map { pipeline.displayName(for: $0) }
        }
    }

    @Test("a short reply named from the voice heard just before it saves that voice, not the average of the person it was taken for")
    func voiceHeardBeforeTheLine() async throws {
        let room = await Room(["Dana": [1, 0, 0]])
        defer { room.pipeline.stop() }
        await room.hear(nearDana)
        await room.say("yes", final: true)
        #expect(room.name(at: 0) == "Dana")

        #expect(room.pipeline.nameSpeaker(of: try room.pipeline.segment(at: 0), name: "Moshe") == [0.8, 0.6, 0])
        #expect(room.name(at: 0) == "Moshe")
    }

    @Test("a late line named from the voice heard in its own audio saves that voice, not the average of the person it was taken for")
    func voiceHeardInTheLinesAudio() async throws {
        let room = await Room(["Dana": [1, 0, 0]])
        defer { room.pipeline.stop() }
        await room.hear(nearDana)
        await room.hear(yossi)
        await room.say("see you at eight", final: true, from: 0, to: 24_000)
        #expect(room.name(at: 0) == "Dana")

        #expect(room.pipeline.nameSpeaker(of: try room.pipeline.segment(at: 0), name: "Moshe") == [0.8, 0.6, 0])
    }

    @Test("a late line's clear window is kept over a doubtful one after it")
    func clearWindowInTheLinesAudio() async throws {
        let room = await Room(["Dana": [1, 0, 0]])
        defer { room.pipeline.stop() }
        await room.hear(nearDana)
        await room.hear(doubtful)
        await room.say("see you at eight tomorrow", final: true, from: 0, to: 48_001)
        #expect(room.name(at: 0) == "Dana")

        #expect(room.pipeline.nameSpeaker(of: try room.pipeline.segment(at: 0), name: "Moshe") == [0.8, 0.6, 0])
    }

    @Test("the end of one person's sentence, taken for the short reply after it, is never saved as the voice of who replied")
    func endOfThePreviousLine() async throws {
        let room = await Room(["Dana": [1, 0, 0], "Yossi": [0, 1, 0]])
        defer { room.pipeline.stop() }
        let question = await room.say("are you coming tonight")
        await room.hear(dana)
        await room.say("are you coming tonight", on: question, final: true)
        await room.hear(nearDana)
        await room.say("yes", final: true)
        #expect(room.name(at: 1) == "Dana")

        let reply = try room.pipeline.segment(at: 1)
        #expect(room.pipeline.nameSpeaker(of: reply, name: "Moshe") == nil)
        #expect(!room.pipeline.speakerClusters.contains { $0.name == "Moshe" })
        #expect(room.pipeline.nameSpeaker(of: reply, name: "Yossi") == nil)
        #expect(room.name(at: 0) == "Dana")
        #expect(room.name(at: 1) == "Yossi")
    }

    @Test("an old line moved to a known person counts as moved, and one named after nobody known counts as not named")
    func oldLineMovedToAKnownPerson() async throws {
        let room = await Room(["Dana": [1, 0, 0], "Yossi": [0, 1, 0]])
        defer { room.pipeline.stop() }
        await room.hear(dana)
        await room.say("good morning", final: true)
        room.pipeline.startNewConversation()

        #expect(room.pipeline.nameLine(try room.pipeline.segment(at: 0), name: "Moshe") == .notNamed)
        #expect(room.name(at: 0) == "Dana")
        #expect(room.pipeline.nameLine(try room.pipeline.segment(at: 0), name: "Yossi") == .movedWithoutVoice)
        #expect(room.name(at: 0) == "Yossi")
    }

    @Test("the first half of a line two people shared keeps the first person's voice, not the first moment of the second")
    func firstHalfOfASharedLine() async throws {
        let room = await Room(["Dana": [1, 0, 0]])
        defer { room.pipeline.stop() }
        let line = await room.say("are you coming")
        await room.hear(nearDana)
        await room.say("are you coming yes I", on: line)
        await room.hear(doubtful)
        await room.say("are you coming yes I will be there", on: line)
        await room.hear(doubtful)
        #expect(room.pipeline.segments.count == 2)
        #expect(room.name(at: 0) == "Dana")

        #expect(room.pipeline.nameSpeaker(of: try room.pipeline.segment(at: 0), name: "Moshe") == [0.8, 0.6, 0])
    }

    @Test("a line that ends up with the third voice heard on it keeps that voice, not the second one's")
    func thirdVoiceOnOneLine() async throws {
        let room = await Room(["Dana": [1, 0, 0], "Noa": [0, 0, 1], "Yossi": [0, 1, 0]])
        defer { room.pipeline.stop() }
        let line = await room.say("are you coming")
        await room.hear(dana)
        await room.hear(yossi)
        await room.hear(yossi)
        await room.hear(third)
        await room.hear(third)
        await room.hear(third)
        await room.say("are you coming", on: line, final: true)
        #expect(room.pipeline.segments.count == 1)
        #expect(room.name(at: 0) == "Noa")

        #expect(room.pipeline.nameSpeaker(of: try room.pipeline.segment(at: 0), name: "Moshe") == [0, 0, 1])
    }

    @Test("a line corrected once and then again keeps its own voice, not the voice of whoever talked over its end")
    func correctedTwice() async throws {
        let room = await Room(["Dana": [1, 0, 0], "Yossi": [0, 1, 0]])
        defer { room.pipeline.stop() }
        await room.say("are you coming")
        await room.hear(nearDana)
        #expect(room.pipeline.nameSpeaker(of: try room.pipeline.segment(at: 0), name: "Yossi") == [0.8, 0.6, 0])
        await room.hear(third)
        #expect(room.name(at: 0) == "Yossi")

        #expect(room.pipeline.nameSpeaker(of: try room.pipeline.segment(at: 0), name: "Moshe") == [0.8, 0.6, 0])
    }

    @Test("the person a line was wrongly taken for is still recognized after a restart")
    func afterARestart() async throws {
        let room = await Room(["Dana": [1, 0, 0]])
        await room.hear(nearDana)
        await room.say("yes", final: true)
        let print = try #require(room.pipeline.nameSpeaker(of: try room.pipeline.segment(at: 0), name: "Moshe"))
        room.pipeline.stop()

        let restarted = await Room(["Dana": [1, 0, 0], "A Moshe": print])
        defer { restarted.pipeline.stop() }
        await restarted.say("good morning")
        await restarted.hear(dana)
        #expect(restarted.name(at: 0) == "Dana")
    }

    @Test("a corrected line stays corrected when quiet closes it, when captions pause and when the engine finishes it", arguments: ["quiet", "pause", "final"])
    func correctionOutlivesTheLine(ending: String) async throws {
        let room = await Room(["Dana": [1, 0, 0], "Yossi": [0, 1, 0]])
        defer { room.pipeline.stop() }
        await room.hear(dana)
        let line = await room.say("good morning")
        #expect(room.name(at: 0) == "Dana")
        room.pipeline.nameSpeaker(of: try room.pipeline.segment(at: 0), name: "Yossi")
        #expect(room.name(at: 0) == "Yossi")

        switch ending {
        case "quiet": room.pipeline.commitStaleSegments(now: 1_100)
        case "pause": room.pipeline.pause()
        default: await room.say("Good morning.", on: line, final: true)
        }
        #expect(room.pipeline.segments[safe: 0]?.isCommitted == true)
        #expect(room.name(at: 0) == "Yossi")
    }

    @Test("a line given to the voice heard on it stays with that voice when quiet closes it")
    func heardVoiceOutlivesTheLine() async throws {
        let room = await Room(["Dana": [1, 0, 0], "Yossi": [0, 1, 0]])
        defer { room.pipeline.stop() }
        await room.hear(dana)
        await room.say("good morning")
        await room.hear(yossi)
        #expect(room.name(at: 0) == "Yossi")
        room.pipeline.commitStaleSegments(now: 1_100)
        #expect(room.name(at: 0) == "Yossi")
    }

    @Test("a line corrected just before a quiet break stays corrected when the engine finishes it after the break")
    func correctionOutlivesABreak() async throws {
        let room = await Room(["Dana": [1, 0, 0], "Yossi": [0, 1, 0]])
        defer { room.pipeline.stop() }
        await room.hear(dana)
        let line = await room.say("good morning")
        room.pipeline.nameSpeaker(of: try room.pipeline.segment(at: 0), name: "Yossi")
        room.pipeline.startNewConversation()
        await room.say("Good morning.", on: line, final: true)
        #expect(room.name(at: 0) == "Yossi")
    }
}
