import Foundation
import Testing
@testable import OzenPlatform

@Suite("Bundled voice models")
struct BundledModelTests {
    @Test("each small voice model comes compiled in the app, so the phone never compiles it", arguments: ["CAMPlusPlus", "SileroVAD"])
    func compiledAtBuildTime(name: String) throws {
        let url = try #require(BundledModel.locate(name))
        #expect(url.pathExtension == "mlmodelc")
        #expect(!FileManager.default.fileExists(atPath: url.deletingLastPathComponent().appendingPathComponent(name + ".mlpackage").path))
    }
}
