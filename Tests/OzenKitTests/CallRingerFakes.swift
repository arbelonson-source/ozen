import Foundation
import Testing
@testable import OzenKit

/// The iPhone's call screen, with the rules it has of its own: one call
/// under one id, an answer that waits, and no reports about a call it
/// doesn't show.
@MainActor
final class FakeCallScreen: SystemCallScreen {
    final class Answer: SystemCallAnswer {
        enum Result { case waiting, connected, failed }
        private(set) var result = Result.waiting
        var onConnected: (@MainActor () -> Void)?
        func isConnected() {
            #expect(result == .waiting)
            result = .connected
            onConnected?()
        }
        func hasFailed() {
            #expect(result == .waiting)
            result = .failed
        }
    }

    weak var listener: (any SystemCallListener)?
    private(set) var shown: [UUID: SystemCaller] = [:]
    private(set) var log: [String] = []
    private(set) var ends: [SystemCallEnd] = []
    private(set) var asked: [SystemCallRequest] = []
    var refusal: SystemCallRefusal?
    var refusesRequests = false
    /// On, a request waits in `heldRequests` until the test lets it go.
    var holdsRequests = false
    var heldRequests: [@MainActor () -> Void] = []
    /// Off, the test decides when the system says whether it shows the call.
    var saysAtOnce = true
    var unsaid: [@MainActor () -> Void] = []
    var onRing: (@MainActor () -> Void)?

    var only: UUID? { shown.count == 1 ? shown.keys.first : nil }

    func ring(_ id: UUID, from caller: SystemCaller, shown done: @escaping @MainActor (SystemCallRefusal?) -> Void) {
        onRing?()
        log.append("ring")
        var result = refusal
        if shown[id] != nil { result = .alreadyThere }
        if result == nil { shown[id] = caller }
        if saysAtOnce { done(result) } else { unsaid.append { done(result) } }
    }
    func update(_ id: UUID, from caller: SystemCaller) {
        #expect(shown[id] != nil)
        shown[id] = caller
        log.append("update")
    }
    func end(_ id: UUID, because reason: SystemCallEnd) {
        guard shown.removeValue(forKey: id) != nil else { return }
        ends.append(reason)
        log.append("end")
    }
    func ask(_ request: SystemCallRequest, done: @escaping @MainActor (Bool) -> Void) {
        asked.append(request)
        if holdsRequests { heldRequests.append { self.answer(request, done: done) } } else { answer(request, done: done) }
    }
    private func answer(_ request: SystemCallRequest, done: @escaping @MainActor (Bool) -> Void) {
        guard !refusesRequests else { return done(false) }
        done(true)
        switch request {
        case .answer(let id): listener?.systemAnswered(id, answers.next())
        case .end(let id):
            shown[id] = nil
            listener?.systemEnded(id)
        case .mute(let id, let isMuted): listener?.systemMuted(id, isMuted)
        }
    }

    let answers = Answers()
    final class Answers {
        private(set) var all: [Answer] = []
        func next() -> Answer { all.append(Answer()); return all[all.count - 1] }
    }

    @discardableResult func accept() -> Answer {
        let answer = answers.next()
        listener?.systemAnswered(only ?? UUID(), answer)
        return answer
    }
    /// Decline, or the red button.
    func endCall() {
        guard let id = only else { return }
        shown[id] = nil
        listener?.systemEnded(id)
    }
}

@MainActor
final class FakePushes: CallPushes {
    var onToken: (@MainActor (String?, Bool) -> Void)?
    var onPush: (@MainActor (CallPush, Bool, @escaping @MainActor () -> Void) -> Void)?
    private(set) var isRegistered = false
    private(set) var handled = 0
    func start() { isRegistered = true }
    func stop() { isRegistered = false }
    func push(_ call: String?, from: String? = "0501234567", mustReport: Bool = true) {
        onPush?(CallPush(call: call, from: from), mustReport) { self.handled += 1 }
    }
}

@MainActor
final class FakeCallMicrophone: CallSessionHardware {
    var holdsSession = false
    var microphoneIsWanted = false
    var sessionIsTaken = false
    var slowRelease: (@MainActor () async -> Void)?
    private(set) var log: [String] = []
    func configureSession() { log.append("configure") }
    func acquireSession() async -> Bool { holdsSession = true; log.append("activate"); return true }
    func releaseSession(othersMayPlay: Bool) async {
        await slowRelease?()
        holdsSession = false
        log.append("release")
    }
    func stopEngine() {}
    func startEngine() {}
    func interruptionIsOver() {}
    func interruptionWentOn() {}
    func microphoneIsLost() { log.append("lost") }
}

/// Waits that end only when the test says so.
final class CallWaits: @unchecked Sendable {
    private let lock = NSLock()
    private var held: [UUID: (Duration, CheckedContinuation<Void, any Error>)] = [:]
    private var isOver = false

    func sleep(_ duration: Duration) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let (cancelled, over) = lock.withLock {
                    let state = (Task.isCancelled, isOver)
                    if !state.0, !state.1 { held[id] = (duration, continuation) }
                    return state
                }
                if cancelled { continuation.resume(throwing: CancellationError()) } else if over { continuation.resume() }
            }
        } onCancel: {
            lock.withLock { held.removeValue(forKey: id) }?.1.resume(throwing: CancellationError())
        }
    }

    var asked: [Duration] { lock.withLock { held.values.map(\.0).sorted() } }

    /// Ends every wait of up to `time`, once there is one.
    @MainActor func pass(_ time: Duration = .seconds(1_000)) async {
        _ = await eventually { self.lock.withLock { self.held.contains { $0.value.0 <= time } } }
        let due = lock.withLock {
            let due = held.filter { $0.value.0 <= time }
            due.keys.forEach { held[$0] = nil }
            return due.values.map(\.1)
        }
        due.forEach { $0.resume() }
    }

    /// No wait lasts any more, neither these nor later ones.
    func end() {
        let all = lock.withLock {
            isOver = true
            defer { held = [:] }
            return held.values.map(\.1)
        }
        all.forEach { $0.resume() }
    }
}
