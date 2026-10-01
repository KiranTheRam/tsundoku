import Foundation
import SwiftData
import Testing
@testable import Tsundoku

struct TrackerOAuthTests {
    @Test func buildsAuthorizationRequestsAndCallbackURLs() throws {
        let aniListURL = TrackerOAuth.aniListAuthorizationURL(clientID: "12345", state: "state-a")
        let aniList = try queryParameters(aniListURL)
        #expect(aniListURL.scheme == "https")
        #expect(aniListURL.host == "anilist.co")
        #expect(aniListURL.path == "/api/v2/oauth/authorize")
        #expect(aniList["client_id"] == "12345")
        #expect(aniList["response_type"] == "token")
        #expect(aniList["state"] == "state-a")
        #expect(aniList["redirect_uri"] == nil)
        #expect(TrackerOAuth.callbackURL(for: .aniList).absoluteString == "komgareader://oauth/anilist")

        let malURL = TrackerOAuth.malAuthorizationURL(
            clientID: "fixture-mal",
            state: "state-b",
            codeChallenge: "verifier"
        )
        let mal = try queryParameters(malURL)
        #expect(malURL.absoluteString.hasPrefix("https://myanimelist.net/v1/oauth2/authorize?"))
        #expect(mal["client_id"] == "fixture-mal")
        #expect(mal["response_type"] == "code")
        #expect(mal["code_challenge"] == "verifier")
        #expect(mal["code_challenge_method"] == "plain")
        #expect(mal["state"] == "state-b")
        #expect(mal["redirect_uri"] == "komgareader://oauth/mal")
        #expect(TrackerOAuth.callbackURL(for: .myAnimeList).absoluteString == "komgareader://oauth/mal")

        let request = TrackerOAuth.malTokenRequest(
            clientID: "fixture-mal",
            code: "authorization-code",
            verifier: "verifier"
        )
        let tokenBody = try formParameters(request)
        #expect(tokenBody["grant_type"] == "authorization_code")
        #expect(tokenBody["code"] == "authorization-code")
        #expect(tokenBody["code_verifier"] == "verifier")
        #expect(tokenBody["redirect_uri"] == "komgareader://oauth/mal")
    }

    @Test func parsesAniListFragmentAndMALQueryCallbacks() throws {
        let aniList = try #require(URL(string: "komgareader://oauth/anilist#access_token=abc123&state=state-a"))
        let mal = try #require(URL(string: "komgareader://oauth/mal?code=code-1&state=state-b"))

        #expect(TrackerOAuth.callbackParameters(from: aniList)["access_token"] == "abc123")
        #expect(TrackerOAuth.callbackParameters(from: aniList)["state"] == "state-a")
        #expect(TrackerOAuth.callbackParameters(from: mal)["code"] == "code-1")
        #expect(TrackerOAuth.callbackParameters(from: mal)["state"] == "state-b")
    }

    @Test func createsUniqueUnguessableStates() {
        let first = TrackerOAuth.randomState()
        let second = TrackerOAuth.randomState()
        #expect(first != second)
        #expect(first.count >= 43)
        #expect(second.count >= 43)
        #expect(!first.contains("="))
    }

    @Test func validatesExactStateServiceAndSingleUse() throws {
        let createdAt = Date(timeIntervalSince1970: 1_000)
        var attempt = TrackerOAuthAttempt(service: .aniList, state: "expected", createdAt: createdAt)
        let callback = try #require(URL(string: "komgareader://oauth/anilist#access_token=token&state=expected"))
        let values = try attempt.consumeCallback(callback, now: createdAt.addingTimeInterval(30), requiredCredential: "access_token")
        #expect(values["access_token"] == "token")

        #expect(throws: TrackerOAuthError.replayedAttempt) {
            try attempt.consumeCallback(callback, now: createdAt.addingTimeInterval(31), requiredCredential: "access_token")
        }
    }

    @Test func rejectsWrongServiceWrongOrMissingStateAndMissingCredential() throws {
        let now = Date(timeIntervalSince1970: 2_000)
        let wrongService = try #require(URL(string: "komgareader://oauth/mal?code=value&state=expected"))
        var serviceAttempt = TrackerOAuthAttempt(service: .aniList, state: "expected", createdAt: now)
        #expect(throws: TrackerOAuthError.wrongCallback) {
            try serviceAttempt.consumeCallback(wrongService, now: now, requiredCredential: "access_token")
        }

        let wrongState = try #require(URL(string: "komgareader://oauth/mal?code=value&state=wrong"))
        var stateAttempt = TrackerOAuthAttempt(service: .myAnimeList, state: "expected", createdAt: now)
        #expect(throws: TrackerOAuthError.mismatchedState) {
            try stateAttempt.consumeCallback(wrongState, now: now, requiredCredential: "code")
        }

        let missingState = try #require(URL(string: "komgareader://oauth/mal?code=value"))
        var missingStateAttempt = TrackerOAuthAttempt(service: .myAnimeList, state: "expected", createdAt: now)
        #expect(throws: TrackerOAuthError.missingState) {
            try missingStateAttempt.consumeCallback(missingState, now: now, requiredCredential: "code")
        }

        let missingCode = try #require(URL(string: "komgareader://oauth/mal?state=expected"))
        var missingCodeAttempt = TrackerOAuthAttempt(service: .myAnimeList, state: "expected", createdAt: now)
        #expect(throws: TrackerOAuthError.missingCredential) {
            try missingCodeAttempt.consumeCallback(missingCode, now: now, requiredCredential: "code")
        }

        let missingToken = try #require(URL(string: "komgareader://oauth/anilist#state=expected"))
        var missingTokenAttempt = TrackerOAuthAttempt(service: .aniList, state: "expected", createdAt: now)
        #expect(throws: TrackerOAuthError.missingCredential) {
            try missingTokenAttempt.consumeCallback(missingToken, now: now, requiredCredential: "access_token")
        }
    }

    @Test func rejectsExpiredAttemptsAndSurfacesProviderErrors() throws {
        let createdAt = Date(timeIntervalSince1970: 3_000)
        let success = try #require(URL(string: "komgareader://oauth/anilist#access_token=token&state=expected"))
        var expired = TrackerOAuthAttempt(service: .aniList, state: "expected", createdAt: createdAt)
        #expect(throws: TrackerOAuthError.expiredAttempt) {
            try expired.consumeCallback(
                success,
                now: createdAt.addingTimeInterval(TrackerOAuthAttempt.lifetime + 1),
                requiredCredential: "access_token"
            )
        }

        let denial = try #require(URL(string: "komgareader://oauth/anilist#error=access_denied&error_description=Access%20was%20denied&state=expected"))
        var denied = TrackerOAuthAttempt(service: .aniList, state: "expected", createdAt: createdAt)
        #expect(throws: TrackerOAuthError.providerRejected("Access was denied")) {
            try denied.consumeCallback(denial, now: createdAt, requiredCredential: "access_token")
        }
    }

    @Test func derivesAniListExpiryFromResponseOrJWT() throws {
        let now = Date(timeIntervalSince1970: 10_000)
        #expect(TrackerOAuth.expiration(parameters: ["expires_in": "3600"], token: "opaque", now: now) == now.addingTimeInterval(3600))

        let payload = try JSONSerialization.data(withJSONObject: ["exp": 20_000])
        let encodedPayload = payload.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        #expect(TrackerOAuth.expiration(parameters: [:], token: "header.\(encodedPayload).signature", now: now) == Date(timeIntervalSince1970: 20_000))
    }

    @MainActor
    @Test func resolvesBundledIDsThenIntentionalOverrideAndReset() async throws {
        let fixture = try makeFixture(configuration: TrackerClientIDConfiguration(
            aniList: "bundled-ani",
            myAnimeList: "bundled-mal"
        ))

        #expect(fixture.engine.clientIDResolution(for: .aniList) == TrackerClientIDResolution(value: "bundled-ani", source: .bundled))
        await fixture.engine.setClientID(" custom-ani ", for: .aniList)
        #expect(fixture.engine.clientIDResolution(for: .aniList) == TrackerClientIDResolution(value: "custom-ani", source: .manualOverride))
        await fixture.engine.resetClientIDToAppDefault(for: .aniList)
        #expect(fixture.engine.clientIDResolution(for: .aniList) == TrackerClientIDResolution(value: "bundled-ani", source: .bundled))
    }

    @MainActor
    @Test func migratesKnownTestPlaceholdersButPreservesOtherLegacyOverrides() throws {
        let suiteName = "TrackerPlaceholderMigration.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("anilist-id", forKey: "trackerClientID.aniList")
        defaults.set("legacy-custom-mal", forKey: "trackerClientID.myAnimeList")
        let engine = TrackerSyncEngine(
            modelContainer: try AppModelContainer.make(inMemory: true),
            credentials: InMemoryTrackerCredentialStore(),
            defaults: defaults,
            clientIDConfiguration: TrackerClientIDConfiguration(aniList: "bundled-ani", myAnimeList: "bundled-mal"),
            performsStartupTasks: false
        )

        #expect(engine.clientIDResolution(for: .aniList) == TrackerClientIDResolution(value: "bundled-ani", source: .bundled))
        #expect(engine.clientIDResolution(for: .myAnimeList) == TrackerClientIDResolution(value: "legacy-custom-mal", source: .manualOverride))
        #expect(defaults.string(forKey: "trackerClientID.aniList") == nil)
        #expect(defaults.string(forKey: "trackerClientID.myAnimeList") == nil)
    }

    @Test func missingReleaseConfigurationHasClearPreflightFailure() {
        let message = TrackerClientIDConfiguration.releasePreflightError(aniList: "", myAnimeList: "$(PERSONAL_MAL_CLIENT_ID)")
        #expect(message?.contains("ANILIST_CLIENT_ID") == true)
        #expect(message?.contains("MAL_CLIENT_ID") == true)
        #expect(message?.contains("Config/Personal.xcconfig") == true)
        #expect(TrackerClientIDConfiguration.releasePreflightError(aniList: "fixture-ani", myAnimeList: "fixture-mal") == nil)
    }

    @MainActor
    @Test func mirroredCustomIDsUseOnlyInjectedCredentials() async throws {
        let first = try makeFixture(configuration: TrackerClientIDConfiguration(aniList: "bundled-ani", myAnimeList: "bundled-mal"))
        await first.engine.setClientID("fixture-ani", for: .aniList)
        await first.engine.setClientID("fixture-mal", for: .myAnimeList)

        let secondSuite = "TrackerConfigurationRestore.\(UUID().uuidString)"
        let secondDefaults = try #require(UserDefaults(suiteName: secondSuite))
        defer { secondDefaults.removePersistentDomain(forName: secondSuite) }
        let restored = TrackerSyncEngine(
            modelContainer: first.container,
            credentials: first.credentials,
            defaults: secondDefaults,
            clientIDConfiguration: TrackerClientIDConfiguration(aniList: "bundled-ani", myAnimeList: "bundled-mal"),
            performsStartupTasks: false
        )
        await restored.reconcileKeychainConfiguration()

        #expect(restored.configuredClientID(for: .aniList) == "fixture-ani")
        #expect(restored.configuredClientID(for: .myAnimeList) == "fixture-mal")
        #expect(!(await first.credentials.operations).isEmpty)
    }

    @MainActor
    @Test func cancellationRestoresPriorStateWithoutCredentialsOrErrorState() async throws {
        let oauth = CancellingTrackerOAuth()
        let fixture = try makeFixture(
            configuration: TrackerClientIDConfiguration(aniList: "fixture-ani", myAnimeList: "fixture-mal"),
            oauthFactory: { oauth }
        )

        await #expect(throws: CancellationError.self) {
            _ = try await fixture.engine.connect(.aniList)
        }
        #expect(fixture.engine.connectionState(for: .aniList) == .notConnected)
        #expect(await fixture.credentials.storedValue(kind: .aniListToken) == nil)
        #expect(await fixture.credentials.storedValue(kind: .aniListAccount) == nil)
    }

    @MainActor
    @Test func rejectsASecondAuthorizationAttemptForTheSameService() async throws {
        let oauth = SuspendingTrackerOAuth()
        let fixture = try makeFixture(
            configuration: TrackerClientIDConfiguration(aniList: "fixture-ani", myAnimeList: "fixture-mal"),
            oauthFactory: { oauth }
        )
        let first = Task { try await fixture.engine.connect(.aniList) }
        await oauth.waitUntilStarted()

        await #expect(throws: TrackerOAuthError.authorizationInProgress) {
            _ = try await fixture.engine.connect(.aniList)
        }
        fixture.engine.cancelConnection(.aniList)
        await #expect(throws: CancellationError.self) { _ = try await first.value }
        #expect(fixture.engine.connectionState(for: .aniList) == .notConnected)
    }

    @MainActor
    @Test func verifiesIdentityBeforePersistingOrReportingConnected() async throws {
        let oauth = FixedTrackerOAuth()
        let fixture = try makeFixture(
            configuration: TrackerClientIDConfiguration(aniList: "fixture-ani", myAnimeList: "fixture-mal"),
            oauthFactory: { oauth },
            clientFactory: { _, _, _ in FailingIdentityClient() }
        )

        await #expect(throws: TrackerClientError.self) {
            _ = try await fixture.engine.connect(.aniList)
        }
        #expect(!fixture.engine.connected.contains(.aniList))
        #expect(await fixture.credentials.storedValue(kind: .aniListToken) == nil)
        #expect(await fixture.credentials.storedValue(kind: .aniListAccount) == nil)
    }

    @MainActor
    @Test func aniListExpiryBecomesReconnectRequired() async throws {
        let dates = TestDateSource(Date(timeIntervalSince1970: 50_000))
        let oauth = FixedTrackerOAuth(aniListExpiresAt: dates.value.addingTimeInterval(60))
        let fixture = try makeFixture(
            configuration: TrackerClientIDConfiguration(aniList: "fixture-ani", myAnimeList: "fixture-mal"),
            now: { dates.value },
            oauthFactory: { oauth }
        )

        _ = try await fixture.engine.connect(.aniList)
        guard case .connected = fixture.engine.connectionState(for: .aniList) else {
            Issue.record("Expected a verified connection")
            return
        }
        dates.value = dates.value.addingTimeInterval(61)
        await fixture.engine.refreshConnection(.aniList)
        guard case .reconnectRequired(let identity, _) = fixture.engine.connectionState(for: .aniList) else {
            Issue.record("Expected reconnect-required after expiry")
            return
        }
        #expect(identity?.name == "Fixture")
        #expect(!fixture.engine.connected.contains(.aniList))
    }

    @MainActor
    @Test func malRefreshRotatesTokensAndVerifiesIdentity() async throws {
        let counter = RefreshCounter()
        let fixture = try makeMALRefreshFixture(counter: counter) { _, _ in
            await counter.increment()
            return TrackerOAuthTokens(
                accessToken: "mal-refreshed",
                refreshToken: "mal-refresh-2",
                expiresAt: Date(timeIntervalSince1970: 90_000)
            )
        }
        _ = try await fixture.engine.connect(.myAnimeList)
        _ = try await fixture.engine.testConnection(.myAnimeList)

        #expect(await fixture.credentials.storedValue(kind: .myAnimeListToken) == "mal-refreshed")
        #expect(await fixture.credentials.storedValue(kind: .myAnimeListRefreshToken) == "mal-refresh-2")
        #expect(await counter.value == 1)
        guard case .connected(let session) = fixture.engine.connectionState(for: .myAnimeList) else {
            Issue.record("Expected connected state after refresh")
            return
        }
        #expect(session.identity.name == "Fixture")
    }

    @MainActor
    @Test func invalidMALRefreshRequiresReconnectAndDoesNotBecomeOfflineError() async throws {
        let counter = RefreshCounter()
        let fixture = try makeMALRefreshFixture(counter: counter) { _, _ in
            await counter.increment()
            throw TrackerClientError.authentication("Refresh token was revoked.")
        }
        _ = try await fixture.engine.connect(.myAnimeList)
        await #expect(throws: TrackerClientError.self) {
            _ = try await fixture.engine.testConnection(.myAnimeList)
        }

        guard case .reconnectRequired(let identity, _) = fixture.engine.connectionState(for: .myAnimeList) else {
            Issue.record("Expected reconnect-required for a revoked refresh token")
            return
        }
        #expect(identity?.name == "Fixture")
        #expect(await fixture.credentials.storedValue(kind: .myAnimeListToken) == nil)
        #expect(await fixture.credentials.storedValue(kind: .myAnimeListRefreshToken) == nil)
        #expect(await counter.value == 1)
    }

    @MainActor
    @Test func disconnectRemovesCredentialsButPreservesLinksUntilSeparateRemoval() async throws {
        let fixture = try makeFixture(
            configuration: TrackerClientIDConfiguration(aniList: "fixture-ani", myAnimeList: "fixture-mal"),
            oauthFactory: { FixedTrackerOAuth() }
        )
        _ = try await fixture.engine.connect(.aniList)

        let serverID = ServerID()
        let link = TrackerLinkRecord(
            serverID: serverID,
            seriesID: "series-1",
            service: TrackerService.aniList.rawValue,
            mediaID: 42,
            mediaTitle: "Fixture",
            rule: .bookNumber(offset: 0)
        )
        fixture.container.mainContext.insert(link)
        fixture.container.mainContext.insert(TrackerMutationRecord(
            service: TrackerService.aniList.rawValue,
            mediaID: 42,
            progress: 1,
            status: TrackerListStatus.current.rawValue,
            linkID: link.id,
            fingerprint: "fixture"
        ))
        try fixture.container.mainContext.save()

        try await fixture.engine.disconnect(.aniList)
        #expect(await fixture.credentials.storedValue(kind: .aniListToken) == nil)
        #expect(await fixture.credentials.storedValue(kind: .aniListAccount) == nil)
        #expect(try fixture.container.mainContext.fetchCount(FetchDescriptor<TrackerLinkRecord>()) == 1)
        #expect(try fixture.container.mainContext.fetchCount(FetchDescriptor<TrackerMutationRecord>()) == 1)

        try await fixture.engine.removeLinks(for: .aniList)
        #expect(try fixture.container.mainContext.fetchCount(FetchDescriptor<TrackerLinkRecord>()) == 0)
        #expect(try fixture.container.mainContext.fetchCount(FetchDescriptor<TrackerMutationRecord>()) == 0)
    }

    @Test func buildsMALRefreshRequestWithPublicClientFields() throws {
        let request = TrackerOAuth.malRefreshRequest(clientID: "mal-client", refreshToken: "refresh-token")
        let parameters = try formParameters(request)
        #expect(request.url?.absoluteString == "https://myanimelist.net/v1/oauth2/token")
        #expect(request.httpMethod == "POST")
        #expect(parameters["client_id"] == "mal-client")
        #expect(parameters["grant_type"] == "refresh_token")
        #expect(parameters["refresh_token"] == "refresh-token")
    }
}

@MainActor
private struct EngineFixture {
    let engine: TrackerSyncEngine
    let container: ModelContainer
    let credentials: InMemoryTrackerCredentialStore
    let defaults: UserDefaults
}

@MainActor
private func makeFixture(
    configuration: TrackerClientIDConfiguration,
    now: @escaping @Sendable () -> Date = Date.init,
    oauthFactory: @escaping () -> any TrackerOAuthAuthorizing = { FixedTrackerOAuth() },
    malTokenRefresher: @escaping @Sendable (String, String) async throws -> TrackerOAuthTokens = { _, _ in
        TrackerOAuthTokens(accessToken: "mal-refreshed", refreshToken: "mal-refresh-2", expiresAt: nil)
    },
    clientFactory: @escaping (
        TrackerService,
        String,
        (@Sendable () async throws -> String)?
    ) -> any TrackerClient = { service, _, _ in StableTrackerClient(service: service) }
) throws -> EngineFixture {
    let suiteName = "TrackerOAuthFixture.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    let container = try AppModelContainer.make(inMemory: true)
    let credentials = InMemoryTrackerCredentialStore()
    let engine = TrackerSyncEngine(
        modelContainer: container,
        credentials: credentials,
        defaults: defaults,
        clientIDConfiguration: configuration,
        now: now,
        oauthFactory: oauthFactory,
        malTokenRefresher: malTokenRefresher,
        clientFactory: clientFactory,
        performsStartupTasks: false
    )
    return EngineFixture(engine: engine, container: container, credentials: credentials, defaults: defaults)
}

@MainActor
private func makeMALRefreshFixture(
    counter: RefreshCounter,
    refresher: @escaping @Sendable (String, String) async throws -> TrackerOAuthTokens
) throws -> EngineFixture {
    try makeFixture(
        configuration: TrackerClientIDConfiguration(aniList: "fixture-ani", myAnimeList: "fixture-mal"),
        oauthFactory: { FixedTrackerOAuth() },
        malTokenRefresher: refresher,
        clientFactory: { service, token, refresh in
            if service == .myAnimeList, token == "mal-token", let refresh {
                return RefreshRequestingClient(service: service, refresh: refresh)
            }
            return StableTrackerClient(service: service)
        }
    )
}

@MainActor
private final class FixedTrackerOAuth: TrackerOAuthAuthorizing {
    private let aniListExpiresAt: Date?

    init(aniListExpiresAt: Date? = nil) {
        self.aniListExpiresAt = aniListExpiresAt
    }

    func authenticateAniList(clientID: String) async throws -> TrackerOAuthTokens {
        TrackerOAuthTokens(accessToken: "ani-token", refreshToken: nil, expiresAt: aniListExpiresAt)
    }

    func authenticateMAL(clientID: String) async throws -> TrackerOAuthTokens {
        TrackerOAuthTokens(accessToken: "mal-token", refreshToken: "mal-refresh", expiresAt: nil)
    }

    func cancel() {}
}

@MainActor
private final class CancellingTrackerOAuth: TrackerOAuthAuthorizing {
    func authenticateAniList(clientID: String) async throws -> TrackerOAuthTokens { throw CancellationError() }
    func authenticateMAL(clientID: String) async throws -> TrackerOAuthTokens { throw CancellationError() }
    func cancel() {}
}

@MainActor
private final class SuspendingTrackerOAuth: TrackerOAuthAuthorizing {
    private var continuation: CheckedContinuation<TrackerOAuthTokens, Error>?
    private var started = false

    func authenticateAniList(clientID: String) async throws -> TrackerOAuthTokens {
        started = true
        return try await withCheckedThrowingContinuation { continuation = $0 }
    }

    func authenticateMAL(clientID: String) async throws -> TrackerOAuthTokens {
        try await authenticateAniList(clientID: clientID)
    }

    func cancel() {
        continuation?.resume(throwing: CancellationError())
        continuation = nil
    }

    func waitUntilStarted() async {
        while !started { await Task.yield() }
    }
}

private actor StableTrackerClient: TrackerClient {
    let service: TrackerService

    init(service: TrackerService) {
        self.service = service
    }

    func search(title: String) async throws -> [TrackerMedia] { [] }
    func entry(mediaID: Int) async throws -> TrackerRemoteEntryResult { .missing }
    func update(
        mediaID: Int,
        progress: Int,
        volumeProgress: Int?,
        status: String
    ) async throws -> TrackerUpdateAcknowledgement {
        TrackerUpdateAcknowledgement(
            service: service,
            mediaID: mediaID,
            chapterProgress: progress,
            volumeProgress: volumeProgress,
            status: TrackerListStatus(serviceValue: status),
            acknowledgedAt: .now
        )
    }
    func identity() async throws -> TrackerIdentity { TrackerIdentity(id: 1, name: "Fixture") }
}

private actor FailingIdentityClient: TrackerClient {
    func search(title: String) async throws -> [TrackerMedia] { [] }
    func entry(mediaID: Int) async throws -> TrackerRemoteEntryResult { .missing }
    func update(
        mediaID: Int,
        progress: Int,
        volumeProgress: Int?,
        status: String
    ) async throws -> TrackerUpdateAcknowledgement {
        throw TrackerClientError.transient("Unavailable")
    }
    func identity() async throws -> TrackerIdentity { throw TrackerClientError.transient("Unavailable") }
}

private actor RefreshRequestingClient: TrackerClient {
    let service: TrackerService
    let refresh: @Sendable () async throws -> String

    init(service: TrackerService, refresh: @escaping @Sendable () async throws -> String) {
        self.service = service
        self.refresh = refresh
    }

    func search(title: String) async throws -> [TrackerMedia] { [] }
    func entry(mediaID: Int) async throws -> TrackerRemoteEntryResult { .missing }
    func update(
        mediaID: Int,
        progress: Int,
        volumeProgress: Int?,
        status: String
    ) async throws -> TrackerUpdateAcknowledgement {
        throw TrackerClientError.invalidResponse
    }
    func identity() async throws -> TrackerIdentity {
        _ = try await refresh()
        return TrackerIdentity(id: 1, name: "Fixture")
    }
}

private actor RefreshCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}

private final class TestDateSource: @unchecked Sendable {
    private let lock = NSLock()
    private var storedValue: Date

    init(_ value: Date) {
        storedValue = value
    }

    var value: Date {
        get { lock.withLock { storedValue } }
        set { lock.withLock { storedValue = newValue } }
    }
}

private func queryParameters(_ url: URL) throws -> [String: String] {
    let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
    return Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in
        item.value.map { (item.name, $0) }
    })
}

private func formParameters(_ request: URLRequest) throws -> [String: String] {
    let body = try #require(request.httpBody.flatMap { String(data: $0, encoding: .utf8) })
    return Dictionary(uniqueKeysWithValues: (URLComponents(string: "?\(body)")?.queryItems ?? []).compactMap { item in
        item.value.map { (item.name, $0) }
    })
}
