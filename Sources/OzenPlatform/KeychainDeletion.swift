import Foundation
import Security

/// A retry after a successful deletion can find the item already gone.
func deleteKeychainItem(_ query: [String: Any], using delete: (CFDictionary) -> OSStatus = SecItemDelete) -> Bool {
    let status = delete(query as CFDictionary)
    return status == errSecSuccess || status == errSecItemNotFound
}
