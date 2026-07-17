import Foundation
import Observation
import SwiftData

@MainActor @Observable
final class TrackerSyncEngine {
    private let container: ModelContainer
    private let credentials: CredentialStore
    private let defaults: UserDefaults
    private(set) var connected: Set<TrackerService> = []

    init(modelContainer: ModelContainer, credentials: CredentialStore, defaults: UserDefaults = .standard) {
        self.container = modelContainer
        self.credentials = credentials
        self.defaults = defaults
        Task { await refreshConnections() }
    }

    func refreshConnections() async {
        var values: Set<TrackerService> = []
        if (try? await credentials.value(kind: .aniListToken, account: "default")) != nil { values.insert(.aniList) }
        if (try? await credentials.value(kind: .myAnimeListToken, account: "default")) != nil { values.insert(.myAnimeList) }
        connected = values
    }

    func configuredClientID(for service: TrackerService) -> String {
        let saved = defaults.string(forKey: clientIDKey(for: service))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !saved.isEmpty { return saved }
        let bundleKey = service == .aniList ? "AniListClientID" : "MALClientID"
        return (Bundle.main.object(forInfoDictionaryKey: bundleKey) as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func setClientID(_ clientID: String, for service: TrackerService) {
        let normalized = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.isEmpty {
            defaults.removeObject(forKey: clientIDKey(for: service))
        } else {
            defaults.set(normalized, forKey: clientIDKey(for: service))
        }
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
            return MyAnimeListClient(token: token)
        }
    }

    private func clientIDKey(for service: TrackerService) -> String {
        "trackerClientID.\(service.rawValue)"
    }
}
