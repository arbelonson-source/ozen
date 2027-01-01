#if DEBUG
import Foundation
import SwiftUI
import OzenKit
import OzenPlatform

@MainActor
enum VoiceOverWalkFixtures {
    static var steps: Set<String> {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-uiTestWalk"), flag + 1 < arguments.count else { return [] }
        return Set(arguments[flag + 1].split(separator: ",").map(String.init))
    }

    static func logAnnouncement(_ text: String, posted: Bool) {
        log((posted ? "posted: " : "skipped, VoiceOver off: ") + text)
    }

    static func logFocus(_ text: String) {
        log("focused: " + text)
    }

    static func logTime(_ event: String) {
        log("at \(Int(Date().timeIntervalSince1970 * 1000)) ms: \(event)")
    }

    private static func footprintMegabytes() -> Double {
        Double(DeviceMemory.footprintBytes() ?? 0) / 1_048_576
    }

    private static func seedLongLecture(into viewModel: LiveCaptionViewModel) {
        guard let text = ProcessInfo.processInfo.environment["OZEN_LONG_LECTURE"], let lecture = try? LongLecture(recipe: Data(text.utf8)) else {
            log("lecture: no recipe")
            return
        }
        var record = lecture.record()
        let shift = Date().timeIntervalSince1970 - 4 * 3_600 - record.startedAt
        record.startedAt += shift
        record.endedAt = record.endedAt.map { $0 + shift }
        record.segments = record.segments.map { line in
            var moved = line
            moved.startTimestamp += shift
            return moved
        }
        record.title = "Lecture seven fourteen"
        _ = try? viewModel.historyStore.save(record)
        log("lecture first: \(record.segments.first?.text ?? "")")
        log("lecture last: \(record.segments.last?.text ?? "")")
        log("lecture words: \(lecture.nearEndWord) \(lecture.absentWord)")
        Task { @MainActor in
            while !Task.isCancelled {
                log(String(format: "memory MB: %.1f", footprintMegabytes()))
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private static func log(_ entry: String) {
        guard let path = ProcessInfo.processInfo.environment["OZEN_ANNOUNCEMENT_LOG"] else { return }
        let url = URL(fileURLWithPath: path)
        let line = Data((entry.replacingOccurrences(of: "\n", with: " ") + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
            try? handle.close()
        } else {
            try? line.write(to: url)
        }
    }

    static func apply(to viewModel: LiveCaptionViewModel) {
        let steps = steps
        if steps.contains("homeOutOfDate") {
            viewModel.seedOutOfDateHomeServerForScreenshots()
        }
        if steps.contains("installExpiry") {
            InstallExpiryStatus.shared.seedForScreenshots(expiresAt: Date().addingTimeInterval(20 * 3_600))
        }
        if steps.contains("searchControls") {
            var record = longConversation()
            for index in record.segments.indices where index.isMultiple(of: 10) {
                record.segments[index].text = "714"
            }
            _ = try? viewModel.historyStore.save(record)
        }
        if steps.contains("longHistory") {
            _ = try? viewModel.historyStore.save(longConversation())
        }
        if steps.contains("lectureHistory") {
            seedLongLecture(into: viewModel)
        }
        if steps.contains("savedVoices") {
            viewModel.seedSavedVoicesForScreenshots([tr("דנה", "Dana"), tr("דנה אברהמי", "Dana Abrahami")])
        }
        if steps.contains("spokenAmharic") {
            viewModel.seedSpokenLanguageForScreenshots(.amharic)
        }
        if steps.contains("spokenHindi") {
            viewModel.seedSpokenLanguageForScreenshots(.hindi, model: "small")
        }
        if steps.contains("spokenArabic") {
            viewModel.seedSpokenLanguageForScreenshots(.arabic)
        }
        if steps.contains("yellowTheme") {
            viewModel.display.theme = .highContrast
        }
        if steps.contains("speakerReflow") {
            viewModel.display.fontSize = 64
            for number in 1...12 {
                viewModel.pipeline.addLineForScreenshots("Now serving ticket \(number).")
            }
            viewModel.pipeline.addLineForScreenshots("Please wait here.", newSpeaker: true)
        }
        takeStepsOnDemand(viewModel)
        let later = steps.intersection(["alarm", "monoxideAlarm", "keyword", "microphoneDrop", "repeatNotHeard", "backupOffer", "secureLinkFailed", "homeBusy"])
        guard !later.isEmpty else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            if later.contains("microphoneDrop") { viewModel.pipeline.loseMicrophoneForScreenshots() }
            if later.contains("repeatNotHeard") { viewModel.seedRepeatNotHeardForScreenshots() }
            if later.contains("keyword") { viewModel.pipeline.hearKeywordForScreenshots() }
            if later.contains("backupOffer") { viewModel.backupOfferedAfterPairing = true }
            if later.contains("secureLinkFailed") { viewModel.pipeline.failSecureLinkForScreenshots() }
            if later.contains("alarm") { viewModel.pipeline.hearSoundForScreenshots("smoke_detector") }
            if later.contains("monoxideAlarm") { viewModel.pipeline.hearSoundForScreenshots("carbon_monoxide_alarm") }
            if later.contains("homeBusy") { viewModel.pipeline.failHomeBusyForScreenshots() }
        }
    }

    /// Takes a step at the moment the test asks for it, once the screen it
    /// needs is up: the test writes the step's name into a file, and it is
    /// removed when the step is taken.
    private static func takeStepsOnDemand(_ viewModel: LiveCaptionViewModel) {
        guard let path = ProcessInfo.processInfo.environment["OZEN_STEP_FILE"] else { return }
        Task { @MainActor in
            while !Task.isCancelled {
                if let step = try? String(contentsOfFile: path, encoding: .utf8) {
                    switch step {
                    case "alarm": viewModel.pipeline.hearSoundForScreenshots("smoke_detector")
                    case "nameLastSpeaker":
                        let name = "Main entrance reception and patient liaison office at the North Wing rehabilitation and outpatient surgery centre"
                        if let last = viewModel.segments.last, viewModel.nameSpeaker(of: last, name: name) {
                            log("named last speaker")
                        }
                    case "startCaptions": PendingAppAction.shared.post(.startCaptions)
                    case "showBigText": PendingAppAction.shared.post(.showBigText)
                    case "sharedRecording": RecordingScreenPresenter.openSeededForScreenshots(viewModel: viewModel)
                    default: log("unknown step: \(step)")
                    }
                    try? FileManager.default.removeItem(atPath: path)
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    static func recordingModel(_ viewModel: LiveCaptionViewModel, partway: Bool) -> TranscribeRecordingModel {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("walk.m4a")
        let file = RecordingFile(url: url, displayName: tr("בוקר טוב, איך ישנת הלילה?", "Good morning, how did you sleep?"), cleanups: [])
        let model = TranscribeRecordingModel(file: file, host: LiveRecordingHost(viewModel: viewModel))
        model.seedForScreenshots(partway: partway)
        return model
    }

    private static func longConversation() -> TranscriptSessionRecord {
        let start = Date().timeIntervalSince1970 - 7_200
        let names = [tr("דנה", "Dana"), tr("דנה אברהמי", "Dana Abrahami")]
        let segments = (0..<120).map { index in
            SavedSegment(
                id: UUID(),
                text: index % 10 == 0
                    ? tr(
                        "די טוב, תודה. יש לי תור לרופא ב־10:30, ואני צריכה לקחת שני כדורים לפני כן.",
                        "Pretty good, thanks. I have a doctor’s appointment at 10:30 and I need to take two pills before."
                    )
                    : tr("אני יכולה לקחת אותך, אין בעיה.", "I can take you, no problem."),
                speakerName: names[(index / 3) % 2],
                speakerClusterID: (index / 3) % 2,
                startTimestamp: start + Double(index * 20),
                isCommitted: true,
                isStarred: index == 4,
                confidence: index == 10 ? 0.2 : 0.9
            )
        }
        return TranscriptSessionRecord(
            startedAt: start,
            endedAt: start + 2_400,
            engine: .whisperKit,
            modelVariant: "large-v3-v20240930_626MB",
            inputName: nil,
            segments: segments,
            title: tr("בוקר טוב, איך ישנת הלילה?", "Good morning, how did you sleep?")
        )
    }
}

struct VoiceOverWalkRecordingScreen: View {
    @State private var model: TranscribeRecordingModel

    init(viewModel: LiveCaptionViewModel) {
        let model = VoiceOverWalkFixtures.recordingModel(viewModel, partway: VoiceOverWalkFixtures.steps.contains("recordingPartway"))
        _model = State(initialValue: model)
    }

    var body: some View {
        NavigationStack {
            TranscribeRecordingView(model: model, onClose: {})
        }
    }
}
#endif
