import SwiftUI
import UIKit
import OzenKit

struct HomeServerGuideView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    struct Step: Identifiable {
        let id: Int
        let systemImage: String
        let title: String
        let text: String
        var fileName: String?
        var detail: String?
        var download: URL?
    }

    static var steps: [Step] { [
        Step(
            id: 1, systemImage: "desktopcomputer",
            title: tr("מחשב מתאים", "A suitable computer"),
            text: tr("מחשב Windows בבית עם כרטיס מסך של NVIDIA. לכרטיס המסך צריך להיות לפחות 6 ג׳יגה זיכרון (8 ג׳יגה ומעלה לכתוביות מדויקות יותר). המחשב צריך להיות דלוק כשרוצים לקבל ממנו כתוביות.", "A Windows computer at home with an NVIDIA graphics card of at least 6 GB (8 GB or more for the more accurate captions). It has to be on when captions should come from it.")
        ),
        Step(
            id: 2, systemImage: "arrow.down.circle",
            title: tr("להוריד במחשב את קובץ ההתקנה", "Download the setup file on the computer"),
            text: tr("שלחו לעצמכם את הקישור שלמטה (בדוא״ל או בוואטסאפ) ופתחו אותו במחשב. יורד קובץ אחד.", "Send yourself the link below (by email or WhatsApp) and open it on the computer. One file downloads."),
            download: HomeServer.setupDownload
        ),
        Step(
            id: 3, systemImage: "hand.tap",
            title: tr("ללחוץ עליו פעמיים ולענות על השאלות", "Double-click it and answer its questions"),
            text: tr("הקובץ בודק קודם שכרטיס המסך מתאים, ואז מתקין הכול לבד (10 עד 30 דקות). אם Windows שואל אם לאפשר לו לפעול, עונים ״כן״. בהמשך הוא ישאל אם להשתמש במחשב גם כשאתם מחוץ לבית.", "It first checks that the graphics card is good enough, then installs everything by itself (10 to 30 minutes). If Windows asks whether to allow it, say yes. It asks whether to use the computer away from home too."),
            fileName: HomeServer.setupFileName,
            detail: tr("השאלות שלו כתובות באנגלית: בבית עונים על כולן ״כן״ (Yes). על האחרונה אפשר לענות גם ״לא״ (No): מריצים את ההתקנה שוב אחר כך כדי להוסיף את זה.", "Its questions are in English: at home, answer “Yes” to each. To the last one, “No” is fine too: running the setup again later adds it.")
        ),
        Step(
            id: 4, systemImage: "qrcode.viewfinder",
            title: tr("לסרוק את הריבוע במצלמת ה־%1", "Scan the square code with the %1 camera", args: ["\(DeviceWord.brand)"]),
            text: tr("בסוף מופיע במחשב ריבוע שחור־לבן. פותחים את המצלמה ב־%1, מכוונים אליו, לוחצים על הקישור של Ozen ומאשרים. אפשר להציג אותו שוב מתפריט התחל, בשורה \u{2068}Ozen\u{00A0}-\u{00A0}pair\u{00A0}a\u{00A0}phone\u{2069}.", "At the end the computer shows a black-and-white square. Open the Camera on the %1, point it at the square, tap the Ozen link and confirm. To show it again: Start menu, “Ozen - pair a phone”.", args: ["\(DeviceWord.brand)"])
        ),
    ] }

    var body: some View {
        List {
            Section {
                ForEach(Self.steps) { step in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            if !dynamicTypeSize.isAccessibilitySize {
                                Image(systemName: step.systemImage)
                                    .foregroundStyle(.tint)
                                    .accessibilityHidden(true)
                            }
                            Text("\(step.id). \(step.title)")
                                .font(.title3.weight(.semibold))
                                .accessibilityAddTraits(.isHeader)
                        }
                        if let fileName = step.fileName {
                            Text(verbatim: fileName)
                                .font(.callout.monospaced().weight(.semibold))
                                .environment(\.layoutDirection, .leftToRight)
                        }
                        Text(step.text)
                        if let detail = step.detail {
                            Text(detail)
                        }
                        if let download = step.download {
                            SetupDownloadLinks(url: download)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .contain)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("מחשב שנכנס למצב שינה לא עונה, כמו מחשב כבוי. ההתקנה מציעה למנוע ממנו להירדם מעצמו כשהוא מחובר לחשמל.", "A computer that has gone to sleep doesn’t answer, just like one that is off. Setup offers to stop it from falling asleep by itself while it is plugged in."))
                    Text(tr("כשהמחשב כבוי או שאין אליו חיבור, טלפון שמודל העברית כבר הורד אליו ממשיך לכתוב כתוביות לבד, וחוזר למחשב כשהוא זמין שוב. בלי המודל, הכתוביות מחכות למחשב.", "When the computer is off or out of reach, a phone that already has the Hebrew model downloaded keeps writing captions by itself, and goes back to the computer once it answers again. Without the model, captions wait for the computer."))
                }
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .navigationTitle(tr("הכנת המחשב בבית", "Setting up the home computer"))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("homeServerGuideScreen")
    }
}

private struct SetupDownloadLinks: View {
    let url: URL
    @State private var copyID: UUID?

    var body: some View {
        let copied = tr("הועתק", "Copied")
        let title = copyID == nil ? tr("העתקה", "Copy") : copied
        VStack(alignment: .leading, spacing: 6) {
            ShareLink(item: url) {
                HomeServerActionLabel(title: tr("שליחת קישור ההורדה", "Send the download link"), systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("shareSetupLink")
            Button {
                UIPasteboard.general.string = url.absoluteString
                copyID = UUID()
                Announcement.post(copied)
            } label: {
                HomeServerActionLabel(title: title, systemImage: copyID == nil ? "doc.on.doc" : "checkmark")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("\(title) · \(url.lastPathComponent)")
            .accessibilityIdentifier("copySetupLink")
            .task(id: copyID) {
                guard copyID != nil else { return }
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { copyID = nil }
            }
            Text(verbatim: url.absoluteString)
                .font(.footnote.monospaced())
                .foregroundStyle(.secondary)
                .environment(\.layoutDirection, .leftToRight)
                .textSelection(.enabled)
        }
    }
}

struct HomeServerActionLabel: View {
    let title: String
    let systemImage: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if !dynamicTypeSize.isAccessibilitySize {
                Image(systemName: systemImage)
                    .accessibilityHidden(true)
            }
            Text(title)
                .fontWeight(.semibold)
                .multilineTextAlignment(.leading)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}
