import Testing
@testable import OzenKit
import Foundation
import Observation

@Suite("CaptionPipeline home computer loss")
@MainActor
struct CaptionPipelineHomeLossTests {
    private func rig() -> (CaptionPipeline, FakeAudioCapturer, FakeEngine, FakeEngine) {
        let home = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        let audio = FakeAudioCapturer()
        // The microphone here goes quiet after each burst of speech, which
        // the stall check rightly calls a failure after 6 s. On two busy
        // threads 40 s of speech had not all been taken in by then, and
        // captions failed with the rest unheard.
        let pipeline = CaptionPipeline(
            audio: audio,
            engineFactory: { $0.engine == .homeServer ? home : phone },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        return (pipeline, audio, home, phone)
    }

    private var homeSettings: AppSettings {
        var settings = AppSettings.default
        settings.engine = .homeServer
        return settings
    }

    private func speech(seconds: Double, level: Float = 0.2) -> [[Float]] {
        (0..<Int(seconds * 10)).map { _ in
            (0..<1_600).map { $0 % 2 == 0 ? level : -level }
        }
    }

    private func lose(_ home: FakeEngine, _ pipeline: CaptionPipeline) async {
        home.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "gone"))
        #expect(await eventually { pipeline.isCoveringForCloud && pipeline.phase.isListening })
    }

    private func listen(_ pipeline: CaptionPipeline, _ audio: FakeAudioCapturer, _ home: FakeEngine, line: String = "hello there") async {
        await pipeline.start(settings: homeSettings)
        #expect(pipeline.phase.isListening)
        audio.push([Float](repeating: 0, count: 1_600))
        home.emit(TranscriptToken(utteranceID: UUID(), text: line, isFinal: true, timestamp: 1_000))
        #expect(await eventually { pipeline.segments.count == 1 })
    }

    @Test("speech said after the home computer's last line, before the phone took over, is captioned by the phone first")
    func replaysTheLostSpeech() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home)
        for chunk in speech(seconds: 10) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 10.05 })
        await lose(home, pipeline)
        audio.push([Float](repeating: 0.5, count: 1_600))
        #expect(await eventually { phone.samplesSeen.contains(0.5) })

        let heard = phone.samplesSeen
        let live = heard.firstIndex(of: 0.5) ?? 0
        #expect(heard[..<live].filter { abs($0) == 0.2 }.count == 160_000)
        #expect(heard[live...].allSatisfy { $0 == 0.5 })
    }

    @Test("After a home or cloud dropout the phone uses the replayed voice to hide only the reader",
          arguments: [TranscriptionEngineKind.homeServer, .cloud], [true, false])
    func replayWithHiddenReader(source: TranscriptionEngineKind, reader: Bool) async throws {
        let clock = TestClock()
        let remote = FakeEngine(kind: source)
        let phone = FakeEngine(kind: .whisperKit)
        phone.reportsSpeechPositions = true
        let (pipeline, audio, _) = makePipeline(engines: [source: remote, .whisperKit: phone], now: { clock.now })
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.engine = source
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        settings.keywordAlerts = [KeywordAlert(phrase: "Avi")]
        var shown: [String] = []
        var alerts: [String] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            shown.append(contentsOf: pipeline?.segments.map(\.text) ?? [])
        }
        pipeline.onKeywordHits = { _, line in alerts.append(line.text) }
        await pipeline.start(settings: settings)
        try #require(pipeline.phase.isListening)
        if reader {
            remote.emit(token(UUID(), "Avi is coming", at: clock.now))
            try #require(await eventually { pipeline.stats.tokensReceived == 1 })
        }
        let window = [Float](repeating: reader ? 0.5 : -0.5, count: 24_000)
        audio.push(window)
        audio.push(window)
        try #require(await eventually {
            pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == 2
        })
        let reason: EngineUnavailability.Kind = source == .homeServer ? .homeServerUnreachable : .noInternet
        remote.endStream(throwing: EngineUnavailability(kind: reason, detail: "gone"))
        try #require(await eventually { pipeline.isCoveringForCloud && phone.samplesSeen.count == 48_000 })
        #expect(shown.isEmpty)
        #expect(alerts.isEmpty)

        let replay = "Avi is coming tomorrow"
        let beforeReplay = pipeline.stats.tokensReceived
        phone.emit(TranscriptToken(
            utteranceID: UUID(), text: replay, isFinal: true, timestamp: clock.now,
            speechStartSample: 0, speechEndSample: 48_000
        ))
        try #require(await eventually { pipeline.stats.tokensReceived > beforeReplay })
        let expected = reader ? [] : [replay]
        #expect(pipeline.segments.map(\.text) == expected)
        clock.advance(HiddenVoice.longestWait + 0.1)
        pipeline.commitStaleSegments()
        #expect(pipeline.segments.map(\.text) == expected)
        #expect(pipeline.committedLineCount == expected.count)
        #expect(alerts == expected)
        #expect(pipeline.keywordHits.count == expected.count)
        guard reader else { return }
        #expect(shown.isEmpty)

        let guest = "The train is here"
        audio.push([Float](repeating: -0.5, count: 24_000))
        try #require(await eventually { phone.samplesSeen.count == 72_000 })
        phone.emit(TranscriptToken(
            utteranceID: UUID(), text: guest, isFinal: true, timestamp: clock.now,
            speechStartSample: 48_000, speechEndSample: 72_000
        ))
        try #require(await eventually { pipeline.segments.first?.isSettled == true })
        #expect(pipeline.segments.map(\.text) == [guest])
        #expect(!shown.isEmpty && shown.allSatisfy { $0 == guest })
        #expect(alerts.isEmpty)
        #expect(pipeline.committedLineCount == 1)
    }

    @Test("Editing a reader before the first home or backup words keeps both guest turns",
          arguments: [true, false], [true, false])
    func editDuringReplayBeforeFirstWords(delete: Bool, replay: Bool) async throws {
        let (pipeline, audio, home, phone) = rig()
        defer { pipeline.stop() }
        phone.reportsSpeechPositions = true
        let gate = PrepareGate()
        let received = ArrivalCounter()
        phone.afterChunk = { chunk in
            received.increment(by: chunk.count)
            if received.value == 48_000 { await gate.wait() }
        }
        var settings = homeSettings
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        settings.keywordAlerts = [KeywordAlert(phrase: "Meet")]
        var shown = Set<String>()
        var alerts: [String] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            shown.formUnion(pipeline?.segments.map(\.text) ?? [])
        }
        pipeline.onKeywordHits = { _, line in alerts.append(line.text) }
        await pipeline.start(settings: settings)
        let before = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount }
        for level: Float in [0.5, 0.5, -0.5] { audio.push(Array(repeating: level, count: 24_000)) }
        try #require(await eventually {
            home.samplesSeen.count == 72_000 && !pipeline.isReadingVoice &&
                pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + 3
        })
        try #require(pipeline.stats.tokensReceived == 0)
        if replay { await lose(home, pipeline) }
        let held = replay ? await eventually { received.value == 48_000 } : true
        #expect(pipeline.stats.tokensReceived == 0)
        if delete {
            settings.speakerProfiles.removeAll()
            pipeline.forgetSpeakerName("Reader")
        } else {
            settings.speakerProfiles[0].hidden = false
        }
        pipeline.setSpeakerProfiles(settings.speakerProfiles)
        await gate.open()
        try #require(held)
        let engine = replay ? phone : home
        try #require(await eventually { engine.samplesSeen.count == 72_000 })
        if replay {
            let intact = phone.samplesSeen.elementsEqual(home.samplesSeen)
            try #require(intact)
        }

        // The phone counts from zero. Its first 48,000 samples are -72,000 ..< -24,000 on the live clock.
        let guest = "Meet at noon", live = "Meet at the station"
        func finish(_ text: String, _ start: Int, _ end: Int) {
            engine.emit(TranscriptToken(
                utteranceID: UUID(), text: text, isFinal: true, timestamp: Date().timeIntervalSince1970,
                speechStartSample: start, speechEndSample: end
            ))
        }
        finish("Meet tomorrow", 0, 48_000)
        finish(guest, 48_000, 72_000)
        try #require(await eventually { pipeline.stats.tokensReceived == 2 })
        #expect(pipeline.segments.map(\.text) == [guest])
        audio.push(Array(repeating: -0.5, count: 24_000))
        try #require(await eventually { engine.samplesSeen.count == 96_000 })
        finish(live, 72_000, 96_000)
        try #require(await eventually { pipeline.stats.tokensReceived == 3 })
        pipeline.pause()
        #expect(pipeline.segments.map(\.text) == [guest, live])
        #expect(shown == [guest, live])
        #expect(alerts == [guest, live])
        #expect(pipeline.committedLineCount == 2)
    }

    @Test("A guest's repeated prefix cannot identify the next speaker in a merged backup line",
          arguments: [true, false], [1, 18])
    func mergedReplayChecksOnlyNewSpeech(reader: Bool, guestWindows: Int) async throws {
        let clock = TestClock()
        let home = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        phone.reportsSpeechPositions = true
        let (pipeline, audio, _) = makePipeline(engines: [.homeServer: home, .whisperKit: phone], now: { clock.now })
        defer { pipeline.stop() }
        var settings = homeSettings
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        settings.keywordAlerts = [KeywordAlert(phrase: "Avi")]
        await pipeline.start(settings: settings)
        let guest = "We can meet at noon tomorrow"
        let suffix = "Avi is arriving"
        let id = UUID()
        let first = [Float](repeating: -0.5, count: 24_000)
        audio.push(first)
        try #require(await eventually { pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == 1 })
        let end = guestWindows * first.count
        let window = [Float](repeating: reader ? 0.5 : -0.5, count: 24_000)
        if guestWindows > 1 {
            // A long line starts before the replay's 20-second cap. Its
            // final arrives after the next speaker has already spoken.
            home.emit(TranscriptToken(
                utteranceID: id, text: "We can meet", isFinal: false, timestamp: clock.now,
                speechStartSample: 0, speechEndSample: first.count
            ))
            try #require(await eventually { pipeline.stats.tokensReceived == 1 })
            for _ in 1..<guestWindows { audio.push(first) }
            audio.push(window)
            audio.push(window)
            try #require(await eventually { pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == guestWindows + 2 })
        }
        home.emit(TranscriptToken(
            utteranceID: id, text: guest, isFinal: true, timestamp: clock.now,
            speechStartSample: 0, speechEndSample: end
        ))
        try #require(await eventually { pipeline.segments.map(\.text) == [guest] })

        var snapshots: [[String]] = []
        var alerts: [String] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in snapshots.append(pipeline?.segments.map(\.text) ?? []) }
        pipeline.onKeywordHits = { _, line in alerts.append(line.text) }
        if guestWindows == 1 {
            audio.push(window)
            audio.push(window)
            try #require(await eventually { pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == 3 })
        }
        await lose(home, pipeline)
        let replay = min(320_000, end + 48_000)
        try #require(await eventually { phone.samplesSeen.count == replay })
        let before = pipeline.stats.tokensReceived
        phone.emit(TranscriptToken(
            utteranceID: UUID(), text: "at noon tomorrow " + suffix, isFinal: true, timestamp: clock.now,
            speechStartSample: 0, speechEndSample: replay
        ))
        try #require(await eventually { pipeline.stats.tokensReceived > before })
        clock.advance(HiddenVoice.longestWait + 0.1)
        pipeline.commitStaleSegments()
        let expected = reader ? [guest] : [guest, suffix]
        #expect(snapshots.allSatisfy { $0 == [guest] || $0 == expected })
        #expect(pipeline.segments.map(\.text) == expected)
        #expect(pipeline.committedLineCount == expected.count)
        #expect(alerts == (reader ? [] : [suffix]))
    }

    @Test("A delayed first home result keeps the entire next guest reply for the phone",
          arguments: [true, false], [true, false])
    func delayedFirstHomeResultKeepsGuestAudio(reader: Bool, preview: Bool) async throws {
        let clock = TestClock()
        let home = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        phone.reportsSpeechPositions = true
        let (pipeline, audio, _) = makePipeline(engines: [.homeServer: home, .whisperKit: phone], now: { clock.now })
        defer { pipeline.stop() }
        var settings = homeSettings
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        await pipeline.start(settings: settings)

        let first = [Float](repeating: reader ? 0.5 : 0.25, count: 24_000)
        audio.push(first)
        audio.push(first)
        audio.push([Float](repeating: 0, count: 16_000))
        audio.push([Float](repeating: -0.5, count: 24_000))
        audio.push([Float](repeating: 0, count: 40_000))
        try #require(await eventually { home.samplesSeen.count == 128_000 && pipeline.stats.audioChunksReceived == 5 })

        // The server first responds at 8 s. Its first line ended at 3.3 s,
        // and the next guest spoke from 4 to 5.5 s.
        clock.advance(8)
        let id = UUID()
        let text = "We can meet at noon tomorrow"
        if preview {
            home.emit(TranscriptToken(
                utteranceID: id, text: "We can meet", isFinal: false, timestamp: clock.now,
                speechStartSample: 0, speechEndSample: 48_000
            ))
            try #require(await eventually { pipeline.stats.tokensReceived == 1 })
        }
        home.emit(TranscriptToken(
            utteranceID: id, text: text, isFinal: true, timestamp: clock.now,
            speechStartSample: 0, speechEndSample: 52_800
        ))
        try #require(await eventually { pipeline.stats.tokensReceived == (preview ? 2 : 1) })
        await lose(home, pipeline)

        // Count only audio delivered before the first live microphone chunk.
        audio.push([Float](repeating: 0.75, count: 1_600))
        try #require(await eventually { phone.samplesSeen.contains(0.75) })
        let heard = phone.samplesSeen
        let live = try #require(heard.firstIndex(of: 0.75))
        #expect(heard[..<live].filter { $0 == -0.5 }.count == 24_000)
        #expect(pipeline.segments.map(\.text) == (reader ? [] : [text]))
    }

    enum AfterReader: CaseIterable, Sendable {
        case guest, clearThenGuest, clearThenSilence
    }

    @Test("Clear keeps earlier speech out of the phone replay without losing the next guest",
          arguments: [true, false], AfterReader.allCases)
    func clearBeforeHomeLoss(hideReader: Bool, afterReader: AfterReader) async throws {
        let home = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        phone.reportsSpeechPositions = true
        let (pipeline, audio, _) = makePipeline(engines: [.homeServer: home, .whisperKit: phone])
        defer { pipeline.stop() }
        var settings = homeSettings
        if hideReader {
            settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        }
        await pipeline.start(settings: settings)
        audio.push([Float](repeating: -0.25, count: 24_000))
        try #require(await eventually { home.samplesSeen.count == 24_000 })
        let first = "We can meet at noon"
        home.emit(TranscriptToken(
            utteranceID: UUID(), text: first, isFinal: true, timestamp: 1_000,
            speechStartSample: 0, speechEndSample: 24_000
        ))
        try #require(await eventually { pipeline.segments.map(\.text) == [first] })

        let reader = [Float](repeating: 0.5, count: 24_000)
        audio.push(reader)
        audio.push(reader)
        try #require(await eventually { home.samplesSeen.count == 72_000 })
        home.emit(TranscriptToken(
            utteranceID: UUID(), text: "Avi is arriving", isFinal: false, timestamp: 1_000,
            speechStartSample: 24_000, speechEndSample: 72_000
        ))
        try #require(await eventually { pipeline.stats.tokensReceived == 2 })
        if afterReader != .guest {
            pipeline.clearTranscript()
            #expect(pipeline.segments.isEmpty)
        }
        let tail = [Float](repeating: afterReader == .clearThenSilence ? 0 : -0.5, count: 24_000)
        audio.push(tail)
        try #require(await eventually { home.samplesSeen.count == 96_000 })
        await lose(home, pipeline)

        // The first live chunk marks the end even when the replay is empty.
        audio.push([Float](repeating: 0.75, count: 1_600))
        try #require(await eventually { phone.samplesSeen.contains(0.75) })
        let heard = phone.samplesSeen
        let live = try #require(heard.firstIndex(of: 0.75))
        let expected: [Float] = switch afterReader {
        case .guest: home.samplesSeen
        case .clearThenGuest: tail
        case .clearThenSilence: []
        }
        #expect(live == expected.count)
        let matches = heard[..<live].elementsEqual(expected)
        #expect(matches)
    }

    @Test("a stretch with no speech in it is not replayed")
    func silenceIsNotReplayed() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home)
        for _ in 0..<100 { audio.push([Float](repeating: 0, count: 1_600)) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 10.05 })
        await lose(home, pipeline)
        audio.push([Float](repeating: 0.5, count: 1_600))
        #expect(await eventually { phone.samplesSeen.count >= 1_600 })

        #expect(phone.samplesSeen.count == 1_600)
    }

    @Test("no more than about twenty seconds are replayed")
    func replayIsCapped() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home)
        for chunk in speech(seconds: 40) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 40.05 })
        await lose(home, pipeline)
        audio.push([Float](repeating: 0.5, count: 1_600))
        #expect(await eventually { phone.samplesSeen.count >= 1_600 + 320_000 })
        try? await Task.sleep(for: .milliseconds(100))

        #expect(phone.samplesSeen.count == 320_000 + 1_600)
    }

    @Test("a replayed line that repeats the home computer's last line is dropped")
    func repeatedLineDropped() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home, line: "see you at noon tomorrow")
        for chunk in speech(seconds: 5) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 5.05 })
        await lose(home, pipeline)
        #expect(await eventually { phone.samplesSeen.count >= 80_000 })

        phone.emit(TranscriptToken(utteranceID: UUID(), text: "at noon tomorrow", isFinal: true, timestamp: 1_001))
        phone.emit(TranscriptToken(utteranceID: UUID(), text: "bring the keys", isFinal: true, timestamp: 1_002))
        #expect(await eventually { pipeline.segments.count == 2 })

        #expect(pipeline.segments.map(\.text) == ["see you at noon tomorrow", "bring the keys"])
    }

    @Test("after a replay with no words, a live line that starts like the last line keeps its opening words")
    func liveLineAfterSilentReplayKeepsItsStart() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home, line: "see you at noon tomorrow")
        for chunk in speech(seconds: 5) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 5.05 })
        await lose(home, pipeline)
        #expect(await eventually { phone.samplesSeen.count >= 80_000 })
        let heard = phone.samplesSeen.count
        for chunk in speech(seconds: 10) { audio.push(chunk) }
        #expect(await eventually { phone.samplesSeen.count >= heard + 160_000 })

        phone.emit(TranscriptToken(utteranceID: UUID(), text: "at noon tomorrow we leave", isFinal: true, timestamp: 1_001))
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.map(\.text) == ["see you at noon tomorrow", "at noon tomorrow we leave"])
    }

    @Test("a replayed partial that grows past the overlap keeps the new words")
    func growingPartialKeepsNewWords() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home, line: "see you at noon tomorrow")
        for chunk in speech(seconds: 5) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 5.05 })
        await lose(home, pipeline)
        #expect(await eventually { phone.samplesSeen.count >= 80_000 })
        let id = UUID()
        phone.emit(TranscriptToken(utteranceID: id, text: "tomorrow", isFinal: false, timestamp: 1_001))
        phone.emit(TranscriptToken(utteranceID: id, text: "tomorrow bring the keys", isFinal: false, timestamp: 1_002))
        phone.emit(TranscriptToken(utteranceID: id, text: "tomorrow bring the keys", isFinal: true, timestamp: 1_003))
        #expect(await eventually { pipeline.segments.count == 2 })

        #expect(pipeline.segments.map(\.text) == ["see you at noon tomorrow", "bring the keys"])
    }

    @Test("one phone line of the overlap plus new speech shows the overlap once")
    func mergedOverlapAndNewSpeech() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home, line: "see you at noon tomorrow")
        for chunk in speech(seconds: 5) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 5.05 })
        await lose(home, pipeline)
        #expect(await eventually { phone.samplesSeen.count >= 80_000 })
        phone.emit(TranscriptToken(utteranceID: UUID(), text: "at noon tomorrow bring the keys", isFinal: true, timestamp: 1_001))
        #expect(await eventually { pipeline.segments.count == 2 })

        #expect(pipeline.segments.map(\.text) == ["see you at noon tomorrow", "bring the keys"])
    }

    @Test("a new line equal to the last word of the previous line is not lost")
    func newLineEqualToLastWordIsKept() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home, line: "see you at noon tomorrow")
        for chunk in speech(seconds: 5) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 5.05 })
        await lose(home, pipeline)
        #expect(await eventually { phone.samplesSeen.count >= 80_000 })
        phone.emit(TranscriptToken(utteranceID: UUID(), text: "tomorrow", isFinal: true, timestamp: 1_001))
        #expect(await eventually { pipeline.segments.count == 2 })

        #expect(pipeline.segments.map(\.text) == ["see you at noon tomorrow", "tomorrow"])
    }

    @Test("a new line equal to the first words of the previous line is not lost")
    func newLineEqualToFirstWordsIsKept() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home, line: "see you at noon tomorrow")
        for chunk in speech(seconds: 5) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 5.05 })
        await lose(home, pipeline)
        #expect(await eventually { phone.samplesSeen.count >= 80_000 })
        phone.emit(TranscriptToken(utteranceID: UUID(), text: "see you", isFinal: true, timestamp: 1_001))
        #expect(await eventually { pipeline.segments.count == 2 })

        #expect(pipeline.segments.map(\.text) == ["see you at noon tomorrow", "see you"])
    }

    @Test("a final that comes long after its speech does not move the replay start forward")
    func slowFinalKeepsReplayStart() async {
        let (pipeline, audio, home, phone) = rig()
        defer { pipeline.stop() }
        await pipeline.start(settings: homeSettings)
        audio.push([Float](repeating: 0, count: 1_600))
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 0.05 })
        let id = UUID()
        home.emit(TranscriptToken(utteranceID: id, text: "hello", isFinal: false, timestamp: 1_000))
        #expect(await eventually { pipeline.stats.tokensReceived >= 1 })
        for chunk in speech(seconds: 8) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 8.05 })
        home.emit(TranscriptToken(utteranceID: id, text: "hello there", isFinal: true, timestamp: 1_001))
        #expect(await eventually { pipeline.segments.count == 1 })
        await lose(home, pipeline)
        audio.push([Float](repeating: 0.5, count: 1_600))
        #expect(await eventually { phone.samplesSeen.contains(0.5) })

        let heard = phone.samplesSeen
        let live = heard.firstIndex(of: 0.5) ?? 0
        #expect(heard[..<live].filter { abs($0) == 0.2 }.count == 128_000)
    }

    @Test("a new line that starts with the last word of the previous line keeps that word")
    func oneSharedWordIsKept() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home, line: "see you at noon tomorrow")
        for chunk in speech(seconds: 5) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 5.05 })
        await lose(home, pipeline)
        #expect(await eventually { phone.samplesSeen.count >= 80_000 })
        phone.emit(TranscriptToken(utteranceID: UUID(), text: "tomorrow we go", isFinal: true, timestamp: 1_001))
        #expect(await eventually { pipeline.segments.count == 2 })

        #expect(pipeline.segments.map(\.text) == ["see you at noon tomorrow", "tomorrow we go"])
    }

    @Test("the replay hand-over holds a bounded number of chunks")
    func replayBufferIsBounded() {
        #expect(CaptionPipeline.replayBufferLimit(replaySamples: 320_000) == 100 + AudioFanOut.defaultBufferLimit)
        #expect(CaptionPipeline.replayBufferLimit(replaySamples: 0) == AudioFanOut.defaultBufferLimit)
    }

    @Test("Clear during phone setup drops the old replay and keeps audio captured after the tap",
          arguments: [true, false])
    func clearDuringPhonePreparation(clear: Bool) async throws {
        let (pipeline, audio, home, phone) = rig()
        defer { pipeline.stop() }
        await listen(pipeline, audio, home)
        audio.push([Float](repeating: 0.25, count: 24_000))
        try #require(await eventually { home.samplesSeen.count == 25_600 })
        let gate = PrepareGate()
        phone.prepareGate = gate
        home.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "gone"))
        #expect(await eventually { phone.heldPrepares == 1 })

        // The microphone is already recording while the phone model loads.
        let before = [Float](repeating: 0.5, count: 1_600)
        audio.push(before)
        #expect(await eventually { pipeline.recentAudioSamples.last == 0.5 })
        if clear { pipeline.clearTranscript() }
        let after = [Float](repeating: -0.5, count: 24_000)
        audio.push(after)
        #expect(await eventually { pipeline.recentAudioSamples.last == -0.5 })
        #expect(phone.samplesSeen.isEmpty)
        await gate.open()

        try #require(await eventually { pipeline.isCoveringForCloud && pipeline.phase.isListening })
        let live = [Float](repeating: 0.75, count: 1_600)
        audio.push(live)
        try #require(await eventually { phone.samplesSeen.last == 0.75 })
        let expected = (clear ? [] : home.samplesSeen + before) + after + live
        let heard = phone.samplesSeen
        #expect(heard.count == expected.count)
        let matches = heard.elementsEqual(expected)
        #expect(matches)
    }

    enum ReplayEdit: CaseIterable { case keep, clear, deleteReader }

    @Test("Live audio survives a change to the replay during decoder setup", arguments: ReplayEdit.allCases)
    func clearDuringDecodeProgressSetup(edit: ReplayEdit) async throws {
        let (pipeline, audio, home, phone) = rig()
        defer { pipeline.stop() }
        await listen(pipeline, audio, home)
        audio.push([Float](repeating: 0.25, count: 24_000))
        try #require(await eventually { home.samplesSeen.count == 25_600 })

        let gate = PrepareGate()
        phone.reportsDecoding = true
        phone.decodeProgressGate = gate
        if edit == .deleteReader {
            pipeline.setSpeakerProfiles([SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)])
        }
        home.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "gone"))
        // With no early mic chunks, the first suspension in startingAudio
        // is setDecodeProgress. Clear cannot rely on the sample count changing.
        #expect(await eventually { pipeline.isCoveringForCloud && pipeline.phase == .startingAudio })
        #expect(phone.samplesSeen.isEmpty)
        if edit == .clear { pipeline.clearTranscript() }
        if edit == .deleteReader { pipeline.setSpeakerProfiles([]) }
        let guest = [Float](repeating: -0.5, count: 24_000)
        audio.push(guest)
        #expect(await eventually { pipeline.recentAudioSamples.last == -0.5 })
        await gate.open()

        try #require(await eventually { pipeline.isCoveringForCloud && pipeline.phase.isListening })
        let live = [Float](repeating: 0.75, count: 1_600)
        audio.push(live)
        try #require(await eventually { phone.samplesSeen.last == 0.75 })
        // The replay is guest audio captured before the reader was added.
        let expected = (edit == .clear ? [] : home.samplesSeen) + guest + live
        let heard = phone.samplesSeen
        #expect(heard.count == expected.count)
        let matches = heard.elementsEqual(expected)
        #expect(matches)
    }

    @Test("stopping while the phone is taking over replays nothing")
    func stopCancelsReplay() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home)
        for chunk in speech(seconds: 10) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 10.05 })
        let gate = PrepareGate()
        phone.prepareGate = gate
        home.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "gone"))
        #expect(await eventually { phone.heldPrepares == 1 })
        pipeline.stop()
        await gate.open()
        try? await Task.sleep(for: .milliseconds(200))

        #expect(phone.samplesSeen.isEmpty)
        #expect(pipeline.phase == .idle)
    }
}
