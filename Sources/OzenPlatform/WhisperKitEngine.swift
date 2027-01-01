import Foundation
import CoreML
// WhisperKit itself isn't audited/marked Sendable upstream, so under Swift
// 6's strict concurrency checking, constructing and storing it inside this
// actor is flagged even though it's actually used safely (never shared
// outside this actor). `@preconcurrency` is the standard, documented way
// to consume a dependency that hasn't done its own Sendable audit yet,
// rather than turning off strict concurrency for this file entirely.
@preconcurrency import WhisperKit
import OzenKit

/// Wraps Argmax's WhisperKit (open-source, on-device Whisper via CoreML)
/// for Hebrew-primary live transcription.
///
/// Shape of the streaming loop, and why: Whisper isn't a streaming model —
/// every pass re-decodes a whole (padded-to-30 s) window. So "live" here
/// means re-running the model on the current utterance's audio every
/// ~0.6 s of new speech and showing the latest hypothesis, then running
/// one last, more careful pass when a pause ends the utterance. Audio
/// intake and inference are separate loops on purpose: intake just
/// appends to a buffer and can never fall behind, while inference always
/// works on the *latest* audio — if a pass takes longer than 0.6 s the
/// next one simply covers more audio, instead of a queue of stale passes
/// building up and the captions drifting further and further behind.
public actor WhisperKitEngine: TranscriptionEngine {
    public nonisolated let kind: TranscriptionEngineKind = .whisperKit

    private let modelVariant: String
    private let filter: WhisperResultFilter
    private let store: WhisperModelStore
    private let previewDemand: PreviewDemandBox?
    private let backgroundState: AppBackgroundState
    private var pipe: WhisperKit?
    /// Where the loaded model runs, and what decides it.
    ///
    /// The iOS 27 release notes (Core AI, issues 174796039 and 179282606)
    /// say the system now restricts background access to the Neural Engine,
    /// like it does the GPU, and that it requires the
    /// `com.apple.developer.background-tasks.continued-processing.inference`
    /// entitlement. They do not say what a background Core ML load or pass
    /// without it does (an error, a quiet fall back, an ended app), nor
    /// state a workaround; running on the processor while in the background
    /// is Ozen's own choice, as the one way sure not to depend on that.
    /// Ozen doesn't take the entitlement: the app's provisioning profile
    /// and capabilities would have to change, and people re-sign the
    /// published IPA with free Apple IDs, which probably can't sign it
    /// (not confirmed). The GPU is no way out either: a background app
    /// gets it only in a continued-processing task with an entitlement of
    /// its own.
    ///
    /// So with the phone locked on iOS 27 the model runs on the processor:
    /// slower, but captions and alert words keep coming. Locking moves it
    /// before the next pass (`settlePlacement`), as Neural Engine work may
    /// fail from then on; coming back moves it only after the app has
    /// stayed on screen a while (`InferencePlacementPlan.foregroundSettleSeconds`),
    /// since every move loads the model again and a glance at the phone
    /// shouldn't cost two.
    private var loadedPlacement: InferencePlacement = .neuralEngine
    private var placementPlan = InferencePlacementPlan(osMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
    private var placementMoves = 0
    private var vocabulary: [String] = []
    private var cellularDownloadAllowed = true
    /// Token ids for the current vocabulary prompt, recomputed only when
    /// the list changes (encoding is cheap but runs every pass otherwise).
    private var promptCache: (terms: [String], tokens: [Int])?
    /// Rebuilt with the vocabulary; catches the prompt coming back as a
    /// caption on a quiet window.
    private var echoDetector: PromptEchoDetector?
    private var decodeProgress: (@Sendable (Int, Int) -> Void)?

    public nonisolated var reportsDecodeProgress: Bool { true }
    public nonisolated var reportsSpeechPositions: Bool { true }
    public nonisolated var intakeSamples: Int? { yieldedFinals.intake.samples }
    public nonisolated var hasUndecodedSpeech: Bool { yieldedFinals.intake.isWaiting }
    private nonisolated let yieldedFinals = YieldedFinals()
    public nonisolated var finalsYielded: Int { yieldedFinals.count }

    public func setDecodeProgress(_ report: (@Sendable (_ position: Int, _ tokens: Int) -> Void)?) async {
        decodeProgress = report
    }

    // How often the live preview re-runs is decided per pass by
    // `InferenceCadence` (0.6 s on a cool phone, slower when hot, in Low
    // Power Mode, or when the last pass was itself slow).
    /// A gap this long with no speech ends the current utterance.
    ///
    /// It was 1.0 s. People answering each other leave shorter gaps than
    /// that, so a whole exchange ran into one line: 764 turns of Hebrew
    /// broadcast conversation became 139 lines, several voices in each,
    /// and 10.0% of the words came out wrong against 8.4% with every turn
    /// on its own. At 0.7 s it was 365 lines and 8.9%, and 51.6 min of
    /// lectures stayed where they were (13.6% -> 13.3%, 326 lines for 368
    /// sentences). Shorter still started cutting sentences in half: at
    /// 0.5 s the lectures got worse (14.2%, 494 lines).
    private let pauseSeconds = 0.7
    /// Audio kept after the last detected speech when finalizing, so a
    /// trailing soft consonant isn't clipped.
    private let trailingPadSeconds = 0.3
    /// Audio kept while waiting in silence, so the first syllable of the
    /// next sentence is already in the buffer when speech is detected.
    private let leadingKeepSeconds = 0.5
    private let quietVoiceMostSeconds = 3.0
    /// Whisper's window is 30 s; finalize before that so the model never
    /// sees a truncated utterance. Sooner when the line's words would not
    /// fit after the names (`WhisperKitDecodeRoom`).
    private let maxUtteranceSeconds = 28.0
    /// How far back from the end a line that ran too long looks for a
    /// quiet moment to be cut at (`UtteranceCut`), and the stretch it
    /// measures at a time.
    private let longCutLookBackSeconds = 2.0
    private let longCutFrameSeconds = 0.05
    /// The most finished sentences left waiting for a final pass of their
    /// own. A pass slower than the pause used to find the next sentence
    /// already started, and the pause was never seen: two sentences, often
    /// two people, came out as one line. The intake remembers each pause
    /// now and every sentence gets its own line; but a phone slower than
    /// the talking would then fall further behind with every sentence, so
    /// past this many waiting they all share the next line. Replayed on 368
    /// sentences of Hebrew lectures: with 1 s live and 1.5 s final passes
    /// it was 238 lines and with 2 s / 3 s 155, against 356 with an instant
    /// model; remembering the pauses gives 356 up to 3 s / 4.5 s passes,
    /// where this never comes into play. With 8 s / 12 s passes it keeps
    /// 269 lines (125 before) and the longest wait for a line at 43 s,
    /// where remembering every pause without it let the wait grow to 139 s.
    /// One waiting already merged lines at 4.5 s passes; three or four kept
    /// 9-23 more lines but let the wait reach 52-67 s.
    private let mostLinesWaiting = 2
    private let sampleRate = 16_000.0

    public init(
        modelVariant: String = WhisperModelCatalog.defaultVariant,
        filter: WhisperResultFilter = WhisperResultFilter(),
        store: WhisperModelStore = WhisperModelStore(),
        previewDemand: PreviewDemandBox? = nil,
        backgroundState: AppBackgroundState = .shared
    ) {
        self.modelVariant = modelVariant
        self.filter = filter
        self.store = store
        self.previewDemand = previewDemand
        self.backgroundState = backgroundState
    }

    // MARK: - TranscriptionEngine

    public func setCellularDownloadAllowed(_ allowed: Bool) async {
        cellularDownloadAllowed = allowed
    }

    public func cancelDownload() async {
        await store.withdrawDownload(variant: modelVariant, owner: ObjectIdentifier(self))
    }

    public func setVocabulary(_ terms: [String]) async {
        vocabulary = terms
        let detector = PromptEchoDetector(terms: terms)
        echoDetector = detector.isEmpty ? nil : detector
    }

    /// What is left to download when the model isn't fully on the phone
    /// yet. The hub keeps every file a cut-off download finished and skips
    /// those next time, so what's already on disk is subtracted (never
    /// below 1, which would read as "size unknown"). 0 means a model the
    /// catalog doesn't know the size of.
    public func pendingDownloadMegabytes() async -> Int? {
        if pipe != nil { return nil }
        guard store.installedFolder(for: modelVariant) == nil else { return nil }
        guard let option = WhisperModelCatalog.option(for: modelVariant) else { return 0 }
        return option.remainingDownloadMegabytes(onDiskBytes: store.sizeOnDisk(of: modelVariant))
    }

    public func pendingInstallMegabytes() async -> Int? {
        guard let download = await pendingDownloadMegabytes() else { return nil }
        guard let option = WhisperModelCatalog.option(for: modelVariant) else { return download }
        return download + (option.installMegabytes - option.sizeMB)
    }

    /// A full disk, with how much room to free when that can be worked out.
    private static func outOfSpace(variant: String, error: any Error) -> EngineAvailability {
        let option = WhisperModelCatalog.option(for: variant)
        let size = option?.sizeMB
        let onDisk = WhisperModelStore().sizeOnDisk(of: variant)
        let missing = option.flatMap { StorageSpaceGate.shortfallMegabytes(downloadMegabytes: $0.remainingInstallMegabytes(onDiskBytes: onDisk), availableBytes: DeviceStorage.availableBytes()) }
        return .unavailable(EngineUnavailability(
            kind: .notEnoughStorage,
            detail: "\(variant): disk full: \(error)",
            downloadMegabytes: size,
            missingMegabytes: missing
        ))
    }

    public func prepare(
        languageCode: String,
        progress: @escaping @Sendable (EnginePreparationProgress) -> Void
    ) async -> EngineAvailability {
        if pipe != nil { return .available }

        let variant = modelVariant
        let allowCellular = cellularDownloadAllowed
        // Taken with the permission: a repair download starts after a load,
        // and a switch-off in between must still count against it.
        let mark = store.cellularPolicy.mark
        let owner = ObjectIdentifier(self)
        let downloadAndReport: @Sendable () async throws -> URL = { [store] in
            progress(EnginePreparationProgress(stage: .downloadingModel, fraction: 0, detail: variant))
            return try await store.download(
                variant: variant,
                allowCellular: allowCellular,
                since: mark,
                owner: owner,
                checking: { progress(EnginePreparationProgress(stage: .checkingModel, detail: variant)) }
            ) { fraction in
                progress(EnginePreparationProgress(stage: .downloadingModel, fraction: fraction, detail: variant))
            }
        }

        var folder: URL
        var fetchedThisTime = false
        if let installed = store.installedFolder(for: modelVariant) {
            folder = installed
        } else {
            do {
                folder = try await downloadAndReport()
                try Task.checkCancellation()
                fetchedThisTime = true
            } catch {
                if StorageSpaceGate.isOutOfSpace(error) {
                    return Self.outOfSpace(variant: modelVariant, error: error)
                }
                return .unavailable(EngineUnavailability(kind: .modelDownloadFailed, detail: "\(modelVariant): \(error)", connectionLost: ConnectionCutOff.isCutOff(error)))
            }
        }

        let firstTime = !store.hasLoadedBefore(variant: variant)
        var placement = wantedPlacement()
        var removedDamaged = false
        progress(EnginePreparationProgress(stage: .loadingModel, detail: modelVariant, isFirstTime: firstTime))
        // iOS ends an app that goes over its memory limit without a word,
        // and the next launch would load the same model again. The note
        // is only cleared once this run lived through the load and the
        // warm-up pass, so the next launch can tell (`ModelLoadCrash`).
        // Only a load on screen counts: iOS also ends apps in the
        // background to make room for others, and the phone locked during
        // the load sets the note aside (`AppBackgroundState`). A load after
        // a failed move to the processor with the phone locked must not
        // hold back captions at the next launch.
        let loadingMarker = store.loadingMarker
        var loadingNote = beginLoadingNote(variant)
        defer { loadingMarker.settle(loadingNote) }
        do {
            let loaded: WhisperKit
            do {
                loaded = try await load(folder: folder, placement: placement)
            } catch {
                // A first load can take minutes, and Neural Engine work
                // fails once the phone is locked on iOS 27: the processor
                // gets the next try before the files are suspected.
                if let moved = InferencePlacementPlan.retry(afterFailedLoadOn: placement, wantedNow: wantedPlacement()),
                   let retried = try? await load(folder: folder, placement: moved) {
                    placement = moved
                    loaded = retried
                } else {
                    // Any folder that fails to load is checked against the
                    // published files once (a good result is remembered):
                    // damaged means removed and fetched again under the usual
                    // Wi-Fi rule. A folder no download ever vouched for is also
                    // asked for whatever is missing and tried once more.
                    guard let plan = LoadFailurePlan.after(loadFailureOf: store.state(of: variant), fetchedThisTime: fetchedThisTime) else { throw error }
                    if plan.checksFiles {
                        let stillAllowed = allowCellular && !store.cellularPolicy.isRevoked(since: mark)
                        removedDamaged = await store.removeIfDamaged(variant: variant, allowCellular: stillAllowed)
                    }
                    guard removedDamaged || plan.refetchesWhenIntact else { throw error }
                    loadingMarker.settle(loadingNote)
                    do {
                        folder = try await downloadAndReport()
                        try Task.checkCancellation()
                    } catch let downloadError {
                        if StorageSpaceGate.isOutOfSpace(downloadError) {
                            return Self.outOfSpace(variant: variant, error: downloadError)
                        }
                        return .unavailable(EngineUnavailability(
                            kind: .modelDownloadFailed,
                            detail: "\(variant): load failed (\(error)); repair download failed: \(downloadError)",
                            modelWasRemoved: removedDamaged,
                            connectionLost: ConnectionCutOff.isCutOff(downloadError)
                        ))
                    }
                    progress(EnginePreparationProgress(stage: .loadingModel, detail: variant, isFirstTime: firstTime))
                    loadingNote = beginLoadingNote(variant)
                    placement = wantedPlacement()
                    loaded = try await load(folder: folder, placement: placement)
                }
            }
            store.markComplete(variant: variant)
            store.markLoaded(variant: variant)

            // One throwaway pass over a second of silence: CoreML pays its
            // first-run specialization cost here rather than on the first
            // real sentence somebody says. On the processor there is no
            // such cost, and a pass there takes seconds.
            if placement == .neuralEngine {
                progress(EnginePreparationProgress(stage: .warmingUp, detail: modelVariant, isFirstTime: firstTime))
                let warmup: [TranscriptionResult]? = try? await loaded.transcribe(
                    audioArray: [Float](repeating: 0, count: Int(sampleRate)),
                    decodeOptions: liveOptions(languageCode: languageCode)
                )
                _ = warmup
            }

            loadedPlacement = placement
            pipe = loaded
            return .available
        } catch {
            // Compiling the model for this phone's chip on first load
            // writes a cache; a full disk there is not a broken model.
            if StorageSpaceGate.isOutOfSpace(error) {
                return Self.outOfSpace(variant: modelVariant, error: error)
            }
            // The tokenizer is fetched from the internet on the very first
            // load. Offline at that moment is a connection problem, and
            // saying "model broken" would send the user the wrong way.
            if !store.hasCachedTokenizer(for: modelVariant) {
                return .unavailable(EngineUnavailability(
                    kind: .modelDownloadFailed,
                    detail: "\(modelVariant): first load needs the internet once to fetch the tokenizer: \(error)",
                    connectionLost: ConnectionCutOff.isCutOff(error)
                ))
            }
            return .unavailable(.modelLoadFailed, "\(modelVariant): \(error)")
        }
    }

    private func beginLoadingNote(_ variant: String) -> ModelLoadingMarker.Note? {
        let marker = store.loadingMarker
        let note = marker.begin(variant, inBackground: backgroundState.isInBackground)
        guard backgroundState.isInBackground else { return note }
        marker.settle(note)
        return nil
    }

    private func load(folder: URL, placement: InferencePlacement) async throws -> WhisperKit {
        let config = WhisperKitConfig(
            modelFolder: folder.path,
            tokenizerFolder: store.tokenizerBase,
            computeOptions: Self.computeOptions(for: placement),
            verbose: false,
            logLevel: .none,
            prewarm: placement == .neuralEngine,
            load: true,
            download: false
        )
        return try await WhisperKit(config)
    }

    /// Captions keep running with the phone locked or in a pocket (that's
    /// when the doorbell notification matters), and iOS doesn't let a
    /// background app submit GPU work. WhisperKit puts the mel spectrogram
    /// on the GPU by default; it's a small calculation, so it runs on the
    /// CPU and nothing in a pass needs the GPU. The encoder and decoder go
    /// on the Neural Engine, except where iOS keeps a background app off
    /// it (`InferencePlacementPlan`).
    private static func computeOptions(for placement: InferencePlacement) -> ModelComputeOptions {
        switch placement {
        case .neuralEngine:
            ModelComputeOptions(melCompute: .cpuOnly)
        case .cpuOnly:
            ModelComputeOptions(melCompute: .cpuOnly, audioEncoderCompute: .cpuOnly, textDecoderCompute: .cpuOnly)
        }
    }

    private func wantedPlacement() -> InferencePlacement {
        placementPlan.wanted(
            inBackground: backgroundState.isInBackground,
            at: ProcessInfo.processInfo.systemUptime,
            onScreenSince: backgroundState.onScreenSince
        )
    }

    /// Loads the model again where it should run now, before a pass. The
    /// old copy goes first: Neural Engine memory counts against the app
    /// from iOS 27, and two copies of a large model could get it ended in
    /// the background. A load that fails leaves no model, so the stream
    /// ends and the pipeline's recovery prepares a fresh one.
    private func settlePlacement(of pipe: WhisperKit) async throws -> WhisperKit {
        let wanted = wantedPlacement()
        guard wanted != loadedPlacement else { return pipe }
        await pipe.unloadModels()
        pipe.modelCompute = Self.computeOptions(for: wanted)
        do {
            if wanted == .neuralEngine { try await pipe.prewarmModels() }
            try await pipe.loadModels()
        } catch {
            self.pipe = nil
            throw error
        }
        loadedPlacement = wanted
        placementMoves += 1
        return pipe
    }

    public nonisolated func stream(
        languageCode: String,
        audio: AsyncStream<[Float]>
    ) -> AsyncThrowingStream<TranscriptToken, Error> {
        let finals = yieldedFinals.begin()
        return AsyncThrowingStream { continuation in
            let task = Task {
                await self.beginStreaming()
                do {
                    try await self.runStreaming(languageCode: languageCode, audio: audio, continuation: continuation, finals: finals)
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
                await self.endStreaming()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Whether a stream is using `pipe`, and the streams waiting for it.
    ///
    /// WhisperKit keeps decoder state on the instance, so two passes must
    /// never run on it at once. Without this they could: the pipeline
    /// cancels a stream on pause, restart or recovery without waiting for it
    /// to end, a cancelled stream can still be inside `transcribe` (a pass
    /// doesn't stop part way), and an actor lets the next stream in while
    /// that call is suspended. The next stream now waits, at most one pass.
    /// How the passes have gone since the engine was made, for the journal.
    private var tally = PassTally()
    private var cpuTally = PassTally()
    private var fitTally = PassTally()
    private var lowPowerFitTally = PassTally()

    public func diagnosticsSummary() async -> String? {
        let locked = InferencePlacementPlan.processorSummary(cpuTally, moves: placementMoves, loaded: loadedPlacement).map { " | \($0)" } ?? ""
        return "\(modelVariant): \(tally.summary)\(locked)"
    }

    public func livePassMeasurement() async -> LivePassMeasurement? {
        guard let average = tally.averageLiveSeconds else { return nil }
        return LivePassMeasurement(variant: modelVariant, averageSeconds: average, passes: tally.livePasses)
    }

    public func fitPassMeasurement() async -> LivePassMeasurement? {
        guard let average = fitTally.averageLiveSeconds else { return nil }
        return LivePassMeasurement(variant: modelVariant, averageSeconds: average, passes: fitTally.livePasses, fitEligible: true)
    }

    public func lowPowerFitPassMeasurement() async -> LivePassMeasurement? {
        guard let average = lowPowerFitTally.averageLiveSeconds else { return nil }
        return LivePassMeasurement(variant: modelVariant, averageSeconds: average, passes: lowPowerFitTally.livePasses, fitEligible: true, lowPower: true)
    }

    private var isStreaming = false
    private var streamWaiters: [CheckedContinuation<Void, Never>] = []

    private func beginStreaming() async {
        guard isStreaming else {
            isStreaming = true
            return
        }
        await withCheckedContinuation { streamWaiters.append($0) }
    }

    /// Hands `pipe` straight to the next waiting stream, if there is one.
    private func endStreaming() {
        if streamWaiters.isEmpty {
            isStreaming = false
        } else {
            streamWaiters.removeFirst().resume()
        }
    }

    // MARK: - Streaming

    private func runStreaming(
        languageCode: String,
        audio: AsyncStream<[Float]>,
        continuation: AsyncThrowingStream<TranscriptToken, Error>.Continuation,
        finals: YieldedFinals.Stream
    ) async throws {
        guard var pipe else { throw EngineError.notPrepared }

        let pauseSamples = Int(pauseSeconds * sampleRate)
        // Locked rather than actor-isolated, so the audio loop never waits
        // for the actor while a long pass runs. Without the voice model
        // (missing or failed to load) every line goes to Whisper, as before
        // (see `VoiceEvidence`).
        let silero = SileroVoiceScorer()
        let intake = SpeechIntake(
            progress: finals.intake,
            detector: .forWhisperLines(),
            pauseSamples: pauseSamples,
            voiceScorer: silero.map { scorer in scorer.score },
            forgetVoice: { silero?.reset() }
        )
        let intakeTask = Task {
            for await chunk in audio {
                if Task.isCancelled { break }
                intake.append(chunk)
            }
            intake.markFinished()
        }
        defer {
            intakeTask.cancel()
            finals.intake.finish()
        }

        // Reports how far the decoding has got in the audio this stream was
        // given, for the replay grace (`reportsDecodeProgress`). `gone` is
        // what was dropped from the front of the intake so far.
        let report = decodeProgress
        var gone = 0
        var yielded = 0
        func trim(_ count: Int) {
            intake.drop(prefix: count)
            gone += count
        }

        let livePass = liveOptions(languageCode: languageCode)
        let finalPass = finalOptions(languageCode: languageCode)
        let speechFilter = filter.forSpeech(in: languageCode)
        let padSamples = Int(trailingPadSeconds * sampleRate)
        let keepSamples = Int(leadingKeepSeconds * sampleRate)
        let quietVoiceMostSamples = Int(quietVoiceMostSeconds * sampleRate)
        let longCutLookBack = Int(longCutLookBackSeconds * sampleRate)
        let longCutFrame = Int(longCutFrameSeconds * sampleRate)
        var lastLivePassSeconds: Double?

        var utteranceID = UUID()
        var previousCut: UUID?
        var samplesAtLastPass = 0
        var lastShownText = ""
        var lastShownConfidence: Float?
        var previewsSkipped = false

        while true {
            try Task.checkCancellation()
            // The counts only: most turns just wait for more audio, and
            // copying up to 28 seconds of it twenty times a second to find
            // that out cost battery all through a conversation.
            let status = intake.status()
            let total = status.count

            guard let speechEnd = status.lastSpeechEnd else {
                // Nothing but silence so far: don't run the model at all
                // (that's where hallucinations come from), just keep a
                // little lead-in audio and wait.
                if total > keepSamples {
                    report?(gone + total - keepSamples, yielded)
                    trim(total - keepSamples)
                }
                if status.finished { break }
                try await Task.sleep(for: .milliseconds(80))
                continue
            }

            pipe = try await settlePlacement(of: pipe)
            let passBaseline = max(total, intake.status().count)
            // The longer the names list, the less room is left for the
            // line's own words (`WhisperKitDecodeRoom`). The echo check is
            // read with the list that prompts this pass: a list edited while
            // the pass runs didn't prompt what it brings back.
            let prompt = promptTokens(using: pipe)
            let echo = echoDetector
            let maxSamples = Int(WhisperKitDecodeRoom.longestLineSeconds(promptTokens: prompt?.count ?? 0, upTo: maxUtteranceSeconds) * sampleRate)
            // A pause the intake heard while a pass ran ends the line there,
            // though the next sentence has begun (see `mostLinesWaiting`).
            let lineEndAtPause = UtteranceCut.lineEndAtPause(
                pauses: status.pauses,
                speechEnd: speechEnd,
                total: total,
                pause: pauseSamples,
                pad: padSamples,
                maxSamples: maxSamples,
                mostWaiting: mostLinesWaiting,
                finished: status.finished
            )
            let pauseReached = lineEndAtPause != nil
            let tooLong = total >= maxSamples
            let isFinal = pauseReached || tooLong || status.finished
            if isFinal && UtteranceCut.asksTheVoice(atPause: lineEndAtPause, total: total, maxSamples: maxSamples)
                && intake.holdForQuietVoice(lineEnd: lineEndAtPause ?? speechEnd, pad: padSamples, most: quietVoiceMostSamples) {
                try await Task.sleep(for: .milliseconds(50))
                continue
            }
            let interval = InferenceCadence.secondsBetweenLivePasses(
                heat: Self.currentHeat(),
                lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                lastPassSeconds: lastLivePassSeconds
            )
            let livePassDue = InferenceCadence.livePassDue(
                samples: total,
                samplesAtLastPass: samplesAtLastPass,
                interval: interval,
                firstSpeechStart: status.firstSpeechStart,
                lastSpeechEnd: speechEnd,
                sampleRate: sampleRate
            )
            // Nobody can see or hear the live line (app away, no lock screen
            // captions, no alert words): only the finished line is worth a
            // model run. Asked again every turn, so the first preview is due
            // at once when that changes (see `LivePreviews`).
            let previewsWanted = previewDemand.map { LivePreviews.wanted(engine: kind, demand: $0.current) } ?? true
            if !isFinal && !(livePassDue && previewsWanted) {
                if livePassDue { previewsSkipped = true }
                try await Task.sleep(for: .milliseconds(50))
                continue
            }

            // Only this loop drops audio from the front, so the first
            // `total` samples are still the ones the counts described.
            let window: [Float]
            let line = UtteranceCut.finishedLine(
                total: total,
                speechEnd: lineEndAtPause ?? speechEnd,
                pad: padSamples,
                maxSamples: maxSamples,
                stillTalkingAtCap: tooLong && !pauseReached && !status.finished
            )
            if !isFinal {
                window = intake.copySamples(upTo: total)
            } else if line.cut {
                // Still talking at the cap, or more than the longest line
                // waiting after a slow pass: end the line in the quietest
                // moment of the last two seconds before the cap rather than
                // mid-word. What comes after it is kept and starts the next line.
                let heard = intake.copySamples(upTo: line.end)
                let cut = UtteranceCut.quietestPoint(
                    in: heard,
                    before: heard.count,
                    lookBack: longCutLookBack,
                    frame: longCutFrame
                )
                window = Array(heard[0..<cut])
            } else {
                window = intake.copySamples(upTo: line.end)
            }
            let end = window.count
            samplesAtLastPass = passBaseline
            let decidedAt = Date().timeIntervalSince1970

            // Kitchen clatter and a running tap pass the energy detector
            // and come back from Whisper as confident Hebrew. A stretch in
            // which the voice model heard no voice at all never reaches
            // Whisper; a line already on screen is always finished. So is
            // the only line of a stream is finished when captions stop (its
            // final quarter-second may not have been scored yet), but what is
            // left after a line already shown is dropped if no voice was heard.
            // Sound in the last chunk, which has not been scored, counts as
            // possible voice when captions stop, so a short last word stays.
            if (!status.finished || yielded > 0) && intake.hasVoice(upTo: end, countUnscoredSound: status.finished) == false && lastShownText.isEmpty {
                tally.recordSkippedWithoutVoice()
                // The half second a skipped pass keeps is only context for the
                // next one, so it is not reported as decoded.
                report?(gone + (isFinal ? end : max(0, end - keepSamples)), yielded)
                if isFinal {
                    trim(end)
                    previousCut = nil
                    utteranceID = UUID()
                    samplesAtLastPass = 0
                    lastLivePassSeconds = nil
                    previewsSkipped = false
                } else if total > keepSamples {
                    // Clatter that keeps the energy detector busy would
                    // otherwise pile up for 28 s, and the first words after
                    // it would wait on a pass over all of it. The half
                    // second kept is longer than a chunk, so a word just
                    // starting (not yet scored) stays.
                    trim(total - keepSamples)
                    samplesAtLastPass = keepSamples
                }
                continue
            }

            var options = isFinal ? finalPass : livePass
            options.promptTokens = prompt
            let windowSeconds = Double(window.count) / sampleRate
            if !isFinal {
                options.sampleLength = WhisperKitDecodeRoom.livePassTokens(seconds: windowSeconds)
            }
            // A voice across the room reaches the model quiet; brought up to
            // a common level it made fewer mistakes (speaker across the room
            // 51.3 -> 49.6% of words wrong, 8 dB quieter 86.5 -> 84.9%) and
            // changed nothing up close (see `SpeechGain`).
            let heard = SpeechGain.normalized(window)
            let passStarted = ContinuousClock.now
            let heatAtStart = Self.currentHeat()
            let lowPowerAtStart = ProcessInfo.processInfo.isLowPowerModeEnabled
            let placementAtStart = loadedPlacement
            var retried = false
            let results: [TranscriptionResult]
            do {
                results = try await pipe.transcribe(audioArray: heard, decodeOptions: options)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // One pass failing (the Neural Engine busy, memory tight for
                // a moment) used to end the stream: the pipeline restarted
                // the engine and the sentence being spoken was lost with the
                // buffer. The same window gets one more try first, moved off
                // the Neural Engine if the phone was locked during the pass.
                retried = true
                try await Task.sleep(for: .milliseconds(250))
                pipe = try await settlePlacement(of: pipe)
                results = try await pipe.transcribe(audioArray: heard, decodeOptions: options)
            }
            if !isFinal {
                // Only live passes: a final pass may retry at higher
                // temperatures and would overstate how slow the phone is.
                let elapsed = ContinuousClock.now - passStarted
                let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                lastLivePassSeconds = seconds
                // A pass that waited for the model to move says nothing
                // about the phone's speed, and one on the processor (phone
                // locked) is slower than the phone with the app open.
                if loadedPlacement == placementAtStart, !InferencePlacementPlan.countsTowardModelFit(loadedPlacement) {
                    cpuTally.recordLivePass(seconds: seconds)
                } else if loadedPlacement == placementAtStart {
                    tally.recordLivePass(seconds: seconds)
                    switch ModelFitWatch.tally(
                        heatAtStart: heatAtStart, lowPowerAtStart: lowPowerAtStart,
                        heatAtEnd: Self.currentHeat(), lowPowerAtEnd: ProcessInfo.processInfo.isLowPowerModeEnabled,
                        retried: retried, onPhoneModel: true
                    ) {
                    case .normal: fitTally.recordLivePass(seconds: seconds)
                    case .lowPower: lowPowerFitTally.recordLivePass(seconds: seconds)
                    case nil: break
                    }
                }
            }
            // Only on the pass that stays: a line still being written
            // changes its mind about words as well as about itself.
            let wordTokenizer = isFinal ? pipe.tokenizer : nil
            let specialTokenBegin = pipe.tokenizer?.specialTokens.specialTokenBegin
            let summaries = results.flatMap(\.segments).map {
                WhisperSegmentSummary(
                    text: $0.text,
                    noSpeechProb: $0.noSpeechProb,
                    avgLogprob: Self.averageLogprob(of: $0, specialTokenBegin: specialTokenBegin) ?? $0.avgLogprob,
                    compressionRatio: $0.compressionRatio,
                    uncertainWords: Self.uncertainWords(in: $0, tokenizer: wordTokenizer),
                    temperature: $0.temperature,
                    scoredOverTokens: true
                )
            }
            // A live pass that used all its room was looping on one sound
            // (see `WhisperKitDecodeRoom.livePassTokens`).
            let ranOut = !isFinal && specialTokenBegin.map { begin in
                WhisperKitDecodeRoom.livePassRanOut(
                    wordTokens: results.flatMap(\.segments).flatMap(\.tokens).filter { $0 < begin }.count,
                    seconds: windowSeconds
                )
            } == true
            // A thank-you, or a one-word names list read back, alone in a
            // moment of voice is most likely household noise (see
            // `WhisperResultFilter.isUnvoicedPhrase`). When captions stop,
            // the last chunk may not be scored yet.
            let voicedChunks = status.finished ? nil : intake.voicedChunks(upTo: end)
            let pass = ranOut ? WhisperResultFilter.PassText.nothing : speechFilter.passText(from: summaries, voicedChunks: voicedChunks, echo: echo)
            // Confidence has to describe exactly the text being shown, not
            // the whole pass -- a rejected hallucination segment can have a
            // confident logprob of its own and skew the mean either way for
            // content that never reaches the screen.
            let acceptedSegments = pass.segments
            let text = pass.text
            if isFinal { DroppedLines.shared.add(pass.dropped) }
            let confidence = CaptionConfidence.whisperConfidence(of: acceptedSegments)
            if InferencePlacementPlan.countsTowardModelFit(loadedPlacement) {
                tally.recordSegments(seen: summaries.count, accepted: acceptedSegments.count)
                if isFinal { tally.recordFinalPass(cameBackEmpty: text.isEmpty) }
            } else {
                cpuTally.recordSegments(seen: summaries.count, accepted: acceptedSegments.count)
                if isFinal { cpuTally.recordFinalPass(cameBackEmpty: text.isEmpty) }
            }

            let reading = TranscriptToken(
                utteranceID: utteranceID,
                text: text,
                isFinal: isFinal,
                timestamp: isFinal && (previewsSkipped || !previewsWanted) && lastShownText.isEmpty ? decidedAt - max(0, Double(total - (status.firstSpeechStart ?? total)) / sampleRate - InferenceCadence.firstPassSpeechSeconds) : Date().timeIntervalSince1970,
                confidence: confidence,
                uncertainWords: text.isEmpty ? [] : acceptedSegments.flatMap(\.uncertainWords),
                voicedChunks: text.isEmpty ? nil : voicedChunks,
                speechStartSample: status.firstSpeechStart.map { gone + $0 },
                speechEndSample: gone + end,
                continuesAfterCut: previousCut
            )
            if let shown = Self.reportedToken(reading, lastText: lastShownText, lastConfidence: lastShownConfidence) {
                if isFinal { finals.add() }
                continuation.yield(shown)
                yielded += 1
                lastShownText = shown.text
                lastShownConfidence = shown.confidence
            }

            // With the count of tokens yielded so far: the pipeline acts on
            // the position only once it has handled that many.
            report?(gone + end, yielded)
            if isFinal {
                trim(end)
                previousCut = line.cut && end < (lineEndAtPause ?? speechEnd) && !lastShownText.isEmpty ? utteranceID : nil
                utteranceID = UUID()
                samplesAtLastPass = 0
                lastShownText = ""
                lastShownConfidence = nil
                previewsSkipped = false
                // How long a pass over the finished line took says little
                // about the next, shorter one; its first preview shouldn't
                // wait on it.
                lastLivePassSeconds = nil
                if status.finished && total - end == 0 { break }
            }
        }
    }

    static func reportedToken(_ reading: TranscriptToken, lastText: String, lastConfidence: Float?) -> TranscriptToken? {
        // A final pass that comes back empty (the pad was silence and
        // the model changed its mind) must not erase what was shown --
        // and its confidence describes that unrelated, rejected pass,
        // not the text now being shown again, so it falls back too.
        var shown = reading
        if reading.text.isEmpty {
            shown.reusesPreview = true
            shown.text = lastText
            shown.confidence = lastConfidence
        }
        return shown.text.isEmpty ? nil : shown
    }

    private static func currentHeat() -> DeviceHeat {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .serious
        }
    }

    // MARK: - Vocabulary prompt

    /// Encodes the names list the way WhisperKit's own CLI does for
    /// `--prompt`: a leading space, special tokens stripped, and only the
    /// whole names from the top of the list (ordered most-important-first)
    /// that fit the budget.
    private func promptTokens(using pipe: WhisperKit) -> [Int]? {
        guard !vocabulary.isEmpty, let tokenizer = pipe.tokenizer else { return nil }
        if let cached = promptCache, cached.terms == vocabulary {
            return cached.tokens
        }
        let specialTokenBegin = tokenizer.specialTokens.specialTokenBegin
        let encode = { (text: String) in tokenizer.encode(text: text).filter { $0 < specialTokenBegin } }
        let text = VocabularyHints.whisperPrompt(vocabulary, fittingIn: WhisperKitDecodeRoom.maxPromptTokens) { encode($0).count }
        guard !text.isEmpty else { return nil }
        let tokens = Array(encode(" " + text).prefix(WhisperKitDecodeRoom.maxPromptTokens))
        promptCache = (vocabulary, tokens)
        return tokens.isEmpty ? nil : tokens
    }

    // MARK: - Decoding options

    /// Fast settings for the in-progress hypothesis: greedy, no
    /// temperature fallbacks (each fallback is a whole extra decode).
    private nonisolated func liveOptions(languageCode: String) -> DecodingOptions {
        DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: languageCode,
            temperature: 0,
            temperatureFallbackCount: 0,
            usePrefillPrompt: true,
            detectLanguage: false,
            skipSpecialTokens: true,
            withoutTimestamps: true,
            wordTimestamps: false,
            suppressBlank: true,
            compressionRatioThreshold: 2.4,
            logProbThreshold: -1.0,
            firstTokenLogProbThreshold: -1.5,
            noSpeechThreshold: 0.6,
            concurrentWorkerCount: 1,
            chunkingStrategy: ChunkingStrategy.none
        )
    }

    nonisolated func finalWindowClipTime(languageCode: String) -> Float {
        finalOptions(languageCode: languageCode).windowClipTime
    }

    /// The once-per-utterance pass can afford a couple of retries at
    /// higher temperature when the greedy decode looks degenerate.
    private nonisolated func finalOptions(languageCode: String) -> DecodingOptions {
        var options = liveOptions(languageCode: languageCode)
        options.temperatureFallbackCount = 2
        // Each final is one fresh window. Skipping the last second would
        // skip the entire answer when the line is that short.
        options.windowClipTime = 0
        return options
    }

    /// The words of `segment` the model was least sure of. Special tokens
    /// (timestamps, the language tag) aren't words and are left out, with
    /// their scores, before the tokenizer puts pieces back into words.
    private static func uncertainWords(in segment: TranscriptionSegment, tokenizer: (any WhisperTokenizer)?) -> [String] {
        guard let tokenizer else { return [] }
        let specialTokenBegin = tokenizer.specialTokens.specialTokenBegin
        var tokens: [Int] = []
        var logprobs: [Float] = []
        for (token, scores) in zip(segment.tokens, segment.tokenLogProbs) where token < specialTokenBegin {
            guard let logprob = scores[token] else { continue }
            tokens.append(token)
            logprobs.append(logprob)
        }
        guard !tokens.isEmpty else { return [] }
        let split = tokenizer.splitToWordTokens(tokenIds: tokens)
        var next = 0
        var perWord: [[Float]] = []
        for wordTokens in split.wordTokens {
            let end = min(next + wordTokens.count, logprobs.count)
            perWord.append(next < end ? Array(logprobs[next..<end]) : [])
            next = end
        }
        return UncertainWords.pick(words: split.words, logprobs: perWord)
    }

    /// The segment's score on the scale its cutoffs were measured on (see
    /// `WhisperSegmentSummary.averageLogprob`), not WhisperKit's own.
    private static func averageLogprob(of segment: TranscriptionSegment, specialTokenBegin: Int?) -> Float? {
        guard let specialTokenBegin else { return nil }
        let logprobs = zip(segment.tokens, segment.tokenLogProbs).compactMap { token, scores in
            token < specialTokenBegin ? scores[token] : nil
        }
        return WhisperSegmentSummary.averageLogprob(wordTokenLogprobs: logprobs)
    }

    enum EngineError: Error {
        case notPrepared
    }
}
