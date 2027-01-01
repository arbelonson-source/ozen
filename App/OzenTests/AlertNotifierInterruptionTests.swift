import Foundation
import Testing
import UserNotifications
@testable import Ozen
import OzenKit

private final class RecordingNotificationService: NotificationRequests, @unchecked Sendable {
    private let lock = NSLock()
    private var added: [UNNotificationRequest] = []

    var requests: [UNNotificationRequest] { lock.withLock { added } }

    func add(_ request: UNNotificationRequest, completion: @escaping @Sendable ((any Error)?) -> Void) {
        lock.withLock { added.append(request) }
        completion(nil)
    }

    func removePending(identifiers: [String]) {}

    func removeDelivered(identifiers: [String]) {}

    func deliveredNotifications(_ completion: @escaping @Sendable ([(identifier: String, date: Date)]) -> Void) {
        completion([])
    }
}

@Suite("The level a phone notification is posted at")
@MainActor
struct AlertNotifierInterruptionTests {
    private func posted(_ id: String) async throws -> UNNotificationRequest {
        var policy = BackgroundAlertPolicy()
        let event = try #require(SoundEventCatalog.event(for: id))
        let alert = SoundAlert(event: event, confidence: 0.9, timestamp: 0)
        let made = policy.notification(for: alert, appIsActive: false, now: 43_200)
        let content = try #require(made)
        let service = RecordingNotificationService()
        AlertNotifier(center: service).post(content)
        for _ in 0..<200 where service.requests.isEmpty {
            try await Task.sleep(for: .milliseconds(50))
        }
        return try #require(service.requests.first)
    }

    @Test("a smoke alarm, a siren and a carbon monoxide alarm are posted as time sensitive")
    func urgentSoundsRequestTimeSensitiveDelivery() async throws {
        for id in ["smoke_detector", "carbon_monoxide_alarm", "siren", "civil_defense_siren"] {
            let request = try await posted(id)
            #expect(request.content.interruptionLevel == .timeSensitive, "\(id)")
        }
    }

    @Test("a doorbell is posted at the normal level")
    func ordinarySoundsStayNormal() async throws {
        let request = try await posted("door_bell")
        #expect(request.content.interruptionLevel == .active)
    }
}
