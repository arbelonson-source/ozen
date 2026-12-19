import Testing
@testable import OzenPlatform

@Suite("HomeServerCodeStore screenshot code")
@MainActor
struct HomeServerCodeStoreTests {
    @Test("a code shown for screenshots is read and counts as saved without touching the Keychain, and is gone once cleared")
    func shownCode() async {
        await HomeServerCodeGate.enter()
        defer { HomeServerCodeGate.leave() }
        HomeServerCodeStore.showForScreenshots("example-code-123")
        #expect(HomeServerCodeStore.read() == "example-code-123")
        #expect(HomeServerCodeStore.hasKey)
        HomeServerCodeStore.showForScreenshots(nil)
        #expect(HomeServerCodeStore.read() != "example-code-123")
    }

    @Test("deleting the code also drops a code shown for screenshots, so nothing is left to connect with")
    func removeDropsTheShownCode() async {
        await HomeServerCodeGate.enter()
        defer { HomeServerCodeGate.leave() }
        HomeServerCodeStore.showForScreenshots("example-code-123")
        HomeServerCodeStore.remove()
        #expect(HomeServerCodeStore.read() == nil)
        #expect(!HomeServerCodeStore.hasKey)
    }

    @Test("a confirmed pairing code replaces a code shown for screenshots straight away")
    func saveReplacesTheShownCode() async {
        await HomeServerCodeGate.enter()
        defer { HomeServerCodeGate.leave() }
        defer { HomeServerCodeStore.remove() }
        HomeServerCodeStore.showForScreenshots("example-code-123")
        #expect(HomeServerCodeStore.save("confirmed-code"))
        #expect(HomeServerCodeStore.read() == "confirmed-code")
    }
}
