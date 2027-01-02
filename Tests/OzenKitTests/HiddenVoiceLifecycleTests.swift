import Foundation
import Observation
import Testing
@testable import OzenKit

@Suite("Stopping and resuming captions with a hidden reader", .serialized)
@MainActor
struct HiddenVoiceLifecycleTests {
    private var settings: AppSettings {
        var value = AppSettings.default
        value.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        return value
    }

    @Test func correctedReaderPrefix() async throws {
        try await checkPrefix(reader: true, anotherAlreadyHidden: false, edit: true)
    }

    @Test("Enabling hiding mid-sentence freezes only the reader's visible words", arguments: [true, false], [true, false])
    func enableWhileSpeaking(reader: Bool, anotherAlreadyHidden: Bool) async throws {
        try await checkPrefix(reader: reader, anotherAlreadyHidden: anotherAlreadyHidden, edit: false)
    }

    private func checkPrefix(reader: Bool, anotherAlreadyHidden: Bool, edit: Bool) async throws {
        let clock = TestClock()
        let (pipeline, audio, _) = makePipeline(now: { clock.now })
        defer { pipeline.stop() }
        var initial = settings
        if anotherAlreadyHidden {
            initial.speakerProfiles.append(SpeakerProfile(name: "Other", embedding: [0, 0, 1], hidden: true))
        }
        let enabled = initial.speakerProfiles
        initial.speakerProfiles[0].hidden = false
        await pipeline.start(settings: initial)
        let id = UUID()
        let heard = "The bus"
        let finalText = "The bus leaves in ten minutes"
        let window = [Float](repeating: reader ? 0.5 : -0.5, count: 24_000)
        pipeline.handle(token: token(id, heard))
        if anotherAlreadyHidden {
            #expect(pipeline.segments.isEmpty)
            let before = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount }
            audio.push(window)
            try #require(await eventually {
                pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + 1
            })
            clock.advance(HiddenVoice.longestWait)
            pipeline.commitStaleSegments()
        }
        try #require(pipeline.segments.map(\.text) == [heard])
        try #require(pipeline.segments.first?.isCommitted == false)

        let prefix = edit ? "The bus stop" : heard
        if edit {
            pipeline.commitStaleSegments(now: 1_000 + CaptionStabilizer.defaultSilenceCommitThreshold)
            let fix = WordFix(heard: "bus", written: "bus stop")
            try #require(pipeline.correctWord(inSegment: id, with: fix) == prefix)
        }
        var snapshots: [[String]] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            snapshots.append(pipeline?.segments.map(\.text) ?? [])
        }
        pipeline.setSpeakerProfiles(enabled)
        pipeline.handle(token: token(id, "The bus leaves", at: clock.now))
        let before = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount }
        audio.push(window)
        audio.push(window)
        try #require(await eventually {
            pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + 2
        })
        #expect(pipeline.segments.map(\.text) == [prefix])
        #expect(snapshots.allSatisfy { $0 == [prefix] })
        pipeline.handle(token: token(id, finalText, final: true, at: clock.now))
        let expected = reader ? prefix : finalText
        #expect(pipeline.segments.map(\.text) == [expected])
        #expect(pipeline.segments.first?.isCommitted == true)
        pipeline.commitStaleSegments(now: 1_010)
        #expect(snapshots.allSatisfy { $0 == [prefix] || $0 == [expected] })
        #expect(snapshots.last == [expected])
        #expect(pipeline.segments.map(\.id) == [id])
        #expect(pipeline.committedLineCount == (edit ? 2 : 1))
        if edit {
            #expect(pipeline.segments.first?.isSettled == true)
            #expect(pipeline.stats.segmentsCommitted == 1)
            // Replay can be idempotent even if the edited text replaced the original reading.
            let edits = Mirror(reflecting: pipeline).children.compactMap {
                $0.value as? [UUID: WordFixes.HandEdits]
            }.first
            #expect(edits?[id]?.reading == heard)
        }
    }

    @Test("Turning hiding off keeps an identified reader's unfinished line private through its final")
    func disableBeforeFinal() async throws {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        var configuration = settings
        configuration.keywordAlerts = [KeywordAlert(phrase: "Dana"), KeywordAlert(phrase: "tomorrow Lunch")]
        await pipeline.start(settings: configuration)
        var snapshots: [[String]] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            snapshots.append(pipeline?.segments.map(\.text) ?? [])
        }
        withObservationTracking {
            _ = pipeline.keywordHits
        } onChange: {
            Issue.record("An alert escaped from the hidden reader's line")
        }

        let id = UUID()
        pipeline.handle(token: token(id, "Dana is coming"))
        let before = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount }
        for _ in 0..<2 { audio.push(Array(repeating: 0.5, count: 24_000)) }
        try #require(await eventually {
            pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + 2
        })
        configuration.speakerProfiles[0].hidden = false
        pipeline.setSpeakerProfiles(configuration.speakerProfiles)
        pipeline.handle(token: token(id, "Dana is coming tomorrow", final: true))
        #expect(pipeline.segments.isEmpty)
        #expect(pipeline.committedLineCount == 0)

        let guest = UUID()
        let reply = "Lunch is ready"
        pipeline.handle(token: TranscriptToken(utteranceID: guest, text: reply, isFinal: false,
                                               timestamp: 1000, continuesAfterCut: id))
        #expect(pipeline.segments.map(\.text) == [reply])
        audio.push(Array(repeating: -0.5, count: 24_000))
        try #require(await eventually { pipeline.speakerClusters.contains { $0.centroid == [0, 1, 0] } })
        pipeline.handle(token: token(guest, reply, final: true))
        #expect(snapshots.allSatisfy { $0.isEmpty || $0 == [reply] })
        #expect(pipeline.segments.map(\.id) == [guest])
        #expect(pipeline.committedLineCount == 1)
        #expect(pipeline.keywordHits.isEmpty)
    }

    @Test("Pausing or losing a cloud stream hides a cut-off readback but keeps the same words from a guest", arguments: [true, false], [true, false])
    func pauseDuringReadback(reader: Bool, disconnect: Bool) async throws {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: settings)
        let prefix = "Avi is coming tomorrow"
        let full = prefix + " at 10:30"
        audio.push(Array(repeating: -0.5, count: 24_000))
        try #require(await eventually { pipeline.stats.speechChunks == 1 && !pipeline.isReadingVoice })
        pipeline.handle(token: token(UUID(), full, final: true))
        try #require(pipeline.segments.map(\.text) == [full])

        var snapshots: [[String]] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            snapshots.append(pipeline?.segments.map(\.text) ?? [])
        }
        var cloud = CloudStreamLines()
        if disconnect {
            let preview = cloud.take([CloudStreamToken(text: prefix, isFinal: false)], at: 1_000)
            pipeline.handle(token: try #require(preview.first))
        } else {
            pipeline.handle(token: token(UUID(), prefix))
        }
        audio.push(Array(repeating: reader ? 0.5 : -0.5, count: 24_000))
        try #require(await eventually { pipeline.stats.speechChunks == 2 && !pipeline.isReadingVoice })
        #expect(pipeline.segments.map(\.text) == [full])
        if disconnect {
            let cut = cloud.cutOff(at: 1_001)
            pipeline.handle(token: try #require(cut))
        }
        pipeline.pause()
        let expected = reader ? [full] : [full, CaptionStabilizer.markingCutOff(prefix)]
        #expect(snapshots.allSatisfy { $0 == [full] || $0 == expected })
        #expect(pipeline.segments.map(\.text) == expected)
        #expect(pipeline.committedLineCount == expected.count)
    }

    @Test("Speech after a long silence cannot fill a voice window and keeps its own words at stop")
    func shortReplyAfterSilence() async throws {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: settings)
        audio.push(Array(repeating: 0, count: 16_000))
        audio.push(Array(repeating: 0.5, count: 6_400))
        try #require(await eventually { pipeline.stats.audioChunksReceived == 2 && pipeline.stats.speechChunks == 1 })
        let reply = "I can help"
        pipeline.handle(token: token(UUID(), reply))
        #expect(pipeline.segments.isEmpty)
        pipeline.stop()
        #expect(pipeline.segments.map(\.text) == [CaptionStabilizer.markingCutOff(reply)])
        #expect(pipeline.committedLineCount == 1)
    }

    @Test("Stopping or pausing hides a reader even with the second window unfinished", arguments: [true, false], [24_000, 8_000])
    func interruptedReader(pause: Bool, secondWindow: Int) async throws {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        var configuration = settings
        configuration.keywordAlerts = [KeywordAlert(phrase: "Tomorrow")]
        await pipeline.start(settings: configuration)
        withObservationTracking {
            _ = pipeline.segments
            _ = pipeline.keywordHits
        } onChange: {
            Issue.record("A caption or keyword alert escaped while only the hidden reader was speaking")
        }

        let id = UUID()
        let before = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount }
        pipeline.handle(token: token(id, "Tomorrow"))
        audio.push(Array(repeating: 0.5, count: 24_000))
        audio.push(Array(repeating: 0.5, count: secondWindow))
        try #require(await eventually { pipeline.stats.speechChunks == 2 && !pipeline.isReadingVoice })
        let scored = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } - before
        #expect(scored == (secondWindow == 24_000 ? 2 : 1))
        pipeline.handle(token: token(id, "Tomorrow morning at nine"))
        if pause { pipeline.pause() } else { pipeline.stop() }
        #expect(pipeline.phase == (pause ? .paused : .idle))
        #expect(pipeline.segments.isEmpty)
        #expect(pipeline.keywordHits.isEmpty)
        #expect(pipeline.committedLineCount == 0)
    }

    private struct SlowReader: SpeakerEmbedding {
        let reader = BlockingEmbedder()
        var embeddingLength: Int? { 3 }

        func embed(samples: [Float], sampleRate: Double) -> [Float]? {
            if samples.first == 0.5 { return reader.embed(samples: samples, sampleRate: sampleRate) }
            return FakeEmbedder().embed(samples: samples, sampleRate: sampleRate)
        }
    }

    @Test("Speech queued before Clear cannot decide the next untimed line", arguments: [true, false])
    func clearDuringMatch(readerAfterClear: Bool) async throws {
        let audio = FakeAudioCapturer()
        let engine = FakeEngine()
        let embedder = SlowReader()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in engine }, embedder: embedder,
            recovery: .disabled, audioWatchdog: .disabled, now: { 1_000 }
        )
        defer {
            embedder.reader.letGo()
            pipeline.stop()
        }
        await pipeline.start(settings: settings)
        let reader = [Float](repeating: 0.5, count: 24_000)
        audio.push(reader)
        try #require(await eventually { embedder.reader.state.started })
        if readerAfterClear {
            audio.push(Array(repeating: -0.5, count: 24_000))
        } else {
            audio.push(reader)
            audio.push(reader)
        }
        let queuedThrough = readerAfterClear ? 48_000 : 72_000
        try #require(await eventually { engine.samplesSeen.count == queuedThrough })
        try #require(!embedder.reader.state.finished)
        pipeline.clearTranscript()
        let text = "Please bring the keys"
        var snapshots: [[String]] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            snapshots.append(pipeline?.segments.map(\.text) ?? [])
        }
        if readerAfterClear {
            audio.push(reader)
            audio.push(reader)
        } else {
            audio.push(Array(repeating: -0.5, count: 8_000))
        }
        embedder.reader.letGo()
        try #require(await eventually { pipeline.stats.audioChunksReceived == 4 && !pipeline.isReadingVoice })
        pipeline.handle(token: token(UUID(), text, final: true))
        pipeline.commitStaleSegments(now: 1_010)
        let expected = readerAfterClear ? [] : [text]
        #expect(snapshots.allSatisfy { $0.isEmpty || $0 == expected })
        #expect(pipeline.segments.map(\.text) == expected)
        #expect(pipeline.committedLineCount == expected.count)
    }

    enum Interruption: CaseIterable, Sendable {
        case pause, stop, call
    }

    @Test("A slow guest match can still finish before the extended deadline, but never publish afterwards", arguments: [true, false])
    func stalledMatch(expired: Bool) async throws {
        let clock = TestClock()
        let audio = FakeAudioCapturer()
        let embedder = SlowReader()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in FakeEngine() }, embedder: embedder,
            recovery: .disabled, audioWatchdog: .disabled, now: { clock.now }
        )
        defer {
            embedder.reader.letGo()
            pipeline.stop()
        }
        var configuration = settings
        configuration.speakerProfiles[0].embedding = [0, 1, 0]
        await pipeline.start(settings: configuration)
        let text = "The door is open"
        var snapshots: [[String]] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            snapshots.append(pipeline?.segments.map(\.text) ?? [])
        }
        audio.push(Array(repeating: 0.5, count: 24_000))
        try #require(await eventually { embedder.reader.state.started })
        pipeline.handle(token: token(UUID(), text, final: true))
        clock.advance(HiddenVoice.longestWait)
        pipeline.commitStaleSegments()
        #expect(pipeline.segments.isEmpty)
        clock.advance(HiddenVoice.longestWait - (expired ? 0 : 0.01))
        pipeline.commitStaleSegments()
        #expect(snapshots.allSatisfy { $0.isEmpty })
        try #require(!embedder.reader.state.finished)
        embedder.reader.letGo()
        try #require(await eventually {
            !pipeline.isReadingVoice && pipeline.speakerClusters.contains { $0.centroid == [1, 0, 0] }
        })
        clock.advance(1)
        pipeline.commitStaleSegments()
        if expired {
            #expect(snapshots.allSatisfy { $0.isEmpty })
            #expect(pipeline.segments.isEmpty)
            #expect(pipeline.committedLineCount == 0)
        } else {
            #expect(pipeline.segments.map(\.text) == [text])
            #expect(pipeline.committedLineCount == 1)
        }
    }

    @Test("An interrupted match cannot leak the reader or take the next speaker's line", arguments: Interruption.allCases)
    func lateMatch(interruption: Interruption) async throws {
        let audio = FakeAudioCapturer()
        let embedder = SlowReader()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in FakeEngine() }, embedder: embedder,
            recovery: .disabled, audioWatchdog: .disabled, now: { 1_000 }
        )
        defer {
            embedder.reader.letGo()
            pipeline.stop()
        }
        let profileSettings = settings
        await pipeline.start(settings: profileSettings)
        var snapshots: [[String]] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            snapshots.append(pipeline?.segments.map(\.text) ?? [])
        }
        let readerID = UUID()
        pipeline.handle(token: token(readerID, "The reader is still speaking"))
        audio.push(Array(repeating: 0.5, count: 24_000))
        try #require(await eventually { embedder.reader.state.started })
        switch interruption {
        case .pause: pipeline.pause()
        case .stop: pipeline.stop()
        case .call: pipeline.systemInterruptionChanged(active: true)
        }
        #expect(pipeline.segments.isEmpty)
        #expect(pipeline.committedLineCount == 0)

        switch interruption {
        case .pause: await pipeline.resume()
        case .stop: await pipeline.start(settings: profileSettings)
        case .call:
            pipeline.systemInterruptionChanged(active: false)
            pipeline.handle(token: token(readerID, "The reader is still speaking aloud", final: true))
        }
        try #require(pipeline.phase == .listening)
        let id = UUID()
        let guest = "Can we meet after lunch?"
        pipeline.handle(token: token(id, guest))
        try #require(!embedder.reader.state.finished)
        embedder.reader.letGo()
        try #require(await eventually { embedder.reader.state.finished })
        audio.push(Array(repeating: -0.5, count: 24_000))
        try #require(await eventually { pipeline.speakerClusters.contains { $0.centroid == [0, 1, 0] } })
        pipeline.handle(token: token(id, guest, final: true))
        pipeline.commitStaleSegments(now: 1_010)
        #expect(snapshots.allSatisfy { $0.isEmpty || $0 == [guest] })
        #expect(snapshots.last == [guest])
        #expect(pipeline.segments.map(\.text) == [guest])
        let speaker = try #require(pipeline.segments.first?.speakerClusterID)
        #expect(pipeline.speakerClusters.first { $0.id == speaker }?.centroid == [0, 1, 0])
        #expect(pipeline.committedLineCount == 1)
    }

    @Test("Without a voice sample the deadline suppresses a readback but keeps a changed time")
    func readbackAtDeadline() async {
        let (pipeline, _, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: settings)
        let first = "The train leaves at 10:30."
        let changed = "The train leaves at 10:35."
        pipeline.handle(token: token(UUID(), first, final: true))
        pipeline.commitStaleSegments(now: 1_000 + HiddenVoice.longestWait - 0.01)
        #expect(pipeline.segments.isEmpty)
        pipeline.commitStaleSegments(now: 1_000 + HiddenVoice.longestWait)
        #expect(pipeline.segments.map(\.text) == [first])

        var snapshots: [[String]] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            snapshots.append(pipeline?.segments.map(\.text) ?? [])
        }
        pipeline.handle(token: token(UUID(), "The train leaves at 10:30", final: true))
        pipeline.commitStaleSegments(now: 1_000 + HiddenVoice.longestWait)
        #expect(pipeline.segments.map(\.text) == [first])
        #expect(pipeline.committedLineCount == 1)
        pipeline.handle(token: token(UUID(), changed, final: true))
        pipeline.commitStaleSegments(now: 1_000 + HiddenVoice.longestWait)
        #expect(snapshots.allSatisfy { $0 == [first] || $0 == [first, changed] })
        #expect(pipeline.segments.map(\.text) == [first, changed])
        #expect(pipeline.committedLineCount == 2)
    }

    @Test("Without any pending audio a new sentence survives interruption but a readback does not", arguments: [true, false])
    func interruptedWithoutAudio(pause: Bool) async {
        let (pipeline, _, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: settings)
        let original = "Please leave the package by the door."
        let reply = "I will deliver it before lunch"
        pipeline.handle(token: token(UUID(), original, final: true))
        pipeline.handle(token: token(UUID(), "PLEASE leave the package, by the door!", final: true))
        pipeline.handle(token: token(UUID(), reply))
        #expect(pipeline.segments.isEmpty)
        if pause { pipeline.pause() } else { pipeline.stop() }
        #expect(pipeline.segments.map(\.text) == [original, CaptionStabilizer.markingCutOff(reply)])
        #expect(pipeline.segments.allSatisfy { $0.isCommitted })
        #expect(pipeline.committedLineCount == 2)
    }
}
