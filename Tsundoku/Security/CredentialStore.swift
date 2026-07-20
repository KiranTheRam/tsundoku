import Foundation
import Security

enum CredentialStoreError: LocalizedError {
    case keychain(OSStatus)
    var errorDescription: String? {
        switch self { case .keychain(let status): "Keychain error \(status)." }
    }
}

actor CredentialStore {
    enum Kind: String, Sendable {
        case komgaAPIKey
        case kavitaAuthKey
        case aniListToken
        case myAnimeListToken
        case myAnimeListRefreshToken
        case serverSetup
        case trackerSetup
        case homeState
        case readingStatistics
        case trackerLinks
        case trackerPromptState
    }
    private let service = Bundle.main.bundleIdentifier ?? "KomgaReader"

    func save(_ value: String, kind: Kind, account: String, synchronizable: Bool = true) throws {
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "\(service).\(kind.rawValue)",
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
        ]
        let updated: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            kSecValueData as String: Data(value.utf8)
        ]

        // Updating the synchronized item in place avoids propagating a delete
        // tombstone immediately before its replacement to the user's other
        // devices. That race can otherwise make a fresh home-state snapshot
        // temporarily disappear on the receiving device.
        let updateStatus = SecItemUpdate(identity as CFDictionary, updated as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw CredentialStoreError.keychain(updateStatus)
        }

        var addition = identity
        addition[kSecAttrSynchronizable as String] = synchronizable
        addition.merge(updated) { _, new in new }
        let status = SecItemAdd(addition as CFDictionary, nil)
        guard status == errSecSuccess else { throw CredentialStoreError.keychain(status) }
    }

    func value(kind: Kind, account: String) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "\(service).\(kind.rawValue)",
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw CredentialStoreError.keychain(status) }
        return String(data: data, encoding: .utf8)
    }

    func delete(kind: Kind, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "\(service).\(kind.rawValue)",
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw CredentialStoreError.keychain(status) }
    }
}
