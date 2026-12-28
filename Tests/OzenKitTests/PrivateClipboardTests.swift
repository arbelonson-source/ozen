import Foundation
import Testing
@testable import OzenKit

@Suite("Copied captions stay off other devices")
struct PrivateClipboardTests {
    private static let app = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("App")

    @Test("nothing in the iPhone app writes to the shared clipboard except the one place that keeps it on this device")
    func oneWayToCopy() throws {
        let files = try #require(FileManager.default.enumerator(at: Self.app, includingPropertiesForKeys: nil))
        var writers: Set<String> = []
        var read = 0
        for case let url as URL in files where url.pathExtension == "swift" && !url.path.contains("Tests/") {
            read += 1
            if try String(contentsOf: url, encoding: .utf8).contains("UIPasteboard") { writers.insert(url.lastPathComponent) }
        }
        #expect(read > 50)
        #expect(writers == ["PrivateClipboard.swift"], "\(writers.sorted())")
    }
}
