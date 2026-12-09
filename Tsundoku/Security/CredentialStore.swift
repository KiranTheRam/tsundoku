import Foundation
import Security

enum CredentialStoreError: LocalizedError {
    case keychain(OSStatus)
    var errorDescription: String? {
        switch self { case .keychain(let status): "Keychain error \(status)." }
    }
}

struct AppAppearanceSnapshot: Codable, Equatable, Sendable {
    let settings: AppAppearanceSettings
    let modifiedAt: Date

    func isNewer(than other: Self?) -> Bool {
        guard let other else { return true }
        return modifiedAt > other.modifiedAt
    }
}

protocol AppAppearanceMirrorStoring: Sendable {
    func reconcileAppAppearance(_ local: AppAppearanceSnapshot?) async throws -> AppAppearanceSnapshot?
}

actor CredentialStore {
    enum Kind: String, Sendable {
        case komgaAPIKey
        case kavitaAuthKey
        case aniListToken
        case aniListAccount
        case myAnimeListToken
        case myAnimeListRefreshToken
        case myAnimeListAccount
        case serverSetup
        case appAppearance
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

extension CredentialStore: AppAppearanceMirrorStoring {
    func reconcileAppAppearance(_ local: AppAppearanceSnapshot?) throws -> AppAppearanceSnapshot? {
        try Task.checkCancellation()
        let account = "v1"
        let remote = try value(kind: .appAppearance, account: account).map {
            try JSONDecoder().decode(AppAppearanceSnapshot.self, from: Data($0.utf8))
        }
        guard let local, local.isNewer(than: remote) else { return remote }
        let encoded = try JSONEncoder().encode(local)
        try save(String(decoding: encoded, as: UTF8.self), kind: .appAppearance, account: account)
        return local
    }
}

/// The deliberately small Keychain surface available to tracker code. Keeping
/// this separate from `CredentialStore.Kind` makes it impossible for tracker
/// tests and collaborators to reach server credentials or unrelated mirrors.
enum TrackerCredentialKind: String, CaseIterable, Sendable {
    case aniListToken
    case aniListAccount
    case myAnimeListToken
    case myAnimeListRefreshToken
    case myAnimeListAccount
    case trackerSetup
    case trackerLinks
    case trackerPromptState
}

protocol TrackerCredentialStoring: Sendable {
    func trackerValue(kind: TrackerCredentialKind, account: String) async throws -> String?
    func saveTrackerValue(
        _ value: String,
        kind: TrackerCredentialKind,
        account: String,
        synchronizable: Bool
    ) async throws
    func deleteTrackerValue(kind: TrackerCredentialKind, account: String) async throws
}

extension TrackerCredentialStoring {
    func saveTrackerValue(
        _ value: String,
        kind: TrackerCredentialKind,
        account: String
    ) async throws {
        try await saveTrackerValue(value, kind: kind, account: account, synchronizable: true)
    }
}

extension CredentialStore: TrackerCredentialStoring {
    func trackerValue(kind: TrackerCredentialKind, account: String) async throws -> String? {
        try value(kind: credentialKind(for: kind), account: account)
    }

    func saveTrackerValue(
        _ value: String,
        kind: TrackerCredentialKind,
        account: String,
        synchronizable: Bool
    ) async throws {
        try save(value, kind: credentialKind(for: kind), account: account, synchronizable: synchronizable)
    }

    func deleteTrackerValue(kind: TrackerCredentialKind, account: String) async throws {
        try delete(kind: credentialKind(for: kind), account: account)
    }

    private func credentialKind(for kind: TrackerCredentialKind) -> Kind {
        switch kind {
        case .aniListToken: .aniListToken
        case .aniListAccount: .aniListAccount
        case .myAnimeListToken: .myAnimeListToken
        case .myAnimeListRefreshToken: .myAnimeListRefreshToken
        case .myAnimeListAccount: .myAnimeListAccount
        case .trackerSetup: .trackerSetup
        case .trackerLinks: .trackerLinks
        case .trackerPromptState: .trackerPromptState
        }
    }
}

/// Deterministic credential storage for unit tests and previews. It never
/// delegates to Keychain, including when a requested value is absent.
actor InMemoryTrackerCredentialStore: TrackerCredentialStoring {
    enum Operation: Equatable, Sendable {
        case read(TrackerCredentialKind, String)
        case save(TrackerCredentialKind, String, Bool)
        case delete(TrackerCredentialKind, String)
    }

    private var values: [String: String]
    private(set) var operations: [Operation] = []

    init(values: [TrackerCredentialKind: String] = [:], account: String = "default") {
        self.values = Dictionary(uniqueKeysWithValues: values.map { (Self.key($0.key, account), $0.value) })
    }

    func trackerValue(kind: TrackerCredentialKind, account: String) -> String? {
        operations.append(.read(kind, account))
        return values[Self.key(kind, account)]
    }

    func saveTrackerValue(
        _ value: String,
        kind: TrackerCredentialKind,
        account: String,
        synchronizable: Bool
    ) {
        operations.append(.save(kind, account, synchronizable))
        values[Self.key(kind, account)] = value
    }

    func deleteTrackerValue(kind: TrackerCredentialKind, account: String) {
        operations.append(.delete(kind, account))
        values[Self.key(kind, account)] = nil
    }

    func storedValue(kind: TrackerCredentialKind, account: String = "default") -> String? {
        values[Self.key(kind, account)]
    }

    private static func key(_ kind: TrackerCredentialKind, _ account: String) -> String {
        "\(kind.rawValue):\(account)"
    }
}
