import Foundation
import Observation
import OzenKit
import OzenPlatform
import UIKit

@MainActor
protocol ScreenAwakeHolding: AnyObject {
    func hold()
    func release()
}

@MainActor
final class DeviceScreenAwake: ScreenAwakeHolding {
    private var before: Bool?

    func hold() {
        if before == nil { before = UIApplication.shared.isIdleTimerDisabled }
        UIApplication.shared.isIdleTimerDisabled = true
    }

    func release() {
        guard let before else { return }
        UIApplication.shared.isIdleTimerDisabled = before
        self.before = nil
    }
}

/// Every line the run has reported so far, set the moment it is reported;
/// the screen applies a report a moment later, and an expiring background
/// task must not miss the lines in between.
nonisolated final class ReportedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var value: [TranscribedLine] = []

    var lines: [TranscribedLine] { lock.withLock { value } }

    func set(_ lines: [TranscribedLine]) { lock.withLock { value = lines } }
}

/// What the screen that turns one recording into text shows and does. The
/// recording is read in place of the person's file, never changed, and the
/// text is only kept if saving History is on.
@MainActor
@Observable
final class TranscribeRecordingModel {
    private(set) var state: FileTranscription = .idle {
        didSet { if !isWorking { confirmingStop = false } }
    }
    var confirmingStop = false
    private(set) var shareText = ""
    private(set) var subtitlesURL: URL?

    let displayName: String
    private let file: RecordingFile
    private let host: any RecordingTranscribeHost
    private let transcriber: any RecordingTranscribing
    private let awake: any ScreenAwakeHolding
    private let background: any BackgroundWorkHolding
    private let now: @MainActor () -> Date
    private let onSaved: @MainActor () -> Void
    private let keeper: FileTranscriptKeeper
    @ObservationIgnored private var handover = CaptionsHandover()
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var holdsCaptions = false
    @ObservationIgnored private var closed = false
    @ObservationIgnored private var expired = false
    @ObservationIgnored private let reported = ReportedLines()
    @ObservationIgnored private var activeRun: (ready: FileTranscription.Ready, model: WhisperModelOption)?
    @ObservationIgnored private var stopInFlight = false
    @ObservationIgnored private var language: UILanguage
    @ObservationIgnored private var chosenVariant: String?
    @ObservationIgnored private var duration: Double?

    init(
        file: RecordingFile,
        host: any RecordingTranscribeHost,
        transcriber: any RecordingTranscribing = DeviceRecordingTranscriber(),
        awake: any ScreenAwakeHolding = DeviceScreenAwake(),
        background: any BackgroundWorkHolding = DeviceBackgroundWork(),
        now: @escaping @MainActor () -> Date = { Date() },
        onSaved: @escaping @MainActor () -> Void = {}
    ) {
        self.file = file
        self.host = host
        self.transcriber = transcriber
        self.awake = awake
        self.background = background
        self.now = now
        self.onSaved = onSaved
        keeper = FileTranscriptKeeper(
            historyOn: { [unowned host] in MainActor.assumeIsolated { host.savesHistory } },
            save: { [unowned host] record in try MainActor.assumeIsolated { try host.saveUnfinished(record) } },
            delete: { [unowned host] id in try MainActor.assumeIsolated { try host.deleteRecord(id: id) } },
            now: { MainActor.assumeIsolated { now().timeIntervalSince1970 } }
        )
        displayName = file.displayName
        language = host.spokenLanguage
    }

    #if DEBUG
    func seedForScreenshots(partway: Bool) {
        guard let option = WhisperModelCatalog.option(for: "large-v3-v20240930_626MB") else { return }
        let lines = [
            TranscribedLine(startSeconds: 0, endSeconds: 4, text: tr("אני יכולה לקחת אותך, אין בעיה.", "I can take you, no problem.")),
            TranscribedLine(startSeconds: 65, endSeconds: 70, text: tr(
                "די טוב, תודה. יש לי תור לרופא ב־10:30, ואני צריכה לקחת שני כדורים לפני כן.",
                "Pretty good, thanks. I have a doctor’s appointment at 10:30 and I need to take two pills before."
            )),
        ]
        state = .done(.init(name: displayName, language: language, model: option, lines: lines, history: .off, stoppedBy: partway ? .couldNotRead : nil))
    }
    #endif

    var isWorking: Bool {
        if case .working = state { return true }
        return false
    }

    /// A line of the recording's text is sized as a saved line in History:
    /// seven tenths of the captions the person chose, never below the
    /// phone's body text.
    func lineSize(bodySize: Double) -> Double {
        DisplayPreferences.savedLineSize(captionSize: host.captionSize, bodySize: bodySize)
    }

    func load() async {
        switch state {
        case .idle, .failed: break
        default: return
        }
        state = .idle
        do {
            duration = try await transcriber.duration(of: file.url)
            state = .ready(makeReady())
        } catch RecordingReadProblem.noAudio {
            state = .failed(name: displayName, problem: .noAudio)
        } catch {
            state = .failed(name: displayName, problem: .couldNotRead)
        }
    }

    func setLanguage(_ language: UILanguage) {
        guard case .ready = state else { return }
        self.language = language
        chosenVariant = nil
        state = .ready(makeReady())
    }

    func setModel(_ variant: String) {
        guard case .ready = state else { return }
        chosenVariant = variant
        state = .ready(makeReady())
    }

    func stopCaptions() async {
        guard case .ready = state, !stopInFlight else { return }
        // The person took captions back (the hold is cleared): this tap
        // hands them over afresh, like the first one.
        if handover.pausedHere, !host.captionsHeldForRecording { handover.cancel() }
        let step = handover.begin(
            phase: host.captionsPhase,
            soundAlertsOn: host.soundAlertsOn,
            waitingForRetry: host.captionsMayLoadModels
        )
        stopInFlight = true
        // The hold is set before the waits that the person can interrupt, so
        // their own start, stop or pause during the wait clears it and is
        // not undone afterwards. A stop clears it itself, so it is set after.
        let hold = { if step != .leaveAlone { self.host.setCaptionsHeldForRecording(true) } }
        if step == .keepSounds {
            // The speech model is let go, the microphone and sound alerts
            // go on, so a doorbell is still heard meanwhile.
            hold()
            await host.keepSoundsListening()
            if CaptionsHandover.needsPlainPause(after: step, phase: host.captionsPhase) {
                await host.toggleCaptionsPause()
            }
        } else if step == .pause {
            hold()
            await host.toggleCaptionsPause()
        } else if step == .stop || step == .stopKeepSounds {
            // Still loading, or failed with a retry lined up: stopped so no
            // second model loads beside the recording's, and started again
            // when it ends.
            await host.stopCaptions()
            hold()
            if step == .stopKeepSounds { await host.keepSoundsListening() }
        } else if !handover.pausedHere, host.captionsMayLoadModels {
            // A retry lined up while the phase is idle: nothing to bring back.
            // Not after a hand-over began: then the person's own captions
            // are running and are left alone.
            await host.stopCaptions()
        }
        stopInFlight = false
        // The screen may have closed while the above was running: close()
        // left the comeback to this point, so captions only stopped for the
        // recording come back and no hold is left behind.
        if closed {
            await comeBack()
            host.setCaptionsHeldForRecording(false)
        }
        state = .ready(makeReady())
    }

    func start() {
        guard case .ready(let ready) = state, running == nil else { return }
        // Asked again now: captions may have started loading or lined up a
        // retry since the page was drawn.
        guard !host.captionsMayLoadModels else {
            state = .ready(makeReady())
            return
        }
        holdsCaptions = true
        host.beginRecordingTranscription()
        let model = ready.model ?? ready.toDownload
        state = .working(.init(name: ready.name, language: ready.language, model: model, stage: ready.model == nil ? .downloading : .loading))
        awake.hold()
        expired = false
        reported.set([])
        activeRun = (ready, model)
        background.begin { [weak self] in self?.backgroundTimeRanOut() }
        running = Task { [weak self] in await self?.run(ready, model: model) }
    }

    // The dialog must only stop the task it was opened for.
    var stop: @MainActor () -> Void {
        { [weak self, running] in
            guard self?.isWorking == true else { return }
            running?.cancel()
        }
    }

    /// iOS lets a locked or left app finish its work only for a short while.
    /// When that ends, the lines made so far are saved as a cut-short
    /// recording right here, because the assertion must be let go before this
    /// returns; the run's own ending then leaves the settled screen alone.
    private func backgroundTimeRanOut() {
        defer { background.end() }
        guard case .working(let working) = state, let active = activeRun, !expired else { return }
        expired = true
        running?.cancel()
        let lines = max(working.lines.count, reported.lines.count) == working.lines.count ? working.lines : reported.lines
        if lines.isEmpty {
            keeper.discard()
            state = .ready(makeReady())
        } else {
            finish(active.ready, model: active.model, lines: lines, endMissing: true)
        }
    }

    func runFinished() async {
        await running?.value
    }

    func close() async {
        closed = true
        let run = running
        run?.cancel()
        // Stopping is not instant: until the run has ended it may still hold
        // its speech model and read the file, so captions and the file are
        // let go only after.
        await run?.value
        running = nil
        awake.release()
        background.end()
        letCaptionsGo()
        if !stopInFlight {
            await comeBack()
            host.setCaptionsHeldForRecording(false)
        }
        discardShares()
        file.finish()
    }

    private func comeBack() async {
        if handover.startsAgain, !host.captionsHeldForRecording { handover.cancel() }
        if handover.comeback(phase: host.captionsPhase) != .none {
            await host.toggleCaptionsPause()
        }
    }

    private func makeReady() -> FileTranscription.Ready {
        let variants = host.installedModelVariants()
        let memory = host.deviceMemoryBytes
        let installed = FileModelChoice.installed(for: language, variants: variants, memoryBytes: memory)
        var ready = FileTranscription.Ready(
            name: displayName,
            language: language,
            model: installed.first { $0.variant == chosenVariant } ?? FileModelChoice.pick(for: language, installedVariants: variants, memoryBytes: memory),
            installed: installed,
            toDownload: FileModelChoice.toDownload(for: language, on: host.deviceModelCheck, memoryBytes: memory),
            durationSeconds: duration,
            captionsRunning: host.captionsMayLoadModels
        )
        if expired {
            ready.interruption = tr("הטלפון עצר את התמלול ברקע. אפשר לנסות שוב ולהשאיר את אוזן פתוחה.", "The phone stopped transcription in the background. Try again with Ozen open.")
        }
        return ready
    }

    private func letCaptionsGo() {
        guard holdsCaptions else { return }
        holdsCaptions = false
        host.endRecordingTranscription()
    }

    private func run(_ ready: FileTranscription.Ready, model: WhisperModelOption) async {
        defer { letCaptionsGo() }
        await host.waitOutCaptionsLoad()
        let network = await settledNetwork()
        let fixes = host.wordFixes
        // Read as each line is made and once more at the end, so a fix the
        // person adds meanwhile is in the text that is shown and saved.
        let request = FileTranscriber.Request(
            variant: model.variant,
            languageCode: ready.language.engineLanguageCode,
            names: VocabularyHints.normalized(host.vocabularyNames),
            wordFixes: fixes,
            currentWordFixes: { @MainActor [weak self] in self?.host.wordFixes ?? fixes },
            allowCellularDownload: host.allowsCellularDownload,
            network: { network }
        )
        keeper.begin(.init(fileName: ready.name, recordingSeconds: ready.durationSeconds, modelVariant: model.variant, languageCode: ready.language.engineLanguageCode))
        let runID = keeper.id
        let result: FileTranscriptionDriver.Outcome.Result
        if Task.isCancelled {
            // Stopped while captions' model was still loading: its own is
            // not loaded at all.
            result = .cancelled
        } else {
            let reported = reported
            result = await transcriber.transcribe(request, url: file.url) { [weak self] progress in
                reported.set(progress.lines)
                Task { @MainActor in self?.apply(progress, run: runID) }
            }
        }
        awake.release()
        background.end()
        if !expired {
            switch result {
            case .finished(let lines, let endMissing):
                finish(ready, model: model, lines: lines, endMissing: endMissing)
            case .stoppedPartway(let lines, let problem):
                finish(ready, model: model, lines: lines, endMissing: false, stoppedBy: problem)
            case .failed(let problem):
                keeper.discard()
                state = .failed(name: ready.name, problem: problem)
            case .cancelled:
                keeper.discard()
                state = .ready(makeReady())
            }
        }
        // Captions come back when the text is done, fails or is stopped, not
        // only when the screen closes. The speech model of the run is let go
        // first, so captions never load theirs beside it. The run stays
        // counted until captions are back, so Start cannot begin another
        // one while they are still resuming.
        letCaptionsGo()
        await comeBack()
        host.setCaptionsHeldForRecording(false)
        if case .ready = state { state = .ready(makeReady()) }
        running = nil
    }

    private func apply(_ progress: FileTranscriptionDriver.Progress, run runID: UUID) {
        guard case .working(var working) = state else { return }
        working.stage = progress.stage
        working.fraction = progress.fraction
        working.timeLeftSeconds = progress.timeLeftSeconds
        working.lines = progress.lines
        keeper.linesSoFar(progress.lines, run: runID)
        state = .working(working)
    }

    private func finish(_ ready: FileTranscription.Ready, model: WhisperModelOption, lines: [TranscribedLine], endMissing: Bool, stoppedBy: FileTranscriptionProblem? = nil) {
        let history: HistorySave
        if host.savesHistory {
            let record = FileTranscriptRecord.make(
                fileName: ready.name,
                lines: lines,
                finishedAt: now().timeIntervalSince1970,
                recordingSeconds: ready.durationSeconds,
                modelVariant: model.variant,
                id: keeper.id,
                languageCode: ready.language.engineLanguageCode,
                cutShort: endMissing || stoppedBy != nil
            )
            do {
                history = try host.saveRecord(record) ? .saved(record.id) : .failed
            } catch {
                history = .failed
            }
            if case .saved = history { keeper.finished() }
        } else {
            keeper.discard()
            history = .off
        }
        if case .saved = history { onSaved() }
        // A run that finished as the screen closed keeps its History entry,
        // but writes no share file after the screen's files were removed.
        guard !closed else { return }
        let code = ready.language.engineLanguageCode
        let baseName = (ready.name as NSString).deletingPathExtension
        let text = TranscriptFormats.text(lines, languageCode: code)
        shareText = endMissing || stoppedBy != nil ? "\(TranscriptSessionRecord.cutShortNote)\n\n\(text)" : text
        subtitlesURL = RecordingFiles.writeShare(TranscriptFormats.srt(lines, languageCode: code), name: baseName, fileExtension: "srt")
        state = .done(.init(name: ready.name, language: ready.language, model: model, lines: lines, history: history, endMissing: endMissing, stoppedBy: stoppedBy))
    }

    private func settledNetwork() async -> NetworkConditions? {
        for _ in 0..<20 {
            if let known = host.networkConditions() { return known }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return host.networkConditions()
    }

    private func discardShares() {
        if let folder = subtitlesURL?.deletingLastPathComponent() {
            try? FileManager.default.removeItem(at: folder)
        }
        subtitlesURL = nil
    }
}
