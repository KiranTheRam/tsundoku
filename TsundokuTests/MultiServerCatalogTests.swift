import Foundation
import SwiftData
import Testing
@testable import Tsundoku

struct MultiServerCatalogTests {
    @MainActor
    @Test func existingActiveServerRemainsSelectedAndTheDeviceRemembersAdditionalServers() throws {
        let container = try AppModelContainer.make(inMemory: true)
        let home = profile(named: "Home", active: true)
        let travel = profile(named: "Travel")
        for profile in [home, travel] { container.mainContext.insert(ServerProfileRecord(profile: profile)) }
        try container.mainContext.save()

        let suite = "MultiServerCatalogTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let app = AppState(modelContainer: container, defaults: defaults)
        #expect(app.catalogProfiles.map(\.id) == [home.id])
        app.setCatalogServer(travel.id, included: true)
        #expect(app.catalogProfiles.map(\.id) == [home.id, travel.id])

        let restored = AppState(modelContainer: container, defaults: defaults)
        #expect(restored.catalogProfiles.map(\.id) == [home.id, travel.id])
        restored.setCatalogServer(home.id, included: false)
        restored.setCatalogServer(travel.id, included: false)
        #expect(restored.catalogProfiles.map(\.id) == [travel.id])
    }

    @MainActor
    @Test func libraryChipsScopeDuplicateRemoteIDsToTheOwningServer() throws {
        let container = try AppModelContainer.make(inMemory: true)
        let home = profile(named: "Home", active: true)
        let travel = profile(named: "Travel")
        for profile in [home, travel] { container.mainContext.insert(ServerProfileRecord(profile: profile)) }
        try container.mainContext.save()

        let suite = "MultiServerCatalogTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = AppState(modelContainer: container, defaults: defaults)
        let library = Library(id: "1", name: "Manga", unavailable: false)
        for profile in [home, travel] { app.cacheLibraries([library], for: profile.id) }

        app.setCatalogServer(travel.id, included: true)
        let choices = app.catalogLibraries
        #expect(choices.map(\.name) == ["Manga · Home", "Manga · Travel"])
        #expect(choices.map(\.id.remoteID) == ["1", "1"])
        #expect(Set(choices.map(\.id)).count == 2)
    }

    @Test func serverBatchRetainsSuccessfulResultsWhenOneServerFails() async throws {
        let home = profile(named: "Home", active: true)
        let travel = profile(named: "Travel")
        let clients = [home, travel].map {
            ServerClient(kavita: KavitaClient(profile: $0, authKey: "fixture", deviceID: "test"), profile: $0)
        }
        let result = await ServerCatalog.fetch(clients) { client in
            guard client.profile.id == travel.id else { throw URLError(.notConnectedToInternet) }
            return client.profile.name
        }
        #expect(result.map(\.serverID) == [home.id, travel.id])
        #expect(result.compactMap { try? $0.result.get() } == ["Travel"])
    }

    private func profile(named name: String, active: Bool = false) -> ServerProfile {
        ServerProfile(id: ServerID(), name: name, baseURL: URL(string: "https://example.com")!,
                      userID: "1", username: "reader", isActive: active)
    }
}
