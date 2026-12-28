import Foundation
import Testing
@testable import OzenKit

@Suite("Notices that keep their title on a locked phone hiding previews")
struct NotificationTitleCategoryTests {
    private static let kit = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/OzenKit")

    @Test("every notice Ozen writes belongs to a registered category")
    func everyGroupIsRegistered() throws {
        let files = try #require(FileManager.default.enumerator(at: Self.kit, includingPropertiesForKeys: nil))
        var groups: Set<String> = []
        for case let url as URL in files where url.pathExtension == "swift" {
            let parts = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "threadIdentifier: \"").dropFirst()
            groups.formUnion(parts.compactMap { $0.split(separator: "\"").first.map(String.init) })
        }
        #expect(groups == Set(AlertNotificationContent.categories))
    }

    @Test("a word alert's title names the word and leaves what was said to the hidden sentence")
    func wordAlertTitle() throws {
        let hit = KeywordHit(segmentID: UUID(), match: KeywordMatch(alertID: UUID(), phrase: "Dana", matchedText: "Dana", wordIndex: 0), timestamp: 0)
        var policy = BackgroundAlertPolicy()
        let posted = policy.notification(for: hit, lineText: "Dana, the results came back", appIsActive: false, now: 0)
        let content = try #require(posted)
        #expect(content.categoryIdentifier == "keywords")
        #expect(!content.title.contains("results"))
    }
}
