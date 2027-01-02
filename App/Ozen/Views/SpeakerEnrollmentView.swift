import SwiftUI
import UIKit
import AVFAudio
import OzenKit

struct SpeakerEnrollmentView: View {
    let viewModel: LiveCaptionViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var editingName: Bool

    @State private var name = ""
    @State private var isRecording = false
    @State private var progress: Double = 0
    @State private var failed = false
    @State private var noMicrophone = false
    @State private var askingForMicrophone = false
    @State private var recording: Task<Void, Never>?

    private let targetSeconds = 30.0

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                enrollmentForm.onChange(of: isRecording) { _, started in
                    // Stop is last even when the controls are taller than the viewport.
                    proxy.scrollTo("recordingControls", anchor: started ? .bottom : .center)
                }
            }
            .navigationTitle(tr("דובר חדש", "New speaker"))
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(isRecording)
            .announcing(tr("מקליטים, אפשר לדבר עכשיו", "Recording, speak now"), whenTurningTrue: isRecording)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("ביטול", "Cancel")) {
                        recording?.cancel()
                        dismiss()
                    }
                    .buttonStyle(OzenButtonStyle(kind: .toolbar))
                }
            }
            .alert(tr("ההקלטה קצרה או שקטה מדי", "The recording is too short or too quiet"), isPresented: $failed) {
                Button(tr("אישור", "OK"), role: .cancel) {}
            } message: {
                Text(tr("לא הצלחנו להפיק טביעת קול. ודאו שהמיקרופון הנכון נבחר ושהאדם מדבר לאורך כל ההקלטה.", "A voiceprint couldn’t be made. Make sure the right microphone is selected and the person speaks throughout the recording."))
            }
        }
        .alert(tr("אין גישה למיקרופון", "No microphone access"), isPresented: $noMicrophone) {
            Button(tr("פתיחת הגדרות הטלפון", "Open the phone’s settings")) {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Button(tr("ביטול", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("כדי להקליט קול צריך גישה למיקרופון. אפשר לאשר אותה בהגדרות הטלפון.", "Recording a voice needs microphone access. You can allow it in the phone’s Settings."))
        }
    }

    private var enrollmentForm: some View {
        Form {
            Section(tr("שם", "Name")) {
                TextField(tr("לדוגמה: סבתא", "For example: Grandma"), text: $name)
                    .accessibilityLabel(tr("שם", "Name"))
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .focused($editingName)
                    .submitLabel(.done)
                    .onSubmit { editingName = false }
                    .frame(minHeight: 44)
                    .disabled(isRecording || askingForMicrophone)
            }

            Section {
                if !isRecording { instructions }
                recordingControls
                    .id("recordingControls")
                if isRecording { instructions }
            } header: {
                Text(tr("הקלטה", "Recording"))
            } footer: {
                VStack(alignment: .leading, spacing: 12) {
                    Text(tr("כדי לשפר את הזיהוי, הקליטו כל אדם 3–4 פעמים תחת אותו שם, בימים שונים ובמקומות שונים: בחדר שקט, כשהטלוויזיה פועלת ברקע ומהצד השני של החדר.", "For better recognition, record each person 3–4 times under the same name, on different days and in different places: a quiet room, with the TV on, from across the room."))
                    Text(tr("ההקלטה עצמה לא נשמרת — רק ״טביעת קול״ מספרית קצרה שממנה אי אפשר לשחזר את הדיבור.", "The recording itself isn’t saved — only a short numeric “voiceprint” that the speech can’t be reconstructed from."))
                }
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("speakerEnrollmentScreen")
    }

    private var instructions: some View {
        Text(tr("בקשו מהאדם לדבר בטבעיות, במרחק רגיל מהמיקרופון שנבחר. אם הפס לא זז כשמדברים, המיקרופון לא קולט כלום. הכתוביות וההתראות על צלילים מושהות בזמן ההקלטה.", "Ask the person to speak naturally, at a normal distance from the selected microphone. If the bar doesn’t move while the person speaks, the microphone isn’t hearing anything. Captions and sound alerts are paused during recording."))
            .font(.body)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var recordingControls: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !isRecording {
                Button(action: record) {
                    actionLabel(tr("הקלטה ושמירה (%1 שניות)", "Record and save (%1 seconds)", args: ["\(NumberText.numeral(Int(targetSeconds)))"]), systemImage: "record.circle")
                }
                .buttonStyle(OzenButtonStyle(kind: .main))
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || askingForMicrophone)
            } else {
                recordingProgress
                if progress < 1 {
                    LiveInputMeter(viewModel: viewModel)
                    Button(role: .destructive) {
                        recording?.cancel()
                    } label: {
                        actionLabel(tr("עצירה בלי לשמור", "Stop without saving"), systemImage: "stop.fill")
                    }
                    .buttonStyle(OzenButtonStyle(kind: .grey))
                }
            }
        }
        .buttonBorderShape(.roundedRectangle)
    }

    private var recordingProgress: some View {
        VStack(alignment: .leading, spacing: 10) {
            if progress >= 1 {
                HStack(spacing: 12) {
                    if !reduceMotion && !dynamicTypeSize.isAccessibilitySize {
                        ProgressView()
                            .accessibilityHidden(true)
                    }
                    Text(tr("שומרים את טביעת הקול…", "Saving the voiceprint…"))
                        .font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                SpeakerEnrollmentTime(fraction: progress, targetSeconds: targetSeconds)
                    .equatable()
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: Int(progress * targetSeconds))
            }
            SpeakerRecordingProgress(fraction: progress, targetSeconds: targetSeconds)
        }
    }

    private func actionLabel(_ title: String, systemImage: String) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                Text(title)
            } else {
                Text(title)
            }
        }
        .font(.headline)
        .multilineTextAlignment(.center)
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 44)
    }

    /// The Record button stays off while the phone asks for the microphone,
    /// so a second tap can't start a second recording over the first, and
    /// Cancel during the question stops the recording from starting after
    /// the screen has closed.
    private func record() {
        guard !askingForMicrophone, !isRecording else { return }
        editingName = false
        askingForMicrophone = true
        recording = Task {
            let allowed = await AVAudioApplication.requestRecordPermission()
            askingForMicrophone = false
            guard !Task.isCancelled else { return }
            if allowed {
                startRecording()
            } else {
                noMicrophone = true
            }
        }
    }

    private func startRecording() {
        isRecording = true
        progress = 0
        let speaker = name.trimmingCharacters(in: .whitespaces)
        recording = Task {
            let saved = await viewModel.enroll(
                name: speaker,
                seconds: targetSeconds
            ) { fraction in
                progress = fraction
            }
            isRecording = false
            if saved {
                Announcement.post(tr("הקול נשמר: %1", "Voice saved: %1", args: ["\(speaker)"]))
                dismiss()
            } else if !Task.isCancelled {
                failed = true
            }
        }
    }
}

private struct SpeakerRecordingProgress: View {
    let fraction: Double
    let targetSeconds: Double
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 10
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Color.primary.opacity(contrast == .increased ? 0.36 : 0.16)
                Rectangle()
                    .fill(Color.primary)
                    .frame(width: geometry.size.width * CGFloat(fraction))
                    .animation(reduceMotion ? nil : .linear(duration: 0.08), value: fraction)
                ForEach(1..<max(1, Int(targetSeconds / 5)), id: \.self) { interval in
                    Circle()
                        .fill(Color(uiColor: .secondarySystemGroupedBackground))
                        .frame(width: 3, height: 3)
                        .position(x: geometry.size.width * CGFloat(interval * 5) / CGFloat(targetSeconds), y: geometry.size.height / 2)
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: min(16, max(10, height)))
        .accessibilityHidden(true)
    }
}

struct SpeakerEnrollmentTime: View, Equatable {
    private let elapsed: Int
    private let total: Int

    init(fraction: Double, targetSeconds: Double) {
        elapsed = Int(fraction * targetSeconds)
        total = Int(targetSeconds)
    }

    var spokenTime: String {
        tr("%1 מתוך %2", "%1 of %2", args: ["\(ConversationStats.secondsText(elapsed))", "\(ConversationStats.secondsText(total))"])
    }

    private func timer(_ seconds: Int) -> Text {
        Text(tr("מקליטים… %1/%2 שניות", "Recording… %1/%2 seconds", args: ["\(NumberText.numeral(seconds))", "\(NumberText.numeral(total))"]))
    }

    var body: some View {
        // Reserve the final digit count so the controls stay put at 10 seconds.
        ZStack(alignment: .leading) {
            timer(total).hidden()
            timer(elapsed)
        }
        .font(.title3.weight(.semibold))
        .monospacedDigit()
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("הקלטה", "Recording"))
        .accessibilityValue(spokenTime)
    }
}
