import Foundation
import Testing
@testable import OzenKit

@MainActor
@Suite("Turning off a hidden voice before a replay")
struct HiddenVoiceReplayDisableTests {
    enum Edit: CaseIterable, Sendable {
        case beforeLoss, afterGuest, duringSetup, beforeRead, reassigned, earlyReassignment, sameWords
        case deleteOneReader, unhideOneReader
    }

    @Test("The backup gets the guest but cannot caption the reader under a new ID", arguments: Edit.allCases)
    func replayAfterDisable(edit: Edit) async throws {
        let clock = TestClock()
        let home = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        phone.reportsSpeechPositions = true
        let (pipeline, audio, _) = makePipeline(
            engines: [.homeServer: home, .whisperKit: phone], now: { clock.now }
        )
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.engine = .homeServer
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        if edit == .deleteOneReader || edit == .unhideOneReader {
            settings.speakerProfiles.append(SpeakerProfile(name: "Second", embedding: [0, 0, 1], hidden: true))
        }
        settings.keywordAlerts = [KeywordAlert(phrase: "Avi")]
        var shown: [String] = []
        var alerts: [String] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            shown.append(contentsOf: pipeline?.segments.map(\.text) ?? [])
        }
        pipeline.onKeywordHits = { _, line in alerts.append(line.text) }
        await pipeline.start(settings: settings)
        let id = UUID()
        let reader = [Float](repeating: 0.5, count: 24_000)
        audio.push(reader)
        audio.push(reader)
        try #require(await eventually {
            home.samplesSeen.count == 48_000 && pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == 2
        })
        let reply = "The train is here"
        let first = edit == .sameWords ? reply : "Avi is coming"
        home.emit(TranscriptToken(
            utteranceID: id, text: first, isFinal: edit == .sameWords, timestamp: clock.now,
            speechStartSample: 0, speechEndSample: 48_000
        ))
        try #require(await eventually { pipeline.stats.tokensReceived == 1 })
        if edit != .earlyReassignment {
            clock.advance(HiddenVoice.longestWait + 0.1)
            pipeline.commitStaleSegments()
        }
        try #require(shown.isEmpty && alerts.isEmpty)
        if edit == .deleteOneReader {
            settings.speakerProfiles.removeFirst()
        } else {
            settings.speakerProfiles[0].hidden = false
        }
        let guest = [Float](repeating: -0.5, count: 24_000)
        if edit != .beforeLoss && edit != .sameWords {
            audio.push(guest)
            try #require(await eventually {
                home.samplesSeen.count == 72_000 && pipeline.stats.audioChunksReceived == 3 && !pipeline.isReadingVoice
            })
        }
        if edit == .reassigned || edit == .earlyReassignment {
            home.emit(TranscriptToken(
                utteranceID: id, text: reply, isFinal: true, timestamp: clock.now,
                speechStartSample: 48_000, speechEndSample: 72_000
            ))
            try #require(await eventually { pipeline.segments.map(\.text) == [reply] })
        }
        let gate = PrepareGate()
        if edit == .duringSetup {
            phone.reportsDecoding = true
            phone.decodeProgressGate = gate
        } else if edit == .beforeRead {
            phone.streamGate = gate
        } else {
            pipeline.setSpeakerProfiles(settings.speakerProfiles)
        }
        if edit == .sameWords {
            audio.push(guest)
            try #require(await eventually { home.samplesSeen.count == 72_000 })
        }
        home.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "gone"))
        if edit == .duringSetup {
            #expect(await eventually { pipeline.isCoveringForCloud && pipeline.phase == .startingAudio })
            pipeline.setSpeakerProfiles(settings.speakerProfiles)
            await gate.open()
        }
        try #require(await eventually { pipeline.isCoveringForCloud && pipeline.phase.isListening })
        if edit == .beforeRead {
            #expect(phone.samplesSeen.isEmpty)
            pipeline.setSpeakerProfiles(settings.speakerProfiles)
            await gate.open()
        }
        if edit == .beforeLoss { audio.push(guest) }
        audio.push([Float](repeating: 0.75, count: 1_600))
        try #require(await eventually { phone.samplesSeen.last == 0.75 })
        let heard = phone.samplesSeen
        #expect(heard.filter { $0 == -0.5 }.count == guest.count)
        let leaked = heard.contains(0.5)
        #expect(!leaked)
        if edit == .duringSetup || edit == .beforeRead {
            let muted = heard.prefix(48_000).allSatisfy { $0 == 0 }
            #expect(muted)
        } else {
            #expect(heard.count == guest.count + 1_600)
        }
        let before = pipeline.stats.tokensReceived
        if let last = heard.lastIndex(of: 0.5) {
            phone.emit(TranscriptToken(
                utteranceID: UUID(), text: "Avi is coming tomorrow", isFinal: true, timestamp: clock.now,
                speechStartSample: 0, speechEndSample: last + 1
            ))
        }
        let start = try #require(heard.firstIndex(of: -0.5))
        phone.emit(TranscriptToken(
            utteranceID: UUID(), text: reply, isFinal: true, timestamp: clock.now,
            speechStartSample: start, speechEndSample: start + guest.count
        ))
        let expected = before + (leaked ? 2 : 1)
        try #require(await eventually { pipeline.stats.tokensReceived >= expected })
        #expect(pipeline.segments.map(\.text) == [reply])
        #expect(!shown.isEmpty && shown.allSatisfy { $0 == reply })
        #expect(alerts.isEmpty)
        #expect(pipeline.keywordHits.isEmpty)
        #expect(pipeline.committedLineCount == 1)
    }

    enum Speech: CaseIterable, Sendable {
        case betweenGuests, duringSetup, longerPreview, lateVoice, longerFinal, guestAfterPreview
    }

    @Test("Only confirmed reader samples are removed from a backup", arguments: Speech.allCases)
    func replayAroundReader(speech: Speech) async throws {
        let clock = TestClock()
        let home = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        phone.reportsSpeechPositions = true
        let (pipeline, audio, _) = makePipeline(
            engines: [.homeServer: home, .whisperKit: phone], now: { clock.now }
        )
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.engine = .homeServer
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        await pipeline.start(settings: settings)
        let id = UUID()
        let earlier = speech == .betweenGuests || speech == .duringSetup
        let start = earlier ? 24_000 : 0
        let reader = [Float](repeating: 0.5, count: 24_000)
        if earlier { audio.push(Array(repeating: -0.25, count: 24_000)) }
        audio.push(reader)
        audio.push(reader)
        try #require(await eventually {
            home.samplesSeen.count == start + 48_000 && pipeline.stats.audioChunksReceived == start / 24_000 + 2 &&
                !pipeline.isReadingVoice
        })
        home.emit(TranscriptToken(
            utteranceID: id, text: "Please come", isFinal: false, timestamp: clock.now,
            speechStartSample: start, speechEndSample: start + 48_000
        ))
        try #require(await eventually { pipeline.stats.tokensReceived == 1 })
        clock.advance(HiddenVoice.longestWait + 0.1)
        pipeline.commitStaleSegments()
        try #require(pipeline.segments.isEmpty)
        let guest = [Float](repeating: -0.5, count: 24_000)
        if !earlier {
            if speech != .lateVoice {
                audio.push(speech == .guestAfterPreview ? guest : reader)
                try #require(await eventually {
                    home.samplesSeen.count == 72_000 && pipeline.stats.audioChunksReceived == 3 && !pipeline.isReadingVoice
                })
            }
            home.emit(TranscriptToken(
                utteranceID: id, text: "Please come tomorrow", isFinal: speech == .longerFinal, timestamp: clock.now,
                speechStartSample: 0, speechEndSample: 72_000
            ))
            try #require(await eventually { pipeline.stats.tokensReceived >= 2 })
            if speech == .lateVoice {
                audio.push(reader)
                try #require(await eventually {
                    home.samplesSeen.count == 72_000 && pipeline.stats.audioChunksReceived == 3 && !pipeline.isReadingVoice
                })
            }
        }
        if speech != .guestAfterPreview {
            audio.push(guest)
            try #require(await eventually { home.samplesSeen.count == 96_000 })
        }
        settings.speakerProfiles[0].hidden = false
        let gate = PrepareGate()
        if speech == .duringSetup {
            phone.prepareGate = gate
        } else {
            pipeline.setSpeakerProfiles(settings.speakerProfiles)
        }
        home.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "gone"))
        if speech == .duringSetup {
            #expect(await eventually { phone.heldPrepares == 1 })
            pipeline.setSpeakerProfiles(settings.speakerProfiles)
            await gate.open()
        }
        try #require(await eventually { pipeline.isCoveringForCloud && pipeline.phase.isListening })
        audio.push(Array(repeating: 0.75, count: 1_600))
        try #require(await eventually { phone.samplesSeen.last == 0.75 })
        let heard = phone.samplesSeen
        let firstGuest = heard.filter { $0 == -0.25 }.count
        let lastGuest = heard.filter { $0 == -0.5 }.count
        let hidden = heard.filter { $0 == 0.5 }.count
        #expect(hidden == 0)
        #expect(firstGuest == start)
        #expect(lastGuest == guest.count)
        if earlier {
            #expect(heard.first == -0.25)
            let muted = heard.dropFirst(start).prefix(48_000).allSatisfy { $0 == 0 }
            #expect(muted)
            phone.emit(TranscriptToken(
                utteranceID: UUID(), text: "Before", isFinal: true, timestamp: clock.now,
                speechStartSample: 0, speechEndSample: start
            ))
        }
        let offset = try #require(heard.firstIndex(of: -0.5))
        #expect(offset == (earlier ? 72_000 : 0))
        phone.emit(TranscriptToken(
            utteranceID: UUID(), text: "After", isFinal: true, timestamp: clock.now,
            speechStartSample: offset, speechEndSample: offset + guest.count
        ))
        try #require(await eventually { pipeline.segments.last?.text == "After" })
        #expect(pipeline.segments.map(\.text) == (earlier ? ["Before", "After"] : ["After"]))
    }

    @Test("Turning hiding off after delivery keeps a late reader result private and the next guest visible",
          arguments: [false, true])
    func disableAfterReplayDelivery(fullWindow: Bool) async throws {
        let clock = TestClock()
        let home = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        phone.reportsSpeechPositions = true
        let (pipeline, audio, _) = makePipeline(
            engines: [.homeServer: home, .whisperKit: phone], now: { clock.now }
        )
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.engine = .homeServer
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        settings.keywordAlerts = [KeywordAlert(phrase: "Tomorrow")]
        var shown: [String] = []
        var alerts: [String] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            shown.append(contentsOf: pipeline?.segments.map(\.text) ?? [])
        }
        pipeline.onKeywordHits = { _, line in alerts.append(line.text) }
        await pipeline.start(settings: settings)
        home.emit(TranscriptToken(
            utteranceID: UUID(), text: "Tomorrow", isFinal: false, timestamp: clock.now,
            speechStartSample: 0, speechEndSample: 48_000
        ))
        try #require(await eventually { pipeline.stats.tokensReceived == 1 })
        for _ in 0..<2 { audio.push(Array(repeating: 0.5, count: 24_000)) }
        try #require(await eventually { pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == 2 })
        clock.advance(HiddenVoice.longestWait + 0.1)
        pipeline.commitStaleSegments()
        try #require(shown.isEmpty && alerts.isEmpty)
        audio.push(Array(repeating: -0.5, count: 24_000))
        let replaySize = fullWindow ? Int(CaptionPipeline.replayMaxSeconds * 16_000) : 72_000
        for _ in 0..<((replaySize - 72_000) / 1_600) { audio.push(Array(repeating: 0, count: 1_600)) }
        try #require(await eventually { home.samplesSeen.count == replaySize })
        home.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "gone"))
        try #require(await eventually { pipeline.isCoveringForCloud && phone.samplesSeen.count == replaySize })
        let delivered = phone.samplesSeen.elementsEqual(home.samplesSeen)
        try #require(delivered)
        if fullWindow {
            audio.push(Array(repeating: -0.5, count: 1_600))
            try #require(await eventually { phone.samplesSeen.count == replaySize + 1_600 })
        }
        settings.speakerProfiles[0].hidden = false
        pipeline.setSpeakerProfiles(settings.speakerProfiles)
        let before = pipeline.stats.tokensReceived
        phone.emit(TranscriptToken(
            utteranceID: UUID(), text: "Tomorrow at noon", isFinal: true, timestamp: clock.now,
            speechStartSample: 0, speechEndSample: 48_000
        ))
        let guest = UUID()
        let reply = "See you there"
        phone.emit(TranscriptToken(
            utteranceID: guest, text: reply, isFinal: true, timestamp: clock.now,
            speechStartSample: 48_000, speechEndSample: 72_000
        ))
        try #require(await eventually { pipeline.stats.tokensReceived >= before + 2 })
        #expect(pipeline.segments.map(\.id) == [guest])
        #expect(!shown.isEmpty && shown.allSatisfy { $0 == reply })
        #expect(alerts.isEmpty)
        #expect(pipeline.keywordHits.isEmpty)
        #expect(pipeline.committedLineCount == 1)
    }

    @Test("A guest can repeat a private sentence cut off by the connection loss")
    func repeatAfterCutOff() async throws {
        let clock = TestClock()
        let home = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        let (pipeline, audio, _) = makePipeline(
            engines: [.homeServer: home, .whisperKit: phone], now: { clock.now }
        )
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.engine = .homeServer
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        await pipeline.start(settings: settings)
        let id = UUID()
        let words = "Lunch is ready"
        home.emit(TranscriptToken(
            utteranceID: id, text: words, isFinal: false, timestamp: clock.now,
            speechStartSample: 0, speechEndSample: 48_000
        ))
        try #require(await eventually { pipeline.stats.tokensReceived == 1 })
        for _ in 0..<2 { audio.push(Array(repeating: 0.5, count: 24_000)) }
        try #require(await eventually { pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == 2 })
        clock.advance(HiddenVoice.longestWait + 0.1)
        pipeline.commitStaleSegments()
        settings.speakerProfiles[0].hidden = false
        pipeline.setSpeakerProfiles(settings.speakerProfiles)
        audio.push(Array(repeating: -0.5, count: 24_000))
        try #require(await eventually { home.samplesSeen.count == 72_000 })
        home.emit(TranscriptToken(
            utteranceID: id, text: words, isFinal: true, timestamp: clock.now, isCutOff: true
        ))
        try #require(await eventually { pipeline.stats.tokensReceived >= 2 })
        try #require(pipeline.segments.isEmpty)
        home.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "gone"))
        try #require(await eventually { pipeline.isCoveringForCloud && phone.samplesSeen.count == 24_000 })
        let guest = UUID()
        let before = pipeline.stats.tokensReceived
        phone.emit(TranscriptToken(
            utteranceID: guest, text: words, isFinal: true, timestamp: clock.now,
            speechStartSample: 0, speechEndSample: 24_000
        ))
        try #require(await eventually { pipeline.stats.tokensReceived > before })
        #expect(pipeline.segments.map(\.id) == [guest])
        #expect(pipeline.segments.map(\.text) == [words])
    }
}
