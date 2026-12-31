import Foundation

/// Who the phone's own call screen says is calling.
public struct SystemCaller: Sendable, Equatable {
    /// iOS looks it up in the contacts and shows the name and picture.
    public let number: String?
    /// Shown as it is, for a caller without a number.
    public let text: String

    public init(number: String?, text: String = "") {
        self.number = number
        self.text = number == nil ? text : ""
    }
}

/// Why the system didn't show a call.
public enum SystemCallRefusal: Sendable, Equatable, CaseIterable {
    /// It already shows a call with this id.
    case alreadyThere
    /// A Focus, such as Do Not Disturb: as for any call, nothing rings.
    case silenced
    /// The person blocked this number.
    case blocked
    /// The system can't show calls from Ozen at all.
    case unavailable
}

public enum SystemCallEnd: Sendable, Equatable, CaseIterable {
    case failed, callerLeft, unanswered, answeredElsewhere
}

/// Something done in Ozen that the system has to know about.
public enum SystemCallRequest: Sendable, Equatable {
    case answer(UUID)
    case end(UUID)
    case mute(UUID, Bool)
}

/// An answer the person gave on the system's screen, which says
/// "connecting" until one of these is called, once.
@MainActor
public protocol SystemCallAnswer: AnyObject {
    func isConnected()
    func hasFailed()
}

/// The iPhone's own call screen. `PhoneCallScreen` is the real one, over
/// CallKit.
@MainActor
public protocol SystemCallScreen: AnyObject {
    var listener: (any SystemCallListener)? { get set }
    /// Shows a call that rings. `shown` gets nil when it does.
    func ring(_ id: UUID, from caller: SystemCaller, shown: @escaping @MainActor (SystemCallRefusal?) -> Void)
    func update(_ id: UUID, from caller: SystemCaller)
    func end(_ id: UUID, because reason: SystemCallEnd)
    /// `done` gets false when the system refused.
    func ask(_ request: SystemCallRequest, done: @escaping @MainActor (Bool) -> Void)
}

/// What the person and the system do on that screen.
@MainActor
public protocol SystemCallListener: AnyObject {
    func systemAnswered(_ id: UUID, _ answer: any SystemCallAnswer)
    /// Declined while it rang, or hung up.
    func systemEnded(_ id: UUID)
    func systemMuted(_ id: UUID, _ isMuted: Bool)
    /// The system gave up waiting for the answer to connect.
    func systemStoppedWaiting(_ id: UUID)
    /// The system dropped every call.
    func systemReset()
    func systemAudio(isActive: Bool)
}

/// What the home computer's push says: which call, and from what number.
/// Anything else in it is ignored.
public struct CallPush: Sendable, Equatable {
    public let call: String?
    public let from: String?

    public init(call: String?, from: String? = nil) {
        self.call = call
        self.from = from
    }

    public init(payload: [AnyHashable: Any]) {
        let call = payload["call"] as? String
        self.init(
            call: call.flatMap { (1...100).contains($0.utf8.count) ? $0 : nil },
            from: payload["from"] as? String
        )
    }
}

/// The pushes that wake Ozen for a call. `PhoneCallPushes` is the real one,
/// over PushKit.
@MainActor
public protocol CallPushes: AnyObject {
    /// The address to send pushes to, or nil when it stopped working.
    var onToken: (@MainActor (String?, _ sandbox: Bool) -> Void)? { get set }
    /// `mustReport`: iOS ends the app unless this push puts a call on the
    /// screen. `handled` has to be called once it did.
    var onPush: (@MainActor (CallPush, _ mustReport: Bool, _ handled: @escaping @MainActor () -> Void) -> Void)? { get set }
    func start()
    func stop()
}

public enum CallerNumber {
    /// The digits of a number somebody could call back. Nil for a caller who
    /// hides it: phone companies send words then, or nothing, or only zeros,
    /// some of them with a country code in front.
    static func digits(_ from: String?) -> String? {
        guard let digits = from?.filter({ $0.isASCII && $0.isNumber }), digits.count >= 3 else { return nil }
        let significant = digits.drop { $0 == "0" }
        let own = digits.count >= 11 && significant.hasPrefix("972") ? significant.dropFirst(3) : significant
        return own.contains { $0 != "0" } ? digits : nil
    }

    /// The number as iOS finds it in the contacts.
    public static func forContacts(_ from: String?) -> String? {
        guard let from, let digits = digits(from) else { return nil }
        let text = from.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= 40, !text.contains(where: \.isLetter) else { return nil }
        if text.hasPrefix("+") { return "+" + digits }
        if digits.hasPrefix("00"), digits.count >= 11 { return "+" + digits.dropFirst(2) }
        // The second number is Israeli, and some of its providers write the
        // country code without the plus. iOS then looks for a number that
        // begins with 972 here and finds nobody.
        if digits.hasPrefix("972"), (11...12).contains(digits.count) { return "+" + digits }
        return digits
    }
}
