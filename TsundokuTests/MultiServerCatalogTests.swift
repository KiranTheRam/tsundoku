import Foundation
import SwiftData
import Testing
@testable import Tsundoku

struct MultiServerCatalogTests {
    @Test func pagesKeepOtherServersAndDropOnlyConfirmedRemovals() async {
        let a = ServerID(), b = ServerID()
        func item(_ server: ServerID, _ name: String) -> Series {
            Series(key: SeriesKey(serverID: server, remoteID: name), libraryID: "1", title: name,
                   summary: "", status: "", readingDirection: "", genres: [], tags: [], booksCount: 1,
                   booksReadCount: 0, booksInProgressCount: 0, lastModified: nil)
        }
        var pages = LibraryPageAccumulator([item(a, "Old"), item(b, "Old")])
        pages.merge([item(a, "The Book")], from: a, finished: false)
        #expect(pages.values.count == 3)
        pages.merge([item(a, "Apple")], from: a, finished: true)
        let snapshot = await LibrarySnapshot.sorted(pages.values)
        #expect(snapshot.items.map(\.title) == ["Apple", "The Book", "Old"])
        #expect(snapshot.index["B"] == item(a, "The Book").id)
        #expect(snapshot.items.last?.key.serverID == b)
        pages.merge([], from: b, finished: true)
        #expect(pages.values.count == 2)
    }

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
    @Test func serverSelectionMigratesAndSyncsAfterProfilesRestore() throws {
        let container = try AppModelContainer.make(inMemory: true)
        let home = profile(named: "Home", active: true)
        let travel = profile(named: "Travel")
        container.mainContext.insert(ServerProfileRecord(profile: home))
        try container.mainContext.save()

        let firstSuite = "CatalogSelectionFirstDevice.\(UUID())"
        let secondSuite = "CatalogSelectionSecondDevice.\(UUID())"
        let firstDefaults = try #require(UserDefaults(suiteName: firstSuite))
        let secondDefaults = try #require(UserDefaults(suiteName: secondSuite))
        defer {
            firstDefaults.removePersistentDomain(forName: firstSuite)
            secondDefaults.removePersistentDomain(forName: secondSuite)
        }
        firstDefaults.set([travel.id.description], forKey: "catalog.selectedServers.v1")
        let first = AppState(modelContainer: container, defaults: firstDefaults)
        let second = AppState(modelContainer: container, defaults: secondDefaults)
        #expect(second.catalogProfiles.map(\.id) == [home.id])

        container.mainContext.insert(ServerProfileRecord(profile: travel))
        try container.mainContext.save()
        first.loadProfiles(activateClient: false)
        second.loadProfiles(activateClient: false)
        #expect(first.catalogProfiles.map(\.id) == [travel.id])
        #expect(second.catalogProfiles.map(\.id) == [travel.id])

        second.setCatalogServer(home.id, included: true)
        first.refreshCatalogSelection()
        #expect(first.catalogProfiles.map(\.id) == [home.id, travel.id])
        first.setCatalogServer(travel.id, included: false)
        second.refreshCatalogSelection()
        #expect(second.catalogProfiles.map(\.id) == [home.id])

        second.setCatalogSelectionSync(false)
        second.setCatalogServer(travel.id, included: true)
        first.refreshCatalogSelection()
        #expect(first.catalogProfiles.map(\.id) == [home.id])
        let relaunched = AppState(modelContainer: container, defaults: secondDefaults)
        #expect(!relaunched.syncsCatalogSelection)
        #expect(relaunched.catalogProfiles.map(\.id) == [home.id, travel.id])
        relaunched.setCatalogSelectionSync(true)
        first.refreshCatalogSelection()
        #expect(first.catalogProfiles.map(\.id) == [home.id, travel.id])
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

    @MainActor
    @Test func openingFiltersUseTheSavedServerAndSeparateLibraryDefaults() throws {
        let container = try AppModelContainer.make(inMemory: true)
        let home = profile(named: "Home", active: true)
        let travel = profile(named: "Travel")
        for profile in [home, travel] { container.mainContext.insert(ServerProfileRecord(profile: profile)) }
        try container.mainContext.save()

        let suite = "MultiServerCatalogTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = AppState(modelContainer: container, defaults: defaults)
        app.setCatalogServer(travel.id, included: true)
        app.setDefaultLibraryID("1", for: travel.id)

        let manga = CatalogLibraryFilter.library(CatalogLibraryID(serverID: travel.id, remoteID: "1"))
        #expect(app.catalogLibraryConfiguration().initialFilter == manga)
        #expect(app.catalogLibraryConfiguration(downloads: true).initialFilter == .server(travel.id))

        app.setDefaultLibraryID("1", for: home.id)
        app.setDefaultDownloadsLibraryID("2", for: travel.id)
        app.setDefaultCatalogServer(travel.id)

        let restored = AppState(modelContainer: container, defaults: defaults)
        #expect(restored.defaultCatalogServerID == travel.id)
        #expect(restored.catalogLibraryConfiguration().initialFilter == manga)
        #expect(restored.catalogLibraryConfiguration(downloads: true).initialFilter ==
                .library(CatalogLibraryID(serverID: travel.id, remoteID: "2")))

        restored.setCatalogServer(travel.id, included: false)
        #expect(restored.catalogLibraryConfiguration().initialFilter ==
                .library(CatalogLibraryID(serverID: home.id, remoteID: "1")))
        restored.setCatalogServer(travel.id, included: true)
        restored.setDefaultCatalogServer(nil)
        #expect(restored.catalogLibraryConfiguration().initialFilter == .all)
        #expect(restored.catalogLibraryConfiguration(downloads: true).initialFilter == .all)
    }

    @Test func openingLibraryStaysSelectedUntilItsServerConfirmsItIsMissing() {
        let home = profile(named: "Home", active: true)
        let travel = profile(named: "Travel")
        let manga = Library(id: "1", name: "Manga", unavailable: false)
        let homeManga = CatalogLibrary(library: manga, profile: home, showServerNames: true)
        let travelManga = CatalogLibrary(library: manga, profile: travel, showServerNames: true)
        let filter = CatalogLibraryFilter.library(travelManga.id)

        #expect(filter.fallback(afterRefreshing: [home.id], libraries: [homeManga]) == nil)
        #expect(filter.fallback(afterRefreshing: [travel.id], libraries: [homeManga, travelManga]) == nil)
        #expect(filter.fallback(afterRefreshing: [travel.id], libraries: [homeManga]) == .server(travel.id))
    }

    private func profile(named name: String, active: Bool = false) -> ServerProfile {
        ServerProfile(id: ServerID(), name: name, baseURL: URL(string: "https://example.com")!,
                      userID: "1", username: "reader", isActive: active)
    }
}

