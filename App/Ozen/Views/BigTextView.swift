import SwiftUI
import OzenKit

/// Type on the same phone or turn a reply around for someone across the table.
struct BigTextView: View {
    @Binding var text: String
    let display: DisplayPreferences
    let canSpeak: Bool
    let onSpeak: (String) -> Void
    var sendsToCaller = false
    /// The call has just ended: the button stays where it was and does
    /// nothing for a moment.
    var waits = false

    @State private var isFlipped = false
    @State private var clearedText: String?
    /// Speak uses the media volume, as the Say screen does.
    @State private var mediaVolume: Float?
    @State private var noticeHeight: CGFloat = 120
    private var silentNotice: String? { canSpeak && !sendsToCaller ? mediaVolume.flatMap { SpeakingVolume.notice(outputVolume: $0) } : nil }
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    static let fontSize: CGFloat = 52
    /// Never smaller than the reader's own captions.
    private var fontSize: CGFloat { max(Self.fontSize, CGFloat(display.fontSize)) }

    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.colorSchemeContrast) private var contrast
    private var theme: CaptionTheme { CaptionTheme(display.theme, system: systemScheme, contrast: contrast) }
    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var compactHeight: Bool { verticalSizeClass == .compact }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { room in
                readingArea(in: room.size)
            }
            controls
        }
        .accessibilityElement(children: .contain)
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

    private func readingArea(in room: CGSize) -> some View {
        // The keyboard can leave even a regular-height window short of a line.
        // Use the space left above the buttons, including in a split window.
        let beside = compactHeight || (room.width >= 480 && room.height < 240)
        let layout = beside ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        return layout {
            ZStack { words }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .animation(reduceMotion || isEmpty ? nil : .easeInOut(duration: 0.34), value: isFlipped)
            if let silentNotice {
                ScrollView {
                    MediaVolumeNotice(notice: silentNotice)
                        .padding(.horizontal, 16)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { noticeHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(
                    width: beside ? min(room.width * 0.38, 260) : nil,
                    height: beside ? nil : min(noticeHeight, 120, max(44, room.height / 3))
                )
            }
        }
    }

    @ViewBuilder
    private var words: some View {
        if isFlipped {
            // Read-only while upside down: editing text that is drawn
            // rotated would put the cursor where no one expects it.
            BigTextMessage(text: text, fontSize: fontSize)
                .foregroundStyle(theme.text)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .rotationEffect(.degrees(180))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: text))
                .transition(handoff(toReader: true))
        } else {
            TextEditor(text: $text)
                .font(.system(size: fontSize, weight: .bold))
                .foregroundStyle(theme.text)
                .tint(theme.chrome)
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .focused($isTyping)
                .accessibilityLabel(tr("טקסט גדול", "Big text"))
                .background(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(tr("כתבו כאן…", "Type here…"))
                            .font(.system(size: fontSize, weight: .bold))
                            .foregroundStyle(theme.pendingText)
                            .lineLimit(2)
                            .minimumScaleFactor(0.6)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 8)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, compactHeight ? 0 : 8)
                .transition(handoff(toReader: false))
        }
    }

    private func handoff(toReader: Bool) -> AnyTransition {
        guard !reduceMotion, !isEmpty else { return .identity }
        // Each face stops short of edge-on. The new face unfolds only
        // after the old one disappears, so no letters show through it.
        let tilt = AnyTransition.modifier(
            active: BigTextTilt(degrees: toReader ? -82 : 82),
            identity: BigTextTilt(degrees: 0)
        ).combined(with: .opacity)
        let fold = 0.12
        return .asymmetric(
            insertion: tilt.animation(.timingCurve(0.18, 0.78, 0.26, 1, duration: 0.22).delay(fold)),
            removal: tilt.animation(.easeIn(duration: fold))
        )
    }

    private var editingControls: some View {
        HStack(spacing: 8) {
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
                Label(
                    isFlipped ? tr("חזרה", "Back") : tr("היפוך", "Flip"),
                    systemImage: isFlipped ? "arrow.backward" : "arrow.up.arrow.down"
                )
                .foregroundStyle(isEmpty ? theme.chrome : theme.background)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityShowsLargeContentViewer()
            .disabled(isEmpty)
            .accessibilityHint(isFlipped ? "" : tr("הופך את הטקסט כדי שמי שיושב מולכם יוכל לקרוא אותו", "Flips the text so the person sitting across from you can read it"))
        }
    }

    private var speakingAndCloseControls: some View {
        HStack(spacing: 8) {
            if canSpeak {
                Button {
                    onSpeak(text)
                } label: {
                    if sendsToCaller {
                        Label(CallText.send, systemImage: "paperplane.fill")
                    } else {
                        Label(tr("השמעה", "Speak"), systemImage: "speaker.wave.3.fill")
                    }
                }
                .accessibilityShowsLargeContentViewer()
                .disabled(isEmpty || waits)
            }

            Button {
                dismiss()
            } label: {
                Label(tr("סגירה", "Close"), systemImage: "xmark")
            }
            .keyboardShortcut(.cancelAction)
            .accessibilityShowsLargeContentViewer()
        }
    }

    private var controls: some View {
        let singleRow = compactHeight || horizontalSizeClass == .regular
        let layout = singleRow ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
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
        .padding(.vertical, 8)
    }
}

private struct BigTextTilt: ViewModifier {
    let degrees: Double

    func body(content: Content) -> some View {
        content.rotation3DEffect(.degrees(degrees), axis: (x: 1, y: 0, z: 0), perspective: 0.25)
    }
}

struct BigTextMessage: View {
    let text: String
    let fontSize: CGFloat

    var body: some View {
        Group {
            // A long paste doesn't need four measurements at unconstrained width.
            if text.utf8.count > 512 {
                wrapped
            } else {
                // Enlarge a reply only if all its original lines fit unbroken.
                ViewThatFits {
                    enlarged(by: 2.5)
                    enlarged(by: 2)
                    enlarged(by: 1.5)
                    enlarged(by: 1.2)
                    wrapped
                }
            }
        }
        .multilineTextAlignment(.center)
    }

    private func enlarged(by factor: CGFloat) -> some View {
        Text(verbatim: text)
            .font(.system(size: fontSize * factor, weight: .bold))
            .fixedSize()
    }

    private var wrapped: some View {
        let paragraph = Text(verbatim: text)
            .font(.system(size: fontSize, weight: .bold))
            .fixedSize(horizontal: false, vertical: true)
        return ViewThatFits(in: .vertical) {
            paragraph
            ScrollView {
                paragraph.frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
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
