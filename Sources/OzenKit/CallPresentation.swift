import Foundation

/// What the screens say about a call: who it is from and how it ended. The
/// name is only what a caller typed and the number only what the phone
/// company passed on, so neither is ever matched to a saved voice.
public enum CallPresentation {
    /// The longest text the home computer passes on to the caller's page.
    public static let typedLimit = 500

    /// On the ringing card, which only a call by link has: "Name they
    /// typed: Dana", never the name alone.
    public static func who(_ call: IncomingCall) -> String {
        let name = cleaned(call.name)
        if call.source == .line { return number(call.from).map(leftToRight) ?? CallText.unknownNumber }
        return name.isEmpty ? CallText.noName : CallText.typedName(isolated(name))
    }

    /// Over the captions during a call. A typed name stands in quotes.
    public static func title(_ call: IncomingCall) -> String {
        if call.source == .line { return number(call.from).map { CallText.historyTitle(leftToRight($0)) } ?? CallText.callFromUnknown }
        let name = cleaned(call.name)
        return name.isEmpty ? CallText.callByLink : CallText.callWithTyped(isolated(name))
    }

    /// Saved with the conversation, so without direction marks.
    public static func historyTitle(_ call: IncomingCall) -> String {
        if call.source == .line { return number(call.from).map(CallText.historyTitle) ?? CallText.callFromUnknown }
        let name = cleaned(call.name)
        return name.isEmpty ? CallText.callByLink : CallText.historyTitle(name)
    }

    /// Over the caller's lines. "(in the call)" keeps a typed "Dana" apart
    /// from the saved voice of a Dana in the room.
    public static func speaker(_ call: IncomingCall) -> String {
        let name = cleaned(call.name)
        return call.source == .link && !name.isEmpty ? CallText.speakerInCall(name) : CallText.unnamedSpeaker
    }

    public static func duration(_ seconds: TimeInterval) -> String {
        let whole = Int(max(0, seconds))
        let tail = twoDigits(whole % 60)
        return whole >= 3_600 ? "\(whole / 3_600):\(twoDigits(whole / 60 % 60)):\(tail)" : "\(whole / 60):\(tail)"
    }

    /// The number as people in Israel write it, so a familiar one looks
    /// familiar: +972501234567 is 050-123-4567. Any other comes as it is.
    public static func number(_ from: String?) -> String? {
        guard let from, let digits = CallerNumber.digits(from) else { return nil }
        let international = from.contains("+") || digits.hasPrefix("00")
        var local = digits.hasPrefix("00") ? String(digits.dropFirst(2)) : digits
        if local.hasPrefix("972"), local.count >= 11 {
            local = "0" + local.dropFirst(3)
        } else if international {
            return "+" + local
        }
        guard local.hasPrefix("0"), local.count == 9 || local.count == 10 else { return local }
        let area = local.prefix(local.count - 7), rest = local.suffix(7)
        return "\(area)-\(rest.prefix(3))-\(rest.suffix(4))"
    }

    public static func ringingNotice(_ call: IncomingCall) -> AlertNotificationContent {
        AlertNotificationContent(
            identifier: noticeIdentifier(call.id), title: CallText.ringing,
            body: "\(who(call)). \(CallText.openToAnswer)", threadIdentifier: AlertNotificationContent.callCategory, isUrgent: true
        )
    }

    public static func missedNotice(_ call: IncomingCall, at time: String) -> AlertNotificationContent {
        AlertNotificationContent(
            identifier: noticeIdentifier(call.id), title: CallText.missed,
            body: "\(who(call)) · \(time)", threadIdentifier: AlertNotificationContent.callCategory, isUrgent: false
        ).quietly()
    }

    public static func noticeIdentifier(_ callID: String) -> String { "call-\(callID)" }

    static func cleaned(_ name: String) -> String {
        let kept = name.unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .surrogate, .privateUse, .unassigned, .lineSeparator, .paragraphSeparator:
                // Joiners hold an emoji or an Indic letter together.
                return scalar == "\u{200D}" || scalar == "\u{200C}" || scalar.properties.isWhitespace
            default: return true
            }
        }
        return String(String(String.UnicodeScalarView(kept)).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(40))
    }

    private static func isolated(_ text: String) -> String { "\u{2068}\(text)\u{2069}" }
    private static func leftToRight(_ text: String) -> String { "\u{2066}\(text)\u{2069}" }
    private static func twoDigits(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
}

/// Why a call is over, as the person sees it. The line says only that this
/// phone hung up; whether the person did, a phone call took the microphone
/// or captions stopped is known only here.
public enum CallEnding: Sendable, Equatable, CaseIterable {
    case missed, callerLeft, hungUp, declined, lineLost, answeredElsewhere, phoneCall, captionsStopped

    public enum HungUpBy: Sendable { case person, phoneCall, captionsStopping }

    public init(_ reason: CallEndReason, answered: Bool, hungUpBy: HungUpBy = .person) {
        switch reason {
        case .declined: self = .declined
        case .answeredElsewhere: self = .answeredElsewhere
        case .callerLeft: self = answered ? .callerLeft : .missed
        case .noAnswer: self = .missed
        case .lineLost: self = answered ? .lineLost : .missed
        case .hungUp:
            switch hungUpBy {
            case .phoneCall: self = answered ? .phoneCall : .missed
            case .captionsStopping: self = answered ? .captionsStopped : .missed
            case .person: self = answered ? .hungUp : .missed
            }
        }
    }

    public var title: String { self == .missed ? CallText.missed : CallText.ended }

    /// Nil for a missed call, whose card says who called and when.
    public var detail: String? {
        switch self {
        case .missed: nil
        case .callerLeft: CallText.callerLeft
        case .hungUp: CallText.youHungUp
        case .declined: CallText.youDeclined
        case .lineLost: CallText.lineLost
        case .answeredElsewhere: CallText.answeredElsewhere
        case .phoneCall: CallText.phoneCallCameIn
        case .captionsStopped: CallText.captionsStopped
        }
    }

    /// What the person did themselves needs no closing. Anything else may
    /// have happened while they looked away, and they couldn't hear it. The
    /// simple screen always goes back by itself. All that is without a
    /// choice; after a call that was answered and then hung up, the time the
    /// person chose counts instead, on both (see `CallScreenStay`).
    public func hidesAfter(simple: Bool, stays: Int = CallScreenStay.standard) -> TimeInterval? {
        if followsTheChoice, CallScreenStay.known(stays) != CallScreenStay.standard { return CallScreenStay.seconds(stays) }
        if simple { return TimeInterval(CallScreenStay.standard) }
        switch self {
        case .hungUp, .answeredElsewhere: return 6
        case .declined: return 30
        case .missed, .callerLeft, .lineLost, .phoneCall, .captionsStopped: return nil
        }
    }

    public var followsTheChoice: Bool { self == .hungUp || self == .callerLeft }

    /// Whether to buzz once: the person can't hear that nobody is there.
    public var buzzes: Bool { [.callerLeft, .lineLost, .phoneCall, .captionsStopped].contains(self) }
}

/// Hanging up takes one tap, as on any phone: a second one to confirm would
/// be a question. What guards the button is where it is, and that it hears
/// nothing right after its screen came up, while a hand may still be on its
/// way to something that was there before.
public struct FirstTouches: Sendable, Equatable {
    public static let unheardFor: TimeInterval = 2
    private let since: TimeInterval
    private let unheardFor: TimeInterval

    public init(since: TimeInterval, unheardFor: TimeInterval = Self.unheardFor) {
        self.since = since
        self.unheardFor = unheardFor
    }

    public func count(at now: TimeInterval) -> Bool { now - since >= unheardFor }
}
