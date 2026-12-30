import Foundation
import Testing
@testable import OzenKit

@MainActor
@Suite("Speaker settings changed while captions are starting")
struct HiddenVoiceSettingsTests {
    private let reader = SpeakerProfile(name: "Reader", embedding: [1, 0, 0])

    private func settings(hidden: Bool) -> AppSettings {
        var value = AppSettings.default
        value.speakerProfiles = [reader]
        value.speakerProfiles[0].hidden = hidden
        return value
    }

    private func hearReader(_ pipeline: CaptionPipeline, _ audio: FakeAudioCapturer) async throws {
        try #require(pipeline.phase == .listening)
        let before = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount }
        let window = [Float](repeating: 0.5, count: 24_000)
        audio.push(window)
        audio.push(window)
        try #require(await eventually {
            pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + 2
        })
    }

    private func checkNewWords(_ pipeline: CaptionPipeline, hidden: Bool) {
        let words = "Please leave the package at the gate"
        var shown: [String] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            shown.append(contentsOf: pipeline?.segments.map(\.text) ?? [])
        }
        pipeline.handle(token: token(UUID(), words, final: true))
        pipeline.commitStaleSegments(now: 1_010)
        #expect(pipeline.segments.map(\.text) == (hidden ? [] : [words]))
        #expect(shown.contains(words) == !hidden)
    }

    @Test("A restart waiting for the previous model load uses the latest switch", arguments: [true, false])
    func waitingRestartKeepsEdit(hidden: Bool) async throws {
        let model = FakeEngine()
        let gate = PrepareGate()
        model.prepareGate = gate
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: model])
        defer { pipeline.stop() }
        let original = settings(hidden: !hidden)
        let first = Task { await pipeline.start(settings: original) }
        #expect(await eventually { model.heldPrepares == 1 })
        pipeline.stop()
        let second = Task { await pipeline.start(settings: original) }
        #expect(await eventually { pipeline.preparationWaiters.count == 1 })
        let edited = settings(hidden: hidden).speakerProfiles
        pipeline.setSpeakerProfiles(edited)
        await gate.open()
        await first.value
        await second.value
        #expect(pipeline.activeSettings?.speakerProfiles == edited)
        try await hearReader(pipeline, audio)
        checkNewWords(pipeline, hidden: hidden)
    }

    @Test("The built-in recognizer keeps a switch turned on during its availability check")
    func builtInProbeKeepsEdit() async throws {
        let model = FakeEngine()
        model.pendingDownload = 626
        let builtIn = FakeEngine(kind: .appleSpeech)
        let gate = PrepareGate()
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { $0.engine == .appleSpeech ? builtIn : model },
            embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled,
            network: FakeNetworkMonitor(.cellular), now: { 1_000 }
        )
        defer { pipeline.stop() }
        let original = settings(hidden: false)
        await pipeline.start(settings: original)
        try #require(pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)
        builtIn.prepareGate = gate
        let start = Task { await pipeline.captionWithBuiltInWhileWaiting(settings: original) }
        #expect(await eventually { builtIn.heldPrepares == 1 })
        let edited = settings(hidden: true).speakerProfiles
        pipeline.setSpeakerProfiles(edited)
        await gate.open()
        await start.value
        #expect(pipeline.activeEngineKind == .appleSpeech)
        #expect(pipeline.activeSettings?.speakerProfiles == edited)
        try await hearReader(pipeline, audio)
        checkNewWords(pipeline, hidden: true)
    }

    @Test("Renaming a guest preserves reader audio heard before the first untimed words")
    func renamePreservesReaderEvidence() async throws {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        var initial = settings(hidden: true)
        initial.speakerProfiles.append(SpeakerProfile(name: "Guest", embedding: [0, 1, 0]))
        await pipeline.start(settings: initial)
        try await hearReader(pipeline, audio)
        initial.speakerProfiles[1].name = "Visitor"
        pipeline.setSpeakerProfiles(initial.speakerProfiles)
        checkNewWords(pipeline, hidden: true)
    }
}
