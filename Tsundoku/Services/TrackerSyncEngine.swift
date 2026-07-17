import Foundation
import Observation
import SwiftData

@MainActor @Observable
final class TrackerSyncEngine {
    private struct ClientIDs: Codable, Equatable {
        var aniList: String?
        var myAnimeList: String?

        subscript(service: TrackerService) -> String? {
            get { service == .aniList ? aniList : myAnimeList }
            set {
                if service == .aniList { aniList = newValue }
                else { myAnimeList = newValue }
            }
        }
    }

    private struct ClientIDSnapshot: Codable {
        var version = 1
        let clientIDs: ClientIDs
        let modifiedAt: Date
    }

    private let container: ModelContainer
    private let credentials: CredentialStore
    private let defaults: UserDefaults
    @ObservationIgnored private var malRefreshTask: Task<String, Error>?
    private(set) var connected: Set<TrackerService> = []

    init(modelContainer: ModelContainer, credentials: CredentialStore, defaults: UserDefaults = .standard) {
        self.container = modelContainer
        self.credentials = credentials
        self.defaults = defaults
        refreshConfiguration()
        Task {
            await reconcileKeychainConfiguration()
            await refreshConnections()
        }
    }

    func refreshConnections() async {
        var values: Set<TrackerService> = []
        if (try? await credentials.value(kind: .aniListToken, account: "default")) != nil { values.insert(.aniList) }
        if (try? await credentials.value(kind: .myAnimeListToken, account: "default")) != nil { values.insert(.myAnimeList) }
        connected = values
    }

    func configuredClientID(for service: TrackerService) -> String {
        if let saved = localClientIDs()[service]?.trimmingCharacters(in: .whitespacesAndNewlines), !saved.isEmpty {
            return saved
        }
        let saved = defaults.string(forKey: clientIDKey(for: service))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !saved.isEmpty { return saved }
        let bundleKey = service == .aniList ? "AniListClientID" : "MALClientID"
        return (Bundle.main.object(forInfoDictionaryKey: bundleKey) as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func setClientID(_ clientID: String, for service: TrackerService) {
        let normalized = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        var configuration = localClientIDs()
        configuration[service] = normalized.isEmpty ? nil : normalized
        let modifiedAt = Date.now
        persist(configuration, modifiedAt: modifiedAt)
        defaults.removeObject(forKey: clientIDKey(for: service))
        Task { try? await saveKeychainConfiguration(configuration, modifiedAt: modifiedAt) }
    }

    /// Reconciles user-entered OAuth configuration after SwiftData imports a
    /// newer CloudKit copy. Bundled Client IDs remain the final fallback.
    func refreshConfiguration() {
        var local = localClientIDs()
        var localModifiedAt = defaults.object(forKey: clientIDsModifiedAtKey) as? Date ?? .distantPast
        if local == ClientIDs() {
            for service in TrackerService.allCases {
                let legacy = defaults.string(forKey: clientIDKey(for: service))?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if let legacy, !legacy.isEmpty { local[service] = legacy }
            }
            if local != ClientIDs() {
                localModifiedAt = .now
                mirrorLocally(local, modifiedAt: localModifiedAt)
            }
        }

        let recordID = clientIDsRecordID
        let descriptor = FetchDescriptor<PreferenceRecord>(
            predicate: #Predicate { $0.id == recordID },
            sortBy: [SortDescriptor(\.modifiedAt, order: .reverse)]
        )
        let cloudRecord = try? container.mainContext.fetch(descriptor).first
        let cloud = cloudRecord.flatMap { try? JSONDecoder().decode(ClientIDs.self, from: $0.encodedPreferences) }
        if let cloudRecord, let cloud, cloudRecord.modifiedAt > localModifiedAt {
            mirrorLocally(cloud, modifiedAt: cloudRecord.modifiedAt)
        } else if local != ClientIDs(), cloudRecord == nil || localModifiedAt > (cloudRecord?.modifiedAt ?? .distantPast) {
            persist(local, modifiedAt: localModifiedAt)
        }
    }

    func reconcileKeychainConfiguration() async {
        let local = localClientIDs()
        let localModifiedAt = defaults.object(forKey: clientIDsModifiedAtKey) as? Date ?? .distantPast
        do {
            guard let value = try await credentials.value(kind: .trackerSetup, account: "default") else {
                guard local != ClientIDs() else { return }
                try await saveKeychainConfiguration(local, modifiedAt: localModifiedAt)
                return
            }
            guard let data = value.data(using: .utf8),
                  let snapshot = try? JSONDecoder().decode(ClientIDSnapshot.self, from: data) else { return }
            if localModifiedAt > snapshot.modifiedAt {
                try await saveKeychainConfiguration(local, modifiedAt: localModifiedAt)
            } else if local != snapshot.clientIDs || localModifiedAt != snapshot.modifiedAt {
                persist(snapshot.clientIDs, modifiedAt: snapshot.modifiedAt)
            }
        } catch {
            // CloudKit and the bundled IDs remain available as fallbacks.
        }
    }

    func eraseSyncedConfiguration() async throws {
        try await saveKeychainConfiguration(ClientIDs(), modifiedAt: .now)
        let recordID = clientIDsRecordID
        let descriptor = FetchDescriptor<PreferenceRecord>(predicate: #Predicate { $0.id == recordID })
        try container.mainContext.fetch(descriptor).forEach(container.mainContext.delete)
        try container.mainContext.save()
        defaults.removeObject(forKey: clientIDsDataKey)
        defaults.removeObject(forKey: clientIDsModifiedAtKey)
        TrackerService.allCases.forEach { defaults.removeObject(forKey: clientIDKey(for: $0)) }
    }

    func connect(_ service: TrackerService) async throws -> String {
        let oauth = TrackerOAuth()
        let id = configuredClientID(for: service)
        switch service {
        case .aniList:
            let token = try await oauth.authenticateAniList(clientID: id)
            let identity = try await AniListClient(token: token).identity()
            try await credentials.save(token, kind: .aniListToken, account: "default")
            await refreshConnections()
            return identity.name
        case .myAnimeList:
            let tokens = try await oauth.authenticateMAL(clientID: id)
            let identity = try await MyAnimeListClient(token: tokens.access).identity()
            try await credentials.save(tokens.access, kind: .myAnimeListToken, account: "default")
            if let refresh = tokens.refresh { try await credentials.save(refresh, kind: .myAnimeListRefreshToken, account: "default") }
            await refreshConnections()
            return identity.name
        }
    }

    func testConnection(_ service: TrackerService) async throws -> String {
        let identity = try await client(for: service).identity()
        return identity.name
    }

    func disconnect(_ service: TrackerService) async {
        switch service {
        case .aniList: try? await credentials.delete(kind: .aniListToken, account: "default")
        case .myAnimeList:
            try? await credentials.delete(kind: .myAnimeListToken, account: "default")
            try? await credentials.delete(kind: .myAnimeListRefreshToken, account: "default")
        }
        await refreshConnections()
    }

    func search(_ service: TrackerService, title: String) async throws -> [TrackerMedia] {
        let client = try await client(for: service)
        return try await client.search(title: title)
    }

    func link(series: Series, service: TrackerService, media: TrackerMedia, rule: TrackerProgressRule) throws {
        let context = container.mainContext
        let id = "\(series.key.serverID):\(series.key.remoteID):\(service.rawValue)"
        let descriptor = FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate { $0.id == id })
        if let existing = try context.fetch(descriptor).first { context.delete(existing) }
        context.insert(TrackerLinkRecord(serverID: series.key.serverID, seriesID: series.key.remoteID, service: service.rawValue, mediaID: media.id, mediaTitle: media.title, rule: rule))
        try context.save()
    }

    func serverDidAcknowledge(_ checkpoint: ReadingCheckpoint) async {
        guard checkpoint.completed else { return }
        let context = container.mainContext
        let bookID = checkpoint.book.remoteID
        let serverID = checkpoint.book.serverID.description
        guard let cached = try? context.fetch(FetchDescriptor<CachedBookRecord>(predicate: #Predicate {
            $0.remoteID == bookID && $0.serverID == serverID
        })).first,
              let completedBook = try? JSONDecoder().decode(Book.self, from: cached.payload) else { return }
        let seriesID = completedBook.seriesKey.remoteID
        let links = (try? context.fetch(FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate { $0.serverID == serverID && $0.seriesID == seriesID }))) ?? []
        let cachedBooks = (try? context.fetch(FetchDescriptor<CachedBookRecord>(predicate: #Predicate { $0.serverID == serverID && $0.seriesID == seriesID }))) ?? []
        var progressBooks = cachedBooks.compactMap { try? JSONDecoder().decode(Book.self, from: $0.payload) }.map {
            TrackerBookProgress(bookID: $0.key.remoteID, numberSort: $0.numberSort, completed: $0.completed || $0.key == checkpoint.book)
        }
        if !progressBooks.contains(where: { $0.bookID == checkpoint.book.remoteID }) {
            progressBooks.append(TrackerBookProgress(bookID: checkpoint.book.remoteID, numberSort: completedBook.numberSort, completed: true))
        }
        for link in links {
            guard let service = TrackerService(rawValue: link.service), let rule = try? JSONDecoder().decode(TrackerProgressRule.self, from: link.encodedRule) else { continue }
            let progress = rule.progress(completedBooks: progressBooks)
            let allComplete = !progressBooks.isEmpty && progressBooks.allSatisfy(\.completed)
            let mutation = TrackerMutationRecord(service: service.rawValue, mediaID: link.mediaID, progress: progress, status: allComplete ? "COMPLETED" : "CURRENT")
            context.insert(mutation)
            try? context.save()
            await flush(mutation)
        }
    }

    func retryPending() async {
        let mutations = (try? container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>())) ?? []
        for mutation in mutations where mutation.nextAttemptAt <= .now { await flush(mutation) }
    }

    private func flush(_ mutation: TrackerMutationRecord) async {
        guard let service = TrackerService(rawValue: mutation.service) else { return }
        do {
            let client = try await client(for: service)
            try await client.update(mediaID: mutation.mediaID, progress: mutation.progress, status: mutation.status)
            container.mainContext.delete(mutation)
            try? container.mainContext.save()
        } catch {
            mutation.attempts += 1
            mutation.lastError = error.localizedDescription
            mutation.nextAttemptAt = Date().addingTimeInterval(min(pow(2, Double(mutation.attempts)) * 30, 21_600))
            try? container.mainContext.save()
        }
    }

    private func client(for service: TrackerService) async throws -> any TrackerClient {
        switch service {
        case .aniList:
            guard let token = try await credentials.value(kind: .aniListToken, account: "default") else { throw TrackerClientError.notConfigured("AniList") }
            return AniListClient(token: token)
        case .myAnimeList:
            guard let token = try await credentials.value(kind: .myAnimeListToken, account: "default") else { throw TrackerClientError.notConfigured("MyAnimeList") }
            return MyAnimeListClient(token: token) { [weak self] in
                guard let self else { throw CancellationError() }
                return try await self.refreshMALAccessToken()
            }
        }
    }

    private func refreshMALAccessToken() async throws -> String {
        if let task = malRefreshTask { return try await task.value }
        let task = Task<String, Error> { [credentials] in
            guard let refreshToken = try await credentials.value(kind: .myAnimeListRefreshToken, account: "default") else {
                throw TrackerClientError.service("MyAnimeList authorization expired. Sign in again to reconnect.")
            }
            let clientID = configuredClientID(for: .myAnimeList)
            let tokens = try await TrackerOAuth.refreshMAL(clientID: clientID, refreshToken: refreshToken)
            try await credentials.save(tokens.access, kind: .myAnimeListToken, account: "default")
            if let refresh = tokens.refresh {
                try await credentials.save(refresh, kind: .myAnimeListRefreshToken, account: "default")
            }
            return tokens.access
        }
        malRefreshTask = task
        defer { malRefreshTask = nil }
        return try await task.value
    }

    private var clientIDsRecordID: String { "trackerClientIDs.global.v1" }
    private var clientIDsDataKey: String { "trackerClientIDs.global.data" }
    private var clientIDsModifiedAtKey: String { "trackerClientIDs.global.modifiedAt" }

    private func localClientIDs() -> ClientIDs {
        defaults.data(forKey: clientIDsDataKey)
            .flatMap { try? JSONDecoder().decode(ClientIDs.self, from: $0) }
            ?? ClientIDs()
    }

    private func persist(_ configuration: ClientIDs, modifiedAt: Date = .now) {
        mirrorLocally(configuration, modifiedAt: modifiedAt)
        guard let encoded = try? JSONEncoder().encode(configuration) else { return }
        let recordID = clientIDsRecordID
        let descriptor = FetchDescriptor<PreferenceRecord>(
            predicate: #Predicate { $0.id == recordID },
            sortBy: [SortDescriptor(\.modifiedAt, order: .reverse)]
        )
        if let record = try? container.mainContext.fetch(descriptor).first {
            record.encodedPreferences = encoded
            record.modifiedAt = modifiedAt
        } else {
            let record = PreferenceRecord(id: recordID, encodedValue: encoded)
            record.modifiedAt = modifiedAt
            container.mainContext.insert(record)
        }
        try? container.mainContext.save()
    }

    private func mirrorLocally(_ configuration: ClientIDs, modifiedAt: Date) {
        guard let encoded = try? JSONEncoder().encode(configuration) else { return }
        defaults.set(encoded, forKey: clientIDsDataKey)
        defaults.set(modifiedAt, forKey: clientIDsModifiedAtKey)
    }

    private func saveKeychainConfiguration(_ configuration: ClientIDs, modifiedAt: Date) async throws {
        let snapshot = ClientIDSnapshot(clientIDs: configuration, modifiedAt: modifiedAt)
        let data = try JSONEncoder().encode(snapshot)
        guard let value = String(data: data, encoding: .utf8) else { return }
        try await credentials.save(value, kind: .trackerSetup, account: "default")
    }

    private func clientIDKey(for service: TrackerService) -> String {
        "trackerClientID.\(service.rawValue)"
    }
}
