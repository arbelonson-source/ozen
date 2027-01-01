import SwiftUI
import OzenKit
import OzenPlatform

struct ProblemMarkedSheet: View {
    let viewModel: LiveCaptionViewModel
    @State private var report: String?
    @Environment(\.dismiss) private var dismiss

    private var message: String {
        if !viewModel.problemKeptCaptions {
            return tr("פרטי התקלה נשמרו בטלפון בלבד, בלי שורות כתוביות ובלי קול, כי שמירת השיחות כבויה.", "The problem’s details were saved, on the phone only, with no caption lines and no sound because saving conversations is off.")
        }
        return viewModel.problemKeptSound
            ? tr("פרטי התקלה, השורות האחרונות ו־30 השניות האחרונות של הקול נשמרו בטלפון בלבד. הכפתור שולח את הפרטים והשורות; את הקול שולחים מהגדרות ← אבחון.", "The problem’s details, the last few lines and the last 30 seconds of sound were saved, on the phone only. The button sends the details and lines; the sound is sent from Settings → Diagnostics.")
            : tr("פרטי התקלה והשורות האחרונות נשמרו בטלפון בלבד.", "The problem’s details and the last few lines were saved, on the phone only.")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(message)
                        .fixedSize(horizontal: false, vertical: true)
                    sendButton
                        .ozenGlassButton(prominent: true)
                        .controlSize(.large)
                        .accessibilityHint(tr("פותח את אפשרויות השיתוף עם דוח האבחון", "Opens the share options with the diagnostics report"))
                        .accessibilityIdentifier("problemMarkedSend")
                    Button {
                        dismiss()
                    } label: {
                        Text(tr("אישור", "OK"))
                            .frame(maxWidth: .infinity)
                    }
                    .ozenGlassButton()
                    .controlSize(.large)
                }
                .font(.title3)
                .padding(24)
            }
            .navigationTitle(tr("הבעיה סומנה", "Problem marked"))
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        .task(id: viewModel.problemMarkedAt) {
            report = nil
            let kept = viewModel.journal
            let journal = await Task.detached(priority: .userInitiated) {
                kept?.helperReportLines(utcOffsetAt: { DiagnosticsReport.utcOffset(at: $0) }) ?? []
            }.value
            let notificationReach = await AlertNotifier.shared.reach()
            let builtInRecognition = await AppleSpeechEngine.onDeviceReport(languageCodes: ["he", viewModel.settings.languageCode])
            let store = WhisperModelStore()
            report = DiagnosticsReport(
                viewModel: viewModel,
                journalLines: journal,
                notificationReach: notificationReach,
                modelState: store.state(of: viewModel.settings.whisperModelVariant),
                tokenizerCached: store.hasCachedTokenizer(for: viewModel.settings.whisperModelVariant),
                builtInRecognition: builtInRecognition,
                liveTiming: await viewModel.pipeline.engineLivePassMeasurement()
            ).forHelper(markedAt: viewModel.problemMarkedAt ?? Date().timeIntervalSince1970)
        }
    }

    @ViewBuilder
    private var sendButton: some View {
        if let report {
            ShareLink(item: report, subject: Text(tr("דוח אבחון של אוזן", "Ozen diagnostics report"))) {
                sendLabel
            }
        } else {
            Button {} label: {
                HStack(spacing: 12) {
                    ProgressView()
                    sendLabel
                }
            }
            .disabled(true)
        }
    }

    private var sendLabel: some View {
        Label(tr("שליחה למי שעוזר לכם", "Send to whoever helps you"), systemImage: "square.and.arrow.up")
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }
}
