import Foundation

/// What a phone notification for an alert says.
public struct AlertNotificationContent: Sendable, Equatable {
    /// Reusing an identifier replaces the earlier notification, so a
    /// doorbell ringing twice is one banner, not two.
    public let identifier: String
    public let title: String
    public let body: String
    /// Groups sounds and words separately in Notification Center.
    public let threadIdentifier: String
    public let isUrgent: Bool
    /// Shown or updated without a sound, banner or lit screen: the notice is
    /// already there and only its words change.
    public var isQuiet = false

    public func quietly() -> AlertNotificationContent {
        var copy = self
        copy.isQuiet = true
        return copy
    }

    /// Whether a delivered notification's identifier is one of the sound or
    /// word alerts, as opposed to the app's other notices.
    public static func isAlertIdentifier(_ identifier: String) -> Bool {
        identifier.hasPrefix("sound-") || identifier.hasPrefix("keyword-")
    }

    /// The alerts a return-to-screen sweep may remove: those delivered no
    /// later than when the sweep began, so one that arrives while the
    /// asynchronous listing is still running (the phone already away
    /// again) stays.
    public static func identifiersToWithdraw(_ delivered: [(identifier: String, date: Date)], startedAt: Date) -> [String] {
        delivered
            .filter { $0.date <= startedAt && isAlertIdentifier($0.identifier) }
            .map(\.identifier)
    }
}

/// Decides when an alert should also become a phone notification.
///
/// On screen, a doorbell or her name buzzes and shows a banner. With the
/// phone in a pocket or the screen locked, captions keep running but none
/// of that is seen. So while the app is not in front, alerts turn into
/// notifications. They stay quiet while the app is in front (the banner
/// already shows), and the same sound or word notifies at most once per
/// cooldown, because a name said five times in a minute is one thing to
/// look at.
public struct BackgroundAlertPolicy: Sendable, Equatable {
    public var isEnabled: Bool
    public var cooldownSeconds: Double
    /// While this window is on, only a `.critical` sound still notifies —
    /// her name, an ordinary sound, wait until it ends.
    public var quietHours: QuietHours
    private var lastNotified: [String: TimeInterval] = [:]

    public enum ListeningMode: Equatable, Sendable {
        case stopped, captions, soundsOnly
    }

    public static func listeningMode(isListening: Bool, isListeningForSoundsOnly: Bool) -> ListeningMode {
        if isListeningForSoundsOnly { return .soundsOnly }
        return isListening ? .captions : .stopped
    }

    /// Whether to ask iOS for notification permission now. Alerts with the
    /// screen off are on by default, but the only ask was a skippable
    /// onboarding button: skipped, iOS never asked, and every locked-phone
    /// alert was dropped while Settings showed nothing wrong. `allowed` is
    /// nil while nobody has answered; a "no" is never asked again.
    public static func shouldAskPermission(alertsWhenScreenOff: Bool, allowed: Bool?) -> Bool {
        alertsWhenScreenOff && allowed == nil
    }

    public static func shouldAskPermission(
        alertsWhenScreenOff: Bool, allowed: Bool?, isListening: Bool, isListeningForSoundsOnly: Bool
    ) -> Bool {
        let mode = listeningMode(isListening: isListening, isListeningForSoundsOnly: isListeningForSoundsOnly)
        return mode != .stopped && shouldAskPermission(alertsWhenScreenOff: alertsWhenScreenOff, allowed: allowed)
    }

    @MainActor
    public static func shouldAskPermission(
        readPermission: @MainActor () async -> Bool?,
        currentState: @MainActor () -> (alertsWhenScreenOff: Bool, isListening: Bool, isListeningForSoundsOnly: Bool, isActive: Bool)
    ) async -> Bool {
        let allowed = await readPermission()
        let state = currentState()
        return state.isActive && shouldAskPermission(
            alertsWhenScreenOff: state.alertsWhenScreenOff, allowed: allowed,
            isListening: state.isListening, isListeningForSoundsOnly: state.isListeningForSoundsOnly
        )
    }

    public init(isEnabled: Bool = true, cooldownSeconds: Double = 30, quietHours: QuietHours = .default) {
        self.isEnabled = isEnabled
        self.cooldownSeconds = cooldownSeconds
        self.quietHours = quietHours
    }

    public mutating func notification(
        for alert: SoundAlert, appIsActive: Bool, now: TimeInterval, utcOffsetSeconds: Int = 0
    ) -> AlertNotificationContent? {
        guard alert.event.importance == .critical || !quietHours.isQuiet(now: now, utcOffsetSeconds: utcOffsetSeconds) else {
            return nil
        }
        // By the same key as SoundEventPolicy's own cooldown, not the
        // identifier or the name: two classifier labels for one sound (a
        // ringtone and a phone ringing, a siren and a police siren) must
        // share it, or the classifier flipping labels notifies and buzzes
        // once per label. The names only match in Hebrew.
        let key = "sound-\(SoundEventCatalog.alertKey(for: alert.event))"
        let urgent = alert.event.importance == .critical
        // A continuing critical sound repeats on screen every
        // `defaultCooldownSeconds`; one second less here keeps that repeat
        // from being swallowed by a clock a hair apart from the other policy.
        let cooldown = urgent
            ? min(cooldownSeconds, SoundEventPolicy.defaultCooldownSeconds - 1)
            : cooldownSeconds
        guard shouldNotify(key: key, appIsActive: appIsActive, now: now, cooldown: cooldown) else { return nil }
        return AlertNotificationContent(
            identifier: key,
            title: alert.event.name,
            body: urgent
                ? tr("שימו לב! נשמע עכשיו ליד הטלפון.", "Attention! Heard just now near the phone.")
                : tr("נשמע עכשיו ליד הטלפון.", "Heard just now near the phone."),
            threadIdentifier: "sounds",
            isUrgent: urgent
        )
    }

    public mutating func notification(
        for hit: KeywordHit, lineText: String, appIsActive: Bool, now: TimeInterval, utcOffsetSeconds: Int = 0
    ) -> AlertNotificationContent? {
        guard !quietHours.isQuiet(now: now, utcOffsetSeconds: utcOffsetSeconds) else { return nil }
        let key = "keyword-\(hit.match.alertID.uuidString)"
        guard shouldNotify(key: key, appIsActive: appIsActive, now: now, cooldown: cooldownSeconds) else { return nil }
        return AlertNotificationContent(
            identifier: key,
            title: tr("נאמר: %1", "Said: %1", args: ["\(AlertSuggestions.shown(hit.match.phrase, in: Localization.language))"]),
            // On the lock screen too, a line opening with an English word
            // would otherwise read out of order, and a phone number said in
            // it would read from its last group ("4567 123 050").
            body: Self.rightToLeft(CaptionLayout.isolatingNumbers(Self.excerpt(lineText, around: hit.match))),
            threadIdentifier: "keywords",
            isUrgent: false
        )
    }

    private mutating func shouldNotify(key: String, appIsActive: Bool, now: TimeInterval, cooldown: Double) -> Bool {
        guard isEnabled, !appIsActive else { return false }
        // `now` is wall-clock time, which can go backward (an NTP sync, a
        // manual clock change). Without the `now >= last` guard, a
        // backward jump makes `now - last` deeply negative — always
        // "under" the cooldown — silently suppressing a genuinely new
        // alert until real time catches back up to where the clock used
        // to read.
        if let last = lastNotified[key], now >= last, now - last < cooldown {
            return false
        }
        lastNotified[key] = now
        return true
    }

    /// What a sound alert looks like on the lock screen, for trying it out
    /// from Settings: Focus modes, notification summaries and a muted app
    /// can each keep the real ones away, and the time to find that out is
    /// not when the doorbell rings.
    public static var testNotification: AlertNotificationContent {
        AlertNotificationContent(
            identifier: "test-alert",
            title: tr("בדיקה: צלצול בדלת", "Test: doorbell"),
            body: tr(
                "כך נראית התראה של אוזן כשהטלפון בכיס או נעול.",
                "This is what a notification from Ozen looks like when the phone is in a pocket or locked."
            ),
            threadIdentifier: "sounds",
            isUrgent: false
        )
    }

    private static func rightToLeft(_ text: String) -> String {
        CaptionLayout.marked(text)
    }

    /// `excerpt` with the word that was said in it. A long line was quoted
    /// from its start, so the lock screen could show 120 letters of other
    /// talk and not the call. A name early in the line still gives its
    /// start; otherwise the quote starts a few words before the name.
    static func excerpt(_ text: String, around match: KeywordMatch, limit: Int = 120) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let starts = HebrewText.captionWordStarts(in: trimmed)
        guard trimmed.count > limit, starts.indices.contains(match.wordIndex) else { return excerpt(trimmed, limit: limit) }
        let word = starts[match.wordIndex]
        // Chinese is written without spaces: the word is the whole run.
        let name = trimmed.range(of: match.matchedText, options: .literal, range: word..<trimmed.endIndex)?.lowerBound ?? word
        let offset = trimmed[..<name].count
        guard offset + match.matchedText.count > limit - 20 else { return excerpt(trimmed, limit: limit) }
        let from = max(0, min(offset - 40, trimmed.count - limit))
        var start = trimmed.index(trimmed.startIndex, offsetBy: from)
        if from > 0, let space = trimmed[trimmed.index(before: start)..<name].firstIndex(of: " ") {
            start = trimmed.index(after: space)
        }
        return "…" + excerpt(String(trimmed[start...]), limit: limit)
    }

    /// Notification bodies get cut off by the system anyway; cut at a word
    /// so the reader sees whole words and an ellipsis.
    static func excerpt(_ text: String, limit: Int = 120) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        let clipped = trimmed.prefix(limit)
        let atWord = clipped.lastIndex(of: " ").map { clipped[..<$0] } ?? clipped
        return atWord.trimmingCharacters(in: .whitespaces) + "…"
    }
}

/// The lock-screen test from Settings. Its 10 seconds used to start at the
/// tap, and iOS shows nothing while Ozen is open, so anyone who locked the
/// phone after second 10 (a slow reader at large text, Switch Control,
/// VoiceOver) got nothing and could decide alerts don't work. The tap now
/// only arms the test; it goes out a few seconds after Ozen leaves the
/// screen, if that is within two minutes, and only once.
public struct LockScreenTest: Sendable, Equatable {
    public static let lockWindow: TimeInterval = 120
    public static let delayAfterLock: TimeInterval = 3

    public private(set) var armedAt: TimeInterval?

    public init() {}

    public mutating func arm(at now: TimeInterval) {
        armedAt = now
    }

    /// How long after leaving the screen at `now` to send the test, or nil
    /// when none is waiting. Either way it is no longer armed.
    public mutating func delayOnLeaving(at now: TimeInterval) -> TimeInterval? {
        defer { armedAt = nil }
        guard let armedAt, now >= armedAt, now - armedAt <= Self.lockWindow else { return nil }
        return Self.delayAfterLock
    }
}
