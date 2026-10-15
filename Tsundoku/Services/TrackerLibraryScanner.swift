import Foundation
import SwiftData

struct TrackerLibraryScanScope: Equatable, Sendable {
    let serverID: String
    let mangaLibraryIDs: [String]
}

enum TrackerLibraryScanActivity: Equatable, Sendable {
    case idle(lastCompletedAt: Date?)
    case scanning(processed: Int, total: Int)
    case rateLimited(until: Date)
    case failed(String)
}

actor TrackerLibraryScanner {
    typealias Search = @Sendable (TrackerService, String) async throws -> [TrackerMedia]
    typealias AutomaticLink = @Sendable (
        Series,
        TrackerService,
        TrackerMedia
    ) async throws -> TrackerLinkOutcome
    typealias StatusSink = @Sendable (TrackerService, TrackerLibraryScanActivity) async -> Void

    private struct Dependencies: Sendable {
        let search: Search
        let automaticLink: AutomaticLink
        let status: StatusSink
    }

    private struct ExistingState: Sendable {
        let outcome: TrackerMatchOutcome
        let identityRevision: String
        let policyVersion: Int
        let retryCount: Int
        let nextRetryAt: Date?
        let userDecision: TrackerMatchUserDecision?
    }

    private struct Item: Sendable {
        let series: Series
        let identity: TrackerSeriesIdentity
        let queries: [String]
        let existing: ExistingState?
    }

    private enum SearchResponse: Sendable {
        case success([TrackerMedia])
        case failure(Failure)
    }

    private struct Failure: Sendable {
        let message: String
        let kind: TrackerFailureKind
        let retryAfter: Date?
    }

    private enum LinkResponse: Sendable {
        case linked(TrackerMatchOutcome, Int)
        case failure(Failure, Int)
    }

    private let container: ModelContainer
    private let now: @Sendable () -> Date
    private var dependencies: Dependencies?
    private var generations: [TrackerService: Int] = [:]
    private var activeServerID: String?

    init(
        modelContainer: ModelContainer,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        container = modelContainer
        self.now = now
    }

    func configure(
        search: @escaping Search,
        automaticLink: @escaping AutomaticLink,
        status: @escaping StatusSink
    ) {
        dependencies = Dependencies(search: search, automaticLink: automaticLink, status: status)
    }

    func setActiveServer(_ serverID: String?) async {
        guard activeServerID != serverID else { return }
        activeServerID = serverID
        for service in TrackerService.allCases {
            generations[service, default: 0] += 1
            if let dependencies {
                await dependencies.status(service, .idle(lastCompletedAt: nil))
            }
        }
    }

    func cancel(service: TrackerService) async {
        generations[service, default: 0] += 1
        if let dependencies {
            await dependencies.status(service, .idle(lastCompletedAt: nil))
        }
    }

    func scan(
        service: TrackerService,
        scope: TrackerLibraryScanScope,
        force: Bool = false
    ) async {
        guard let dependencies else { return }
        if let activeServerID, activeServerID != scope.serverID { return }
        activeServerID = scope.serverID
        let generation = generations[service, default: 0] + 1
        generations[service] = generation

        do {
            let context = ModelContext(container)
            context.autosaveEnabled = false
            let items = try pendingItems(
                service: service,
                scope: scope,
                force: force,
                context: context
            )
            guard isCurrent(generation, service: service, serverID: scope.serverID) else { return }
            guard !items.isEmpty else {
                await dependencies.status(service, .idle(lastCompletedAt: now()))
                return
            }

            await dependencies.status(service, .scanning(processed: 0, total: items.count))
            var queryResponses: [String: SearchResponse] = [:]
            var rateLimitedUntil: Date?
            var processed = 0
            for item in items {
                guard isCurrent(generation, service: service, serverID: scope.serverID) else { return }
                let missingQueries = item.queries.filter {
                    queryResponses[TrackerMatchPolicy.normalized($0)] == nil
                }
                for batch in missingQueries.chunked(maxCount: 2) {
                    if let rateLimitedUntil, rateLimitedUntil > now() {
                        let failure = Failure(
                            message: "Tracker rate limit is active.",
                            kind: .rateLimit,
                            retryAfter: rateLimitedUntil
                        )
                        for query in batch {
                            queryResponses[TrackerMatchPolicy.normalized(query)] = .failure(failure)
                        }
                        continue
                    }
                    let values = await Self.performSearches(
                        service: service,
                        queries: batch,
                        search: dependencies.search
                    )
                    guard isCurrent(generation, service: service, serverID: scope.serverID) else { return }
                    for (query, response) in values {
                        queryResponses[TrackerMatchPolicy.normalized(query)] = response
                        if case .failure(let failure) = response, failure.kind == .rateLimit {
                            rateLimitedUntil = max(
                                rateLimitedUntil ?? .distantPast,
                                failure.retryAfter ?? now().addingTimeInterval(60)
                            )
                        }
                    }
                }

                let responses = item.queries.compactMap { queryResponses[TrackerMatchPolicy.normalized($0)] }
                if let failure = responses.compactMap({ response -> Failure? in
                    if case .failure(let failure) = response { return failure }
                    return nil
                }).first {
                    try persistFailure(failure, item: item, service: service, context: context)
                    processed += 1
                    await dependencies.status(service, .scanning(processed: processed, total: items.count))
                    if failure.kind == .rateLimit {
                        let retryAt = failure.retryAfter ?? now().addingTimeInterval(60)
                        await dependencies.status(service, .rateLimited(until: retryAt))
                    }
                    continue
                }

                var candidatesByID: [Int: TrackerMedia] = [:]
                for response in responses {
                    if case .success(let candidates) = response {
                        for candidate in candidates { candidatesByID[candidate.id] = candidate }
                    }
                }
                let evaluation = TrackerMatchPolicy.evaluate(
                    identity: item.identity,
                    candidates: Array(candidatesByID.values)
                )
                if let candidate = evaluation.automaticCandidate {
                    let response = await Self.performAutomaticLink(
                        item: item,
                        service: service,
                        candidate: candidate.media,
                        automaticLink: dependencies.automaticLink
                    )
                    guard isCurrent(generation, service: service, serverID: scope.serverID) else { return }
                    switch response {
                    case .linked(let outcome, let mediaID):
                        try persist(
                            item: item,
                            service: service,
                            outcome: outcome,
                            candidates: evaluation.candidates,
                            matchedMediaID: mediaID,
                            context: context
                        )
                    case .failure(let failure, let mediaID):
                        try persistFailure(
                            failure,
                            item: item,
                            service: service,
                            candidates: evaluation.candidates,
                            matchedMediaID: mediaID,
                            context: context
                        )
                    }
                } else {
                    try persist(
                        item: item,
                        service: service,
                        outcome: evaluation.outcome,
                        candidates: evaluation.candidates,
                        matchedMediaID: nil,
                        context: context
                    )
                }
                processed += 1
                await dependencies.status(service, .scanning(processed: processed, total: items.count))
            }

            guard isCurrent(generation, service: service, serverID: scope.serverID) else { return }
            if let rateLimitedUntil, rateLimitedUntil > now() {
                await dependencies.status(service, .rateLimited(until: rateLimitedUntil))
            } else {
                await dependencies.status(service, .idle(lastCompletedAt: now()))
            }
        } catch is CancellationError {
            return
        } catch {
            guard isCurrent(generation, service: service, serverID: scope.serverID) else { return }
            await dependencies.status(service, .failed(Self.sanitized(error.localizedDescription)))
        }
    }

    private func pendingItems(
        service: TrackerService,
        scope: TrackerLibraryScanScope,
        force: Bool,
        context: ModelContext
    ) throws -> [Item] {
        let serverID = scope.serverID
        let libraryIDs = scope.mangaLibraryIDs
        guard !libraryIDs.isEmpty else { return [] }
        let records = try context.fetch(FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate {
            $0.serverID == serverID && libraryIDs.contains($0.libraryID)
        }, sortBy: [SortDescriptor(\.title)]))
        let matchRecords = try context.fetch(FetchDescriptor<TrackerMatchRecord>(predicate: #Predicate {
            $0.serverID == serverID
        }))
        let existingByID = Dictionary(
            matchRecords.filter { $0.service == service.rawValue }.map { ($0.seriesID, $0) },
            uniquingKeysWith: { first, second in first.attemptedAt >= second.attemptedAt ? first : second }
        )
        let linkRecords = try context.fetch(FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate {
            $0.serverID == serverID
        }))
        let linksBySeries = Dictionary(
            TrackerLinkRecord.authoritative(linkRecords).filter { $0.service == service.rawValue }.map { ($0.seriesID, $0.stateRaw) },
            uniquingKeysWith: { _, newest in newest }
        )

        return records.compactMap { record in
            guard let series = try? JSONDecoder().decode(Series.self, from: record.payload),
                  series.libraryContentType == .manga,
                  !series.isHidden else { return nil }
            let identity = TrackerSeriesIdentity(series: series)
            let queries = identity.allTitles
                .filter { TrackerMatchPolicy.normalized($0).count >= 2 }
                .uniqued(by: TrackerMatchPolicy.normalized)
                .prefix(3)
            guard !queries.isEmpty else { return nil }

            if let linkState = linksBySeries[series.key.remoteID] {
                if linkState == TrackerLinkState.active.rawValue {
                    try? persist(
                        series: series,
                        identity: identity,
                        service: service,
                        outcome: .linked,
                        candidates: existingByID[series.key.remoteID]?.candidates ?? [],
                        matchedMediaID: existingByID[series.key.remoteID]?.matchedMediaID,
                        context: context
                    )
                    return nil
                }
                if linkState == TrackerLinkState.reviewRequired.rawValue {
                    try? persist(
                        series: series,
                        identity: identity,
                        service: service,
                        outcome: .matchFoundNeedsProgressReview,
                        candidates: existingByID[series.key.remoteID]?.candidates ?? [],
                        matchedMediaID: existingByID[series.key.remoteID]?.matchedMediaID,
                        context: context
                    )
                    return nil
                }
                if linkState == TrackerLinkState.needsRuleReview.rawValue {
                    try? persist(
                        series: series,
                        identity: identity,
                        service: service,
                        outcome: .matchFoundNeedsRuleReview,
                        candidates: existingByID[series.key.remoteID]?.candidates ?? [],
                        matchedMediaID: existingByID[series.key.remoteID]?.matchedMediaID,
                        context: context
                    )
                    return nil
                }
            }

            let existing = existingByID[series.key.remoteID].map {
                ExistingState(
                    outcome: $0.outcome,
                    identityRevision: $0.identityRevision,
                    policyVersion: $0.matchingPolicyVersion,
                    retryCount: $0.retryCount,
                    nextRetryAt: $0.nextRetryAt,
                    userDecision: $0.userDecisionRaw.flatMap(TrackerMatchUserDecision.init(rawValue:))
                )
            }
            guard shouldProcess(
                existing,
                identityRevision: identity.catalogRevision,
                force: force
            ) else { return nil }
            return Item(series: series, identity: identity, queries: Array(queries), existing: existing)
        }
    }

    private func shouldProcess(
        _ existing: ExistingState?,
        identityRevision: String,
        force: Bool
    ) -> Bool {
        guard let existing else { return true }
        let changed = existing.identityRevision != identityRevision
            || existing.policyVersion != TrackerMatchPolicy.version
        // Engine-owned resolution retries preserve the user's original choices.
        if existing.userDecision?.resolutionRememberExclusions != nil { return false }
        if existing.outcome == .temporarilyFailed, let retryAt = existing.nextRetryAt, retryAt > now() { return false }
        if changed { return true }
        if existing.outcome == .ignored { return false }
        if force { return true }
        switch existing.outcome {
        case .linked, .matchFoundNeedsProgressReview, .matchFoundNeedsRuleReview, .ambiguous, .noMatch, .ignored:
            return false
        case .temporarilyFailed:
            guard let nextRetryAt = existing.nextRetryAt else { return true }
            return nextRetryAt <= now()
        }
    }

    private nonisolated static func performSearches(
        service: TrackerService,
        queries: [String],
        search: @escaping Search
    ) async -> [(String, SearchResponse)] {
        await withTaskGroup(of: (String, SearchResponse).self) { group in
            for query in queries {
                group.addTask {
                    do {
                        return (query, .success(try await search(service, query)))
                    } catch is CancellationError {
                        return (
                            query,
                            .failure(Failure(message: "Cancelled", kind: .transient, retryAfter: nil))
                        )
                    } catch {
                        return (query, .failure(Self.failure(from: error)))
                    }
                }
            }
            var result: [(String, SearchResponse)] = []
            for await value in group { result.append(value) }
            return result
        }
    }

    private nonisolated static func performAutomaticLink(
        item: Item,
        service: TrackerService,
        candidate: TrackerMedia,
        automaticLink: @escaping AutomaticLink
    ) async -> LinkResponse {
        do {
            let outcome = try await automaticLink(item.series, service, candidate)
            switch outcome {
            case .linked:
                return .linked(.linked, candidate.id)
            case .reviewRequired:
                return .linked(.matchFoundNeedsProgressReview, candidate.id)
            case .ruleReviewRequired:
                return .linked(.matchFoundNeedsRuleReview, candidate.id)
            case .deferred:
                return .failure(
                    Failure(
                        message: "Waiting for a complete live Kavita series refresh.",
                        kind: .transient,
                        retryAfter: nil
                    ),
                    candidate.id
                )
            }
        } catch is CancellationError {
            return .failure(
                Failure(message: "Cancelled", kind: .transient, retryAfter: nil),
                candidate.id
            )
        } catch {
            return .failure(Self.failure(from: error), candidate.id)
        }
    }

    private func persistFailure(
        _ failure: Failure,
        item: Item,
        service: TrackerService,
        candidates: [TrackerMatchCandidate] = [],
        matchedMediaID: Int? = nil,
        context: ModelContext
    ) throws {
        let retryCount = (item.existing?.retryCount ?? 0) + 1
        let nextRetryAt: Date? = switch failure.kind {
        case .rateLimit:
            failure.retryAfter ?? now().addingTimeInterval(60)
        case .transient:
            now().addingTimeInterval(min(pow(2, Double(retryCount)) * 30, 21_600))
        case .authentication, .validation, .permanent:
            nil
        }
        try persist(
            item: item,
            service: service,
            outcome: .temporarilyFailed,
            candidates: candidates,
            matchedMediaID: matchedMediaID,
            retryCount: retryCount,
            nextRetryAt: nextRetryAt,
            lastError: failure.message,
            context: context
        )
    }

    private func persist(
        item: Item,
        service: TrackerService,
        outcome: TrackerMatchOutcome,
        candidates: [TrackerMatchCandidate],
        matchedMediaID: Int?,
        retryCount: Int = 0,
        nextRetryAt: Date? = nil,
        lastError: String? = nil,
        context: ModelContext
    ) throws {
        try persist(
            series: item.series,
            identity: item.identity,
            service: service,
            outcome: outcome,
            candidates: candidates,
            matchedMediaID: matchedMediaID,
            retryCount: retryCount,
            nextRetryAt: nextRetryAt,
            lastError: lastError,
            context: context
        )
    }

    private func persist(
        series: Series,
        identity: TrackerSeriesIdentity,
        service: TrackerService,
        outcome: TrackerMatchOutcome,
        candidates: [TrackerMatchCandidate],
        matchedMediaID: Int?,
        retryCount: Int = 0,
        nextRetryAt: Date? = nil,
        lastError: String? = nil,
        context: ModelContext
    ) throws {
        let id = TrackerMatchRecord.id(
            serverID: series.key.serverID.description,
            seriesID: series.key.remoteID,
            service: service
        )
        let record: TrackerMatchRecord
        if let existing = try context.fetch(FetchDescriptor<TrackerMatchRecord>(predicate: #Predicate {
            $0.id == id
        })).first {
            record = existing
        } else {
            record = TrackerMatchRecord(
                series: series,
                service: service,
                identity: identity,
                outcome: outcome
            )
            context.insert(record)
        }
        record.serverID = series.key.serverID.description
        record.seriesID = series.key.remoteID
        record.service = service.rawValue
        record.seriesTitle = series.title
        record.query = identity.preferredSearchTitle ?? ""
        record.identityRevision = identity.catalogRevision
        record.seriesPayload = (try? JSONEncoder().encode(series)) ?? Data()
        record.identityPayload = (try? JSONEncoder().encode(identity)) ?? Data()
        record.outcome = outcome
        record.candidatesPayload = (try? JSONEncoder().encode(Array(candidates.prefix(8)))) ?? Data()
        record.matchedMediaID = matchedMediaID
        record.attemptedAt = now()
        record.retryCount = retryCount
        record.nextRetryAt = nextRetryAt
        record.lastError = lastError
        record.matchingPolicyVersion = TrackerMatchPolicy.version
        try context.save()
    }

    private func isCurrent(_ generation: Int, service: TrackerService, serverID: String) -> Bool {
        generations[service] == generation && activeServerID == serverID && !Task.isCancelled
    }

    private static func failure(from error: Error) -> Failure {
        if let error = error as? TrackerClientError {
            let retryAfter: Date? = if case .rateLimited(let date) = error { date } else { nil }
            return Failure(
                message: sanitized(error.localizedDescription),
                kind: error.failureKind,
                retryAfter: retryAfter
            )
        }
        return Failure(
            message: sanitized(error.localizedDescription),
            kind: error is URLError ? .transient : .transient,
            retryAfter: nil
        )
    }

    private static func sanitized(_ message: String) -> String {
        let value = message
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        return value.count > 240 ? String(value.prefix(240)) + "…" : value
    }
}

private extension Array {
    func chunked(maxCount: Int) -> [[Element]] {
        guard maxCount > 0 else { return [] }
        return stride(from: 0, to: count, by: maxCount).map {
            Array(self[$0..<Swift.min($0 + maxCount, count)])
        }
    }

    func uniqued<Key: Hashable>(by key: (Element) -> Key) -> [Element] {
        var seen = Set<Key>()
        return filter { seen.insert(key($0)).inserted }
    }
}
