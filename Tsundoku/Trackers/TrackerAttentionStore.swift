import Foundation
import Observation
import SwiftData

struct TrackerAttentionSnapshot: Sendable {
    var groups: [TrackerAttentionSeries] = []
    var unassigned: [TrackerPendingUpdateSummary] = []
    var hasMatches = false
}

/// Each read owns its context on the utility executor. SwiftData models never
/// cross the actor boundary; only presentation values leave this worker.
enum TrackerAttentionLoader {
    /// Replace this series' cached catalog only with an exact complete live
    /// response. Partial/failed responses cannot prune files or clear exceptions.
    static func reconcileCatalog(container: ModelContainer, snapshot: TrackerSeriesSnapshot) async throws {
        guard snapshot.canPublish, let series = snapshot.liveSeries, let books = snapshot.liveBooks else { return }
        try await Task.detached(priority: .utility) {
            guard TrackerSeriesSnapshot.live(series: series, books: books, fetchedAt: snapshot.fetchedAt) == snapshot else { return }
            let context = ModelContext(container)
            context.autosaveEnabled = false
            let serverID = snapshot.serverID, seriesID = snapshot.seriesID
            let rows = try context.fetch(FetchDescriptor<CachedBookRecord>(predicate: #Predicate {
                $0.serverID == serverID && $0.seriesID == seriesID
            }))
            let byID = Dictionary(grouping: rows, by: \.remoteID)
            let liveIDs = Set(books.map { $0.key.remoteID })
            for row in rows where !liveIDs.contains(row.remoteID) && row.cachedAt <= snapshot.fetchedAt {
                context.delete(row)
            }
            for book in books {
                if let existing = byID[book.key.remoteID]?.max(by: { $0.cachedAt < $1.cachedAt }) {
                    guard existing.cachedAt <= snapshot.fetchedAt else { continue }
                    existing.payload = try JSONEncoder().encode(book)
                    existing.cachedAt = snapshot.fetchedAt
                    for duplicate in byID[book.key.remoteID] ?? [] where duplicate !== existing {
                        context.delete(duplicate)
                    }
                } else {
                    let row = CachedBookRecord(book: book)
                    row.cachedAt = snapshot.fetchedAt
                    context.insert(row)
                }
            }
            let seriesRows = try context.fetch(FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate {
                $0.serverID == serverID && $0.remoteID == seriesID
            }))
            for row in seriesRows where row.cachedAt <= snapshot.fetchedAt {
                row.payload = try JSONEncoder().encode(series)
                row.cachedAt = snapshot.fetchedAt
            }
            try context.save()
        }.value
    }

    static func load(container: ModelContainer, serverID: String?, seriesID: String? = nil,
                     updates: [TrackerPendingUpdateSummary]) async throws -> TrackerAttentionSnapshot {
        try await Task.detached(priority: .utility) {
            guard let serverID else {
                return TrackerAttentionSnapshot(unassigned: updates.filter { $0.serverID == nil })
            }
            let context = ModelContext(container)
            let matches = try context.fetch(FetchDescriptor<TrackerMatchRecord>(predicate: #Predicate {
                $0.serverID == serverID
            })).filter { seriesID == nil || $0.seriesID == seriesID }
            let links = try context.fetch(FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate {
                $0.serverID == serverID
            })).filter { seriesID == nil || $0.seriesID == seriesID }
            let ids = Array(Set(matches.map(\.seriesID) + links.map(\.seriesID)
                + updates.filter { $0.serverID == serverID }.compactMap(\.seriesID)))
            let series = try context.fetch(FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate {
                $0.serverID == serverID && ids.contains($0.remoteID)
            })).compactMap { try? JSONDecoder().decode(Series.self, from: $0.payload) }
            // Only active mappings inspect files. Unmatched/waiting/paused
            // series do not need a decoded copy of the entire library.
            let activeIDs = Array(Set(TrackerLinkRecord.authoritative(links).filter {
                !$0.progressSyncPaused && $0.stateRaw == TrackerLinkState.active.rawValue
            }.map(\.seriesID)))
            let books = try context.fetch(FetchDescriptor<CachedBookRecord>(predicate: #Predicate {
                $0.serverID == serverID && activeIDs.contains($0.seriesID)
            })).compactMap { try? JSONDecoder().decode(Book.self, from: $0.payload) }
            return TrackerAttentionSnapshot(groups: TrackerAttentionBuilder.groups(serverID: serverID,
                matches: matches, links: links, updates: updates, series: series, books: books),
                unassigned: updates.filter { $0.serverID == nil }, hasMatches: !matches.isEmpty)
        }.value
    }
}

/// Coalesces overlapping screen refreshes and rejects results for an old scope.
/// Refreshes are triggered by saved model changes, never by progress ticks.
@MainActor @Observable
final class TrackerAttentionStore {
    private(set) var snapshot = TrackerAttentionSnapshot()
    private(set) var hasLoaded = false
    private(set) var errorMessage: String?
    @ObservationIgnored private let load: @Sendable (ModelContainer, String?, [TrackerPendingUpdateSummary]) async throws -> TrackerAttentionSnapshot
    @ObservationIgnored private let container: ModelContainer
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var serverID: String?
    @ObservationIgnored private var updates: [TrackerPendingUpdateSummary] = []
    @ObservationIgnored private var worker: Task<Void, Never>?

    init(container: ModelContainer,
         load: @escaping @Sendable (ModelContainer, String?, [TrackerPendingUpdateSummary]) async throws -> TrackerAttentionSnapshot = {
             try await TrackerAttentionLoader.load(container: $0, serverID: $1, updates: $2)
         }) {
        self.container = container
        self.load = load
    }

    func refresh(serverID: String?, updates: [TrackerPendingUpdateSummary]) async {
        if self.serverID != serverID {
            self.serverID = serverID
            snapshot = .init()
            hasLoaded = false
            errorMessage = nil
        }
        self.updates = updates
        revision += 1
        if worker == nil {
            worker = Task { [weak self] in
                guard let self else { return }
                while true {
                    let requestedRevision = self.revision
                    let requestedServerID = self.serverID
                    do {
                        let result = try await self.load(self.container, requestedServerID, self.updates)
                        if requestedServerID == self.serverID {
                            self.snapshot = result
                            self.hasLoaded = true
                            self.errorMessage = nil
                        }
                    } catch {
                        if requestedRevision == self.revision {
                            self.errorMessage = "Couldn’t refresh tracker tasks. Reopen this page to try again."
                            self.hasLoaded = true
                        }
                    }
                    if requestedRevision == self.revision { break }
                }
                self.worker = nil
            }
        }
        await worker?.value
    }
}
