import Foundation
import Testing
@testable import OzenKit

@Suite("Screens over the captions still show sound alerts")
struct PresentedScreensAlertTests {
    private static let app = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("App/Ozen")

    private static func sources() throws -> [(name: String, text: String)] {
        let files = try #require(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
        return try files.compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
            .map { url in
                let lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
                let code = lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                return (url.lastPathComponent, code.joined(separator: "\n"))
            }
    }

    private static func block(in text: Substring, from opening: Character, to closing: Character) -> Substring? {
        guard let start = text.firstIndex(of: opening) else { return nil }
        var depth = 0
        var index = start
        while index < text.endIndex {
            if text[index] == opening { depth += 1 }
            if text[index] == closing { depth -= 1 }
            index = text.index(after: index)
            if depth == 0 { return text[start..<index] }
        }
        return nil
    }

    private static func presented(in text: String, by call: String) -> [Substring] {
        var found: [Substring] = []
        var rest = text[...]
        while let match = rest.range(of: call) {
            let arguments = block(in: rest[rest.index(before: match.upperBound)...], from: "(", to: ")")
            let after = arguments.map { rest[$0.endIndex...] } ?? rest[match.upperBound...]
            if let content = block(in: after, from: "{", to: "}") { found.append(content) }
            rest = rest[match.upperBound...]
        }
        return found
    }

    @Test("every sheet and full-screen cover carries the sound-alert banner and flash")
    func sheets() throws {
        var count = 0
        for (name, text) in try Self.sources() {
            for call in [".sheet(", ".fullScreenCover("] {
                for content in Self.presented(in: text, by: call) {
                    count += 1
                    let showsAlerts = content.contains(".alertOverlay(for:")
                    #expect(showsAlerts, "\(name): \(content.prefix(120))")
                }
            }
        }
        #expect(count >= 13, "only \(count) sheets found: the search is broken")
    }

    @Test("a screen presented by hand, as a shared recording's is, carries them too")
    func presentedByHand() throws {
        let hosts = try Self.sources().filter { $0.text.contains("UIHostingController(") }
        #expect(!hosts.isEmpty)
        for (name, text) in hosts {
            let showsAlerts = text.contains(".alertOverlay(for:")
            #expect(showsAlerts, "\(name)")
        }
    }
}
