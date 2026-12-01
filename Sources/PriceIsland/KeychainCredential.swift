import Foundation
import Security

enum KeychainCredentialError: Error {
    case unavailable
}

struct KeychainCredential {
    let service: String
    let account: String
    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    func read() throws -> String? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else {
            throw KeychainCredentialError.unavailable
        }
        return key
    }

    func save(_ key: String) throws {
        let data = Data(key.utf8)
        var update: [String: Any] = [kSecValueData as String: data]
        #if os(iOS)
        update[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        #endif
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            let item = query.merging(update) { _, new in new }
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw KeychainCredentialError.unavailable }
        } else if status != errSecSuccess {
            throw KeychainCredentialError.unavailable
        }
    }

    func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainCredentialError.unavailable }
    }
}
