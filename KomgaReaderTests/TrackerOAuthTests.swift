import Foundation
import Testing
@testable import KomgaReader

struct TrackerOAuthTests {
    @MainActor
    @Test func parsesAniListFragmentAndMALQueryCallbacks() throws {
        let aniList = try #require(URL(string: "komgareader://oauth/anilist#access_token=abc123&state=state-a"))
        let mal = try #require(URL(string: "komgareader://oauth/mal?code=code-1&state=state-b"))

        #expect(TrackerOAuth.callbackParameters(from: aniList)["access_token"] == "abc123")
        #expect(TrackerOAuth.callbackParameters(from: aniList)["state"] == "state-a")
        #expect(TrackerOAuth.callbackParameters(from: mal)["code"] == "code-1")
        #expect(TrackerOAuth.callbackParameters(from: mal)["state"] == "state-b")
    }

    @MainActor
    @Test func buildsAniListImplicitAuthorizationRequestWithoutRedirectOverride() throws {
        let url = TrackerOAuth.aniListAuthorizationURL(clientID: "12345", state: "state-a")
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let parameters = Dictionary(
            uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in
                item.value.map { (item.name, $0) }
            }
        )

        #expect(components.scheme == "https")
        #expect(components.host == "anilist.co")
        #expect(components.path == "/api/v2/oauth/authorize")
        #expect(parameters["client_id"] == "12345")
        #expect(parameters["response_type"] == "token")
        #expect(parameters["state"] == "state-a")
        #expect(parameters["redirect_uri"] == nil)
    }

    @MainActor
    @Test func storesTrackerClientIDsInAppConfiguration() throws {
        let suiteName = "TrackerConfigurationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let engine = TrackerSyncEngine(
            modelContainer: try AppModelContainer.make(inMemory: true),
            credentials: CredentialStore(),
            defaults: defaults
        )

        engine.setClientID("  anilist-id  ", for: .aniList)
        engine.setClientID("mal-id", for: .myAnimeList)

        #expect(engine.configuredClientID(for: .aniList) == "anilist-id")
        #expect(engine.configuredClientID(for: .myAnimeList) == "mal-id")
    }
}
