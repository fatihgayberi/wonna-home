import Foundation
import Security

// Stores device secrets (vacuum miIO tokens, scale beacon keys) in the macOS Keychain
// instead of UserDefaults. UserDefaults-backed plists are plain text on disk and
// readable by any process running as the same user; the Keychain encrypts entries at
// rest and gates access per-app.
enum KeychainService {
    static let vacuumService = "com.gayberi.wizremote.vacuum-token"
    static let scaleService = "com.gayberi.wizremote.scale-beaconkey"

    static func saveToken(_ token: String, for account: String, service: String = vacuumService) {
        guard let data = token.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)

        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(attributes as CFDictionary, nil)
    }

    static func loadToken(for account: String, service: String = vacuumService) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func deleteToken(for account: String, service: String = vacuumService) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
