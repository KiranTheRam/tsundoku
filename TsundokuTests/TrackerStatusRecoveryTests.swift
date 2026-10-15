import Foundation
import SwiftData
import Testing
@testable import Tsundoku

@MainActor
struct TrackerStatusRecoveryTests {
    @Test func connectionPresentationsCoverEveryStateWithNamedActions() {
        let identity = TrackerIdentity(id: 1, name: "Reader")
        let checkedAt = Date(timeIntervalSince1970: 1_000)
        let retryAt = checkedAt.addingTimeInterval(60)
        let values: [(TrackerConnectionState, TrackerConnectionPrimaryAction)] = [
            (.notConfigured, .none),
            (.signedOut, .connect),
            (.checking(identity), .none),
            (.connecting, .none),
            (.connected(TrackerAccountSession(identity: identity, verifiedAt: checkedAt, expiresAt: nil)), .manage),
            (.reconnectRequired(identity, "revoked"), .reconnect),
            (.temporarilyUnavailable(identity, "offline"), .retry),
            (.rateLimited(identity, retryAt), .retry)
        ]

        for (state, expectedAction) in values {
            let presentation = TrackerConnectionPresentation.make(service: .aniList, state: state)
            #expect(presentation.primaryAction == expectedAction)
            #expect(!presentation.status.isEmpty)
            #expect(!presentation.symbol.isEmpty)
        }
    }

    @Test func foregroundChecksAreThrottledAndPreserveIdentityAcrossOutages() async throws {
        let dates = RecoveryDateSource(Date(timeIntervalSince1970: 10_000))
        let client = RecoveryTrackerClient(service: .aniList)
        let fixture = try makeFixture(now: { dates.value }, client: client)

        await fixture.engine.refreshConnection(.aniList)
        #expect(await client.identityCallCount == 1)
        guard case .connected(let session) = fixture.engine.connectionState(for: .aniList) else {
            Issue.record("Expected a verified connection")
            return
        }
        #expect(session.identity.name == "Fixture Reader")

        await fixture.engine.verifyHealthOnForeground()
        #expect(await client.identityCallCount == 1)

        dates.value = dates.value.addingTimeInterval(TrackerSyncEngine.healthCheckInterval + 1)
        await client.setIdentityMode(.offline)
        await fixture.engine.verifyHealthOnForeground()
        guard case .temporarilyUnavailable(let offlineIdentity, _) = fixture.engine.connectionState(for: .aniList) else {
            Issue.record("Expected an offline state")
            return
        }
        #expect(offlineIdentity?.name == "Fixture Reader")

        let retryAt = dates.value.addingTimeInterval(90)
        await client.setIdentityMode(.rateLimited(retryAt))
        await fixture.engine.refreshConnection(.aniList)
        guard case .rateLimited(let limitedIdentity, let storedRetryAt) = fixture.engine.connectionState(for: .aniList) else {
            Issue.record("Expected a rate-limited state")
            return
        }
        #expect(limitedIdentity?.name == "Fixture Reader")
        #expect(storedRetryAt == retryAt)

        await client.setIdentityMode(.revoked)
        await fixture.engine.refreshConnection(.aniList)
        guard case .reconnectRequired(let revokedIdentity, _) = fixture.engine.connectionState(for: .aniList) else {
            Issue.record("Expected reconnect-required")
            return
        }
        #expect(revokedIdentity?.name == "Fixture Reader")

        await client.setIdentityMode(.available)
        await fixture.engine.refreshConnection(.aniList)
        guard case .connected = fixture.engine.connectionState(for: .aniList) else {
            Issue.record("Expected a restored connection")
            return
        }
    }

    @Test func signedOutHealthChecksDiscoverDelayedKeychainCredentialsAfterThrottle() async throws {
        let dates = RecoveryDateSource(Date(timeIntervalSince1970: 20_000))
        let client = RecoveryTrackerClient(service: .aniList)
        let fixture = try makeFixture(now: { dates.value }, client: client, initialToken: nil)

        await fixture.engine.refreshConnection(.aniList)
        #expect(fixture.engine.connectionState(for: .aniList) == .signedOut)
        #expect(await client.identityCallCount == 0)

        await fixture.credentials.saveTrackerValue(
            "delayed-token",
            kind: .aniListToken,
            account: "default",
            synchronizable: true
        )
        await fixture.engine.verifyHealthOnForeground()
        #expect(fixture.engine.connectionState(for: .aniList) == .signedOut)
        #expect(await client.identityCallCount == 0)

        dates.value = dates.value.addingTimeInterval(TrackerSyncEngine.healthCheckInterval + 1)
        await fixture.engine.verifyHealthOnForeground()
        guard case .connected(let session) = fixture.engine.connectionState(for: .aniList) else {
            Issue.record("Expected delayed Keychain credentials to be discovered")
            return
        }
        #expect(session.identity.name == "Fixture Reader")
        #expect(await client.identityCallCount == 1)
    }

    @Test func pendingUpdatesResolveTitlesAndUseSafeMissingSeriesFallback() throws {
        let client = RecoveryTrackerClient(service: .aniList)
        let fixture = try makeFixture(client: client)
        let series = makeSeries(title: "One Piece")
        let link = makeLink(series: series, service: .aniList, mediaID: 42)
        let mutation = TrackerMutationRecord(
            service: TrackerService.aniList.rawValue,
            mediaID: 42,
            progress: nil,
            volumeProgress: 6,
            status: TrackerListStatus.current.rawValue,
            linkID: link.id,
            fingerprint: "pending"
        )
        fixture.container.mainContext.insert(CachedSeriesRecord(series: series))
        fixture.container.mainContext.insert(link)
        fixture.container.mainContext.insert(mutation)
        try fixture.container.mainContext.save()

        var summary = try #require(fixture.engine.pendingUpdateSummaries().first)
        #expect(summary.title == "One Piece")
        #expect(summary.detail.contains("6 volumes"))
        #expect(summary.canOpenSeries)
        #expect(summary.series == series)
        #expect(!summary.diagnostics.lowercased().contains("token"))

        let cached = try fixture.container.mainContext.fetch(FetchDescriptor<CachedSeriesRecord>())
        cached.forEach(fixture.container.mainContext.delete)
        try fixture.container.mainContext.save()
        summary = try #require(fixture.engine.pendingUpdateSummaries().first)
        #expect(summary.title == "Tracker Entry")
        #expect(!summary.canOpenSeries)
        #expect(summary.series == nil)
    }

    @Test func pendingActionAvailabilityMatchesFailureCategory() throws {
        let fixture = try makeFixture(client: RecoveryTrackerClient(service: .aniList))
        let series = makeSeries()
        let link = makeLink(series: series, service: .aniList, mediaID: 42)
        fixture.container.mainContext.insert(link)
        let categories: [(TrackerFailureKind, Bool, Bool)] = [
            (.transient, true, false),
            (.rateLimit, true, false),
            (.authentication, false, true),
            (.validation, false, false),
            (.permanent, false, false)
        ]
        for (index, category) in categories.enumerated() {
            let mutation = TrackerMutationRecord(
                service: TrackerService.aniList.rawValue,
                mediaID: 42 + index,
                progress: index,
                status: TrackerListStatus.current.rawValue,
                linkID: "\(link.id)-\(index)",
                fingerprint: "failure-\(index)"
            )
            mutation.failureKindRaw = category.0.rawValue
            fixture.container.mainContext.insert(mutation)
        }
        try fixture.container.mainContext.save()

        let summaries = fixture.engine.pendingUpdateSummaries()
        #expect(summaries.count == categories.count)
        for (index, category) in categories.enumerated() {
            let summary = try #require(summaries.first { $0.diagnostics.contains("Media ID: \(42 + index)") })
            #expect(summary.canRetry == category.1)
            #expect(summary.needsReconnect == category.2)
        }
    }

    @Test func unlinkRemovesOnlySelectedLinkAndQueueWithoutRemoteWrite() async throws {
        let client = RecoveryTrackerClient(service: .aniList)
        let fixture = try makeFixture(client: client)
        let series = makeSeries()
        let aniLink = makeLink(series: series, service: .aniList, mediaID: 42)
        let malLink = makeLink(series: series, service: .myAnimeList, mediaID: 43)
        fixture.container.mainContext.insert(aniLink)
        fixture.container.mainContext.insert(malLink)
        fixture.container.mainContext.insert(makeMutation(link: aniLink, service: .aniList, mediaID: 42))
        fixture.container.mainContext.insert(makeMutation(link: malLink, service: .myAnimeList, mediaID: 43))
        try fixture.container.mainContext.save()

        try await fixture.engine.unlink(series: series, service: .aniList)

        let links = try fixture.container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>())
        let mutations = try fixture.container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>())
        #expect(Set(links.map(\.service)) == Set([TrackerService.myAnimeList.rawValue]))
        #expect(Set(mutations.map(\.service)) == Set([TrackerService.myAnimeList.rawValue]))
        #expect(await client.updateCallCount == 0)
        #expect(fixture.engine.syncNotice?.state == .succeeded)
    }

    @Test func staleCrossDeviceSnapshotCannotRestoreAnUnlinkedService() async throws {
        let client = RecoveryTrackerClient(service: .aniList)
        let fixture = try makeFixture(client: client)
        let series = makeSeries()
        fixture.container.mainContext.insert(makeLink(series: series, service: .aniList, mediaID: 42))
        try fixture.container.mainContext.save()

        await fixture.engine.reconcileKeychainLinks()
        let storedSnapshot = await fixture.credentials.storedValue(kind: .trackerLinks)
        let staleSnapshot = try #require(storedSnapshot)

        try await fixture.engine.unlink(series: series, service: .aniList)
        await fixture.credentials.saveTrackerValue(
            staleSnapshot,
            kind: .trackerLinks,
            account: "default",
            synchronizable: true
        )
        await fixture.engine.reconcileKeychainLinks()

        #expect(try fixture.container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>()).isEmpty)
        #expect(await client.updateCallCount == 0)
        #expect(await fixture.credentials.storedValue(kind: .trackerLinks) != staleSnapshot)
    }

    @Test func badgeStatesHaveTextSymbolsAccessibilityAndRecoveryService() async throws {
        let client = RecoveryTrackerClient(service: .aniList)
        let fixture = try makeFixture(client: client)
        let series = makeSeries()
        var status = fixture.engine.seriesLinkStatus(for: series)
        #expect(status.kind == .notLinked)
        #expect(!status.symbol.isEmpty)
        #expect(!status.accessibilityLabel.isEmpty)
        #expect(!status.accessibilityValue.isEmpty)

        await fixture.engine.refreshConnection(.aniList)
        let link = makeLink(series: series, service: .aniList, mediaID: 42)
        link.stateRaw = TrackerLinkState.active.rawValue
        fixture.container.mainContext.insert(link)
        try fixture.container.mainContext.save()
        status = fixture.engine.seriesLinkStatus(for: series)
        #expect(status.kind == .healthy)

        let mutation = makeMutation(link: link, service: .aniList, mediaID: 42)
        fixture.container.mainContext.insert(mutation)
        try fixture.container.mainContext.save()
        status = fixture.engine.seriesLinkStatus(for: series)
        #expect(status.kind == .pendingSync)
        #expect(status.recoveryService == .aniList)

        mutation.automaticRetryStopped = true
        mutation.failureKindRaw = TrackerFailureKind.permanent.rawValue
        try fixture.container.mainContext.save()
        #expect(fixture.engine.seriesLinkStatus(for: series).kind == .failed)

        link.stateRaw = TrackerLinkState.needsRuleReview.rawValue
        try fixture.container.mainContext.save()
        #expect(fixture.engine.seriesLinkStatus(for: series).kind == .needsReview)
    }

    @Test func backgroundSuccessIsSilentButExplicitRetryShowsToast() async throws {
        let client = RecoveryTrackerClient(service: .aniList)
        let fixture = try makeFixture(client: client)
        let series = makeSeries()
        let link = makeLink(series: series, service: .aniList, mediaID: 42)
        link.stateRaw = TrackerLinkState.active.rawValue
        fixture.container.mainContext.insert(link)
        let background = makeMutation(link: link, service: .aniList, mediaID: 42)
        fixture.container.mainContext.insert(background)
        try fixture.container.mainContext.save()

        await fixture.engine.retryPending()
        #expect(fixture.engine.syncNotice == nil)

        let explicit = makeMutation(link: link, service: .aniList, mediaID: 42)
        fixture.container.mainContext.insert(explicit)
        try fixture.container.mainContext.save()
        await fixture.engine.retryPendingMutation(id: explicit.id)
        #expect(fixture.engine.syncNotice?.state == .succeeded)
    }

    @Test func oldPersistedLinkStillProducesManageableDetails() throws {
        let fixture = try makeFixture(client: RecoveryTrackerClient(service: .aniList))
        let series = makeSeries()
        let link = TrackerLinkRecord(
            serverID: series.key.serverID,
            seriesID: series.key.remoteID,
            service: TrackerService.aniList.rawValue,
            mediaID: 42,
            mediaTitle: "Legacy Entry",
            rule: .legacyBookNumber(offset: 0),
            state: .active
        )
        fixture.container.mainContext.insert(link)
        try fixture.container.mainContext.save()

        let detail = try #require(fixture.engine.linkDetails(for: series).first)
        #expect(detail.mediaTitle == "Legacy Entry")
        #expect(detail.ruleDescription == "Older rule needs review")
        #expect(!detail.stateDescription.isEmpty)
    }

    @Test func manualConflictCanBeKeptUnlinkedWithoutScanRecordOrRemoteWrite() async throws {
        let client = RecoveryTrackerClient(service: .aniList)
        let fixture = try makeFixture(client: client)
        let series = makeSeries()
        let aniLink = makeLink(series: series, service: .aniList, mediaID: 42)
        aniLink.stateRaw = TrackerLinkState.reviewRequired.rawValue
        let malLink = makeLink(series: series, service: .myAnimeList, mediaID: 43)
        fixture.container.mainContext.insert(CachedSeriesRecord(series: series))
        fixture.container.mainContext.insert(aniLink)
        fixture.container.mainContext.insert(malLink)
        fixture.container.mainContext.insert(makeMutation(link: aniLink, service: .aniList, mediaID: 42))
        fixture.container.mainContext.insert(makeMutation(link: malLink, service: .myAnimeList, mediaID: 43))
        try fixture.container.mainContext.save()

        try await fixture.engine.resolveLinkedProgressConflict(linkID: aniLink.id, useProviderProgress: false)

        let links = try fixture.container.mainContext.fetch(FetchDescriptor<TrackerLinkRecord>())
        let updates = try fixture.container.mainContext.fetch(FetchDescriptor<TrackerMutationRecord>())
        let ignored = try #require(fixture.container.mainContext.fetch(FetchDescriptor<TrackerMatchRecord>()).first)
        #expect(links.map(\.service) == [TrackerService.myAnimeList.rawValue])
        #expect(updates.map(\.service) == [TrackerService.myAnimeList.rawValue])
        #expect(ignored.outcome == .ignored)
        #expect(ignored.userDecisionRaw == TrackerMatchUserDecision.keepUnlinked.rawValue)
        #expect(await client.updateCallCount == 0)
    }

    @Test func manualConflictCannotPublishWithoutCompleteLiveSnapshot() async throws {
        let client = RecoveryTrackerClient(service: .aniList)
        let fixture = try makeFixture(client: client)
        let series = makeSeries()
        let link = makeLink(series: series, service: .aniList, mediaID: 42)
        link.stateRaw = TrackerLinkState.reviewRequired.rawValue
        fixture.container.mainContext.insert(link)
        try fixture.container.mainContext.save()
        do {
            try await fixture.engine.resolveLinkedProgressConflict(linkID: link.id, useProviderProgress: true)
            Issue.record("Expected live-snapshot gate")
        } catch {}
        #expect(link.stateRaw == TrackerLinkState.reviewRequired.rawValue)
        #expect(await client.updateCallCount == 0)
        #expect(try fixture.container.mainContext.fetchCount(FetchDescriptor<TrackerMutationRecord>()) == 0)
    }

    private func makeFixture(
        now: @escaping @Sendable () -> Date = Date.init,
        client: RecoveryTrackerClient,
        initialToken: String? = "fixture-token"
    ) throws -> RecoveryFixture {
        let container = try AppModelContainer.make(inMemory: true)
        let values = initialToken.map { [TrackerCredentialKind.aniListToken: $0] } ?? [:]
        let credentials = InMemoryTrackerCredentialStore(values: values)
        let defaults = UserDefaults(suiteName: "TrackerStatusRecovery.\(UUID().uuidString)")!
        let engine = TrackerSyncEngine(
            modelContainer: container,
            credentials: credentials,
            defaults: defaults,
            clientIDConfiguration: TrackerClientIDConfiguration(aniList: "fixture-ani", myAnimeList: "fixture-mal"),
            now: now,
            clientFactory: { _, _, _ in client },
            performsStartupTasks: false
        )
        return RecoveryFixture(engine: engine, container: container, credentials: credentials)
    }

    private func makeSeries(title: String = "Fixture Series") -> Series {
        Series(
            key: SeriesKey(serverID: ServerID(), remoteID: "series-1"),
            libraryID: "library",
            title: title,
            summary: "",
            status: "ongoing",
            readingDirection: "LEFT_TO_RIGHT",
            genres: [],
            tags: [],
            booksCount: 1,
            booksReadCount: 0,
            booksInProgressCount: 0,
            lastModified: .now,
            libraryContentType: .manga
        )
    }

    private func makeLink(
        series: Series,
        service: TrackerService,
        mediaID: Int
    ) -> TrackerLinkRecord {
        TrackerLinkRecord(
            serverID: series.key.serverID,
            seriesID: series.key.remoteID,
            service: service.rawValue,
            mediaID: mediaID,
            mediaTitle: "Tracker Entry",
            rule: .volumesFromBookNumber(offset: 0),
            state: .active
        )
    }

    private func makeMutation(
        link: TrackerLinkRecord,
        service: TrackerService,
        mediaID: Int
    ) -> TrackerMutationRecord {
        TrackerMutationRecord(
            service: service.rawValue,
            mediaID: mediaID,
            progress: nil,
            volumeProgress: 1,
            status: TrackerListStatus.current.rawValue,
            linkID: link.id,
            fingerprint: UUID().uuidString
        )
    }
}

@MainActor
private struct RecoveryFixture {
    let engine: TrackerSyncEngine
    let container: ModelContainer
    let credentials: InMemoryTrackerCredentialStore
}

private final class RecoveryDateSource: @unchecked Sendable {
    var value: Date
    init(_ value: Date) { self.value = value }
}

private actor RecoveryTrackerClient: TrackerClient {
    enum IdentityMode: Sendable {
        case available
        case offline
        case rateLimited(Date)
        case revoked
    }

    let service: TrackerService
    private var identityMode: IdentityMode = .available
    private(set) var identityCallCount = 0
    private(set) var updateCallCount = 0

    init(service: TrackerService) {
        self.service = service
    }

    func setIdentityMode(_ mode: IdentityMode) {
        identityMode = mode
    }

    func search(title: String) async throws -> [TrackerMedia] { [] }
    func entry(mediaID: Int) async throws -> TrackerRemoteEntryResult { .missing }

    func identity() async throws -> TrackerIdentity {
        identityCallCount += 1
        switch identityMode {
        case .available:
            return TrackerIdentity(id: 1, name: "Fixture Reader")
        case .offline:
            throw URLError(.notConnectedToInternet)
        case .rateLimited(let retryAt):
            throw TrackerClientError.rateLimited(retryAt)
        case .revoked:
            throw TrackerClientError.authentication("Authorization was revoked.")
        }
    }

    func update(
        mediaID: Int,
        desiredState: TrackerDesiredState
    ) async throws -> TrackerUpdateAcknowledgement {
        updateCallCount += 1
        return TrackerUpdateAcknowledgement(
            service: service,
            mediaID: mediaID,
            chapterProgress: desiredState.chapterProgress,
            volumeProgress: desiredState.volumeProgress,
            status: desiredState.status,
            acknowledgedAt: .now
        )
    }
}
