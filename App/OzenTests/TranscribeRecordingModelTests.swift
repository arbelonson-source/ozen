import Foundation
import Testing
@testable import Ozen
import OzenKit
import OzenPlatform

private final class CleanupCount: @unchecked Sendable {
    private let lock = NSLock()
    private var total = 0

    var value: Int { lock.withLock { total } }

    func add() { lock.withLock { total += 1 } }
}

@Suite("The screen that turns a recording into text")
@MainActor
struct TranscribeRecordingModelTests {
    private let recommended: String = WhisperModelCatalog.recommendedVariant
    private let first = TranscribedLine(startSeconds: 1.5, endSeconds: 4.0, text: "שלום לכולם")
    private let second = TranscribedLine(startSeconds: 65.0, endSeconds: 70.5, text: "How are you")

    private func model(
        host: RecordingHostFake,
        transcriber: RecordingTranscriberFake = RecordingTranscriberFake(),
        awake: RecordingAwakeFake = RecordingAwakeFake(),
        background: RecordingBackgroundFake = RecordingBackgroundFake(),
        cleanups: CleanupCount = CleanupCount()
    ) -> TranscribeRecordingModel {
        let file = RecordingFile(url: URL(fileURLWithPath: "/tmp/Voice 12.m4a"), displayName: "Voice 12.m4a", cleanups: [{ cleanups.add() }])
        return TranscribeRecordingModel(file: file, host: host, transcriber: transcriber, awake: awake, background: background)
    }

    private func ready(_ model: TranscribeRecordingModel) -> FileTranscription.Ready? {
        if case .ready(let ready) = model.state { return ready }
        return nil
    }

    @Test("a recording is shown with its name and length, and the model the phone already has for its language")
    func readyWithAModel() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        let screen = model(host: host)
        await screen.load()
        let page = try #require(ready(screen))
        #expect(page.name == "Voice 12.m4a")
        #expect(page.durationSeconds == 95)
        #expect(page.language == .hebrew)
        #expect(page.model?.variant == recommended)
        #expect(!page.captionsRunning)
    }

    @Test("with no model for the language, the one to download is named, and another language gets its own")
    func readyWithoutAModel() async throws {
        let host = RecordingHostFake()
        let screen = model(host: host)
        await screen.load()
        let hebrew = try #require(ready(screen))
        #expect(hebrew.model == nil)
        #expect(hebrew.toDownload.variant == WhisperModelCatalog.recommendedVariant(for: .hebrew))
        screen.setLanguage(.english)
        let english = try #require(ready(screen))
        #expect(english.language == .english)
        #expect(english.toDownload.variant == WhisperModelCatalog.recommendedVariant(for: .english))
        #expect(!english.toDownload.isHebrewOnly)
    }

    @Test("a phone with 3 GB of memory is offered a model it can run, in every language")
    func readyOnASmallPhone() async throws {
        let host = RecordingHostFake()
        host.deviceMemoryBytes = 3_200_000_000
        let screen = model(host: host)
        await screen.load()
        for language in [UILanguage.hebrew, .english] {
            screen.setLanguage(language)
            let page = try #require(ready(screen))
            #expect(DeviceModelAdvisor.fitsMemory(page.toDownload, memoryBytes: 3_200_000_000), "\(language)")
        }
    }

    @Test("a downloaded model too big for the phone is not started: the page offers the download that fits")
    func downloadedModelTooBig() async throws {
        let host = RecordingHostFake()
        host.deviceMemoryBytes = 3_200_000_000
        host.installed = [WhisperModelCatalog.recommendedVariant(for: .hebrew)]
        let screen = model(host: host)
        await screen.load()
        let page = try #require(ready(screen))
        #expect(page.model == nil)
        #expect(DeviceModelAdvisor.fitsMemory(page.toDownload, memoryBytes: 3_200_000_000))
    }

    @Test("the models to switch between on a small phone hold only those that fit, so a choice always takes effect")
    func switchListOnASmallPhone() async throws {
        let host = RecordingHostFake()
        host.deviceMemoryBytes = 3_200_000_000
        host.installed = [WhisperModelCatalog.recommendedVariant(for: .hebrew), "base", "tiny"]
        let screen = model(host: host)
        await screen.load()
        let page = try #require(ready(screen))
        #expect(page.installed.allSatisfy { DeviceModelAdvisor.fitsMemory($0, memoryBytes: 3_200_000_000) })
        for option in page.installed {
            screen.setModel(option.variant)
            #expect(try #require(ready(screen)).model?.variant == option.variant)
        }
    }

    @Test("a file that cannot be opened, or has no sound, ends on a page that says so")
    func unreadable() async {
        for (problem, shown) in [(RecordingReadProblem.unreadable, FileTranscriptionProblem.couldNotRead), (.noAudio, .noAudio)] {
            let screen = model(host: RecordingHostFake(), transcriber: RecordingTranscriberFake(duration: .failure(problem)))
            await screen.load()
            #expect(screen.state == .failed(name: "Voice 12.m4a", problem: shown))
        }
    }

    @Test("it goes through the stages, shows the lines as they come, saves them to History under the file's name and offers them as text and subtitles")
    func toDone() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        let gate = RecordingTestGate()
        let first = self.first
        let second = self.second
        let transcriber = RecordingTranscriberFake { _, report in
            report(.init(stage: .transcribing, fraction: 0.5, timeLeftSeconds: 60, lines: [first]))
            await gate.wait()
            return .finished(lines: [first, second], endMissing: false)
        }
        let awake = RecordingAwakeFake()
        let cleanups = CleanupCount()
        let screen = model(host: host, transcriber: transcriber, awake: awake, cleanups: cleanups)
        await screen.load()
        screen.start()
        guard case .working(let starting) = screen.state else {
            Issue.record("\(screen.state)")
            return
        }
        #expect(starting.stage == .loading)
        #expect(awake.holds == 1)
        let shown = await recordingWaitUntil {
            if case .working(let working) = screen.state { return working.fraction == 0.5 }
            return false
        }
        #expect(shown)
        guard case .working(let working) = screen.state else { return }
        #expect(working.stage == .transcribing)
        #expect(working.timeLeftSeconds == 60)
        #expect(working.lines == [first])
        await gate.open()
        await screen.runFinished()
        guard case .done(let done) = screen.state else {
            Issue.record("\(screen.state)")
            return
        }
        #expect(done.lines == [first, second])
        #expect(!done.endMissing)
        #expect(host.saved.count == 1)
        let record = try #require(host.saved.first)
        #expect(record.title == "Voice 12")
        #expect(record.segments.map(\.text) == ["שלום לכולם", "How are you"])
        #expect(done.history == .saved(record.id))
        #expect(awake.releases >= 1)
        #expect(screen.shareText == TranscriptFormats.text([first, second], languageCode: "he"))
        let subtitles = try #require(screen.subtitlesURL)
        #expect(subtitles.lastPathComponent == "Voice 12.srt")
        #expect(try String(contentsOf: subtitles, encoding: .utf8) == TranscriptFormats.srt([first, second], languageCode: "he"))
        await screen.close()
        #expect(!FileManager.default.fileExists(atPath: subtitles.path))
        #expect(cleanups.value == 1)
    }

    @Test("with no model on the phone it starts by downloading one, and asks for the model it named")
    func downloadsFirst() async throws {
        let host = RecordingHostFake()
        let transcriber = RecordingTranscriberFake { _, _ in .finished(lines: [], endMissing: false) }
        let screen = model(host: host, transcriber: transcriber)
        await screen.load()
        screen.start()
        guard case .working(let working) = screen.state else {
            Issue.record("\(screen.state)")
            return
        }
        #expect(working.stage == .downloading)
        await screen.runFinished()
        let request = try #require(transcriber.requests.first)
        #expect(request.variant == WhisperModelCatalog.recommendedVariant(for: .hebrew))
        await screen.close()
    }

    @Test("the word fixes the person saved travel with the recording request")
    func requestCarriesWordFixes() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.wordFixes = [WordFix(heard: "aval", written: "Avi")]
        let transcriber = RecordingTranscriberFake { _, _ in .finished(lines: [], endMissing: false) }
        let screen = model(host: host, transcriber: transcriber)
        await screen.load()
        screen.start()
        await screen.runFinished()
        let request = try #require(transcriber.requests.first)
        #expect(request.wordFixes == [WordFix(heard: "aval", written: "Avi")])
        await screen.close()
    }

    @Test("a word fix the person adds while the recording is being turned into text reaches the run, and is shown and saved")
    func requestFollowsAFixAddedMidRun() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        let transcriber = RecordingTranscriberFake { request, _ in
            await MainActor.run { host.wordFixes = [WordFix(heard: "aval", written: "Avi")] }
            let now = await request.currentWordFixes?() ?? request.wordFixes
            return .finished(lines: [TranscribedLine(startSeconds: 0, endSeconds: 2, text: WordFixes.apply(now, to: "I saw aval today"))], endMissing: false)
        }
        let screen = model(host: host, transcriber: transcriber)
        await screen.load()
        screen.start()
        await screen.runFinished()
        guard case .done(let done) = screen.state else {
            Issue.record("not done: \(screen.state)")
            return
        }
        #expect(done.lines.map(\.text) == ["I saw Avi today"])
        #expect(host.saved.first?.segments.map(\.text) == ["I saw Avi today"])
        await screen.close()
    }

    @Test("what the person chose reaches the engine: language, names tidied, cellular data, the connection, and captions are held for the whole run")
    func requestCarriesTheChoices() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.vocabularyNames = ["  Dana ", "dana", "Omer"]
        host.allowsCellularDownload = true
        host.network = .cellular
        let transcriber = RecordingTranscriberFake { _, _ in
            await MainActor.run { host.note("transcribe") }
            return .finished(lines: [], endMissing: false)
        }
        let screen = model(host: host, transcriber: transcriber)
        await screen.load()
        screen.start()
        await screen.runFinished()
        let request = try #require(transcriber.requests.first)
        #expect(request.variant == recommended)
        #expect(request.languageCode == "he")
        #expect(request.names == ["Dana", "Omer"])
        #expect(request.allowCellularDownload)
        #expect(request.network() == .cellular)
        #expect(host.log == ["hold", "wait out load", "transcribe", "let go"])
        await screen.close()
    }

    @Test("History saving turned off keeps nothing and says so; a save that fails still shows the text and says that")
    func historyOffOrFailing() async throws {
        let lines = [first]
        for (saving, fails, expected) in [(false, false, HistorySave.off), (true, true, .failed)] {
            let host = RecordingHostFake()
            host.installed = [recommended]
            host.savesHistory = saving
            host.saveFails = fails
            let screen = model(host: host, transcriber: RecordingTranscriberFake { _, _ in .finished(lines: lines, endMissing: true) })
            await screen.load()
            screen.start()
            await screen.runFinished()
            guard case .done(let done) = screen.state else {
                Issue.record("\(screen.state)")
                return
            }
            #expect(done.history == expected)
            #expect(done.endMissing)
            #expect(done.lines == lines)
            #expect(host.saved.isEmpty)
            await screen.close()
        }
    }

    @Test("the shared text of a recording whose end was missing opens with the cut-short note")
    func shareTextSaysWhenCutShort() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        let screen = model(host: host, transcriber: RecordingTranscriberFake { _, _ in .finished(lines: [first], endMissing: true) })
        await screen.load()
        screen.start()
        await screen.runFinished()
        #expect(screen.shareText == "\(TranscriptSessionRecord.cutShortNote)\n\n\(TranscriptFormats.text([first], languageCode: "he"))")
        await screen.close()
    }

    @Test("lines kept as the run goes are replaced by the final record under the same id, and a stopped run keeps none")
    func keepsAsItGoes() async throws {
        let lines = (0..<5).map { TranscribedLine(startSeconds: Double($0), endSeconds: Double($0) + 1, text: "line \($0)") }
        let host = RecordingHostFake()
        host.installed = [recommended]
        let screen = model(host: host, transcriber: RecordingTranscriberFake { _, report in
            report(.init(stage: .transcribing, fraction: 0.5, lines: lines))
            try? await Task.sleep(for: .milliseconds(100))
            return .finished(lines: lines, endMissing: false)
        })
        await screen.load()
        screen.start()
        await screen.runFinished()
        #expect(host.unfinished.count == 1)
        #expect(host.unfinished.first?.cutShort == true)
        #expect(host.saved.count == 1)
        #expect(host.saved.first?.cutShort == false)
        #expect(host.saved.first?.id == host.unfinished.first?.id)
        #expect(host.removed.isEmpty)
        await screen.close()

        let stopped = RecordingHostFake()
        stopped.installed = [recommended]
        let other = model(host: stopped, transcriber: RecordingTranscriberFake { _, report in
            report(.init(stage: .transcribing, fraction: 0.5, lines: lines))
            try? await Task.sleep(for: .milliseconds(100))
            return .cancelled
        })
        await other.load()
        other.start()
        await other.runFinished()
        #expect(stopped.removed == stopped.unfinished.map(\.id))
        #expect(stopped.saved.isEmpty)
        await other.close()
    }

    @Test("a problem ends on a page that names it, and trying again goes back to the start")
    func failureAndRetry() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        let screen = model(host: host, transcriber: RecordingTranscriberFake { _, _ in .failed(.needsWiFi) })
        await screen.load()
        screen.start()
        await screen.runFinished()
        #expect(screen.state == .failed(name: "Voice 12.m4a", problem: .needsWiFi))
        await screen.load()
        #expect(ready(screen) != nil)
        #expect(host.saved.isEmpty)
        await screen.close()
    }

    @Test("stopping goes back to the start and keeps nothing")
    func stopping() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        let awake = RecordingAwakeFake()
        let transcriber = RecordingTranscriberFake { _, _ in
            for _ in 0..<1_000 {
                if Task.isCancelled { return .cancelled }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return .failed(.unexpected)
        }
        let screen = model(host: host, transcriber: transcriber, awake: awake)
        await screen.load()
        screen.start()
        #expect(screen.isWorking)
        screen.stop()
        await screen.runFinished()
        #expect(ready(screen) != nil)
        #expect(host.saved.isEmpty)
        #expect(awake.releases >= 1)
        await screen.close()
    }

    @Test("the run asks iOS for background time when it starts and lets it go when it ends")
    func backgroundTimeHeldForTheRun() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        let background = RecordingBackgroundFake()
        let screen = model(host: host, transcriber: RecordingTranscriberFake { _, _ in .finished(lines: [first], endMissing: false) }, background: background)
        await screen.load()
        #expect(background.begins == 0)
        screen.start()
        #expect(background.begins == 1)
        await screen.runFinished()
        #expect(background.ends >= 1)
        await screen.close()
    }

    @Test("when background time runs out, the lines so far are saved as cut short and the time is let go at once")
    func backgroundTimeRunsOut() async throws {
        let lines = [first, second]
        let host = RecordingHostFake()
        host.installed = [recommended]
        let background = RecordingBackgroundFake()
        let screen = model(host: host, transcriber: RecordingTranscriberFake { _, report in
            report(.init(stage: .transcribing, fraction: 0.5, lines: lines))
            for _ in 0..<1_000 {
                if Task.isCancelled { return .cancelled }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return .failed(.unexpected)
        }, background: background)
        await screen.load()
        screen.start()
        for _ in 0..<200 {
            if case .working(let working) = screen.state, !working.lines.isEmpty { break }
            try? await Task.sleep(for: .milliseconds(5))
        }
        let beforeExpiry = screen.state
        let endsBefore = background.ends
        background.timeRunsOut()
        #expect(background.ends > endsBefore)
        guard case .done(let done) = screen.state else {
            Issue.record("expected the text so far to be shown, got \(screen.state)")
            return
        }
        #expect(done.lines == lines)
        let notice = try #require(screen.state.announcement(after: beforeExpiry))
        #expect(!notice.contains(FileTranscription.Done.endMissingMessage))
        #expect(notice.contains(FileTranscription.Done.backgroundMessage))
        #expect(done.endNotice == FileTranscription.Done.backgroundMessage)
        #expect(done.endMissing)
        #expect(host.saved.count == 1)
        #expect(host.saved.first?.cutShort == true)
        await screen.runFinished()
        guard case .done = screen.state else {
            Issue.record("the run ending must leave the saved text on screen")
            return
        }
        #expect(host.saved.count == 1)
        await screen.close()
    }

    @Test("lines reported just before background time runs out are saved even though the screen has not applied them yet")
    func backgroundTimeRunsOutRightAfterAReport() async throws {
        let lines = [first, second]
        let host = RecordingHostFake()
        host.installed = [recommended]
        let background = RecordingBackgroundFake()
        let flags = RecordingStepFlags()
        let screen = model(host: host, transcriber: RecordingTranscriberFake { _, report in
            flags.set("started")
            while !flags.go { try? await Task.sleep(for: .milliseconds(2)) }
            report(.init(stage: .transcribing, fraction: 0.5, lines: lines))
            flags.set("reported")
            for _ in 0..<1_000 {
                if Task.isCancelled { return .cancelled }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return .failed(.unexpected)
        }, background: background)
        await screen.load()
        screen.start()
        for _ in 0..<400 where !flags.started { try? await Task.sleep(for: .milliseconds(5)) }
        flags.set("go")
        for _ in 0..<400 where !flags.reported { usleep(5_000) }
        #expect(flags.reported)
        background.timeRunsOut()
        guard case .done(let done) = screen.state else {
            Issue.record("expected the reported lines to be saved, got \(screen.state)")
            return
        }
        #expect(done.lines == lines)
        #expect(host.saved.first?.cutShort == true)
        await screen.runFinished()
        await screen.close()
    }

    @Test("expiry during download explains the interruption and allows a fresh start")
    func expiredDownload() async throws {
        let host = RecordingHostFake()
        let background = RecordingBackgroundFake()
        let screen = model(host: host, transcriber: RecordingTranscriberFake { _, _ in .cancelled }, background: background)
        await screen.load()
        screen.start()
        let downloading = screen.state
        guard case .working(let work) = downloading, work.stage == .downloading else {
            Issue.record("Expected a first download")
            return
        }
        background.timeRunsOut()
        await screen.runFinished()
        #expect(ready(screen) != nil)
        #expect(screen.state.announcement(after: downloading) == tr("הטלפון עצר את התמלול ברקע. אפשר לנסות שוב ולהשאיר את אוזן פתוחה.", "The phone stopped transcription in the background. Try again with Ozen open."))
        #expect(host.saved.isEmpty)
        screen.start()
        #expect(screen.isWorking)
        await screen.runFinished()
        #expect(screen.state.announcement(after: downloading) == nil)
        await screen.close()
    }

    @Test("when background time runs out before any line, the screen goes back to the start and keeps nothing")
    func backgroundTimeRunsOutEarly() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        let background = RecordingBackgroundFake()
        let screen = model(host: host, transcriber: RecordingTranscriberFake { _, _ in
            for _ in 0..<1_000 {
                if Task.isCancelled { return .cancelled }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return .failed(.unexpected)
        }, background: background)
        await screen.load()
        screen.start()
        background.timeRunsOut()
        await screen.runFinished()
        #expect(ready(screen) != nil)
        #expect(host.saved.isEmpty)
        await screen.close()
    }

    @Test("captions that are running must be stopped first, and come back when the text is done")
    func captionsHandedOver() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = .listening
        let screen = model(host: host)
        await screen.load()
        #expect(ready(screen)?.captionsRunning == true)
        screen.start()
        #expect(ready(screen) != nil, "it must not start while captions are running")
        await screen.stopCaptions()
        #expect(host.captionsPhase == .paused)
        #expect(ready(screen)?.captionsRunning == false)
        screen.start()
        await screen.runFinished()
        #expect(host.toggles == 2)
        #expect(host.captionsPhase == .listening)
        await screen.close()
        #expect(host.toggles == 2)
        #expect(host.captionsPhase == .listening)
    }

    @Test("answering Stop after completion cannot cancel returning captions")
    func lateStopAfterRecordingFinishes() async {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = .listening
        let first = self.first
        let screen = model(host: host, transcriber: RecordingTranscriberFake { _, _ in
            .finished(lines: [first], endMissing: false)
        })
        await screen.load()
        await screen.stopCaptions()
        screen.start()
        let answer = screen.stop
        host.duringToggle = {
            host.duringToggle = nil
            guard case .done = screen.state else {
                Issue.record("The recording should already be finished")
                return
            }
            answer()
            #expect(!Task.isCancelled)
        }
        await screen.runFinished()
        #expect(host.toggles == 2)
        #expect(host.saved.count == 1)
        await screen.close()
    }

    @Test("an answer to an earlier Stop question cannot cancel a retry of the same file")
    func staleStopAfterRetry() async {
        let host = RecordingHostFake()
        host.installed = [recommended]
        let transcriber = RecordingTranscriberFake()
        let screen = model(host: host, transcriber: transcriber)
        await screen.load()
        screen.start()
        let answer = screen.stop
        screen.stop()
        await screen.runFinished()
        #expect(ready(screen) != nil)
        screen.start()
        answer()
        await screen.runFinished()
        #expect(transcriber.requests.count == 1)
        await screen.close()
    }

    @Test("with sound alerts on, captions turn to sounds only for the recording and come back after")
    func keepsSoundsListening() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = .listening
        host.soundAlertsOn = true
        let screen = model(host: host)
        await screen.load()
        await screen.stopCaptions()
        #expect(host.soundsKept == 1)
        #expect(host.toggles == 0)
        #expect(host.heldForRecording)
        screen.start()
        await screen.runFinished()
        await screen.close()
        #expect(host.toggles == 1)
        #expect(host.captionsPhase == .listening)
        #expect(!host.heldForRecording)
    }

    private let loadingPhase = PipelinePhase.preparingEngine(EnginePreparationProgress(stage: .loadingModel))
    private let failedPhase = PipelinePhase.failed(PipelineFailure(kind: .transcriptionStopped, detail: ""))

    @Test("a start still loading is stopped for the recording and started again after it")
    func loadingStartComesBack() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = loadingPhase
        let screen = model(host: host)
        await screen.load()
        await screen.stopCaptions()
        #expect(host.log == ["stop"])
        #expect(host.soundsKept == 0)
        #expect(host.heldForRecording)
        screen.start()
        await screen.runFinished()
        await screen.close()
        #expect(host.starts == 1)
        #expect(host.captionsPhase == .listening)
        #expect(!host.heldForRecording)
    }

    @Test("with sound alerts on, a failed start waiting for a retry keeps listening for sounds and starts again after")
    func retryWaitingKeepsSounds() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = failedPhase
        host.retryLinedUp = true
        host.soundAlertsOn = true
        let screen = model(host: host)
        await screen.load()
        await screen.stopCaptions()
        #expect(host.log == ["stop"])
        #expect(host.soundsKept == 1)
        #expect(!host.retryLinedUp)
        screen.start()
        await screen.runFinished()
        await screen.close()
        #expect(host.starts == 1)
        #expect(host.captionsPhase == .listening)
    }

    @Test("a failure nothing retries is left alone")
    func failureWithoutRetry() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = failedPhase
        host.soundAlertsOn = true
        let screen = model(host: host)
        await screen.load()
        await screen.stopCaptions()
        #expect(host.log.isEmpty)
        #expect(!host.heldForRecording)
        screen.start()
        await screen.runFinished()
        await screen.close()
        #expect(host.starts == 0)
        #expect(host.captionsPhase == failedPhase)
    }

    @Test("a start stopped for the recording is not brought back when the person stopped captions meanwhile")
    func stoppedMeanwhileStaysOff() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = loadingPhase
        let screen = model(host: host)
        await screen.load()
        await screen.stopCaptions()
        screen.start()
        host.heldForRecording = false
        await screen.runFinished()
        await screen.close()
        #expect(host.starts == 0)
        #expect(host.captionsPhase == .idle)
    }

    @Test("a start stopped for the recording is not started twice when the person started captions meanwhile")
    func startedMeanwhileNotTwice() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = loadingPhase
        let screen = model(host: host)
        await screen.load()
        await screen.stopCaptions()
        screen.start()
        host.heldForRecording = false
        host.captionsPhase = .listening
        await screen.runFinished()
        await screen.close()
        await screen.close()
        #expect(host.starts == 0)
        #expect(host.captionsPhase == .listening)
    }

    @Test("leaving while the captions stop is still running leaves no hold behind")
    func closeDuringStopLeavesNoHold() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = loadingPhase
        let screen = model(host: host)
        await screen.load()
        host.duringStop = { await screen.close() }
        await screen.stopCaptions()
        #expect(!host.heldForRecording)
    }

    @Test("leaving while the captions stop is still running brings back captions that were only stopped for the recording")
    func closeDuringStopStillComesBack() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = loadingPhase
        let screen = model(host: host)
        await screen.load()
        host.duringStop = { await screen.close() }
        await screen.stopCaptions()
        #expect(host.starts == 1)
        #expect(host.captionsPhase == .listening)
        #expect(!host.heldForRecording)
    }

    @Test("a second Stop captions tap during the first stop does not cancel the comeback when leaving")
    func doubleStopThenCloseComesBack() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = loadingPhase
        let screen = model(host: host)
        await screen.load()
        host.duringStop = {
            host.duringStop = nil
            await screen.stopCaptions()
            await screen.close()
        }
        await screen.stopCaptions()
        #expect(host.log == ["stop"])
        #expect(host.starts == 1)
        #expect(host.captionsPhase == .listening)
        #expect(!host.heldForRecording)
    }

    @Test("a later Stop captions tap after the person started captions again stops them again for the recording")
    func laterStopHandsOverAgain() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = loadingPhase
        let screen = model(host: host)
        await screen.load()
        await screen.stopCaptions()
        host.heldForRecording = false
        host.captionsPhase = loadingPhase
        await screen.stopCaptions()
        #expect(host.log == ["stop", "stop"])
        #expect(host.captionsPhase == .idle)
        #expect(host.heldForRecording)
        await screen.close()
        #expect(host.starts == 1)
        #expect(host.captionsPhase == .listening)
        #expect(!host.heldForRecording)
    }

    @Test("a later Stop captions tap after the person resumed paused captions pauses them again and they come back")
    func laterStopPausesAgain() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = .listening
        let screen = model(host: host)
        await screen.load()
        await screen.stopCaptions()
        #expect(host.captionsPhase == .paused)
        host.heldForRecording = false
        host.captionsPhase = .listening
        await screen.stopCaptions()
        #expect(host.toggles == 2)
        #expect(host.captionsPhase == .paused)
        #expect(host.heldForRecording)
        await screen.close()
        #expect(host.toggles == 3)
        #expect(host.captionsPhase == .listening)
        #expect(!host.heldForRecording)
    }

    @Test("a second Stop captions tap while the hand-over is still in place does nothing")
    func secondStopWhileHeldDoesNothing() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = .listening
        let screen = model(host: host)
        await screen.load()
        await screen.stopCaptions()
        await screen.stopCaptions()
        #expect(host.toggles == 1)
        #expect(host.captionsPhase == .paused)
        await screen.close()
        #expect(host.captionsPhase == .listening)
    }

    @Test("stopping captions from outside while sounds-only is being set up keeps them off")
    func stoppedDuringSoundsWaitStaysOff() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = loadingPhase
        host.soundAlertsOn = true
        let screen = model(host: host)
        await screen.load()
        host.duringKeepSounds = {
            host.heldForRecording = false
            host.captionsPhase = .idle
        }
        await screen.stopCaptions()
        #expect(!host.heldForRecording)
        screen.start()
        await screen.runFinished()
        await screen.close()
        #expect(host.starts == 0)
        #expect(host.captionsPhase == .idle)
    }

    @Test("sounds-only that does not take falls back to the plain pause")
    func soundsOnlyFallsBack() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = .listening
        host.soundAlertsOn = true
        host.soundsOnlyTakes = false
        let screen = model(host: host)
        await screen.load()
        await screen.stopCaptions()
        #expect(host.captionsPhase == .paused)
        #expect(host.toggles == 1)
    }

    @Test("captions failed with a retry lined up count as running, and Stop ends them instead of pausing")
    func retryLinedUpIsStopped() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.retryLinedUp = true
        let transcriber = RecordingTranscriberFake()
        let screen = model(host: host, transcriber: transcriber)
        await screen.load()
        #expect(ready(screen)?.captionsRunning == true)
        screen.start()
        #expect(transcriber.requests.isEmpty)
        await screen.stopCaptions()
        #expect(host.log == ["stop"])
        #expect(host.toggles == 0)
        #expect(ready(screen)?.captionsRunning == false)
        screen.start()
        await screen.runFinished()
        #expect(transcriber.requests.count == 1)
        await screen.close()
    }

    @Test("a retry lined up after the page was drawn is caught when Start is tapped")
    func lateRetryCaughtAtStart() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        let transcriber = RecordingTranscriberFake()
        let screen = model(host: host, transcriber: transcriber)
        await screen.load()
        #expect(ready(screen)?.captionsRunning == false)
        host.retryLinedUp = true
        screen.start()
        #expect(transcriber.requests.isEmpty)
        #expect(ready(screen)?.captionsRunning == true)
        #expect(!host.log.contains("hold"))
        await screen.close()
    }

    @Test("a cancelled run lets captions go, once")
    func cancelledRunLetsGo() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        let gate = RecordingTestGate()
        let transcriber = RecordingTranscriberFake { _, _ in
            await gate.wait()
            return .cancelled
        }
        let screen = model(host: host, transcriber: transcriber)
        await screen.load()
        screen.start()
        #expect(await recordingWaitUntil { transcriber.requests.count == 1 })
        screen.stop()
        await gate.open()
        await screen.runFinished()
        await screen.close()
        #expect(host.log.filter { $0 == "let go" }.count == 1)
    }

    @Test("closing the screen mid-run lets captions go only once the run has really ended")
    func closeWaitsForTheRun() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        let gate = RecordingTestGate()
        let transcriber = RecordingTranscriberFake { _, _ in
            await gate.wait()
            return .cancelled
        }
        let screen = model(host: host, transcriber: transcriber)
        await screen.load()
        screen.start()
        #expect(await recordingWaitUntil { transcriber.requests.count == 1 })
        let closing = Task { await screen.close() }
        for _ in 0..<50 { await Task.yield() }
        #expect(!host.log.contains("let go"), "captions were let go while the run still held its model")
        await gate.open()
        await closing.value
        #expect(host.log.filter { $0 == "let go" }.count == 1)
    }

    @Test("a recording stopped while captions' model was still loading never loads its own")
    func stoppedWhileWaitingOut() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        let transcriber = RecordingTranscriberFake()
        let screen = model(host: host, transcriber: transcriber)
        host.duringWaitOut = { screen.stop() }
        await screen.load()
        screen.start()
        await screen.runFinished()
        #expect(transcriber.requests.isEmpty)
        #expect(host.log == ["hold", "wait out load", "let go"])
        guard case .ready = screen.state else {
            Issue.record("\(screen.state)")
            return
        }
    }

    @Test("captions the person paused themselves are left paused")
    func pausedByThePerson() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = .paused
        let screen = model(host: host)
        await screen.load()
        await screen.stopCaptions()
        screen.start()
        await screen.runFinished()
        await screen.close()
        #expect(host.toggles == 0)
        #expect(host.captionsPhase == .paused)
    }

    @Test("captions come back when the text is done, with the screen still open")
    func comesBackWhenDone() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = .listening
        let screen = model(host: host)
        await screen.load()
        await screen.stopCaptions()
        #expect(host.heldForRecording)
        screen.start()
        await screen.runFinished()
        guard case .done = screen.state else {
            Issue.record("\(screen.state)")
            return
        }
        #expect(host.captionsPhase == .listening)
        #expect(!host.heldForRecording)
        #expect(host.log == ["hold", "wait out load", "let go"])
        await screen.close()
    }

    @Test("closing after the comeback resumes or stops nothing a second time")
    func closeAfterComebackDoesNothing() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = loadingPhase
        let screen = model(host: host)
        await screen.load()
        await screen.stopCaptions()
        screen.start()
        await screen.runFinished()
        #expect(host.starts == 1)
        let logBefore = host.log
        await screen.close()
        await screen.close()
        #expect(host.starts == 1)
        #expect(host.toggles == 1)
        #expect(host.log == logBefore)
        #expect(host.captionsPhase == .listening)
        #expect(!host.heldForRecording)
    }

    @Test("a second run on the same screen holds captions again and gives them back again")
    func secondRunHoldsAgain() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = .listening
        let transcriber = RecordingTranscriberFake { _, _ in .cancelled }
        let screen = model(host: host, transcriber: transcriber)
        await screen.load()
        await screen.stopCaptions()
        screen.start()
        await screen.runFinished()
        #expect(host.captionsPhase == .listening)
        #expect(ready(screen)?.captionsRunning == true)
        await screen.stopCaptions()
        #expect(host.captionsPhase == .paused)
        #expect(host.heldForRecording)
        screen.start()
        await screen.runFinished()
        #expect(host.log.filter { $0 == "hold" }.count == 2)
        #expect(host.log.filter { $0 == "let go" }.count == 2)
        #expect(host.captionsPhase == .listening)
        #expect(!host.heldForRecording)
        #expect(host.toggles == 4)
        await screen.close()
        #expect(host.toggles == 4)
    }

    @Test("a stop by the person during the run keeps captions off after it")
    func personsStopDuringRunStaysOff() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = .listening
        let gate = RecordingTestGate()
        let transcriber = RecordingTranscriberFake { _, _ in
            await gate.wait()
            return .finished(lines: [], endMissing: false)
        }
        let screen = model(host: host, transcriber: transcriber)
        await screen.load()
        await screen.stopCaptions()
        screen.start()
        #expect(await recordingWaitUntil { transcriber.requests.count == 1 })
        await host.stopCaptions()
        await gate.open()
        await screen.runFinished()
        #expect(host.captionsPhase == .idle)
        #expect(host.starts == 0)
        #expect(!host.heldForRecording)
        await screen.close()
        #expect(host.captionsPhase == .idle)
        #expect(host.starts == 0)
    }

    @Test("a cancelled run gives captions back with the screen still open")
    func cancelGivesBack() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = .listening
        let gate = RecordingTestGate()
        let transcriber = RecordingTranscriberFake { _, _ in
            await gate.wait()
            return .cancelled
        }
        let screen = model(host: host, transcriber: transcriber)
        await screen.load()
        await screen.stopCaptions()
        screen.start()
        #expect(await recordingWaitUntil { transcriber.requests.count == 1 })
        screen.stop()
        await gate.open()
        await screen.runFinished()
        #expect(ready(screen) != nil)
        #expect(host.captionsPhase == .listening)
        #expect(!host.heldForRecording)
        await screen.close()
        #expect(host.toggles == 2)
    }

    @Test("a failed run gives captions back with the screen still open")
    func failureGivesBack() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = .listening
        let transcriber = RecordingTranscriberFake { _, _ in .failed(.couldNotRead) }
        let screen = model(host: host, transcriber: transcriber)
        await screen.load()
        await screen.stopCaptions()
        screen.start()
        await screen.runFinished()
        guard case .failed = screen.state else {
            Issue.record("\(screen.state)")
            return
        }
        #expect(host.captionsPhase == .listening)
        #expect(!host.heldForRecording)
        await screen.close()
        #expect(host.toggles == 2)
    }

    @Test("Start cannot begin another run while captions are still resuming")
    func noSecondRunWhileResuming() async throws {
        let host = RecordingHostFake()
        host.installed = [recommended]
        host.captionsPhase = .listening
        let transcriber = RecordingTranscriberFake { _, _ in .cancelled }
        let screen = model(host: host, transcriber: transcriber)
        await screen.load()
        await screen.stopCaptions()
        host.duringToggle = {
            host.duringToggle = nil
            screen.start()
        }
        screen.start()
        await screen.runFinished()
        #expect(transcriber.requests.count == 1)
        #expect(host.log.filter { $0 == "hold" }.count == 1)
        await screen.close()
    }

    // Captions turned up to 64 for weak eyes, the recording's text was read
    // back at the body size, a quarter of that, unlike a saved line in History.
    @Test("the recording's lines are sized as saved lines in History: seven tenths of the captions the person chose, never below the body text")
    func linesFollowTheCaptionSize() {
        let viewModel = LiveCaptionViewModel(
            settingsStore: SettingsStore(fileURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("ozen-transcribe-size-test-\(UUID()).json")),
            pipeline: CaptionPipeline(
                audio: FakeAudioCapturer(),
                engineFactory: { settings in FakeEngine(kind: settings.engine) },
                embedder: FakeEmbedder()
            )
        )
        let file = RecordingFile(url: URL(fileURLWithPath: "/tmp/Voice 12.m4a"), displayName: "Voice 12.m4a", cleanups: [])
        let screen = TranscribeRecordingModel(file: file, host: LiveRecordingHost(viewModel: viewModel), transcriber: RecordingTranscriberFake(), awake: RecordingAwakeFake())
        viewModel.display.fontSize = DisplayPreferences.maximumFontSize
        #expect(screen.lineSize(bodySize: 17) == DisplayPreferences.savedLineSize(captionSize: DisplayPreferences.maximumFontSize, bodySize: 17))
        #expect(screen.lineSize(bodySize: 17) > 17)
        viewModel.display.fontSize = DisplayPreferences.minimumFontSize
        #expect(screen.lineSize(bodySize: 17) == 17)
        #expect(screen.lineSize(bodySize: 53) == 53)
    }
}
