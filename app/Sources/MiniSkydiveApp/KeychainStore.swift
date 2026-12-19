import Foundation
import Security
import CryptoKit

/// Stores API tokens in the current user's macOS Keychain.
enum KeychainStore {
    private static let service = "ai.hatimwen.miniskydive"

    static func account(_ baseAccount: String, endpoint: String) -> String {
        let trimmedEndpoint = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        let canonicalEndpoint: String
        if let components = URLComponents(string: trimmedEndpoint),
           let scheme = components.scheme?.lowercased(),
           let host = components.host?.lowercased() {
            var canonical = URLComponents()
            canonical.scheme = scheme
            canonical.host = host
            canonical.port = components.port
            let normalizedPath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            canonical.path = normalizedPath.isEmpty ? "" : "/" + normalizedPath
            canonicalEndpoint = canonical.string ?? trimmedEndpoint
        } else {
            canonicalEndpoint = trimmedEndpoint
        }
        let digest = SHA256.hash(data: Data(canonicalEndpoint.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return "\(baseAccount).\(digest)"
    }

    static func save(account: String, secret: String) throws {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            try delete(account: account)
            return
        }

        let query = baseQuery(account: account)
        let data = Data(trimmed.utf8)
        let updateStatus = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        switch updateStatus {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let insertStatus = SecItemAdd(insert as CFDictionary, nil)
            if insertStatus == errSecSuccess { return }
            if insertStatus == errSecDuplicateItem {
                let retryStatus = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
                guard retryStatus == errSecSuccess else { throw KeychainError(status: retryStatus) }
                return
            }
            throw KeychainError(status: insertStatus)
        default:
            throw KeychainError(status: updateStatus)
        }
    }

    static func load(account: String) throws -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        return try decodeKeychainItem(status: status, result: result)
    }

    private static func decodeKeychainItem(status: OSStatus, result: CFTypeRef?) throws -> String? {
        guard status == errSecSuccess, let data = result as? Data,
              let secret = String(data: data, encoding: .utf8), !secret.isEmpty else {
            throw KeychainError(status: status)
        }
        return secret
    }

    static func delete(account: String) throws {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }

    private static func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    struct KeychainError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "Keychain operation failed (status \(status))." }
    }
}
