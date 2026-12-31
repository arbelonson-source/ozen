import Foundation

/// The caller's words in a notice, for a call that was answered without
/// Ozen coming up.
///
/// A phone answered while it is locked should open Ozen by itself, once it
/// has recognized the person. It often doesn't: it stays locked, or unlocks
/// and stays where it was. The person has tapped Accept and has nothing to
/// read, so this isn't for rare cases. It asks nothing about why: Ozen isn't
/// in front, so there is a notice.
@MainActor
public final class CallWordsOutside {
    static let look = Duration.milliseconds(400)
    /// 0.8 seconds. iOS gets that long to open Ozen.
    static let looksBeforeNotice = 2
    /// 3.2 seconds. Whoever has just tapped Accept is looking and needs no
    /// sound. A phone that was put down gets one, once.
    static let looksBeforeSound = 8
    /// 2 seconds. However fast the sentences come, the notice changes no
    /// more often, and always to the newest one.
    static let looksBetweenNotices = 5
    /// Characters. More is cut off at its end, where the newest words are.
    static let roomInANotice = 120
    public static let identifier = "call-words"

    public struct Surroundings {
        var isInFront: @MainActor () -> Bool
        var words: @MainActor () -> String?
        var post: @MainActor (AlertNotificationContent) -> Void
        var withdraw: @MainActor (String) -> Void

        public init(
            isInFront: @escaping @MainActor () -> Bool,
            words: @escaping @MainActor () -> String?,
            post: @escaping @MainActor (AlertNotificationContent) -> Void,
            withdraw: @escaping @MainActor (String) -> Void
        ) {
            self.isInFront = isInFront
            self.words = words
            self.post = post
            self.withdraw = withdraw
        }
    }

    private let around: Surroundings
    private let sleep: @Sendable (Duration) async throws -> Void
    private var watching: Task<Void, Never>?
    private var shown: String?
    /// Looks in a row that found Ozen away.
    private var looksAway = 0
    private var looksSinceNotice = 0
    private var hasSounded = false

    public init(
        _ around: Surroundings,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.around = around
        self.sleep = sleep
    }

    /// Accept was tapped. The words come later, but the way to them has to
    /// be there now.
    public func callAnswered() {
        guard watching == nil else { return }
        (looksAway, hasSounded) = (0, false)
        watching = Task { [weak self, sleep] in
            while (try? await sleep(Self.look)) != nil, !Task.isCancelled { self?.lookAround() }
        }
    }

    public func callOver() {
        watching?.cancel()
        watching = nil
        takeAway()
    }

    public func cameToFront() {
        (looksAway, hasSounded) = (0, false)
        takeAway()
    }

    private func lookAround() {
        guard !around.isInFront() else { return cameToFront() }
        looksAway += 1
        looksSinceNotice += 1
        guard looksAway >= Self.looksBeforeNotice else { return }
        guard shown == nil || looksSinceNotice >= Self.looksBetweenNotices else { return }
        let body = around.words() ?? ""
        let needsSound = !hasSounded && looksAway >= Self.looksBeforeSound
        guard body != shown || needsSound else { return }
        var notice = AlertNotificationContent(
            identifier: Self.identifier, title: tr("לחצו כאן כדי לקרוא את השיחה", "Tap here to read the call"),
            body: body, threadIdentifier: "status", isUrgent: true
        )
        notice.comesUp = true
        around.post(needsSound ? notice : notice.quietly())
        shown = body
        looksSinceNotice = 0
        if needsSound { hasSounded = true }
    }

    private func takeAway() {
        guard shown != nil else { return }
        shown = nil
        around.withdraw(Self.identifier)
    }

    // MARK: - The words

    /// The newest line that is whole: one that still changes would be
    /// replaced before it is read. Until there is one, what was said so far.
    /// A line too long for a notice keeps its last whole sentences.
    public static func sentence(in lines: [TranscriptSegment]) -> String? {
        let said = lines.map { (text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines), isWhole: $0.isCommitted) }.filter { !$0.text.isEmpty }
        guard let text = (said.last(where: \.isWhole) ?? said.last)?.text else { return nil }
        guard text.count > roomInANotice else { return text }
        var kept = ""
        for sentence in sentences(of: text).reversed() {
            guard kept.isEmpty || sentence.count + 1 + kept.count <= roomInANotice else { break }
            kept = kept.isEmpty ? sentence : sentence + " " + kept
        }
        return kept
    }

    /// A stop ends a sentence only before a space: "3.99" is one number.
    private static func sentences(of text: String) -> [String] {
        var sentences: [String] = []
        var words: [Substring] = []
        for word in text.split(whereSeparator: \.isWhitespace) {
            words.append(word)
            guard let last = word.last(where: { !"\"'”’»)".contains($0) }), ".?!…。？！؟።".contains(last) else { continue }
            sentences.append(words.joined(separator: " "))
            words = []
        }
        if !words.isEmpty { sentences.append(words.joined(separator: " ")) }
        return sentences
    }
}
