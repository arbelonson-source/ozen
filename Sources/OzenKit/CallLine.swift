import Foundation
import Observation

/// Where a call comes from. To the captions both are the same.
public enum CallSource: String, Sendable, Equatable, CaseIterable {
    /// Someone opened the person's link in a browser.
    case link
    /// An ordinary phone call, which the home computer took from the
    /// family's second number.
    case line
}

/// A call as the home computer announces it. The name is what the caller
/// typed and the number is what the phone company passed on: only what
/// someone claims, never matched to a saved voice.
public struct IncomingCall: Sendable, Equatable, Identifiable {
    public let id: String
    /// Empty when there is none, as for an ordinary phone call.
    public let name: String
    public let source: CallSource
    /// The caller's phone number, nil when they have none or hide it.
    public let from: String?

    public init(id: String, name: String = "", source: CallSource = .link, from: String? = nil) {
        self.id = id
        self.name = name
        self.source = source
        self.from = from
    }
}

public enum CallEndReason: String, Sendable, Equatable, CaseIterable {
    case callerLeft = "caller_left"
    case hungUp = "hung_up"
    case noAnswer = "no_answer"
    case declined
    /// The connection was lost, on this side or the caller's.
    case lineLost = "line_lost"
    /// Another phone of the family answered first.
    case answeredElsewhere = "answered_elsewhere"
}

/// What keeps the line from working until a person does something. It
/// doesn't try again by itself until `open()` is called.
public enum CallLineProblem: Sendable, Equatable, CaseIterable {
    /// The home computer's address or pairing code is missing.
    case notSetUp
    /// The home computer turned this phone away: scan its code again.
    case refused
    /// Ozen on the home computer is from before calls.
    case needsUpdate
}

/// Whether callers can reach this phone.
public enum CallLineState: Sendable, Equatable {
    /// Calls are off: no connection, nothing asked of anyone.
    case off
    /// The first try since the line was opened.
    case connecting
    case ready
    /// The home computer doesn't answer. The line keeps trying by itself.
    case unreachable
    case needsAttention(CallLineProblem)
}

/// What the home computer last said about calls from an ordinary phone.
public struct CallReach: Sendable, Equatable {
    /// It is signed in to the phone company, so a forwarded call gets to it.
    public let line: Bool
    /// It can wake a phone for a call while Ozen is closed there.
    public let push: Bool

    public init(line: Bool, push: Bool) {
        self.line = line
        self.push = push
    }
}

public enum CallPhase: Sendable, Equatable {
    case idle
    case ringing(IncomingCall)
    /// Answered here, and waiting for the computer to say so. Another phone
    /// may still win: the microphone is not open yet. Also when it was
    /// answered before the line was up (see `open(for:)`).
    case connecting(IncomingCall)
    /// `since` is in seconds since 1970.
    case connected(IncomingCall, since: TimeInterval)
    /// Stays until the next call or `clearEnded()`.
    case ended(IncomingCall, CallEndReason)

    public var call: IncomingCall? {
        switch self {
        case .idle: nil
        case .ringing(let call), .connecting(let call), .connected(let call, _), .ended(let call, _): call
        }
    }

    public var isConnected: Bool {
        if case .connected = self { true } else { false }
    }

    /// Ringing, being answered or connected.
    public var isBusy: Bool {
        switch self {
        case .idle, .ended: false
        case .ringing, .connecting, .connected: true
        }
    }
}

/// The phone's end of a call: rings, is answered and carries one call at a
/// time, from a link or an ordinary phone, through the home computer.
/// `HomeCallLine` is the real one, `FakeCallLine` is for previews and
/// tests. Screens read the properties, which are observable, and call the
/// methods. A method that doesn't fit the moment (answering when nothing
/// rings) does nothing.
///
/// There is no automatic answer, on purpose: only `answer()` answers.
@MainActor
public protocol CallLine: AnyObject, Observable {
    var state: CallLineState { get }
    /// The link to hand out, while the line has one.
    var link: URL? { get }
    /// The line is ready, but this phone knows the home computer only by an
    /// address that works at home, so there is no link to hand out. Ordinary
    /// calls, and calls through the link of another phone of the family,
    /// still ring here.
    var needsAwayAddress: Bool { get }
    /// Nil when it isn't known: no connection right now, or a computer from
    /// before it said so.
    var reach: CallReach? { get }
    var phase: CallPhase { get }
    /// The microphone is kept from the caller. Off again for each new call.
    var isMuted: Bool { get set }
    /// In a call, and no sound has arrived from the caller for five
    /// seconds. The person can't hear that, so the screen has to say it.
    var isQuiet: Bool { get }
    /// The longest call the computer allows is over in a minute.
    var endsSoon: Bool { get }

    /// Connects, and stays connected until `close()`. When it is already
    /// waiting to try again it tries at once, so it is safe to call each
    /// time the app comes to the front or the network returns. Waits for
    /// nothing else: no captions, no model, no screen.
    func open()
    /// For a call a push announced, possibly to an app that was closed. The
    /// call rings (`phase`) from this moment, before there is a connection,
    /// and `answer()` may come at once: it is kept and sent when the line is
    /// up. If that takes more than 10 seconds the call ends with
    /// `lineLost`; if the caller gave up meanwhile, with `callerLeft`.
    ///
    /// Afterwards `phase.call?.id` is this call's, whatever became of it,
    /// unless another call is going on and this one can't ring.
    func open(for call: IncomingCall)
    /// Ends any call and disconnects.
    func close()
    func answer()
    func decline()
    func hangUp()
    /// Gives the caller what the person typed. A call by link shows it on
    /// the page and reads it aloud there. `call` is the id of the call it was
    /// typed in: another one may have been answered since, and its caller
    /// must not get it. Nothing goes out then, nor outside a call.
    func say(_ text: String, to call: IncomingCall.ID)
    /// What the captions understood of the caller of `call`, for a call by
    /// link, whose page shows it. `CallCaptions` sends it by itself when the
    /// setting is on; screens don't call it.
    func heard(_ text: String, of call: IncomingCall.ID)
    /// The old link stops working at once; the new one arrives in `link`.
    func makeNewLink()
    /// Puts an ended call away: `phase` goes back to `idle`.
    func clearEnded()
    /// Where the computer sends the push that wakes this phone for a call;
    /// `sandbox` for a token from a development build. Kept and sent at
    /// every connection, so call it at each launch and whenever the system
    /// gives a new token. Nil has the computer forget this phone.
    func registerDevice(pushToken: String?, sandbox: Bool)

    /// The two directions of sound, only while a call is connected.
    var sound: CallSound? { get }
    /// For `CallCaptions` alone: told of every change, in order.
    var onPhaseChange: (@MainActor (CallPhase) -> Void)? { get set }
    /// For `CallCaptions` alone: asked before each ring. A call by link
    /// doesn't ring during a sounds-only night, and nothing rings during a
    /// real phone call. False turns the call away on this phone only; one
    /// that a push announced is then `ended(declined)` at once.
    var mayRing: @MainActor (IncomingCall) -> Bool { get set }
}

extension CallLine {
    /// Whether what the microphone hears goes to the caller right now.
    public var sendsMicrophone: Bool { phase.isConnected && !isMuted }

    /// `call` is the one going on, and connected.
    func isConnected(to call: IncomingCall.ID) -> Bool { phase.isConnected && phase.call?.id == call }
}

/// A line with nothing behind it, for previews and tests. `ring`,
/// `connect`, `end`, `goQuiet` and `endSoon` play the other side's part.
@MainActor
@Observable
public final class FakeCallLine: CallLine {
    public static let exampleLink = URL(string: "https://home.example/call/example")!

    public private(set) var state: CallLineState
    public private(set) var link: URL?
    public private(set) var needsAwayAddress = false
    public var reach: CallReach?
    public private(set) var phase: CallPhase {
        didSet { if phase != oldValue { onPhaseChange?(phase) } }
    }
    public var isMuted = false {
        didSet { sound?.sendsRoom = sendsMicrophone }
    }
    public private(set) var isQuiet = false
    public private(set) var endsSoon = false
    public private(set) var device: (pushToken: String?, sandbox: Bool)?
    public private(set) var said: [String] = []
    public private(set) var heardTexts: [String] = []
    /// What was meant for a call that isn't the one going on any more.
    public private(set) var cameTooLate: [String] = []
    public private(set) var linksMade = 0
    /// False for a computer that is slow to answer; `change(to:link:)` is
    /// its late answer.
    public var confirmsNewLinks = true
    /// Off, a test decides when an answered call connects.
    @ObservationIgnored public var connectsAtOnce = true
    @ObservationIgnored public private(set) var sound: CallSound?
    @ObservationIgnored public var onPhaseChange: (@MainActor (CallPhase) -> Void)?
    @ObservationIgnored public var mayRing: @MainActor (IncomingCall) -> Bool = { _ in true }
    /// What the caller would hear.
    @ObservationIgnored public let toCaller = SentSound()

    public final class SentSound: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [Float] = []
        public var samples: [Float] { lock.withLock { stored } }
        func append(_ samples: [Float]) { lock.withLock { stored += samples } }
    }

    public init(state: CallLineState = .ready, phase: CallPhase = .idle, link: URL? = FakeCallLine.exampleLink) {
        self.state = state
        self.link = link
        self.phase = phase
        if phase.isConnected { startSound() }
    }

    public func open() { if state == .off { state = .ready } }

    public func open(for call: IncomingCall) {
        open()
        if !phase.isBusy, phase.call?.id != call.id { phase = mayRing(call) ? .ringing(call) : .ended(call, .declined) }
    }

    public func registerDevice(pushToken: String?, sandbox: Bool) { device = (pushToken, sandbox) }

    public func close() {
        end(.hungUp)
        state = .off
    }

    public func answer() {
        guard case .ringing(let call) = phase else { return }
        phase = .connecting(call)
        if connectsAtOnce { connect() }
    }

    public func decline() {
        if case .ringing = phase { end(.declined) }
    }

    public func hangUp() {
        switch phase {
        case .connecting, .connected: end(.hungUp)
        default: break
        }
    }

    public func say(_ text: String, to call: IncomingCall.ID) {
        if isConnected(to: call) { said.append(text) } else { cameTooLate.append(text) }
    }

    public func heard(_ text: String, of call: IncomingCall.ID) {
        if isConnected(to: call) { heardTexts.append(text) } else { cameTooLate.append(text) }
    }

    public func makeNewLink() {
        linksMade += 1
        guard confirmsNewLinks else { return }
        link = URL(string: "https://home.example/call/example-\(linksMade)")
    }

    public func clearEnded() {
        if case .ended = phase { phase = .idle }
    }

    public func ring(name: String = "", from: String? = nil, source: CallSource = .link, id: String = UUID().uuidString) {
        let call = IncomingCall(id: id, name: name, source: source, from: from)
        if !phase.isBusy, mayRing(call) { phase = .ringing(call) }
    }

    public func connect(at time: TimeInterval = Date().timeIntervalSince1970) {
        guard case .connecting(let call) = phase else { return }
        startSound()
        phase = .connected(call, since: time)
        sound?.sendsRoom = sendsMicrophone
    }

    public func end(_ reason: CallEndReason) {
        switch phase {
        case .idle, .ended: return
        case .ringing(let call), .connecting(let call), .connected(let call, _):
            sound?.finish()
            sound = nil
            isQuiet = false
            endsSoon = false
            isMuted = false
            phase = .ended(call, reason)
        }
    }

    public func goQuiet(_ quiet: Bool = true) { isQuiet = quiet && phase.isConnected }
    public func endSoon() { endsSoon = phase.isConnected }
    public func change(to state: CallLineState, link: URL? = FakeCallLine.exampleLink, needsAwayAddress: Bool = false) {
        self.state = state
        self.link = needsAwayAddress ? nil : link
        self.needsAwayAddress = needsAwayAddress
    }

    private func startSound() {
        sound = CallSound { [toCaller] in toCaller.append($0) }
        sound?.sendsRoom = sendsMicrophone
    }
}
