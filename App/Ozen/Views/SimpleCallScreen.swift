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
    /// The phone's own microphone gives only silence, so no alarm in the
    /// room would be noticed. The caller's words go on.
    var roomUnheard = false
    let lines: [TranscriptSegment]
    let display: DisplayPreferences
    let theme: CaptionTheme
    let languageCode: String
    let onHangUp: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // Here and not with the words: captions that stop for a moment take the
    // words away, and back again she goes on reading where she was.
    @State private var sizes = SentenceSizes()
    @State private var shownPart: SentencePart?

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
                            middle(size: size)
                            if showsWords { note(size: size, lines: 1) }
                        }
                        VStack(spacing: 12) {
                            who
                            Spacer(minLength: 0)
                            ending(size: size * 0.75, grows: .bottom) { hangUp }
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
                                if showsWords { note(size: size, lines: 2) }
                                // Away from the words, where a finger
                                // scrolls, and from the edges, where a hand
                                // holds the phone.
                                hangUp.padding(.horizontal, 32)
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
        .announcing(CallText.roomUnheard, whenTurningTrue: details.contains(CallText.roomUnheard), alsoWhenFirstShown: true)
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

    /// Under the line, or after the last words: why there are none, then
    /// what the phone can't hear, and only without that a caller's silence.
    static func details(_ moment: Moment, nobodySpeaks: Bool, roomUnheard: Bool) -> [String] {
        let connected = switch moment {
        case .connecting, .ended: false
        case .gettingReady, .waitingForWords, .noWords, .reading: true
        }
        var said = [moment.detail].compactMap { $0 }
        if connected, roomUnheard {
            said.append(CallText.roomUnheard)
        } else if nobodySpeaks, moment == .waitingForWords || moment == .reading {
            said.append(CallText.nobodySpeaks)
        }
        return said
    }

    private var details: [String] { Self.details(moment, nobodySpeaks: nobodySpeaks, roomUnheard: roomUnheard) }

    /// The words stay on the screen when the call is over, but not when
    /// captions can't go on: then the screen says so where they were.
    private var showsWords: Bool {
        if case .noWords = moment { return false }
        return !lines.isEmpty
    }

    @ViewBuilder
    private func middle(size: Double) -> some View {
        if showsWords {
            SimpleCallWords(lines: lines, display: large(size), theme: theme, languageCode: languageCode, sizes: sizes, shownPart: $shownPart)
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

/// The caller's words, newest at the bottom and always whole (see
/// `CallSentence`). A finger can pull the earlier ones back; a few seconds
/// after it lets go the newest are there again, so a stray touch can't leave
/// the person on old words.
private struct SimpleCallWords: View {
    let lines: [TranscriptSegment]
    let display: DisplayPreferences
    let theme: CaptionTheme
    let languageCode: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let sizes: SentenceSizes
    @Binding var shownPart: SentencePart?
    @State private var heldAt = 0
    @State private var isHeld = false

    private static let shown = 60
    private static let returnsAfter: Duration = .seconds(8)
    private let end = "simpleCallEnd"

    private struct Newest: Equatable {
        let id: UUID?
        let text: String?
        let part: Int
        let room: CGSize
    }

    private struct Turn: Equatable {
        let sentence: UUID?
        let part: Int
        let hasNext: Bool
    }

    var body: some View {
        GeometryReader { space in
            let newest = lines.last
            let whole = newest.map { sizes.newest(id: $0.id, text: words(of: $0), top: display.fontSize, room: space.size) }
            let part = part(of: newest, count: whole?.parts.count ?? 0)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: SentenceSizes.gap) {
                        ForEach(lines.suffix(Self.shown).dropLast()) { row($0, text: $0.text, size: sizes.size(of: $0.id) ?? display.fontSize) }
                        // Nothing after it: a sentence may need all the room
                        // there is, down to the last point.
                        VStack(spacing: 0) {
                            if let newest, let whole {
                                row(newest, text: whole.parts.isEmpty ? newest.text : whole.parts[part], size: whole.size)
                                    .accessibilityLabel(newest.text)
                                    .accessibilityIdentifier("newestSentence \(part + 1)/\(max(1, whole.parts.count))")
                                    .id(part)
                                    .transition(.opacity)
                            }
                        }
                        .id(end)
                    }
                    .frame(maxWidth: .infinity, minHeight: space.size.height, alignment: .bottomLeading)
                }
                .scrollIndicators(.hidden)
                .mask { fade(over: space.size.height - (whole?.height ?? 0)) }
                .onUserScroll { scrolling in
                    isHeld = true
                    if !scrolling { heldAt += 1 }
                }
                .onAppear { reader.scrollTo(end, anchor: .bottom) }
                .onChange(of: Newest(id: newest?.id, text: newest?.text, part: part, room: space.size)) { _, _ in
                    if !isHeld { reader.scrollTo(end, anchor: .bottom) }
                }
                .task(id: heldAt) {
                    guard isHeld else { return }
                    try? await Task.sleep(for: Self.returnsAfter)
                    guard !Task.isCancelled else { return }
                    isHeld = false
                    reader.scrollTo(end, anchor: .bottom)
                }
            }
            // The next part comes at a calm reading pace, and only once
            // there is one: the last stays until somebody speaks again.
            .task(id: Turn(sentence: newest?.id, part: part, hasNext: part + 1 < (whole?.parts.count ?? 0))) {
                guard let newest, let whole, part + 1 < whole.parts.count else { return }
                let read = sizes.secondsShown(SentencePart(sentence: newest.id, index: part))
                try? await Task.sleep(for: .seconds(max(0, CallSentence.seconds(for: whole.parts[part]) - read)))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { shownPart = SentencePart(sentence: newest.id, index: part + 1) }
            }
        }
        .accessibilityIdentifier("simpleCallWords")
    }

    private func words(of line: TranscriptSegment) -> String {
        CaptionLayout.displayText(line.text, languageCode: line.languageCode(orCurrent: languageCode))
    }

    private func part(of newest: TranscriptSegment?, count: Int) -> Int {
        guard let newest, let shownPart, shownPart.sentence == newest.id else { return 0 }
        return min(shownPart.index, max(0, count - 1))
    }

    private func row(_ line: TranscriptSegment, text: String, size: Double) -> some View {
        var line = line, display = display
        line.text = text
        display.fontSize = size
        return CaptionRow(
            segment: line, speakerName: nil, showsSpeakerLabel: false, display: display, theme: theme,
            isKeywordHit: false, isStarred: false, isUncertain: false,
            languageCode: line.languageCode(orCurrent: languageCode)
        )
        // No phone number to tap by accident.
        .allowsHitTesting(false)
    }

    /// Only over the earlier words, never over the newest sentence.
    private func fade(over room: CGFloat) -> some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: max(0, min(display.fontSize * 1.2, room - SentenceSizes.gap)))
            Color.black
        }
    }
}

struct SentencePart: Equatable {
    let sentence: UUID
    let index: Int
}

/// The size each sentence of a call has come down to. Not observed: it only
/// remembers what follows from the words and the room.
@MainActor
final class SentenceSizes {
    struct Whole: Equatable {
        let size: Double
        let height: CGFloat
        /// Empty while the whole sentence fits.
        let parts: [String]
    }

    static let gap: CGFloat = 24
    private var sentences: [UUID: CallSentence] = [:]
    private var last: (id: UUID, text: String, room: CGSize, whole: Whole)?

    func size(of id: UUID) -> Double? { sentences[id]?.size }

    private var shown: (part: SentencePart, since: TimeInterval)?

    /// How long this part has been there to read, from the first time it was
    /// shown: a moment without the words doesn't start it over.
    func secondsShown(_ part: SentencePart, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TimeInterval {
        if let shown, shown.part == part { return now - shown.since }
        shown = (part, now)
        return 0
    }

    func newest(id: UUID, text: String, top: Double, room: CGSize) -> Whole {
        if let last, last.id == id, last.text == text, last.room == room { return last.whole }
        // Turned or resized, a screen starts over with what is on it.
        if let last, last.room != room { sentences = [:] }
        var sentence = sentences[id] ?? CallSentence(top: top)
        sentence.update { Self.height(of: text, size: $0, width: room.width) <= room.height }
        sentences[id] = sentence
        let parts = sentence.isInParts
            ? CallSentence.parts(of: text) { Self.height(of: $0, size: sentence.size, width: room.width) <= room.height }
            : []
        let whole = Whole(
            size: sentence.size,
            height: min(room.height, Self.height(of: parts.first ?? text, size: sentence.size, width: room.width)), parts: parts
        )
        last = (id, text, room, whole)
        return whole
    }

    /// As `CaptionRow` sets it: bold, with its line spacing. A little
    /// narrower than the row, since a number in it may be drawn heavier.
    static func height(of text: String, size: Double, width: CGFloat) -> CGFloat {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = size * 0.15
        let words = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: size, weight: .bold), .paragraphStyle: paragraph])
        let bounds = words.boundingRect(
            with: CGSize(width: width * 0.97, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil
        )
        return max(44, bounds.height.rounded(.up) + 2)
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
