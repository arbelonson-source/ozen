import Foundation
import Testing
import OzenKit
import OzenPlatform

private let werEnvironment = ProcessInfo.processInfo.environment

private func uptime() -> Double { ProcessInfo.processInfo.systemUptime }

private final class ClipLog: @unchecked Sendable {
    struct Final: Codable {
        let at: Double
        let text: String
        let start: Int?
        let end: Int?
    }

    struct State {
        var position = 0
        var tokens = 0
        var partials = 0
        var finals: [Final] = []
        var openLines: Set<UUID> = []
        var speechEndedAt: Double?
    }

    private let lock = NSLock()
    private var state = State()

    func update(_ change: (inout State) -> Void) { lock.withLock { change(&state) } }
    var current: State { lock.withLock { state } }
}

private final class RecordingEngine: TranscriptionEngine, @unchecked Sendable {
    let inner: WhisperKitEngine
    private let lock = NSLock()
    private var log = ClipLog()
    private var forwardedProgress: (@Sendable (Int, Int) -> Void)?

    init(_ inner: WhisperKitEngine) { self.inner = inner }

    var kind: TranscriptionEngineKind { inner.kind }
    var reportsDecodeProgress: Bool { inner.reportsDecodeProgress }

    func record(into log: ClipLog) { lock.withLock { self.log = log } }

    func prepare(languageCode: String, progress: @escaping @Sendable (EnginePreparationProgress) -> Void) async -> EngineAvailability {
        await inner.prepare(languageCode: languageCode, progress: progress)
    }

    func stream(languageCode: String, audio: AsyncStream<[Float]>) -> AsyncThrowingStream<TranscriptToken, Error> {
        let source = inner.stream(languageCode: languageCode, audio: audio)
        let log = lock.withLock { self.log }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await token in source {
                        log.update { state in
                            state.tokens += 1
                            if token.isFinal {
                                state.finals.append(.init(at: uptime(), text: token.text, start: token.speechStartSample, end: token.speechEndSample))
                                state.openLines.remove(token.utteranceID)
                            } else {
                                state.partials += 1
                                state.openLines.insert(token.utteranceID)
                            }
                        }
                        continuation.yield(token)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func setDecodeProgress(_ report: (@Sendable (_ position: Int, _ tokens: Int) -> Void)?) async {
        let log = lock.withLock {
            forwardedProgress = report
            return self.log
        }
        await inner.setDecodeProgress { position, tokens in
            log.update { $0.position = position }
            report?(position, tokens)
        }
    }

    func pendingDownloadMegabytes() async -> Int? { await inner.pendingDownloadMegabytes() }
    func pendingInstallMegabytes() async -> Int? { await inner.pendingInstallMegabytes() }
    func setCellularDownloadAllowed(_ allowed: Bool) async { await inner.setCellularDownloadAllowed(allowed) }
    func cancelDownload() async { await inner.cancelDownload() }
    func setVocabulary(_ terms: [String]) async { await inner.setVocabulary(terms) }
    func diagnosticsSummary() async -> String? { await inner.diagnosticsSummary() }
    func livePassMeasurement() async -> LivePassMeasurement? { await inner.livePassMeasurement() }
    func fitPassMeasurement() async -> LivePassMeasurement? { await inner.fitPassMeasurement() }
    func lowPowerFitPassMeasurement() async -> LivePassMeasurement? { await inner.lowPowerFitPassMeasurement() }
}

@MainActor
private final class ClipMicrophone: AudioCapturing {
    var availableInputs = [AudioInputDescriptor(uid: "clip", portName: "Clip", portType: .builtInMic)]
    var selectedInputUID: String? = "clip"
    var inputLevel: Float = 0
    var onInputsChanged: (@MainActor () -> Void)?
    var onCaptureLost: (@MainActor () -> Void)?
    private var feeder: Task<Void, Never>?
    private let samples: [Float]
    private let log: ClipLog

    init(samples: [Float], log: ClipLog) {
        self.samples = samples
        self.log = log
    }

    func requestPermission() async -> AudioPermission { .granted }
    func prepareSession(preferredInputUID: String?) async throws {}
    func selectInput(uid: String) throws {}
    func refreshInputs() {}

    func startCapture() throws -> AsyncStream<[Float]> {
        let (stream, continuation) = AsyncStream.makeStream(of: [Float].self)
        let samples = samples
        let log = log
        feeder = Task.detached(priority: .userInitiated) {
            let clock = ContinuousClock()
            var due = clock.now
            var start = 0
            while !Task.isCancelled {
                var chunk = [Float](repeating: 0, count: 1_600)
                if start < samples.count {
                    let end = min(start + chunk.count, samples.count)
                    chunk.replaceSubrange(0..<(end - start), with: samples[start..<end])
                } else {
                    log.update { if $0.speechEndedAt == nil { $0.speechEndedAt = uptime() } }
                }
                continuation.yield(chunk)
                start += chunk.count
                due += .milliseconds(100)
                try? await clock.sleep(until: due)
            }
            continuation.finish()
        }
        return stream
    }

    func stopCapture() { feeder?.cancel() }
}

private struct ClipReference: Decodable {
    let file: String
}

private struct ClipReport: Encodable {
    let variant: String
    let file: String
    let text: String
    let lines: [String]
    let secondsAfterSpeech: Double?
    let finals: [ClipLog.Final]
    let partials: Int
    let timedOut: Bool
    let wallSeconds: Double
    let diagnostics: String?
}

@Suite("Words wrong through the app's own caption pipeline", .enabled(if: werEnvironment["OZEN_WER_CLIPS"] != nil))
@MainActor
struct WerBaselineTests {
    @Test("every clip is fed in real time to the pipeline and the finished lines are written for wer.py")
    func everyClip() async throws {
        let clips = URL(fileURLWithPath: try #require(werEnvironment["OZEN_WER_CLIPS"]))
        let output = URL(fileURLWithPath: try #require(werEnvironment["OZEN_WER_OUT"]))
        let models = URL(fileURLWithPath: try #require(werEnvironment["OZEN_WER_MODELS"]))
        let variants = (werEnvironment["OZEN_WER_VARIANTS"] ?? WhisperModelCatalog.recommendedVariant)
            .split(separator: ",").map(String.init)
        let first = werEnvironment["OZEN_WER_FIRST"].flatMap(Int.init) ?? 0
        let count = werEnvironment["OZEN_WER_COUNT"].flatMap(Int.init) ?? Int.max
        let budget = (werEnvironment["OZEN_WER_BUDGET_MINUTES"].flatMap(Double.init) ?? 40) * 60
        let started = uptime()
        let references = try String(contentsOf: clips.appendingPathComponent("refs.jsonl"), encoding: .utf8)
            .split(separator: "\n")
            .map { try JSONDecoder().decode(ClipReference.self, from: Data($0.utf8)) }
        let chosen = references.dropFirst(first).prefix(count)
        let embedder: any SpeakerEmbedding = CAMPlusPlusSpeakerEmbedder() ?? MFCCSpeakerEmbedder()
        var written = 0

        for variant in variants {
            if uptime() - started > budget {
                print("OZENWER out of time before preparing \(variant)")
                break
            }
            let folder = output.appendingPathComponent(variant, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let engine = RecordingEngine(WhisperKitEngine(modelVariant: variant, store: WhisperModelStore(downloadBase: models)))
            let loadStarted = uptime()
            let ready = await engine.prepare(languageCode: "he") { _ in }
            try #require(ready == .available, "\(variant): \(ready)")
            print("OZENWER ready \(variant) after \(Int(uptime() - loadStarted)) s")

            for reference in chosen {
                if uptime() - started > budget {
                    print("OZENWER out of time before \(variant) \(reference.file)")
                    break
                }
                let report = try await caption(reference.file, in: clips, variant: variant, engine: engine, embedder: embedder)
                let name = (reference.file as NSString).deletingPathExtension + ".json"
                try JSONEncoder().encode(report).write(to: folder.appendingPathComponent(name))
                written += 1
                print("OZENWER \(variant) \(report.file) after=\(report.secondsAfterSpeech ?? -1) wall=\(Int(report.wallSeconds)) timedOut=\(report.timedOut) text=\(report.text)")
            }
        }
        #expect(written > 0)
    }

    private func caption(_ file: String, in clips: URL, variant: String, engine: RecordingEngine, embedder: any SpeakerEmbedding) async throws -> ClipReport {
        let samples = try #require(AudioFileSamples.load(clips.appendingPathComponent(file)))
        let log = ClipLog()
        engine.record(into: log)
        let microphone = ClipMicrophone(samples: samples, log: log)
        let pipeline = CaptionPipeline(audio: microphone, engineFactory: { _ in engine }, embedder: embedder)
        var settings = AppSettings.default
        settings.engine = .whisperKit
        settings.languageCode = "he"
        settings.whisperModelVariant = variant
        let started = uptime()
        defer { pipeline.stop() }
        await pipeline.start(settings: settings)
        try #require(pipeline.phase.isListening, "\(pipeline.phase)")

        var timedOut = false
        while true {
            try await Task.sleep(for: .milliseconds(200))
            let state = log.current
            if state.position >= samples.count + 16_000, state.openLines.isEmpty { break }
            if uptime() - started > 420 || !pipeline.phase.isListening {
                timedOut = true
                break
            }
        }
        try await Task.sleep(for: .seconds(1))
        let state = log.current
        let lines = pipeline.segments.map(\.text)
        pipeline.stop()
        let delay: Double? = if let last = state.finals.last, let ended = state.speechEndedAt { last.at - ended } else { nil }
        return ClipReport(
            variant: variant,
            file: file,
            text: lines.joined(separator: " "),
            lines: lines,
            secondsAfterSpeech: delay,
            finals: state.finals,
            partials: state.partials,
            timedOut: timedOut,
            wallSeconds: uptime() - started,
            diagnostics: await engine.diagnosticsSummary()
        )
    }
}
