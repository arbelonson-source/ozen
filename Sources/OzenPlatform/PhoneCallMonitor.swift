import Foundation
#if os(iOS)
import CallKit
#endif

/// Whether a phone call is going on: a regular call, or one from an app
/// that shows its calls like calls (WhatsApp and most others do). iOS may
/// never say that the audio interruption a call caused is over; the end of
/// the call itself is announced reliably, so this is how the app finds out
/// it can take the microphone back.
@MainActor
public final class PhoneCallMonitor {
    public private(set) var isCallInProgress = false
    public var onChange: (@MainActor (Bool) -> Void)?
    public var ownCalls: @MainActor () -> Set<UUID> = { [] }
    public var onAnswered: (@MainActor () -> Void)?
    private var wasAnswered = false

    #if os(iOS)
    private let observer = CXCallObserver()
    private let delegate = CallChangeDelegate()
    #endif

    public init() {
        #if os(iOS)
        isCallInProgress = anyCallInProgress()
        delegate.onChange = { [weak self] in
            Task { @MainActor [weak self] in self?.refresh() }
        }
        // The observer keeps only a weak reference; `delegate` keeps it alive.
        observer.setDelegate(delegate, queue: nil)
        #endif
    }

    #if os(iOS)
    /// Reads the calls again rather than trusting the callback's order: a
    /// call that starts and ends quickly reports twice, and the two hops
    /// here may not arrive in that order.
    private func refresh() {
        let isAnswered = isAnotherCallAnswered
        defer { wasAnswered = isAnswered }
        let inProgress = anyCallInProgress()
        if inProgress != isCallInProgress {
            isCallInProgress = inProgress
            onChange?(inProgress)
        }
        if isAnswered, !wasAnswered { onAnswered?() }
    }

    public var isAnotherCallAnswered: Bool {
        Self.isSomebodyElseTalking(observer.calls.map { ($0.uuid, $0.hasEnded, ($0.hasConnected || $0.isOutgoing) && !$0.isOnHold) }, own: ownCalls())
    }

    static func isSomebodyElseTalking(_ calls: [(id: UUID, hasEnded: Bool, hasSound: Bool)], own: Set<UUID>) -> Bool {
        calls.contains { !$0.hasEnded && $0.hasSound && !own.contains($0.id) }
    }

    private func anyCallInProgress() -> Bool {
        Self.isSomebodyElseCalling(observer.calls.map { ($0.uuid, $0.hasEnded) }, own: ownCalls())
    }

    static func isSomebodyElseCalling(_ calls: [(id: UUID, hasEnded: Bool)], own: Set<UUID>) -> Bool {
        calls.contains { !$0.hasEnded && !own.contains($0.id) }
    }
    #endif
}

#if os(iOS)
/// `CXCallObserverDelegate` callbacks arrive on the main queue but aren't
/// typed that way; this passes on only that something changed.
private final class CallChangeDelegate: NSObject, CXCallObserverDelegate, @unchecked Sendable {
    var onChange: (@Sendable () -> Void)?

    func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        onChange?()
    }
}
#endif
