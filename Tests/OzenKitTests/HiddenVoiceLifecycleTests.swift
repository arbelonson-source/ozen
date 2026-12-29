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

    @Test("Enabling hiding mid-sentence freezes only the reader's visible words", arguments: [true, false], [true, false])
    func enableWhileSpeaking(reader: Bool, anotherAlreadyHidden: Bool) async throws {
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
        let prefix = "The bus"
        let finalText = "The bus leaves in ten minutes"
        let window = [Float](repeating: reader ? 0.5 : -0.5, count: 24_000)
        pipeline.handle(token: token(id, prefix))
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
        try #require(pipeline.segments.map(\.text) == [prefix])
        try #require(pipeline.segments.first?.isCommitted == false)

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
        #expect(pipeline.committedLineCount == 1)
    }

    @Test("A delayed first final after unhiding or deleting a reader respects who spoke before the edit",
          arguments: [true, false], [true, false])
    func editBeforeFirstFinal(delete: Bool, readerFirst: Bool) async throws {
        for (timed, padding) in [(true, 0), (true, 3_200), (false, 0)] {
            try await checkFirstFinal(delete: delete, readerFirst: readerFirst, timed: timed, padding: padding)
        }
    }

    private func checkFirstFinal(delete: Bool, readerFirst: Bool, timed: Bool, padding: Int) async throws {
        let clock = TestClock()
        let engine = FakeEngine()
        engine.reportsSpeechPositions = timed
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine], now: { clock.now })
        defer { pipeline.stop() }
        var configuration = settings
        configuration.keywordAlerts = ["Dana", "Lunch", "Train"].map { KeywordAlert(phrase: $0) }
        await pipeline.start(settings: configuration)
        try #require(pipeline.phase == .listening)
        var presented = Set<String>()
        var alerts: [UUID] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            presented.formUnion(pipeline?.segments.map(\.text) ?? [])
        }
        pipeline.onKeywordHits = { _, line in alerts.append(line.id) }

        let words = ["Dana is coming tomorrow", "Lunch is ready", "Train tickets are here"]
        let voices: [Float] = [readerFirst ? 0.5 : -0.5, -0.5, 0.5]
        var expected: [String] = []
        var expectedAlerts: [UUID] = []
        for turn in words.indices {
            let start = turn * 48_000 + (turn == 0 ? 0 : padding)
            let end = (turn + 1) * 48_000 + padding
            let before = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount }
            for _ in 0..<2 { audio.push(Array(repeating: voices[turn], count: 24_000)) }
            if turn == 0 && padding > 0 { audio.push(Array(repeating: 0, count: padding)) }
            try #require(await eventually {
                engine.samplesSeen.count == end && !pipeline.isReadingVoice &&
                    pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + 2
            })
            clock.advance(3)
            if turn == 0 {
                try #require(pipeline.stats.tokensReceived == 0)
                try #require(presented.isEmpty && alerts.isEmpty)
                if delete {
                    configuration.speakerProfiles.removeAll()
                    pipeline.forgetSpeakerName("Reader")
                } else {
                    configuration.speakerProfiles[0].hidden = false
                }
                pipeline.setSpeakerProfiles(configuration.speakerProfiles)
            }

            let id = UUID()
            engine.emit(TranscriptToken(
                utteranceID: id, text: words[turn], isFinal: true, timestamp: clock.now,
                speechStartSample: timed ? start : nil, speechEndSample: timed ? end : nil
            ))
            try #require(await eventually { pipeline.stats.tokensReceived == turn + 1 })
            if turn != 0 || !readerFirst {
                expected.append(words[turn])
                expectedAlerts.append(id)
            }
            #expect(pipeline.segments.map(\.text) == expected)
            #expect(presented == Set(expected))
            #expect(alerts == expectedAlerts)
        }
        pipeline.pause()
        let record = TranscriptSessionRecord.make(
            from: pipeline.segments.filter { !pipeline.historyExcludedIDs.contains($0.id) },
            speakerName: { _ in nil }, id: UUID(), startedAt: 1_000, endedAt: clock.now,
            engine: .whisperKit, modelVariant: nil, inputName: nil
        )
        #expect(record.segments.map(\.text) == expected)
        #expect(pipeline.committedLineCount == expected.count)
        #expect(presented == Set(expected))
        #expect(alerts == expectedAlerts)
    }

    @Test("Clear and a guest starting cannot undo a reader match while the first words are in flight",
          arguments: [true, false])
    func delayedReaderFinal(clear: Bool) async throws {
        let engine = FakeEngine()
        engine.reportsSpeechPositions = clear
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var shown = Set<String>()
        pipeline.onCaptionsChanged = { [weak pipeline] in
            shown.formUnion(pipeline?.segments.map(\.text) ?? [])
        }
        let original = settings
        await pipeline.start(settings: original)
        let before = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount }
        for _ in 0..<2 { audio.push(Array(repeating: 0.5, count: 24_000)) }
        try #require(await eventually {
            pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + 2
        })
        var reader = original.speakerProfiles[0]
        reader.hidden = false
        pipeline.setSpeakerProfiles([reader])
        let id = UUID()
        if clear {
            pipeline.clearTranscript()
        } else {
            pipeline.handle(token: token(id, "Dana is coming"))
            #expect(shown.isEmpty)
        }
        audio.push(Array(repeating: -0.5, count: 24_000))
        try #require(await eventually { engine.samplesSeen.count == 72_000 })
        pipeline.handle(token: TranscriptToken(
            utteranceID: id, text: "Dana is coming tomorrow", isFinal: true, timestamp: 1_001,
            speechStartSample: clear ? 0 : nil, speechEndSample: clear ? 48_000 : nil
        ))
        #expect(shown.isEmpty)
        pipeline.handle(token: token(UUID(), "Lunch is ready", final: true, at: 1_002))
        #expect(shown == ["Lunch is ready"])
        #expect(pipeline.segments.map(\.text) == ["Lunch is ready"])
    }

    @Test("Turning hiding off keeps an identified reader's unfinished line private through its final")
    func disableBeforeFinal() async throws {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        var configuration = settings
        configuration.keywordAlerts = [KeywordAlert(phrase: "Dana")]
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
        pipeline.handle(token: token(guest, reply))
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

    enum BufferedEdit: CaseIterable, Sendable {
        case unhideThenPause, unhideThenStop, deleteThenPause, deleteThenStop
    }

    @Test("An edit while the next voice window is buffered keeps a reader private and a guest visible",
          arguments: BufferedEdit.allCases, [true, false])
    func editDuringBufferedWindow(_ edit: BufferedEdit, reader: Bool) async throws {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var configuration = settings
        configuration.keywordAlerts = [KeywordAlert(phrase: "Tomorrow")]
        await pipeline.start(settings: configuration)
        var presented = Set<UUID>()
        var alerts: [UUID] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            presented.formUnion(pipeline?.segments.map(\.id) ?? [])
        }
        pipeline.onKeywordHits = { _, line in alerts.append(line.id) }

        let id = UUID()
        let text = "Tomorrow morning at nine"
        let sample: Float = reader ? 0.5 : -0.5
        let before = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount }
        pipeline.handle(token: token(id, "Tomorrow"))
        audio.push(Array(repeating: sample, count: 24_000))
        audio.push(Array(repeating: sample, count: 8_000))
        try #require(await eventually {
            engine.samplesSeen.count == 32_000 && pipeline.stats.speechChunks == 2 && !pipeline.isReadingVoice
        })
        let scored = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } - before
        try #require(scored == 1)
        pipeline.handle(token: token(id, text))
        try #require(presented.isEmpty && alerts.isEmpty)

        if edit == .deleteThenPause || edit == .deleteThenStop {
            configuration.speakerProfiles.removeAll()
            pipeline.forgetSpeakerName("Reader")
        } else {
            configuration.speakerProfiles[0].hidden = false
        }
        pipeline.setSpeakerProfiles(configuration.speakerProfiles)
        let expected: [UUID] = reader ? [] : [id]
        #expect(pipeline.segments.map(\.id) == expected)
        let pause = edit == .unhideThenPause || edit == .deleteThenPause
        if pause { pipeline.pause() } else { pipeline.stop() }
        #expect(pipeline.phase == (pause ? .paused : .idle))
        #expect(presented == Set(expected))
        #expect(alerts == expected)
        #expect(pipeline.segments.map(\.text) == (reader ? [] : [CaptionStabilizer.markingCutOff(text)]))
        #expect(pipeline.committedLineCount == expected.count)
    }

    @Test("Editing a reader while the next chunk is queued protects a pending final but keeps a guest",
          arguments: [true, false], [true, false])
    func editDuringQueuedWindow(delete: Bool, reader: Bool) async throws {
        let audio = FakeAudioCapturer()
        let engine = FakeEngine()
        let embedder = GatedEmbedder(embeddingLength: 3)
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in engine }, embedder: embedder,
            recovery: .disabled, audioWatchdog: .disabled, now: { 1_000 }
        )
        defer {
            embedder.release()
            embedder.expectNoHoldTimedOut()
            pipeline.stop()
        }
        var configuration = settings
        configuration.keywordAlerts = [KeywordAlert(phrase: "Tomorrow")]
        await pipeline.start(settings: configuration)
        var presented = Set<UUID>()
        var alerts: [UUID] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            presented.formUnion(pipeline?.segments.map(\.id) ?? [])
        }
        pipeline.onKeywordHits = { _, line in alerts.append(line.id) }

        let id = UUID()
        let sample: Float = reader ? 0.5 : -0.5
        pipeline.handle(token: token(id, "Tomorrow"))
        audio.push(Array(repeating: sample, count: 24_000))
        audio.push(Array(repeating: sample, count: 8_000))
        try #require(await eventually { embedder.callsStarted == 1 && engine.samplesSeen.count == 32_000 })
        pipeline.handle(token: TranscriptToken(
            utteranceID: id, text: "Tomorrow morning at nine", isFinal: true, timestamp: 1_000,
            speechStartSample: 0, speechEndSample: 32_000
        ))
        try #require(presented.isEmpty && alerts.isEmpty)
        if delete {
            configuration.speakerProfiles.removeAll()
            pipeline.forgetSpeakerName("Reader")
        } else {
            configuration.speakerProfiles[0].hidden = false
        }

        // The cluster update runs synchronously after the first voice sample
        // is stored, before the voice loop can read the queued second chunk.
        let edits = ArrivalCounter()
        let before = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount }
        withObservationTracking {
            _ = pipeline.speakerClusters
        } onChange: { [profiles = configuration.speakerProfiles] in
            MainActor.assumeIsolated {
                #expect(!pipeline.isReadingVoice)
                #expect(pipeline.audioChunksHandedOut == 2)
                #expect(pipeline.stats.audioChunksReceived == 1)
                pipeline.setSpeakerProfiles(profiles)
                edits.increment()
            }
        }
        embedder.release()
        try #require(await eventually { pipeline.stats.audioChunksReceived == 2 })
        try #require(edits.value == 1)
        try #require(pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + 1)
        let expected: [UUID] = reader ? [] : [id]
        #expect(pipeline.segments.map(\.id) == expected)
        pipeline.pause()
        #expect(presented == Set(expected))
        #expect(alerts == expected)
        #expect(pipeline.committedLineCount == expected.count)
    }

    @Test("An eight-thousand-sample guest reply starts exactly where the hidden reader ends")
    func bufferedGuestAfterReader() async throws {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        var configuration = settings
        await pipeline.start(settings: configuration)
        let before = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount }
        for _ in 0..<2 { audio.push(Array(repeating: 0.5, count: 24_000)) }
        try #require(await eventually {
            pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + 2
        })
        pipeline.handle(token: TranscriptToken(
            utteranceID: UUID(), text: "See you tomorrow", isFinal: false, timestamp: 1_000,
            speechStartSample: 0, speechEndSample: 48_000
        ))
        audio.push(Array(repeating: -0.5, count: 8_000))
        try #require(await eventually { pipeline.stats.speechChunks == 3 && !pipeline.isReadingVoice })
        let guest = UUID()
        pipeline.handle(token: TranscriptToken(
            utteranceID: guest, text: "Yes", isFinal: true, timestamp: 1_000,
            speechStartSample: 48_000, speechEndSample: 56_000
        ))
        try #require(pipeline.segments.isEmpty)
        configuration.speakerProfiles[0].hidden = false
        pipeline.setSpeakerProfiles(configuration.speakerProfiles)
        #expect(pipeline.segments.map(\.id) == [guest])
        pipeline.pause()
        #expect(pipeline.segments.map(\.id) == [guest])
        #expect(pipeline.committedLineCount == 1)
    }

    private struct SlowReader: SpeakerEmbedding {
        let reader = BlockingEmbedder()
        var embeddingLength: Int? { 3 }

        func embed(samples: [Float], sampleRate: Double) -> [Float]? {
            if samples.first == 0.5 { return reader.embed(samples: samples, sampleRate: sampleRate) }
            return FakeEmbedder().embed(samples: samples, sampleRate: sampleRate)
        }
    }

    @Test("Unhiding or deleting a reader during the second match protects a pending final but keeps a guest",
          arguments: [true, false], [true, false])
    func editDuringSecondMatch(delete: Bool, reader: Bool) async throws {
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
        var configuration = settings
        if !reader { configuration.speakerProfiles[0].embedding = [0, 1, 0] }
        configuration.keywordAlerts = [KeywordAlert(phrase: "Dana")]
        await pipeline.start(settings: configuration)
        var presented = Set<UUID>()
        var alerts: [UUID] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            presented.formUnion(pipeline?.segments.map(\.id) ?? [])
        }
        pipeline.onKeywordHits = { _, line in alerts.append(line.id) }

        let id = UUID()
        pipeline.handle(token: token(id, "Dana is coming"))
        let before = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount }
        audio.push(Array(repeating: 0.4, count: 24_000))
        try #require(await eventually {
            pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + 1
        })
        audio.push(Array(repeating: 0.5, count: 24_000))
        try #require(await eventually { embedder.reader.state.started && engine.samplesSeen.count == 48_000 })
        pipeline.handle(token: TranscriptToken(
            utteranceID: id, text: "Dana is coming tomorrow", isFinal: true, timestamp: 1_000,
            speechStartSample: 0, speechEndSample: 48_000
        ))
        try #require(presented.isEmpty && alerts.isEmpty)
        try #require(!embedder.reader.state.finished)
        if delete {
            configuration.speakerProfiles.removeAll()
            pipeline.forgetSpeakerName("Reader")
        } else {
            configuration.speakerProfiles[0].hidden = false
        }
        pipeline.setSpeakerProfiles(configuration.speakerProfiles)
        let expected: [UUID] = reader ? [] : [id]
        #expect(pipeline.segments.map(\.id) == expected)
        pipeline.pause()
        let record = TranscriptSessionRecord.make(
            from: pipeline.segments.filter { !pipeline.historyExcludedIDs.contains($0.id) },
            speakerName: { _ in nil }, id: UUID(), startedAt: 1_000, endedAt: 1_003,
            engine: .whisperKit, modelVariant: nil, inputName: nil
        )
        #expect(record.segments.map(\.id) == expected)
        #expect(pipeline.committedLineCount == expected.count)

        await pipeline.resume()
        embedder.reader.letGo()
        try #require(await eventually { embedder.reader.state.finished })
        let next = UUID()
        pipeline.handle(token: token(next, "Lunch is ready", final: true))
        #expect(pipeline.segments.map(\.id) == expected + [next])
        #expect(presented == Set(expected + [next]))
        #expect(alerts == expected)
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
