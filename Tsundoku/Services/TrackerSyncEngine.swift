import Foundation
import Observation
import SwiftData

enum TrackerAutomaticSetupOutcome: Equatable {
    case noAction
    case needsManualConfiguration([TrackerService])
}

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

        func removingKnownTestPlaceholders() -> ClientIDs {
            var copy = self
            for service in TrackerService.allCases {
                if let value = copy[service], TrackerClientIDConfiguration.isKnownTestPlaceholder(value) {
                    copy[service] = nil
                }
            }
            return copy
        }
    }

    private struct ClientIDSnapshot: Codable {
        var version = 1
        let clientIDs: ClientIDs
        let modifiedAt: Date
    }

    private struct LinkValue: Codable, Equatable {
        let id: String
        let serverID: String
        let seriesID: String
        let service: String
        let mediaID: Int
        let mediaTitle: String
        let mediaChapterCount: Int?
        let mediaVolumeCount: Int?
        let rule: TrackerProgressRule
        let lastAcknowledgedFingerprint: String?
        let stateRaw: String?
        let reconciliation: TrackerLinkReconciliation?
        let mappingNotice: String?
        let updatedAt: Date
    }

    private struct LinkSnapshot: Codable, Equatable {
        var version = 3
        let links: [LinkValue]
        let modifiedAt: Date
    }

    private let container: ModelContainer
    private let credentials: any TrackerCredentialStoring
    private let defaults: UserDefaults
    private let clientIDConfiguration: TrackerClientIDConfiguration
    private let now: @Sendable () -> Date
    private let oauthFactory: () -> any TrackerOAuthAuthorizing
    private let malTokenRefresher: @Sendable (String, String) async throws -> TrackerOAuthTokens
    private let clientFactory: (
        TrackerService,
        String,
        (@Sendable () async throws -> String)?
    ) -> any TrackerClient
    @ObservationIgnored private let libraryScanner: TrackerLibraryScanner
    @ObservationIgnored private var snapshotLoader: ((String, String) async throws -> TrackerSeriesSnapshot?)?
    @ObservationIgnored private var malRefreshTask: Task<String, Error>?
    @ObservationIgnored private var authoritativeSnapshots: [String: TrackerSeriesSnapshot] = [:]
    @ObservationIgnored private var flushingLinkIDs: Set<String> = []
    @ObservationIgnored private var flushWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]
    @ObservationIgnored private var activeOAuth: [TrackerService: any TrackerOAuthAuthorizing] = [:]
    @ObservationIgnored private var postConnectHandler: ((TrackerService) async -> Void)?
    @ObservationIgnored private var isLibraryScannerConfigured = false
    @ObservationIgnored private var lastHealthCheckAt: [TrackerService: Date] = [:]
    @ObservationIgnored private var suppressedLinkIDs: [String: Date] = [:]
    @ObservationIgnored private var noticeDismissTask: Task<Void, Never>?
    private(set) var connectionStates: [TrackerService: TrackerConnectionState] = [:]
    private(set) var lastSuccessfulConnectionChecks: [TrackerService: Date] = [:]
    private(set) var connected: Set<TrackerService> = []
    private(set) var libraryScanActivities: [TrackerService: TrackerLibraryScanActivity] = [:]
    private(set) var syncNotice: TrackerSyncNotice?

    static let healthCheckInterval: TimeInterval = 5 * 60

    init(
        modelContainer: ModelContainer,
        credentials: any TrackerCredentialStoring,
        defaults: UserDefaults = .standard,
        clientIDConfiguration: TrackerClientIDConfiguration = TrackerClientIDConfiguration(),
        now: @escaping @Sendable () -> Date = Date.init,
        oauthFactory: @escaping () -> any TrackerOAuthAuthorizing = { TrackerOAuth() },
        malTokenRefresher: @escaping @Sendable (String, String) async throws -> TrackerOAuthTokens = {
            try await TrackerOAuth.refreshMAL(clientID: $0, refreshToken: $1)
        },
        clientFactory: @escaping (
            TrackerService,
            String,
            (@Sendable () async throws -> String)?
        ) -> any TrackerClient = { service, token, refresh in
            switch service {
            case .aniList: AniListClient(token: token)
            case .myAnimeList: MyAnimeListClient(token: token, refreshAccessToken: refresh)
            }
        },
        performsStartupTasks: Bool = true
    ) {
        self.container = modelContainer
        self.credentials = credentials
        self.defaults = defaults
        self.clientIDConfiguration = clientIDConfiguration
        self.now = now
        self.oauthFactory = oauthFactory
        self.malTokenRefresher = malTokenRefresher
        self.clientFactory = clientFactory
        libraryScanner = TrackerLibraryScanner(modelContainer: modelContainer, now: now)
        refreshConfiguration()
        migrateLegacyTrackerState()
        if performsStartupTasks {
            Task {
                await reconcileKeychainConfiguration()
                await reconcileKeychainLinks()
                await reconcileKeychainPromptState()
                await refreshConnections()
                await retryPending()
            }
        }
    }

    func setSnapshotLoader(_ loader: @escaping (String, String) async throws -> TrackerSeriesSnapshot?) {
        snapshotLoader = loader
    }

    func setPostConnectHandler(_ handler: @escaping (TrackerService) async -> Void) {
        postConnectHandler = handler
    }

    func refreshConnections(force: Bool = true) async {
        for service in TrackerService.allCases where activeOAuth[service] == nil {
            if force || connectionHealthIsStale(for: service) {
                await refreshConnection(service)
            }
        }
    }

    func verifyHealthOnForeground() async {
        await refreshConnections(force: false)
    }

    func connectionState(for service: TrackerService) -> TrackerConnectionState {
        if let state = connectionStates[service] { return state }
        return clientIDResolution(for: service).source == .unavailable ? .notConfigured : .signedOut
    }

    func refreshConnection(_ service: TrackerService) async {
        guard activeOAuth[service] == nil else { return }
        let previousSession = try? await accountSession(for: service)
        if let previousSession {
            lastSuccessfulConnectionChecks[service] = previousSession.verifiedAt
        }
        let previousState = connectionState(for: service)
        let previousIdentity = previousState.identity ?? previousSession?.identity
        lastHealthCheckAt[service] = now()
        setConnectionState(.checking(previousIdentity), for: service)
        do {
            guard try await accessToken(for: service) != nil else {
                if let previousSession {
                    setConnectionState(
                        .reconnectRequired(previousSession.identity, "Authorization is no longer valid. Reconnect to continue syncing."),
                        for: service
                    )
                } else {
                    setConnectionState(
                        clientIDResolution(for: service).source == .unavailable ? .notConfigured : .signedOut,
                        for: service
                    )
                }
                return
            }
            if let expiresAt = previousSession?.expiresAt, expiresAt <= now() {
                if service == .myAnimeList {
                    _ = try await refreshMALAccessToken()
                } else {
                    setConnectionState(
                        .reconnectRequired(previousSession?.identity, "Authorization expired. Reconnect to continue syncing."),
                        for: service
                    )
                    return
                }
            }

            let identity = try await client(for: service).identity()
            if let previousIdentity = previousSession?.identity, previousIdentity.id != identity.id {
                setConnectionState(
                    .reconnectRequired(previousIdentity, "The tracker account changed. Reconnect to confirm the new account."),
                    for: service
                )
                return
            }
            let latestSession = (try? await accountSession(for: service)) ?? previousSession
            let session = TrackerAccountSession(
                identity: identity,
                verifiedAt: now(),
                expiresAt: latestSession?.expiresAt
            )
            try await saveAccountSession(session, for: service)
            lastSuccessfulConnectionChecks[service] = session.verifiedAt
            setConnectionState(.connected(session), for: service)
        } catch is CancellationError {
            setConnectionState(previousState, for: service)
        } catch {
            let prior: TrackerConnectionState = previousSession.map {
                .connected($0)
            } ?? previousState
            setConnectionState(failureState(for: error, previous: prior), for: service)
        }
    }

    func configuredClientID(for service: TrackerService) -> String {
        clientIDResolution(for: service).value ?? ""
    }

    func clientIDResolution(for service: TrackerService) -> TrackerClientIDResolution {
        clientIDConfiguration.resolve(service: service, manualOverride: localClientIDs()[service])
    }

    func manualClientIDOverride(for service: TrackerService) -> String {
        TrackerClientIDConfiguration.normalized(localClientIDs()[service]) ?? ""
    }

    func setClientID(_ clientID: String, for service: TrackerService) async {
        let proposed = TrackerClientIDConfiguration.normalized(clientID)
        let normalized = proposed.flatMap {
            TrackerClientIDConfiguration.isKnownTestPlaceholder($0) ? nil : $0
        }
        var configuration = localClientIDs()
        configuration[service] = normalized
        let modifiedAt = now()
        persist(configuration, modifiedAt: modifiedAt)
        defaults.removeObject(forKey: clientIDKey(for: service))
        try? await saveKeychainConfiguration(configuration, modifiedAt: modifiedAt)
        if let identity = connectionState(for: service).identity {
            setConnectionState(
                .reconnectRequired(identity, "OAuth configuration changed. Reconnect to continue syncing."),
                for: service
            )
        }
    }

    func resetClientIDToAppDefault(for service: TrackerService) async {
        await setClientID("", for: service)
    }

    /// Reconciles user-entered OAuth configuration after SwiftData imports a
    /// newer CloudKit copy. Bundled Client IDs remain the final fallback.
    func refreshConfiguration() {
        let storedLocal = localClientIDs()
        var local = storedLocal.removingKnownTestPlaceholders()
        var localModifiedAt = defaults.object(forKey: clientIDsModifiedAtKey) as? Date ?? .distantPast
        for service in TrackerService.allCases {
            if local[service] == nil {
                let legacy = defaults.string(forKey: clientIDKey(for: service))?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if let legacy, !legacy.isEmpty,
                   !TrackerClientIDConfiguration.isKnownTestPlaceholder(legacy) {
                    local[service] = legacy
                }
            }
            defaults.removeObject(forKey: clientIDKey(for: service))
        }
        if local != storedLocal {
            localModifiedAt = now()
            mirrorLocally(local, modifiedAt: localModifiedAt)
        }

        let recordID = clientIDsRecordID
        let descriptor = FetchDescriptor<PreferenceRecord>(
            predicate: #Predicate { $0.id == recordID },
            sortBy: [SortDescriptor(\.modifiedAt, order: .reverse)]
        )
        let cloudRecord = try? container.mainContext.fetch(descriptor).first
        let decodedCloud = cloudRecord.flatMap { try? JSONDecoder().decode(ClientIDs.self, from: $0.encodedPreferences) }
        let cloud = decodedCloud?.removingKnownTestPlaceholders()
        if local != storedLocal {
            if let cloud {
                for service in TrackerService.allCases where local[service] == nil {
                    local[service] = cloud[service]
                }
            }
            localModifiedAt = now()
            persist(local, modifiedAt: localModifiedAt)
        } else if let cloudRecord, let cloud, cloudRecord.modifiedAt > localModifiedAt {
            if cloud != decodedCloud {
                persist(cloud, modifiedAt: now())
            } else {
                mirrorLocally(cloud, modifiedAt: cloudRecord.modifiedAt)
            }
        } else if local != ClientIDs(), cloudRecord == nil || localModifiedAt > (cloudRecord?.modifiedAt ?? .distantPast) {
            persist(local, modifiedAt: localModifiedAt)
        }
    }

    func reconcileKeychainConfiguration() async {
        let local = localClientIDs()
        let localModifiedAt = defaults.object(forKey: clientIDsModifiedAtKey) as? Date ?? .distantPast
        do {
            guard let value = try await credentials.trackerValue(kind: .trackerSetup, account: "default") else {
                guard local != ClientIDs() else { return }
                try await saveKeychainConfiguration(local, modifiedAt: localModifiedAt)
                return
            }
            guard let data = value.data(using: .utf8),
                  let snapshot = try? JSONDecoder().decode(ClientIDSnapshot.self, from: data) else { return }
            let remote = snapshot.clientIDs.removingKnownTestPlaceholders()
            if remote != snapshot.clientIDs {
                let modifiedAt = now()
                persist(remote, modifiedAt: modifiedAt)
                try await saveKeychainConfiguration(remote, modifiedAt: modifiedAt)
                return
            }
            if localModifiedAt > snapshot.modifiedAt {
                try await saveKeychainConfiguration(local, modifiedAt: localModifiedAt)
            } else if local != remote || localModifiedAt != snapshot.modifiedAt {
                persist(remote, modifiedAt: snapshot.modifiedAt)
            }
        } catch {
            // CloudKit and the bundled IDs remain available as fallbacks.
        }
    }

    func eraseSyncedConfiguration() async throws {
        try await saveKeychainConfiguration(ClientIDs(), modifiedAt: now())
        try await saveKeychainLinks([], modifiedAt: now())
        let resetPromptState = TrackerPromptState(decisions: [], resetAt: now())
        persistPromptState(resetPromptState)
        try await saveKeychainPromptState(resetPromptState)
        let recordID = clientIDsRecordID
        let descriptor = FetchDescriptor<PreferenceRecord>(predicate: #Predicate { $0.id == recordID })
        try container.mainContext.fetch(descriptor).forEach(container.mainContext.delete)
        try container.mainContext.save()
        defaults.removeObject(forKey: clientIDsDataKey)
        defaults.removeObject(forKey: clientIDsModifiedAtKey)
        defaults.removeObject(forKey: promptStateDataKey)
        TrackerService.allCases.forEach { defaults.removeObject(forKey: clientIDKey(for: $0)) }
    }

    func connect(_ service: TrackerService) async throws -> String {
        guard activeOAuth[service] == nil else { throw TrackerOAuthError.authorizationInProgress }
        let oauth = oauthFactory()
        let id = configuredClientID(for: service)
        guard !id.isEmpty else { throw TrackerClientError.notConfigured(service.title) }
        let previous = connectionState(for: service)
        activeOAuth[service] = oauth
        setConnectionState(.connecting, for: service)
        defer {
            activeOAuth[service] = nil
        }

        do {
            let tokens: TrackerOAuthTokens
            switch service {
            case .aniList: tokens = try await oauth.authenticateAniList(clientID: id)
            case .myAnimeList: tokens = try await oauth.authenticateMAL(clientID: id)
            }
            if let expiresAt = tokens.expiresAt, expiresAt <= now() {
                throw TrackerClientError.authentication("The tracker returned an expired authorization. Reconnect the account.")
            }

            let identity = try await clientFactory(service, tokens.accessToken, nil).identity()
            try await persistAuthorizedSession(service: service, tokens: tokens, identity: identity)
            let session = TrackerAccountSession(identity: identity, verifiedAt: now(), expiresAt: tokens.expiresAt)
            lastSuccessfulConnectionChecks[service] = session.verifiedAt
            setConnectionState(.connected(session), for: service)
            await retryPending(userInitiated: true)
            if let postConnectHandler {
                Task(priority: .utility) { await postConnectHandler(service) }
            }
            return identity.name
        } catch is CancellationError {
            setConnectionState(previous, for: service)
            throw CancellationError()
        } catch {
            setConnectionState(failureState(for: error, previous: previous), for: service)
            throw error
        }
    }

    func cancelConnection(_ service: TrackerService) {
        activeOAuth[service]?.cancel()
    }

    func testConnection(_ service: TrackerService) async throws -> String {
        await refreshConnection(service)
        switch connectionState(for: service) {
        case .connected(let session): return session.identity.name
        case .reconnectRequired(_, let message): throw TrackerClientError.authentication(message)
        case .temporarilyUnavailable(_, let message): throw TrackerClientError.transient(message)
        case .rateLimited(_, let retryAt): throw TrackerClientError.rateLimited(retryAt)
        case .checking, .connecting: throw TrackerOAuthError.authorizationInProgress
        case .notConfigured: throw TrackerClientError.notConfigured(service.title)
        case .signedOut: throw TrackerClientError.authentication("Reconnect \(service.title) to resume syncing.")
        }
    }

    func disconnect(_ service: TrackerService) async throws {
        cancelConnection(service)
        await configureLibraryScannerIfNeeded()
        await libraryScanner.cancel(service: service)
        switch service {
        case .aniList:
            try await credentials.deleteTrackerValue(kind: .aniListToken, account: "default")
            try await credentials.deleteTrackerValue(kind: .aniListAccount, account: "default")
        case .myAnimeList:
            try await credentials.deleteTrackerValue(kind: .myAnimeListToken, account: "default")
            try await credentials.deleteTrackerValue(kind: .myAnimeListRefreshToken, account: "default")
            try await credentials.deleteTrackerValue(kind: .myAnimeListAccount, account: "default")
        }
        lastHealthCheckAt[service] = now()
        lastSuccessfulConnectionChecks.removeValue(forKey: service)
        setConnectionState(
            clientIDResolution(for: service).source == .unavailable ? .notConfigured : .signedOut,
            for: service
        )
    }

    func removeLinks(for service: TrackerService) async throws {
        let serviceRaw = service.rawValue
        let context = container.mainContext
        let links = try context.fetch(FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate {
            $0.service == serviceRaw
        }))
        let mutations = try context.fetch(FetchDescriptor<TrackerMutationRecord>(predicate: #Predicate {
            $0.service == serviceRaw
        }))
        let matches = try context.fetch(FetchDescriptor<TrackerMatchRecord>(predicate: #Predicate {
            $0.service == serviceRaw
        }))
        let removedAt = now()
        for link in links { suppressedLinkIDs[link.id] = removedAt }
        links.forEach(context.delete)
        mutations.forEach(context.delete)
        matches.forEach(context.delete)
        try context.save()
        try await saveKeychainLinks()
    }

    /// Removes exactly one local tracker relationship. This never calls a
    /// tracker client, so unlinking cannot reset or delete the remote entry.
    func unlink(series: Series, service: TrackerService) async throws {
        let serverID = series.key.serverID.description
        let seriesID = series.key.remoteID
        let serviceRaw = service.rawValue
        let linkID = "\(serverID):\(seriesID):\(serviceRaw)"
        let context = container.mainContext
        let links = try context.fetch(FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate {
            $0.id == linkID && $0.serverID == serverID && $0.seriesID == seriesID && $0.service == serviceRaw
        }))
        guard !links.isEmpty else { return }
        suppressedLinkIDs[linkID] = now()
        let mutations = try context.fetch(FetchDescriptor<TrackerMutationRecord>())
            .filter { normalizedLinkID(for: $0) == linkID }
        let matchID = TrackerMatchRecord.id(serverID: serverID, seriesID: seriesID, service: service)
        let matches = try context.fetch(FetchDescriptor<TrackerMatchRecord>(predicate: #Predicate {
            $0.id == matchID
        }))
        links.forEach(context.delete)
        mutations.forEach(context.delete)
        matches.forEach(context.delete)
        try context.save()
        try await saveKeychainLinks()
        presentNotice(.init(
            state: .succeeded,
            title: "Unlinked from \(service.title)",
            detail: "Future tracker sync stopped. The \(service.title) entry was not changed."
        ))
    }

    func activeServerDidChange(to serverID: String?) async {
        await configureLibraryScannerIfNeeded()
        await libraryScanner.setActiveServer(serverID)
    }

    func scanLibrary(
        serverID: String,
        mangaLibraryIDs: [String],
        service requestedService: TrackerService? = nil,
        force: Bool = false
    ) async {
        await configureLibraryScannerIfNeeded()
        let services = requestedService.map { [$0] }
            ?? connected.sorted { $0.rawValue < $1.rawValue }
        let scope = TrackerLibraryScanScope(
            serverID: serverID,
            mangaLibraryIDs: mangaLibraryIDs.sorted()
        )
        await withTaskGroup(of: Void.self) { group in
            for service in services where connected.contains(service) {
                group.addTask(priority: .utility) { [libraryScanner] in
                    await libraryScanner.scan(service: service, scope: scope, force: force)
                }
            }
        }
    }

    func ignoreMatch(recordID: String, decision: TrackerMatchUserDecision = .noSuitableMatch) throws {
        let context = container.mainContext
        let descriptor = FetchDescriptor<TrackerMatchRecord>(predicate: #Predicate { $0.id == recordID })
        guard let record = try context.fetch(descriptor).first else { return }
        record.outcome = .ignored
        record.userDecisionRaw = decision.rawValue
        record.userDecisionAt = now()
        record.nextRetryAt = nil
        record.lastError = nil
        try context.save()
    }

    func reconsiderMatch(recordID: String) throws {
        let context = container.mainContext
        let descriptor = FetchDescriptor<TrackerMatchRecord>(predicate: #Predicate { $0.id == recordID })
        guard let record = try context.fetch(descriptor).first else { return }
        record.outcome = .temporarilyFailed
        record.identityRevision = ""
        record.userDecisionRaw = TrackerMatchUserDecision.reconsider.rawValue
        record.userDecisionAt = now()
        record.retryCount = 0
        record.nextRetryAt = .distantPast
        record.lastError = nil
        try context.save()
    }

    func acceptMatch(recordID: String, mediaID: Int) async throws -> TrackerLinkOutcome {
        let descriptor = FetchDescriptor<TrackerMatchRecord>(predicate: #Predicate { $0.id == recordID })
        guard let initial = try container.mainContext.fetch(descriptor).first,
              let series = initial.series,
              let service = TrackerService(rawValue: initial.service),
              let candidate = initial.candidates.first(where: { $0.media.id == mediaID }) else {
            throw TrackerClientError.validation("This match is no longer available. Scan the library again.")
        }
        let outcome = try await linkAutomatically(
            series: series,
            service: service,
            media: candidate.media
        )
        if let record = try container.mainContext.fetch(descriptor).first {
            record.outcome = switch outcome {
            case .linked: .linked
            case .reviewRequired: .matchFoundNeedsProgressReview
            case .ruleReviewRequired: .matchFoundNeedsRuleReview
            case .deferred: .temporarilyFailed
            }
            record.matchedMediaID = mediaID
            record.userDecisionRaw = TrackerMatchUserDecision.accepted.rawValue
            record.userDecisionAt = now()
            record.attemptedAt = now()
            record.lastError = outcome == .deferred
                ? "Waiting for a complete live Kavita series refresh."
                : nil
            record.nextRetryAt = outcome == .deferred ? now().addingTimeInterval(60) : nil
            try container.mainContext.save()
        }
        return outcome
    }

    func resolveProgressConflict(recordID: String, useProviderProgress: Bool) async throws {
        let matchDescriptor = FetchDescriptor<TrackerMatchRecord>(predicate: #Predicate { $0.id == recordID })
        guard let initial = try container.mainContext.fetch(matchDescriptor).first,
              let service = TrackerService(rawValue: initial.service) else {
            throw TrackerClientError.validation("This review item is no longer available.")
        }
        let linkID = "\(initial.serverID):\(initial.seriesID):\(service.rawValue)"
        guard let link = linkRecord(id: linkID) else {
            throw TrackerClientError.validation("The saved tracker link is no longer available.")
        }

        if useProviderProgress {
            guard let snapshot = await authoritativeSnapshot(
                serverID: initial.serverID,
                seriesID: initial.seriesID
            ) else {
                throw TrackerClientError.transient("Refresh this Kavita series before resolving its tracker progress.")
            }
            link.stateRaw = TrackerLinkState.active.rawValue
            link.updatedAt = now()
            try container.mainContext.save()
            try? await saveKeychainLinks()
            await publish(snapshot: snapshot, links: [link])
            if let record = try container.mainContext.fetch(matchDescriptor).first {
                record.outcome = .linked
                record.userDecisionRaw = TrackerMatchUserDecision.useProviderProgress.rawValue
                record.userDecisionAt = now()
                record.lastError = nil
                record.nextRetryAt = nil
                try container.mainContext.save()
            }
        } else {
            let mutations = try container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>(predicate: #Predicate {
                $0.linkID == linkID
            }))
            mutations.forEach(container.mainContext.delete)
            container.mainContext.delete(link)
            if let record = try container.mainContext.fetch(matchDescriptor).first {
                record.outcome = .ignored
                record.userDecisionRaw = TrackerMatchUserDecision.keepUnlinked.rawValue
                record.userDecisionAt = now()
                record.nextRetryAt = nil
            }
            try container.mainContext.save()
            try? await saveKeychainLinks()
        }
    }

    func recordManualMatchOutcome(recordID: String, outcome: TrackerLinkOutcome) throws {
        let descriptor = FetchDescriptor<TrackerMatchRecord>(predicate: #Predicate { $0.id == recordID })
        guard let record = try container.mainContext.fetch(descriptor).first else { return }
        record.outcome = switch outcome {
        case .linked: .linked
        case .reviewRequired: .matchFoundNeedsProgressReview
        case .ruleReviewRequired: .matchFoundNeedsRuleReview
        case .deferred: .temporarilyFailed
        }
        record.userDecisionRaw = TrackerMatchUserDecision.accepted.rawValue
        record.userDecisionAt = now()
        record.attemptedAt = now()
        record.lastError = outcome == .deferred
            ? "Waiting for a complete live Kavita series refresh."
            : nil
        record.nextRetryAt = outcome == .deferred ? now().addingTimeInterval(60) : nil
        try container.mainContext.save()
    }

    func hasLinks(for service: TrackerService) -> Bool {
        let serviceRaw = service.rawValue
        let descriptor = FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate { $0.service == serviceRaw })
        return ((try? container.mainContext.fetchCount(descriptor)) ?? 0) > 0
    }

    func counts(for service: TrackerService, serverID: String? = nil) -> TrackerServiceCounts {
        let serviceRaw = service.rawValue
        let links = ((try? container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>())) ?? [])
            .filter { $0.service == serviceRaw && (serverID == nil || $0.serverID == serverID) }
        let linkIDs = Set(links.map(\.id))
        let mutations = ((try? container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>())) ?? [])
            .filter { mutation in
                mutation.service == serviceRaw
                    && (serverID == nil || linkIDs.contains(normalizedLinkID(for: mutation)))
            }
        let reviews = ((try? container.mainContext.fetch(FetchDescriptor<TrackerMatchRecord>())) ?? [])
            .filter {
                $0.service == serviceRaw
                    && (serverID == nil || $0.serverID == serverID)
                    && $0.outcome != .linked
                    && $0.outcome != .ignored
            }
        return TrackerServiceCounts(linked: links.count, pending: mutations.count, review: reviews.count)
    }

    func linkDetails(for series: Series) -> [TrackerLinkDetail] {
        let serverID = series.key.serverID.description
        let seriesID = series.key.remoteID
        let records = ((try? container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>())) ?? [])
            .filter { $0.serverID == serverID && $0.seriesID == seriesID }
        return records.compactMap { record in
            guard let service = TrackerService(rawValue: record.service),
                  let rule = try? JSONDecoder().decode(TrackerProgressRule.self, from: record.encodedRule) else {
                return nil
            }
            return TrackerLinkDetail(
                service: service,
                mediaTitle: record.mediaTitle,
                mediaID: record.mediaID,
                ruleDescription: TrackerProgressRuleDescription.describe(rule),
                stateDescription: linkStateDescription(record)
            )
        }
        .sorted { $0.service.rawValue < $1.service.rawValue }
    }

    func seriesLinkStatus(for series: Series) -> TrackerSeriesLinkStatus {
        let serverID = series.key.serverID.description
        let seriesID = series.key.remoteID
        let links = ((try? container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>())) ?? [])
            .filter { $0.serverID == serverID && $0.seriesID == seriesID }
        guard !links.isEmpty else { return .notLinked }

        let services = links.compactMap { TrackerService(rawValue: $0.service) }
        let linkIDs = Set(links.map(\.id))
        let mutations = ((try? container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>())) ?? [])
            .filter { linkIDs.contains(normalizedLinkID(for: $0)) }
        if let review = links.first(where: {
            $0.stateRaw == TrackerLinkState.reviewRequired.rawValue
                || $0.stateRaw == TrackerLinkState.needsRuleReview.rawValue
                || $0.stateRaw == TrackerLinkState.pendingReconciliation.rawValue
        }), let service = TrackerService(rawValue: review.service) {
            return TrackerSeriesLinkStatus(
                kind: .needsReview,
                title: "Tracker review",
                value: "\(service.title) link needs review",
                symbol: "exclamationmark.bubble",
                recoveryService: service
            )
        }
        if let service = services.first(where: { service in
            switch connectionState(for: service) {
            case .notConfigured, .signedOut, .reconnectRequired: true
            default: false
            }
        }) {
            return TrackerSeriesLinkStatus(
                kind: .reconnectRequired,
                title: "Reconnect \(service.title)",
                value: "\(service.title) must be reconnected before this link can sync",
                symbol: "person.crop.circle.badge.exclamationmark",
                recoveryService: service
            )
        }
        if let failed = mutations.first(where: {
            $0.automaticRetryStopped
                || $0.failureKindRaw == TrackerFailureKind.validation.rawValue
                || $0.failureKindRaw == TrackerFailureKind.permanent.rawValue
        }), let service = TrackerService(rawValue: failed.service) {
            return TrackerSeriesLinkStatus(
                kind: .failed,
                title: "Tracker update failed",
                value: "The last \(service.title) update needs attention",
                symbol: "exclamationmark.circle",
                recoveryService: service
            )
        }
        if let pending = mutations.first, let service = TrackerService(rawValue: pending.service) {
            return TrackerSeriesLinkStatus(
                kind: .pendingSync,
                title: "Tracker update pending",
                value: "Waiting to update \(service.title)",
                symbol: "clock.arrow.trianglehead.2.counterclockwise.rotate.90",
                recoveryService: service
            )
        }
        let names = services.map(\.title).sorted().joined(separator: " and ")
        return TrackerSeriesLinkStatus(
            kind: .healthy,
            title: "Tracker linked",
            value: "Linked with \(names)",
            symbol: "checkmark.circle",
            recoveryService: services.first
        )
    }

    func pendingUpdateSummaries() -> [TrackerPendingUpdateSummary] {
        let context = container.mainContext
        let mutations = (try? context.fetch(FetchDescriptor<TrackerMutationRecord>())) ?? []
        let links = (try? context.fetch(FetchDescriptor<TrackerLinkRecord>())) ?? []
        let cached = (try? context.fetch(FetchDescriptor<CachedSeriesRecord>())) ?? []
        let profiles = (try? context.fetch(FetchDescriptor<ServerProfileRecord>())) ?? []
        let linksByID = Dictionary(links.map { ($0.id, $0) }, uniquingKeysWith: { first, second in
            first.updatedAt >= second.updatedAt ? first : second
        })
        let seriesByID = Dictionary(cached.compactMap { record -> (String, Series)? in
            guard let series = try? JSONDecoder().decode(Series.self, from: record.payload) else { return nil }
            return ("\(record.serverID):\(record.remoteID)", series)
        }, uniquingKeysWith: { first, _ in first })
        let providerByServer = Dictionary(profiles.map {
            ($0.id, ServerKind(rawValue: $0.providerRaw)?.title ?? "content server")
        }, uniquingKeysWith: { first, _ in first })

        return mutations.compactMap { mutation in
            guard let service = TrackerService(rawValue: mutation.service) else { return nil }
            let resolvedLinkID = normalizedLinkID(for: mutation)
            let link = linksByID[resolvedLinkID]
            let seriesKey = link.map { "\($0.serverID):\($0.seriesID)" }
            let series = seriesKey.flatMap { seriesByID[$0] }
            let title = series?.title ?? link?.mediaTitle ?? "Series unavailable"
            let failureKind = mutation.failureKindRaw.flatMap(TrackerFailureKind.init(rawValue:))
            let providerName = link.flatMap { providerByServer[$0.serverID] } ?? "content-server"
            return TrackerPendingUpdateSummary(
                id: mutation.id,
                service: service,
                title: title,
                detail: pendingUpdateDescription(
                    mutation: mutation,
                    service: service,
                    providerName: providerName,
                    failureKind: failureKind
                ),
                serverID: link?.serverID,
                seriesID: link?.seriesID,
                canOpenSeries: series != nil,
                canRetry: failureKind == nil || failureKind == .rateLimit || failureKind == .transient,
                needsReconnect: failureKind == .authentication,
                diagnostics: [
                    "Service: \(service.title)",
                    "Link: \(resolvedLinkID)",
                    "Media ID: \(mutation.mediaID)",
                    "Attempts: \(mutation.attempts)",
                    "Failure category: \(failureKind?.rawValue ?? "queued")",
                    "Automatic retry stopped: \(mutation.automaticRetryStopped)"
                ].joined(separator: "\n"),
                series: series
            )
        }
        .sorted { lhs, rhs in
            if lhs.title != rhs.title { return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending }
            return lhs.service.rawValue < rhs.service.rawValue
        }
    }

    func search(_ service: TrackerService, title: String) async throws -> [TrackerMedia] {
        do {
            let client = try await client(for: service)
            return try await client.search(title: title)
        } catch {
            recordConnectionFailure(error, service: service)
            throw error
        }
    }

    private func configureLibraryScannerIfNeeded() async {
        guard !isLibraryScannerConfigured else { return }
        isLibraryScannerConfigured = true
        await libraryScanner.configure(
            search: { [weak self] service, title in
                guard let self else { throw CancellationError() }
                return try await self.search(service, title: title)
            },
            automaticLink: { [weak self] series, service, media in
                guard let self else { throw CancellationError() }
                return try await self.linkAutomatically(
                    series: series,
                    service: service,
                    media: media
                )
            },
            status: { [weak self] service, activity in
                await self?.setLibraryScanActivity(activity, for: service)
            }
        )
    }

    private func setLibraryScanActivity(
        _ activity: TrackerLibraryScanActivity,
        for service: TrackerService
    ) {
        libraryScanActivities[service] = activity
    }

    func linkedServices(for series: Series) -> Set<TrackerService> {
        let serverID = series.key.serverID.description
        let seriesID = series.key.remoteID
        let records = (try? container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate {
            $0.serverID == serverID && $0.seriesID == seriesID
        }))) ?? []
        return Set(records.compactMap { TrackerService(rawValue: $0.service) })
    }

    func linkedMediaTitle(for series: Series, service: TrackerService) -> String? {
        let serverID = series.key.serverID.description
        let seriesID = series.key.remoteID
        let serviceRaw = service.rawValue
        return try? container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate {
            $0.serverID == serverID && $0.seriesID == seriesID && $0.service == serviceRaw
        })).first?.mediaTitle
    }

    func prepareAutomaticTracking(
        for series: Series,
        liveBooks: [Book]? = nil
    ) async -> TrackerAutomaticSetupOutcome {
        if let liveBooks { rememberAuthoritativeSnapshot(for: series, books: liveBooks) }
        guard trackingAllowed(
            serverID: series.key.serverID.description,
            seriesID: series.key.remoteID
        ) else { return .noAction }
        let unlinked = connected.subtracting(linkedServices(for: series))
            .sorted { $0.rawValue < $1.rawValue }
        guard !unlinked.isEmpty else { return .noAction }

        var uncertain: [TrackerService] = []
        for service in unlinked {
            do {
                let candidates = try await search(service, title: series.title)
                guard let match = TrackerMatchPolicy.confidentMatch(for: series.title, in: candidates) else {
                    uncertain.append(service)
                    continue
                }
                let outcome = try await link(
                    series: series,
                    service: service,
                    media: match,
                    rule: .chaptersFromBookNumber(offset: 0)
                )
                if case .reviewRequired = outcome { uncertain.append(service) }
                if case .ruleReviewRequired = outcome { uncertain.append(service) }
            } catch {
                // A temporary tracker or network error is retried on a future
                // series refresh and must not consume the one-time prompt.
            }
        }

        guard !uncertain.isEmpty else { return .noAction }
        let seriesID = series.key.id
        let state = localPromptState()
        guard !state.decisions.contains(where: { $0.seriesID == seriesID }) else { return .noAction }
        return .needsManualConfiguration(uncertain)
    }

    func recordPromptDecision(for series: Series) {
        let current = localPromptState()
        let state = TrackerPromptSyncPolicy.merge(
            current,
            TrackerPromptState(
                decisions: [TrackerPromptDecision(seriesID: series.key.id, handledAt: now())],
                resetAt: nil
            )
        )
        persistPromptState(state)
        Task { try? await saveKeychainPromptState(state) }
    }

    /// Reconciles tracker progress only from a successful complete live series
    /// response. Cached rows remain presentation/offline data and never prove
    /// that an empty or partial catalog is safe to publish.
    func syncLinkedProgress(for series: Series, liveBooks: [Book]? = nil) async {
        let snapshot = liveBooks.flatMap { rememberAuthoritativeSnapshot(for: series, books: $0) }
        guard !linkedServices(for: series).isEmpty else { return }
        await syncSeries(
            serverID: series.key.serverID.description,
            seriesID: series.key.remoteID,
            suppliedSnapshot: snapshot
        )
    }

    func link(
        series: Series,
        service: TrackerService,
        media: TrackerMedia,
        rule: TrackerProgressRule
    ) async throws -> TrackerLinkOutcome {
        let context = container.mainContext
        let id = "\(series.key.serverID):\(series.key.remoteID):\(service.rawValue)"
        suppressedLinkIDs.removeValue(forKey: id)
        let descriptor = FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate { $0.id == id })
        let record: TrackerLinkRecord
        var previousServiceAndMedia: (service: String, mediaID: Int)?
        if let existing = try context.fetch(descriptor).first {
            previousServiceAndMedia = (existing.service, existing.mediaID)
            existing.service = service.rawValue
            existing.mediaID = media.id
            existing.mediaTitle = media.title
            existing.mediaChapterCount = media.chapterCount
            existing.mediaVolumeCount = media.volumeCount
            existing.encodedRule = try JSONEncoder().encode(rule)
            existing.lastAcknowledgedFingerprint = nil
            existing.stateRaw = TrackerLinkState.pendingReconciliation.rawValue
            existing.reconciliationPayload = Data()
            existing.mappingNotice = nil
            existing.updatedAt = .now
            record = existing
        } else {
            record = TrackerLinkRecord(
                serverID: series.key.serverID,
                seriesID: series.key.remoteID,
                service: service.rawValue,
                mediaID: media.id,
                mediaTitle: media.title,
                mediaChapterCount: media.chapterCount,
                mediaVolumeCount: media.volumeCount,
                rule: rule
            )
            context.insert(record)
        }
        let mutations = (try? context.fetch(FetchDescriptor<TrackerMutationRecord>())) ?? []
        for mutation in mutations where mutation.linkID == id
            || (mutation.linkID.isEmpty
                && ((mutation.service == service.rawValue && mutation.mediaID == media.id)
                    || (mutation.service == previousServiceAndMedia?.service
                        && mutation.mediaID == previousServiceAndMedia?.mediaID))) {
            context.delete(mutation)
        }
        try context.save()
        try? await saveKeychainLinks()

        if rule.isDisabled {
            record.stateRaw = TrackerLinkState.active.rawValue
            record.mappingNotice = "Progress syncing is disabled for this link."
            try context.save()
            try? await saveKeychainLinks()
            return .linked
        }
        guard let snapshot = await authoritativeSnapshot(
            serverID: record.serverID,
            seriesID: record.seriesID
        ) else {
            return .deferred
        }
        return try await reconcileInitialLink(record, snapshot: snapshot)
    }

    private func linkAutomatically(
        series: Series,
        service: TrackerService,
        media: TrackerMedia
    ) async throws -> TrackerLinkOutcome {
        guard trackingAllowed(
            serverID: series.key.serverID.description,
            seriesID: series.key.remoteID
        ) else {
            throw TrackerClientError.validation("Only eligible Kavita Manga libraries are scanned automatically.")
        }
        guard let snapshot = await authoritativeSnapshot(
            serverID: series.key.serverID.description,
            seriesID: series.key.remoteID
        ) else {
            return .deferred
        }
        let units = Set(snapshot.books.map(\.trackerProgressUnit))
        guard units.count == 1, let unit = units.first else {
            let message = "This catalog mixes chapters, volumes, or unknown item types. Choose a progress mapping before syncing."
            try saveRuleReviewLink(series: series, service: service, media: media, message: message)
            try? await saveKeychainLinks()
            return .ruleReviewRequired(message)
        }
        return try await link(
            series: series,
            service: service,
            media: media,
            rule: unit == .volume
                ? .volumesFromBookNumber(offset: 0)
                : .chaptersFromBookNumber(offset: 0)
        )
    }

    private func saveRuleReviewLink(
        series: Series,
        service: TrackerService,
        media: TrackerMedia,
        message: String
    ) throws {
        let context = container.mainContext
        let id = "\(series.key.serverID):\(series.key.remoteID):\(service.rawValue)"
        let descriptor = FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate { $0.id == id })
        let record = try context.fetch(descriptor).first ?? TrackerLinkRecord(
            serverID: series.key.serverID,
            seriesID: series.key.remoteID,
            service: service.rawValue,
            mediaID: media.id,
            mediaTitle: media.title,
            mediaChapterCount: media.chapterCount,
            mediaVolumeCount: media.volumeCount,
            rule: .manualPerItem([:]),
            state: .needsRuleReview
        )
        if record.modelContext == nil { context.insert(record) }
        record.mediaID = media.id
        record.mediaTitle = media.title
        record.mediaChapterCount = media.chapterCount
        record.mediaVolumeCount = media.volumeCount
        record.encodedRule = try JSONEncoder().encode(TrackerProgressRule.manualPerItem([:]))
        record.lastAcknowledgedFingerprint = nil
        record.reconciliationPayload = Data()
        markRuleReview(record, message: message)
        try context.save()
    }

    func reconcileKeychainLinks() async {
        let local = linkValues()
        do {
            guard let value = try await credentials.trackerValue(kind: .trackerLinks, account: "default") else {
                guard !local.isEmpty else { return }
                try await saveKeychainLinks(local)
                return
            }
            guard let data = value.data(using: .utf8),
                  let snapshot = try? JSONDecoder().decode(LinkSnapshot.self, from: data) else { return }
            var newest: [String: LinkValue] = [:]
            for link in snapshot.links { newest[link.id] = link }
            for link in local where link.updatedAt > snapshot.modifiedAt
                && (newest[link.id]?.updatedAt ?? .distantPast) < link.updatedAt {
                newest[link.id] = link
            }
            var merged: [LinkValue] = []
            for link in newest.values {
                if let removedAt = suppressedLinkIDs[link.id] {
                    guard link.updatedAt > removedAt else { continue }
                    suppressedLinkIDs.removeValue(forKey: link.id)
                }
                merged.append(link)
            }
            merged.sort { $0.id < $1.id }
            if applyLinkValues(merged) { try container.mainContext.save() }
            if merged != snapshot.links { try await saveKeychainLinks(merged) }
        } catch {
            // CloudKit-backed tracker links remain the fallback.
        }
    }

    func serverDidAcknowledge(_ checkpoint: ReadingCheckpoint) async {
        guard checkpoint.completed else { return }
        let serverID = checkpoint.book.serverID.description
        let seriesID = checkpoint.remoteContext?.seriesID ?? cachedSeriesID(for: checkpoint.book)
        guard let seriesID else { return }
        // The content-server acknowledgement authorizes a refresh, not a write
        // from whatever subset happens to be cached on this device.
        await syncSeries(serverID: serverID, seriesID: seriesID)
    }

    private func syncSeries(
        serverID: String,
        seriesID: String,
        suppliedSnapshot: TrackerSeriesSnapshot? = nil
    ) async {
        guard trackingAllowed(serverID: serverID, seriesID: seriesID) else { return }
        let context = container.mainContext
        let links = (try? context.fetch(FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate {
            $0.serverID == serverID && $0.seriesID == seriesID
        }))) ?? []
        guard !links.isEmpty else { return }
        let resolvedSnapshot: TrackerSeriesSnapshot?
        if let suppliedSnapshot {
            resolvedSnapshot = suppliedSnapshot
        } else {
            resolvedSnapshot = await authoritativeSnapshot(serverID: serverID, seriesID: seriesID)
        }
        guard let snapshot = resolvedSnapshot, snapshot.canPublish else { return }

        for link in links where link.stateRaw == TrackerLinkState.pendingReconciliation.rawValue {
            _ = try? await reconcileInitialLink(link, snapshot: snapshot)
        }
        await publish(snapshot: snapshot, links: links)
    }

    @discardableResult
    private func rememberAuthoritativeSnapshot(for series: Series, books: [Book]) -> TrackerSeriesSnapshot? {
        guard let snapshot = TrackerSeriesSnapshot.live(series: series, books: books) else { return nil }
        authoritativeSnapshots[snapshotKey(serverID: snapshot.serverID, seriesID: snapshot.seriesID)] = snapshot
        return snapshot
    }

    private func authoritativeSnapshot(serverID: String, seriesID: String) async -> TrackerSeriesSnapshot? {
        let key = snapshotKey(serverID: serverID, seriesID: seriesID)
        if let existing = authoritativeSnapshots[key],
           existing.canPublish,
           existing.fetchedAt.timeIntervalSinceNow > -300 {
            return existing
        }
        guard let snapshotLoader else { return nil }
        do {
            guard let loaded = try await snapshotLoader(serverID, seriesID), loaded.canPublish else { return nil }
            authoritativeSnapshots[key] = loaded
            return loaded
        } catch {
            return nil
        }
    }

    private func snapshotKey(serverID: String, seriesID: String) -> String { "\(serverID):\(seriesID)" }

    private func cachedSeriesID(for book: BookKey) -> String? {
        let serverID = book.serverID.description
        let remoteID = book.remoteID
        let descriptor = FetchDescriptor<CachedBookRecord>(predicate: #Predicate {
            $0.serverID == serverID && $0.remoteID == remoteID
        })
        guard let record = try? container.mainContext.fetch(descriptor).first,
              let cached = try? JSONDecoder().decode(Book.self, from: record.payload) else { return nil }
        return cached.seriesKey.remoteID
    }

    private func trackingAllowed(serverID: String, seriesID: String) -> Bool {
        let records = (try? container.mainContext.fetch(FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate {
            $0.serverID == serverID && $0.remoteID == seriesID
        }))) ?? []
        if let series = records.compactMap({ try? JSONDecoder().decode(Series.self, from: $0.payload) }).first,
           let libraryContentType = series.libraryContentType {
            return libraryContentType == .manga
        }

        let profile = (try? container.mainContext.fetch(FetchDescriptor<ServerProfileRecord>(predicate: #Predicate {
            $0.id == serverID
        })).first)?.value
        // An older Kavita cache is ineligible until a catalog refresh proves
        // that the library is Manga. Komga has no library-type concept here and
        // retains its existing tracker behavior.
        return profile?.kind != .kavita
    }

    private func reconcileInitialLink(
        _ link: TrackerLinkRecord,
        snapshot: TrackerSeriesSnapshot
    ) async throws -> TrackerLinkOutcome {
        guard let service = TrackerService(rawValue: link.service),
              snapshot.canPublish else { throw TrackerClientError.invalidResponse }
        guard let rule = resolvedRule(for: link, snapshot: snapshot) else {
            let message = link.mappingNotice ?? "Choose a progress mapping before syncing."
            try container.mainContext.save()
            try? await saveKeychainLinks()
            return .ruleReviewRequired(message)
        }
        if rule.isDisabled {
            link.stateRaw = TrackerLinkState.active.rawValue
            link.mappingNotice = "Progress syncing is disabled for this link."
            try container.mainContext.save()
            try? await saveKeychainLinks()
            return .linked
        }
        let evaluation = TrackerProgressCalculator.evaluate(
            rule: rule,
            books: snapshot.books.map(\.progress),
            trackerChapterTotal: link.mediaChapterCount,
            trackerVolumeTotal: link.mediaVolumeCount
        )
        link.mappingNotice = evaluation.notice
        guard evaluation.canPublish, let update = evaluation.desiredState else {
            let message = evaluation.notice ?? "Choose a complete progress mapping before syncing."
            markRuleReview(link, message: message)
            try container.mainContext.save()
            try? await saveKeychainLinks()
            return .ruleReviewRequired(message)
        }
        let remote: TrackerRemoteEntryResult
        do {
            remote = try await client(for: service).entry(mediaID: link.mediaID)
        } catch {
            recordConnectionFailure(error, service: service)
            throw error
        }
        let decision = TrackerInitialReconciliationPolicy.decision(desired: update, remote: remote)
        let remoteEntry: TrackerRemoteEntry? = if case .entry(let value) = remote { value } else { nil }
        let reconciliation = TrackerLinkReconciliation(
            desiredChapterProgress: update.chapterProgress,
            desiredVolumeProgress: update.volumeProgress,
            desiredStatus: update.status,
            remoteEntry: remoteEntry,
            decision: decision,
            observedAt: .now
        )
        link.reconciliationPayload = (try? JSONEncoder().encode(reconciliation)) ?? Data()
        link.updatedAt = .now

        switch decision {
        case .alreadyEqual:
            link.stateRaw = TrackerLinkState.active.rawValue
            link.lastAcknowledgedFingerprint = TrackerProgressFingerprint(
                linkID: link.id,
                service: service,
                mediaID: link.mediaID,
                update: update,
                rule: rule
            ).value
            if let chapterProgress = update.chapterProgress {
                link.lastPushedProgress = chapterProgress
            }
            try container.mainContext.save()
            try? await saveKeychainLinks()
            return .linked
        case .createRemoteEntry, .providerAhead:
            link.stateRaw = TrackerLinkState.active.rawValue
            try container.mainContext.save()
            try? await saveKeychainLinks()
            await publish(snapshot: snapshot, links: [link])
            return .linked
        case .reviewRequired:
            link.stateRaw = TrackerLinkState.reviewRequired.rawValue
            try container.mainContext.save()
            try? await saveKeychainLinks()
            return .reviewRequired(reconciliation)
        }
    }

    private func publish(snapshot: TrackerSeriesSnapshot, links: [TrackerLinkRecord]) async {
        guard snapshot.canPublish else { return }
        let context = container.mainContext
        for link in links {
            guard link.stateRaw == TrackerLinkState.active.rawValue,
                  let service = TrackerService(rawValue: link.service),
                  let rule = resolvedRule(for: link, snapshot: snapshot),
                  !rule.isDisabled else { continue }
            let evaluation = TrackerProgressCalculator.evaluate(
                rule: rule,
                books: snapshot.books.map(\.progress),
                trackerChapterTotal: link.mediaChapterCount,
                trackerVolumeTotal: link.mediaVolumeCount
            )
            link.mappingNotice = evaluation.notice
            guard evaluation.canPublish, let update = evaluation.desiredState else {
                markRuleReview(
                    link,
                    message: evaluation.notice ?? "Choose a complete progress mapping before syncing."
                )
                try? context.save()
                continue
            }
            let fingerprint = TrackerProgressFingerprint(
                linkID: link.id,
                service: service,
                mediaID: link.mediaID,
                update: update,
                rule: rule
            ).value
            guard fingerprint != link.lastAcknowledgedFingerprint else { continue }

            let serviceRaw = service.rawValue
            let mediaID = link.mediaID
            let linkID = link.id
            let pending = (try? context.fetch(FetchDescriptor<TrackerMutationRecord>(predicate: #Predicate {
                $0.linkID == linkID || ($0.linkID == "" && $0.service == serviceRaw && $0.mediaID == mediaID)
            }))) ?? []
            let mutation: TrackerMutationRecord
            if let existing = pending.max(by: { $0.updatedAt < $1.updatedAt }) {
                mutation = existing
                pending.filter { $0 !== existing }.forEach(context.delete)
            } else {
                mutation = TrackerMutationRecord(
                    service: service.rawValue,
                    mediaID: link.mediaID,
                    progress: update.chapterProgress,
                    volumeProgress: update.volumeProgress,
                    status: update.status.rawValue,
                    linkID: link.id,
                    fingerprint: ""
                )
                context.insert(mutation)
            }
            if mutation.fingerprint == fingerprint {
                if !mutation.automaticRetryStopped, mutation.nextAttemptAt <= .now {
                    await flushLink(link.id)
                }
                continue
            }
            mutation.service = service.rawValue
            mutation.mediaID = link.mediaID
            mutation.progress = update.chapterProgress
            mutation.volumeProgress = update.volumeProgress
            mutation.status = update.status.rawValue
            mutation.linkID = link.id
            mutation.fingerprint = fingerprint
            mutation.attempts = 0
            mutation.nextAttemptAt = .now
            mutation.lastError = nil
            mutation.failureKindRaw = nil
            mutation.automaticRetryStopped = false
            mutation.updatedAt = .now
            try? context.save()
            await flushLink(link.id)
        }
        try? context.save()
        try? await saveKeychainLinks()
    }

    func retryPending(userInitiated: Bool = false) async {
        let context = container.mainContext
        let mutations = (try? context.fetch(FetchDescriptor<TrackerMutationRecord>())) ?? []
        let grouped = Dictionary(grouping: mutations) { normalizedLinkID(for: $0) }
        for values in grouped.values {
            let sorted = values.sorted { $0.updatedAt > $1.updatedAt }
            guard let newest = sorted.first else { continue }
            sorted.dropFirst().forEach(context.delete)
            newest.linkID = normalizedLinkID(for: newest)
            // Pre-v2 queue rows have no rule/status fingerprint and may have
            // been calculated from a partial cache. Keep them visible but do
            // not replay them. The next complete live snapshot deterministically
            // replaces the row with a trusted desired state.
            guard !newest.fingerprint.isEmpty else {
                newest.automaticRetryStopped = true
                newest.failureKindRaw = TrackerFailureKind.permanent.rawValue
                newest.lastError = "Waiting for a complete live series refresh before retrying this older tracker update."
                continue
            }
            if userInitiated {
                newest.automaticRetryStopped = false
                newest.nextAttemptAt = .now
            }
            if newest.nextAttemptAt <= .now,
               (!newest.automaticRetryStopped || userInitiated) {
                await flushLink(newest.linkID, userInitiated: userInitiated)
            }
        }
        try? context.save()
    }

    private func flushLink(_ linkID: String, userInitiated: Bool = false) async {
        guard suppressedLinkIDs[linkID] == nil else { return }
        if flushingLinkIDs.contains(linkID) {
            await withCheckedContinuation { continuation in
                flushWaiters[linkID, default: []].append(continuation)
            }
            return
        }
        flushingLinkIDs.insert(linkID)
        defer {
            flushingLinkIDs.remove(linkID)
            let waiters = flushWaiters.removeValue(forKey: linkID) ?? []
            waiters.forEach { $0.resume() }
        }

        while let mutation = newestMutation(for: linkID) {
            guard userInitiated || (!mutation.automaticRetryStopped && mutation.nextAttemptAt <= .now),
                  let service = TrackerService(rawValue: mutation.service) else { return }
            guard suppressedLinkIDs[linkID] == nil,
                  await connectionIsReadyForFlush(service, userInitiated: userInitiated) else { return }
            let capturedFingerprint = mutation.fingerprint
            let capturedProgress = mutation.progress
            let capturedVolumeProgress = mutation.volumeProgress
            let capturedStatus = mutation.status
            let capturedMediaID = mutation.mediaID
            do {
                guard let status = TrackerListStatus(rawValue: capturedStatus) else {
                    throw TrackerClientError.validation("The queued tracker status is invalid.")
                }
                let desiredState = TrackerDesiredState(
                    chapterProgress: capturedProgress,
                    volumeProgress: capturedVolumeProgress,
                    status: status
                )
                let acknowledgement = try await client(for: service).update(
                    mediaID: capturedMediaID,
                    desiredState: desiredState
                )
                guard acknowledgement.service == service,
                      acknowledgement.mediaID == capturedMediaID,
                      capturedProgress == nil || acknowledgement.chapterProgress == capturedProgress,
                      capturedVolumeProgress == nil || acknowledgement.volumeProgress == capturedVolumeProgress,
                      acknowledgement.status == status else {
                    throw TrackerClientError.invalidResponse
                }

                // A newer desired state may have replaced this row while the
                // request was in flight. Never acknowledge or delete that row;
                // loop and send it after the older request completes.
                guard suppressedLinkIDs[linkID] == nil,
                      mutation.fingerprint == capturedFingerprint else { return }
                if let link = linkRecord(id: linkID) {
                    link.lastAcknowledgedFingerprint = capturedFingerprint
                    if let capturedProgress { link.lastPushedProgress = capturedProgress }
                    link.updatedAt = .now
                }
                container.mainContext.delete(mutation)
                try? container.mainContext.save()
                try? await saveKeychainLinks()
            } catch {
                guard suppressedLinkIDs[linkID] == nil,
                      mutation.fingerprint == capturedFingerprint else { return }
                let kind = trackerFailureKind(for: error)
                recordConnectionFailure(error, service: service)
                mutation.attempts += 1
                mutation.lastError = sanitizedFailureDescription(error)
                mutation.failureKindRaw = kind.rawValue
                mutation.automaticRetryStopped = !kind.retriesAutomatically
                if let clientError = error as? TrackerClientError,
                   case .rateLimited(let retryAt) = clientError,
                   let retryAt {
                    mutation.nextAttemptAt = retryAt
                } else {
                    mutation.nextAttemptAt = now().addingTimeInterval(
                        min(pow(2, Double(mutation.attempts)) * 30, 21_600)
                    )
                }
                try? container.mainContext.save()
                return
            }
        }
    }

    private func newestMutation(for linkID: String) -> TrackerMutationRecord? {
        let values = ((try? container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>())) ?? [])
            .filter { normalizedLinkID(for: $0) == linkID }
            .sorted { $0.updatedAt > $1.updatedAt }
        values.dropFirst().forEach(container.mainContext.delete)
        return values.first
    }

    private func normalizedLinkID(for mutation: TrackerMutationRecord) -> String {
        if !mutation.linkID.isEmpty { return mutation.linkID }
        let service = mutation.service
        let mediaID = mutation.mediaID
        return ((try? container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate {
            $0.service == service && $0.mediaID == mediaID
        }))) ?? []).first?.id ?? "legacy:\(service):\(mediaID)"
    }

    private func linkRecord(id: String) -> TrackerLinkRecord? {
        try? container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate {
            $0.id == id
        })).first
    }

    private func resolvedRule(
        for link: TrackerLinkRecord,
        snapshot: TrackerSeriesSnapshot
    ) -> TrackerProgressRule? {
        guard let stored = try? JSONDecoder().decode(TrackerProgressRule.self, from: link.encodedRule) else {
            markRuleReview(link, message: "The saved progress rule could not be read. Choose a new mapping before syncing.")
            return nil
        }
        guard stored.needsMigration else { return stored }
        guard let migrated = stored.resolvingLegacyIntent(using: snapshot.books.map(\.progress)) else {
            markRuleReview(
                link,
                message: "The older progress rule did not say whether items were chapters or volumes. Choose a mapping before syncing."
            )
            return nil
        }
        link.encodedRule = (try? JSONEncoder().encode(migrated)) ?? link.encodedRule
        link.lastAcknowledgedFingerprint = nil
        link.mappingNotice = "The older progress rule was safely migrated using this catalog's saved item type."
        link.updatedAt = now()
        return migrated
    }

    private func markRuleReview(_ link: TrackerLinkRecord, message: String) {
        link.stateRaw = TrackerLinkState.needsRuleReview.rawValue
        link.mappingNotice = message
        link.updatedAt = now()
        let linkID = link.id
        let mutations = (try? container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>())) ?? []
        mutations.filter {
            $0.linkID == linkID
                || ($0.linkID.isEmpty && $0.service == link.service && $0.mediaID == link.mediaID)
        }
            .forEach(container.mainContext.delete)
    }

    func retryPendingMutation(id: String) async {
        let descriptor = FetchDescriptor<TrackerMutationRecord>(predicate: #Predicate { $0.id == id })
        guard let mutation = try? container.mainContext.fetch(descriptor).first,
              let service = TrackerService(rawValue: mutation.service) else { return }
        let failureKind = mutation.failureKindRaw.flatMap(TrackerFailureKind.init(rawValue:))
        guard failureKind == nil || failureKind == .rateLimit || failureKind == .transient else {
            let detail = failureKind == .authentication
                ? "Reconnect \(service.title) to resume syncing."
                : "This update cannot be retried until its mapping or validation problem is resolved."
            presentNotice(.init(state: .failed, title: "Tracker update needs attention", detail: detail))
            return
        }
        mutation.automaticRetryStopped = false
        mutation.nextAttemptAt = now()
        try? container.mainContext.save()
        await flushLink(normalizedLinkID(for: mutation), userInitiated: true)
        if (try? container.mainContext.fetch(descriptor).first) == nil {
            presentNotice(.init(
                state: .succeeded,
                title: "\(service.title) updated",
                detail: "The pending tracker update was confirmed."
            ))
        } else {
            let summary = pendingUpdateSummaries().first { $0.id == id }
            presentNotice(.init(
                state: .failed,
                title: "\(service.title) update still pending",
                detail: summary?.detail ?? "Content-server progress is safe. Try again later."
            ))
        }
    }

    func discardPendingMutation(id: String) throws {
        let descriptor = FetchDescriptor<TrackerMutationRecord>(predicate: #Predicate { $0.id == id })
        guard let mutation = try container.mainContext.fetch(descriptor).first else { return }
        let service = TrackerService(rawValue: mutation.service)
        container.mainContext.delete(mutation)
        try container.mainContext.save()
        presentNotice(.init(
            state: .succeeded,
            title: "Pending update discarded",
            detail: "Tsundoku will not send that queued \(service?.title ?? "tracker") update. Content-server progress was not changed."
        ))
    }

    func announceManualLink(service: TrackerService, title: String, outcome: TrackerLinkOutcome) {
        let detail: String
        switch outcome {
        case .linked:
            detail = "\(title) is linked and ready to sync."
        case .deferred:
            detail = "The link is saved and will be checked after a complete live library refresh."
        case .reviewRequired:
            detail = "The link is saved for progress review. Nothing was overwritten."
        case .ruleReviewRequired:
            detail = "The link is saved, but its chapter or volume rule needs review."
        }
        presentNotice(.init(state: .succeeded, title: "Linked with \(service.title)", detail: detail))
    }

    func announceManualFailure(_ title: String, error: Error) {
        let detail: String
        if let clientError = error as? TrackerClientError {
            switch clientError.failureKind {
            case .authentication:
                detail = "Reconnect the tracker to resume syncing."
            case .rateLimit:
                detail = "The tracker is rate limited. Content-server progress is safe; try again later."
            case .transient:
                detail = "The tracker is temporarily unavailable. Content-server progress is safe."
            case .validation, .permanent:
                detail = "Review the tracker link or progress mapping and try again."
            }
        } else {
            detail = "The tracker action could not be completed. Content-server progress is safe."
        }
        presentNotice(.init(state: .failed, title: title, detail: detail))
    }

    func announceManualSuccess(_ title: String, detail: String) {
        presentNotice(.init(state: .succeeded, title: title, detail: detail))
    }

    private func presentNotice(_ notice: TrackerSyncNotice, dismissAfter duration: Duration = .seconds(5)) {
        noticeDismissTask?.cancel()
        syncNotice = notice
        noticeDismissTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, self?.syncNotice?.id == notice.id else { return }
            self?.syncNotice = nil
        }
    }

    private func linkStateDescription(_ link: TrackerLinkRecord) -> String {
        switch TrackerLinkState(rawValue: link.stateRaw) ?? .pendingReconciliation {
        case .active:
            return link.mappingNotice ?? "Linked and ready"
        case .pendingReconciliation:
            return "Review existing tracker progress before the first update"
        case .reviewRequired:
            return "Review existing tracker progress before the first update"
        case .needsRuleReview:
            return link.mappingNotice ?? "Choose a chapter or volume rule before syncing"
        }
    }

    private func pendingUpdateDescription(
        mutation: TrackerMutationRecord,
        service: TrackerService,
        providerName: String,
        failureKind: TrackerFailureKind?
    ) -> String {
        let target: String = {
            var values: [String] = []
            if let progress = mutation.progress { values.append("\(progress) chapters") }
            if let progress = mutation.volumeProgress { values.append("\(progress) volumes") }
            if values.isEmpty { values.append(TrackerListStatus(rawValue: mutation.status)?.rawValue.capitalized ?? "saved progress") }
            return values.joined(separator: " and ")
        }()
        switch failureKind {
        case .authentication:
            return "Reconnect \(service.title) to resume syncing. Your \(providerName) progress is saved."
        case .rateLimit:
            return "Waiting to update to \(target) · \(service.title) is rate limited and will retry."
        case .transient:
            return "\(service.title) is temporarily unavailable. Your \(providerName) progress is saved and this update will retry."
        case .validation, .permanent:
            return "Waiting to update to \(target) · this update needs review. Your \(providerName) progress is saved."
        case nil:
            return "Waiting to update to \(target) · retrying automatically."
        }
    }

    private func migrateLegacyTrackerState() {
        let context = container.mainContext
        let links = (try? context.fetch(FetchDescriptor<TrackerLinkRecord>())) ?? []
        var changed = false
        for link in links where link.lastAcknowledgedFingerprint == nil
            && link.reconciliationPayload.isEmpty
            && link.stateRaw == TrackerLinkState.active.rawValue {
            link.stateRaw = TrackerLinkState.pendingReconciliation.rawValue
            changed = true
        }
        guard changed else { return }
        try? context.save()
    }

    private func trackerFailureKind(for error: Error) -> TrackerFailureKind {
        (error as? TrackerClientError)?.failureKind ?? .transient
    }

    private func sanitizedFailureDescription(_ error: Error) -> String {
        let value = error.localizedDescription
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        return value.count > 240 ? String(value.prefix(240)) + "…" : value
    }

    private func client(for service: TrackerService) async throws -> any TrackerClient {
        switch service {
        case .aniList:
            if let session = try await accountSession(for: .aniList),
               let expiresAt = session.expiresAt,
               expiresAt <= now() {
                let message = "AniList authorization expired. Reconnect the account."
                setConnectionState(.reconnectRequired(session.identity, message), for: .aniList)
                throw TrackerClientError.authentication(message)
            }
            guard let token = try await credentials.trackerValue(kind: .aniListToken, account: "default") else { throw TrackerClientError.notConfigured("AniList") }
            return clientFactory(.aniList, token, nil)
        case .myAnimeList:
            var token = try await credentials.trackerValue(kind: .myAnimeListToken, account: "default")
            if let session = try await accountSession(for: .myAnimeList),
               let expiresAt = session.expiresAt,
               expiresAt <= now() {
                token = try await refreshMALAccessToken()
            }
            guard let token else { throw TrackerClientError.notConfigured("MyAnimeList") }
            return clientFactory(.myAnimeList, token) { [weak self] in
                guard let self else { throw CancellationError() }
                return try await self.refreshMALAccessToken()
            }
        }
    }

    private func refreshMALAccessToken() async throws -> String {
        if let task = malRefreshTask { return try await task.value }
        let task = Task<String, Error> { [weak self] in
            guard let self else { throw CancellationError() }
            let previousSession = try? await self.accountSession(for: .myAnimeList)
            do {
                guard let refreshToken = try await self.credentials.trackerValue(
                    kind: .myAnimeListRefreshToken,
                    account: "default"
                ) else {
                    throw TrackerClientError.authentication("MyAnimeList authorization expired. Reconnect the account.")
                }
                let clientID = self.configuredClientID(for: .myAnimeList)
                let tokens = try await self.malTokenRefresher(clientID, refreshToken)
                let identity = try await self.clientFactory(.myAnimeList, tokens.accessToken, nil).identity()
                if let previousIdentity = previousSession?.identity, previousIdentity.id != identity.id {
                    throw TrackerClientError.authentication("The refreshed MyAnimeList account did not match the connected account. Reconnect to continue.")
                }
                try await self.credentials.saveTrackerValue(
                    tokens.accessToken,
                    kind: .myAnimeListToken,
                    account: "default"
                )
                if let refresh = tokens.refreshToken {
                    try await self.credentials.saveTrackerValue(
                        refresh,
                        kind: .myAnimeListRefreshToken,
                        account: "default"
                    )
                }
                let session = TrackerAccountSession(
                    identity: identity,
                    verifiedAt: self.now(),
                    expiresAt: tokens.expiresAt
                )
                try await self.saveAccountSession(session, for: .myAnimeList)
                self.lastSuccessfulConnectionChecks[.myAnimeList] = session.verifiedAt
                self.setConnectionState(.connected(session), for: .myAnimeList)
                return tokens.accessToken
            } catch {
                if (error as? TrackerClientError)?.failureKind == .authentication {
                    try? await self.credentials.deleteTrackerValue(kind: .myAnimeListToken, account: "default")
                    try? await self.credentials.deleteTrackerValue(kind: .myAnimeListRefreshToken, account: "default")
                }
                let previous: TrackerConnectionState = previousSession.map { .connected($0) } ?? .signedOut
                self.setConnectionState(self.failureState(for: error, previous: previous), for: .myAnimeList)
                throw error
            }
        }
        malRefreshTask = task
        defer { malRefreshTask = nil }
        return try await task.value
    }

    func reconcileKeychainPromptState() async {
        let local = localPromptState()
        do {
            guard let value = try await credentials.trackerValue(kind: .trackerPromptState, account: "default") else {
                guard local != .empty else { return }
                try await saveKeychainPromptState(local)
                return
            }
            guard let data = value.data(using: .utf8),
                  let remote = try? JSONDecoder().decode(TrackerPromptState.self, from: data) else { return }
            let merged = TrackerPromptSyncPolicy.merge(local, remote)
            if merged != local { persistPromptState(merged) }
            if merged != remote { try await saveKeychainPromptState(merged) }
        } catch {
            // Prompt suppression remains device-local until Keychain is ready.
        }
    }

    private var clientIDsRecordID: String { "trackerClientIDs.global.v1" }
    private var clientIDsDataKey: String { "trackerClientIDs.global.data" }
    private var clientIDsModifiedAtKey: String { "trackerClientIDs.global.modifiedAt" }
    private var promptStateDataKey: String { "trackerPromptState.global.data" }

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
        try await credentials.saveTrackerValue(value, kind: .trackerSetup, account: "default")
    }

    private func localPromptState() -> TrackerPromptState {
        defaults.data(forKey: promptStateDataKey)
            .flatMap { try? JSONDecoder().decode(TrackerPromptState.self, from: $0) }
            ?? .empty
    }

    private func persistPromptState(_ state: TrackerPromptState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: promptStateDataKey)
    }

    private func saveKeychainPromptState(_ state: TrackerPromptState) async throws {
        let data = try JSONEncoder().encode(state)
        guard let value = String(data: data, encoding: .utf8) else { return }
        try await credentials.saveTrackerValue(value, kind: .trackerPromptState, account: "default")
    }

    private func linkValues() -> [LinkValue] {
        let records = (try? container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>())) ?? []
        var newest: [String: LinkValue] = [:]
        for record in records {
            guard let rule = try? JSONDecoder().decode(TrackerProgressRule.self, from: record.encodedRule) else { continue }
            let value = LinkValue(
                id: record.id,
                serverID: record.serverID,
                seriesID: record.seriesID,
                service: record.service,
                mediaID: record.mediaID,
                mediaTitle: record.mediaTitle,
                mediaChapterCount: record.mediaChapterCount,
                mediaVolumeCount: record.mediaVolumeCount,
                rule: rule,
                lastAcknowledgedFingerprint: record.lastAcknowledgedFingerprint,
                stateRaw: record.stateRaw,
                reconciliation: try? JSONDecoder().decode(
                    TrackerLinkReconciliation.self,
                    from: record.reconciliationPayload
                ),
                mappingNotice: record.mappingNotice,
                updatedAt: record.updatedAt
            )
            if (newest[value.id]?.updatedAt ?? .distantPast) < value.updatedAt { newest[value.id] = value }
        }
        return newest.values.sorted { $0.id < $1.id }
    }

    @discardableResult
    private func applyLinkValues(_ values: [LinkValue]) -> Bool {
        let context = container.mainContext
        let records = (try? context.fetch(FetchDescriptor<TrackerLinkRecord>())) ?? []
        let byID = Dictionary(grouping: records, by: \.id)
        var changed = false
        let desiredIDs = Set(values.map(\.id))
        for record in records where !desiredIDs.contains(record.id) {
            context.delete(record)
            changed = true
        }
        for value in values {
            if let record = byID[value.id]?.max(by: { $0.updatedAt < $1.updatedAt }) {
                if record.updatedAt < value.updatedAt {
                    record.serverID = value.serverID
                    record.seriesID = value.seriesID
                    record.service = value.service
                    record.mediaID = value.mediaID
                    record.mediaTitle = value.mediaTitle
                    record.mediaChapterCount = value.mediaChapterCount
                    record.mediaVolumeCount = value.mediaVolumeCount
                    record.encodedRule = (try? JSONEncoder().encode(value.rule)) ?? record.encodedRule
                    record.lastAcknowledgedFingerprint = value.lastAcknowledgedFingerprint
                    record.stateRaw = value.stateRaw ?? TrackerLinkState.pendingReconciliation.rawValue
                    record.reconciliationPayload = value.reconciliation.flatMap {
                        try? JSONEncoder().encode($0)
                    } ?? Data()
                    record.mappingNotice = value.mappingNotice
                    record.updatedAt = value.updatedAt
                    changed = true
                }
                byID[value.id]?.filter { $0 !== record }.forEach { context.delete($0); changed = true }
            } else if let serverID = ServerID(string: value.serverID) {
                let record = TrackerLinkRecord(
                    serverID: serverID,
                    seriesID: value.seriesID,
                    service: value.service,
                    mediaID: value.mediaID,
                    mediaTitle: value.mediaTitle,
                    mediaChapterCount: value.mediaChapterCount,
                    mediaVolumeCount: value.mediaVolumeCount,
                    rule: value.rule,
                    state: TrackerLinkState(rawValue: value.stateRaw ?? "") ?? .pendingReconciliation
                )
                record.lastAcknowledgedFingerprint = value.lastAcknowledgedFingerprint
                record.reconciliationPayload = value.reconciliation.flatMap {
                    try? JSONEncoder().encode($0)
                } ?? Data()
                record.mappingNotice = value.mappingNotice
                record.updatedAt = value.updatedAt
                context.insert(record)
                changed = true
            }
        }
        return changed
    }

    private func saveKeychainLinks(_ values: [LinkValue]? = nil, modifiedAt: Date = .now) async throws {
        let links = values ?? linkValues()
        let snapshot = LinkSnapshot(links: links, modifiedAt: modifiedAt)
        let data = try JSONEncoder().encode(snapshot)
        guard let value = String(data: data, encoding: .utf8) else { return }
        try await credentials.saveTrackerValue(value, kind: .trackerLinks, account: "default")
    }

    private func accessToken(for service: TrackerService) async throws -> String? {
        try await credentials.trackerValue(
            kind: service == .aniList ? .aniListToken : .myAnimeListToken,
            account: "default"
        )
    }

    private func accountSession(for service: TrackerService) async throws -> TrackerAccountSession? {
        let value = try await credentials.trackerValue(kind: accountCredentialKind(for: service), account: "default")
        guard let data = value?.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(TrackerAccountSession.self, from: data)
    }

    private func saveAccountSession(_ session: TrackerAccountSession, for service: TrackerService) async throws {
        let data = try JSONEncoder().encode(session)
        guard let value = String(data: data, encoding: .utf8) else { throw TrackerClientError.invalidResponse }
        try await credentials.saveTrackerValue(
            value,
            kind: accountCredentialKind(for: service),
            account: "default"
        )
    }

    private func persistAuthorizedSession(
        service: TrackerService,
        tokens: TrackerOAuthTokens,
        identity: TrackerIdentity
    ) async throws {
        do {
            try await credentials.saveTrackerValue(
                tokens.accessToken,
                kind: service == .aniList ? .aniListToken : .myAnimeListToken,
                account: "default"
            )
            if service == .myAnimeList {
                if let refreshToken = tokens.refreshToken {
                    try await credentials.saveTrackerValue(
                        refreshToken,
                        kind: .myAnimeListRefreshToken,
                        account: "default"
                    )
                } else {
                    try await credentials.deleteTrackerValue(kind: .myAnimeListRefreshToken, account: "default")
                }
            }
            try await saveAccountSession(
                TrackerAccountSession(identity: identity, verifiedAt: now(), expiresAt: tokens.expiresAt),
                for: service
            )
        } catch {
            try? await credentials.deleteTrackerValue(
                kind: service == .aniList ? .aniListToken : .myAnimeListToken,
                account: "default"
            )
            try? await credentials.deleteTrackerValue(kind: accountCredentialKind(for: service), account: "default")
            if service == .myAnimeList {
                try? await credentials.deleteTrackerValue(kind: .myAnimeListRefreshToken, account: "default")
            }
            throw error
        }
    }

    private func accountCredentialKind(for service: TrackerService) -> TrackerCredentialKind {
        service == .aniList ? .aniListAccount : .myAnimeListAccount
    }

    private func setConnectionState(_ state: TrackerConnectionState, for service: TrackerService) {
        connectionStates[service] = state
        if state.isConnected { connected.insert(service) }
        else { connected.remove(service) }
    }

    private func connectionHealthIsStale(for service: TrackerService) -> Bool {
        let current = now()
        switch connectionState(for: service) {
        case .connected(let session):
            return current.timeIntervalSince(session.verifiedAt) >= Self.healthCheckInterval
        case .temporarilyUnavailable:
            guard let checkedAt = lastHealthCheckAt[service] else { return true }
            return current.timeIntervalSince(checkedAt) >= Self.healthCheckInterval
        case .rateLimited(_, let retryAt):
            return retryAt <= current
        case .checking, .connecting, .notConfigured, .reconnectRequired:
            return false
        case .signedOut:
            guard let checkedAt = lastHealthCheckAt[service] else { return true }
            return current.timeIntervalSince(checkedAt) >= Self.healthCheckInterval
        }
    }

    private func connectionIsReadyForFlush(
        _ service: TrackerService,
        userInitiated: Bool
    ) async -> Bool {
        let state = connectionState(for: service)
        switch state {
        case .connected where !connectionHealthIsStale(for: service):
            return true
        case .checking, .connecting, .notConfigured, .reconnectRequired:
            return false
        case .signedOut where !connectionHealthIsStale(for: service):
            return false
        case .rateLimited(_, let retryAt) where retryAt > now() && !userInitiated:
            return false
        case .temporarilyUnavailable where !userInitiated && !connectionHealthIsStale(for: service):
            return false
        default:
            await refreshConnection(service)
            return connectionState(for: service).isConnected
        }
    }

    private func failureState(
        for error: Error,
        previous: TrackerConnectionState
    ) -> TrackerConnectionState {
        let identity = previous.identity
        let message = error.localizedDescription
        if error is CancellationError { return previous }
        if error is URLError {
            return .temporarilyUnavailable(
                identity,
                "The tracker is temporarily unavailable. Content-server progress is safe and tracker updates will retry."
            )
        }
        if let clientError = error as? TrackerClientError {
            switch clientError.failureKind {
            case .authentication:
                return .reconnectRequired(identity, message)
            case .rateLimit:
                let retryAt: Date = if case .rateLimited(let value) = clientError {
                    value ?? now().addingTimeInterval(60)
                } else {
                    now().addingTimeInterval(60)
                }
                return .rateLimited(identity, retryAt)
            case .transient:
                return .temporarilyUnavailable(
                    identity,
                    "The tracker is temporarily unavailable. Content-server progress is safe and tracker updates will retry."
                )
            case .validation, .permanent:
                return .temporarilyUnavailable(identity, message)
            }
        }
        if error is TrackerOAuthError {
            return .reconnectRequired(identity, message)
        }
        return .temporarilyUnavailable(identity, message)
    }

    private func recordConnectionFailure(_ error: Error, service: TrackerService) {
        let previous = connectionState(for: service)
        let kind = trackerFailureKind(for: error)
        guard error is URLError || kind == .authentication || kind == .rateLimit || kind == .transient else {
            return
        }
        lastHealthCheckAt[service] = now()
        setConnectionState(failureState(for: error, previous: previous), for: service)
    }

    private func clientIDKey(for service: TrackerService) -> String {
        "trackerClientID.\(service.rawValue)"
    }
}
