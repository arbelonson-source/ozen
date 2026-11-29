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
        // The real service answers later, on a thread of its own.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { [delivered] in completion(delivered) }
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

    @Test("a quiet update asked for before a removal cannot bring the removed notice back")
    func aQuietUpdateStaysAheadOfALaterRemoval() async {
        let update = BackgroundAlertPolicy.testNotification.quietly()
        let service = SlowNotificationService(delivered: [(identifier: update.identifier, date: Date())])
        let notifier = AlertNotifier(center: service)

        notifier.post(update)
        notifier.withdraw(identifier: update.identifier)
        service.answer()

        #expect(await waitFor { service.log.count == 3 })
        #expect(service.log == ["delivered", "add \(update.identifier)", "removeDelivered \(update.identifier)"])
    }

    @Test("a notice posted after old alerts started being taken away is not taken with them")
    func aLaterPostStaysBehindTheSweep() async throws {
        var policy = BackgroundAlertPolicy()
        let bell = try #require(SoundEventCatalog.event(for: "door_bell"))
        let notice = policy.notification(
            for: SoundAlert(event: bell, confidence: 0.9, timestamp: 0), appIsActive: false, now: 43_200)
        let ring = try #require(notice)
        let service = SlowNotificationService(delivered: [(identifier: ring.identifier, date: Date().addingTimeInterval(-60))])
        let notifier = AlertNotifier(center: service)

        notifier.withdrawDeliveredAlerts()
        notifier.post(ring)
        service.answer()

        #expect(await waitFor { service.log.count == 3 })
        #expect(service.log == ["delivered", "removeDelivered \(ring.identifier)", "add \(ring.identifier)"])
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
