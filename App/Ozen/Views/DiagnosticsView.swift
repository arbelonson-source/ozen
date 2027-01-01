import SwiftUI
import UIKit
import OzenKit
import OzenPlatform

/// The numbers behind "it went quiet". Every counter the pipeline keeps,
/// plus device/app facts, with one button that copies it all as text so
/// it can be pasted into a message when asking for help.
struct DiagnosticsView: View {
    let viewModel: LiveCaptionViewModel
    @State private var copied = false
    /// Read once, and again after a mark: reading waits for the file.
    @State private var journalLines: [String] = []
    @State private var hasMarkedLines = false
    @State private var deleteFailed = false
    @State private var problemClips: [URL] = []
    /// Use the report's disk checks for the on-screen rows too. Checking
    /// the tokenizer reads and parses its whole file.
    @State private var report = ReportState()
    @State private var reportSentHome: Bool?
    @State private var sendingHome = false
    /// Whether iOS lets Ozen show notifications at all. The last send's
    /// own result can't say: with permission denied iOS drops every
    /// notification without reporting an error, so it read "OK" while no
    /// background alert was ever shown.
    @State private var notificationReach: NotificationReach?
    @State private var builtInRecognition: String?

    static func clipTitle(_ clip: URL) -> String {
        let stamp = clip.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "problem-", with: "")
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd-HHmmss"
        let when = parser.date(from: stamp).map { $0.formatted(inAppLanguage: .abbreviated, time: .standard) } ?? stamp
        return tr("הקלטה מ־%1", "Recording from %1", args: ["\(when)"])
    }

    private func reloadJournal() {
        journalLines = viewModel.journal?.reportLines(utcOffsetAt: DiagnosticsReport.utcOffset(at:)) ?? []
        hasMarkedLines = viewModel.hasMarkedCaptionLines
    }

    var body: some View {
        Form {
            Section {
                ShareLink(item: report.text, subject: Text(tr("דוח אבחון של אוזן", "Ozen diagnostics report"))) {
                    Label(tr("שליחת הדוח", "Send report"), systemImage: "square.and.arrow.up")
                }
                .disabled(!report.canShare)
                Button {
                    refreshReport()
                    PrivateClipboard.copy(report.text)
                    copied = true
                } label: {
                    Label(copied ? tr("הועתק", "Copied") : tr("העתקת הדוח", "Copy report"), systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                if viewModel.canSendReportToHomeServer {
                    Button {
                        refreshReport()
                        sendingHome = true
                        Task {
                            reportSentHome = await viewModel.sendReportToHomeServer(report.text)
                            sendingHome = false
                        }
                    } label: {
                        switch reportSentHome {
                        case true?:
                            Label(tr("הדוח נשמר במחשב בבית", "Saved on the home computer"), systemImage: "checkmark")
                        case false?:
                            Label(tr("המחשב בבית לא קיבל את הדוח. נסו שוב", "The home computer didn’t get it. Try again"), systemImage: "exclamationmark.triangle")
                        case nil:
                            Label(tr("שליחת הדוח למחשב בבית", "Send the report to the home computer"), systemImage: "desktopcomputer")
                        }
                    }
                    .disabled(sendingHome)
                }
            } footer: {
                // The report is text only: whoever helps her heard none of
                // the sound she marked, and nothing here said so.
                if !problemClips.isEmpty {
                    Text(tr("ההקלטות לא נשלחות עם הדוח. כדי לשלוח הקלטה, מקישים עליה ברשימה ״הקלטות של בעיות שסומנו״.", "Sound clips aren’t sent with the report. To send one, tap it under “Sound from marked problems”."))
                }
            }

            Section(tr("מצב", "Status")) {
                DiagnosticsRow(tr("שלב", "Stage"), stageText)
                if let failure = viewModel.phase.failure {
                    DiagnosticsRow(tr("פרטי תקלה", "Failure details"), failure.detail)
                }
                DiagnosticsRow(tr("מנוע פעיל", "Active engine"), viewModel.pipeline.activeEngineKind?.displayName ?? "—")
                DiagnosticsRow(tr("מודל Whisper", "Whisper model"), identifier: "diagnosticsWhisperModel", modelName)
                DiagnosticsRow(tr("שפה", "Language"), Localization.language.name(ofLanguageCode: viewModel.settings.languageCode))
            }

            DiagnosticsAudioSection(viewModel: viewModel)

            nearMissesSection

            DiagnosticsTranscriptionSection(viewModel: viewModel)

            Section(tr("התאוששות", "Recovery")) {
                DiagnosticsRow(tr("ניסיון חוזר אוטומטי", "Automatic retry"), retryText)
                DiagnosticsRow(tr("שיחת טלפון תופסת את האודיו", "Phone call is using the audio"), viewModel.isInterruptedBySystem ? tr("כן", "Yes") : tr("לא", "No"))
                DiagnosticsRow(tr("שמירת הגדרות", "Settings save"), viewModel.settingsSaveError == nil ? tr("תקינה", "Working") : tr("נכשלה", "Failed"))
                DiagnosticsRow(tr("שמירת שיחות", "Saving conversations"), viewModel.historySaveFailure == nil ? tr("תקינה", "Working") : tr("נכשלה", "Failed"))
                DiagnosticsRow(tr("התראות בטלפון", "Phone notifications"), notificationsText)
                DiagnosticsRow(tr("רטט להתראות", "Alert vibration"), Self.vibrationText)
                DiagnosticsRow(tr("חיבור לאינטרנט", "Internet connection"), DiagnosticsReport.describe(viewModel.pipeline.networkConditions))
            }

            Section {
                let events = viewModel.pipeline.eventLog.events.suffix(12)
                if events.isEmpty {
                    Text(tr("עוד לא קרה כלום", "Nothing has happened yet"))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(events.reversed().enumerated()), id: \.offset) { _, event in
                        logLine(event.reportLine(utcOffsetSeconds: DiagnosticsReport.utcOffset(at: event.at)))
                    }
                }
            } header: {
                Text(tr("אירועים אחרונים", "Recent events"))
            } footer: {
                Text(tr("החדשים ביותר למעלה. הדוח המועתק כולל את הרשימה המלאה.", "Newest at the top. The copied report includes the full list."))
            }

            Section {
                Button {
                    viewModel.markProblem()
                    reloadJournal()
                    problemClips = viewModel.problemAudio?.clips() ?? []
                    refreshReport()
                } label: {
                    Label(tr("לסמן בעיה עכשיו", "Mark a problem now"), systemImage: "exclamationmark.bubble")
                }
                ForEach(Array(journalLines.suffix(15).reversed().enumerated()), id: \.offset) { _, line in
                    logLine(line)
                }
                if hasMarkedLines {
                    Button(role: .destructive) {
                        deleteFailed = !viewModel.deleteMarkedCaptionLines()
                        reloadJournal()
                        refreshReport()
                    } label: {
                        Label(tr("מחיקת שורות הכתוביות שנשמרו כאן", "Delete the caption lines kept here"), systemImage: "trash")
                    }
                }
            } header: {
                Text(tr("יומן, כולל הפעלות קודמות", "Journal, previous runs included"))
            } footer: {
                Text(viewModel.saveHistory
                    ? tr("נשמר בטלפון גם כשהאפליקציה נסגרת, ונשלח רק עם הדוח. כשמסמנים בעיה נשמרות גם השורות האחרונות של הכתוביות.", "Kept on the phone even when the app closes, and sent only with the report. Marking a problem also keeps the last few caption lines.")
                    : tr("נשמר בטלפון גם כשהאפליקציה נסגרת, ונשלח רק עם הדוח.", "Kept on the phone even when the app closes, and sent only with the report."))
            }

            if !problemClips.isEmpty {
                Section {
                    ForEach(problemClips, id: \.self) { clip in
                        ShareLink(item: clip) {
                            Label(Self.clipTitle(clip), systemImage: "waveform")
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets { viewModel.problemAudio?.remove(problemClips[index]) }
                        problemClips = viewModel.problemAudio?.clips() ?? []
                    }
                } header: {
                    Text(tr("הקלטות של בעיות שסומנו", "Sound from marked problems"))
                } footer: {
                    Text(tr("כשמסמנים בעיה, 30 השניות האחרונות של הקול נשמרות בטלפון בלבד, כדי להשוות בין מה שנאמר למה שהוצג. נשמרות עד 5 הקלטות, והן נשלחות רק כשמקישים על אחת מהן. כדי למחוק, מחליקים.", "Marking a problem keeps the last 30 seconds of sound, on the phone only, to compare what was said with what was shown. Up to 5 are kept, and they’re sent only when you tap one. Swipe to delete."))
                }
            }

            Section(tr("מודל ומילים", "Model and words")) {
                DiagnosticsRow(tr("מצב המודל", "Model state"), report.modelState.map { Self.describe($0) } ?? "—")
                DiagnosticsRow(tr("טוקנייזר שמור", "Tokenizer cached"), report.tokenizerCached.map { $0 ? tr("כן", "Yes") : tr("לא (צריך אינטרנט פעם אחת)", "No (needs internet once)") } ?? "—")
                DiagnosticsRow(tr("שמות ומילים", "Names and words"), "\(viewModel.vocabulary.count)")
                DiagnosticsRow(tr("התראות על מילים", "Word alerts"), "\(viewModel.settings.keywordAlerts.filter(\.isEnabled).count)")
            }

            Section(tr("מכשיר", "Device")) {
                DiagnosticsRow(tr("טמפרטורה", "Temperature"), Self.describe(ProcessInfo.processInfo.thermalState))
                DiagnosticsRow(tr("מצב סוללה חלשה", "Low Power Mode"), ProcessInfo.processInfo.isLowPowerModeEnabled ? tr("פעיל", "On") : tr("כבוי", "Off"))
                DiagnosticsRow(tr("סוללה", "Battery"), DiagnosticsReport.batteryText)
                DiagnosticsRow(tr("מקום פנוי", "Free space"), DiagnosticsReport.freeSpaceText)
                DiagnosticsRow(tr("זיכרון", "Memory"), Self.memoryText)
                DiagnosticsRow(tr("דגם המכשיר", "Device model"), UIDevice.current.model)
                DiagnosticsRow("iOS", UIDevice.current.systemVersion)
                DiagnosticsRow(tr("אפליקציה", "App"), SettingsView.versionString)
                DiagnosticsRow(tr("ההתקנה תקפה עד", "Install valid until"), Self.installExpiryText)
            }
        }
        .alert(tr("המחיקה נכשלה", "Deletion failed"), isPresented: $deleteFailed) {
            Button(tr("סגירה", "Close"), role: .cancel) {}
        } message: {
            Text(tr("מה שלא נמחק עדיין שמור בטלפון. אפשר לנסות שוב.", "What wasn’t deleted is still saved on the phone. You can try again."))
        }
        .task {
            reloadJournal()
            problemClips = viewModel.problemAudio?.clips() ?? []
            loadLocalChecks()
            notificationReach = await AlertNotifier.shared.reach()
            builtInRecognition = await AppleSpeechEngine.onDeviceReport(languageCodes: ["he", viewModel.settings.languageCode])
            assembleReport()
            // "Send report" shares this text as it stands: kept current
            // while the screen is open, not frozen at the moment it opened.
            // The journal and the notification answer too, less often:
            // the journal is a file read.
            var ticks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                ticks += 1
                if ticks % 5 == 0 {
                    reloadJournal()
                    notificationReach = await AlertNotifier.shared.reach()
                }
                refreshReport()
            }
        }
        .accessibilityIdentifier("diagnosticsScreen")
        .navigationTitle(tr("אבחון", "Diagnostics"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private let store = WhisperModelStore()

    /// The status button's own words. The report keeps the English names.
    private var stageText: String {
        PhasePresentation(
            phase: viewModel.phase,
            engine: viewModel.pipeline.activeEngineKind,
            interruptedBySystem: viewModel.isInterruptedBySystem,
            scheduledRetry: viewModel.pipeline.scheduledRetry,
            pausedForSpeech: viewModel.captionsHeldForSpeech,
            spokenLanguage: viewModel.settings.spokenLanguage,
            soundsOnly: viewModel.isListeningForSoundsOnly,
            pausedForRecording: viewModel.captionsHeldForRecording
        ).title
    }

    private var modelName: String {
        let variant = viewModel.settings.whisperModelVariant
        return WhisperModelCatalog.option(for: variant)?.displayName ?? variant
    }

    private func logLine(_ line: String) -> some View {
        Text(line)
            .font(.subheadline.monospaced())
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, .leftToRight)
    }

    private var notificationsText: String {
        NotificationReachText.summary(notificationReach, working: AlertNotifier.shared.lastFailure == nil)
    }

    private var retryText: String {
        guard let retry = viewModel.pipeline.scheduledRetry else { return "—" }
        let seconds = max(0, Int((retry.at - Date().timeIntervalSince1970).rounded()))
        return tr("ניסיון %1, בעוד %2 שנ׳", "Attempt %1, in %2 s", args: ["\(retry.attempt)", "\(seconds)"])
    }

    private static var installExpiryText: String {
        guard let date = InstallExpiryStatus.shared.expiresAt else { return "—" }
        return date.formatted(inAppLanguage: .abbreviated, time: .shortened)
    }

    private static var vibrationText: String {
        let player = AlertHapticPlayer.shared
        guard player.supportsHaptics else { return tr("לא נתמך במכשיר הזה", "Not supported on this device") }
        return player.lastFailure == nil ? tr("תקין", "Working") : tr("נכשל, ולכן משתמשים ברטט רגיל", "Failed, using standard vibration instead")
    }

    /// "812 MB in use · 1.9 GB more": what the app uses, and how much more
    /// iOS lets it have before ending it.
    private static var memoryText: String {
        var parts: [String] = []
        if let used = DeviceMemory.footprintBytes() { parts.append(tr("%1 בשימוש", "%1 in use", args: ["\(DiagnosticsReport.format(bytes: used))"])) }
        if let left = DeviceMemory.availableBytes() { parts.append(tr("עוד %1", "%1 more", args: ["\(DiagnosticsReport.format(bytes: left))"])) }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    static func describe(_ state: ModelFolderState) -> String {
        switch state {
        case .missing: return tr("לא הורד", "Not downloaded")
        case .partial: return tr("ההורדה נקטעה", "Download interrupted")
        case .unverified: return tr("מותקן (לא אומת)", "Installed (unverified)")
        case .verified: return tr("מותקן", "Installed")
        }
    }

    static func describe(_ thermal: ProcessInfo.ThermalState) -> String {
        switch thermal {
        case .nominal: return tr("רגיל", "Normal")
        case .fair: return tr("מתחמם", "Warm")
        case .serious: return tr("חם · הכתוביות מאטות", "Hot · captions are slowing down")
        case .critical: return tr("חם מאוד · הכתוביות מאטות מאוד", "Very hot · captions are slowing a lot")
        @unknown default: return tr("לא ידוע", "Unknown")
        }
    }

    @MainActor
    struct ReportState {
        var modelState: ModelFolderState?
        var tokenizerCached: Bool?
        private(set) var text = ""
        var canShare: Bool { !text.isEmpty }

        mutating func assemble(viewModel: LiveCaptionViewModel, journalLines: [String], notificationReach: NotificationReach?, builtInRecognition: String?) {
            guard let modelState, let tokenizerCached else { return }
            text = DiagnosticsReport(viewModel: viewModel, journalLines: journalLines, notificationReach: notificationReach, modelState: modelState, tokenizerCached: tokenizerCached, builtInRecognition: builtInRecognition).text
        }
    }

    private func loadLocalChecks() {
        report.modelState = store.state(of: viewModel.settings.whisperModelVariant)
        report.tokenizerCached = store.hasCachedTokenizer(for: viewModel.settings.whisperModelVariant)
    }

    private func assembleReport() {
        report.assemble(viewModel: viewModel, journalLines: journalLines, notificationReach: notificationReach, builtInRecognition: builtInRecognition)
    }

    private func refreshReport() {
        loadLocalChecks()
        assembleReport()
    }

    /// Alert sounds the classifier heard, but not surely enough to alert:
    /// tells "never heard the doorbell" from "heard it faintly".
    @ViewBuilder
    private var nearMissesSection: some View {
        let misses = viewModel.pipeline.soundNearMisses.recentFirst
        if !misses.isEmpty {
            Section {
                ForEach(misses, id: \.identifier) { miss in
                    DiagnosticsRow(
                        SoundEventCatalog.event(for: miss.identifier).map { SoundAlert(event: $0, confidence: miss.bestConfidence, timestamp: miss.lastHeardAt).spokenName } ?? miss.identifier,
                        "\(Int((miss.bestConfidence * 100).rounded()))% · \(Date(timeIntervalSince1970: miss.lastHeardAt).formatted(inAppLanguage: .omitted, time: .shortened))"
                    )
                }
            } header: {
                Text(tr("צלילים שנשמעו חלשים מדי בשביל התראה", "Sounds heard too faint to alert"))
            } footer: {
                Text(tr("התראה מופעלת רק כשהזיהוי בטוח לפחות ב־%1%. צליל שמופיע כאן נשמע, אבל היה רחוק או חלש מדי.", "An alert needs %1% confidence. A sound listed here was heard, but too far or too faint.", args: ["\(Int((viewModel.pipeline.soundAlertConfidence * 100).rounded()))"]))
            }
        }
    }

    /// The quiet, middle and loud ends of what the microphone heard, in
    /// Hebrew reading order: quiet first.
    static func levelsText(_ levels: AudioLevelHistogram) -> String {
        guard let quiet = levels.decibels(atFraction: 0.1),
              let middle = levels.decibels(atFraction: 0.5),
              let loud = levels.decibels(atFraction: 0.9)
        else { return "—" }
        return tr("שקט %1 · בינוני %2 · חזק %3", "quiet %1 · mid %2 · loud %3", args: ["\(quiet)", "\(middle)", "\(loud)"])
    }
}

// Only these sections need to redraw on every audio chunk. The level
// changes even more frequently and has its own observation scope.
private struct DiagnosticsAudioSection: View {
    let viewModel: LiveCaptionViewModel

    var body: some View {
        let stats = viewModel.stats
        Section(tr("אודיו", "Audio")) {
            DiagnosticsRow(tr("מיקרופון נבחר", "Selected microphone"), viewModel.selectedInput?.portName ?? "—")
            DiagnosticsLevelRow(viewModel: viewModel)
            DiagnosticsRow(tr("מיקרופונים זמינים", "Available microphones"), "\(viewModel.availableInputs.count)")
            ForEach(viewModel.availableInputs) { input in
                Text("\(input.portName) · \(MicPickerView.typeName(for: input.portType))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            DiagnosticsRow(tr("חבילות אודיו", "Audio chunks"), "\(stats.audioChunksReceived)")
            DiagnosticsRow(tr("שניות אודיו", "Audio seconds"), NumberText.decimal(stats.audioSecondsReceived, places: 1))
            DiagnosticsRow(tr("החלפות מיקרופון", "Microphone changes"), "\(stats.inputChanges)")
            DiagnosticsRow(tr("תקיעות מיקרופון", "Microphone stalls"), "\(stats.audioStalls)")
            DiagnosticsRow(tr("רמות קול (dBFS)", "Sound levels (dBFS)"), DiagnosticsView.levelsText(stats.inputLevels))
            DiagnosticsRow(tr("נשמע כדיבור", "Sounded like speech"), stats.speechShare.map { String(format: "%.0f%%", $0 * 100) } ?? "—")
            DiagnosticsRow(tr("זיהוי צלילים", "Sound detection"), stats.soundDetectionRunning ? tr("פועל", "Running") : (viewModel.isListening ? tr("נעצר", "Stopped") : "—"))
        }
    }
}

private struct DiagnosticsLevelRow: View {
    let viewModel: LiveCaptionViewModel

    var body: some View {
        DiagnosticsRow(tr("עוצמה עכשיו", "Level now"), String(format: "%.0f%%", viewModel.inputLevel * 100))
            .wantsLiveInputLevel()
    }
}

private struct DiagnosticsTranscriptionSection: View {
    let viewModel: LiveCaptionViewModel

    var body: some View {
        let stats = viewModel.stats
        Section(tr("תמלול", "Transcription")) {
            DiagnosticsRow(tr("עדכונים מהמנוע", "Updates from engine"), "\(stats.tokensReceived)")
            DiagnosticsRow(tr("שורות שנסגרו", "Lines closed"), "\(stats.segmentsCommitted)")
            DiagnosticsRow(tr("שורות על המסך", "Lines on screen"), "\(viewModel.segments.count)")
            DiagnosticsRow(tr("עיכוב בכתוביות", "Caption lag"), stats.captionLagSeconds.map { tr("%1 שנ׳", "%1 s", args: ["\(NumberText.decimal($0, places: 1))"]) } ?? "—")
            DiagnosticsRow(tr("הפעלות מחדש", "Restarts"), "\(stats.engineRestarts)")
            DiagnosticsRow(tr("דוברים שזוהו", "Speakers identified"), "\(viewModel.pipeline.speakerClusters.count)")
            DiagnosticsRow(tr("דוברים חדשים מאז שהאפליקציה נפתחה", "New speakers since the app opened"), "\(stats.speakerClustersOpened)")
            if let started = stats.sessionStartedAt {
                DiagnosticsRow(tr("ההאזנה התחילה", "Listening started"), Date(timeIntervalSince1970: started).formatted(inAppLanguage: .omitted, time: .standard))
            }
        }
    }
}

/// Use both columns only when both strings fit. Long errors and large text
/// get the full row width for the reading.
private struct DiagnosticsRow: View {
    let label: String
    let value: String
    var identifier: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(_ label: String, identifier: String? = nil, _ value: String) {
        self.label = label
        self.value = value
        self.identifier = identifier
    }

    private var labelText: some View {
        Text(label)
            .accessibilityIdentifier(identifier.map { $0 + "Label" } ?? "")
    }

    private var valueText: some View {
        Text(value)
            .fontWeight(.medium)
            .monospacedDigit()
            .foregroundStyle(.primary)
            .textSelection(.enabled)
            .accessibilityIdentifier(identifier.map { $0 + "Value" } ?? "")
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 4) {
            labelText.accessibilitySortPriority(1)
            valueText
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            stacked.accessibilityElement(children: .contain)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    labelText.fixedSize()
                    Spacer(minLength: 0)
                    valueText.fixedSize()
                }
                stacked
            }
            // One stop: read apart, a right-to-left screen gave the value
            // before its name.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(value)
        }
    }
}
