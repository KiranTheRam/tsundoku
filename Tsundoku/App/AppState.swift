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

    enum SetupSyncStatus: Equatable {
        case checking
        case waitingForCredentials
        case ready
    }

    private enum ActivationResult: Equatable {
        case connected
        case missingCredential
        case failed
    }

    let modelContainer: ModelContainer
    let credentials: CredentialStore
    let progress: ProgressCoordinator
    let downloads: DownloadManager
    let trackers: TrackerSyncEngine
    let posters: PosterCache

    private let defaults: UserDefaults
    @ObservationIgnored private var activationRequestID = UUID()
    @ObservationIgnored private var setupReconciliationTask: Task<Void, Never>?

    private(set) var profiles: [ServerProfile] = []
    private(set) var activeProfile: ServerProfile?
    private(set) var activeClient: ServerClient?
    private(set) var posterCacheRevision = 0
    private(set) var cloudSyncStatus: CloudSyncStatus = .checking
    private(set) var setupSyncStatus: SetupSyncStatus = .checking
    private(set) var pinnedSeriesKeys: [SeriesKey] = []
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
            Task { await trackers?.serverDidAcknowledge(checkpoint) }
        }
        refreshPinnedSeries()
        loadProfiles(activateClient: false)
        if !Self.isRunningUnitTests {
            beginSetupReconciliation()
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

    func loadProfiles(activateClient: Bool = true) {
        do {
            let records = try modelContainer.mainContext.fetch(FetchDescriptor<ServerProfileRecord>(sortBy: [SortDescriptor(\.modifiedAt, order: .reverse)]))
            profiles = records.compactMap(\.value)
            activeProfile = profiles.first(where: \.isActive) ?? profiles.first
            if let activeProfile {
                if activateClient, activeClient?.profile != activeProfile {
                    Task { await activate(activeProfile) }
                }
            } else {
                activationRequestID = UUID()
                activeClient = nil
            }
        } catch {
            startupError = error.localizedDescription
        }
    }

    func addServer(
        kind: ServerKind = .komga,
        name: String,
        urlInput: String,
        apiKey: String?,
        email: String?,
        password: String?
    ) async throws {
        let resolvedKey: String
        var profile: ServerProfile
        switch kind {
        case .komga:
            let baseURL = try KomgaURLValidator.validate(urlInput)
            let provisional = ServerProfile(
                id: ServerID(),
                name: name.isEmpty ? (baseURL.host ?? "Komga") : name,
                baseURL: baseURL,
                userID: "",
                username: email ?? "",
                isActive: true,
                kind: .komga
            )
            let user: KomgaUserDTO
            if let apiKey, !apiKey.isEmpty {
                let client = KomgaClient(profile: provisional, apiKey: apiKey)
                user = try await client.currentUser()
                resolvedKey = apiKey
            } else {
                guard let email, let password, !email.isEmpty, !password.isEmpty else {
                    throw KomgaClientError.unauthorized
                }
                (user, resolvedKey) = try await KomgaClient.createAPIKey(
                    baseURL: baseURL,
                    email: email,
                    password: password,
                    deviceName: UIDevice.current.name
                )
            }
            profile = provisional
            profile.userID = user.id
            profile.username = user.email

        case .kavita:
            let parsed = try KavitaURLParser.parse(urlInput)
            let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                ?? parsed.pastedAuthKey
            guard let key else { throw KavitaClientError.unauthorized }
            let provisional = ServerProfile(
                id: ServerID(),
                name: name.isEmpty ? (parsed.baseURL.host ?? "Kavita") : name,
                baseURL: parsed.baseURL,
                userID: "",
                username: "",
                isActive: true,
                kind: .kavita
            )
            let client = KavitaClient(
                profile: provisional,
                authKey: key,
                deviceID: installationDeviceID,
                userAgent: userAgent
            )
            let connection = try await client.validateConnection()
            profile = provisional
            profile.userID = String(connection.user.id)
            profile.username = connection.user.username ?? connection.user.email ?? "Kavita user"
            resolvedKey = key
        }

        try await credentials.save(resolvedKey, kind: credentialKind(for: profile.kind), account: profile.id.description)
        let context = modelContainer.mainContext
        do {
            let existing = try context.fetch(FetchDescriptor<ServerProfileRecord>())
            existing.forEach { $0.isActive = false }
            context.insert(ServerProfileRecord(profile: profile))
            try context.save()
        } catch {
            context.rollback()
            try? await credentials.delete(kind: credentialKind(for: profile.kind), account: profile.id.description)
            throw error
        }
        // Refresh the observable profile list, then perform exactly one
        // connection validation through the awaited activation below.
        let records = try context.fetch(FetchDescriptor<ServerProfileRecord>(sortBy: [SortDescriptor(\.modifiedAt, order: .reverse)]))
        profiles = records.compactMap(\.value)
        activeProfile = profiles.first(where: { $0.id == profile.id }) ?? profile
        await activate(profile)
    }

    func activate(_ profile: ServerProfile) async {
        if await activate(profile, missingCredentialIsTransient: false) == .connected {
            setupSyncStatus = .ready
        }
    }

    private func activate(_ profile: ServerProfile, missingCredentialIsTransient: Bool) async -> ActivationResult {
        let requestID = UUID()
        activationRequestID = requestID
        activeClient = nil
        do {
            guard let key = try await credentials.value(kind: credentialKind(for: profile.kind), account: profile.id.description) else {
                if missingCredentialIsTransient {
                    setupSyncStatus = .waitingForCredentials
                    startupError = nil
                } else {
                    startupError = "The credential for \(profile.name) is missing. iCloud Keychain may still be syncing; try again shortly."
                }
                return .missingCredential
            }
            let client: ServerClient
            switch profile.kind {
            case .komga:
                let komga = KomgaClient(profile: profile, apiKey: key)
                _ = try await komga.currentUser()
                client = ServerClient(komga: komga, profile: profile)
            case .kavita:
                let kavita = KavitaClient(
                    profile: profile,
                    authKey: key,
                    deviceID: installationDeviceID,
                    userAgent: userAgent
                )
                _ = try await kavita.validateConnection()
                client = ServerClient(kavita: kavita, profile: profile)
            }
            guard activationRequestID == requestID else { return .failed }
            activeClient = client
            activeProfile = profile
            downloads.register(client)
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
            await progress.retryPending(client: client)
            return .connected
        } catch {
            if activationRequestID == requestID {
                startupError = error.localizedDescription
            }
            return .failed
        }
    }

    /// Refetches CloudKit-backed setup and retries iCloud Keychain credentials.
    /// CloudKit and Keychain are independent services and can finish importing
    /// in either order on a newly installed device.
    func beginSetupReconciliation() {
        guard !Self.isRunningUnitTests else { return }
        setupReconciliationTask?.cancel()
        setupReconciliationTask = Task { [weak self] in
            await self?.reconcileSyncedSetup()
        }
    }

    func pauseSetupReconciliation() {
        setupReconciliationTask?.cancel()
        setupReconciliationTask = nil
    }

    private func reconcileSyncedSetup() async {
        setupSyncStatus = .checking
        await refreshCloudSyncStatus()
        let delays: [Duration] = [.zero, .seconds(2), .seconds(5), .seconds(10), .seconds(20), .seconds(30)]
        var attempt = 0
        var missingCredentialAttempts = 0
        while !Task.isCancelled {
            let delay = delays[min(attempt, delays.count - 1)]
            if delay != .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }

            loadProfiles(activateClient: false)
            refreshPinnedSeries()
            trackers.refreshConfiguration()
            await trackers.refreshConnections()

            guard let profile = activeProfile else {
                // Keep checking briefly because an empty local store can precede
                // the first CloudKit import on a newly installed device.
                if attempt >= 2 { setupSyncStatus = .ready }
                attempt += 1
                continue
            }
            if activeClient?.profile == profile {
                setupSyncStatus = .ready
                missingCredentialAttempts = 0
            } else {
                switch await activate(profile, missingCredentialIsTransient: true) {
                case .connected:
                    setupSyncStatus = .ready
                    missingCredentialAttempts = 0
                case .missingCredential:
                    missingCredentialAttempts += 1
                    if missingCredentialAttempts >= delays.count {
                        startupError = "Your server setup arrived from iCloud, but its credential has not arrived from iCloud Keychain yet. Keep Tsundoku open and try again shortly."
                    }
                case .failed:
                    // The setup itself is present. Keep the connection error and
                    // retry without misreporting it as a Keychain sync problem.
                    setupSyncStatus = .ready
                }
            }
            attempt += 1
        }
    }

    func remove(_ profile: ServerProfile) async throws {
        let context = modelContainer.mainContext
        let id = profile.id.description
        let descriptor = FetchDescriptor<ServerProfileRecord>(predicate: #Predicate { $0.id == id })
        try context.fetch(descriptor).forEach(context.delete)
        try context.save()
        try await credentials.delete(kind: credentialKind(for: profile.kind), account: id)
        defaults.removeObject(forKey: defaultLibraryKey(serverID: id))
        defaults.removeObject(forKey: cachedLibrariesKey(serverID: id))
        if activeProfile?.id == profile.id {
            activationRequestID = UUID()
            activeClient = nil
            activeProfile = nil
        }
        let remainingPins = pinnedSeriesKeys.filter { $0.serverID != profile.id }
        if remainingPins != pinnedSeriesKeys { persistPinnedSeries(remainingPins) }
        loadProfiles()
    }

    /// Clears device-only data while retaining CloudKit setup and synchronizable
    /// Keychain credentials so the configuration can restore automatically.
    func resetThisDevice() async throws {
        pauseSetupReconciliation()
        activationRequestID = UUID()
        activeClient = nil
        progress.prepareForDeviceReset()
        await downloads.prepareForDeviceReset()

        let context = modelContainer.mainContext
        try DeviceResetPolicy.deleteLocalRecords(in: context)
        try context.save()

        let storedDefaults = Bundle.main.bundleIdentifier
            .flatMap { defaults.persistentDomain(forName: $0) }
            ?? defaults.dictionaryRepresentation()
        for key in storedDefaults.keys { defaults.removeObject(forKey: key) }
        try DownloadPaths.removeAll()
        let pageCache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "PageCache", directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: pageCache.path) {
            try FileManager.default.removeItem(at: pageCache)
        }
        URLCache.shared.removeAllCachedResponses()
        await posters.removeAll()
        posterCacheRevision &+= 1
        pinnedSeriesKeys = []
        startupError = nil
        setupSyncStatus = .checking
        loadProfiles(activateClient: false)
        beginSetupReconciliation()
    }

    /// Removes shared server/tracker setup from CloudKit and synchronizable
    /// Keychain, then performs the same device-local reset.
    func eraseSyncedSetupEverywhere() async throws {
        pauseSetupReconciliation()
        let context = modelContainer.mainContext
        let serverRecords = try context.fetch(FetchDescriptor<ServerProfileRecord>())
        let serverProfiles = serverRecords.compactMap(\.value)
        serverRecords.forEach(context.delete)
        try context.fetch(FetchDescriptor<TrackerLinkRecord>()).forEach(context.delete)
        try trackers.eraseSyncedConfiguration()
        try context.save()

        for profile in serverProfiles {
            try? await credentials.delete(kind: credentialKind(for: profile.kind), account: profile.id.description)
        }
        for service in TrackerService.allCases { await trackers.disconnect(service) }
        try await resetThisDevice()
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
        let descriptor = FetchDescriptor<PreferenceRecord>(
            predicate: #Predicate { $0.id == recordID },
            sortBy: [SortDescriptor(\.modifiedAt, order: .reverse)]
        )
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

    func epubReaderPreferences() -> EPUBReaderPreferences {
        defaults.data(forKey: epubReaderPreferencesKey)
            .flatMap { try? JSONDecoder().decode(EPUBReaderPreferences.self, from: $0) }
            ?? EPUBReaderPreferences()
    }

    func setEPUBReaderPreferences(_ preferences: EPUBReaderPreferences) {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        defaults.set(data, forKey: epubReaderPreferencesKey)
    }

    func isPinned(_ series: Series) -> Bool {
        pinnedSeriesKeys.contains(series.key)
    }

    func setPinned(_ pinned: Bool, series: Series) {
        refreshPinnedSeries()
        let values: [SeriesKey]
        if pinned {
            guard !pinnedSeriesKeys.contains(series.key) else { return }
            values = pinnedSeriesKeys + [series.key]
        } else {
            guard pinnedSeriesKeys.contains(series.key) else { return }
            values = pinnedSeriesKeys.filter { $0 != series.key }
        }
        persistPinnedSeries(values)
    }

    /// Reconciles the fast local mirror with the CloudKit-backed preference
    /// record. The most recently modified copy wins, matching reader settings.
    func refreshPinnedSeries() {
        let localValue = defaults.data(forKey: pinnedSeriesDataKey)
            .flatMap { try? JSONDecoder().decode(PinnedSeriesPreferences.self, from: $0) }
        let localModifiedAt = defaults.object(forKey: pinnedSeriesModifiedAtKey) as? Date ?? .distantPast
        let recordID = pinnedSeriesRecordID
        let descriptor = FetchDescriptor<PreferenceRecord>(
            predicate: #Predicate { $0.id == recordID },
            sortBy: [SortDescriptor(\.modifiedAt, order: .reverse)]
        )
        let cloudRecord = try? modelContainer.mainContext.fetch(descriptor).first
        let cloudValue = cloudRecord.flatMap {
            try? JSONDecoder().decode(PinnedSeriesPreferences.self, from: $0.encodedPreferences)
        }

        if let cloudRecord, let cloudValue, cloudRecord.modifiedAt > localModifiedAt {
            pinnedSeriesKeys = cloudValue.keys
            mirrorPinnedSeriesLocally(cloudValue, modifiedAt: cloudRecord.modifiedAt)
        } else {
            pinnedSeriesKeys = localValue?.keys ?? cloudValue?.keys ?? []
        }
    }

    private func defaultLibraryKey(serverID: String) -> String {
        "defaultLibrary.\(serverID)"
    }

    private func cachedLibrariesKey(serverID: String) -> String {
        "cachedLibraries.\(serverID)"
    }

    private var readerPreferencesDataKey: String { "readerPreferences.global.data" }
    private var readerPreferencesModifiedAtKey: String { "readerPreferences.global.modifiedAt" }
    private var epubReaderPreferencesKey: String { "epubReaderPreferences.global.data" }
    private var pinnedSeriesRecordID: String { "pinnedSeries.global.v1" }
    private var pinnedSeriesDataKey: String { "pinnedSeries.global.data" }
    private var pinnedSeriesModifiedAtKey: String { "pinnedSeries.global.modifiedAt" }

    private var installationDeviceID: String {
        let key = "tsundoku.installationDeviceID"
        if let value = defaults.string(forKey: key), UUID(uuidString: value) != nil { return value }
        let value = UUID().uuidString
        defaults.set(value, forKey: key)
        return value
    }

    private var userAgent: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        return "Tsundoku-iOS/\(version)"
    }

    private func credentialKind(for serverKind: ServerKind) -> CredentialStore.Kind {
        serverKind == .komga ? .komgaAPIKey : .kavitaAuthKey
    }

    private func mirrorReaderPreferencesLocally(_ preferences: ReaderPreferences, modifiedAt: Date) {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        defaults.set(data, forKey: readerPreferencesDataKey)
        defaults.set(modifiedAt, forKey: readerPreferencesModifiedAtKey)
    }

    private func persistPinnedSeries(_ keys: [SeriesKey]) {
        let uniqueKeys = keys.reduce(into: [SeriesKey]()) { result, key in
            if !result.contains(key) { result.append(key) }
        }
        let preferences = PinnedSeriesPreferences(keys: uniqueKeys)
        guard let encoded = try? JSONEncoder().encode(preferences) else { return }
        let modifiedAt = Date.now
        pinnedSeriesKeys = uniqueKeys
        mirrorPinnedSeriesLocally(preferences, modifiedAt: modifiedAt)

        let context = modelContainer.mainContext
        let recordID = pinnedSeriesRecordID
        let descriptor = FetchDescriptor<PreferenceRecord>(
            predicate: #Predicate { $0.id == recordID },
            sortBy: [SortDescriptor(\.modifiedAt, order: .reverse)]
        )
        if let record = try? context.fetch(descriptor).first {
            record.encodedPreferences = encoded
            record.modifiedAt = modifiedAt
        } else {
            let record = PreferenceRecord(id: recordID, encodedValue: encoded)
            record.modifiedAt = modifiedAt
            context.insert(record)
        }
        try? context.save()
    }

    private func mirrorPinnedSeriesLocally(_ preferences: PinnedSeriesPreferences, modifiedAt: Date) {
        guard let encoded = try? JSONEncoder().encode(preferences) else { return }
        defaults.set(encoded, forKey: pinnedSeriesDataKey)
        defaults.set(modifiedAt, forKey: pinnedSeriesModifiedAtKey)
    }
}

enum DeviceResetPolicy {
    @MainActor
    static func deleteLocalRecords(in context: ModelContext) throws {
        try context.fetch(FetchDescriptor<CachedSeriesRecord>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<CachedBookRecord>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<PendingProgressRecord>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<DownloadRecord>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<TrackerMutationRecord>()).forEach(context.delete)
    }
}

private struct PinnedSeriesPreferences: Codable {
    let keys: [SeriesKey]
}
