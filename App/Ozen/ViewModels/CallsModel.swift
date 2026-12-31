import Foundation
import Observation
import OzenKit

/// The screens' side of calls. `CallCaptions` carries the call; this decides
/// what is shown and felt: the ring of a call by link, what is said once a
/// call is over and for how long, and the notification while Ozen is away.
///
/// An ordinary phone call rings on the iPhone's own call screen, outside
/// Ozen, so nothing here rings, buzzes or notifies for one. Whatever answers
/// it there calls `answer()` and `hangUp()` here, or the line's own.
@MainActor
@Observable
public final class CallsModel {
    /// A call that is over and still on the screen.
    public struct Ended: Equatable, Identifiable {
        public let call: IncomingCall
        public let ending: CallEnding
        public let at: TimeInterval
        /// How long it lasted; nil when it was never connected.
        public let seconds: TimeInterval?
        /// Answered, whether or not it got as far as being connected.
        public let wasAnswered: Bool
        /// The caller heard nothing, because Ozen may not use the microphone.
        public var microphoneWasRefused = false
        public var id: String { call.id }
    }

    public enum NewLink: Equatable { case idle, making, ready, unconfirmed }

    /// What the rest of the app tells and does for the calls.
    public struct Surroundings {
        var settings: @MainActor () -> CallSettings
        var isInterrupted: @MainActor () -> Bool = { false }
        var captionsRun: @MainActor () -> Bool = { true }
        var isQuietHour: @MainActor () -> Bool = { false }
        var screenReaderRuns: @MainActor () -> Bool = { false }
        var postNotification: @MainActor (AlertNotificationContent) -> Void = { _ in }
        var withdrawNotification: @MainActor (String) -> Void = { _ in }
        /// Nobody has spoken for a while, since the given time.
        var isSilent: @MainActor (TimeInterval) -> Bool = { _ in false }
        /// What the microphone hears goes out to the caller.
        var callerHears: @MainActor () -> Bool = { true }
        var microphoneIsRefused: @MainActor () -> Bool = { false }
        var now: @MainActor () -> TimeInterval = { Date().timeIntervalSince1970 }
        var sleep: @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
        var note: @MainActor (String) -> Void = { _ in }
    }

    static let ringSeconds: TimeInterval = 3
    static let ringsPerNotification = 4
    static let newLinkSeconds: TimeInterval = 15
    static let lateLinkSeconds: TimeInterval = 600
    static let silentAfter: TimeInterval = 5
    static let silenceCheckSeconds: TimeInterval = 0.5
    static let repliesWaitSeconds: TimeInterval = 2
    /// A microphone needs a moment to start, and that is no fault.
    static let unheardAfter: TimeInterval = 2

    public let line: any CallLine
    public private(set) var ended: Ended?
    /// Changes at every buzz of the ring; the screen buzzes and flashes.
    public private(set) var ringCue: UUID?
    /// Changes when a call ends by itself, for one soft buzz.
    public private(set) var endCue: UUID?
    /// Changes when the call's notification was tapped: its card comes to
    /// the front. A tap never answers; only Answer does.
    public private(set) var openCue: UUID?
    public private(set) var newLink = NewLink.idle
    /// Connected, and no speech for five seconds: a caller who says nothing,
    /// or a line without sound. The line alone knows only the second.
    public private(set) var nobodySpeaks = false
    /// For a moment after a call by link: a tap on its way to Send mustn't
    /// land on the button that says the words aloud in the room.
    public private(set) var repliesWait = false
    /// The microphone hasn't reached the caller for two seconds.
    public private(set) var callerUnheard = false
    /// Set when a call starts, so turning the switch during one changes the
    /// next call and not the screen being read.
    private var usesSimpleScreen = false

    /// Whether the iPhone's own call screen has this call, or had its chance
    /// to: then nothing here rings, buzzes or notifies for it.
    @ObservationIgnored var phoneRings: @MainActor (IncomingCall) -> Bool = { $0.source == .line }
    /// Takes a mute for a call on the iPhone's own call screen, which has a
    /// button for it too. False when there is none.
    @ObservationIgnored var mutesOnThePhone: @MainActor (_ muted: Bool) -> Bool = { _ in false }
    @ObservationIgnored var wakes: @MainActor () -> Bool = { false }
    /// A call rings on this iPhone even with Ozen closed. Only this phone's
    /// part of it: the home computer has parts of its own.
    public var canBeWoken: Bool { wakes() }
    /// The caller's voice, for a person who hears some of it. Nil where it
    /// can't be played.
    @ObservationIgnored var voice: CallVoice?
    /// On the loudspeaker. Off again for the next call.
    public var isAloud: Bool { voice?.isAloud ?? false }
    public func setAloud(_ aloud: Bool) { voice?.setAloud(aloud) }
    /// The last call that rang here.
    @ObservationIgnored private var rangHere: String?

    @ObservationIgnored private let around: Surroundings
    @ObservationIgnored private var previous = CallPhase.idle
    @ObservationIgnored private var isAppActive = true
    @ObservationIgnored private var askedToHangUp = false
    @ObservationIgnored private var unheardSince: TimeInterval?
    @ObservationIgnored private var ringing: Task<Void, Never>?
    @ObservationIgnored private var hiding: Task<Void, Never>?
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var listeningForSilence: Task<Void, Never>?
    @ObservationIgnored private var linkMaking: Task<Void, Never>?

    /// Made after `CallCaptions`, whose place as the line's listener it
    /// shares: the captions hear of each change first.
    init(line: any CallLine, around: Surroundings) {
        self.line = line
        self.around = around
        let first = line.onPhaseChange
        line.onPhaseChange = { [weak self] phase in
            first?(phase)
            self?.changed(to: phase)
        }
        changed(to: line.phase)
    }

    // MARK: - What the screens show

    /// The call that rings here, on Ozen's own card.
    public var ringingCall: IncomingCall? {
        guard case .ringing(let call) = line.phase, !phoneRings(call) else { return nil }
        return call
    }

    /// Answered, and connected or about to be.
    public var currentCall: IncomingCall? {
        switch line.phase {
        case .connecting(let call), .connected(let call, _): call
        case .idle, .ringing, .ended: nil
        }
    }

    public var connectedSince: TimeInterval? {
        if case .connected(_, let since) = line.phase { since } else { nil }
    }

    public var isConnected: Bool { line.phase.isConnected }

    /// The caller's voice on the phone's own loudspeaker, and not only in
    /// the ear. For its button; nil shows none.
    public struct Loudspeaker {
        public let isOn: Bool
        public let set: @MainActor (Bool) -> Void
    }

    /// Only for a call by link: an ordinary one has the iPhone's own button.
    public var loudspeaker: Loudspeaker? {
        guard isConnected, currentCall?.source == .link, voice != nil else { return nil }
        return Loudspeaker(isOn: isAloud) { [weak self] in self?.setAloud($0) }
    }

    /// Only who is calling, the words and one button; also for the few
    /// seconds that say the call is over.
    public var showsSimpleScreen: Bool {
        usesSimpleScreen && (currentCall != nil || ended?.wasAnswered == true)
    }

    /// Over the captions, once a call is over. Never for the simple screen,
    /// which says it itself, or for an ordinary call that wasn't answered:
    /// the iPhone lists that one with its other missed calls.
    public var endedCard: Ended? {
        guard let ended, !showsSimpleScreen else { return nil }
        return ended.call.source == .line && !ended.wasAnswered ? nil : ended
    }

    /// Something about a call stands above every other screen now.
    public var takesRoom: Bool {
        !showsSimpleScreen && (ringingCall != nil || currentCall != nil || endedCard?.wasAnswered == true)
    }

    // MARK: - What a person does

    public func answer() { line.answer() }
    public func decline() { line.decline() }

    public func hangUp() {
        askedToHangUp = true
        line.hangUp()
        askedToHangUp = false
    }

    public func toggleMicrophone() {
        let muted = !line.isMuted
        if !mutesOnThePhone(muted) { line.isMuted = muted }
    }

    /// Whether typed words go to the caller's page. In an ordinary call
    /// nobody has a page: the phone says them and the microphone carries it.
    public var sendsTypedText: Bool { isConnected && currentCall?.source == .link }

    /// `call` is the one it was typed in. False when nothing was sent: too
    /// long, empty, or that call ended while it was being typed, even if
    /// another one is on by now. It is then never said aloud into the room.
    @discardableResult
    public func send(_ text: String, to call: IncomingCall.ID) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard sendsTypedText, currentCall?.id == call, !trimmed.isEmpty, Self.fits(trimmed) else { return false }
        line.say(trimmed, to: call)
        return true
    }

    public static func fits(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count <= CallPresentation.typedLimit
    }

    /// After a restart the saved settings can be read only once the phone was
    /// unlocked. A call answered before that takes up the person's own
    /// choice of screen then.
    func settingsWereRead() {
        guard currentCall != nil || ended?.wasAnswered == true else { return }
        usesSimpleScreen = around.settings().usesSimpleScreen
    }

    public func closeEnded() {
        hiding?.cancel()
        ended = nil
        newLink = newLink == .making ? .making : .idle
        line.clearEnded()
    }

    /// The old link stops working at once, for everyone who has it: the
    /// screen asks first.
    public func makeNewLink() {
        guard newLink != .making else { return }
        hiding?.cancel()
        linkMaking?.cancel()
        newLink = .making
        let old = line.link
        line.makeNewLink()
        linkMaking = Task { [weak self, sleep = around.sleep] in
            // A late answer is still an answer: it goes on looking, less
            // often, and corrects what it said.
            for round in 0..<Int(Self.newLinkSeconds * 5 + Self.lateLinkSeconds) {
                guard let line = self?.line else { return }
                if let link = line.link, link != old {
                    self?.newLink = .ready
                    return
                }
                let late = round >= Int(Self.newLinkSeconds * 5)
                if late, self?.newLink == .making { self?.newLink = .unconfirmed }
                do { try await sleep(late ? 1 : 0.2) } catch { return }
            }
        }
    }

    public func forgetNewLink() { if newLink != .making { newLink = .idle } }

    /// Answer or Decline on the notification. One left over from an earlier
    /// call does nothing to the call that rings now.
    func notificationAction(_ action: CallNotificationAction, notice: String) {
        if action == .open {
            guard let call = ringingCall ?? currentCall, notice == CallPresentation.noticeIdentifier(call.id) else { return }
            openCue = UUID()
            return
        }
        guard let call = ringingCall, notice == CallPresentation.noticeIdentifier(call.id) else { return }
        switch action {
        case .open: break
        case .answer: answer()
        case .decline: decline()
        }
    }

    // MARK: - What happens around

    func appActivityChanged(isActive: Bool) {
        guard isActive != isAppActive else { return }
        isAppActive = isActive
        guard let call = ringingCall else { return }
        if isActive { around.withdrawNotification(CallPresentation.noticeIdentifier(call.id)) }
        startRinging(call)
    }

    private func watchForSilence() {
        listeningForSilence?.cancel()
        listeningForSilence = Task { [weak self, sleep = around.sleep] in
            while self?.checkForSilence() == true {
                do { try await sleep(Self.silenceCheckSeconds) } catch { return }
            }
        }
    }

    private func checkForSilence() -> Bool {
        guard let since = connectedSince else { return false }
        let silent = line.isQuiet || around.isSilent(since)
        if nobodySpeaks != silent { nobodySpeaks = silent }
        let now = around.now()
        unheardSince = around.callerHears() ? nil : unheardSince ?? now
        let unheard = unheardSince.map { now - $0 >= Self.unheardAfter } ?? false
        if callerUnheard != unheard { callerUnheard = unheard }
        return true
    }

    private func changed(to phase: CallPhase) {
        defer { previous = phase }
        if !phase.isConnected {
            listeningForSilence?.cancel()
            nobodySpeaks = false
            callerUnheard = false
            unheardSince = nil
        }
        switch phase {
        case .idle:
            stopRinging()
        case .ringing(let call):
            clearLast()
            if !phoneRings(call) { startRinging(call) }
        case .connecting(let call):
            clearLast()
            stopRinging()
            around.withdrawNotification(CallPresentation.noticeIdentifier(call.id))
            usesSimpleScreen = around.settings().usesSimpleScreen
        case .connected(let call, _):
            clearLast()
            stopRinging()
            if previous.call?.id != call.id { usesSimpleScreen = around.settings().usesSimpleScreen }
            watchForSilence()
            around.note("call began")
        case .ended(let call, let reason):
            stopRinging()
            end(call, reason)
        }
    }

    private func clearLast() {
        hiding?.cancel()
        ended = nil
        newLink = newLink == .making ? .making : .idle
    }

    private func end(_ call: IncomingCall, _ reason: CallEndReason) {
        let now = around.now()
        var seconds: TimeInterval?
        var answered = false
        switch previous {
        case .connected(_, let since): (seconds, answered) = (max(0, now - since), true)
        case .connecting: answered = true
        case .idle, .ringing, .ended: usesSimpleScreen = false
        }
        let by: CallEnding.HungUpBy = askedToHangUp ? .person : around.isInterrupted() ? .phoneCall : around.captionsRun() ? .person : .captionsStopping
        let ending = CallEnding(reason, answered: answered, hungUpBy: by)
        let refused = answered && around.microphoneIsRefused()
        ended = Ended(call: call, ending: ending, at: now, seconds: seconds, wasAnswered: answered, microphoneWasRefused: refused)
        if let seconds { around.note("call ended after \(Int(seconds)) s") }
        if rangHere == call.id, !answered { settleNotification(call, ending, at: now) }
        if ending.buzzes { endCue = UUID() }
        if call.source == .link, answered {
            repliesWait = true
            waiting?.cancel()
            waiting = Task { [weak self, sleep = around.sleep] in
                do { try await sleep(Self.repliesWaitSeconds) } catch { return }
                self?.repliesWait = false
            }
        }
        // With something to do on the card, it waits for the person.
        guard let wait = ending.hidesAfter(simple: usesSimpleScreen), usesSimpleScreen || !(around.screenReaderRuns() || refused) else { return }
        hiding = Task { [weak self, sleep = around.sleep] in
            do { try await sleep(wait) } catch { return }
            guard let self, !Task.isCancelled, self.newLink == .idle else { return }
            self.closeEnded()
        }
    }

    private func settleNotification(_ call: IncomingCall, _ ending: CallEnding, at time: TimeInterval) {
        guard ending == .missed, !isAppActive else {
            around.withdrawNotification(CallPresentation.noticeIdentifier(call.id))
            return
        }
        around.postNotification(CallPresentation.missedNotice(call, at: Self.clock(time)))
    }

    static func clock(_ time: TimeInterval) -> String {
        Date(timeIntervalSince1970: time).formatted(inAppLanguage: .omitted, time: .shortened)
    }

    /// The person may not hear any of it, so it goes on for as long as the
    /// call rings: a buzz and a flash every few seconds with Ozen on the
    /// screen, a notification again and again without it.
    private func startRinging(_ call: IncomingCall) {
        ringing?.cancel()
        rangHere = call.id
        ringing = Task { [weak self, sleep = around.sleep] in
            var round = 0
            while !Task.isCancelled, self?.ringOnce(call, round: round) == true {
                round += 1
                do { try await sleep(Self.ringSeconds) } catch { return }
            }
        }
    }

    private func ringOnce(_ call: IncomingCall, round: Int) -> Bool {
        guard ringingCall?.id == call.id else { return false }
        if isAppActive {
            ringCue = UUID()
        } else if round % Self.ringsPerNotification == 0, !around.isQuietHour() {
            around.postNotification(CallPresentation.ringingNotice(call))
        }
        return true
    }

    /// The iPhone couldn't show the call that rings, so it rings here.
    func ringHere() {
        if let call = ringingCall { startRinging(call) }
    }

    private func stopRinging() {
        ringing?.cancel()
        ringing = nil
    }
}

public enum CallNotificationAction: String, CaseIterable, Sendable {
    /// A tap on the notification itself (`UNNotificationDefaultActionIdentifier`).
    case open = "com.apple.UNNotificationDefaultActionIdentifier"
    case answer = "call.answer"
    case decline = "call.decline"
}
