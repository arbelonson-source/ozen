import Foundation
import Security
import OzenKit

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

    private struct Pending: Codable {
        let previous: String?
        let address: String
        let pin: String?
        let code: String
    }

    private static func storedCode(for settings: AppSettings?) throws -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw CocoaError(.fileReadUnknown) }
        if data.first == 0xff {
            guard let pending = try? JSONDecoder().decode(Pending.self, from: data.dropFirst()) else { return nil }
            guard let settings else { return pending.code }
            return settings.homeServerAddress == pending.address && settings.homeServerCertificatePin == pending.pin
                ? pending.code : pending.previous
        }
        return data.isEmpty ? nil : String(decoding: data, as: UTF8.self)
    }

    public static func read(for settings: AppSettings? = nil) -> String? {
        #if DEBUG
        if let key = shown.value { return key }
        #endif
        return try? storedCode(for: settings)
    }

    /// Keep both codes in one Keychain item until the atomic settings write
    /// selects one. If the app quits before cleanup, the saved address and
    /// pin still select the matching code. A UTF-8 code never starts with FF.
    public static func stage(_ pairing: HomeServerPairing, replacing settings: AppSettings) -> ((Bool) -> Void)? {
        do {
            let old = try storedCode(for: settings)
            let pending = Pending(previous: old, address: pairing.address, pin: pairing.pin, code: pairing.code)
            let data = try JSONEncoder().encode(pending)
            guard write(Data([0xff]) + data) else { return nil }
            forgetShownCode()
            return { committed in
                if let code = committed ? pairing.code : old { save(code) } else { remove() }
            }
        } catch {
            return nil
        }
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
