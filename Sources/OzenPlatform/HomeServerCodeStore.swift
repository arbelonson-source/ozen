import Foundation
import Security

public enum HomeServerCodeStore {
    private static let service = "com.arbelonson.ozen.homeserver"
    private static let account = "pairing-code"

    #if DEBUG
    private final class ShownCode: @unchecked Sendable {
        private let lock = NSLock()
        private var code: String?
        var value: String? {
            get { lock.lock(); defer { lock.unlock() }; return code }
            set { lock.lock(); defer { lock.unlock() }; code = newValue }
        }
    }

    private static let shown = ShownCode()

    public static func showForScreenshots(_ key: String?) {
        shown.value = key
    }
    #endif

    public static func read() -> String? {
        #if DEBUG
        if let key = shown.value { return key }
        #endif
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        let key = String(decoding: data, as: UTF8.self)
        return key.isEmpty ? nil : key
    }

    public static var hasKey: Bool { read() != nil }

    @discardableResult
    public static func save(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return remove() }
        let saved = write(Data(trimmed.utf8))
        if saved { forgetShownCode() }
        return saved
    }

    @discardableResult
    public static func remove() -> Bool {
        guard deleteKeychainItem(baseQuery) else { return false }
        forgetShownCode()
        return true
    }

    private static func forgetShownCode() {
        #if DEBUG
        shown.value = nil
        #endif
    }

    private static func write(_ data: Data) -> Bool {
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        guard updateStatus == errSecItemNotFound else { return false }
        var item = baseQuery
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
