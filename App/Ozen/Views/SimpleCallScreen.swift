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
    let nobodySpeaks: Bool
    /// The microphone doesn't reach the caller, for whatever reason. The
    /// caller's words go on.
    let callerUnheard: Bool
    let endsSoon: Bool
    let lines: [TranscriptSegment]
    let display: DisplayPreferences
    let theme: CaptionTheme
    let languageCode: String
    let onHangUp: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // Here and not with the words: captions that stop for a moment take the
    // words away, and back again they stand as they did.
    @State private var layout: CallWordsLayout

    init(
        title: String, moment: Moment, nobodySpeaks: Bool = false, callerUnheard: Bool = false, endsSoon: Bool = false,
        lines: [TranscriptSegment], display: DisplayPreferences, theme: CaptionTheme, languageCode: String,
        layout: CallWordsLayout? = nil, onHangUp: @escaping () -> Void
    ) {
        self.title = title
        self.moment = moment
        self.nobodySpeaks = nobodySpeaks
        self.callerUnheard = callerUnheard
        self.endsSoon = endsSoon
        self.lines = lines
        self.display = display
        self.theme = theme
        self.languageCode = languageCode
        self.onHangUp = onHangUp
        _layout = State(initialValue: layout ?? CallWordsLayout())
    }

    private var isOver: Bool { if case .ended = moment { true } else { false } }

    /// As large as the screen can take: about five words to a line on an
    /// iPad and two or three on a phone. Never smaller than the size chosen
    /// for captions.
    static func fontSize(for size: CGSize, chosen: Double) -> Double {
        max(chosen, min(96, max(50, (min(size.width, size.height) * 0.142).rounded())))
    }

    /// Beside the words, with the phone sideways: who it is and the button.
    static func columnWidth(_ width: Double) -> Double { min(220, width * 0.27) }

    var body: some View {
        GeometryReader { space in
            let sideways = space.size.width > space.size.height && space.size.height < 500
            let size = Self.fontSize(for: space.size, chosen: display.fontSize)
            let column = Self.columnWidth(space.size.width), width = space.size.width - 32
            Group {
                if sideways {
                    HStack(spacing: 32) {
                        VStack(spacing: 8) {
                            middle(size: size, width: width - 44 - column, isSideways: true)
                            if showsWords { note(size: size, lines: 1) }
                        }
                        VStack(spacing: 12) {
                            who
                            Spacer(minLength: 0)
                            ending(size: size * 0.75, width: column, grows: .bottom) { hangUp(width: column) }
                        }
                        .frame(width: column)
                        .padding(.trailing, 12)
                    }
                } else {
                    VStack(spacing: 12) {
                        who
                        middle(size: size, width: width)
                        ending(size: size, width: width, grows: .top) {
                            VStack(spacing: 24) {
                                if showsWords { note(size: size, lines: 2) }
                                // Away from the words, where a finger
                                // scrolls, and from the edges, where a hand
                                // holds the phone.
                                hangUp(width: width - 64).padding(.horizontal, 32)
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
            .minimumScaleFactor(0.45)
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
    private func middle(size: Double, width: Double, isSideways: Bool = false) -> some View {
        if showsWords {
            SimpleCallWords(lines: lines, largest: size, isSideways: isSideways, needsLarge: display.fontSize > CallWords.largeCaptions, theme: theme, languageCode: languageCode, layout: layout)
                .transition(.opacity)
        } else {
            saying(size: size, width: width)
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
    private func ending(size: Double, width: Double, grows edge: Alignment, @ViewBuilder of button: () -> some View) -> some View {
        button()
            .overlay(alignment: edge) {
                if isOver, showsWords { saying(size: size, width: width).fixedSize(horizontal: false, vertical: true).transition(.opacity) }
            }
    }

    private func saying(size: Double, width: Double) -> some View {
        VStack(spacing: size * 0.3) {
            if let line = moment.line {
                Text(line)
                    .font(.system(size: WholeWords.size(size * 0.72, .semibold, of: line, in: width), weight: .semibold))
                    .foregroundStyle(theme.text)
            }
            ForEach(details, id: \.self) { detail in
                Text(detail)
                    .font(.system(size: WholeWords.size(size * 0.55, .medium, of: detail, in: width), weight: .medium))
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

    @ViewBuilder
    private func hangUp(width: Double) -> some View {
        // Its room stays when the call is over, so nothing jumps.
        SimpleHangUpButton(theme: theme, width: min(width, 460), onHangUp: onHangUp)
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
    let needsLarge: Bool
    let theme: CaptionTheme
    let languageCode: String
    let layout: CallWordsLayout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var heldAt = 0
    @State private var isHeld = false
    /// How far down the words had come when they last stood still. The lines
    /// since then are still rising into their place, and that is the only
    /// thing that ever moves: a word that comes or changes does so in place.
    @State private var settled: Settled?
    /// How many lines the last rise was.
    @State private var risen = 0.0
    private let end = "simpleCallEnd"

    private struct Settled: Equatable {
        let depth: Double
        let size: Double
        let width: CGFloat
    }

    var body: some View {
        GeometryReader { space in
            let size = layout.size(largest: largest, room: space.size, isSideways: isSideways, needsLarge: needsLarge || dynamicTypeSize >= .accessibility3)
            let height = CallWordsLayout.lineHeight(size)
            let paragraphs = layout.paragraphs(of: lines, size: size, width: space.size.width, languageCode: languageCode, isHeld: isHeld)
            let shown = CallWords.shown(in: space.size.height, lineHeight: height, paragraphs: paragraphs.map(\.lines.count))
            let now = Settled(depth: layout.depth, size: size, width: space.size.width)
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
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .frame(height: height)
                                        .upsideDown()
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
                    .transaction { $0.animation = nil }
                    .frame(maxWidth: .infinity, minHeight: space.size.height, alignment: .topLeading)
                    .background(alignment: .top) { Color.clear.frame(height: 1).id(end) }
                }
                .upsideDown()
                .scrollIndicators(.hidden)
                .modifier(Rising(by: rise(to: now, shown: shown.lines) * height, of: risen * height))
                .clipped()
                .mask(alignment: .bottom) { window(shown.height, fading: height) }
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
            .onChange(of: now, initial: true) { _, now in
                let rise = rise(to: now, shown: shown.lines)
                risen = rise
                withAnimation(rise > 0 ? .easeOut(duration: 0.3) : nil) { settled = now }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("simpleCallWords")
    }

    /// In lines. None after the phone was turned: the words are all in new
    /// places then.
    private func rise(to now: Settled, shown: Int) -> Double {
        guard let settled, settled.size == now.size, settled.width == now.width, !isHeld, !reduceMotion else { return 0 }
        return max(0, min(now.depth - settled.depth, Double(shown)))
    }

    /// Exactly as high as the whole lines: above them nothing is left
    /// standing, not even half. Only under a finger a line can stand
    /// halfway, and it fades there.
    @ViewBuilder
    private func window(_ height: Double, fading: Double) -> some View {
        if isHeld {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: fading)
                Color.black
            }
        } else {
            Color.black.frame(height: height)
        }
    }
}

/// Draws the words lower by what they still have to rise, and a new line
/// not before the others have made room for it: it would come in with its
/// lower half cut. Only where they are drawn: VoiceOver and a finger find
/// all of them in their place at once.
struct Rising: ViewModifier, Animatable {
    var by: Double
    /// The whole way of this rise.
    let of: Double
    var animatableData: Double {
        get { by }
        set { by = newValue }
    }

    /// The room at the bottom where the new line isn't shown yet.
    static func waiting(by: Double, of whole: Double) -> Double { by < 0.5 ? 0 : max(0, whole - by) }

    func body(content: Content) -> some View {
        content
            .offset(y: by)
            .mask(alignment: .top) { Color.black.padding(.bottom, Self.waiting(by: by, of: of)) }
    }
}

private extension View {
    func upsideDown() -> some View { scaleEffect(x: 1, y: -1) }
}

/// Breaks a call's words into lines itself (see `CallLines`), so that each
/// stands in its own place and the screen can show whole ones only. Not
/// observed: it follows from the words, the size and the width.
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

    private struct Room: Equatable {
        let width: CGFloat
        let largest: Double
        let isSideways: Bool
        let needsLarge: Bool
    }

    /// Farther up than anybody pulls the words back in a call.
    private static let kept = 120
    /// A little narrower than the room, so no line is ever squeezed.
    private static let margin = 0.985

    private var chosen: (for: Room, size: Double)?
    var chosenSize: Double? { chosen?.size }
    private var joined = CallParagraphs()
    private var broken: [UUID: CallLines] = [:]
    private var brokenFor: (size: Double, width: CGFloat) = (0, 0)
    private var newest: UUID?
    private var last: [Paragraph] = []
    /// How many lines there are in all, a half for each space between
    /// paragraphs. It only ever grows, except when the phone is turned.
    private(set) var depth = 0.0

    /// Chosen once and kept until the phone is turned or the person changes
    /// the text size, also when the room changes as the call ends.
    func size(largest: Double, room: CGSize, isSideways: Bool, needsLarge: Bool) -> Double {
        let now = Room(width: room.width, largest: largest, isSideways: isSideways, needsLarge: needsLarge)
        if let chosen, chosen.for == now { return chosen.size }
        let size = CallWords.size(largest: largest, room: room.height, sideways: isSideways, large: needsLarge, lineHeight: Self.lineHeight)
        chosen = (now, size)
        return size
    }

    /// The oldest first. While a finger holds the words, they stay as they
    /// are: a new line would push away what is being read.
    func paragraphs(of rows: [TranscriptSegment], size: Double, width: CGFloat, languageCode: String, isHeld: Bool) -> [Paragraph] {
        let paragraphs = joined.join(rows.map { CallParagraphs.Row(id: $0.id, text: $0.text, start: $0.startTimestamp, last: $0.lastUpdateTimestamp) })
        if isHeld, !last.isEmpty { return last }
        if brokenFor != (size, width) { (broken, brokenFor) = ([:], (size, width)) }
        let code = rows.last?.languageCode(orCurrent: languageCode) ?? languageCode
        var below = 0, result: [Paragraph] = []
        if let newest, newest != paragraphs.last?.id { broken[newest]?.finish() }
        newest = paragraphs.last?.id
        for (above, paragraph) in paragraphs.reversed().enumerated() {
            let rightToLeft = CaptionLayout.readsRightToLeft(paragraph.text, languageCode: code)
            broken[paragraph.id, default: CallLines()].update(CaptionLayout.flowingText(paragraph.text, languageCode: code)) {
                Self.width(of: $0, size: size) <= width * Self.margin
            }
            let all = broken[paragraph.id]?.lines ?? []
            let lines = all.suffix(max(0, Self.kept - below))
            if !lines.isEmpty {
                result.append(Paragraph(
                    id: paragraph.id, text: paragraph.text, readsRightToLeft: rightToLeft, isNewest: above == 0, above: above,
                    lines: lines.enumerated().map { at, text in
                        Line(id: all.count - lines.count + at, text: Self.directed(text, rightToLeft: rightToLeft), below: below + lines.count - 1 - at)
                    }
                ))
            }
            below += all.count
        }
        depth = Double(below) + Double(max(0, paragraphs.count - 1)) * CallWords.paragraphGap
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

    static func lineHeight(_ size: Double) -> Double { (UIFont.systemFont(ofSize: size, weight: .bold).lineHeight + size * 0.1).rounded(.up) }

    /// Each line carries the direction of the whole paragraph, also one that
    /// has only a name or a number in it.
    static func directed(_ line: String, rightToLeft: Bool) -> String { line.isEmpty ? "" : (rightToLeft ? "\u{200F}" : "\u{200E}") + line }

    static func width(of text: String, size: Double, weight: UIFont.Weight = .bold) -> Double {
        let line = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: size, weight: weight)])
        return CTLineGetTypographicBounds(CTLineCreateWithAttributedString(line), nil, nil, nil)
    }
}

/// A text that has no room for its longest word breaks it anywhere, without
/// a hyphen, and in some languages one word is as wide as a small phone. So
/// the letters are only as large as that word allows.
@MainActor
enum WholeWords {
    static func size(_ size: Double, _ weight: UIFont.Weight, of text: String, in width: Double) -> Double {
        let widest = text.split(whereSeparator: \.isWhitespace).map { CallWordsLayout.width(of: String($0), size: size, weight: weight) }.max() ?? 0
        // Chinese needs no spaces, and may break between any two characters.
        guard widest > width, width > 0, !text.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) else { return size }
        return (size * width / widest * 0.98 * 2).rounded(.down) / 2
    }
}

/// One tap, as on any phone. See `FirstTouches` for what guards it.
struct SimpleHangUpButton: View {
    let theme: CaptionTheme
    let width: Double
    let onHangUp: () -> Void
    @State private var touches = FirstTouches(since: ProcessInfo.processInfo.systemUptime)
    @ScaledMetric(relativeTo: .title) private var titleSize = 28.0

    /// The icon beside the words, or above them where both have no room in
    /// one row.
    static func label(_ text: String, size: Double, width: Double) -> (size: Double, isStacked: Bool) {
        let room = width - 32, beside = room - size * 1.4 - 12
        if WholeWords.size(size, .bold, of: text, in: beside) == size { return (size, false) }
        return (WholeWords.size(size, .bold, of: text, in: room), true)
    }

    var body: some View {
        let label = Self.label(CallText.hangUp, size: min(38, max(28, titleSize)), width: width)
        let layout = label.isStacked ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        Button {
            if touches.count(at: ProcessInfo.processInfo.systemUptime) { onHangUp() }
        } label: {
            layout {
                Image(systemName: "phone.down.fill").accessibilityHidden(true)
                Text(CallText.hangUp).multilineTextAlignment(.center)
            }
            .font(.system(size: label.size, weight: .bold))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 84)
        }
        .buttonStyle(CallButtonStyle(fill: Color.red.deepShade, words: .white, edge: .clear))
        .frame(maxWidth: 460)
        .accessibilityLabel(CallText.hangUp)
        .accessibilityIdentifier("simpleCallHangUp")
    }
}
