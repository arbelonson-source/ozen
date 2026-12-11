import Foundation
#if canImport(UIKit)
import UIKit
#endif

public final class AppBackgroundState: @unchecked Sendable {
    public static let shared = AppBackgroundState()

    private let lock = NSLock()
    private var background = false
    private var returnedAt: Double?
    private var observers: [NSObjectProtocol] = []
    private var enteringBackground: [@Sendable () -> Void] = []

    private init() {
        #if canImport(UIKit)
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in
                self?.set(true)
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { [weak self] _ in
                self?.set(false)
            },
        ]
        if Thread.isMainThread {
            background = MainActor.assumeIsolated { UIApplication.shared.applicationState == .background }
        } else {
            Task { @MainActor [weak self] in
                self?.set(UIApplication.shared.applicationState == .background)
            }
        }
        #endif
    }

    public var isInBackground: Bool {
        lock.withLock { background }
    }

    public var onScreenSince: Double? {
        lock.withLock { returnedAt }
    }

    public func whenEnteringBackground(_ action: @escaping @Sendable () -> Void) {
        lock.withLock { enteringBackground.append(action) }
    }

    private func set(_ value: Bool) {
        let actions = lock.withLock {
            let entering = value && !background
            background = value
            returnedAt = value ? nil : ProcessInfo.processInfo.systemUptime
            return entering ? enteringBackground : []
        }
        for action in actions {
            action()
        }
    }
}
