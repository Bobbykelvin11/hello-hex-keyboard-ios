import Foundation
#if canImport(Security)
import Security
#endif

/// Small on-device store for the API key. The keyboard extension cannot always share
/// App Group defaults on a free Apple ID sideload, so the same key can also be pasted
/// in the in-keyboard settings and is written to this process's keychain plus defaults.
enum KeyStore {
    static let apiKeyAccount = "apiKey"
    private static let service = "com.bobbymedia.hellohex"

    static func password(for account: String = apiKeyAccount) -> String? {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        guard status == errSecSuccess, let data = out as? Data, let s = String(data: data, encoding: .utf8), !s.isEmpty else { return nil }
        return s
        #else
        return nil
        #endif
    }

    static func set(_ value: String, for account: String = apiKeyAccount) {
        #if canImport(Security)
        let payload = value.data(using: .utf8) ?? Data()
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = payload
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
        #endif
    }
}
