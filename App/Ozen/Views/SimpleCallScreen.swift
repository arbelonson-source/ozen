import OzenKit
import SwiftUI

/// A call for someone who should only have to answer and read: who is
/// calling, very large words, one button. Nothing on it opens, closes,
/// scrolls away for good or has to be put away, and when the call is over it
/// says so and leaves by itself. The family turns it on in Settings.
///
/// Everything it says is a statement: nothing that could be taken for a
/// question or for something to do, and no picture that looks like a button.
struct SimpleCallScreen: View {
    /// What the screen says while there are no words to read.
    enum Moment: Equatable {
        case connecting, gettingReady, waitingForWords, reading
        /// The call goes on, but captions can't, and why.
        case noWords(why: String)
        case ended(title: String, detail: String?)

        /// Something is about to come, and three dots breathe under the line.
        var isWaiting: Bool { self == .connecting || self == .gettingReady || self == .waitingForWords }

        /// The one line in the middle, from the first second on.
        var line: String? {
            switch self {
            case .connecting: CallText.connecting
            case .gettingReady: CallText.wordsOnTheirWay
            case .waitingForWords: CallText.wordsWillAppear
            case .noWords: CallText.noWords
            case .reading: nil
            case .ended(let title, _): title
            }
        }

        var detail: String? {
            switch self {
            case .noWords(let why): why
            case .ended(_, let detail): detail
            default: nil
            }
        }

        static func now(isConnected: Bool, captionsRun: Bool, failure: PipelineFailure?, hasWords: Bool, ended: CallsModel.Ended?) -> Moment {
            if let ended { return .ended(title: ended.ending.title, detail: ended.ending == .lineLost ? CallText.connectionLost : ended.ending.detail) }
            guard isConnected else { return .connecting }
            // After words that are already there too: no new ones follow.
            if let failure { return .noWords(why: why(failure)) }
            if hasWords { return .reading }
            return captionsRun ? .waitingForWords : .gettingReady
        }

        static func why(_ failure: PipelineFailure) -> String {
            if failure.kind == .microphonePermissionDenied { return CallText.noWordsMicrophone }
            switch failure.engineUnavailability?.kind {
            case .noInternet: return CallText.noWordsInternet
            case .homeServerUnreachable, .homeServerRejected: return CallText.noWordsComputer
            default: return CallText.noWordsOther
            }
        }
    }

    let title: String
    let moment: Moment
    /// The person can't hear that. Said where the next words will appear,
    /// and gone with them.
    var nobodySpeaks = false
    let lines: [TranscriptSegment]
    let display: DisplayPreferences
    let theme: CaptionTheme
    let languageCode: String
    let onHangUp: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isOver: Bool { if case .ended = moment { true } else { false } }

    /// As large as the screen can take: about five words to a line on an
    /// iPad and two or three on a phone. Never smaller than the size chosen
    /// for captions.
    static func fontSize(for size: CGSize, chosen: Double) -> Double {
        max(chosen, min(96, max(50, (min(size.width, size.height) * 0.142).rounded())))
    }

    var body: some View {
        GeometryReader { space in
            let sideways = space.size.width > space.size.height && space.size.height < 500
            let size = Self.fontSize(for: space.size, chosen: display.fontSize)
            Group {
                if sideways {
                    HStack(spacing: 32) {
                        middle(size: size)
                        VStack(spacing: 12) {
                            who
                            Spacer(minLength: 0)
                            hangUp
                        }
                        .frame(width: min(260, space.size.width * 0.32))
                        .padding(.trailing, 12)
                    }
                } else {
                    VStack(spacing: 12) {
                        who
                        middle(size: size)
                        // Away from the words, where a finger scrolls, and
                        // from the edges, where a hand holds the phone.
                        hangUp
                            .padding(.top, 24)
                            .padding(.horizontal, 32)
                            .padding(.bottom, space.safeAreaInsets.bottom > 0 ? 0 : 16)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(theme.background.ignoresSafeArea())
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: moment)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: nobodySpeaks)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("simpleCallScreen")
        .announcingEachChange(of: announcement, alsoWhenFirstShown: true)
    }

    private var announcement: String? {
        moment.line.map { line in moment.detail.map { "\(line) \($0)" } ?? line }
    }

    private var who: some View {
        Text(title)
            .font(.title.weight(.semibold))
            .dynamicTypeSize(DynamicTypeSize.large...DynamicTypeSize.accessibility2)
            .foregroundStyle(theme.pendingText)
            .lineLimit(2)
            .minimumScaleFactor(0.6)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("simpleCallWho")
    }

    private var detail: String? {
        moment.detail ?? (nobodySpeaks && (moment == .waitingForWords || moment == .reading) ? CallText.nobodySpeaks : nil)
    }

    @ViewBuilder
    private func middle(size: Double) -> some View {
        if lines.isEmpty {
            saying(size: size)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
        } else {
            SimpleCallWords(
                lines: lines, display: large(size), theme: theme, languageCode: languageCode,
                saying: [moment.line, detail].compactMap { $0 }.joined(separator: " "), isOver: isOver
            ) {
                saying(size: size)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, size * 0.3)
            }
            .transition(.opacity)
        }
    }

    private func saying(size: Double) -> some View {
        VStack(spacing: size * 0.35) {
            if let line = moment.line {
                Text(line)
                    .font(.system(size: size * 0.72, weight: .semibold))
                    .foregroundStyle(theme.text)
            }
            if let detail {
                Text(detail)
                    .font(.system(size: size * 0.55, weight: .medium))
                    .foregroundStyle(theme.pendingText)
                    .transition(.opacity)
            } else if moment.isWaiting {
                WaitingDots(size: size * 0.24)
                    .foregroundStyle(theme.pendingText)
            }
        }
        .multilineTextAlignment(.center)
        .minimumScaleFactor(0.5)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("simpleCallLine")
    }

    private func large(_ size: Double) -> DisplayPreferences {
        var display = display
        display.fontSize = size
        display.boldText = true
        display.showSpeakerNames = false
        return display
    }

    @ViewBuilder
    private var hangUp: some View {
        // Its room stays when the call is over, so nothing jumps.
        SimpleHangUpButton(theme: theme, onHangUp: onHangUp)
            .opacity(isOver ? 0 : 1)
            .allowsHitTesting(!isOver)
            .accessibilityHidden(isOver)
    }
}

private struct WaitingDots: View {
    let size: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false

    var body: some View {
        HStack(spacing: size) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .frame(width: size, height: size)
                    .opacity(breathing ? 0.25 : 1)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 1.1).repeatForever(autoreverses: true).delay(Double(index) * 0.3), value: breathing)
            }
        }
        .padding(.top, size)
        .onAppear { breathing = !reduceMotion }
        .accessibilityHidden(true)
    }
}

/// The caller's words, newest at the bottom. A finger can pull the earlier
/// ones back; a few seconds after it lets go the newest are there again, so
/// a stray touch can't leave the person on old words.
private struct SimpleCallWords<Saying: View>: View {
    let lines: [TranscriptSegment]
    let display: DisplayPreferences
    let theme: CaptionTheme
    let languageCode: String
    /// What Ozen itself says after the last words, if anything.
    let saying: String
    let isOver: Bool
    @ViewBuilder let sayingView: Saying
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var heldAt = 0
    @State private var isHeld = false

    private let shown = 60
    private let returnsAfter: Duration = .seconds(8)
    private let end = "simpleCallEnd"

    private struct Newest: Equatable {
        let id: UUID?
        let text: String?
        let saying: String
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: display.fontSize * 0.5) {
                    ForEach(lines.suffix(shown)) { line in
                        CaptionRow(
                            segment: line, speakerName: nil, showsSpeakerLabel: false, display: display, theme: theme,
                            isKeywordHit: false, isStarred: false, isUncertain: false,
                            languageCode: line.languageCode(orCurrent: languageCode)
                        )
                        // No phone number to tap by accident.
                        .allowsHitTesting(false)
                    }
                    if !saying.isEmpty { sayingView.transition(.opacity) }
                    Color.clear.frame(height: 1).id(end)
                }
                .padding(.leading, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
            .scrollIndicators(.hidden)
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: display.fontSize * 2.2)
                    Color.black
                }
            }
            .onUserScroll { scrolling in
                isHeld = true
                if !scrolling { heldAt += 1 }
            }
            .onAppear { reader.scrollTo(end, anchor: .bottom) }
            .onChange(of: Newest(id: lines.last?.id, text: lines.last?.text, saying: saying)) { _, _ in
                // That the call is over is always shown.
                if isOver { isHeld = false }
                if !isHeld { follow(reader) }
            }
            .task(id: heldAt) {
                guard isHeld else { return }
                try? await Task.sleep(for: returnsAfter)
                guard !Task.isCancelled else { return }
                isHeld = false
                follow(reader)
            }
        }
        .accessibilityIdentifier("simpleCallWords")
    }

    private func follow(_ reader: ScrollViewProxy) {
        if reduceMotion {
            reader.scrollTo(end, anchor: .bottom)
        } else {
            withAnimation(.easeOut(duration: 0.2)) { reader.scrollTo(end, anchor: .bottom) }
        }
    }
}

/// One tap, as on any phone. See `FirstTouches` for what guards it.
struct SimpleHangUpButton: View {
    let theme: CaptionTheme
    let onHangUp: () -> Void
    @State private var touches = FirstTouches(since: ProcessInfo.processInfo.systemUptime)

    var body: some View {
        Button {
            if touches.count(at: ProcessInfo.processInfo.systemUptime) { onHangUp() }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "phone.down.fill").accessibilityHidden(true)
                Text(CallText.hangUp)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
            }
            .font(.title.weight(.bold))
            .dynamicTypeSize(DynamicTypeSize.large...DynamicTypeSize.accessibility1)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 84)
        }
        .buttonStyle(CallButtonStyle(fill: Color.red.deepShade, words: .white, edge: .clear))
        .frame(maxWidth: 460)
        .accessibilityLabel(CallText.hangUp)
        .accessibilityIdentifier("simpleCallHangUp")
    }
}
