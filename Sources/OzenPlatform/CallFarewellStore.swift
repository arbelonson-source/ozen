import Foundation
import Security

public enum CallFarewellStore {
    struct Unreadable: Error { let status: OSStatus }

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.arbelonson.ozen.homeserver",
            kSecAttrAccount as String: "computer-to-leave",
        ]
    }

    public static func load() throws -> Data? {
        var wanted = query
        wanted[kSecReturnData as String] = true
        wanted[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(wanted as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Unreadable(status: status) }
        return item as? Data
    }

    public static func save(_ data: Data?) {
        guard let data else {
            _ = deleteKeychainItem(query)
            return
        }
        guard SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecItemNotFound else { return }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}
