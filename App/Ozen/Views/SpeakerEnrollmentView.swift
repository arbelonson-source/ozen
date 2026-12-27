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
                    if started { proxy.scrollTo("recordingControls") }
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
                    .submitLabel(.done)
                    .frame(minHeight: 44)
                    .disabled(isRecording || askingForMicrophone)
            }

            Section {
                Text(tr("בקשו מהאדם לדבר בטבעיות, במרחק רגיל מהמיקרופון שנבחר. אם הפס לא זז כשמדברים, המיקרופון לא קולט כלום. הכתוביות מושהות בזמן ההקלטה.", "Ask the person to speak naturally, at a normal distance from the selected microphone. If the bar doesn’t move while the person speaks, the microphone isn’t hearing anything. Captions are paused during recording."))
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                recordingControls
                    .id("recordingControls")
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
        .accessibilityIdentifier("speakerEnrollmentScreen")
    }

    private var recordingControls: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !isRecording {
                Button(action: record) {
                    actionLabel(tr("הקלטה ושמירה (%1 שניות)", "Record and save (%1 seconds)", args: ["\(NumberText.numeral(Int(targetSeconds)))"]), systemImage: "record.circle")
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || askingForMicrophone)
            } else if progress >= 1 {
                Text(tr("שומרים את טביעת הקול…", "Saving the voiceprint…"))
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if !reduceMotion {
                    ProgressView()
                        .accessibilityHidden(true)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    SpeakerEnrollmentTime(fraction: progress, targetSeconds: targetSeconds)
                    ProgressView(value: progress)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("עוצמת קליטה", "Input level"))
                        .font(.headline)
                        .accessibilityHidden(true)
                    LevelMeter(level: viewModel.inputLevel, isActive: true)
                        .transaction { if reduceMotion { $0.disablesAnimations = true } }
                }
                Button(role: .destructive) {
                    recording?.cancel()
                } label: {
                    actionLabel(tr("עצירה בלי לשמור", "Stop without saving"), systemImage: "stop.fill")
                }
                .buttonStyle(.bordered)
            }
        }
        .buttonBorderShape(.roundedRectangle)
    }

    private func actionLabel(_ title: String, systemImage: String) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                Text(title)
            } else {
                Label(title, systemImage: systemImage)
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

struct SpeakerEnrollmentTime: View {
    private let elapsed: Int
    private let total: Int

    init(fraction: Double, targetSeconds: Double) {
        elapsed = Int(fraction * targetSeconds)
        total = Int(targetSeconds)
    }

    var spokenTime: String {
        tr("%1 מתוך %2", "%1 of %2", args: ["\(ConversationStats.secondsText(elapsed))", "\(ConversationStats.secondsText(total))"])
    }

    var body: some View {
        Text(tr("מקליטים… %1/%2 שניות", "Recording… %1/%2 seconds", args: ["\(NumberText.numeral(elapsed))", "\(NumberText.numeral(total))"]))
            .font(.title3.weight(.semibold))
            .monospacedDigit()
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(tr("הקלטה", "Recording"))
            .accessibilityValue(spokenTime)
    }
}
