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
    let callActions = CallNotificationResponder()
    private let requests = DispatchQueue(label: "com.arbelonson.ozen.notification-requests", qos: .userInitiated)

    init(center: any NotificationRequests = SystemNotificationRequests()) {
        self.center = center
        requests.async { center.register(Self.categories) }
    }

    /// Each keeps its title when a locked phone hides previews (see
    /// `AlertNotificationContent.categories`).
    private static var categories: Set<UNNotificationCategory> {
        Set(AlertNotificationContent.categories.map {
            UNNotificationCategory(identifier: $0, actions: [], intentIdentifiers: [], options: .hiddenPreviewsShowTitle)
        })
    }

    /// Calls by link are on: a notification for one gets Answer and Decline,
    /// in the app's language. Answer opens Ozen, which on a locked phone
    /// takes an unlock; until calls are on nothing of this is registered.
    func registerCallActions(_ handler: @escaping @MainActor (CallNotificationAction, String) -> Void) {
        let answer = CallText.answer, decline = CallText.decline
        send { $0.register(Self.categories.union([Self.callCategory(answer: answer, decline: decline)])) }
        callActions.handler = handler
        center.take(callActions)
    }

    private static func callCategory(answer: String, decline: String) -> UNNotificationCategory {
        UNNotificationCategory(
            identifier: AlertNotificationContent.callCategory,
            actions: [
                UNNotificationAction(
                    identifier: CallNotificationAction.answer.rawValue, title: answer,
                    options: [.foreground, .authenticationRequired], icon: UNNotificationActionIcon(systemImageName: "phone.fill")
                ),
                UNNotificationAction(
                    identifier: CallNotificationAction.decline.rawValue, title: decline,
                    options: .destructive, icon: UNNotificationActionIcon(systemImageName: "phone.down.fill")
                ),
            ],
            intentIdentifiers: [], options: .hiddenPreviewsShowTitle
        )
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
    /// they were turned off for Ozen or have nowhere to appear (no lock
    /// screen, no banners), including provisional delivery. Returns nil when nobody has been asked yet.
    func isAllowed() async -> Bool? {
        await reach().allowed
    }

    /// What the person's notification settings let an alert do.
    func reach() async -> NotificationReach {
        NotificationReach(Self.setup(from: await UNUserNotificationCenter.current().notificationSettings()))
    }

    private static func setup(from settings: UNNotificationSettings) -> NotificationSetup {
        let authorization: NotificationSetup.Authorization
        switch settings.authorizationStatus {
        case .notDetermined: authorization = .notDetermined
        case .denied: authorization = .denied
        case .provisional: authorization = .provisional
        case .ephemeral: authorization = .ephemeral
        case .authorized: authorization = .authorized
        @unknown default: authorization = .authorized
        }
        return NotificationSetup(
            authorization: authorization,
            banners: settings.alertSetting == .enabled,
            lockScreen: settings.lockScreenSetting == .enabled,
            notificationCenter: settings.notificationCenterSetting == .enabled,
            sound: settings.soundSetting == .enabled,
            styleVisible: settings.alertStyle != .none
        )
    }

    func post(_ content: AlertNotificationContent) {
        // One that comes up is the only place its words are: it is shown also
        // when none is there yet, or the last one was swiped away.
        if content.isQuiet, !content.comesUp {
            reviseIfDelivered(content)
            return
        }
        add(content, trigger: { nil })
    }

    /// A quiet update changes a notice that is still in Notification Center;
    /// one the person cleared is not brought back.
    private func reviseIfDelivered(_ content: AlertNotificationContent) {
        send { [lastPostError] center in
            guard Self.delivered(by: center).contains(where: { $0.identifier == content.identifier }) else { return }
            Self.add(content, trigger: nil, to: center, recording: lastPostError)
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

    var lockScreenTestDeadline: TimeInterval? {
        lockScreenTest.deadline(at: Date().timeIntervalSince1970)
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
            Self.add(content, trigger: trigger(), to: center, recording: lastPostError)
        }
    }

    private static func add(_ content: AlertNotificationContent, trigger: UNNotificationTrigger?,
                            to center: any NotificationRequests, recording lastPostError: LockedErrorText) {
        let request = UNNotificationRequest(identifier: content.identifier, content: body(for: content), trigger: trigger)
        center.add(request) { error in
            lastPostError.set(error.map { String(describing: $0) })
        }
    }

    /// What is in Notification Center, waited for on the request queue, so
    /// that nothing asked later gets between the question and the change
    /// that depends on the answer. With no answer in time, nothing is
    /// changed.
    private static func delivered(by center: any NotificationRequests) -> [(identifier: String, date: Date)] {
        let answer = DeliveredAnswer()
        center.deliveredNotifications { answer.set($0) }
        return answer.wait(seconds: 10)
    }

    private func send(_ request: @escaping @Sendable (any NotificationRequests) -> Void) {
        let center = center
        requests.async { request(center) }
    }

    private static func body(for content: AlertNotificationContent) -> UNMutableNotificationContent {
        let body = UNMutableNotificationContent()
        body.categoryIdentifier = content.categoryIdentifier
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
        // Also without a sound: iOS shows it again in its new words. And also
        // with Do Not Disturb on, for a caller who was let through. Without
        // the entitlement iOS accepts it all the same, but it has to wait.
        if content.comesUp { body.interruptionLevel = .timeSensitive }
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
        send { center in
            let identifiers = AlertNotificationContent.identifiersToWithdraw(Self.delivered(by: center), startedAt: startedAt)
            guard !identifiers.isEmpty else { return }
            center.removeDelivered(identifiers: identifiers)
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
    func register(_ categories: Set<UNNotificationCategory>)
    func take(_ responder: CallNotificationResponder)
}

nonisolated extension NotificationRequests {
    func register(_ categories: Set<UNNotificationCategory>) {}
    func take(_ responder: CallNotificationResponder) {}
}

/// Passes a tap on Answer or Decline on. The system calls it on a thread of
/// its own, and only once calls are on.
nonisolated final class CallNotificationResponder: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: (@MainActor (CallNotificationAction, String) -> Void)?

    var handler: (@MainActor (CallNotificationAction, String) -> Void)? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    func respond(to action: String, notice: String) async {
        guard let action = CallNotificationAction(rawValue: action), let handler else { return }
        await handler(action, notice)
    }

    /// Not the async form of this method: that one tells the system it is
    /// done from whatever thread it ended on, and UIKit stops an app that
    /// does so away from the main one.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        answered(response.actionIdentifier, notice: response.notification.request.identifier, done: done)
    }

    func answered(_ action: String, notice: String, done: @escaping () -> Void) {
        nonisolated(unsafe) let done = done
        Task { @MainActor in
            await respond(to: action, notice: notice)
            done()
        }
    }
}

nonisolated struct SystemNotificationRequests: NotificationRequests {
    func add(_ request: UNNotificationRequest, completion: @escaping @Sendable ((any Error)?) -> Void) {
        UNUserNotificationCenter.current().add(request, withCompletionHandler: completion)
    }

    func register(_ categories: Set<UNNotificationCategory>) {
        UNUserNotificationCenter.current().setNotificationCategories(categories)
    }

    func take(_ responder: CallNotificationResponder) {
        UNUserNotificationCenter.current().delegate = responder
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

nonisolated private final class DeliveredAnswer: @unchecked Sendable {
    private let answered = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var delivered: [(identifier: String, date: Date)] = []

    func set(_ notifications: [(identifier: String, date: Date)]) {
        lock.lock()
        delivered = notifications
        lock.unlock()
        answered.signal()
    }

    func wait(seconds: Double) -> [(identifier: String, date: Date)] {
        guard answered.wait(timeout: .now() + seconds) == .success else { return [] }
        lock.lock()
        defer { lock.unlock() }
        return delivered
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

    func deadline(at now: TimeInterval) -> TimeInterval? {
        lock.lock()
        defer { lock.unlock() }
        return test.deadline(at: now)
    }

    func delayOnLeaving(at now: TimeInterval) -> TimeInterval? {
        lock.lock()
        defer { lock.unlock() }
        return test.delayOnLeaving(at: now)
    }
}
