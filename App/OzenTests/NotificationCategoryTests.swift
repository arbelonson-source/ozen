import Foundation
import Testing
import UserNotifications
@testable import Ozen
import OzenKit

private final class KeepingNotificationService: NotificationRequests, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [UNNotificationRequest] = []
    private var registeredCategories: Set<UNNotificationCategory> = []

    var requests: [UNNotificationRequest] { lock.withLock { kept } }

    var categories: Set<UNNotificationCategory> { lock.withLock { registeredCategories } }

    func add(_ request: UNNotificationRequest, completion: @escaping @Sendable ((any Error)?) -> Void) {
        lock.withLock { kept.append(request) }
        completion(nil)
    }

    func register(_ categories: Set<UNNotificationCategory>) {
        lock.withLock { registeredCategories = categories }
    }

    func removePending(identifiers: [String]) {}
    func removeDelivered(identifiers: [String]) {}
    func deliveredNotifications(_ completion: @escaping @Sendable ([(identifier: String, date: Date)]) -> Void) { completion([]) }
}

@Suite("What a locked phone that hides previews still shows", .timeLimit(.minutes(1)))
@MainActor
struct NotificationCategoryTests {
    @Test("a smoke alarm's notification belongs to a registered category that keeps its title and hides its sentence on the lock screen")
    func smokeAlarmKeepsItsTitle() async throws {
        let service = KeepingNotificationService()
        let notifier = AlertNotifier(center: service)
        let event = try #require(SoundEventCatalog.event(for: "smoke_detector"))
        var policy = BackgroundAlertPolicy()
        let alert = SoundAlert(event: event, confidence: 0.99, timestamp: 0)
        let content = policy.notification(for: alert, appIsActive: false, now: 0)
        notifier.post(try #require(content))
        for _ in 0..<100 where service.requests.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        let request = try #require(service.requests.first)
        let identifier = request.content.categoryIdentifier
        #expect(!identifier.isEmpty)

        let registered = service.categories
        let match = registered.first { $0.identifier == identifier }
        #expect(match != nil)
        #expect(match?.options.contains(.hiddenPreviewsShowTitle) == true)
    }
}
