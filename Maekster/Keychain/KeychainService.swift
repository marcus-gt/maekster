import Foundation
import Security
import OSLog

actor KeychainService: KeychainServiceProtocol {
    private let service = "app.maekster.server-credentials"

    func store<T: Codable & Sendable>(_ value: T, forKey key: String) async throws {
        let data = try JSONEncoder().encode(value)

        let itemQuery = self.itemQuery(forKey: key)
        var attributes: [String: Any] = [
            kSecValueData as String: data
        ]
        #if os(iOS)
        // AfterFirstUnlock allows Keychain reads while the screen is locked,
        // required for auto-next playback transitions triggered in lock screen.
        // The macOS login keychain has no data protection classes.
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        #endif

        // Update in place so a failed write preserves the existing credential.
        let updateStatus = SecItemUpdate(itemQuery as CFDictionary, attributes as CFDictionary)
        let status: OSStatus
        if updateStatus == errSecItemNotFound {
            var addQuery = itemQuery
            attributes.forEach { addQuery[$0.key] = $0.value }
            status = SecItemAdd(addQuery as CFDictionary, nil)
        } else {
            status = updateStatus
        }

        guard status == errSecSuccess else {
            // Never log `data` — it may contain credentials.
            Logger.keychain.error("Keychain write failed for key '\(key, privacy: .public)' — OSStatus \(status)")
            throw MaeksterError.keychainWriteFailed(status)
        }
    }

    func retrieve<T: Codable & Sendable>(_ type: T.Type, forKey key: String) async throws -> T? {
        var query = itemQuery(forKey: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        guard status != errSecItemNotFound else { return nil }
        guard status == errSecSuccess else {
            Logger.keychain.error("Keychain read failed for key '\(key, privacy: .public)' — OSStatus \(status)")
            throw MaeksterError.keychainReadFailed(status)
        }

        guard let data = result as? Data else { return nil }
        return try JSONDecoder().decode(type, from: data)
    }

    func delete(forKey key: String) async throws {
        let query = itemQuery(forKey: key)

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            Logger.keychain.error("Keychain delete failed for key '\(key, privacy: .public)' — OSStatus \(status)")
            throw MaeksterError.keychainDeleteFailed(status)
        }
    }

    /// Identifies one credential. On macOS this is the login keychain: the data protection keychain
    /// needs a `keychain-access-groups` entitlement, and with it a provisioning profile that expires
    /// after 7 days on a free developer account and stops the installed app from launching.
    private func itemQuery(forKey key: String) -> [String: Any] {
        [
            kSecClass as String:       kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
    }
}
