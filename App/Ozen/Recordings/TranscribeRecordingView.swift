import SwiftUI
import OzenKit

/// Turns one recording or video into text, on this phone. From History it
/// is pushed onto the stack; handed a file from outside, it sits in a sheet
/// of its own and `onClose` is how it leaves.
struct TranscribeRecordingView: View {
    @Bindable var model: TranscribeRecordingModel
    var onClose: (() -> Void)?
    @State private var confirmingLeave = false
    @Environment(\.dismiss) private var dismiss
    /// The Start button vanishes with the form it sits in; VoiceOver is
    /// moved to the progress that replaces it instead of being left on
    /// nothing.
    @AccessibilityFocusState private var progressFocused: Bool
    @ScaledMetric(relativeTo: .body) private var bodySize: Double = 17

    var body: some View {
        content
            .navigationTitle(tr("המרת הקלטה לטקסט", "Transcribe a recording"))
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(model.state.keepsItsScreen)
            .interactiveDismissDisabled(model.state.keepsItsScreen)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Group {
                        if model.isWorking {
                            Button(tr("עצירה", "Stop")) { model.confirmingStop = true }
                                .accessibilityIdentifier("transcribeStopButton")
                        } else if model.state.leavingLosesText {
                            Button(tr("סגירה", "Close")) { confirmingLeave = true }
                                .accessibilityIdentifier("transcribeCloseButton")
                        } else if let onClose {
                            Button(tr("סגירה", "Close"), action: onClose)
                        }
                    }
                    .buttonStyle(OzenButtonStyle(kind: .toolbar))
                    .fixedSize()
                }
            }
            .task { await model.load() }
            .onChange(of: model.state) { previous, state in
                if case .working = state, case .ready = previous {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(300))
                        progressFocused = true
                    }
                } else if let text = state.announcement(after: previous) {
                    Announcement.post(text)
                }
            }
            .onAppear { RecordingOnScreen.shared.appeared(model, leave: leave) }
            .onDisappear {
                RecordingOnScreen.shared.disappeared(model)
                Task { await model.close() }
            }
            .confirmationDialog(
                tr("לעצור את ההמרה לטקסט?", "Stop turning the recording into text?"),
                isPresented: $model.confirmingStop,
                titleVisibility: .visible
            ) {
                Button(tr("עצירה", "Stop"), role: .destructive, action: model.stop)
                Button(tr("להמשיך", "Keep going"), role: .cancel) {}
            } message: {
                Text(tr("הטקסט שכבר נוצר לא יישמר.", "What was already turned into text won’t be saved."))
            }
            .accessibilityIdentifier("transcribeRecordingScreen")
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .idle:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready(let ready):
            readyForm(ready)
        case .working(let working):
            workingList(working)
        case .done(let done):
            doneList(done)
        case .failed(let name, let problem):
            failedList(name: name, problem: problem)
        }
    }

    private func readyForm(_ ready: FileTranscription.Ready) -> some View {
        Form {
            Section {
                if let message = ready.interruption { Text(message) }
                Text(ready.name)
                    .font(.headline)
                if let seconds = ready.durationSeconds {
                    let spokenLength = ConversationStats.spokenDuration(seconds)
                    Text(tr("אורך: %1", "Length: %1", args: ["\(TranscriptFormats.clock(seconds))"]))
                        .accessibilityLabel(tr("אורך: %1", "Length: %1", args: ["\(spokenLength)"]))
                }
                Text(tr("ההקלטה נשארת בטלפון. שום דבר לא נשלח לשום מקום.", "The recording stays on this phone. Nothing is sent anywhere."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker(tr("שפת ההקלטה", "Language of the recording"), selection: Binding(get: { ready.language }, set: { model.setLanguage($0) })) {
                    ForEach(UILanguage.allCases, id: \.self) { language in
                        Text(language.spokenName).tag(language)
                    }
                }
                modelRow(ready)
            }
            if ready.captionsRunning {
                Section {
                    Text(tr("מודל אחד לא יכול לעבוד במקביל על כתוביות בזמן אמת ועל הקלטה. לעצור את הכתוביות?", "One model can’t run live captions and a recording at the same time. Stop the captions?"))
                    Button(tr("עצירת הכתוביות", "Stop captions")) {
                        Task { await model.stopCaptions() }
                    }
                } header: {
                    Text(tr("הכתוביות פועלות עכשיו", "Captions are on right now"))
                }
            }
            Section {
                Button {
                    model.start()
                } label: {
                    Text(ready.model == nil ? tr("הורדה והמרה לטקסט", "Download and transcribe") : tr("המרה לטקסט", "Transcribe"))
                        .frame(maxWidth: .infinity)
                }
                .disabled(ready.captionsRunning)
                .accessibilityIdentifier("transcribeStartButton")
            } footer: {
                Text(tr("הקלטה ארוכה לוקחת זמן. כדאי להשאיר את אוזן פתוחה ואת הטלפון בטעינה.", "A long recording takes a while. Keep Ozen open, and the phone charging."))
            }
        }
        .ozenRows()
    }

    @ViewBuilder
    private func modelRow(_ ready: FileTranscription.Ready) -> some View {
        if ready.installed.count > 1 {
            Picker(tr("מודל להמרה", "Model to use"), selection: Binding(get: { ready.model?.variant ?? "" }, set: { model.setModel($0) })) {
                ForEach(ready.installed) { option in
                    Text(option.displayName).tag(option.variant)
                }
            }
        } else if let chosen = ready.model {
            Text(tr("מודל: %1", "Model: %1", args: ["\(chosen.displayName)"]))
        } else {
            Text(tr(
                "אין בטלפון מודל לשפה %1. לפני ההמרה לטקסט, אוזן תוריד את ״%2״ (%3 MB).",
                "There is no model for %1 on this phone. Ozen will download “%2” (%3 MB) before turning the recording into text.",
                args: ["\(ready.language.spokenName)", "\(ready.toDownload.displayName)", "\(ready.toDownload.sizeMB)"]
            ))
        }
        if let note = PhoneModelLanguage.note(for: (ready.model ?? ready.toDownload).variant, language: ready.language) {
            Text(note)
                .accessibilityIdentifier("transcribeLanguageNote")
        }
    }

    private func workingList(_ working: FileTranscription.Working) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(working.stage.title)
                        .font(.headline)
                    if let fraction = working.fraction {
                        ProgressView(value: fraction)
                        Text("\(TranscriptionProgress.percent(fraction))%")
                            .monospacedDigit()
                    } else {
                        ProgressView()
                    }
                    if let left = working.timeLeftSeconds {
                        Text(TranscriptionProgress.timeLeftText(left))
                    }
                    Text(tr("מודל: %1", "Model: %1", args: ["\(working.model.displayName)"]))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityFocused($progressFocused)
                .accessibilityIdentifier("transcribeProgress")
            }
            if !working.lines.isEmpty {
                Section {
                    linesRows(working.lines, language: working.language)
                }
            }
        }
    }

    private func doneList(_ done: FileTranscription.Done) -> some View {
        List {
            Section {
                if done.stoppedBy != nil {
                    resultHeading(FileTranscription.Done.partialTitle, systemImage: "exclamationmark.triangle.fill")
                } else {
                    resultHeading(tr("ההקלטה הומרה לטקסט", "Recording turned into text"), systemImage: "checkmark.circle.fill")
                }
                Text(done.name)
                if done.history.keepsText {
                    Text(done.history.message)
                        .foregroundStyle(.secondary)
                } else {
                    Text(done.history.message)
                        .foregroundStyle(.readable(.orange))
                }
                if let notice = done.endNotice {
                    Text(notice)
                        .foregroundStyle(.readable(.orange))
                }
                if let problem = done.stoppedBy {
                    Text(FileTranscription.Done.stoppedPartwayMessage + " " + problem.message)
                        .foregroundStyle(.readable(.orange))
                }
            }
            Section {
                ShareLink(item: model.shareText) {
                    Label(tr("שיתוף כטקסט", "Share as text"), systemImage: "square.and.arrow.up")
                }
                if let subtitles = model.subtitlesURL {
                    ShareLink(item: subtitles) {
                        Label(tr("כתוביות (SRT)", "Subtitles (SRT)"), systemImage: "captions.bubble")
                    }
                }
            }
            Section {
                linesRows(done.lines, language: done.language)
            }
        }
        .ozenRows()
        .accessibilityIdentifier("transcribeDone")
        .confirmationDialog(
            tr("לסגור בלי לשתף את הטקסט?", "Close without sharing the text?"),
            isPresented: $confirmingLeave,
            titleVisibility: .visible
        ) {
            Button(tr("סגירה", "Close"), role: .destructive, action: leave)
            Button(tr("ביטול", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("הטקסט לא נשמר בשום מקום אחר, ולכן הוא יאבד.", "The text isn’t saved anywhere else, so it will be lost."))
        }
    }

    /// One heading for VoiceOver, so the headings rotor lands on the result
    /// and the icon is not read as "Selected" or "Warning".
    private func resultHeading(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isHeader)
    }

    private func leave() {
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }

    private func failedList(name: String, problem: FileTranscriptionProblem) -> some View {
        List {
            Section {
                Text(name)
                    .font(.headline)
                Label(problem.message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.readable(.orange))
            }
            if problem != .couldNotRead, problem != .noAudio {
                Section {
                    Button(tr("נסו שוב", "Try again")) {
                        Task { await model.load() }
                    }
                }
            }
        }
        .ozenRows()
    }

    private func linesRows(_ lines: [TranscribedLine], language: UILanguage) -> some View {
        let code = language.engineLanguageCode
        return ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
            VStack(alignment: .leading, spacing: 2) {
                Text(TranscriptFormats.clock(line.startSeconds))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(ConversationStats.spokenDuration(line.startSeconds))
                Text(CaptionSpeechText.label(before: "", caption: CaptionLayout.directed(line.text, languageCode: code), languageCode: code))
                    .font(.system(size: model.lineSize(bodySize: bodySize)))
            }
            .accessibilityElement(children: .combine)
        }
    }
}
