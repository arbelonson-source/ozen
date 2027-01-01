import SwiftUI
import OzenKit

struct HomeServerBackupRow: View {
    @Bindable var viewModel: LiveCaptionViewModel
    @State private var confirmingCellular = false

    var body: some View {
        let status = viewModel.backupModelStatus
        VStack(alignment: .leading, spacing: 8) {
            switch status {
            case .notNeeded:
                EmptyView()
            case .ready:
                statusLabel(status, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.primary)
            case .heldAfterCrash:
                note(Self.message(status) ?? "")
            case .missing(let megabytes):
                note(tr("בלי הגיבוי, הכתוביות נעצרות כשאין חיבור למחשב.", "Without the backup, captions stop when the computer can’t be reached."))
                downloadButton(megabytes: megabytes)
            case .downloading(let fraction):
                ProgressView(value: fraction) {
                    Text(tr("מורידים את הגיבוי · %1%", "Downloading the backup · %1%", args: ["\(Int((fraction * 100).rounded()))"]))
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
                .progressViewStyle(.linear)
                .accessibilityLabel(Text(Self.message(status) ?? ""))
            case .waitingForWiFi:
                Text(Self.message(status) ?? "").font(.callout).foregroundStyle(OzenPalette.amber)
                Button {
                    confirmingCellular = true
                } label: {
                    HomeServerActionLabel(title: tr("להוריד עכשיו בחבילת הגלישה", "Download now over cellular data"), systemImage: "antenna.radiowaves.left.and.right")
                }
            case .retrying, .offline:
                Text(Self.message(status) ?? "").font(.callout).foregroundStyle(OzenPalette.amber)
            case .notEnoughRoom:
                statusLabel(status, systemImage: "externaldrive.badge.exclamationmark")
                    .foregroundStyle(.readable(.red))
            case .failed:
                statusLabel(status, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(OzenPalette.danger)
                downloadButton(megabytes: nil)
            }
            if let offered = viewModel.backupModelOption, status != .notNeeded,
               let languageNote = PhoneModelLanguage.note(for: offered.variant, language: viewModel.settings.spokenLanguage) {
                note(languageNote)
            }
        }
        .buttonStyle(OzenButtonStyle())
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("homeServerBackupRow")
        .confirmationDialog(tr("להוריד את המודל בחבילת הגלישה?", "Download the model over cellular data?"), isPresented: $confirmingCellular, titleVisibility: .visible) {
            Button(tr("להוריד עכשיו בחבילת הגלישה", "Download now over cellular data")) {
                viewModel.downloadBackupModel(overCellular: true)
            }
            Button(tr("ביטול", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("גודל ההורדה הוא בערך %1. הורדה בחבילת הגלישה עלולה לעלות כסף או לגמור את נפח הגלישה.", "The download is about %1. Over cellular data this can cost money or use up your data plan.", args: ["\(PhasePresentation.sizeText(megabytes: viewModel.backupOfferMegabytes))"]))
        }
        .onChange(of: status) { previous, now in
            guard BackupModel.announces(now, after: previous), let text = Self.message(now) else { return }
            Announcement.post(text)
        }
    }

    static func message(_ status: BackupModelStatus) -> String? {
        switch status {
        case .notNeeded, .missing:
            return nil
        case .downloading:
            return tr("מורידים את הגיבוי", "Downloading the backup")
        case .ready:
            return tr("הגיבוי בטלפון מוכן: כשאין חיבור למחשב, הטלפון ממשיך לבד.", "Backup on the phone is ready: when the computer can’t be reached, the phone carries on by itself.")
        case .heldAfterCrash:
            return tr("אוזן נסגרה בזמן טעינת הגיבוי. הטלפון לא יעבור אליו אוטומטית.", "Ozen closed while loading the backup. The phone won’t switch to it automatically.")
        case .waitingForWiFi:
            return tr("הגיבוי יורד רק ב־Wi‑Fi. התחברו ל־Wi‑Fi כדי להוריד אותו.", "The backup downloads only on Wi‑Fi. Connect to Wi‑Fi to download it.")
        case .retrying:
            return tr("ההורדה נעצרה. מנסים שוב אוטומטית.", "The download stopped. Trying again on its own.")
        case .offline:
            return tr("אין חיבור לאינטרנט, ולכן אי אפשר להוריד את הגיבוי עכשיו.", "There’s no internet, so the backup can’t be downloaded now.")
        case .notEnoughRoom(let megabytes):
            return tr("אין מספיק מקום בטלפון לגיבוי. צריך לפנות עוד %1.", "Not enough room on the phone for the backup. %1 more needs to be freed up.", args: ["\(PhasePresentation.sizeText(megabytes: megabytes))"])
        case .failed:
            return tr("הורדת הגיבוי נעצרה. נסו שוב.", "The backup download stopped. Try again.")
        }
    }

    private func statusLabel(_ status: BackupModelStatus, systemImage: String) -> some View {
        let message = Self.message(status) ?? ""
        return Text(message)
            .accessibilityLabel(message)
    }

    private func downloadButton(megabytes: Int?) -> some View {
        let title: String
        if let megabytes {
            title = tr("הורדת גיבוי לטלפון (%1)", "Download a backup to the phone (%1)", args: ["\(PhasePresentation.sizeText(megabytes: megabytes))"])
        } else {
            title = tr("הורדת גיבוי לטלפון", "Download a backup to the phone")
        }
        return Button {
            viewModel.downloadBackupModel()
        } label: {
            HomeServerActionLabel(title: title, systemImage: "arrow.down.circle")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
    }
}
