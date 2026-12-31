import Security
import Testing
@testable import OzenPlatform

@Test("Only a deleted or already missing Keychain item counts as removed")
func keychainDeletionResult() {
    #expect(deleteKeychainItem([:]) { _ in errSecSuccess })
    #expect(deleteKeychainItem([:]) { _ in errSecItemNotFound })
    #expect(!deleteKeychainItem([:]) { _ in errSecInteractionNotAllowed })
    #expect(!deleteKeychainItem([:]) { _ in errSecAuthFailed })
}
