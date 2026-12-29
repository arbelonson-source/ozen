import Foundation
import Observation
@testable import OzenKit
import OzenPlatform
import Testing

@Suite("Real speaker audio in live captions")
struct HiddenReaderAudioTests {
    @Test("Only the guest reaches captions and name alerts for the same words", arguments: [true, false])
    func readerAndGuest(reader: Bool) async throws {
        try await Self.check([reader ? .reader : .guest])
    }

    @Test("The guest can repeat the same words after a hidden reader without losing a caption or alert")
    func returningGuest() async throws {
        try await Self.check([.guest, .reader, .guest])
    }

    @Test("Ten readings with pauses leave both guest captions and no reader alerts")
    func pausedReadbacks() async throws {
        try await Self.check([.guest] + Array(repeating: .reader, count: 10) + [.guest], pauseSamples: 35_200)
    }

    private static func hebrewClip(_ filename: String) throws -> [Float] {
        let clip = try SpeakerFixtureLoading.readSamples(named: filename)
        let peak = try #require(clip.map { abs($0) }.max())
        try #require(peak > 0)
        return clip.map { $0 * (0.5 / peak) }
    }

    @Test("A hidden reader stays private between two guest turns at different offsets",
          arguments: [false, true])
    @MainActor
    func guestAroundOffsetReader(newWords: Bool) async throws {
        let audio = FakeAudioCapturer()
        let engine = FakeEngine()
        let clock = TestClock()
        let embedder = try #require(CAMPlusPlusSpeakerEmbedder())
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in engine }, embedder: embedder,
            recovery: .disabled, audioWatchdog: .disabled, now: { clock.now }
        )
        let recording = try Self.hebrewClip("01.wav")
        try #require(recording.count == 135_360)
        let enrollment = newWords ? Array(recording.prefix(72_000)) : recording
        let reader = newWords ? Array(recording.dropFirst(72_000)) : recording
        let guest = try Self.hebrewClip("02.wav")
        try #require(guest.count == 88_320)
        let voice = try #require(pipeline.embedding(forEnrollmentSamples: enrollment))
        let profile = SpeakerProfile(name: "Reader", embedding: voice, hidden: true)
        pipeline.enroll(profile: profile)
        var settings = AppSettings.default
        settings.speakerProfiles = [profile]
        settings.keywordAlerts = [KeywordAlert(phrase: "Dana")]
        await pipeline.start(settings: settings)
        defer { if pipeline.phase != .idle { pipeline.stop() } }
        try #require(pipeline.phase.isListening)

        // Match ClipAudio's seeded room noise and keep chunk boundaries
        // continuous across the pauses. Only the recognizer is scripted.
        var seed = UInt64(20_261_209) ^ 0x5DEECE66D
        var input: [Float] = []
        func room(_ milliseconds: Int) {
            for _ in 0..<(milliseconds * 16) {
                seed = (seed &* 0x5DEECE66D &+ 11) & 0xFFFFFFFFFFFF
                input.append((Float(seed >> 24) / 8_388_608 - 1) * 0.0014)
            }
        }
        room(475)
        let firstStart = input.count
        input += guest
        room(newWords ? 2_075 : 1_440)
        let readerStart = input.count
        try #require(readerStart % 1_600 == (newWords ? 1_120 : 560))
        input += reader
        room(newWords ? 1_525 : 2_075)
        let lastStart = input.count
        input += guest
        room(2_000)

        let first = UUID(), middle = UUID(), last = UUID()
        var shown = Set<UUID>()
        var alerts: [UUID] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            shown.formUnion(pipeline?.segments.map(\.id) ?? [])
        }
        pipeline.onKeywordHits = { hits, _ in alerts += hits.map(\.segmentID) }

        var cursor = 0
        @MainActor func play(through end: Int) async throws {
            let from = cursor
            for start in stride(from: from, to: end, by: 1_600) {
                cursor = min(start + 1_600, input.count)
                audio.push(Array(input[start..<cursor]))
            }
            try #require(await eventually {
                pipeline.stats.audioChunksReceived == audio.chunksPushed &&
                    !pipeline.isReadingVoice && engine.samplesSeen.count == cursor
            })
            clock.advance(Double(cursor - from) / 16_000)
        }
        @MainActor func say(_ id: UUID, _ words: String, _ start: Int, _ end: Int, final: Bool = true) {
            pipeline.handle(token: TranscriptToken(
                utteranceID: id, text: words, isFinal: final, timestamp: clock.now,
                speechStartSample: start, speechEndSample: end
            ))
        }
        let reply = "Dana is waiting outside"
        try await play(through: firstStart + guest.count + 12_800)
        say(first, reply, firstStart, firstStart + guest.count)
        // The full reading keeps its measured speech bounds. The new words
        // use fixed replay points and the end of their recorded slice.
        let speechStart = readerStart + (newWords ? 0 : 128)
        let previewEnd = readerStart + (newWords ? 48_000 : 114_640)
        let finalEnd = readerStart + (newWords ? reader.count : 135_648)
        try await play(through: previewEnd)
        #expect(pipeline.segments.map(\.id) == [first])
        say(middle, "Please call Dana", speechStart, previewEnd, final: false)
        try await play(through: readerStart + reader.count + 12_800)
        say(middle, "Please call Dana tomorrow", speechStart, finalEnd)
        try await play(through: lastStart + guest.count + 12_800)
        say(last, reply, lastStart, lastStart + guest.count)
        try await play(through: input.count)
        clock.advance(HiddenVoice.longestWait * 2)
        pipeline.commitStaleSegments()
        pipeline.stop()
        #expect(shown == Set([first, last]))
        #expect(alerts == [first, last])
        #expect(pipeline.segments.map(\.id) == [first, last])
        #expect(pipeline.segments.map(\.text) == [reply, reply])
        #expect(pipeline.committedLineCount == 2)
        #expect(pipeline.keywordHits.map(\.segmentID) == [first, last])
    }

    @Test("Hebrew readbacks with a quiet room before the first word or a short pause stay hidden",
          arguments: ["00.wav", "01.wav"])
    @MainActor
    func hebrewReadback(_ filename: String) async throws {
        let audio = FakeAudioCapturer()
        let clock = TestClock()
        let embedder = try #require(CAMPlusPlusSpeakerEmbedder())
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in FakeEngine() }, embedder: embedder,
            recovery: .disabled, audioWatchdog: .disabled, now: { clock.now }
        )
        let speech = try Self.hebrewClip(filename)
        let voice = try #require(pipeline.embedding(forEnrollmentSamples: speech))
        var settings = AppSettings.default
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: voice, hidden: true)]
        settings.keywordAlerts = [KeywordAlert(phrase: "Dana")]
        await pipeline.start(settings: settings)
        defer { if pipeline.phase != .idle { pipeline.stop() } }
        try #require(pipeline.phase.isListening)
        pipeline.onCaptionsChanged = { [weak pipeline] in
            #expect(pipeline?.segments.isEmpty == true)
        }
        pipeline.onKeywordHits = { _, _ in Issue.record("A hidden reading triggered a name alert") }

        // Replay the two line boundaries measured on the first clip and
        // the single line on the second. Only the recognizer is simulated.
        let spans = filename == "00.wav" ? [0..<64_656, 70_864..<speech.count] : [0..<speech.count]
        for span in spans {
            pipeline.handle(token: TranscriptToken(
                utteranceID: UUID(), text: "Dana is coming tomorrow", isFinal: true, timestamp: clock.now,
                speechStartSample: span.lowerBound, speechEndSample: span.upperBound
            ))
        }
        let samples = speech + Array(repeating: Float(0.0004), count: 32_000)
        for start in stride(from: 0, to: samples.count, by: 1_600) {
            audio.push(Array(samples[start..<min(start + 1_600, samples.count)]))
        }
        try #require(await eventually {
            pipeline.stats.audioChunksReceived == audio.chunksPushed && !pipeline.isReadingVoice
        })
        try #require(!pipeline.speakerClusters.isEmpty)
        clock.advance(HiddenVoice.longestWait + 1)
        pipeline.commitStaleSegments()
        pipeline.stop()
        #expect(pipeline.segments.isEmpty)
        #expect(pipeline.committedLineCount == 0)
        #expect(pipeline.keywordHits.isEmpty)
    }

    private enum Voice: Equatable, Sendable { case reader, guest }

    private static func check(_ turns: [Voice], pauseSamples: Int = 0) async throws {
        let embedder = try #require(CAMPlusPlusSpeakerEmbedder())
        let fixture = try SpeakerFixtureLoading.load()
        try #require(fixture.sampleRate == 16_000)
        func window(_ key: String) throws -> [Float] {
            let clip = try #require(fixture.clips[key])
            let samples = try SpeakerFixtureLoading.readSamples(named: clip.wavFile)
            try #require(samples.count >= 24_000)
            return Array(samples.prefix(24_000))
        }

        let first = try window("speakerA_clip1")
        let second = try window("speakerA_clip2")
        let guest = try window("speakerB_clip1")
        var settings = AppSettings.default
        settings.speakerProfiles = try [first, second].map { samples in
            let voice = try #require(embedder.embed(samples: samples, sampleRate: fixture.sampleRate))
            return SpeakerProfile(name: "Reader", embedding: voice, hidden: true)
        }
        settings.keywordAlerts = [KeywordAlert(phrase: "Dana")]
        try await replay(turns, reader: [first, second], guest: guest, embedder: embedder, settings: settings,
                         pauseSamples: pauseSamples)
    }

    @MainActor
    private static func replay(_ turns: [Voice], reader: [[Float]], guest: [Float],
                               embedder: CAMPlusPlusSpeakerEmbedder, settings: AppSettings, pauseSamples: Int) async throws {
        let audio = FakeAudioCapturer()
        let engine = FakeEngine()
        let clock = TestClock()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in engine }, embedder: embedder,
            recovery: .disabled, audioWatchdog: .disabled, now: { clock.now }
        )
        for profile in settings.speakerProfiles { pipeline.enroll(profile: profile) }
        await pipeline.start(settings: settings)
        defer { if pipeline.phase != .idle { pipeline.stop() } }
        let words = "Dana is coming tomorrow"
        var guests: [UUID] = []
        var shown: [UUID] = []
        var alerts: [UUID] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            let lines = pipeline?.segments ?? []
            let ids = lines.map(\.id)
            #expect(ids == shown || ids == guests)
            #expect(lines.allSatisfy { $0.isCommitted && $0.text == words })
            shown = ids
        }
        pipeline.onKeywordHits = { hits, line in
            #expect(hits.map(\.segmentID) == [line.id])
            #expect(line.text == words)
            alerts.append(line.id)
        }
        if turns == [.reader] {
            withObservationTracking {
                _ = pipeline.segments
                _ = pipeline.keywordHits
            } onChange: {
                Issue.record("The hidden reader reached the caption or alert state")
            }
        }

        @MainActor func checkGuests() {
            #expect(pipeline.segments.map(\.id) == guests)
            #expect(pipeline.segments.allSatisfy { $0.isCommitted && $0.text == words })
            #expect(pipeline.committedLineCount == guests.count)
            #expect(pipeline.keywordHits.map(\.segmentID) == guests)
            #expect(shown == guests)
            #expect(alerts == guests)
        }

        for (turn, voice) in turns.enumerated() {
            let start = turn * (48_000 + pauseSamples)
            let id = UUID()
            engine.emit(token(id, "Dana is", at: clock.now))
            engine.emit(TranscriptToken(
                utteranceID: id, text: words, isFinal: true, timestamp: clock.now,
                speechStartSample: start, speechEndSample: start + 48_000
            ))
            try #require(await eventually { pipeline.stats.tokensReceived == (turn + 1) * 2 })
            checkGuests()

            if voice == .guest { guests.append(id) }
            let windows = voice == .reader ? reader : [guest, guest]
            let before = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount }
            for window in windows { audio.push(window) }
            // A few quiet samples at the start of a recording can leave
            // the last window just short. Feed the pause before waiting.
            let quiet = turn + 1 == turns.count ? 4_800 : pauseSamples
            // The detector ignores all-zero buffers as microphone dropouts.
            // Give it a quiet room level between readings so it can follow the noise floor.
            for start in stride(from: 0, to: quiet, by: 1_600) {
                audio.push(Array(repeating: 0.0002, count: min(1_600, quiet - start)))
            }
            try #require(await eventually {
                pipeline.stats.audioChunksReceived == audio.chunksPushed &&
                    pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + windows.count
            })
            checkGuests()
            clock.advance(3 + Double(quiet) / 16_000)
        }
        clock.advance(HiddenVoice.longestWait * 2)
        pipeline.commitStaleSegments()
        pipeline.stop()
        checkGuests()
    }
}
