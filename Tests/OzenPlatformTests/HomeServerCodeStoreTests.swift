import Testing
@testable import OzenPlatform

@Suite("HomeServerCodeStore screenshot code")
struct HomeServerCodeStoreTests {
    @Test("a code shown for screenshots is read and counts as saved without touching the Keychain, and is gone once cleared")
    func shownCode() {
        HomeServerCodeStore.showForScreenshots("example-code-123")
        #expect(HomeServerCodeStore.read() == "example-code-123")
        #expect(HomeServerCodeStore.hasKey)
        HomeServerCodeStore.showForScreenshots(nil)
        #expect(HomeServerCodeStore.read() != "example-code-123")
    }
}
