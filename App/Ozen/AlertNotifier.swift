import Foundation
import UserNotifications
import OzenKit

/// Posts `BackgroundAlertPolicy`'s notifications through the system.
///
/// Isn't tied to the main actor: the notification center is fetched at
/// each use, so nothing main-actor-owned is handed to the framework's own
/// threads. The only state is the last scheduling error, behind a lock.
///
/// Every request goes out on one serial queue of its own. Removing a
/// notification waits for the notification service's reply on the calling
/// thread, and the callers are the main thread at launch and on each return
/// to the screen: a service slow to answer froze the app there (on the
/// simulator, for over a minute). One queue keeps the requests in the order
/// they were made, so a reminder cancelled and then scheduled again is not
/// cancelled after it was scheduled.
nonisolated final class AlertNotifier: Sendable {
    static let shared = AlertNotifier()
    private let center: any NotificationRequests
    private let lastPostError = LockedErrorText()
    private let lockScreenTest = LockedLockScreenTest()
    private let requests = DispatchQueue(label: "com.arbelonson.ozen.notification-requests", qos: .userInitiated)

    init(center: any NotificationRequests = SystemNotificationRequests()) {
        self.center = center
    }

    /// Why the most recent notification couldn't be scheduled, or nil when
    /// it was. Shown in diagnostics: a doorbell alert that never reached
    /// the lock screen otherwise leaves no trace.
    var lastFailure: String? { lastPostError.value }

    /// Asks once; later calls just report the answer the person gave.
    func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    /// Whether iOS will actually show the app's notifications: false when
    /// they were turned off for Ozen, nil when nobody has been asked yet.
    func isAllowed() async -> Bool? {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: return nil
        case .denied: return false
        case .authorized, .provisional, .ephemeral: return true
        @unknown default: return true
        }
    }

    func post(_ content: AlertNotificationContent) {
        if content.isQuiet {
            reviseIfDelivered(content)
            return
        }
        add(content, trigger: { nil })
    }

    /// A quiet update changes a notice that is still in Notification Center;
    /// one the person cleared is not brought back.
    private func reviseIfDelivered(_ content: AlertNotificationContent) {
        send { [self] center in
            center.deliveredNotifications { [self] delivered in
                guard delivered.contains(where: { $0.identifier == content.identifier }) else { return }
                add(content, trigger: { nil })
            }
        }
    }

    /// Delivers `content` at `date`, replacing anything already scheduled
    /// under the same identifier.
    func schedule(_ content: AlertNotificationContent, at date: Date) {
        let components = Calendar.current.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute], from: date)
        add(content, trigger: { UNCalendarNotificationTrigger(dateMatching: components, repeats: false) })
    }

    /// Delivers `content` in `seconds`, e.g. a test notification to see on
    /// the lock screen.
    func schedule(_ content: AlertNotificationContent, after seconds: TimeInterval) {
        add(content, trigger: { UNTimeIntervalNotificationTrigger(timeInterval: max(seconds, 1), repeats: false) })
    }

    /// Arms the lock-screen test from Settings: it goes out once Ozen leaves
    /// the screen (see `LockScreenTest`).
    func armLockScreenTest() {
        lockScreenTest.arm(at: Date().timeIntervalSince1970)
    }

    /// Called as Ozen goes to the background: sends an armed test.
    func sendLockScreenTestIfArmed() {
        guard let delay = lockScreenTest.delayOnLeaving(at: Date().timeIntervalSince1970) else { return }
        schedule(BackgroundAlertPolicy.testNotification, after: delay)
    }

    func cancelScheduled(identifier: String) {
        send { $0.removePending(identifiers: [identifier]) }
    }

    /// The request is built on the queue: only plain values cross over.
    private func add(_ content: AlertNotificationContent, trigger: @escaping @Sendable () -> UNNotificationTrigger?) {
        send { [lastPostError] center in
            let request = UNNotificationRequest(identifier: content.identifier, content: Self.body(for: content), trigger: trigger())
            center.add(request) { error in
                lastPostError.set(error.map { String(describing: $0) })
            }
        }
    }

    private func send(_ request: @escaping @Sendable (any NotificationRequests) -> Void) {
        let center = center
        requests.async { request(center) }
    }

    private static func body(for content: AlertNotificationContent) -> UNMutableNotificationContent {
        let body = UNMutableNotificationContent()
        body.title = content.title
        body.body = content.body
        body.threadIdentifier = content.threadIdentifier
        // Time-sensitive delivery needs an entitlement a free signing
        // account doesn't get; urgent alerts use the loudest level that
        // works without it. A quiet update of a notice already up carries
        // no sound and the passive level, so the same identifier changes
        // its words in place without lighting the screen.
        body.sound = content.isQuiet ? nil : .default
        body.interruptionLevel = content.isQuiet ? .passive : .active
        body.relevanceScore = content.isUrgent ? 1 : 0.5
        return body
    }

    /// Takes a notification that no longer holds off the lock screen and
    /// out of Notification Center.
    func withdraw(identifier: String) {
        send { $0.removeDelivered(identifiers: [identifier]) }
    }

    /// Takes every sound and word alert still in Notification Center away,
    /// including ones an earlier run of the app posted.
    func withdrawDeliveredAlerts() {
        let startedAt = Date()
        send { [self] center in
            center.deliveredNotifications { [self] delivered in
                let identifiers = AlertNotificationContent.identifiersToWithdraw(delivered, startedAt: startedAt)
                guard !identifiers.isEmpty else { return }
                send { $0.removeDelivered(identifiers: identifiers) }
            }
        }
    }
}

/// What `AlertNotifier` asks of the notification center, so the tests can
/// stand in a service that is slow to answer.
nonisolated protocol NotificationRequests: Sendable {
    func add(_ request: UNNotificationRequest, completion: @escaping @Sendable ((any Error)?) -> Void)
    func removePending(identifiers: [String])
    func removeDelivered(identifiers: [String])
    func deliveredNotifications(_ completion: @escaping @Sendable ([(identifier: String, date: Date)]) -> Void)
}

nonisolated struct SystemNotificationRequests: NotificationRequests {
    func add(_ request: UNNotificationRequest, completion: @escaping @Sendable ((any Error)?) -> Void) {
        UNUserNotificationCenter.current().add(request, withCompletionHandler: completion)
    }

    func removePending(identifiers: [String]) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func removeDelivered(identifiers: [String]) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    func deliveredNotifications(_ completion: @escaping @Sendable ([(identifier: String, date: Date)]) -> Void) {
        UNUserNotificationCenter.current().getDeliveredNotifications { delivered in
            completion(delivered.map { (identifier: $0.request.identifier, date: $0.date) })
        }
    }
}

nonisolated private final class LockedErrorText: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?

    var value: String? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func set(_ text: String?) {
        lock.lock()
        stored = text
        lock.unlock()
    }
}

nonisolated private final class LockedLockScreenTest: @unchecked Sendable {
    private let lock = NSLock()
    private var test = LockScreenTest()

    func arm(at now: TimeInterval) {
        lock.lock()
        test.arm(at: now)
        lock.unlock()
    }

    func delayOnLeaving(at now: TimeInterval) -> TimeInterval? {
        lock.lock()
        defer { lock.unlock() }
        return test.delayOnLeaving(at: now)
    }
}
