import Foundation

/// What a call does with each thing that can happen, in any order, with no
/// clock, socket or sound of its own (`HomeCallLine` has those). Both
/// phones run the same cases: Tests/Fixtures/logic/call-line.json.
///
/// Every message names its call, so one about a call that is over changes
/// nothing. The ways into `connected` are few on purpose: only the person's
/// `answer()` leads to `connecting`, and only the computer's word for that
/// same call leads on, because another phone may have answered first.
///
/// A call a push announced is `expected` until the computer itself says it
/// rings. Until then an answer is kept, not sent, and a connection that
/// fails doesn't end the call. So is an answered call whose connection
/// dropped before the computer confirmed it: the person has said yes, and
/// need not say it again.
struct CallLineMachine: Sendable, Equatable {
    /// The computer stops a ring by itself after 45 s and answers an answer
    /// at once; these are for a computer that no longer says so.
    static let longestRing = 60
    static let longestAnswer = 10
    /// The computer speaks of a ringing call right after `ready`.
    static let longestSilenceAboutCall = 3
    static let quietAfter = 5
    /// The computer says every 5 s that it is there.
    static let longestWithoutLife = 15

    private(set) var phase: CallPhase = .idle {
        didSet {
            guard phase != oldValue else { return }
            seconds = 0
            silentSeconds = 0
            endsSoon = false
            if !phase.isBusy || phase.call?.id != oldValue.call?.id { secondsWithoutLife = nil }
            changes.append(phase)
        }
    }
    /// Every phase since the last `takeChanges()`. One message can end a
    /// call and start the next, and whoever shows calls has to hear of both.
    private var changes: [CallPhase] = []
    private(set) var endsSoon = false
    private(set) var expected = false
    private var seconds = 0
    private var silentSeconds = 0
    /// Since the line came up for an expected call; nil while it is down.
    private var secondsWithoutWord: Int?
    /// Since the computer's last sign of life in this call: its word, or the
    /// caller's sound. Nil until it has said so once, because an older
    /// computer never does.
    private var secondsWithoutLife: Int?
    private var lineDied = false
    /// Calls that are over here, the latest few. A phone that connects
    /// again while the others still ring is told of the call again, and
    /// must not ring for what was already declined on it.
    private var over: [Over] = []

    private struct Over: Sendable, Equatable {
        let id: String
        let reason: CallEndReason
    }

    var isQuiet: Bool { phase.isConnected && silentSeconds >= Self.quietAfter }

    mutating func announced(_ call: IncomingCall, mayRing: Bool) {
        guard !phase.isBusy, phase.call?.id != call.id else { return }
        if let before = over.last(where: { $0.id == call.id }) {
            phase = .ended(call, before.reason)
        } else if !mayRing {
            // The computer hears of it when it says that this call rings.
            end(call, .declined)
        } else {
            phase = .ringing(call)
            expected = true
            secondsWithoutWord = nil
        }
    }

    /// The computer is there. For an expected call it now says that it
    /// rings, or the caller is gone.
    mutating func lineUp() {
        if expected { secondsWithoutWord = 0 }
    }

    /// The frames to send back.
    mutating func received(_ message: CallMessage, mayRing: Bool, at now: TimeInterval) -> [String] {
        switch message {
        case .ready, .refused, .link, .reach: return []
        case .alive: if phase.isBusy { secondsWithoutLife = 0 }
        case .ringing(let call):
            if phase.isBusy, phase.call?.id == call.id {
                guard expected else { return [] }
                expected = false
                if case .connecting = phase { return [CallMessage.answer(call.id)] }
                return []
            }
            var answered = false
            if case .connecting = phase { answered = !expected }
            guard mayRing, !answered, !phase.isConnected, !over.contains(where: { $0.id == call.id }) else {
                // For this phone only: the others go on ringing.
                return [CallMessage.decline(call.id)]
            }
            // The computer rings for one call at a time, so the last is gone.
            if phase.isBusy, let last = phase.call { end(last, .callerLeft) }
            phase = .ringing(call)
        case .connected(let id):
            if case .connecting(let call) = phase, call.id == id, !expected { phase = .connected(call, since: now) }
        case .ending(let id):
            if phase.isConnected, phase.call?.id == id { endsSoon = true }
        case .ended(let id, let reason):
            if phase.isBusy, let call = phase.call, call.id == id { end(call, reason) }
        }
        return []
    }

    mutating func answer() -> [String] {
        guard case .ringing(let call) = phase else { return [] }
        phase = .connecting(call)
        return expected ? [] : [CallMessage.answer(call.id)]
    }

    mutating func decline() -> [String] {
        guard case .ringing(let call) = phase else { return [] }
        end(call, .declined)
        return [CallMessage.decline(call.id)]
    }

    mutating func hangUp() -> [String] {
        switch phase {
        case .connecting(let call), .connected(let call, _):
            end(call, .hungUp)
            return [CallMessage.hangUp(call.id)]
        default: return []
        }
    }

    /// The connection to the computer is gone, or never came. `forGood`
    /// when nothing will try again.
    mutating func lineLost(forGood: Bool = false) {
        secondsWithoutLife = nil
        guard phase.isBusy, let call = phase.call else { return }
        if phase.isConnected {
            end(call, .lineLost)
            return
        }
        if case .connecting = phase, !forGood { expected = true }
        if expected, !forGood {
            secondsWithoutWord = nil
        } else {
            unconfirmed(call)
        }
    }

    /// Never connected, and nobody here turned it away: it isn't over, and
    /// rings again if the computer says so once the line is back.
    private mutating func unconfirmed(_ call: IncomingCall) {
        expected = false
        phase = .ended(call, .lineLost)
    }

    mutating func clearEnded() {
        if case .ended = phase { phase = .idle }
    }

    mutating func soundArrived() {
        silentSeconds = 0
        if secondsWithoutLife != nil { secondsWithoutLife = 0 }
    }

    mutating func secondPassed() -> [String] {
        guard phase.isBusy, let call = phase.call else { return [] }
        seconds += 1
        silentSeconds += 1
        if let waited = secondsWithoutLife {
            secondsWithoutLife = waited + 1
            if waited + 1 >= Self.longestWithoutLife {
                lineDied = true
                lineLost()
                return []
            }
        }
        if expected, let waited = secondsWithoutWord {
            secondsWithoutWord = waited + 1
            if waited + 1 >= Self.longestSilenceAboutCall {
                end(call, .callerLeft)
                return []
            }
        }
        switch phase {
        case .ringing where seconds >= Self.longestRing:
            end(call, .noAnswer)
        case .connecting where seconds >= Self.longestAnswer:
            unconfirmed(call)
            return [CallMessage.hangUp(call.id)]
        default: break
        }
        return []
    }

    /// The computer went silent, once: its connection is of no use any more.
    mutating func takeLineDied() -> Bool {
        defer { lineDied = false }
        return lineDied
    }

    mutating func takeChanges() -> [CallPhase] {
        defer { changes = [] }
        return changes
    }

    private mutating func end(_ call: IncomingCall, _ reason: CallEndReason) {
        expected = false
        over.append(Over(id: call.id, reason: reason))
        if over.count > 8 { over.removeFirst() }
        phase = .ended(call, reason)
    }
}
