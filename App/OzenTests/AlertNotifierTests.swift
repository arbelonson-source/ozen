import Foundation
import Testing
import UserNotifications
@testable import Ozen
import OzenKit

private final class SlowNotificationService: NotificationRequests, @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [String] = []
    private let gate = DispatchSemaphore(value: 0)
    let delivered: [(identifier: String, date: Date)]

    init(delivered: [(identifier: String, date: Date)] = []) { self.delivered = delivered }

    var log: [String] { lock.withLock { calls } }

    func answer() { gate.signal() }

    private func record(_ call: String) {
        _ = gate.wait(timeout: .now() + 3)
        gate.signal()
        lock.withLock { calls.append(call) }
    }

    func add(_ request: UNNotificationRequest, completion: @escaping @Sendable ((any Error)?) -> Void) {
        record("add \(request.identifier)")
        completion(nil)
    }

    func removePending(identifiers: [String]) { record("removePending \(identifiers.joined(separator: ","))") }

    func removeDelivered(identifiers: [String]) { record("removeDelivered \(identifiers.joined(separator: ","))") }

    func deliveredNotifications(_ completion: @escaping @Sendable ([(identifier: String, date: Date)]) -> Void) {
        record("delivered")
        completion(delivered)
    }
}

@Suite("Phone notifications while the notification service is slow to answer")
@MainActor
struct AlertNotifierTests {
    @Test("cancelling, withdrawing, scheduling and posting return at once, and reach the service in the order asked")
    func requestsDoNotWaitForTheService() async {
        let service = SlowNotificationService()
        let notifier = AlertNotifier(center: service)
        let alert = BackgroundAlertPolicy.testNotification

        let elapsed = ContinuousClock().measure {
            notifier.cancelScheduled(identifier: "install-expiry")
            notifier.withdraw(identifier: "install-expiry")
            notifier.schedule(alert, at: Date().addingTimeInterval(3_600))
            notifier.post(alert)
        }
        service.answer()

        #expect(elapsed < .seconds(1))
        #expect(await waitFor { service.log.count == 4 })
        #expect(service.log == [
            "removePending install-expiry",
            "removeDelivered install-expiry",
            "add \(alert.identifier)",
            "add \(alert.identifier)",
        ])
    }

    @Test("taking old alerts away returns at once and still removes only the alerts delivered before it began")
    func withdrawingAlertsDoesNotWait() async {
        let earlier = Date().addingTimeInterval(-60)
        let service = SlowNotificationService(delivered: [
            (identifier: "sound-doorbell", date: earlier),
            (identifier: "install-expiry", date: earlier),
            (identifier: "keyword-name", date: Date().addingTimeInterval(60)),
        ])
        let notifier = AlertNotifier(center: service)

        let elapsed = ContinuousClock().measure { notifier.withdrawDeliveredAlerts() }
        service.answer()

        #expect(elapsed < .seconds(1))
        #expect(await waitFor { service.log.count == 2 })
        #expect(service.log == ["delivered", "removeDelivered sound-doorbell"])
    }
}

@MainActor
private func waitFor(_ condition: @MainActor () -> Bool) async -> Bool {
    for _ in 0..<200 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(50))
    }
    return condition()
}
