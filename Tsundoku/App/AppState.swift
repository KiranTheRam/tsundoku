import CloudKit
import Foundation
import Observation
import SwiftData
import UIKit
import WidgetKit

enum StartupConnectionErrorPolicy {
    static let requiredConsecutiveFailures = 3

    static func message(failureCount: Int, latestError: String) -> String? {
        failureCount >= requiredConsecutiveFailures ? latestError : nil
    }
}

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
        case noSetupFound
    }

    private enum ActivationResult: Equatable {
        case connected
        case missingCredential
        case superseded
        case failed(String)
    }

    let modelContainer: ModelContainer
    let credentials: CredentialStore
    let progress: ProgressCoordinator
    let downloads: DownloadManager
    let trackers: TrackerSyncEngine
    let posters: PosterCache

    private let defaults: UserDefaults
    let readerSettingsCloud: (any ReaderSettingsCloudStoring)?
    @ObservationIgnored private var activationRequestID = UUID()
    @ObservationIgnored private var setupReconciliationTask: Task<Void, Never>?
    @ObservationIgnored private var appAppearanceMirrorTask: Task<Void, Never>?
    @ObservationIgnored private var readerSettingsSyncTask: Task<Void, Never>?
    @ObservationIgnored private var homeStateMirrorTask: Task<Void, Never>?
    @ObservationIgnored private var homeStateMirrorReplacesActivities = false
    @ObservationIgnored var readingStatisticsMirrorTask: Task<Void, Never>?
    @ObservationIgnored var systemSnapshotRefreshTask: Task<Void, Never>?
    @ObservationIgnored var systemSearchIndexTask: Task<Void, Never>?
    @ObservationIgnored var systemSnapshotNeedsReindex = false
    @ObservationIgnored var systemSeriesSummaries: [SystemSeriesSummary] = []
    @ObservationIgnored var hasLoadedSystemSeriesSummaries = false
    /// Home's Continue Reading rail as the widgets show it; nil until Home
    /// first publishes it (loaded lazily from the app group).
    @ObservationIgnored var widgetContinueReading: WidgetContinueReadingRail?
    @ObservationIgnored var hasLoadedWidgetContinueReading = false
    @ObservationIgnored var widgetContinueReadingTask: Task<Void, Never>?

    private(set) var retiredServerIDs: Set<String> = []
    private(set) var profiles: [ServerProfile] = []
    private(set) var activeProfile: ServerProfile?
    private(set) var activeClient: ServerClient?
    private var catalogSelection: Set<ServerID>?
    private var catalogClientsByID: [ServerID: ServerClient] = [:]
    @ObservationIgnored private var catalogConnectionTask: Task<Void, Never>?
    private static let catalogSelectionSyncKey = "catalog.selectedServers.iCloudEnabled"
    private static let catalogSelectionModifiedAtKey = "catalog.selectedServers.modifiedAt"
    private static let catalogSelectionKey = "catalog.selectedServers.v1"
    private static let defaultCatalogServerKey = "catalog.defaultServer"

    var catalogProfiles: [ServerProfile] {
        let selected = profiles.filter { catalogSelection?.contains($0.id) == true }
        if !selected.isEmpty {
            return selected.sorted {
                let comparison = $0.name.localizedStandardCompare($1.name)
                return comparison == .orderedSame ? $0.id.description < $1.id.description : comparison == .orderedAscending
            }
        }
        return activeProfile.map { [$0] } ?? []
    }

    var catalogServerIDs: Set<String> {
        Set(catalogProfiles.map { $0.id.description })
    }

    var catalogClients: [ServerClient] {
        catalogProfiles.compactMap { client(for: $0.id) }
    }

    var catalogSelectionID: String {
        catalogProfiles.map { $0.id.description }.joined(separator: ",")
    }

    var catalogConnectionID: String {
        catalogSelectionID + ":" + catalogClients.map { $0.profile.id.description }.joined(separator: ",")
    }

    func setCatalogServer(_ id: ServerID, included: Bool) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        var selected = Set(catalogProfiles.map(\.id))
        if included { selected.insert(id) }
        else { selected.remove(id) }
        guard !selected.isEmpty, selected != Set(catalogProfiles.map(\.id)) else { return }
        let knownIDs = Set(profiles.map(\.id))
        setCatalogSelection(selected.union((catalogSelection ?? []).subtracting(knownIDs)))
    }

    func setCatalogSelectionSync(_ enabled: Bool) {
        guard syncsCatalogSelection != enabled else { return }
        syncsCatalogSelection = enabled
        defaults.set(enabled, forKey: Self.catalogSelectionSyncKey)
        refreshCatalogSelection()
    }

    private func setCatalogSelection(_ selected: Set<ServerID>) {
        applyCatalogSelection(selected, modifiedAt: .now)
        refreshCatalogSelection()
    }

    private func applyCatalogSelection(_ selected: Set<ServerID>, modifiedAt: Date) {
        if catalogSelection != selected {
            catalogSelection = selected
            scheduleCatalogConnections()
        }
        defaults.set(selected.map(\.description).sorted(), forKey: Self.catalogSelectionKey)
        defaults.set(modifiedAt, forKey: Self.catalogSelectionModifiedAtKey)
    }

    func refreshCatalogSelection() {
        guard syncsCatalogSelection else { return }
        let modifiedAt = defaults.object(forKey: Self.catalogSelectionModifiedAtKey) as? Date
            ?? Date(timeIntervalSince1970: 0)
        let local = catalogSelection?.sorted { $0.description < $1.description }
        if let (selection, date) = reconcilePreference(Self.catalogSelectionKey, local: local, modifiedAt: modifiedAt) {
            applyCatalogSelection(Set(selection), modifiedAt: date)
        }
    }

    private func scheduleCatalogConnections() {
        catalogConnectionTask?.cancel()
        let profiles = catalogProfiles
        let ids = Set(profiles.map(\.id))
        let retained = catalogClientsByID.filter { id, client in
            profiles.contains { $0.id == id && $0.baseURL == client.profile.baseURL && $0.userID == client.profile.userID }
        }
        // Avoid invalidating every connected card on an unchanged sync.
        if retained.count != catalogClientsByID.count { catalogClientsByID = retained }
        let missing = ids.subtracting(catalogClientsByID.keys).subtracting(activeClient.map { [$0.profile.id] } ?? [])
        guard !missing.isEmpty else { return }
        catalogConnectionTask = Task { [weak self] in
            guard let self else { return }
            for id in missing {
                guard !Task.isCancelled else { return }
                guard let client = await self.downloadClient(serverID: id.description),
                      !Task.isCancelled, self.catalogServerIDs.contains(id.description) else { continue }
                self.catalogClientsByID[id] = client
                self.downloads.register(client)
                self.progress.resumeAfterBackground(client: client)
            }
        }
    }
    private(set) var posterCacheRevision = 0
    private(set) var posterRefreshRevision = 0

    func refreshVisiblePosters() { posterRefreshRevision &+= 1 }
    private(set) var cloudSyncStatus: CloudSyncStatus = .checking
    private(set) var setupSyncStatus: SetupSyncStatus = .checking
    private(set) var pinnedSeriesKeys: [SeriesKey] = []
    private(set) var appAppearanceSettings = AppAppearanceSettings() {
        didSet {
            guard appAppearanceSettings != oldValue else { return }
            publishWidgetAppearance()
        }
    }
    private(set) var syncsCatalogSelection = true
    private(set) var syncsAppAppearance = true
    private(set) var syncsReaderSettings = false
    private(set) var syncsHomeLayout = true
    /// When this device last finished exchanging data with iCloud (Sync Now
    /// or the automatic foreground check). Device-local.
    private(set) var lastCloudSyncAt: Date?
    /// Increases when reader settings arrive from another device, so an open
    /// reader can adopt them.
    private(set) var readerSettingsRevision = 0
    private(set) var readerSettingsLastSentAt: Date?
    private(set) var readerSettingsLastReceivedAt: Date?
    private var readerSettings: [String: PreferenceValue] = [:]
    private var epubReaderSettings = EPUBReaderSettings()
    private(set) var continueReadingActivities: [HomeSeriesActivity] = []
    private(set) var recentBookActivities: [HomeBookActivity] = []
    private(set) var presentedReader: ReaderPresentation?
    private(set) var readerDismissalRevision = 0
    private(set) var wantToReadRevision = 0
    private var libraryPreferenceRevision = 0
    private(set) var libraryCacheRevision = 0
    /// The library filters chosen on Library and Downloads in this session,
    /// so they survive the screens being rebuilt. Not persisted: each launch
    /// opens on the Settings defaults.
    @ObservationIgnored var sessionCatalogFilters: [CatalogFilterScreen: CatalogLibraryFilter] = [:]
    var readingStatisticsBuckets: [ReadingStatisticsBucket] = []
    var readingGoal = ReadingGoal(pagesPerDay: 0)
    @ObservationIgnored var readingTimeMeter = ReadingTimeMeter()
    /// Injectable save boundary for statistics persistence and failure tests.
    @ObservationIgnored var saveReadingStatisticsContext: (ModelContext) throws -> Void = { context in
        #if DEBUG
        // UI checks exercise a real failed-save path without filling the disk.
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-sampleReadingStatistics"), arguments.contains("-failReadingStatisticsSaves") {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        #endif
        try context.save()
    }
    var startupError: String?
    var isPresentingConnection = false

    init(
        modelContainer: ModelContainer,
        credentials: CredentialStore = CredentialStore(),
        trackerCredentials: (any TrackerCredentialStoring)? = nil,
        defaults: UserDefaults = .standard,
        readerSettingsCloud: (any ReaderSettingsCloudStoring)? = nil
    ) {
        self.modelContainer = modelContainer
        self.credentials = credentials
        self.defaults = defaults
        self.readerSettingsCloud = readerSettingsCloud ?? (Self.isRunningUnitTests ? nil : NSUbiquitousKeyValueStore.default)
        syncsCatalogSelection = defaults.object(forKey: Self.catalogSelectionSyncKey) as? Bool ?? true
        syncsAppAppearance = defaults.object(forKey: Self.appAppearanceSyncKey) as? Bool ?? true
        syncsHomeLayout = defaults.object(forKey: Self.homeLayoutSyncKey) as? Bool ?? true
        lastCloudSyncAt = defaults.object(forKey: Self.lastCloudSyncKey) as? Date
        catalogSelection = defaults.stringArray(forKey: Self.catalogSelectionKey)
            .map { Set($0.compactMap(ServerID.init(string:))) }
        posters = PosterCache()
        let resolvedTrackerCredentials: any TrackerCredentialStoring
        if let trackerCredentials {
            resolvedTrackerCredentials = trackerCredentials
        } else if Self.isRunningUnitTests {
            resolvedTrackerCredentials = InMemoryTrackerCredentialStore()
        } else {
            resolvedTrackerCredentials = credentials
        }
        trackers = TrackerSyncEngine(
            modelContainer: modelContainer,
            credentials: resolvedTrackerCredentials,
            defaults: defaults,
            performsStartupTasks: !Self.isRunningUnitTests,
            resolutionBackground: Self.isRunningUnitTests ? nil : TrackerResolutionBackground.shared
        )
        progress = ProgressCoordinator(modelContainer: modelContainer)
        downloads = DownloadManager(modelContainer: modelContainer, defaults: defaults)
        downloads.setClientLoader { [weak self] serverID in
            await self?.downloadClient(serverID: serverID)
        }
        // Reader presentation is session-only. Progress has its own store.
        defaults.removeObject(forKey: "readerPresentation.active.v1")
        trackers.setSnapshotLoader { [weak self] serverID, seriesID in
            guard let serverID = ServerID(string: serverID),
                  let client = self?.client(for: serverID) else { return nil }
            let details = try await client.seriesDetails(id: seriesID)
            return TrackerSeriesSnapshot.live(series: details.series, books: details.books)
        }
        trackers.setPostConnectHandler { [weak self] service in
            await self?.scanTrackerLibrary(service: service)
        }
        progress.onAcknowledged = { [weak self, weak trackers] checkpoint in
            if checkpoint.completed {
                self?.clearCompletedReadingProgress(for: checkpoint.book)
            }
            // Tracker work is downstream and best-effort. It must never delay
            // provider acknowledgement, reader exit, or a sync toast.
            Task { await trackers?.serverDidAcknowledge(checkpoint) }
        }
        refreshPinnedSeries()
        refreshAppAppearanceSettings()
        restoreReaderSettings()
        refreshCatalogSelection()
        refreshContinueReadingActivities()
        refreshReadingStatisticsBuckets()
        loadProfiles(activateClient: false)
        if !Self.isRunningUnitTests {
            scheduleSystemIntegrationSnapshot(reindexSeries: true, delay: .zero)
            beginSetupReconciliation()
        }
    }

    func presentReader(
        book: Book,
        seriesTitle: String,
        seriesReadingDirection: String,
        seriesTags: [String],
        opensDownloadedPackage: Bool = false
    ) {
        presentedReader = ReaderPresentation(
            book: book,
            seriesTitle: seriesTitle,
            seriesReadingDirection: seriesReadingDirection,
            seriesTags: seriesTags,
            opensDownloadedPackage: opensDownloadedPackage
        )
    }

    func dismissReader() {
        guard presentedReader != nil else { return }
        presentedReader = nil
        readerDismissalRevision &+= 1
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

    static var isRunningUnitTests: Bool {
        NSClassFromString("XCTestCase") != nil ||
            Bundle.allBundles.contains { $0.bundlePath.hasSuffix(".xctest") }
    }

    func loadProfiles(activateClient: Bool = true) {
        do {
            let records = try modelContainer.mainContext.fetch(FetchDescriptor<ServerProfileRecord>(sortBy: [SortDescriptor(\.modifiedAt, order: .reverse)]))
            let retiredIDs = Set(records.filter { $0.providerRaw != ServerKind.kavita.rawValue }.map(\.id))
            if retiredServerIDs != retiredIDs {
                retiredServerIDs = retiredIDs
                downloads.setRetiredServerIDs(retiredIDs)
                scheduleSystemIntegrationSnapshot(reindexSeries: true)
            }
            let loaded = records.compactMap(\.value).filter { $0.kind == .kavita }
            if profiles != loaded { profiles = loaded }
            let active = loaded.first(where: \.isActive) ?? loaded.first
            if activeProfile != active { activeProfile = active }
            if catalogSelection != nil { scheduleCatalogConnections() }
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

    /// Resolves the connection that owns a series or book. Remote Kavita IDs
    /// can repeat across servers, including while a navigation stack is open.
    func client(for serverID: ServerID) -> ServerClient? {
        if activeClient?.profile.id == serverID { return activeClient }
        return catalogClientsByID[serverID]
    }

    /// Background queues can span saved servers without changing the selected
    /// account or starting catalog/tracker work during URLSession restoration.
    private func downloadClient(serverID: String) async -> ServerClient? {
        guard let profile = profiles.first(where: { $0.id.description == serverID }) else { return nil }
        if let client = client(for: profile.id) { return client }
        guard let key = try? await credentials.value(kind: .kavitaAuthKey, account: serverID) else { return nil }
        return ServerClient(kavita: KavitaClient(profile: profile, authKey: key,
            deviceID: installationDeviceID, userAgent: userAgent), profile: profile)
    }

    private func reconcileServerSetupMirror() async {
        do {
            let localRecords = try modelContainer.mainContext.fetch(
                FetchDescriptor<ServerProfileRecord>(sortBy: [SortDescriptor(\.modifiedAt, order: .reverse)])
            )
            let localProfiles = ServerSetupMirror.profiles(from: localRecords)
            guard let encoded = try await credentials.value(kind: .serverSetup, account: "default") else {
                // Absence means this installation predates the mirror. Only a
                // device that actually has setup may seed it; an empty device
                // must wait instead of overwriting another device with [].
                guard !localProfiles.isEmpty else { return }
                try await saveServerSetupMirror(localProfiles, force: true)
                return
            }
            guard let data = encoded.data(using: .utf8),
                  var snapshot = try? JSONDecoder().decode(ServerSetupSnapshot.self, from: data) else {
                return
            }

            // During the build-29 migration window, a newer CloudKit record may
            // have been created by an older app that cannot update this mirror.
            // Merge only records newer than the snapshot; otherwise the mirror
            // is authoritative, including an explicit empty deletion snapshot.
            let newerLocalRecords = localRecords.filter { $0.modifiedAt > snapshot.modifiedAt }
            if !newerLocalRecords.isEmpty {
                var merged: [ServerID: ServerProfile] = [:]
                for profile in snapshot.profiles { merged[profile.id] = profile }
                for record in newerLocalRecords {
                    if let profile = record.value { merged[profile.id] = profile }
                }
                snapshot = ServerSetupSnapshot(
                    profiles: Array(merged.values),
                    modifiedAt: newerLocalRecords.map(\.modifiedAt).max() ?? .now
                )
                try await saveServerSetupMirror(snapshot.profiles, force: true, modifiedAt: snapshot.modifiedAt)
            }

            if try ServerSetupMirror.apply(snapshot, to: modelContainer.mainContext) {
                try modelContainer.mainContext.save()
            }
        } catch {
            // CloudKit remains the fallback. A transient Keychain failure must
            // never prevent an already configured local server from opening.
        }
    }

    private func saveServerSetupMirror(
        _ profiles: [ServerProfile]? = nil,
        force: Bool = false,
        modifiedAt: Date = .now
    ) async throws {
        let values: [ServerProfile]
        if let profiles {
            values = profiles
        } else {
            values = ServerSetupMirror.profiles(
                from: try modelContainer.mainContext.fetch(FetchDescriptor<ServerProfileRecord>())
            )
        }
        if !force,
           let existing = try await credentials.value(kind: .serverSetup, account: "default"),
           let data = existing.data(using: .utf8),
           let snapshot = try? JSONDecoder().decode(ServerSetupSnapshot.self, from: data),
           ServerSetupMirror.normalized(snapshot.profiles) == ServerSetupMirror.normalized(values) {
            return
        }
        let snapshot = ServerSetupSnapshot(profiles: values, modifiedAt: modifiedAt)
        let data = try JSONEncoder().encode(snapshot)
        guard let value = String(data: data, encoding: .utf8) else { return }
        try await credentials.save(value, kind: .serverSetup, account: "default")
    }

    enum ServerSignIn {
        case password(username: String, password: String)
        case authKey(String)
    }

    func addServer(name: String, urlInput: String, signIn: ServerSignIn) async throws {
        let parsed = try KavitaURLParser.parse(urlInput)
        let profile = ServerProfile(
            id: ServerID(),
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? parsed.baseURL.host ?? "Kavita",
            baseURL: parsed.baseURL,
            userID: "",
            username: "",
            isActive: true
        )

        switch signIn {
        case let .password(username, password):
            let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !username.isEmpty, !password.isEmpty else { throw KavitaPasswordSignInError.loginRejected }
            let provisioning = KavitaPasswordSignIn(baseURL: parsed.baseURL)
            let issued = try await provisioning.createKey(
                username: username, password: password, name: "Tsundoku \(profile.id.description.prefix(8))"
            )
            do {
                try await saveServer(profile, authKey: issued.value)
            } catch {
                // Only revoke the key issued for this setup, never a pasted key.
                try? await provisioning.revoke(issued)
                throw error
            }
        case .authKey(let input):
            let key = input.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? parsed.pastedAuthKey
            guard let key else { throw KavitaClientError.unauthorized }
            try await saveServer(profile, authKey: key)
        }
    }

    private func saveServer(_ provisional: ServerProfile, authKey key: String) async throws {
        let client = KavitaClient(
            profile: provisional,
            authKey: key,
            deviceID: installationDeviceID,
            userAgent: userAgent
        )
        let connection = try await client.validateConnection()
        var profile = provisional
        profile.userID = String(connection.user.id)
        profile.username = connection.user.username ?? connection.user.email ?? "Kavita user"
        try await credentials.save(key, kind: .kavitaAuthKey, account: profile.id.description)
        let context = modelContainer.mainContext
        do {
            let existing = try context.fetch(FetchDescriptor<ServerProfileRecord>())
            existing.filter { $0.providerRaw == ServerKind.kavita.rawValue }.forEach { $0.isActive = false }
            context.insert(ServerProfileRecord(profile: profile))
            try context.save()
        } catch {
            context.rollback()
            try? await credentials.delete(kind: .kavitaAuthKey, account: profile.id.description)
            throw error
        }
        do {
            try await saveServerSetupMirror()
        } catch {
            startupError = "The server was added on this device, but its cross-device setup copy could not be saved yet. Tsundoku will retry automatically."
        }
        let previouslySelected = Set(catalogProfiles.map(\.id))
        loadProfiles(activateClient: false)
        if !previouslySelected.isEmpty {
            setCatalogSelection((catalogSelection ?? previouslySelected).union([profile.id]))
        }
        await activate(profile)
    }

    func activate(_ profile: ServerProfile) async {
        if await activate(profile, missingCredentialIsTransient: false) == .connected {
            setupSyncStatus = .ready
        }
    }

    func renameServer(_ serverID: ServerID, to name: String) async throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let context = modelContainer.mainContext
        let id = serverID.description
        let descriptor = FetchDescriptor<ServerProfileRecord>(predicate: #Predicate { $0.id == id })
        let records = try context.fetch(descriptor).filter { $0.providerRaw == ServerKind.kavita.rawValue }
        guard records.contains(where: { $0.name != name }) else { return }
        do {
            let modifiedAt = Date.now
            for record in records {
                record.name = name
                record.modifiedAt = modifiedAt
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }

        loadProfiles(activateClient: false)
        if let client = activeClient, client.profile.id == serverID {
            activeClient = client.renamed(to: name)
        }
        if let client = catalogClientsByID[serverID] {
            catalogClientsByID[serverID] = client.renamed(to: name)
        }
        do {
            try await saveServerSetupMirror()
        } catch {
            startupError = "The server was renamed on this device, but its cross-device setup copy could not be saved yet. Tsundoku will retry automatically."
        }
    }

    /// Returns a client connected to `profile`, activating it when launch-time
    /// profile restoration has completed before credential validation. A
    /// concurrent setup reconciliation may supersede the first activation, so
    /// retry that coordination outcome instead of treating it as a connection
    /// failure for a system navigation request.
    func ensureActiveClient(for profile: ServerProfile) async -> ServerClient? {
        if let client = client(for: profile.id) { return client }

        for _ in 0..<2 {
            let result = await activate(profile, missingCredentialIsTransient: false)
            if let client = client(for: profile.id) {
                setupSyncStatus = .ready
                return client
            }
            guard result == .superseded else { return nil }
            await Task.yield()
        }
        return client(for: profile.id)
    }

    private func activate(_ profile: ServerProfile, missingCredentialIsTransient: Bool) async -> ActivationResult {
        guard profile.kind == .kavita else { return .failed("Only Kavita servers are supported.") }
        let requestID = UUID()
        activationRequestID = requestID
        activeClient = nil
        await trackers.activeServerDidChange(to: nil)
        do {
            guard let key = try await credentials.value(kind: .kavitaAuthKey, account: profile.id.description) else {
                if missingCredentialIsTransient {
                    setupSyncStatus = .waitingForCredentials
                    startupError = nil
                } else {
                    startupError = "The credential for \(profile.name) is missing. iCloud Keychain may still be syncing; try again shortly."
                }
                return .missingCredential
            }
            let kavita = KavitaClient(
                profile: profile,
                authKey: key,
                deviceID: installationDeviceID,
                userAgent: userAgent
            )
            _ = try await kavita.validateConnection()
            guard activationRequestID == requestID else { return .superseded }
            var profile = profile
            profile.name = profiles.first(where: { $0.id == profile.id })?.name ?? profile.name
            let client = ServerClient(kavita: kavita, profile: profile)
            activeClient = client
            activeProfile = profile
            await trackers.activeServerDidChange(to: profile.id.description)
            downloads.register(client)
            let context = modelContainer.mainContext
            let records = try context.fetch(FetchDescriptor<ServerProfileRecord>())
            records.filter { $0.providerRaw == ServerKind.kavita.rawValue }.forEach {
                let shouldBeActive = $0.id == profile.id.description
                if $0.isActive != shouldBeActive {
                    $0.isActive = shouldBeActive
                    $0.modifiedAt = .now
                }
            }
            try context.save()
            try? await saveServerSetupMirror()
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
                if !missingCredentialIsTransient {
                    startupError = error.localizedDescription
                }
            }
            return .failed(error.localizedDescription)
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

    private(set) var requestingCloudSync = false
    private(set) var cloudSyncMessage: String?

    func requestCloudSync() async {
        guard !requestingCloudSync else { return }
        requestingCloudSync = true
        cloudSyncMessage = nil
        defer { requestingCloudSync = false }
        await refreshCloudSyncStatus()
        guard cloudSyncStatus == .available else {
            cloudSyncMessage = "Check your iCloud account and try again."
            return
        }
        do {
            try modelContainer.mainContext.save()
            _ = readerSettingsCloud?.synchronize()
            let statisticsReady = await reconcileICloudData(manual: true)
            try modelContainer.mainContext.save()
            if readerSettingsCloud?.synchronize() != true {
                cloudSyncMessage = "iCloud key-value storage is unavailable. Try again later."
            } else if !statisticsReady {
                cloudSyncMessage = "Couldn’t update the reading statistics backup. Check iCloud Keychain and try again."
            } else {
                recordCloudSync()
                cloudSyncMessage = "Synced. Changes from your other devices can take a few minutes to arrive, even after you leave this page."
            }
        } catch {
            cloudSyncMessage = "Couldn’t save changes on this device. Try again."
        }
    }

    /// Shared with the foreground poll. Manual sync never retries provider mutations.
    private func reconcileICloudData(manual: Bool) async -> Bool {
        await reconcileAppAppearanceMirror()
        await reconcileServerSetupMirror()
        refreshCatalogSelection()
        loadProfiles(activateClient: false)
        if activeProfile == nil {
            // A clean installation is a valid completed result, not an
            // indefinitely loading state. Keep the reconciliation task
            // polling below so a delayed CloudKit or Keychain import can
            // still be adopted automatically.
            setupSyncStatus = .noSetupFound
        }
        await reconcileHomeStateMirror()
        refreshHomeLayout()
        let statisticsReady = await reconcileReadingStatisticsMirror(force: manual)
        refreshPinnedSeries()
        refreshReaderSettings()
        trackers.refreshConfiguration()
        await trackers.reconcileKeychainConfiguration()
        await trackers.reconcileKeychainLinks()
        return statisticsReady
    }

    private func reconcileSyncedSetup() async {
        setupSyncStatus = .checking
        await refreshCloudSyncStatus()
        let delays: [Duration] = [.zero, .seconds(2), .seconds(5), .seconds(10), .seconds(20), .seconds(30)]
        var attempt = 0
        var missingCredentialAttempts = 0
        var connectionFailureAttempts = 0
        while !Task.isCancelled {
            let delay = delays[min(attempt, delays.count - 1)]
            if delay != .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }

            if await reconcileICloudData(manual: false), cloudSyncStatus == .available { recordCloudSync() }
            await trackers.refreshConnections(force: false)
            await trackers.retryPending()

            guard let profile = activeProfile else {
                // Keep checking because an empty local store can precede the
                // first CloudKit or Keychain import on a newly installed device.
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
                    connectionFailureAttempts = 0
                case .missingCredential:
                    missingCredentialAttempts += 1
                    connectionFailureAttempts = 0
                    if !catalogClients.isEmpty {
                        setupSyncStatus = .ready
                    } else if missingCredentialAttempts >= delays.count {
                        startupError = "Your server setup arrived from iCloud, but its credential has not arrived from iCloud Keychain yet. Keep Tsundoku open and try again shortly."
                    }
                case .superseded:
                    connectionFailureAttempts = 0
                case .failed(let message):
                    connectionFailureAttempts += 1
                    if catalogClients.isEmpty, let sustainedError = StartupConnectionErrorPolicy.message(
                        failureCount: connectionFailureAttempts,
                        latestError: message
                    ) {
                        startupError = sustainedError
                    }
                    // The setup itself is present. Retry in the background and
                    // surface only a sustained outage, not a startup network blip.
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
        let remainingProfiles = ServerSetupMirror.profiles(
            from: try context.fetch(FetchDescriptor<ServerProfileRecord>()).filter { $0.id != id }
        )
        try await saveServerSetupMirror(remainingProfiles, force: true)
        try context.fetch(descriptor).forEach(context.delete)
        try context.save()
        try await credentials.delete(kind: .kavitaAuthKey, account: id)
        catalogClientsByID.removeValue(forKey: profile.id)
        if let catalogSelection, catalogSelection.contains(profile.id) {
            let remainingSelection = catalogSelection.subtracting([profile.id])
            setCatalogSelection(remainingSelection)
        }
        if defaults.string(forKey: Self.defaultCatalogServerKey) == id {
            setDefaultCatalogServer(nil)
        }
        defaults.removeObject(forKey: defaultLibraryKey(serverID: id))
        defaults.removeObject(forKey: defaultDownloadsLibraryKey(serverID: id))
        defaults.removeObject(forKey: cachedLibrariesKey(serverID: id))
        defaults.removeObject(forKey: inProgressSeriesKey(serverID: id))
        if activeProfile?.id == profile.id {
            activationRequestID = UUID()
            activeClient = nil
            activeProfile = nil
            await trackers.activeServerDidChange(to: nil)
        }
        if presentedReader?.book.key.serverID == profile.id {
            dismissReader()
        }
        let remainingPins = pinnedSeriesKeys.filter { $0.serverID != profile.id }
        if remainingPins != pinnedSeriesKeys { persistPinnedSeries(remainingPins) }
        loadProfiles()
    }

    /// Clears device-only data while retaining CloudKit setup and synchronizable
    /// Keychain credentials so the configuration can restore automatically.
    func resetThisDevice() async throws {
        pauseSetupReconciliation()
        appAppearanceMirrorTask?.cancel()
        appAppearanceMirrorTask = nil
        activationRequestID = UUID()
        activeClient = nil
        catalogConnectionTask?.cancel()
        catalogClientsByID = [:]
        catalogSelection = nil
        await trackers.activeServerDidChange(to: nil)
        dismissReader()
        progress.prepareForDeviceReset()
        await downloads.prepareForDeviceReset()

        let context = modelContainer.mainContext
        try DeviceResetPolicy.deleteLocalRecords(in: context)
        try context.save()

        let storedDefaults = Bundle.main.bundleIdentifier
            .flatMap { defaults.persistentDomain(forName: $0) }
            ?? defaults.dictionaryRepresentation()
        for key in storedDefaults.keys { defaults.removeObject(forKey: key) }
        readerSettingsSyncTask?.cancel()
        readerSettingsSyncTask = nil
        syncsCatalogSelection = true
        syncsAppAppearance = true
        syncsHomeLayout = true
        lastCloudSyncAt = nil
        syncsReaderSettings = false
        saveLocalReaderSettings([:])
        try DownloadPaths.removeAll()
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        for folder in ["PageCache", "PageThumbnails"] {
            let cache = caches.appending(path: folder, directoryHint: .isDirectory)
            if FileManager.default.fileExists(atPath: cache.path) {
                try FileManager.default.removeItem(at: cache)
            }
        }
        URLCache.shared.removeAllCachedResponses()
        await posters.removeAll()
        posterCacheRevision &+= 1
        pinnedSeriesKeys = []
        continueReadingActivities = []
        recentBookActivities = []
        clearWidgetContinueReading()
        refreshAppAppearanceSettings()
        refreshReadingStatisticsBuckets()
        refreshSystemIntegrationSnapshot(reindexSeries: true)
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
        try await saveServerSetupMirror([], force: true)
        let selectionID = Self.catalogSelectionKey
        let selectionRecord = try preferenceRecord(id: selectionID)
        try savePreferenceRecords(
            [selectionID: PreferenceValue([ServerID](), modifiedAt: .now)],
            existing: selectionRecord.map { [selectionID: $0] } ?? [:]
        )
        serverRecords.forEach(context.delete)
        try context.fetch(FetchDescriptor<TrackerLinkRecord>()).forEach(context.delete)
        try await trackers.eraseSyncedConfiguration()
        try context.save()

        for profile in serverProfiles {
            try? await credentials.delete(kind: profile.kind == .kavita ? .kavitaAuthKey : .komgaAPIKey, account: profile.id.description)
        }
        for service in TrackerService.allCases { try? await trackers.disconnect(service) }
        try await resetThisDevice()
    }

    var defaultCatalogServerID: ServerID? {
        _ = libraryPreferenceRevision
        let enabled = catalogProfiles.map(\.id)
        if enabled.count == 1 { return enabled.first }
        if let saved = defaults.string(forKey: Self.defaultCatalogServerKey) {
            return enabled.first { $0.description == saved }
        }
        // Older builds stored the library but never saved the Settings server.
        let candidates = enabled.filter { defaultLibraryID(for: $0) != nil }
        return candidates.count == 1 ? candidates.first : nil
    }

    func setDefaultCatalogServer(_ id: ServerID?) {
        let value = id?.description ?? ""
        guard defaults.string(forKey: Self.defaultCatalogServerKey) != value else { return }
        defaults.set(value, forKey: Self.defaultCatalogServerKey)
        libraryPreferenceRevision &+= 1
    }

    func defaultLibraryID(for serverID: ServerID) -> String? {
        _ = libraryPreferenceRevision
        let value = defaults.string(forKey: defaultLibraryKey(serverID: serverID.description))
        return value?.isEmpty == false ? value : nil
    }

    func setDefaultLibraryID(_ libraryID: String?, for serverID: ServerID) {
        guard defaultLibraryID(for: serverID) != libraryID else { return }
        libraryPreferenceRevision &+= 1
        let key = defaultLibraryKey(serverID: serverID.description)
        if let libraryID, !libraryID.isEmpty {
            defaults.set(libraryID, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    /// The library Downloads opens with; nil shows every download.
    func defaultDownloadsLibraryID(for serverID: ServerID) -> String? {
        _ = libraryPreferenceRevision
        let value = defaults.string(forKey: defaultDownloadsLibraryKey(serverID: serverID.description))
        return value?.isEmpty == false ? value : nil
    }

    func setDefaultDownloadsLibraryID(_ libraryID: String?, for serverID: ServerID) {
        guard defaultDownloadsLibraryID(for: serverID) != libraryID else { return }
        libraryPreferenceRevision &+= 1
        let key = defaultDownloadsLibraryKey(serverID: serverID.description)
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
        guard libraries != cachedLibraries(for: serverID),
              let data = try? JSONEncoder().encode(libraries) else { return }
        defaults.set(data, forKey: cachedLibrariesKey(serverID: serverID.description))
        libraryCacheRevision &+= 1
    }

    func scanTrackerLibrary(
        service: TrackerService? = nil,
        force: Bool = false
    ) async {
        guard let profile = activeProfile,
              activeClient?.profile.id == profile.id else { return }
        let mangaLibraryIDs = cachedLibraries(for: profile.id)
            .filter { !$0.unavailable && $0.contentType == .manga }
            .map(\.id)
        guard !mangaLibraryIDs.isEmpty else { return }
        await trackers.scanLibrary(
            serverID: profile.id.description,
            mangaLibraryIDs: mangaLibraryIDs,
            service: service,
            force: force
        )
    }

    /// Kavita owns the Want to Read list. This device keeps only the last
    /// fetched series order so Home can render it from cache while refreshing.
    func cachedWantToReadSeriesIDs(for serverID: ServerID) -> [String] {
        defaults.stringArray(forKey: wantToReadKey(serverID: serverID.description)) ?? []
    }

    func cacheWantToReadSeriesIDs(_ seriesIDs: [String], for serverID: ServerID) {
        defaults.set(seriesIDs, forKey: wantToReadKey(serverID: serverID.description))
    }

    /// The provider owns Continue Reading order. Keeping the last acknowledged
    /// order prevents a cached alphabetical rail from reshuffling when the same
    /// live entries arrive after a tab switch.
    func cachedInProgressSeriesIDs(for serverID: ServerID) -> [String] {
        defaults.stringArray(forKey: inProgressSeriesKey(serverID: serverID.description)) ?? []
    }

    func cacheInProgressSeriesIDs(_ seriesIDs: [String], for serverID: ServerID) {
        defaults.set(seriesIDs, forKey: inProgressSeriesKey(serverID: serverID.description))
    }

    func setWantToRead(_ included: Bool, series: Series, client: ServerClient) async throws {
        try await client.setWantToRead(included, series: series)
        let serverID = series.key.serverID
        let cachedIDs = cachedWantToReadSeriesIDs(for: serverID)
        cacheWantToReadSeriesIDs(
            WantToReadPolicy.updatedIDs(cachedIDs, seriesID: series.key.remoteID, included: included),
            for: serverID
        )
        if included { cacheSeriesForSystemIntegration([series]) }
        wantToReadRevision &+= 1
    }

    /// Removes only cached cover artwork. Downloads, catalog fallback data,
    /// bookmarks, history, and reading progress are intentionally preserved.
    func refreshPosterArtwork() async {
        await posters.removeAll()
        posterCacheRevision &+= 1
    }

    func setReaderSettingsSync(_ enabled: Bool) {
        guard syncsReaderSettings != enabled else { return }
        syncsReaderSettings = enabled
        defaults.set(enabled, forKey: Self.readerSyncEnabledKey)
        if enabled {
            resumeReaderSettingsSync()
        } else {
            readerSettingsSyncTask?.cancel()
            readerSettingsSyncTask = nil
        }
    }

    func readerPreferences() -> ReaderPreferences? {
        readerSettings[Self.imageReaderSettingsID]?.decode(ReaderPreferences.self)
    }

    func setReaderPreferences(_ preferences: ReaderPreferences, inferred: Bool = false) {
        let modifiedAt: Date = inferred ? .distantPast : .now
        guard let value = try? PreferenceValue(preferences, modifiedAt: modifiedAt) else { return }
        saveReaderSettings([Self.imageReaderSettingsID: value])
    }

    func readerPreferences(for series: SeriesKey, defaults: ReaderPreferences) -> ReaderPreferences {
        resolvedReaderPreferences(for: series, defaults: defaults)
    }

    func epubReaderPreferences(for series: SeriesKey) -> EPUBReaderPreferences {
        resolvedReaderPreferences(for: series, defaults: epubReaderPreferences())
    }

    func readerSettingsSeriesTitle(for book: Book, presentedTitle: String) -> String {
        guard case .readingList = book.remoteContext.sequence else { return presentedTitle }
        let id = book.seriesKey.id
        var descriptor = FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return (try? modelContainer.mainContext.fetch(descriptor).first?.title) ?? "All volumes in this series"
    }

    func saveReaderPreferences(
        _ draft: ReaderPreferences,
        comparedTo baseline: ReaderPreferences,
        for series: SeriesKey,
        scope: ReaderPreferenceScope
    ) throws -> ReaderPreferences {
        refreshReaderSettings()
        return try saveReaderPreferenceEdit(
            draft, comparedTo: baseline, for: series, scope: scope,
            defaults: readerPreferences() ?? ReaderPreferences(), globalID: Self.imageReaderSettingsID
        ) { $0 }
    }

    func saveEPUBReaderPreferences(
        _ draft: EPUBReaderPreferences,
        comparedTo baseline: EPUBReaderPreferences,
        for series: SeriesKey,
        scope: ReaderPreferenceScope
    ) throws -> EPUBReaderPreferences {
        refreshReaderSettings()
        var settings = epubReaderSettings
        return try saveReaderPreferenceEdit(
            draft, comparedTo: baseline, for: series, scope: scope,
            defaults: settings.preferences, globalID: Self.epubReaderSettingsID
        ) {
            settings.preferences = $0
            return settings
        }
    }

    private func resolvedReaderPreferences<Preferences: ScopedReaderPreferences>(
        for series: SeriesKey, defaults: Preferences
    ) -> Preferences {
        let id = Preferences.seriesRecordPrefix + series.id
        return readerSettings[id]?.decode(ReaderPreferenceOverrides<Preferences>.self)?.applying(to: defaults)
            ?? defaults
    }

    private func saveReaderPreferenceEdit<Preferences: ScopedReaderPreferences, Global: Encodable>(
        _ draft: Preferences,
        comparedTo baseline: Preferences,
        for series: SeriesKey,
        scope: ReaderPreferenceScope,
        defaults: Preferences,
        globalID: String,
        globalSettings: (Preferences) -> Global
    ) throws -> Preferences {
        guard draft != baseline else { return resolvedReaderPreferences(for: series, defaults: defaults) }
        let id = Preferences.seriesRecordPrefix + series.id
        var overrides = readerSettings[id]?.decode(ReaderPreferenceOverrides<Preferences>.self)
            ?? ReaderPreferenceOverrides(defaults: defaults)
        var updatedDefaults = defaults
        overrides.save(draft, comparedTo: baseline, scope: scope, defaults: &updatedDefaults)
        let modifiedAt = Date.now
        var changes: [String: PreferenceValue] = [:]
        if readerSettings[id] != nil || !overrides.isEmpty {
            // Keep an empty override when a previous override was cleared so
            // other devices also inherit the global settings.
            changes[id] = try PreferenceValue(overrides, modifiedAt: modifiedAt)
        }
        if case .global = scope {
            changes[globalID] = try PreferenceValue(globalSettings(updatedDefaults), modifiedAt: modifiedAt)
        }
        saveReaderSettings(changes)
        return overrides.applying(to: updatedDefaults)
    }

    private func preferenceRecord(id: String) throws -> PreferenceRecord? {
        var descriptor = FetchDescriptor<PreferenceRecord>(
            predicate: #Predicate { $0.id == id },
            sortBy: [SortDescriptor(\.modifiedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return try modelContainer.mainContext.fetch(descriptor).first
    }

    private func reconcilePreference<Value: Codable>(
        _ id: String, local: Value?, modifiedAt: Date
    ) -> (Value, Date)? {
        do {
            let record = try preferenceRecord(id: id)
            if let record, local == nil || record.modifiedAt > modifiedAt,
               let value = PreferenceValue(record).decode(Value.self) {
                return (value, record.modifiedAt)
            }
            if let local, record == nil || modifiedAt > (record?.modifiedAt ?? .distantPast) {
                try savePreferenceRecords(
                    [id: PreferenceValue(local, modifiedAt: modifiedAt)],
                    existing: record.map { [id: $0] } ?? [:]
                )
            }
        } catch {
            // The local preference remains usable; setup reconciliation retries.
        }
        return nil
    }

    private func savePreferenceRecords(
        _ values: [String: PreferenceValue], existing: [String: PreferenceRecord]
    ) throws {
        guard !values.isEmpty else { return }
        let context = modelContainer.mainContext
        if context.hasChanges { try context.save() }
        for (id, value) in values {
            if let record = existing[id] {
                record.encodedPreferences = value.data
                record.modifiedAt = value.modifiedAt
            } else {
                let record = PreferenceRecord(id: id, encodedValue: value.data)
                record.modifiedAt = value.modifiedAt
                context.insert(record)
            }
        }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    func setAppTheme(_ theme: AppThemeID) {
        guard appAppearanceSettings.theme != theme else { return }
        var settings = appAppearanceSettings
        settings.theme = theme
        saveAppAppearanceSettings(settings)
    }

    func setAppAppearance(_ appearance: AppAppearanceMode) {
        guard appAppearanceSettings.appearance != appearance else { return }
        var settings = appAppearanceSettings
        settings.appearance = appearance
        saveAppAppearanceSettings(settings)
    }

    func setAppAppearanceSync(_ enabled: Bool) {
        guard syncsAppAppearance != enabled else { return }
        syncsAppAppearance = enabled
        defaults.set(enabled, forKey: Self.appAppearanceSyncKey)
        refreshAppAppearanceSettings()
        scheduleAppAppearanceMirror()
    }

    // MARK: Home layout sync

    func setHomeLayoutSync(_ enabled: Bool) {
        guard syncsHomeLayout != enabled else { return }
        syncsHomeLayout = enabled
        defaults.set(enabled, forKey: Self.homeLayoutSyncKey)
        if enabled {
            _ = readerSettingsCloud?.synchronize()
            refreshHomeLayout()
        }
    }

    /// Saves Home's layout (`HomeLayoutConfiguration.storage`) with its
    /// change time and shares it when Home Layout sync is on.
    func saveHomeLayout(_ storage: String) {
        guard defaults.string(forKey: HomeLayoutConfiguration.storageKey) ?? "" != storage else { return }
        defaults.set(storage, forKey: HomeLayoutConfiguration.storageKey)
        defaults.set(Date.now, forKey: Self.homeLayoutModifiedAtKey)
        refreshHomeLayout()
    }

    /// Adopts a newer shared layout or shares a newer local one.
    func refreshHomeLayout(publish: Bool = true) {
        guard syncsHomeLayout, let cloud = readerSettingsCloud else { return }
        let local = (defaults.object(forKey: Self.homeLayoutModifiedAtKey) as? Date).map {
            HomeLayoutSyncPolicy.Snapshot(
                storage: defaults.string(forKey: HomeLayoutConfiguration.storageKey) ?? "", modifiedAt: $0
            )
        }
        let shared = HomeLayoutSyncPolicy.decode(cloud.data(forKey: HomeLayoutSyncPolicy.cloudKey))
        switch HomeLayoutSyncPolicy.resolve(local: local, cloud: shared) {
        case .none:
            break
        case .adopt(let snapshot):
            // Home reads the layout through @AppStorage, so it updates at once.
            defaults.set(snapshot.storage, forKey: HomeLayoutConfiguration.storageKey)
            defaults.set(snapshot.modifiedAt, forKey: Self.homeLayoutModifiedAtKey)
        case .publish(let snapshot):
            guard publish, let data = HomeLayoutSyncPolicy.encode(snapshot) else { return }
            cloud.set(data, forKey: HomeLayoutSyncPolicy.cloudKey)
            _ = cloud.synchronize()
        }
    }

    private func recordCloudSync() {
        let now = Date.now
        lastCloudSyncAt = now
        defaults.set(now, forKey: Self.lastCloudSyncKey)
    }

    func refreshAppAppearanceSettings() {
        defer { publishWidgetAppearance() }
        let local = localAppAppearanceSnapshot()
        if syncsAppAppearance, let (settings, modifiedAt) = reconcilePreference(
            appAppearanceSettingsRecordID, local: local?.settings, modifiedAt: local?.modifiedAt ?? .distantPast
        ) {
            applyAppAppearanceSettings(settings, modifiedAt: modifiedAt)
        } else {
            let settings = local?.settings ?? AppAppearanceSettings()
            if appAppearanceSettings != settings { appAppearanceSettings = settings }
        }
    }

    func reconcileAppAppearanceMirror(using mirror: (any AppAppearanceMirrorStoring)? = nil) async {
        guard syncsAppAppearance, !Task.isCancelled else { return }
        refreshAppAppearanceSettings()
        do {
            let store = mirror ?? credentials
            guard let shared = try await store.reconcileAppAppearance(localAppAppearanceSnapshot()),
                  syncsAppAppearance, !Task.isCancelled,
                  shared.isNewer(than: localAppAppearanceSnapshot()) else { return }
            applyAppAppearanceSettings(shared.settings, modifiedAt: shared.modifiedAt)
            refreshAppAppearanceSettings()
        } catch {
            // CloudKit remains available and the foreground poll retries Keychain.
        }
    }

    private func localAppAppearanceSnapshot() -> AppAppearanceSnapshot? {
        guard let data = defaults.data(forKey: appAppearanceSettingsDataKey),
              let settings = try? JSONDecoder().decode(AppAppearanceSettings.self, from: data) else { return nil }
        let modifiedAt = defaults.object(forKey: appAppearanceSettingsModifiedAtKey) as? Date ?? .distantPast
        return AppAppearanceSnapshot(settings: settings, modifiedAt: modifiedAt)
    }

    private func scheduleAppAppearanceMirror() {
        appAppearanceMirrorTask?.cancel()
        appAppearanceMirrorTask = nil
        guard syncsAppAppearance, !Self.isRunningUnitTests else { return }
        appAppearanceMirrorTask = Task { [weak self] in
            await self?.reconcileAppAppearanceMirror()
        }
    }

    func epubReaderPreferences() -> EPUBReaderPreferences {
        epubReaderSettings.preferences
    }

    func setEPUBReaderPreferences(_ preferences: EPUBReaderPreferences) {
        guard epubReaderSettings.preferences != preferences else { return }
        var settings = epubReaderSettings
        settings.preferences = preferences
        saveEPUBReaderSettings(settings, coalescing: true)
    }

    var epubReaderPresets: [EPUBReaderPreset] {
        epubReaderSettings.presets
    }

    @discardableResult
    func saveEPUBReaderPreset(
        named name: String,
        preferences: EPUBReaderPreferences,
        replacing presetID: UUID? = nil,
        updatesDefaults: Bool = true
    ) -> EPUBReaderPreset? {
        var settings = epubReaderSettings
        guard let preset = settings.savePreset(
            named: name,
            preferences: preferences,
            replacing: presetID
        ) else { return nil }
        if !updatesDefaults { settings.preferences = epubReaderSettings.preferences }
        saveEPUBReaderSettings(settings)
        return preset
    }

    func deleteEPUBReaderPreset(id: UUID) {
        guard epubReaderSettings.presets.contains(where: { $0.id == id }) else { return }
        var settings = epubReaderSettings
        settings.deletePreset(id: id)
        saveEPUBReaderSettings(settings)
    }

    private func saveEPUBReaderSettings(_ settings: EPUBReaderSettings, coalescing: Bool = false) {
        guard let value = try? PreferenceValue(settings, modifiedAt: .now) else { return }
        saveReaderSettings([Self.epubReaderSettingsID: value], coalescing: coalescing)
    }

    private static let readerSettingsKey = "readerSettings.local.v1"
    private static let readerSyncEnabledKey = "readerSettings.iCloudEnabled"
    private static let readerSyncPrefix = "readerSettings.shared.v1:"
    private static let readerSettingsCloudKey = "readerSettings.v1"
    private static let readerSettingsCloudByteLimit = 950_000
    private static let imageReaderSettingsID = "global"
    private static let epubReaderSettingsID = "epubReaderSettings.global.v1"

    private static let readerSyncSentAtKey = "readerSettings.iCloudLastSentAt"
    private static let readerSyncReceivedAtKey = "readerSettings.iCloudLastReceivedAt"

    private func restoreReaderSettings() {
        syncsReaderSettings = defaults.bool(forKey: Self.readerSyncEnabledKey)
        readerSettingsLastSentAt = defaults.object(forKey: Self.readerSyncSentAtKey) as? Date
        readerSettingsLastReceivedAt = defaults.object(forKey: Self.readerSyncReceivedAtKey) as? Date
        if let data = defaults.data(forKey: Self.readerSettingsKey),
           let settings = try? PropertyListDecoder().decode([String: PreferenceValue].self, from: data) {
            applyReaderSettingsLocally(settings)
        } else {
            migrateReaderSettings()
        }
        resumeReaderSettingsSync()
    }

    private func migrateReaderSettings() {
        let imageID = Self.imageReaderSettingsID
        let epubID = Self.epubReaderSettingsID
        var settings: [String: PreferenceValue] = [:]
        // Older versions kept series overrides only in the CloudKit-backed
        // store. Import its on-device contents when upgrading an installation.
        if defaults.string(forKey: "tsundoku.installationDeviceID") != nil {
            let imagePrefix = ReaderPreferences.seriesRecordPrefix
            let epubPrefix = EPUBReaderPreferences.seriesRecordPrefix
            let descriptor = FetchDescriptor<PreferenceRecord>(
                predicate: #Predicate {
                    $0.id == imageID || $0.id == epubID || $0.id.starts(with: imagePrefix) || $0.id.starts(with: epubPrefix)
                },
                sortBy: [SortDescriptor(\.modifiedAt)]
            )
            for record in (try? modelContainer.mainContext.fetch(descriptor)) ?? [] {
                settings[record.id] = PreferenceValue(record)
            }
        }
        for (id, key) in [(imageID, "readerPreferences.global"), (epubID, epubID)] {
            guard let data = defaults.data(forKey: key + ".data") else { continue }
            let modifiedAt = defaults.object(forKey: key + ".modifiedAt") as? Date
                ?? Date(timeIntervalSince1970: 0)
            if settings[id] == nil || modifiedAt >= (settings[id]?.modifiedAt ?? .distantPast) {
                settings[id] = PreferenceValue(data: data, modifiedAt: modifiedAt)
            }
        }
        if settings[epubID] == nil,
           let data = defaults.data(forKey: "epubReaderPreferences.global.data"),
           let preferences = try? JSONDecoder().decode(EPUBReaderPreferences.self, from: data) {
            settings[epubID] = try? PreferenceValue(EPUBReaderSettings(preferences: preferences),
                                                    modifiedAt: Date(timeIntervalSince1970: 0))
        }
        saveLocalReaderSettings(settings)
    }

    private func saveLocalReaderSettings(_ settings: [String: PreferenceValue]) {
        guard let data = try? PropertyListEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Self.readerSettingsKey)
        applyReaderSettingsLocally(settings)
    }

    private func applyReaderSettingsLocally(_ settings: [String: PreferenceValue]) {
        if settings[Self.epubReaderSettingsID] != readerSettings[Self.epubReaderSettingsID] {
            epubReaderSettings = settings[Self.epubReaderSettingsID]?.decode(EPUBReaderSettings.self)
                ?? EPUBReaderSettings()
        }
        readerSettings = settings
    }

    private func saveReaderSettings(_ changes: [String: PreferenceValue], coalescing: Bool = false) {
        guard !changes.isEmpty else { return }
        saveLocalReaderSettings(readerSettings.merging(changes) { _, new in new })
        guard syncsReaderSettings else { return }
        readerSettingsSyncTask?.cancel()
        readerSettingsSyncTask = nil
        if coalescing {
            readerSettingsSyncTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                self?.refreshReaderSettings()
            }
        } else {
            refreshReaderSettings()
        }
    }

    func resumeReaderSettingsSync() {
        if syncsReaderSettings || syncsHomeLayout { _ = readerSettingsCloud?.synchronize() }
        refreshReaderSettings()
        refreshHomeLayout()
    }

    func readerSettingsCloudDidChange(_ notification: Notification) {
        let reason = notification.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
        if reason != NSUbiquitousKeyValueStoreQuotaViolationChange {
            reconcileRecentStatistics(publish: false)
            refreshHomeLayout(publish: reason != NSUbiquitousKeyValueStoreInitialSyncChange)
        }
        guard syncsReaderSettings, reason != NSUbiquitousKeyValueStoreQuotaViolationChange else { return }
        refreshReaderSettings(publishKeyValueStore: reason != NSUbiquitousKeyValueStoreInitialSyncChange)
    }

    func refreshReaderSettings(publishKeyValueStore: Bool = true) {
        readerSettingsSyncTask?.cancel()
        readerSettingsSyncTask = nil
        guard syncsReaderSettings else { return }
        let prefix = Self.readerSyncPrefix
        let descriptor = FetchDescriptor<PreferenceRecord>(
            predicate: #Predicate { $0.id.starts(with: prefix) },
            sortBy: [SortDescriptor(\.modifiedAt, order: .reverse)]
        )
        let records = try? modelContainer.mainContext.fetch(descriptor)
        var shared: [String: PreferenceRecord] = [:]
        for record in records ?? [] where shared[record.id] == nil { shared[record.id] = record }

        let cloudData = readerSettingsCloud?.data(forKey: Self.readerSettingsCloudKey)
        let cloudSettings = cloudData.flatMap {
            try? PropertyListDecoder().decode([String: PreferenceValue].self, from: $0)
        }
        var local = readerSettings
        for (recordID, record) in shared {
            let id = String(recordID.dropFirst(prefix.count))
            if record.modifiedAt > (local[id]?.modifiedAt ?? .distantPast) {
                local[id] = PreferenceValue(record)
            }
        }
        // Prefer the shared copy on equal dates so untimestamped legacy edits
        // cannot make two devices repeatedly replace each other's snapshots.
        for (id, value) in cloudSettings ?? [:] where value.modifiedAt >= (local[id]?.modifiedAt ?? .distantPast) {
            local[id] = value
        }
        if local != readerSettings {
            saveLocalReaderSettings(local)
            readerSettingsRevision &+= 1
            readerSettingsLastReceivedAt = .now
            defaults.set(readerSettingsLastReceivedAt, forKey: Self.readerSyncReceivedAtKey)
        }

        // Opening a book can infer a local mode. Only saved choices are shared.
        let saved = local.filter { $0.value.modifiedAt > .distantPast }
        if publishKeyValueStore, let readerSettingsCloud, !saved.isEmpty, saved != cloudSettings,
           cloudData == nil || cloudSettings != nil,
           let data = try? PropertyListEncoder().encode(saved), data.count <= Self.readerSettingsCloudByteLimit {
            readerSettingsCloud.set(data, forKey: Self.readerSettingsCloudKey)
            _ = readerSettingsCloud.synchronize()
            readerSettingsLastSentAt = .now
            defaults.set(readerSettingsLastSentAt, forKey: Self.readerSyncSentAtKey)
        }

        guard records != nil else { return }
        var outgoing: [String: PreferenceValue] = [:]
        for (id, value) in saved {
            let recordID = prefix + id
            if value.modifiedAt > (shared[recordID]?.modifiedAt ?? .distantPast) {
                outgoing[recordID] = value
            }
        }
        // Keep the individually synchronized CloudKit records, including when
        // the settings collection exceeds the key-value store's quota.
        try? savePreferenceRecords(outgoing, existing: shared)
    }

    /// What this device, iCloud key-value storage and CloudKit each hold for
    /// the Manga & Comics default, for the Reader Settings sync status screen.
    func readerSettingsSyncStatus() -> ReaderSettingsSyncStatus {
        func entry(_ value: PreferenceValue?) -> ReaderSettingsSyncStatus.Entry? {
            guard let value else { return nil }
            return .init(
                mode: value.decode(ReaderPreferences.self)?.mode,
                savedAt: value.modifiedAt > .distantPast ? value.modifiedAt : nil
            )
        }
        let id = Self.imageReaderSettingsID
        let cloudData = readerSettingsCloud?.data(forKey: Self.readerSettingsCloudKey)
        let cloud = cloudData.flatMap { try? PropertyListDecoder().decode([String: PreferenceValue].self, from: $0) }
        let recordID = Self.readerSyncPrefix + id
        var descriptor = FetchDescriptor<PreferenceRecord>(
            predicate: #Predicate { $0.id == recordID },
            sortBy: [SortDescriptor(\.modifiedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        let record = (try? modelContainer.mainContext.fetch(descriptor))?.first.map(PreferenceValue.init)
        return ReaderSettingsSyncStatus(
            keyValueStoreAvailable: readerSettingsCloud != nil,
            keyValueStoreHasData: cloudData != nil,
            keyValueStoreReadable: cloudData == nil || cloud != nil,
            settingsCount: readerSettings.count,
            thisDevice: entry(readerSettings[id]),
            keyValueStore: entry(cloud?[id]),
            cloudKit: entry(record),
            lastSentAt: readerSettingsLastSentAt,
            lastReceivedAt: readerSettingsLastReceivedAt
        )
    }

    /// Marks every reader setting on this device as just saved and publishes
    /// it, so this device's choices replace older ones everywhere. Builds 162
    /// and earlier saved a mode guessed from the first book opened with the
    /// time it was guessed, which can otherwise outrank a deliberate choice.
    func publishReaderSettingsFromThisDevice() {
        guard syncsReaderSettings else { return }
        let now = Date.now
        let restamped = readerSettings.mapValues { PreferenceValue(data: $0.data, modifiedAt: now) }
        saveLocalReaderSettings(restamped)
        _ = readerSettingsCloud?.synchronize()
        refreshReaderSettings()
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

    func recordHistory(book: Book, seriesTitle: String, page: Int) {
        let context = modelContainer.mainContext
        let bookID = book.key.remoteID
        let serverID = book.key.serverID.description
        let descriptor = FetchDescriptor<HistoryRecord>(predicate: #Predicate {
            $0.bookID == bookID && $0.serverID == serverID
        })
        let readAt = Date.now
        if let record = try? context.fetch(descriptor).first {
            record.page = page
            record.readAt = readAt
        } else {
            let record = HistoryRecord(book: book, seriesTitle: seriesTitle, page: page)
            record.readAt = readAt
            context.insert(record)
        }
        try? context.save()

        let activity = HomeSeriesActivity(
            serverID: serverID,
            seriesID: book.seriesKey.remoteID,
            seriesTitle: seriesTitle,
            readAt: readAt
        )
        continueReadingActivities = HomeSyncPolicy.mergeActivities(
            continueReadingActivities,
            [activity]
        )
        mirrorContinueReadingLocally(continueReadingActivities)
        let bookActivity = HomeBookActivity(
            serverID: serverID,
            seriesID: book.seriesKey.remoteID,
            bookID: book.key.remoteID,
            seriesTitle: seriesTitle,
            bookTitle: book.displayTitle,
            page: page,
            pageCount: book.pageCount,
            readAt: readAt
        )
        recentBookActivities = HomeSyncPolicy.mergeBookActivities(
            recentBookActivities,
            [bookActivity]
        )
        mirrorRecentBooksLocally(recentBookActivities)
        scheduleHomeStateMirror()
        scheduleSystemIntegrationSnapshot()
    }

    /// Removes every local resume signal for a server-acknowledged Mark Unread.
    /// A page-one activity is still meaningful when it came from actual reading,
    /// so removal is keyed by the exact book rather than by page number.
    func clearReadingProgress(for book: Book) {
        let context = modelContainer.mainContext
        let bookID = book.key.remoteID
        let serverID = book.key.serverID.description
        let seriesID = book.seriesKey.remoteID
        let descriptor = FetchDescriptor<HistoryRecord>(predicate: #Predicate {
            $0.bookID == bookID && $0.serverID == serverID
        })
        if let records = try? context.fetch(descriptor) {
            records.forEach(context.delete)
        }
        try? context.save()

        recentBookActivities.removeAll {
            $0.serverID == serverID && $0.bookID == bookID
        }
        let seriesStillHasProgress = recentBookActivities.contains {
            $0.serverID == serverID && $0.seriesID == seriesID
        } || historyBookActivities().contains {
            $0.serverID == serverID && $0.seriesID == seriesID
        }
        if !seriesStillHasProgress {
            continueReadingActivities.removeAll {
                $0.serverID == serverID && $0.seriesID == seriesID
            }
        }
        mirrorContinueReadingLocally(continueReadingActivities)
        mirrorRecentBooksLocally(recentBookActivities)
        refreshSystemIntegrationSnapshot()
        scheduleHomeStateMirror(replacingActivities: true)
    }

    func clearReadingProgress(for series: Series) {
        let context = modelContainer.mainContext
        let serverID = series.key.serverID.description
        let seriesID = series.key.remoteID
        let descriptor = FetchDescriptor<HistoryRecord>(predicate: #Predicate {
            $0.serverID == serverID && $0.seriesID == seriesID
        })
        if let records = try? context.fetch(descriptor) {
            records.forEach(context.delete)
        }
        try? context.save()

        recentBookActivities.removeAll {
            $0.serverID == serverID && $0.seriesID == seriesID
        }
        continueReadingActivities.removeAll {
            $0.serverID == serverID && $0.seriesID == seriesID
        }
        mirrorContinueReadingLocally(continueReadingActivities)
        mirrorRecentBooksLocally(recentBookActivities)
        refreshSystemIntegrationSnapshot()
        scheduleHomeStateMirror(replacingActivities: true)
    }

    /// Completion acknowledged by the active provider is authoritative. Clear
    /// the exact book's resume activity without depending on a series aggregate
    /// counter that may be stale immediately after the write.
    private func clearCompletedReadingProgress(for book: BookKey) {
        let context = modelContainer.mainContext
        let serverID = book.serverID.description
        let bookID = book.remoteID
        let descriptor = FetchDescriptor<HistoryRecord>(predicate: #Predicate {
            $0.bookID == bookID && $0.serverID == serverID
        })
        if let records = try? context.fetch(descriptor) {
            records.forEach(context.delete)
        }
        try? context.save()

        let completedSeriesIDs = Set(recentBookActivities.compactMap { activity in
            activity.serverID == serverID && activity.bookID == bookID ? activity.seriesID : nil
        })
        recentBookActivities.removeAll {
            $0.serverID == serverID && $0.bookID == bookID
        }
        for seriesID in completedSeriesIDs {
            let stillReadingSeries = recentBookActivities.contains {
                $0.serverID == serverID && $0.seriesID == seriesID
            } || historyBookActivities().contains {
                $0.serverID == serverID && $0.seriesID == seriesID
            }
            if !stillReadingSeries {
                continueReadingActivities.removeAll {
                    $0.serverID == serverID && $0.seriesID == seriesID
                }
            }
        }
        mirrorContinueReadingLocally(continueReadingActivities)
        mirrorRecentBooksLocally(recentBookActivities)
        refreshSystemIntegrationSnapshot()
        scheduleHomeStateMirror(replacingActivities: true)
    }

    /// Cleans resume artifacts when the server confirms that a series has no
    /// in-progress content. A short grace period lets a newly acknowledged
    /// checkpoint remain authoritative while provider aggregates catch up, and
    /// a durable pending checkpoint always protects offline reading.
    @discardableResult
    func reconcileFinishedResumeActivities(
        with seriesValues: [Series],
        preservingRecentActivityFor gracePeriod: TimeInterval = 0,
        now: Date = .now
    ) -> Set<String> {
        let serversAndSeriesWithoutProgress = Set(seriesValues.compactMap { series -> String? in
            guard series.booksInProgressCount == 0 else { return nil }
            return series.key.id
        })
        guard !serversAndSeriesWithoutProgress.isEmpty else { return [] }

        let context = modelContainer.mainContext
        let history = (try? context.fetch(FetchDescriptor<HistoryRecord>())) ?? []
        var latestActivity: [String: Date] = [:]
        func recordActivity(serverID: String, seriesID: String, readAt: Date) {
            let key = "\(serverID):series:\(seriesID)"
            latestActivity[key] = max(latestActivity[key] ?? .distantPast, readAt)
        }
        continueReadingActivities.forEach {
            recordActivity(serverID: $0.serverID, seriesID: $0.seriesID, readAt: $0.readAt)
        }
        recentBookActivities.forEach {
            recordActivity(serverID: $0.serverID, seriesID: $0.seriesID, readAt: $0.readAt)
        }
        history.forEach {
            recordActivity(serverID: $0.serverID, seriesID: $0.seriesID, readAt: $0.readAt)
        }

        var protectedByPendingProgress = Set<String>()
        let localBooks = recentBookActivities.map {
            ($0.serverID, $0.seriesID, $0.bookID)
        } + history.map {
            ($0.serverID, $0.seriesID, $0.bookID)
        }
        for (serverID, seriesID, bookID) in localBooks {
            let key = "\(serverID):series:\(seriesID)"
            guard serversAndSeriesWithoutProgress.contains(key),
                  let uuid = UUID(uuidString: serverID),
                  progress.pendingCheckpoint(
                    for: BookKey(serverID: ServerID(uuid), remoteID: bookID)
                  ) != nil else {
                continue
            }
            protectedByPendingProgress.insert(key)
        }

        let cutoff = now.addingTimeInterval(-max(0, gracePeriod))
        let removableSeries = Set(serversAndSeriesWithoutProgress.filter {
            !protectedByPendingProgress.contains($0) &&
                (latestActivity[$0] ?? .distantPast) <= cutoff
        })
        guard !removableSeries.isEmpty else { return [] }

        history
            .filter { removableSeries.contains("\($0.serverID):series:\($0.seriesID)") }
            .forEach(context.delete)
        try? context.save()

        recentBookActivities.removeAll {
            removableSeries.contains("\($0.serverID):series:\($0.seriesID)")
        }
        continueReadingActivities.removeAll { activity in
            removableSeries.contains("\(activity.serverID):series:\(activity.seriesID)")
        }
        mirrorContinueReadingLocally(continueReadingActivities)
        mirrorRecentBooksLocally(recentBookActivities)
        refreshSystemIntegrationSnapshot()
        scheduleHomeStateMirror(replacingActivities: true)
        return removableSeries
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

    func refreshContinueReadingActivities() {
        let mirrored = defaults.data(forKey: homeActivitiesDataKey)
            .flatMap { try? JSONDecoder().decode([HomeSeriesActivity].self, from: $0) }
            ?? []
        continueReadingActivities = HomeSyncPolicy.mergeActivities(
            mirrored,
            historyActivities()
        )
        let mirroredBooks = defaults.data(forKey: recentBookActivitiesDataKey)
            .flatMap { try? JSONDecoder().decode([HomeBookActivity].self, from: $0) }
            ?? []
        recentBookActivities = HomeSyncPolicy.mergeBookActivities(
            mirroredBooks,
            historyBookActivities()
        )
        mirrorContinueReadingLocally(continueReadingActivities)
        mirrorRecentBooksLocally(recentBookActivities)
    }

    private func defaultLibraryKey(serverID: String) -> String {
        "defaultLibrary.\(serverID)"
    }

    private func defaultDownloadsLibraryKey(serverID: String) -> String {
        "defaultDownloadsLibrary.\(serverID)"
    }

    private func cachedLibrariesKey(serverID: String) -> String {
        "cachedLibraries.\(serverID)"
    }

    private func wantToReadKey(serverID: String) -> String {
        "wantToRead.\(serverID)"
    }

    private func inProgressSeriesKey(serverID: String) -> String {
        "inProgressSeries.v1.\(serverID)"
    }

    private var appAppearanceSettingsRecordID: String { "appAppearance.global.v1" }
    private static let appAppearanceSyncKey = "appAppearance.iCloudEnabled"
    private static let homeLayoutSyncKey = "homeLayout.iCloudEnabled"
    private static let homeLayoutModifiedAtKey = "home.layout.v1.modifiedAt"
    private static let lastCloudSyncKey = "iCloudSync.lastSyncedAt"
    private var appAppearanceSettingsDataKey: String { "appAppearance.global.v1.data" }
    private var appAppearanceSettingsModifiedAtKey: String { "appAppearance.global.v1.modifiedAt" }
    private var pinnedSeriesRecordID: String { "pinnedSeries.global.v1" }
    private var pinnedSeriesDataKey: String { "pinnedSeries.global.data" }
    private var pinnedSeriesModifiedAtKey: String { "pinnedSeries.global.modifiedAt" }
    private var homeActivitiesDataKey: String { "homeActivities.global.data" }
    private var recentBookActivitiesDataKey: String { "recentBookActivities.global.data" }

    var installationDeviceID: String {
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

    /// Gives the widgets the app's theme. Called whenever the settings
    /// change and once at launch, so a theme chosen in an earlier build
    /// reaches widgets placed before they were themed.
    func publishWidgetAppearance() {
        guard !Self.isRunningUnitTests else { return }
        guard TsundokuSharedStore.loadAppearance() != appAppearanceSettings else { return }
        TsundokuSharedStore.saveAppearance(appAppearanceSettings)
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func saveAppAppearanceSettings(_ settings: AppAppearanceSettings) {
        applyAppAppearanceSettings(settings, modifiedAt: .now)
        if syncsAppAppearance {
            refreshAppAppearanceSettings()
            scheduleAppAppearanceMirror()
        }
    }

    private func applyAppAppearanceSettings(_ settings: AppAppearanceSettings, modifiedAt: Date) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        appAppearanceSettings = settings
        defaults.set(data, forKey: appAppearanceSettingsDataKey)
        defaults.set(modifiedAt, forKey: appAppearanceSettingsModifiedAtKey)
    }

    private func persistPinnedSeries(_ keys: [SeriesKey]) {
        let uniqueKeys = keys.reduce(into: [SeriesKey]()) { result, key in
            if !result.contains(key) { result.append(key) }
        }
        let modifiedAt = Date.now
        applyPinnedSeries(uniqueKeys, modifiedAt: modifiedAt)
        scheduleHomeStateMirror()
    }

    private func applyPinnedSeries(_ keys: [SeriesKey], modifiedAt: Date) {
        let preferences = PinnedSeriesPreferences(keys: keys)
        guard let encoded = try? JSONEncoder().encode(preferences) else { return }
        pinnedSeriesKeys = keys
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

    private func reconcileHomeStateMirror() async {
        refreshPinnedSeries()
        refreshContinueReadingActivities()
        let localPinsModifiedAt = defaults.object(forKey: pinnedSeriesModifiedAtKey) as? Date ?? .distantPast
        do {
            guard let encoded = try await credentials.value(kind: .homeState, account: "default") else {
                guard !pinnedSeriesKeys.isEmpty || !continueReadingActivities.isEmpty || !recentBookActivities.isEmpty else { return }
                await saveHomeStateMirror()
                return
            }
            guard let data = encoded.data(using: .utf8),
                  let remote = try? JSONDecoder().decode(HomeSyncSnapshot.self, from: data) else { return }

            var selectedPins = pinnedSeriesKeys
            var selectedPinsModifiedAt = localPinsModifiedAt
            if remote.pinsModifiedAt > localPinsModifiedAt {
                selectedPins = remote.pinnedSeriesKeys
                selectedPinsModifiedAt = remote.pinsModifiedAt
                applyPinnedSeries(selectedPins, modifiedAt: selectedPinsModifiedAt)
            }
            let mergedActivities = HomeSyncPolicy.mergeActivities(
                continueReadingActivities,
                remote.continueReading
            )
            let mergedBooks = HomeSyncPolicy.mergeBookActivities(
                recentBookActivities,
                remote.recentBooks
            )
            if mergedActivities != continueReadingActivities {
                continueReadingActivities = mergedActivities
                mirrorContinueReadingLocally(mergedActivities)
            }
            if mergedBooks != recentBookActivities {
                recentBookActivities = mergedBooks
                mirrorRecentBooksLocally(mergedBooks)
            }
            let merged = HomeSyncSnapshot(
                pinnedSeriesKeys: selectedPins,
                pinsModifiedAt: selectedPinsModifiedAt,
                continueReading: mergedActivities,
                recentBooks: mergedBooks,
                modifiedAt: max(
                    remote.modifiedAt,
                    max(
                        mergedActivities.first?.readAt ?? .distantPast,
                        mergedBooks.first?.readAt ?? .distantPast
                    )
                )
            )
            if merged != remote {
                try await saveHomeStateSnapshot(merged)
            }
        } catch {
            // CloudKit-backed preferences/history remain the fallback.
        }
    }

    private func saveHomeStateMirror() async {
        refreshPinnedSeries()
        refreshContinueReadingActivities()
        let pinsModifiedAt = defaults.object(forKey: pinnedSeriesModifiedAtKey) as? Date ?? .distantPast
        do {
            let remote: HomeSyncSnapshot? = try await credentials.value(kind: .homeState, account: "default")
                .flatMap { $0.data(using: .utf8) }
                .flatMap { try? JSONDecoder().decode(HomeSyncSnapshot.self, from: $0) }
            guard !Task.isCancelled else { return }
            let useRemotePins = (remote?.pinsModifiedAt ?? .distantPast) > pinsModifiedAt
            let activities = HomeSyncPolicy.mergeActivities(
                remote?.continueReading ?? [],
                continueReadingActivities
            )
            let books = HomeSyncPolicy.mergeBookActivities(
                remote?.recentBooks ?? [],
                recentBookActivities
            )
            let snapshot = HomeSyncSnapshot(
                pinnedSeriesKeys: useRemotePins ? remote?.pinnedSeriesKeys ?? [] : pinnedSeriesKeys,
                pinsModifiedAt: useRemotePins ? remote?.pinsModifiedAt ?? pinsModifiedAt : pinsModifiedAt,
                continueReading: activities,
                recentBooks: books,
                modifiedAt: .now
            )
            if snapshot != remote { try await saveHomeStateSnapshot(snapshot) }
        } catch {
            // Best effort; the next foreground reconciliation retries it.
        }
    }

    private func scheduleHomeStateMirror(replacingActivities: Bool = false) {
        guard !Self.isRunningUnitTests else { return }
        homeStateMirrorReplacesActivities = homeStateMirrorReplacesActivities || replacingActivities
        homeStateMirrorTask?.cancel()
        homeStateMirrorTask = Task { [weak self] in
            guard let self else { return }
            if !homeStateMirrorReplacesActivities {
                // Settled reader pages can arrive rapidly. Coalesce their
                // synchronizable Keychain writes while keeping explicit
                // Mark Unread replacement snapshots immediate.
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
            }
            let shouldReplaceActivities = homeStateMirrorReplacesActivities
            homeStateMirrorReplacesActivities = false
            homeStateMirrorTask = nil
            if shouldReplaceActivities {
                await replaceHomeStateActivities()
            } else {
                await saveHomeStateMirror()
            }
        }
    }

    /// Publishes a pending synchronizable home snapshot without waiting for
    /// its reader-event debounce. The app calls this while it still has iOS
    /// background execution time.
    func flushHomeStateMirror() {
        guard !Self.isRunningUnitTests, homeStateMirrorTask != nil else { return }
        homeStateMirrorTask?.cancel()
        homeStateMirrorTask = nil
        let shouldReplaceActivities = homeStateMirrorReplacesActivities
        homeStateMirrorReplacesActivities = false
        Task { [weak self] in
            guard let self else { return }
            if shouldReplaceActivities {
                await replaceHomeStateActivities()
            } else {
                await saveHomeStateMirror()
            }
        }
    }

    /// Mark Unread is an explicit deletion, so an older append-only Keychain
    /// mirror must not immediately restore the activity that was just removed.
    private func replaceHomeStateActivities() async {
        refreshPinnedSeries()
        guard !Task.isCancelled else { return }
        let pinsModifiedAt = defaults.object(forKey: pinnedSeriesModifiedAtKey) as? Date ?? .distantPast
        let snapshot = HomeSyncSnapshot(
            pinnedSeriesKeys: pinnedSeriesKeys,
            pinsModifiedAt: pinsModifiedAt,
            continueReading: continueReadingActivities,
            recentBooks: recentBookActivities,
            modifiedAt: .now
        )
        try? await saveHomeStateSnapshot(snapshot)
    }

    private func saveHomeStateSnapshot(_ snapshot: HomeSyncSnapshot) async throws {
        let data = try JSONEncoder().encode(snapshot)
        guard let value = String(data: data, encoding: .utf8) else { return }
        try await credentials.save(value, kind: .homeState, account: "default")
    }

    private func historyActivities() -> [HomeSeriesActivity] {
        let records = (try? modelContainer.mainContext.fetch(
            FetchDescriptor<HistoryRecord>(sortBy: [SortDescriptor(\.readAt, order: .reverse)])
        )) ?? []
        return HomeSyncPolicy.mergeActivities([], records.map {
            HomeSeriesActivity(
                serverID: $0.serverID,
                seriesID: $0.seriesID,
                seriesTitle: $0.seriesTitle,
                readAt: $0.readAt
            )
        })
    }

    private func historyBookActivities() -> [HomeBookActivity] {
        let context = modelContainer.mainContext
        let records = (try? context.fetch(
            FetchDescriptor<HistoryRecord>(sortBy: [SortDescriptor(\.readAt, order: .reverse)])
        )) ?? []
        // Select the same recent activities before touching book payloads.
        // Only their page counts are needed; unrelated catalog entries can be
        // numerous and must not be decoded on the main actor at every restore.
        let activities = HomeSyncPolicy.mergeBookActivities([], records.map { record in
            HomeBookActivity(
                serverID: record.serverID,
                seriesID: record.seriesID,
                bookID: record.bookID,
                seriesTitle: record.seriesTitle,
                bookTitle: record.bookTitle,
                page: record.page,
                pageCount: max(1, record.page),
                readAt: record.readAt
            )
        })
        guard !activities.isEmpty else { return [] }
        let bookIDs = activities.map { "\($0.serverID):book:\($0.bookID)" }
        let descriptor = FetchDescriptor<CachedBookRecord>(predicate: #Predicate { bookIDs.contains($0.id) })
        let cachedBooks = (try? context.fetch(descriptor)) ?? []
        let decoder = JSONDecoder()
        let booksByID = Dictionary(
            cachedBooks.compactMap { record in
                (try? decoder.decode(Book.self, from: record.payload)).map { ($0.key.id, $0) }
            },
            uniquingKeysWith: { first, _ in first }
        )
        return activities.map { activity in
            let cached = booksByID["\(activity.serverID):book:\(activity.bookID)"]
            return HomeBookActivity(
                serverID: activity.serverID,
                seriesID: activity.seriesID,
                bookID: activity.bookID,
                seriesTitle: activity.seriesTitle,
                bookTitle: activity.bookTitle,
                page: activity.page,
                pageCount: cached?.pageCount ?? activity.pageCount,
                readAt: activity.readAt
            )
        }
    }

    private func mirrorContinueReadingLocally(_ activities: [HomeSeriesActivity]) {
        guard let data = try? JSONEncoder().encode(activities) else { return }
        defaults.set(data, forKey: homeActivitiesDataKey)
    }

    private func mirrorRecentBooksLocally(_ activities: [HomeBookActivity]) {
        guard let data = try? JSONEncoder().encode(activities) else { return }
        defaults.set(data, forKey: recentBookActivitiesDataKey)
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
        try context.fetch(FetchDescriptor<ResumeCheckpointRecord>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<DownloadRecord>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<TrackerMutationRecord>()).forEach(context.delete)
        try context.fetch(FetchDescriptor<TrackerMatchRecord>()).forEach(context.delete)
    }
}

@MainActor
protocol ReaderSettingsCloudStoring {
    func data(forKey key: String) -> Data?
    func set(_ value: Any?, forKey key: String)
    func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: ReaderSettingsCloudStoring {}

struct ReaderSettingsSyncStatus: Equatable {
    struct Entry: Equatable {
        /// nil when the stored value is not a Manga & Comics default.
        let mode: ReaderMode?
        /// nil for a mode the app guessed rather than one that was saved.
        let savedAt: Date?
    }

    let keyValueStoreAvailable: Bool
    let keyValueStoreHasData: Bool
    let keyValueStoreReadable: Bool
    let settingsCount: Int
    let thisDevice: Entry?
    let keyValueStore: Entry?
    let cloudKit: Entry?
    let lastSentAt: Date?
    let lastReceivedAt: Date?
}

private struct PreferenceValue: Codable, Equatable {
    let data: Data
    let modifiedAt: Date

    init(data: Data, modifiedAt: Date) {
        self.data = data
        self.modifiedAt = modifiedAt
    }

    @MainActor
    init(_ record: PreferenceRecord) {
        self.init(data: record.encodedPreferences, modifiedAt: record.modifiedAt)
    }

    init<Value: Encodable>(_ value: Value, modifiedAt: Date) throws {
        self.init(data: try JSONEncoder().encode(value), modifiedAt: modifiedAt)
    }

    func decode<Value: Decodable>(_ type: Value.Type) -> Value? {
        try? JSONDecoder().decode(type, from: data)
    }
}

struct ServerSetupSnapshot: Codable, Equatable {
    var version = 1
    let profiles: [ServerProfile]
    let modifiedAt: Date
}

enum ServerSetupMirror {
    static func normalized(_ profiles: [ServerProfile]) -> [ServerProfile] {
        var newestByID: [ServerID: ServerProfile] = [:]
        for profile in profiles { newestByID[profile.id] = profile }
        return newestByID.values.sorted { $0.id.description < $1.id.description }
    }

    @MainActor
    static func profiles(from records: [ServerProfileRecord]) -> [ServerProfile] {
        var newestByID: [String: ServerProfileRecord] = [:]
        for record in records where (newestByID[record.id]?.modifiedAt ?? .distantPast) < record.modifiedAt {
            newestByID[record.id] = record
        }
        return normalized(newestByID.values.compactMap(\.value))
    }

    @MainActor
    @discardableResult
    static func apply(_ snapshot: ServerSetupSnapshot, to context: ModelContext) throws -> Bool {
        let desired = normalized(snapshot.profiles)
        let records = try context.fetch(FetchDescriptor<ServerProfileRecord>())
        if profiles(from: records) == desired, records.count == desired.count { return false }

        var recordsByID = Dictionary(grouping: records, by: \.id)
        let desiredIDs = Set(desired.map { $0.id.description })
        for record in records where !desiredIDs.contains(record.id) { context.delete(record) }

        for profile in desired {
            let id = profile.id.description
            let matches = (recordsByID[id] ?? []).sorted { $0.modifiedAt > $1.modifiedAt }
            if let record = matches.first {
                record.name = profile.name
                record.baseURL = profile.baseURL.absoluteString
                record.userID = profile.userID
                record.username = profile.username
                record.isActive = profile.isActive
                record.providerRaw = profile.kind.rawValue
                record.modifiedAt = snapshot.modifiedAt
                matches.dropFirst().forEach(context.delete)
            } else {
                let record = ServerProfileRecord(profile: profile)
                record.modifiedAt = snapshot.modifiedAt
                context.insert(record)
            }
            recordsByID[id] = nil
        }
        return true
    }
}

private struct PinnedSeriesPreferences: Codable {
    let keys: [SeriesKey]
}

struct HomeSeriesActivity: Codable, Hashable, Sendable, Identifiable {
    let serverID: String
    let seriesID: String
    let seriesTitle: String
    let readAt: Date

    var id: String { "\(serverID):\(seriesID)" }
}

struct HomeBookActivity: Codable, Hashable, Sendable, Identifiable {
    let serverID: String
    let seriesID: String
    let bookID: String
    let seriesTitle: String
    let bookTitle: String
    let page: Int
    let pageCount: Int
    let readAt: Date

    var id: String { "\(serverID):\(bookID)" }
}

struct HomeSyncSnapshot: Codable, Equatable, Sendable {
    var version = 2
    let pinnedSeriesKeys: [SeriesKey]
    let pinsModifiedAt: Date
    let continueReading: [HomeSeriesActivity]
    let recentBooks: [HomeBookActivity]
    let modifiedAt: Date

    init(
        pinnedSeriesKeys: [SeriesKey],
        pinsModifiedAt: Date,
        continueReading: [HomeSeriesActivity],
        recentBooks: [HomeBookActivity],
        modifiedAt: Date
    ) {
        self.pinnedSeriesKeys = pinnedSeriesKeys
        self.pinsModifiedAt = pinsModifiedAt
        self.continueReading = continueReading
        self.recentBooks = recentBooks
        self.modifiedAt = modifiedAt
    }

    private enum CodingKeys: String, CodingKey {
        case version, pinnedSeriesKeys, pinsModifiedAt, continueReading, recentBooks, modifiedAt
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decodeIfPresent(Int.self, forKey: .version) ?? 1
        pinnedSeriesKeys = try values.decode([SeriesKey].self, forKey: .pinnedSeriesKeys)
        pinsModifiedAt = try values.decode(Date.self, forKey: .pinsModifiedAt)
        continueReading = try values.decodeIfPresent([HomeSeriesActivity].self, forKey: .continueReading) ?? []
        recentBooks = try values.decodeIfPresent([HomeBookActivity].self, forKey: .recentBooks) ?? []
        modifiedAt = try values.decode(Date.self, forKey: .modifiedAt)
    }
}

enum HomeSyncPolicy {
    /// A freshly written checkpoint may briefly precede Kavita's series
    /// aggregate refresh. Older zero-progress activity is safe to reconcile.
    static let providerProgressReconciliationGracePeriod: TimeInterval = 5 * 60

    static func mergeActivities(
        _ lhs: [HomeSeriesActivity],
        _ rhs: [HomeSeriesActivity],
        limit: Int = 20
    ) -> [HomeSeriesActivity] {
        var newest: [String: HomeSeriesActivity] = [:]
        for activity in lhs + rhs where (newest[activity.id]?.readAt ?? .distantPast) < activity.readAt {
            newest[activity.id] = activity
        }
        return Array(newest.values.sorted { $0.readAt > $1.readAt }.prefix(limit))
    }

    static func mergeBookActivities(
        _ lhs: [HomeBookActivity],
        _ rhs: [HomeBookActivity],
        limit: Int = 20
    ) -> [HomeBookActivity] {
        var newest: [String: HomeBookActivity] = [:]
        for activity in lhs + rhs where (newest[activity.id]?.readAt ?? .distantPast) < activity.readAt {
            newest[activity.id] = activity
        }
        return Array(newest.values.sorted { $0.readAt > $1.readAt }.prefix(limit))
    }

    static func preferredResumeBookID(
        serverID: String,
        seriesID: String,
        from activities: [HomeBookActivity]
    ) -> String? {
        preferredResumeBookIDs(serverID: serverID, from: activities)[seriesID]
    }

    static func preferredResumeBookIDs(
        serverID: String,
        from activities: [HomeBookActivity]
    ) -> [String: String] {
        var newestBySeries: [String: HomeBookActivity] = [:]
        for activity in activities where
            activity.serverID == serverID &&
            (activity.pageCount <= 0 || activity.page < activity.pageCount) {
            if (newestBySeries[activity.seriesID]?.readAt ?? .distantPast) < activity.readAt {
                newestBySeries[activity.seriesID] = activity
            }
        }
        return newestBySeries.mapValues(\.bookID)
    }

    static func resolveSeries(ids: [String], from available: [Series]) -> [Series] {
        let byRemoteID = Dictionary(
            available.map { ($0.key.remoteID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return ids.compactMap { byRemoteID[$0] }
    }

    static func mergeSeries(
        locallyActive: [Series],
        providerActive: [Series],
        limit: Int = 20
    ) -> [Series] {
        var seen = Set<String>()
        return Array((locallyActive + providerActive).filter { seen.insert($0.id).inserted }.prefix(limit))
    }

    /// Continue Reading, most recently read first. A series' time is the
    /// newer of Tsundoku's own reading (`activities`, from every device) and
    /// the server's last progress from any client (`Series.lastReadAt`, which
    /// includes KOReader and the web reader). Series with no known time follow
    /// the dated ones in their given order.
    static func recentFirst(
        _ series: [Series],
        activities: [HomeSeriesActivity],
        limit: Int = 20
    ) -> [Series] {
        var localReadAt: [String: Date] = [:]
        for activity in activities where (localReadAt[activity.id] ?? .distantPast) < activity.readAt {
            localReadAt[activity.id] = activity.readAt
        }
        var seen = Set<String>()
        let unique = series.filter { seen.insert($0.id).inserted }
        let dated = unique.enumerated().map { offset, value -> (offset: Int, series: Series, readAt: Date?) in
            let local = localReadAt["\(value.key.serverID.description):\(value.key.remoteID)"]
            let readAt = [local, value.lastReadAt].compactMap { $0 }.max()
            return (offset, value, readAt)
        }
        let sorted = dated.sorted { lhs, rhs in
            switch (lhs.readAt, rhs.readAt) {
            case let (left?, right?) where left != right: left > right
            case (.some, nil): true
            case (nil, .some): false
            default: lhs.offset < rhs.offset
            }
        }
        return Array(sorted.map(\.series).prefix(limit))
    }

    /// Catalog and batch endpoints carry fresh identity and aggregate progress
    /// but may omit detail metadata and collapse book counts to one. Preserve
    /// richer cached detail without hiding the provider's current in-progress
    /// state used to reconcile Continue Reading.
    static func preserveDetails(in fresh: Series, from cached: Series?) -> Series {
        guard let cached, cached.key == fresh.key else { return fresh }
        let hasDetailedBookCounts = cached.booksCount > 1
        return Series(
            key: fresh.key,
            libraryID: fresh.libraryID,
            title: fresh.title,
            catalogSortTitle: fresh.catalogSortTitle ?? cached.catalogSortTitle,
            summary: fresh.summary.isEmpty ? cached.summary : fresh.summary,
            status: fresh.status.isEmpty ? cached.status : fresh.status,
            readingDirection: fresh.readingDirection,
            genres: fresh.genres.isEmpty ? cached.genres : fresh.genres,
            tags: fresh.tags.isEmpty ? cached.tags : fresh.tags,
            booksCount: hasDetailedBookCounts ? cached.booksCount : fresh.booksCount,
            booksReadCount: hasDetailedBookCounts
                ? preservedBooksReadCount(fresh: fresh, cached: cached)
                : fresh.booksReadCount,
            booksInProgressCount: fresh.booksInProgressCount,
            lastModified: fresh.lastModified ?? cached.lastModified,
            libraryContentType: fresh.libraryContentType ?? cached.libraryContentType,
            pageCount: fresh.pageCount ?? cached.pageCount,
            pagesRead: fresh.pageCount == nil ? cached.pagesRead : fresh.pagesRead,
            lastReadAt: fresh.lastReadAt ?? cached.lastReadAt
        )
    }

    /// The cached read count, unless the fresh page totals show the series
    /// finished or reset since. Otherwise a stale count below the total
    /// would hold a finished series at 99% (`ReadingProgressPolicy`).
    private static func preservedBooksReadCount(fresh: Series, cached: Series) -> Int {
        guard let pageCount = fresh.pageCount, pageCount > 0, let pagesRead = fresh.pagesRead else {
            return cached.booksReadCount
        }
        if pagesRead >= pageCount { return cached.booksCount }
        if pagesRead == 0 { return 0 }
        return min(cached.booksReadCount, cached.booksCount - 1)
    }
}

enum WantToReadPolicy {
    /// Applies a confirmed add or removal to the cached list without waiting
    /// for the next full refresh. New additions appear first.
    static func updatedIDs(_ ids: [String], seriesID: String, included: Bool) -> [String] {
        let remaining = ids.filter { $0 != seriesID }
        return included ? [seriesID] + remaining : remaining
    }
}
