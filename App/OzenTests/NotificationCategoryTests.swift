import Foundation
import Testing
import UserNotifications
@testable import Ozen
import OzenKit

private final class KeepingNotificationService: NotificationRequests, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [UNNotificationRequest] = []

    var requests: [UNNotificationRequest] { lock.withLock { kept } }

    func add(_ request: UNNotificationRequest, completion: @escaping @Sendable ((any Error)?) -> Void) {
        lock.withLock { kept.append(request) }
        completion(nil)
    }

    func removePending(identifiers: [String]) {}
    func removeDelivered(identifiers: [String]) {}
    func deliveredNotifications(_ completion: @escaping @Sendable ([(identifier: String, date: Date)]) -> Void) { completion([]) }
}

private func registeredKeepingTitle(_ identifier: String) async -> Bool {
    await withCheckedContinuation { continuation in
        UNUserNotificationCenter.current().getNotificationCategories { @Sendable categories in
            continuation.resume(returning: categories.contains { $0.identifier == identifier && $0.options.contains(.hiddenPreviewsShowTitle) })
        }
    }
}

@Suite("What a locked phone that hides previews still shows", .timeLimit(.minutes(1)))
@MainActor
struct NotificationCategoryTests {
    @Test("a smoke alarm's notification belongs to a category that keeps its title on the lock screen and hides its sentence")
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
        #expect(!request.content.categoryIdentifier.isEmpty)

        AlertNotifier.shared.cancelScheduled(identifier: "none")
        var keepsTitle = false
        for _ in 0..<100 where !keepsTitle {
            keepsTitle = await registeredKeepingTitle(request.content.categoryIdentifier)
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(keepsTitle)
    }
}
