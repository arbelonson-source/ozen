import SwiftUI
import OzenKit

/// Words in letters big enough to read across a table.
///
/// Where captions can't keep up (a noisy café, a name the recognizer keeps
/// getting wrong), the other person can type on her phone and she reads it
/// here. And what she typed can be turned around, upside down to her, so
/// the person facing her reads it instead of hearing it.
struct BigTextView: View {
    @Binding var text: String
    let display: DisplayPreferences
    let canSpeak: Bool
    let onSpeak: (String) -> Void

    @State private var isFlipped = false
    @State private var clearedText: String?
    /// Speak uses the media volume, as the Say screen does.
    @State private var mediaVolume: Float?
    @State private var noticeHeight: CGFloat = 120
    private var silentNotice: String? { canSpeak ? mediaVolume.flatMap { SpeakingVolume.notice(outputVolume: $0) } : nil }
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    static let fontSize: CGFloat = 52
    /// Never smaller than her own captions, which can be set larger.
    private var fontSize: CGFloat { max(Self.fontSize, CGFloat(display.fontSize)) }

    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var contrast
    private var theme: CaptionTheme { CaptionTheme(display.theme, system: systemScheme, contrast: contrast) }
    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var compactHeight: Bool { verticalSizeClass == .compact }
    private var readingLayout: AnyLayout {
        compactHeight ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
    }

    var body: some View {
        VStack(spacing: 0) {
            readingLayout {
                words
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if let silentNotice {
                    ScrollView {
                        MediaVolumeNotice(notice: silentNotice)
                            .padding(.horizontal, 16)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { noticeHeight = $0 }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxWidth: compactHeight ? 260 : .infinity, maxHeight: compactHeight ? .infinity : min(noticeHeight, 120))
                }
            }
            controls
        }
        .accessibilityIdentifier("bigTextScreen")
        .watchingMediaVolume { mediaVolume = $0 }
        .announcing(silentNotice ?? "", whenTurningTrue: silentNotice != nil)
        .background(theme.background.ignoresSafeArea())
        .preferredColorScheme(theme.preferredScheme)
        .onAppear { isTyping = !isFlipped }
        .onChange(of: text) { _, new in
            if !new.isEmpty { clearedText = nil }
        }
    }

    @ViewBuilder
    private var words: some View {
        if isFlipped {
            // Read-only while upside down: editing text that is drawn
            // rotated would put the cursor where no one expects it.
            //
            // Centered vertically (falling back to top-anchored, scrollable
            // once it outgrows the space): on an iPad-sized screen, a short
            // phrase left at the scroll view's natural top edge landed at
            // the bottom once flipped, right against the control buttons,
            // with the rest of the screen the other person is reading it
            // from left blank above it.
            GeometryReader { geometry in
                ScrollView {
                    Text(text)
                        .font(.system(size: fontSize, weight: .bold))
                        .foregroundStyle(theme.text)
                        .multilineTextAlignment(.center)
                        .padding(24)
                        .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .rotationEffect(.degrees(180))
            // One element with the text as its label: otherwise VoiceOver
            // reads the label and then the child Text with the same content.
            // The element comes first so the label lands on it, not on the
            // children it ignores.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
        } else {
            ZStack(alignment: .topLeading) {
                if isEmpty {
                    Text(tr("כתבו כאן…", "Type here…"))
                        .font(.system(size: fontSize, weight: .bold))
                        .foregroundStyle(theme.pendingText)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 8)
                        .accessibilityHidden(true)
                }
                TextEditor(text: $text)
                    .font(.system(size: fontSize, weight: .bold))
                    .foregroundStyle(theme.text)
                    .scrollContentBackground(.hidden)
                    .focused($isTyping)
                    .accessibilityLabel(tr("טקסט גדול", "Big text"))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private var editingControls: some View {
        HStack(spacing: 12) {
            if let previous = clearedText, text.isEmpty {
                Button {
                    text = previous
                    clearedText = nil
                    isTyping = true
                } label: {
                    Label(tr("שחזור", "Restore"), systemImage: "arrow.uturn.backward")
                }
                .accessibilityIdentifier("bigTextRestore")
                .accessibilityShowsLargeContentViewer()
            } else {
                Button {
                    if !text.isEmpty { clearedText = text }
                    text = ""
                    isFlipped = false
                    isTyping = true
                    if clearedText != nil {
                        AccessibilityNotification.Announcement(tr("הטקסט נוקה. אפשר לשחזר אותו", "Text cleared. It can be restored")).post()
                    }
                } label: {
                    Label(tr("ניקוי", "Clear"), systemImage: "eraser")
                }
                .accessibilityIdentifier("bigTextClear")
                .accessibilityShowsLargeContentViewer()
                .disabled(isEmpty)
            }

            Button {
                isFlipped.toggle()
                isTyping = !isFlipped
            } label: {
                Label(isFlipped ? tr("חזרה", "Back") : tr("היפוך", "Flip"), systemImage: "arrow.up.arrow.down")
            }
            .accessibilityShowsLargeContentViewer()
            .disabled(isEmpty)
            .accessibilityHint(isFlipped ? "" : tr("הופך את הטקסט כדי שמי שיושב מולכם יוכל לקרוא אותו", "Flips the text so the person sitting across from you can read it"))
        }
    }

    private var speakingAndCloseControls: some View {
        HStack(spacing: 12) {
            if canSpeak {
                Button {
                    onSpeak(text)
                } label: {
                    Label(tr("השמעה", "Speak"), systemImage: "speaker.wave.3.fill")
                }
                .accessibilityShowsLargeContentViewer()
                .disabled(isEmpty)
            }

            Button {
                dismiss()
            } label: {
                Label(tr("סגירה", "Close"), systemImage: "xmark")
            }
            .accessibilityShowsLargeContentViewer()
        }
    }

    private var controls: some View {
        let singleRow = compactHeight || horizontalSizeClass == .regular
        let layout = singleRow ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
        return layout {
            editingControls
            speakingAndCloseControls
        }
        .labelStyle(BigTextActionLabel())
        .font(.headline)
        .buttonStyle(.bordered)
        .controlSize(.large)
        .tint(theme.chrome)
        // At the accessibility sizes the buttons, one to a row, stacked
        // about 350-400 pt; with the keyboard up that left the editor a
        // line of the 52 pt text at AX3 and none at AX5. They stop growing
        // at the largest ordinary size, as on the caption screen's bar, and
        // a long press shows a button's name in large type. The words
        // themselves are already larger than any text size.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 16)
        .padding(.vertical, singleRow ? 8 : 16)
    }
}

private struct BigTextActionLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                configuration.icon
                configuration.title
            }
            .fixedSize(horizontal: true, vertical: false)
            configuration.title
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
    }
}
