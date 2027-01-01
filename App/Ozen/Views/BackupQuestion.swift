import SwiftUI
import UIKit
import OzenKit

struct BackupQuestion: ViewModifier {
    let viewModel: LiveCaptionViewModel
    @State private var wantsDownload = false

    func body(content: Content) -> some View {
        content.sheet(
            isPresented: Binding(
                get: { viewModel.backupOfferedAfterPairing },
                set: { viewModel.backupOfferedAfterPairing = $0 }
            ),
            onDismiss: downloadIfAsked
        ) {
            BackupQuestionSheet(megabytes: viewModel.backupOfferMegabytes) { download in
                wantsDownload = download
                viewModel.backupOfferedAfterPairing = false
            }
            .alertOverlay(for: viewModel)
        }
    }

    private func downloadIfAsked() {
        guard wantsDownload else { return }
        wantsDownload = false
        if !viewModel.downloadBackupModel() { viewModel.backupOfferRefused = true }
    }
}

struct BackupQuestionSheet: View {
    let megabytes: Int
    let answer: (Bool) -> Void
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var buttonsScrollToo: Bool { verticalSizeClass == .compact }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    WholeWordText(tr("לשמור גיבוי גם בטלפון?", "Keep a backup on the phone too?"), style: .title2, bold: true)
                        .accessibilityAddTraits(.isHeader)
                    WholeWordText(tr(
                        "הטלפון מחובר למחשב בבית. אם המחשב יהיה מחוץ להישג יד, גיבוי בטלפון ימשיך לכתוב כתוביות. ההורדה היא בערך %1, ואפשר גם להוריד אותה אחר כך מההגדרות.",
                        "The phone is connected to the home computer. If the computer can’t be reached, a backup on the phone keeps captions going. The download is about %1, and you can also get it later in Settings.",
                        args: ["\(PhasePresentation.sizeText(megabytes: megabytes))"]
                    ), style: .body)
                    if buttonsScrollToo { buttons }
                }
                .padding(24)
            }
            if !buttonsScrollToo {
                buttons
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 12)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("backupQuestion")
        .accessibilityAction(.escape) { answer(false) }
        .interactiveDismissDisabled()
    }

    private var buttons: some View {
        VStack(spacing: 12) {
            Button { answer(true) } label: {
                WholeWordText(tr("להוריד גיבוי", "Download the backup"), style: .body, alignment: .center)
            }
            .buttonStyle(OzenButtonStyle(kind: .main))
            Button(role: .cancel) { answer(false) } label: {
                WholeWordText(tr("לא עכשיו", "Not now"), style: .body, alignment: .center)
            }
            .buttonStyle(OzenButtonStyle(kind: .grey))
            .keyboardShortcut(.cancelAction)
        }
        .buttonBorderShape(.roundedRectangle)
        .controlSize(.large)
    }
}

private struct WholeWordText: View {
    let text: String
    let style: UIFont.TextStyle
    let bold: Bool
    let alignment: TextAlignment
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var room: CGFloat = 0

    init(_ text: String, style: UIFont.TextStyle, bold: Bool = false, alignment: TextAlignment = .leading) {
        self.text = text
        self.style = style
        self.bold = bold
        self.alignment = alignment
    }

    var body: some View {
        Text(text)
            .font(font)
            .multilineTextAlignment(alignment)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: alignment == .center ? .center : .leading)
            .onGeometryChange(for: CGFloat.self) { proxy in proxy.size.width } action: { width in room = width }
    }

    private var font: Font {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(dynamicTypeSize))
        var base = UIFont.preferredFont(forTextStyle: style, compatibleWith: traits)
        if bold { base = UIFont.systemFont(ofSize: base.pointSize, weight: .semibold) }
        let usual = Font(base as CTFont)
        return BannerIconLayout.fitted(Self.words(of: text), room: room, base: base) ?? usual
    }

    private static func words(of text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).flatMap { piece -> [String] in
            let piece = String(piece)
            guard piece.unicodeScalars.contains(where: { $0.value >= 0x2E80 && $0.value < 0xFB00 }) else { return [piece] }
            var parts: [String] = []
            piece.enumerateSubstrings(in: piece.startIndex..., options: .byWords) { word, _, _, _ in
                if let word { parts.append(word) }
            }
            return parts
        }
    }
}
