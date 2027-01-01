import Foundation
#if os(iOS)
import CallKit
#endif

/// A call may end without an audio interruption notification. Ask the
/// phone again even if the observer missed its own callback.
@MainActor
public final class PhoneCallMonitor {
    public private(set) var isCallInProgress = false
    public var onChange: (@MainActor (Bool) -> Void)?

    #if os(iOS)
    private let observer = CXCallObserver()
    private let delegate = CallChangeDelegate()
    #endif

    public init() {
        #if os(iOS)
        isCallInProgress = Self.anyCallInProgress(observer)
        delegate.onChange = { [weak self] in
            Task { @MainActor [weak self] in self?.refresh() }
        }
        // The observer keeps only a weak reference; `delegate` keeps it alive.
        observer.setDelegate(delegate, queue: nil)
        #endif
    }

    public func refreshCalls() {
        #if os(iOS)
        refresh(using: CXCallObserver())
        #endif
    }

    #if os(iOS)
    /// Reads the calls again rather than trusting the callback's order: a
    /// call that starts and ends quickly reports twice, and the two hops
    /// here may not arrive in that order.
    private func refresh(using snapshot: CXCallObserver? = nil) {
        let inProgress = Self.anyCallInProgress(snapshot ?? observer)
        guard inProgress != isCallInProgress else { return }
        isCallInProgress = inProgress
        onChange?(inProgress)
    }

    private static func anyCallInProgress(_ observer: CXCallObserver) -> Bool {
        observer.calls.contains { !$0.hasEnded }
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
