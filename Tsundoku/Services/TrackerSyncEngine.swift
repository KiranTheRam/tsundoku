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

    private struct LinkValue: Codable, Equatable, Sendable {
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
        var resolutionPolicyEnabled: Bool? = nil
        var automaticallyExcludeUnrecognizedFiles: Bool? = nil
        var excludesCurrentUnrecognizedFiles: Bool? = nil
        var progressSyncPaused: Bool? = nil
        var resolutionNeedsMetadataRefresh: Bool? = nil
        var resolutionRetryAt: Date? = nil
        let updatedAt: Date
    }

    private struct LinkSnapshot: Codable, Equatable, Sendable {
        var version = 4
        let links: [LinkValue]
        let modifiedAt: Date
    }

    @ObservationIgnored private let linkMirror = TrackerLinkMirror()
    @ObservationIgnored private var linkMirrorRevision = 0
    private let container: ModelContainer
    private let credentials: any TrackerCredentialStoring
    private let defaults: UserDefaults
    private let clientIDConfiguration: TrackerClientIDConfiguration
    private let now: @Sendable () -> Date
    private let resolutionPause: @Sendable () async throws -> Void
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
    @ObservationIgnored private var resolutionHeldLinkIDs: Set<String> = []
    @ObservationIgnored private var resolutionRunID: UUID?
    @ObservationIgnored private var resolutionTask: Task<Void, Never>?
    @ObservationIgnored private let resolutionBackground: (any TrackerResolutionBackgroundExecuting)?
    private(set) var pendingResolutionScope: TrackerResolutionScope?
    let attention: TrackerAttentionStore
    private(set) var isResolvingAttention = false
    private(set) var resolutionActivity: TrackerResolutionActivity?
    private(set) var resolutionReport: TrackerResolutionReport?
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
        resolutionPause: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(1)) },
        performsStartupTasks: Bool = true,
        resolutionBackground: (any TrackerResolutionBackgroundExecuting)? = nil
    ) {
        self.container = modelContainer
        self.credentials = credentials
        self.defaults = defaults
        self.clientIDConfiguration = clientIDConfiguration
        self.now = now
        self.resolutionPause = resolutionPause
        self.resolutionBackground = resolutionBackground
        pendingResolutionScope = TrackerResolutionJob.load(from: defaults)?.scope
        self.oauthFactory = oauthFactory
        self.malTokenRefresher = malTokenRefresher
        self.clientFactory = clientFactory
        attention = TrackerAttentionStore(container: modelContainer)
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
        await retryDeferredResolutionLinks()
        await retryDeferredResolutionMatches()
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
        if resolutionActivity?.scope.serverID != serverID {
            resolutionTask?.cancel()
            if let resolutionRunID { resolutionBackground?.finish(id: resolutionRunID, success: false) }
            resolutionRunID = nil
            resolutionActivity = nil
            isResolvingAttention = false
            resolutionReport = nil
            pendingResolutionScope = TrackerResolutionJob.load(from: defaults)?.scope
        }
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
        try await resolveLinkedProgressConflict(linkID: linkID, useProviderProgress: useProviderProgress)
    }

    /// Manual links may have no library-scan record. Resolve the saved link
    /// itself so every conflict has the same recovery path.
    func resolveLinkedProgressConflict(linkID: String, useProviderProgress: Bool) async throws {
        guard let link = linkRecord(id: linkID),
              link.stateRaw == TrackerLinkState.reviewRequired.rawValue else {
            throw TrackerClientError.validation("The saved tracker conflict is no longer available.")
        }
        let serverID = link.serverID
        let seriesID = link.seriesID
        let service = link.service
        let matchDescriptor = FetchDescriptor<TrackerMatchRecord>(predicate: #Predicate {
            $0.serverID == serverID && $0.seriesID == seriesID && $0.service == service
        })
        var matches = try container.mainContext.fetch(matchDescriptor)
        if !useProviderProgress, matches.isEmpty,
           let trackerService = TrackerService(rawValue: service) {
            let descriptor = FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate {
                $0.serverID == serverID && $0.remoteID == seriesID
            })
            if let cached = try container.mainContext.fetch(descriptor).first,
               let series = try? JSONDecoder().decode(Series.self, from: cached.payload) {
                let record = TrackerMatchRecord(series: series, service: trackerService,
                    identity: TrackerSeriesIdentity(series: series), outcome: .ignored)
                container.mainContext.insert(record)
                matches = [record]
            }
        }
        if useProviderProgress {
            guard let snapshot = await authoritativeSnapshot(serverID: serverID, seriesID: seriesID) else {
                throw TrackerClientError.transient("Refresh this series before resolving its tracker progress.")
            }
            link.stateRaw = TrackerLinkState.active.rawValue
            link.updatedAt = now()
            try container.mainContext.save()
            try? await saveKeychainLinks()
            await publish(snapshot: snapshot, links: [link])
            for record in matches {
                record.outcome = link.stateRaw == TrackerLinkState.needsRuleReview.rawValue
                    ? .matchFoundNeedsRuleReview : .linked
                record.userDecisionRaw = TrackerMatchUserDecision.useProviderProgress.rawValue
                record.userDecisionAt = now()
                record.lastError = nil
                record.nextRetryAt = nil
            }
        } else {
            suppressedLinkIDs[linkID] = now()
            let mutations = try container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>())
                .filter { normalizedLinkID(for: $0) == linkID }
            mutations.forEach(container.mainContext.delete)
            container.mainContext.delete(link)
            for record in matches {
                record.outcome = .ignored
                record.userDecisionRaw = TrackerMatchUserDecision.keepUnlinked.rawValue
                record.userDecisionAt = now()
                record.nextRetryAt = nil
            }
        }
        try container.mainContext.save()
        try? await saveKeychainLinks()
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
        let links = TrackerLinkRecord.authoritative(((try? container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>())) ?? []))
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
        let records = TrackerLinkRecord.authoritative(((try? container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate {
            $0.serverID == serverID && $0.seriesID == seriesID
        }))) ?? []))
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
        let links = TrackerLinkRecord.authoritative(((try? container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate {
            $0.serverID == serverID && $0.seriesID == seriesID
        }))) ?? []))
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
        guard !mutations.isEmpty else { return [] }
        let linkIDs = mutations.map { normalizedLinkID(for: $0) }
        let links = TrackerLinkRecord.authoritative((try? context.fetch(FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate { linkIDs.contains($0.id) }))) ?? [])
        let seriesKeys = links.map { "\($0.serverID):series:\($0.seriesID)" }
        let cached = (try? context.fetch(FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate {
            seriesKeys.contains($0.id)
        }))) ?? []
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
            if let retryAt = defaults.object(forKey: "tracker.resolution.cooldown.\(service.rawValue)") as? Date, retryAt > now() {
                throw TrackerClientError.rateLimited(retryAt)
            }
            let client = try await client(for: service)
            return try await client.search(title: title)
        } catch {
            recordConnectionFailure(error, service: service)
            throw error
        }
    }

    /// Read catalog metadata without changing a link, queue, or reading entry.
    func media(_ service: TrackerService, mediaID: Int) async throws -> TrackerMedia {
        do {
            let client = try await client(for: service)
            guard let media = try await client.media(mediaID: mediaID), media.id == mediaID else { throw TrackerClientError.invalidResponse }
            return media
        } catch {
            if !Task.isCancelled { recordConnectionFailure(error, service: service) }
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
        return TrackerLinkRecord.authoritative((try? container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate {
            $0.serverID == serverID && $0.seriesID == seriesID && $0.service == serviceRaw
        }))) ?? []).first?.mediaTitle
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
                    rule: .automatic(overrides: [:])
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
        rule: TrackerProgressRule,
        resolutionPolicyEnabled: Bool = false,
        automaticallyExcludeUnrecognizedFiles: Bool? = nil
    ) async throws -> TrackerLinkOutcome {
        let context = container.mainContext
        let id = "\(series.key.serverID):\(series.key.remoteID):\(service.rawValue)"
        let descriptor = FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate { $0.id == id })
        let existingLink = TrackerLinkRecord.authoritative(try context.fetch(descriptor)).first
        if let existing = existingLink,
           existing.stateRaw == TrackerLinkState.active.rawValue,
           !existing.progressSyncPaused,
           existing.mediaID == media.id,
           (try? JSONDecoder().decode(TrackerProgressRule.self, from: existing.encodedRule)) == rule,
           existing.mediaChapterCount == media.chapterCount,
           existing.mediaVolumeCount == media.volumeCount,
           (!resolutionPolicyEnabled || existing.resolutionPolicyEnabled),
           automaticallyExcludeUnrecognizedFiles == nil
                || automaticallyExcludeUnrecognizedFiles == existing.automaticallyExcludeUnrecognizedFiles {
            // Keep an explicit conflict decision and its queued update. Re-reading
            // the old remote entry here would reopen review and discard that work.
            return .linked
        }
        suppressedLinkIDs.removeValue(forKey: id)
        let record: TrackerLinkRecord
        var previousServiceAndMedia: (service: String, mediaID: Int)?
        if let existing = existingLink {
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
        record.resolutionPolicyEnabled = resolutionPolicyEnabled
        record.progressSyncPaused = false
        record.resolutionNeedsMetadataRefresh = false
        record.resolutionRetryAt = nil
        record.excludesCurrentUnrecognizedFiles = resolutionPolicyEnabled
        if let automaticallyExcludeUnrecognizedFiles {
            record.automaticallyExcludeUnrecognizedFiles = automaticallyExcludeUnrecognizedFiles
        }
        record.resolutionPolicyEnabled = resolutionPolicyEnabled || record.automaticallyExcludeUnrecognizedFiles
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
        guard await authoritativeSnapshot(
            serverID: series.key.serverID.description,
            seriesID: series.key.remoteID
        ) != nil else {
            return .deferred
        }
        return try await link(
            series: series,
            service: service,
            media: media,
            rule: .automatic(overrides: [:])
        )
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
        let links = TrackerLinkRecord.authoritative((try? context.fetch(FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate {
            $0.serverID == serverID && $0.seriesID == seriesID
        }))) ?? [])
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
            guard let loaded = try await snapshotLoader(serverID, seriesID), loaded.canPublish,
                  loaded.serverID == serverID, loaded.seriesID == seriesID else { return nil }
            try await TrackerAttentionLoader.reconcileCatalog(container: container, snapshot: loaded)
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
        guard linkRecord(id: link.id) === link else { throw CancellationError() }
        if link.resolutionPolicyEnabled {
            guard (link.resolutionRetryAt ?? .distantPast) <= now(),
                  await resolutionServiceIsReady(service) else { return .deferred }
            guard linkRecord(id: link.id) === link else { throw CancellationError() }
            if link.resolutionNeedsMetadataRefresh {
                do {
                    if let media = try await client(for: service).media(mediaID: link.mediaID) {
                        guard linkRecord(id: link.id) === link else { throw CancellationError() }
                        link.mediaTitle = media.title
                        link.mediaChapterCount = media.chapterCount
                        link.mediaVolumeCount = media.volumeCount
                    }
                    link.resolutionNeedsMetadataRefresh = false
                    link.resolutionRetryAt = nil
                    link.updatedAt = now()
                    try container.mainContext.save()
                } catch is CancellationError { throw CancellationError() }
                catch {
                    guard linkRecord(id: link.id) === link else { throw CancellationError() }
                    let kind = trackerFailureKind(for: error)
                    if kind == .permanent || kind == .validation {
                        try await pauseResolvedLink(link, reason: "Progress sync paused: the tracker entry is unavailable. Your tracker entry is unchanged.")
                        return .linked
                    }
                    recordConnectionFailure(error, service: service)
                    link.resolutionRetryAt = resolutionRetryDate(service)
                    try container.mainContext.save()
                    try? await saveKeychainLinks()
                    return .deferred
                }
            }
        }
        guard let rule = resolvedRule(for: link, snapshot: snapshot) else {
            if link.resolutionPolicyEnabled {
                try await pauseResolvedLink(link, reason: "Progress sync paused: no safe mapping. Your tracker entry is unchanged.")
                return .linked
            }
            let message = link.mappingNotice ?? "Choose a progress mapping before syncing."
            try container.mainContext.save()
            try? await saveKeychainLinks()
            return .ruleReviewRequired(message)
        }
        if rule.isDisabled {
            link.stateRaw = TrackerLinkState.active.rawValue
            if !link.progressSyncPaused { link.mappingNotice = "Progress syncing is disabled for this link." }
            try container.mainContext.save()
            try? await saveKeychainLinks()
            return .linked
        }
        let evaluation = progressEvaluation(link, rule: rule, books: snapshot.books.map(\.progress))
        link.mappingNotice = evaluation.notice
        guard evaluation.canPublish, let update = evaluation.desiredState else {
            let message = evaluation.notice ?? "Choose a complete progress mapping before syncing."
            if link.resolutionPolicyEnabled {
                try await pauseResolvedLink(link, reason: "Progress sync paused: no safe mapping. Your tracker entry is unchanged.")
                return .linked
            }
            markRuleReview(link, message: message)
            try container.mainContext.save()
            try? await saveKeychainLinks()
            return .ruleReviewRequired(message)
        }
        if link.resolutionPolicyEnabled, !(await resolutionServiceIsReady(service)) { return .deferred }
        let remote: TrackerRemoteEntryResult
        do {
            remote = try await client(for: service).entry(mediaID: link.mediaID)
        } catch {
            recordConnectionFailure(error, service: service)
            if link.resolutionPolicyEnabled {
                link.resolutionRetryAt = resolutionRetryDate(service)
                try? container.mainContext.save()
                try? await saveKeychainLinks()
            }
            throw error
        }
        guard linkRecord(id: link.id) === link else { throw CancellationError() }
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
            if link.resolutionPolicyEnabled {
                try await pauseResolvedLink(link, reason: "Progress sync paused to preserve the tracker’s existing progress and status.")
                return .linked
            }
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
            guard linkRecord(id: link.id) === link, link.stateRaw == TrackerLinkState.active.rawValue,
                  let service = TrackerService(rawValue: link.service),
                  let rule = resolvedRule(for: link, snapshot: snapshot),
                  !rule.isDisabled else { continue }
            let evaluation = progressEvaluation(link, rule: rule, books: snapshot.books.map(\.progress))
            link.mappingNotice = evaluation.notice
            guard evaluation.canPublish, let update = evaluation.desiredState else {
                if link.resolutionPolicyEnabled {
                    try? await pauseResolvedLink(link, reason: "Progress sync paused: no safe mapping. Your tracker entry is unchanged.")
                } else {
                    markRuleReview(link, message: evaluation.notice ?? "Choose a complete progress mapping before syncing.")
                }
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
        await retryDeferredResolutionLinks()
        await retryDeferredResolutionMatches()
    }

    private func flushLink(_ linkID: String, userInitiated: Bool = false) async {
        guard suppressedLinkIDs[linkID] == nil, !resolutionHeldLinkIDs.contains(linkID),
              linkRecord(id: linkID)?.progressSyncPaused != true else { return }
        if let link = linkRecord(id: linkID), link.resolutionPolicyEnabled,
           link.stateRaw == TrackerLinkState.pendingReconciliation.rawValue {
            await syncSeries(serverID: link.serverID, seriesID: link.seriesID)
            return
        }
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
            if linkRecord(id: linkID)?.resolutionPolicyEnabled == true,
               resolutionCooldownUntil(service) != nil { return }
            guard suppressedLinkIDs[linkID] == nil, !resolutionHeldLinkIDs.contains(linkID),
                  linkRecord(id: linkID)?.progressSyncPaused != true,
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
                if let link = linkRecord(id: linkID), link.resolutionPolicyEnabled {
                    let remote = try await client(for: service).entry(mediaID: capturedMediaID)
                    guard mutation.fingerprint == capturedFingerprint, linkRecord(id: linkID) === link,
                          !link.progressSyncPaused, suppressedLinkIDs[linkID] == nil,
                          !resolutionHeldLinkIDs.contains(linkID) else { return }
                    if TrackerInitialReconciliationPolicy.decision(desired: desiredState, remote: remote) == .reviewRequired {
                        try await pauseResolvedLink(link, reason: "Progress sync paused to preserve the tracker’s existing progress and status.")
                        return
                    }
                }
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
                guard suppressedLinkIDs[linkID] == nil, linkRecord(id: linkID)?.progressSyncPaused != true,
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
                guard suppressedLinkIDs[linkID] == nil, linkRecord(id: linkID)?.progressSyncPaused != true,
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
                if kind == .rateLimit, linkRecord(id: linkID)?.resolutionPolicyEnabled == true {
                    mutation.nextAttemptAt = resolutionRetryDate(service)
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
        TrackerLinkRecord.authoritative((try? container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>(predicate: #Predicate {
            $0.id == id
        }))) ?? []).first
    }

    private func resolvedRule(
        for link: TrackerLinkRecord,
        snapshot: TrackerSeriesSnapshot
    ) -> TrackerProgressRule? {
        if link.progressSyncPaused { return .disabled }
        guard var stored = try? JSONDecoder().decode(TrackerProgressRule.self, from: link.encodedRule) else {
            markRuleReview(link, message: "The saved progress rule could not be read. Choose a new mapping before syncing.")
            return nil
        }
        if link.resolutionPolicyEnabled && stored.needsMigration {
            if let migrated = stored.resolvingLegacyIntent(using: snapshot.books.map(\.progress)) {
                stored = migrated
            } else if case .legacyManualPerBook = stored {
                return nil
            } else {
                stored = .automatic(overrides: [:])
            }
        }
        if link.excludesCurrentUnrecognizedFiles || link.automaticallyExcludeUnrecognizedFiles {
            let updated = TrackerResolutionPolicy.excludingUnrecognizedFiles(rule: stored,
                books: snapshot.books.map(\.progress), chapterTotal: link.mediaChapterCount, volumeTotal: link.mediaVolumeCount)
            if updated != stored || link.excludesCurrentUnrecognizedFiles {
                stored = updated
                link.encodedRule = (try? JSONEncoder().encode(updated)) ?? link.encodedRule
                link.updatedAt = now()
                link.lastAcknowledgedFingerprint = nil
                link.excludesCurrentUnrecognizedFiles = false
            }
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
        let records = TrackerLinkRecord.authoritative((try? container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>())) ?? [])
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
                resolutionPolicyEnabled: record.resolutionPolicyEnabled,
                automaticallyExcludeUnrecognizedFiles: record.automaticallyExcludeUnrecognizedFiles,
                excludesCurrentUnrecognizedFiles: record.excludesCurrentUnrecognizedFiles,
                progressSyncPaused: record.progressSyncPaused,
                resolutionNeedsMetadataRefresh: record.resolutionNeedsMetadataRefresh,
                resolutionRetryAt: record.resolutionRetryAt,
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
            if let record = TrackerLinkRecord.authoritative(byID[value.id] ?? []).first {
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
                    record.resolutionPolicyEnabled = value.resolutionPolicyEnabled ?? false
                    record.automaticallyExcludeUnrecognizedFiles = value.automaticallyExcludeUnrecognizedFiles ?? false
                    record.excludesCurrentUnrecognizedFiles = value.excludesCurrentUnrecognizedFiles ?? false
                    record.progressSyncPaused = value.progressSyncPaused ?? false
                    record.resolutionNeedsMetadataRefresh = value.resolutionNeedsMetadataRefresh ?? false
                    record.resolutionRetryAt = value.resolutionRetryAt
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
                record.resolutionPolicyEnabled = value.resolutionPolicyEnabled ?? false
                record.automaticallyExcludeUnrecognizedFiles = value.automaticallyExcludeUnrecognizedFiles ?? false
                record.excludesCurrentUnrecognizedFiles = value.excludesCurrentUnrecognizedFiles ?? false
                record.progressSyncPaused = value.progressSyncPaused ?? false
                record.resolutionNeedsMetadataRefresh = value.resolutionNeedsMetadataRefresh ?? false
                record.resolutionRetryAt = value.resolutionRetryAt
                record.updatedAt = value.updatedAt
                context.insert(record)
                changed = true
            }
        }
        let pausedIDs = Set(values.filter { $0.progressSyncPaused == true }.map(\.id))
        let mutations = (try? context.fetch(FetchDescriptor<TrackerMutationRecord>())) ?? []
        for mutation in mutations where pausedIDs.contains(normalizedLinkID(for: mutation)) {
            context.delete(mutation)
            changed = true
        }
        return changed
    }

    private func saveKeychainLinks(_ values: [LinkValue]? = nil, modifiedAt: Date = .now) async throws {
        let links = values ?? linkValues()
        let snapshot = LinkSnapshot(links: links, modifiedAt: modifiedAt)
        linkMirrorRevision += 1
        try await linkMirror.save(snapshot, revision: linkMirrorRevision, credentials: credentials)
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
        if case .rateLimited(_, let retryAt) = connectionState(for: service) {
            defaults.set(retryAt, forKey: "tracker.resolution.cooldown.\(service.rawValue)")
        }
    }

    private func clientIDKey(for service: TrackerService) -> String {
        "trackerClientID.\(service.rawValue)"
    }
}

extension TrackerSyncEngine {
    private func progressEvaluation(_ link: TrackerLinkRecord, rule: TrackerProgressRule,
                                    books: [TrackerBookProgress]) -> TrackerProgressEvaluation {
        if link.resolutionPolicyEnabled {
            return TrackerResolutionPolicy.evaluation(rule: rule, books: books,
                chapterTotal: link.mediaChapterCount, volumeTotal: link.mediaVolumeCount)
        }
        return TrackerProgressCalculator.evaluate(rule: rule, books: books,
            trackerChapterTotal: link.mediaChapterCount, trackerVolumeTotal: link.mediaVolumeCount)
    }

    private func pauseResolvedLink(_ link: TrackerLinkRecord, reason: String) async throws {
        link.progressSyncPaused = true
        link.resolutionPolicyEnabled = true
        link.stateRaw = TrackerLinkState.active.rawValue
        link.mappingNotice = reason
        link.updatedAt = now()
        let mutations = try container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>())
        mutations.filter { normalizedLinkID(for: $0) == link.id }.forEach(container.mainContext.delete)
        try markResolvedMatches(for: link)
        try container.mainContext.save()
        try await saveKeychainLinks()
    }

    private func markResolvedMatches(for link: TrackerLinkRecord) throws {
        let records = try container.mainContext.fetch(FetchDescriptor<TrackerMatchRecord>())
        for record in records where record.serverID == link.serverID && record.seriesID == link.seriesID && record.service == link.service {
            record.outcome = .linked
            record.matchedMediaID = link.mediaID
            record.userDecisionRaw = TrackerMatchUserDecision.accepted.rawValue
            record.userDecisionAt = now()
            record.lastError = nil
            record.nextRetryAt = nil
        }
    }

    /// The engine owns the worker so navigation and scene changes do not own its
    /// lifetime. A system continued-processing lease keeps it runnable after Home.
    func resolveAttention(scope: TrackerResolutionScope, rememberExclusions: Bool, retryingMatch: Bool = false) async {
        guard resolutionTask == nil else { return }
        let saved = TrackerResolutionJob.load(from: defaults)
        if retryingMatch, saved != nil { return }
        let job = saved?.scope == scope ? saved! : TrackerResolutionJob(scope: scope, rememberExclusions: rememberExclusions)
        let runID = UUID()
        resolutionRunID = runID
        isResolvingAttention = true
        resolutionActivity = .init(scope: scope, processed: job.processed, total: job.total, title: "Preparing…")
        resolutionReport = nil
        pendingResolutionScope = nil
        let worker = Task { await performResolution(job: job, runID: runID, retryingMatch: retryingMatch) }
        resolutionTask = worker
        await worker.value
    }

    private func performResolution(job initialJob: TrackerResolutionJob, runID: UUID, retryingMatch: Bool) async {
        var job = initialJob
        let scope = job.scope
        let context = container.mainContext
        var completed = false
        defer {
            resolutionBackground?.finish(id: runID, success: completed)
            resolutionTask = nil
            if resolutionRunID == runID {
                resolutionReport = job.report
                resolutionActivity = nil
                isResolvingAttention = false
                resolutionRunID = nil
                pendingResolutionScope = completed ? nil : job.scope
            }
        }
        var hasProcessed = job.processed > 0 || job.targets != nil
        do {
            try checkResolutionRun(runID)
            try await checkpointResolution(job, runID: runID)
            if !retryingMatch {
                await resolutionBackground?.begin(id: runID) { [weak self] in
                    guard self?.resolutionRunID == runID else { return }
                    self?.resolutionTask?.cancel()
                }
            }
            try checkResolutionRun(runID)
            try context.save()
            let updates = pendingUpdateSummaries()
            let prepared = try await TrackerAttentionLoader.load(container: container, serverID: scope.serverID,
                seriesID: scope.seriesID, updates: updates)
            try checkResolutionRun(runID)
            if job.targets == nil {
                job.targets = prepared.groups.compactMap { group in
                    let services = group.services.filter { (scope.service == nil || $0.service == scope.service)
                        && ($0.tasks.contains { $0.category == .needsAttention } || retryingMatch) }.map(\.service)
                    return services.isEmpty ? nil : .init(seriesID: group.seriesID, services: services)
                }
                job.orphanIDs = scope.seriesID == nil ? updates.filter {
                    $0.serverID == nil && (scope.service == nil || $0.service == scope.service) && !$0.canRetry
                }.map(\.id) : []
                job.total = (job.targets?.count ?? 0) + job.orphanIDs.count
                try await checkpointResolution(job, runID: runID)
            }
            resolutionActivity = .init(scope: scope, processed: job.processed, total: job.total, title: "Preparing…")
            publishResolutionProgress(runID)
            while let target = job.targets?.first {
                try checkResolutionRun(runID)
                let group = prepared.groups.first { $0.seriesID == target.seriesID }
                resolutionActivity?.title = group?.title ?? "Series unavailable"
                while let service = job.targets?.first?.services.first {
                    try checkResolutionRun(runID)
                    let deferredMatch = hasDeferredResolutionMatch(serverID: scope.serverID, seriesID: target.seriesID, service: service)
                    if let group, group.services.contains(where: { $0.service == service
                        && ($0.tasks.contains { $0.category == .needsAttention } || retryingMatch || deferredMatch) }) {
                        if hasProcessed { try await resolutionPause(); try checkResolutionRun(runID) }
                        var report = job.report
                        do {
                            try await resolveService(group: group, service: service, rememberExclusions: job.rememberExclusions,
                                runID: runID, retryingMatch: retryingMatch, report: &report)
                        } catch is CancellationError { throw CancellationError() }
                        catch { report.failed += 1 }
                        try checkResolutionRun(runID)
                        job.report = report
                        hasProcessed = true
                    }
                    job.targets?[0].services.removeFirst()
                    try await checkpointResolution(job, runID: runID)
                }
                job.targets?.removeFirst()
                job.report.handled += 1
                job.processed += 1
                try await checkpointResolution(job, runID: runID)
                resolutionActivity?.processed = job.processed
                publishResolutionProgress(runID)
                await Task.yield()
            }
            while let id = job.orphanIDs.first {
                try checkResolutionRun(runID)
                if let orphan = updates.first(where: { $0.id == id && $0.serverID == nil }) {
                    if orphan.needsReconnect { job.report.reconnect.insert(orphan.service) }
                    else { try discardPendingMutationQuietly(id: orphan.id); job.report.leftUnlinked += 1 }
                }
                job.orphanIDs.removeFirst()
                job.processed += 1
                try await checkpointResolution(job, runID: runID)
                resolutionActivity?.processed = job.processed
                publishResolutionProgress(runID)
                await Task.yield()
            }
            // A cancellation after the final checkpoint has no remaining work
            // to pause. Still reject completion after a server/scope change.
            guard resolutionRunID == runID else { throw CancellationError() }
            defaults.removeObject(forKey: TrackerResolutionJob.storageKey)
            completed = true
        } catch is CancellationError {
            // Last committed target remains resumable, including a partially handled
            // series. Resolver gates re-read its saved decisions before doing more work.
        } catch { job.report.failed += 1 }
        if resolutionRunID == runID {
            await attention.refresh(serverID: scope.serverID, updates: pendingUpdateSummaries())
            if attention.errorMessage == nil {
                job.report.remainingAttention = attention.snapshot.groups.filter {
                    (scope.seriesID == nil || $0.seriesID == scope.seriesID) && $0.category(for: scope.service) == .needsAttention
                }.count
            } else { job.report.failed += 1 }
        }
    }

    private func checkpointResolution(_ job: TrackerResolutionJob, runID: UUID) async throws {
        let data = try await Task.detached(priority: .utility) { try JSONEncoder().encode(job) }.value
        // Encoding can outlive cancellation or a server switch. An obsolete
        // worker must never replace the current durable checkpoint.
        try checkResolutionRun(runID)
        defaults.set(data, forKey: TrackerResolutionJob.storageKey)
    }

    private func publishResolutionProgress(_ runID: UUID) {
        if let activity = resolutionActivity { resolutionBackground?.update(id: runID, activity: activity) }
    }

    private func checkResolutionRun(_ runID: UUID) throws {
        guard resolutionRunID == runID, !Task.isCancelled else { throw CancellationError() }
    }

    private func resolveService(group: TrackerAttentionSeries, service: TrackerService,
                                rememberExclusions: Bool, runID: UUID, retryingMatch: Bool,
                                report: inout TrackerResolutionReport) async throws {
        let linkID = "\(group.serverID):\(group.seriesID):\(service.rawValue)"
        let context = container.mainContext
        var existing = linkRecord(id: linkID)
        if retryingMatch, existing != nil { return }
        if existing?.progressSyncPaused == true { return }
        let pending = try context.fetch(FetchDescriptor<TrackerMutationRecord>(predicate: #Predicate {
            $0.linkID == linkID || $0.linkID == ""
        })).filter { normalizedLinkID(for: $0) == linkID }
        if let existing, existing.stateRaw == TrackerLinkState.reviewRequired.rawValue {
            try await pauseResolvedLink(existing, reason: "Progress sync paused to preserve the tracker’s existing progress and status.")
            report.paused += 1
            return
        }
        if let existing, pending.contains(where: { $0.failureKindRaw == TrackerFailureKind.permanent.rawValue }) {
            try await pauseResolvedLink(existing, reason: "Progress sync paused after a permanently invalid tracker update. Your tracker entry is unchanged.")
            report.paused += 1
            return
        }
        let matchID = TrackerMatchRecord.id(serverID: group.serverID, seriesID: group.seriesID, service: service)
        let record = try context.fetch(FetchDescriptor<TrackerMatchRecord>(predicate: #Predicate { $0.id == matchID })).first
        var chosen = record.flatMap { TrackerResolutionPolicy.candidate(in: $0.candidates) }
        if retryingMatch {
            guard existing == nil, record?.outcome == .temporarilyFailed,
                  record?.userDecisionRaw.flatMap(TrackerMatchUserDecision.init(rawValue:))?.resolutionRememberExclusions == rememberExclusions else { return }
        }
        if existing == nil, let record, record.outcome != .temporarilyFailed, chosen == nil {
            try ignoreMatch(recordID: record.id)
            report.leftUnlinked += 1
            return
        }
        guard let series = group.series, trackingAllowed(serverID: group.serverID, seriesID: group.seriesID) else {
            report.failed += 1
            return
        }
        let initialLinkUpdateAt = existing?.updatedAt
        let initialMatchDecisionAt = record?.userDecisionAt
        let connectionReady = await resolutionServiceIsReady(service)
        try checkResolutionRun(runID)
        guard linkRecord(id: linkID) === existing, existing?.updatedAt == initialLinkUpdateAt,
              record?.userDecisionAt == initialMatchDecisionAt else { report.waiting += 1; return }
        guard connectionReady else {
            switch connectionState(for: service) {
            case .signedOut, .reconnectRequired, .notConfigured: break
            default:
                if existing != nil || chosen != nil {
                    try await deferResolution(series: series, service: service, existing: existing, chosen: chosen,
                        rememberExclusions: rememberExclusions)
                }
            }
            if existing == nil, chosen == nil, let record {
                try deferMatchResolution(record, service: service, rememberExclusions: rememberExclusions)
            }
            recordResolutionWaiting(service, report: &report)
            return
        }
        try checkResolutionRun(runID)
        if existing == nil, chosen == nil, let record {
            if let retryAt = record.nextRetryAt, retryAt > now() {
                try deferMatchResolution(record, service: service, rememberExclusions: rememberExclusions)
                report.waiting += 1
                return
            }
            let decisionAt = record.userDecisionAt
            let identity = TrackerSeriesIdentity(series: series)
            var searchedTitles: Set<String> = []
            let queries = Array(identity.allTitles.filter {
                let title = TrackerMatchPolicy.normalized($0)
                return title.count >= 2 && searchedTitles.insert(title).inserted
            }.prefix(3))
            guard !queries.isEmpty else {
                record.lastError = "No searchable title is available. Find an entry manually or leave this series unlinked."
                try context.save()
                report.failed += 1
                return
            }
            var results: [Int: TrackerMedia] = [:]
            do {
                for query in queries {
                    try await resolutionPause()
                    try checkResolutionRun(runID)
                    for media in try await search(service, title: query) { results[media.id] = media }
                    try checkResolutionRun(runID)
                    // A manual decision or a new link made while searching wins.
                    guard record.userDecisionAt == decisionAt, linkRecord(id: linkID) == nil else {
                        report.waiting += 1
                        return
                    }
                }
                let evaluation = TrackerMatchPolicy.evaluate(identity: identity, candidates: Array(results.values))
                record.candidatesPayload = try JSONEncoder().encode(evaluation.candidates)
                record.outcome = evaluation.outcome
                record.attemptedAt = now()
                record.nextRetryAt = nil
                record.lastError = nil
                chosen = TrackerResolutionPolicy.candidate(in: evaluation.candidates)
                try context.save()
                if chosen == nil {
                    try ignoreMatch(recordID: record.id)
                    report.leftUnlinked += 1
                    return
                }
            } catch is CancellationError { throw CancellationError() }
            catch {
                try checkResolutionRun(runID)
                guard record.userDecisionAt == decisionAt, linkRecord(id: linkID) == nil else { report.waiting += 1; return }
                recordConnectionFailure(error, service: service)
                let kind = trackerFailureKind(for: error)
                record.lastError = kind == .authentication ? "Reconnect \(service.title) to retry matching."
                    : kind == .permanent || kind == .validation ? "Matching could not finish. Retry or find an entry manually."
                    : "Matching will retry after \(service.title) is available."
                if kind == .permanent || kind == .validation {
                    record.userDecisionRaw = nil
                    record.nextRetryAt = nil
                    try context.save()
                    report.failed += 1
                } else {
                    try deferMatchResolution(record, service: service, rememberExclusions: rememberExclusions)
                    recordResolutionWaiting(service, report: &report)
                }
                return
            }
        }
        guard existing != nil || chosen != nil else { report.failed += 1; return }
        resolutionHeldLinkIDs.insert(linkID)
        defer { resolutionHeldLinkIDs.remove(linkID) }
        if flushingLinkIDs.contains(linkID) {
            await withCheckedContinuation { flushWaiters[linkID, default: []].append($0) }
            try checkResolutionRun(runID)
            existing = linkRecord(id: linkID)
        }
        let mediaID = existing?.mediaID ?? chosen!.media.id
        let originalUpdateTime = existing?.updatedAt
        let originalMatchDecisionAt = record?.userDecisionAt
        let fallback = existing.map { TrackerMedia(id: $0.mediaID, title: $0.mediaTitle, alternateTitle: nil,
            total: $0.mediaChapterCount, chapterCount: $0.mediaChapterCount, volumeCount: $0.mediaVolumeCount) } ?? chosen!.media
        let media: TrackerMedia
        do {
            media = try await client(for: service).media(mediaID: mediaID) ?? fallback
        } catch {
            try checkResolutionRun(runID)
            guard linkRecord(id: linkID) === existing, existing?.updatedAt == originalUpdateTime,
                  existing != nil || record?.userDecisionAt == originalMatchDecisionAt else { report.waiting += 1; return }
            let kind = trackerFailureKind(for: error)
            if kind == .permanent || kind == .validation {
                if let existing {
                    try await pauseResolvedLink(existing, reason: "Progress sync paused: the tracker entry is unavailable. Your tracker entry is unchanged.")
                    report.paused += 1
                } else if let record {
                    try ignoreMatch(recordID: record.id)
                    report.leftUnlinked += 1
                }
            } else {
                recordConnectionFailure(error, service: service)
                if kind != .authentication {
                    try await deferResolution(series: series, service: service, existing: existing, chosen: chosen,
                        rememberExclusions: rememberExclusions)
                }
                recordResolutionWaiting(service, report: &report)
            }
            return
        }
        try checkResolutionRun(runID)
        existing = linkRecord(id: linkID)
        guard existing?.updatedAt == originalUpdateTime,
              existing != nil || record?.userDecisionAt == originalMatchDecisionAt else { report.waiting += 1; return }
        if existing == nil {
            let fresh = TrackerMatchPolicy.evaluate(identity: record?.identity ?? .init(series: series), candidates: [media])
            guard TrackerResolutionPolicy.candidate(in: fresh.candidates) != nil else {
                if let record { try ignoreMatch(recordID: record.id) }
                report.leftUnlinked += 1
                return
            }
        }
        let rule: TrackerProgressRule
        if let existing {
            guard let stored = try? JSONDecoder().decode(TrackerProgressRule.self, from: existing.encodedRule) else {
                try await pauseResolvedLink(existing, reason: "Progress sync paused: the saved mapping could not be read.")
                report.paused += 1
                return
            }
            rule = stored
        } else { rule = .automatic(overrides: [:]) }
        let beforeExcluded = excludedFileIDs(rule)
        do {
            authoritativeSnapshots.removeValue(forKey: snapshotKey(serverID: group.serverID, seriesID: group.seriesID))
            let outcome = try await link(series: series, service: service, media: media, rule: rule,
                resolutionPolicyEnabled: true, automaticallyExcludeUnrecognizedFiles: rememberExclusions)
            try checkResolutionRun(runID)
            guard let saved = linkRecord(id: linkID) else { return }
            resolutionHeldLinkIDs.remove(linkID)
            if !saved.progressSyncPaused { await flushLink(linkID) }
            try checkResolutionRun(runID)
            let queued = try context.fetch(FetchDescriptor<TrackerMutationRecord>())
                .filter { normalizedLinkID(for: $0) == linkID }
            if queued.contains(where: { $0.failureKindRaw == TrackerFailureKind.permanent.rawValue
                || $0.failureKindRaw == TrackerFailureKind.validation.rawValue }) {
                try await pauseResolvedLink(saved, reason: "Progress sync paused after an invalid tracker update. Your tracker entry is unchanged.")
            }
            let afterExcluded = excludedFileIDs((try? JSONDecoder().decode(TrackerProgressRule.self, from: saved.encodedRule)) ?? rule)
            for bookID in afterExcluded.subtracting(beforeExcluded) {
                report.newlyUnlinkedFiles.insert("\(group.serverID):\(group.seriesID):\(bookID)")
            }
            if saved.progressSyncPaused { report.paused += 1 }
            else if outcome == .deferred { report.waiting += 1 }
            else {
                if existing == nil { report.linked += 1 }
                if pendingUpdateSummaries().contains(where: { $0.serverID == group.serverID && $0.seriesID == group.seriesID && $0.service == service }) {
                    recordResolutionWaiting(service, report: &report)
                }
            }
            if outcome != .deferred { try markResolvedMatches(for: saved) }
            try context.save()
        } catch is CancellationError { throw CancellationError() }
        catch {
            try checkResolutionRun(runID)
            let kind = trackerFailureKind(for: error)
            if let saved = linkRecord(id: linkID), kind == .permanent || kind == .validation {
                try await pauseResolvedLink(saved, reason: "Progress sync paused after an invalid tracker response. Your tracker entry is unchanged.")
                report.paused += 1
            } else { recordResolutionWaiting(service, report: &report) }
        }
    }

    private func resolutionCooldownUntil(_ service: TrackerService) -> Date? {
        let links = TrackerLinkRecord.authoritative((try? container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>())) ?? [])
        let linkDates = links.filter { $0.service == service.rawValue && $0.resolutionPolicyEnabled && !$0.progressSyncPaused }
            .compactMap(\.resolutionRetryAt)
        let mutations = (try? container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>())) ?? []
        let queuedDates = mutations.filter { $0.service == service.rawValue && $0.failureKindRaw == TrackerFailureKind.rateLimit.rawValue }
            .map(\.nextAttemptAt)
        let saved = defaults.object(forKey: "tracker.resolution.cooldown.\(service.rawValue)") as? Date
        return (linkDates + queuedDates + [saved].compactMap { $0 }).filter { $0 > now() }.max()
    }

    private func resolutionServiceIsReady(_ service: TrackerService) async -> Bool {
        guard resolutionCooldownUntil(service) == nil else { return false }
        return await connectionIsReadyForFlush(service, userInitiated: false)
    }

    private func resolutionRetryDate(_ service: TrackerService) -> Date {
        let fallback: Date
        if case .rateLimited(_, let retryAt) = connectionState(for: service) { fallback = retryAt }
        else { fallback = now().addingTimeInterval(60) }
        return max(resolutionCooldownUntil(service) ?? .distantPast, fallback)
    }

    private func deferResolution(series: Series, service: TrackerService, existing: TrackerLinkRecord?,
                                 chosen: TrackerMatchCandidate?, rememberExclusions: Bool) async throws {
        let link: TrackerLinkRecord
        if let existing { link = existing }
        else if let chosen {
            link = TrackerLinkRecord(serverID: series.key.serverID, seriesID: series.key.remoteID, service: service.rawValue,
                mediaID: chosen.media.id, mediaTitle: chosen.media.title, mediaChapterCount: chosen.media.chapterCount,
                mediaVolumeCount: chosen.media.volumeCount, rule: .automatic(overrides: [:]))
            container.mainContext.insert(link)
        } else { return }
        link.resolutionPolicyEnabled = true
        link.automaticallyExcludeUnrecognizedFiles = rememberExclusions
        link.excludesCurrentUnrecognizedFiles = true
        link.resolutionNeedsMetadataRefresh = true
        link.resolutionRetryAt = resolutionRetryDate(service)
        link.stateRaw = TrackerLinkState.pendingReconciliation.rawValue
        link.mappingNotice = "Waiting for the tracker before resolving this series."
        link.updatedAt = now()
        try container.mainContext.save()
        try await saveKeychainLinks()
    }

    private func hasDeferredResolutionMatch(serverID: String, seriesID: String, service: TrackerService) -> Bool {
        let id = TrackerMatchRecord.id(serverID: serverID, seriesID: seriesID, service: service)
        guard linkRecord(id: id) == nil,
              let record = try? container.mainContext.fetch(FetchDescriptor<TrackerMatchRecord>(predicate: #Predicate { $0.id == id })).first else { return false }
        return record.outcome == .temporarilyFailed
            && record.userDecisionRaw.flatMap(TrackerMatchUserDecision.init(rawValue:))?.resolutionRememberExclusions != nil
    }

    private func deferMatchResolution(_ record: TrackerMatchRecord, service: TrackerService, rememberExclusions: Bool) throws {
        record.outcome = .temporarilyFailed
        record.retryCount += 1
        record.userDecisionRaw = (rememberExclusions ? TrackerMatchUserDecision.resolveRememberingExclusions : .resolveCurrentExclusions).rawValue
        record.userDecisionAt = now()
        record.attemptedAt = now()
        let serviceCooldown = resolutionCooldownUntil(service)
        if let previous = record.nextRetryAt, previous > now() {
            record.nextRetryAt = max(previous, serviceCooldown ?? .distantPast)
        } else {
            record.nextRetryAt = resolutionRetryDate(service)
        }
        switch connectionState(for: service) {
        case .signedOut, .reconnectRequired, .notConfigured:
            record.lastError = "Reconnect \(service.title) to retry matching."
            record.nextRetryAt = nil
        default:
            record.lastError = "Matching will retry on refresh after \(record.nextRetryAt!.formatted(date: .omitted, time: .shortened))."
        }
        try container.mainContext.save()
    }

    private func retryDeferredResolutionMatches() async {
        guard resolutionTask == nil, pendingResolutionScope == nil else { return }
        let records = (try? container.mainContext.fetch(FetchDescriptor<TrackerMatchRecord>())) ?? []
        for record in records where record.outcome == .temporarilyFailed {
            guard resolutionTask == nil, pendingResolutionScope == nil, !Task.isCancelled,
                  let choice = record.userDecisionRaw.flatMap(TrackerMatchUserDecision.init(rawValue:))?.resolutionRememberExclusions,
                  let service = TrackerService(rawValue: record.service),
                  (record.nextRetryAt ?? .distantPast) <= now(),
                  await resolutionServiceIsReady(service) else { continue }
            // Connection checks yield. A newer user decision made during that
            // wait must not become an automatic resolution target.
            guard record.outcome == .temporarilyFailed,
                  record.userDecisionRaw.flatMap(TrackerMatchUserDecision.init(rawValue:))?.resolutionRememberExclusions == choice,
                  linkRecord(id: record.id) == nil else { continue }
            await resolveAttention(scope: .init(serverID: record.serverID, service: service, seriesID: record.seriesID),
                rememberExclusions: choice, retryingMatch: true)
        }
    }

    private func retryDeferredResolutionLinks() async {
        let links = TrackerLinkRecord.authoritative(((try? container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>())) ?? []))
            .filter { $0.resolutionPolicyEnabled && !$0.progressSyncPaused
                && $0.stateRaw == TrackerLinkState.pendingReconciliation.rawValue
                && ($0.resolutionRetryAt ?? .distantPast) <= now() }
        for (index, link) in links.enumerated() {
            if Task.isCancelled { return }
            if index > 0 { try? await resolutionPause() }
            guard linkRecord(id: link.id) === link, !Task.isCancelled else { continue }
            await syncSeries(serverID: link.serverID, seriesID: link.seriesID)
        }
    }

    private func recordResolutionWaiting(_ service: TrackerService, report: inout TrackerResolutionReport) {
        switch connectionState(for: service) {
        case .signedOut, .reconnectRequired, .notConfigured: report.reconnect.insert(service)
        default: report.waiting += 1
        }
    }

    private func excludedFileIDs(_ rule: TrackerProgressRule) -> Set<String> {
        if case .automatic(let values) = rule { return Set(values.filter { !$0.value.hasKnownDimension }.keys) }
        return []
    }

    private func discardPendingMutationQuietly(id: String) throws {
        let context = container.mainContext
        let records = try context.fetch(FetchDescriptor<TrackerMutationRecord>(predicate: #Predicate { $0.id == id }))
        records.forEach(context.delete)
        try context.save()
    }
}
