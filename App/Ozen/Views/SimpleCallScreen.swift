import CoreText
import OzenKit
import SwiftUI
import UIKit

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
    /// The microphone doesn't reach the caller, for whatever reason. The
    /// caller's words go on.
    var callerUnheard = false
    var endsSoon = false
    let lines: [TranscriptSegment]
    let display: DisplayPreferences
    let theme: CaptionTheme
    let languageCode: String
    /// Only a call by link has it. For everybody else hanging up is the one
    /// button on this screen.
    var loudspeaker: CallsModel.Loudspeaker?
    let onHangUp: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // Here and not with the words: captions that stop for a moment take the
    // words away, and back again they stand as they did.
    @State private var layout = CallWordsLayout()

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
                        VStack(spacing: 8) {
                            middle(size: size, isSideways: true)
                            if showsWords { note(size: size, lines: 1) }
                        }
                        VStack(spacing: 12) {
                            who
                            Spacer(minLength: 0)
                            ending(size: size * 0.75, grows: .bottom) {
                                VStack(spacing: 24) {
                                    speaker(height: 60)
                                    hangUp
                                }
                            }
                        }
                        .frame(width: min(260, space.size.width * 0.32))
                        .padding(.trailing, 12)
                    }
                } else {
                    VStack(spacing: 12) {
                        who
                        middle(size: size)
                        ending(size: size, grows: .top) {
                            VStack(spacing: 24) {
                                // A second button leaves a small phone too
                                // little room for the words.
                                if showsWords { note(size: size, lines: loudspeaker != nil && space.size.height < 700 ? 1 : 2) }
                                // Away from the words, where a finger
                                // scrolls, and from the edges, where a hand
                                // holds the phone.
                                VStack(spacing: 32) {
                                    speaker(height: 68)
                                    hangUp
                                }
                                .padding(.horizontal, 32)
                            }
                        }
                        .padding(.top, showsWords ? 0 : 24)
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
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: details)
        // Not modal: that would hide an alarm shown over it from VoiceOver.
        // The window it is in shuts out everything underneath.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("simpleCallScreen")
        .announcingEachChange(of: announcement, alsoWhenFirstShown: true)
        .announcing(CallText.callerUnheard, whenTurningTrue: details.contains(CallText.callerUnheard), alsoWhenFirstShown: true)
        .announcing(CallText.endsSoon, whenTurningTrue: endsSoon, alsoWhenFirstShown: true)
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

    /// Under the line, or after the last words: why there are none, and then
    /// the one thing that matters most now. A microphone that doesn't reach
    /// the caller comes first, a caller's silence last.
    static func details(_ moment: Moment, nobodySpeaks: Bool, callerUnheard: Bool = false, endsSoon: Bool = false) -> [String] {
        let connected = switch moment {
        case .connecting, .ended: false
        case .gettingReady, .waitingForWords, .noWords, .reading: true
        }
        var said = [moment.detail].compactMap { $0 }
        if connected, callerUnheard {
            said.append(CallText.callerUnheard)
        } else if connected, endsSoon {
            said.append(CallText.endsSoon)
        } else if nobodySpeaks, moment == .waitingForWords || moment == .reading {
            said.append(CallText.nobodySpeaks)
        }
        return said
    }

    private var details: [String] {
        Self.details(moment, nobodySpeaks: nobodySpeaks, callerUnheard: callerUnheard, endsSoon: endsSoon)
    }

    /// The words stay on the screen when the call is over, but not when
    /// captions can't go on: then the screen says so where they were.
    private var showsWords: Bool {
        if case .noWords = moment { return false }
        return !lines.isEmpty
    }

    @ViewBuilder
    private func middle(size: Double, isSideways: Bool = false) -> some View {
        if showsWords {
            SimpleCallWords(lines: lines, largest: size, isSideways: isSideways, theme: theme, languageCode: languageCode, layout: layout)
                .transition(.opacity)
        } else {
            saying(size: size)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
        }
    }

    /// Right under the words, where the next ones will appear. It always has
    /// its room, so nothing that is being read moves when it comes or goes.
    private func note(size: Double, lines: Int) -> some View {
        let small = min(size * 0.5, 40)
        return Text(isOver ? "" : details.joined(separator: " "))
            .font(.system(size: small, weight: .medium))
            .foregroundStyle(theme.pendingText)
            .multilineTextAlignment(.center)
            .lineLimit(lines)
            .minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity)
            .frame(height: small * 1.25 * Double(lines))
            .accessibilityHidden(details.isEmpty || isOver)
            .accessibilityIdentifier("simpleCallNote")
    }

    /// With words on the screen, that the call is over takes the place of
    /// the button, which is gone then.
    private func ending(size: Double, grows edge: Alignment, @ViewBuilder of button: () -> some View) -> some View {
        button()
            .overlay(alignment: edge) {
                if isOver, showsWords { saying(size: size).fixedSize(horizontal: false, vertical: true).transition(.opacity) }
            }
    }

    private func saying(size: Double) -> some View {
        VStack(spacing: size * 0.3) {
            if let line = moment.line {
                Text(line)
                    .font(.system(size: size * 0.72, weight: .semibold))
                    .foregroundStyle(theme.text)
            }
            ForEach(details, id: \.self) { detail in
                Text(detail)
                    .font(.system(size: size * 0.55, weight: .medium))
                    .foregroundStyle(theme.pendingText)
                    .transition(.opacity)
            }
            if details.isEmpty, moment.isWaiting {
                WaitingDots(size: size * 0.24)
                    .foregroundStyle(theme.pendingText)
            }
        }
        .multilineTextAlignment(.center)
        .minimumScaleFactor(0.5)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("simpleCallLine")
    }

    /// In words, quiet in colour and well apart from the red one.
    @ViewBuilder
    private func speaker(height: CGFloat) -> some View {
        if let loudspeaker {
            Button { loudspeaker.set(!loudspeaker.isOn) } label: {
                HStack(spacing: 12) {
                    Image(systemName: loudspeaker.isOn ? "checkmark" : "speaker.wave.2.fill")
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .accessibilityHidden(true)
                    Text(SpeakingRoute.speakerButton)
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                        .multilineTextAlignment(.center)
                }
                .font(.title3.weight(.semibold))
                .dynamicTypeSize(DynamicTypeSize.large...DynamicTypeSize.accessibility1)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            }
            .buttonStyle(CallButtonStyle(
                fill: loudspeaker.isOn ? theme.chrome : theme.chrome.opacity(theme.cardFill),
                words: loudspeaker.isOn ? theme.background : theme.chrome, edge: theme.chrome.opacity(0.6)
            ))
            .frame(maxWidth: 460)
            .opacity(isOver ? 0 : 1)
            .allowsHitTesting(!isOver)
            .accessibilityHidden(isOver)
            .accessibilityAddTraits(loudspeaker.isOn ? .isSelected : [])
            .accessibilityIdentifier("simpleCallLoudspeaker")
        }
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

/// The caller's words, flowing like captions on TV (see `CallWords`): in one
/// size and one color, new ones at the bottom, and once the room is full all
/// of it moves up by a whole line. A finger can pull the earlier ones back;
/// a few seconds after it lets go the newest are there again, so a stray
/// touch can't leave the person on old words.
private struct SimpleCallWords: View {
    let lines: [TranscriptSegment]
    let largest: Double
    let isSideways: Bool
    let theme: CaptionTheme
    let languageCode: String
    let layout: CallWordsLayout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var heldAt = 0
    @State private var isHeld = false
    private let end = "simpleCallEnd"

    /// What makes the words move: not a word that has room in its line.
    private struct Flow: Equatable {
        let paragraph: UUID?
        let lines: Int
        let isHeld: Bool
    }

    var body: some View {
        GeometryReader { space in
            let size = CallWords.size(largest: largest, room: space.size.height, sideways: isSideways, lineHeight: CallWordsLayout.lineHeight)
            let height = CallWordsLayout.lineHeight(size)
            let paragraphs = layout.paragraphs(of: lines, size: size, width: space.size.width, languageCode: languageCode, isHeld: isHeld)
            let shown = CallWords.linesShown(in: space.size.height, lineHeight: height, paragraphs: paragraphs.map(\.lines.count))
            ScrollViewReader { reader in
                // Built from the bottom up, upside down and back: the place
                // it rests at is the newest line. However the words above it
                // change, nothing has to scroll to bring it back.
                ScrollView {
                    VStack(alignment: .leading, spacing: height * CallWords.paragraphGap) {
                        ForEach(layout.newestFirst(paragraphs)) { paragraph in
                            VStack(spacing: 0) {
                                ForEach(paragraph.lines) { line in
                                    Text(verbatim: line.text)
                                        .font(.system(size: size, weight: .bold))
                                        .contentTransition(.identity)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .frame(height: height)
                                        // Above the last whole line nothing
                                        // is left standing, not even half.
                                        .opacity(isHeld || line.below < shown ? 1 : 0)
                                        .upsideDown()
                                        .transition(.opacity)
                                }
                            }
                            // Hebrew from the right, English from the left,
                            // whatever the language of the screen.
                            .environment(\.layoutDirection, paragraph.readsRightToLeft ? .rightToLeft : .leftToRight)
                            .contentShape(.accessibility, Rectangle())
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(paragraph.text)
                            .accessibilityAddTraits(.isStaticText)
                            .accessibilityIdentifier(paragraph.isNewest ? "newestWords" : "earlierWords")
                            .accessibilitySortPriority(Double(paragraph.above))
                        }
                    }
                    .foregroundStyle(theme.text)
                    .frame(maxWidth: .infinity, minHeight: space.size.height, alignment: .topLeading)
                    .background(alignment: .top) { Color.clear.frame(height: 1).id(end) }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: Flow(paragraph: paragraphs.last?.id, lines: paragraphs.last?.lines.count ?? 0, isHeld: isHeld))
                }
                .upsideDown()
                .scrollIndicators(.hidden)
                .mask { fade(isHeld ? height : 0) }
                .onUserScroll { scrolling in
                    // It also hears when the list was moved by Ozen itself.
                    if scrolling { isHeld = true } else if isHeld { heldAt += 1 }
                }
                .task(id: heldAt) {
                    guard isHeld else { return }
                    try? await Task.sleep(for: .seconds(CallWords.returnsAfterSeconds))
                    guard !Task.isCancelled else { return }
                    isHeld = false
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { reader.scrollTo(end, anchor: .top) }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("simpleCallWords")
    }

    /// Only under a finger, where a line can stand halfway.
    private func fade(_ height: CGFloat) -> some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: height)
            Color.black
        }
    }
}

private extension View {
    func upsideDown() -> some View { scaleEffect(x: 1, y: -1) }
}

/// Breaks a call's words into lines itself, so that each stands in its own
/// place and the screen can show whole ones only. Not observed: it follows
/// from the words, the size and the width.
@MainActor
final class CallWordsLayout {
    struct Line: Identifiable, Equatable {
        /// Its place in the paragraph, which more words don't change.
        let id: Int
        let text: String
        /// How many lines are under it on the screen.
        let below: Int
    }

    struct Paragraph: Identifiable, Equatable {
        let id: UUID
        let text: String
        let readsRightToLeft: Bool
        let isNewest: Bool
        let above: Int
        var lines: [Line]
    }

    private struct Broken {
        let text: String
        let size: Double
        let width: CGFloat
        let lines: [String]
    }

    /// Farther up than anybody pulls the words back in a call.
    private static let kept = 120
    /// A little narrower than the room, so no line is ever squeezed.
    private static let margin = 0.985

    private var joined = CallParagraphs()
    private var broken: [UUID: Broken] = [:]
    private var last: [Paragraph] = []

    /// The oldest first. While a finger holds the words, they stay as they
    /// are: a new line would push away what is being read.
    func paragraphs(of rows: [TranscriptSegment], size: Double, width: CGFloat, languageCode: String, isHeld: Bool) -> [Paragraph] {
        let paragraphs = joined.join(rows.map { CallParagraphs.Row(id: $0.id, text: $0.text, start: $0.startTimestamp, last: $0.lastUpdateTimestamp) })
        if isHeld, !last.isEmpty { return last }
        let code = rows.last?.languageCode(orCurrent: languageCode) ?? languageCode
        var below = 0, result: [Paragraph] = []
        for (above, paragraph) in paragraphs.reversed().enumerated() where below < Self.kept {
            let rightToLeft = CaptionLayout.readsRightToLeft(paragraph.text, languageCode: code)
            var lines = lines(of: paragraph, isNewest: above == 0, size: size, width: width, languageCode: code, rightToLeft: rightToLeft)
            let count = lines.count
            lines = Array(lines.suffix(Self.kept - below))
            result.append(Paragraph(
                id: paragraph.id, text: paragraph.text, readsRightToLeft: rightToLeft, isNewest: above == 0, above: above,
                lines: lines.enumerated().map { Line(id: count - lines.count + $0.offset, text: $0.element, below: below + lines.count - 1 - $0.offset) }
            ))
            below += count
        }
        last = result.reversed()
        return last
    }

    /// As the list is built, from the bottom up.
    func newestFirst(_ paragraphs: [Paragraph]) -> [Paragraph] {
        paragraphs.reversed().map { paragraph in
            var paragraph = paragraph
            paragraph.lines.reverse()
            return paragraph
        }
    }

    private func lines(of paragraph: CallParagraphs.Paragraph, isNewest: Bool, size: Double, width: CGFloat, languageCode: String, rightToLeft: Bool) -> [String] {
        let before = broken[paragraph.id].flatMap { $0.size == size && $0.width == width ? $0 : nil }
        if let before, before.text == paragraph.text, isNewest || before.lines.last != "" { return before.lines }
        var lines = Self.broken(CaptionLayout.displayText(paragraph.text, languageCode: languageCode), size: size, width: width, rightToLeft: rightToLeft)
        // A guess that got shorter keeps its last line free for the next
        // words: everything would go down and right up again.
        if isNewest, let before, before.lines.count > lines.count { lines.append("") }
        broken[paragraph.id] = Broken(text: paragraph.text, size: size, width: width, lines: lines)
        return lines
    }

    static func lineHeight(_ size: Double) -> Double { (UIFont.systemFont(ofSize: size, weight: .bold).lineHeight + size * 0.1).rounded(.up) }

    /// Where the words wrap. Each line carries the direction of the whole
    /// paragraph, also one that has only a name or a number in it.
    static func broken(_ text: String, size: Double, width: CGFloat, rightToLeft: Bool) -> [String] {
        let words = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: size, weight: .bold)])
        let setter = CTTypesetterCreateWithAttributedString(words)
        let string = words.string as NSString
        var lines: [String] = [], start = 0
        while start < string.length {
            let count = max(1, CTTypesetterSuggestLineBreak(setter, start, width * margin))
            let line = string.substring(with: NSRange(location: start, length: count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !line.isEmpty { lines.append((rightToLeft ? "\u{200F}" : "\u{200E}") + line) }
            start += count
        }
        return lines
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
