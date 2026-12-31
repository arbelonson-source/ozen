import Foundation
import Security

func deleteKeychainItem(_ query: [String: Any], using delete: (CFDictionary) -> OSStatus = SecItemDelete) -> Bool {
    let status = delete(query as CFDictionary)
    return status == errSecSuccess || status == errSecItemNotFound
}
