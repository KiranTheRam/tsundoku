import CloudKit
import Foundation
import Observation
import SwiftData
import UIKit

@MainActor @Observable
final class AppState {
    enum CloudSyncStatus: Equatable {
        case checking
        case available
        case noAccount
        case restricted
        case temporarilyUnavailable
        case failed(String)
    }

    let modelContainer: ModelContainer
    let credentials: CredentialStore
    let progress: ProgressCoordinator
    let downloads: DownloadManager
    let trackers: TrackerSyncEngine
    let posters: PosterCache

    private let defaults: UserDefaults

    private(set) var profiles: [KomgaServerProfile] = []
    private(set) var activeProfile: KomgaServerProfile?
    private(set) var activeClient: KomgaClient?
    private(set) var posterCacheRevision = 0
    private(set) var cloudSyncStatus: CloudSyncStatus = .checking
    var startupError: String?
    var isPresentingConnection = false

    init(
        modelContainer: ModelContainer,
        credentials: CredentialStore = CredentialStore(),
        defaults: UserDefaults = .standard
    ) {
        self.modelContainer = modelContainer
        self.credentials = credentials
        self.defaults = defaults
        posters = PosterCache()
        trackers = TrackerSyncEngine(modelContainer: modelContainer, credentials: credentials, defaults: defaults)
        progress = ProgressCoordinator(modelContainer: modelContainer)
        downloads = DownloadManager(modelContainer: modelContainer)
        progress.onAcknowledged = { [weak trackers] checkpoint in
            Task { await trackers?.komgaDidAcknowledge(checkpoint) }
        }
        loadProfiles()
        if !Self.isRunningUnitTests {
            Task { await refreshCloudSyncStatus() }
        }
    }

    func refreshCloudSyncStatus() async {
        guard !Self.isRunningUnitTests else {
            cloudSyncStatus = .temporarilyUnavailable
            return
        }
        do {
            // Use the entitlement-selected container, matching SwiftData's
            // `.automatic` CloudKit configuration.
            let container = CKContainer.default()
            switch try await container.accountStatus() {
            case .available: cloudSyncStatus = .available
            case .noAccount: cloudSyncStatus = .noAccount
            case .restricted: cloudSyncStatus = .restricted
            case .couldNotDetermine: cloudSyncStatus = .temporarilyUnavailable
            case .temporarilyUnavailable: cloudSyncStatus = .temporarilyUnavailable
            @unknown default: cloudSyncStatus = .temporarilyUnavailable
            }
        } catch {
            cloudSyncStatus = .failed(error.localizedDescription)
        }
    }

    private static var isRunningUnitTests: Bool {
        NSClassFromString("XCTestCase") != nil ||
            Bundle.allBundles.contains { $0.bundlePath.hasSuffix(".xctest") }
    }

    func loadProfiles() {
        do {
            let records = try modelContainer.mainContext.fetch(FetchDescriptor<ServerProfileRecord>(sortBy: [SortDescriptor(\.modifiedAt, order: .reverse)]))
            profiles = records.compactMap(\.value)
            activeProfile = profiles.first(where: \.isActive) ?? profiles.first
            if let activeProfile { Task { await activate(activeProfile) } }
        } catch {
            startupError = error.localizedDescription
        }
    }

    func addServer(name: String, urlInput: String, apiKey: String?, email: String?, password: String?) async throws {
        let baseURL = try KomgaURLValidator.validate(urlInput)
        let provisional = KomgaServerProfile(id: ServerID(), name: name.isEmpty ? (baseURL.host ?? "Komga") : name, baseURL: baseURL, userID: "", username: email ?? "", isActive: true)
        let resolvedKey: String
        let user: KomgaUserDTO

        if let apiKey, !apiKey.isEmpty {
            let client = KomgaClient(profile: provisional, apiKey: apiKey)
            user = try await client.currentUser()
            resolvedKey = apiKey
        } else {
            guard let email, let password, !email.isEmpty, !password.isEmpty else { throw KomgaClientError.unauthorized }
            (user, resolvedKey) = try await KomgaClient.createAPIKey(baseURL: baseURL, email: email, password: password, deviceName: UIDevice.current.name)
        }

        var profile = provisional
        profile.userID = user.id
        profile.username = user.email
        let context = modelContainer.mainContext
        let existing = try context.fetch(FetchDescriptor<ServerProfileRecord>())
        existing.forEach { $0.isActive = false }
        context.insert(ServerProfileRecord(profile: profile))
        try context.save()
        try await credentials.save(resolvedKey, kind: .komgaAPIKey, account: profile.id.description)
        loadProfiles()
        await activate(profile)
    }

    func activate(_ profile: KomgaServerProfile) async {
        do {
            guard let key = try await credentials.value(kind: .komgaAPIKey, account: profile.id.description) else {
                startupError = "The API key for \(profile.name) is missing. Reconnect the server on this device."
                return
            }
            let client = KomgaClient(profile: profile, apiKey: key)
            _ = try await client.currentUser()
            activeClient = client
            activeProfile = profile
            let context = modelContainer.mainContext
            let records = try context.fetch(FetchDescriptor<ServerProfileRecord>())
            records.forEach { $0.isActive = $0.id == profile.id.description }
            try context.save()
            profiles = profiles.map { value in
                var copy = value
                copy.isActive = value.id == profile.id
                return copy
            }
            startupError = nil
            await progress.retryAll(client: client)
        } catch {
            startupError = error.localizedDescription
        }
    }

    func remove(_ profile: KomgaServerProfile) async throws {
        let context = modelContainer.mainContext
        let id = profile.id.description
        let descriptor = FetchDescriptor<ServerProfileRecord>(predicate: #Predicate { $0.id == id })
        try context.fetch(descriptor).forEach(context.delete)
        try context.save()
        try await credentials.delete(kind: .komgaAPIKey, account: id)
        defaults.removeObject(forKey: defaultLibraryKey(serverID: id))
        defaults.removeObject(forKey: cachedLibrariesKey(serverID: id))
        loadProfiles()
    }

    func defaultLibraryID(for serverID: ServerID) -> String? {
        let value = defaults.string(forKey: defaultLibraryKey(serverID: serverID.description))
        return value?.isEmpty == false ? value : nil
    }

    func setDefaultLibraryID(_ libraryID: String?, for serverID: ServerID) {
        let key = defaultLibraryKey(serverID: serverID.description)
        if let libraryID, !libraryID.isEmpty {
            defaults.set(libraryID, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    func cachedLibraries(for serverID: ServerID) -> [Library] {
        guard let data = defaults.data(forKey: cachedLibrariesKey(serverID: serverID.description)) else { return [] }
        return (try? JSONDecoder().decode([Library].self, from: data)) ?? []
    }

    func cacheLibraries(_ libraries: [Library], for serverID: ServerID) {
        guard let data = try? JSONEncoder().encode(libraries) else { return }
        defaults.set(data, forKey: cachedLibrariesKey(serverID: serverID.description))
    }

    /// Removes only cached cover artwork. Downloads, catalog fallback data,
    /// bookmarks, history, and reading progress are intentionally preserved.
    func refreshPosterArtwork() async {
        await posters.removeAll()
        posterCacheRevision &+= 1
    }

    func readerPreferences() -> ReaderPreferences? {
        let localPreferences = defaults.data(forKey: readerPreferencesDataKey)
            .flatMap { try? JSONDecoder().decode(ReaderPreferences.self, from: $0) }
        let localModifiedAt = defaults.object(forKey: readerPreferencesModifiedAtKey) as? Date ?? .distantPast
        let recordID = "global"
        let descriptor = FetchDescriptor<PreferenceRecord>(
            predicate: #Predicate { $0.id == recordID },
            sortBy: [SortDescriptor(\.modifiedAt, order: .reverse)]
        )
        let cloudRecord = try? modelContainer.mainContext.fetch(descriptor).first
        let cloudPreferences = cloudRecord.flatMap { try? JSONDecoder().decode(ReaderPreferences.self, from: $0.encodedPreferences) }

        if let cloudRecord, let cloudPreferences, cloudRecord.modifiedAt > localModifiedAt {
            mirrorReaderPreferencesLocally(cloudPreferences, modifiedAt: cloudRecord.modifiedAt)
            return cloudPreferences
        }
        return localPreferences ?? cloudPreferences
    }

    func setReaderPreferences(_ preferences: ReaderPreferences) {
        let modifiedAt = Date.now
        mirrorReaderPreferencesLocally(preferences, modifiedAt: modifiedAt)
        guard let encoded = try? JSONEncoder().encode(preferences) else { return }

        let context = modelContainer.mainContext
        let recordID = "global"
        let descriptor = FetchDescriptor<PreferenceRecord>(predicate: #Predicate { $0.id == recordID })
        if let record = try? context.fetch(descriptor).first {
            record.encodedPreferences = encoded
            record.modifiedAt = modifiedAt
        } else {
            let record = PreferenceRecord(id: recordID, preferences: preferences)
            record.modifiedAt = modifiedAt
            context.insert(record)
        }
        try? context.save()
    }

    private func defaultLibraryKey(serverID: String) -> String {
        "defaultLibrary.\(serverID)"
    }

    private func cachedLibrariesKey(serverID: String) -> String {
        "cachedLibraries.\(serverID)"
    }

    private var readerPreferencesDataKey: String { "readerPreferences.global.data" }
    private var readerPreferencesModifiedAtKey: String { "readerPreferences.global.modifiedAt" }

    private func mirrorReaderPreferencesLocally(_ preferences: ReaderPreferences, modifiedAt: Date) {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        defaults.set(data, forKey: readerPreferencesDataKey)
        defaults.set(modifiedAt, forKey: readerPreferencesModifiedAtKey)
    }
}
