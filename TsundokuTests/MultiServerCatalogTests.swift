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

struct StaggeredChipLayoutTests {
    @Test func chipsPackIntoRowsWithinTheWidthAtTheirFullSize() {
        let sizes = [80, 60, 100, 50, 120].map { CGSize(width: $0, height: 30) }
        let rows = StaggeredChipLayout.rows(for: sizes, maxWidth: 200, spacing: 8)
        #expect(rows.map(\.indices) == [[0, 2], [1, 4], [3]])
        #expect(rows.map(\.width) == [188, 188, 50])
    }

    @Test func aChipWiderThanTheRowTakesItsOwnRow() {
        let sizes = [CGSize(width: 50, height: 30), CGSize(width: 400, height: 30), CGSize(width: 40, height: 30)]
        let rows = StaggeredChipLayout.rows(for: sizes, maxWidth: 200, spacing: 8)
        #expect(rows.map(\.indices) == [[0, 2], [1]])
        #expect(rows.map(\.width) == [98, 200])
    }

    @Test func chipsThatFitStayInOneRowInOrder() {
        let sizes = [40, 50, 60].map { CGSize(width: $0, height: 30) }
        let rows = StaggeredChipLayout.rows(for: sizes, maxWidth: 200, spacing: 8)
        #expect(rows.map(\.indices) == [[0, 1, 2]])
        #expect(rows.map(\.width) == [166])
    }

    /// Ram's libraries on an iPhone 17 Pro: in order they need four rows,
    /// packed they fit in three.
    @Test func chipsMoveBetweenRowsToUseFewerRows() {
        let widths: [CGFloat] = [111, 84, 115, 123, 87, 138, 131, 149, 157]
        let sizes = widths.map { CGSize(width: $0, height: 31) }
        let rows = StaggeredChipLayout.rows(for: sizes, maxWidth: 408, spacing: 8)
        #expect(rows.count == 3)
        #expect(rows[0].indices.first == 0)
        #expect(rows.flatMap(\.indices).sorted() == Array(widths.indices))
        #expect(rows.allSatisfy { $0.width <= 408 })
        #expect(rows.allSatisfy { $0.indices == $0.indices.sorted() })
        #expect(zip(rows.dropFirst(), rows.dropFirst(2)).allSatisfy { $0.width >= $1.width })
    }

    @Test func degenerateWidthsDoNotCrash() {
        let sizes = [80, 60, 100].map { CGSize(width: $0, height: 30) }
        for width: CGFloat in [0, -8, -20, 1, .infinity] {
            let rows = StaggeredChipLayout.rows(for: sizes, maxWidth: width, spacing: 8)
            #expect(rows.flatMap(\.indices).sorted() == [0, 1, 2])
        }
    }

    @Test func manyChipsStillPackWithinTheWidth() {
        let widths = (0..<40).map { CGFloat(60 + ($0 * 37) % 110) }
        let rows = StaggeredChipLayout.rows(for: widths.map { CGSize(width: $0, height: 30) }, maxWidth: 360, spacing: 8)
        #expect(rows.flatMap(\.indices).sorted() == Array(widths.indices))
        #expect(rows.allSatisfy { $0.width <= 360 })
        let totalWidth: CGFloat = widths.reduce(0, +) + 8 * 40
        let lowerBound = Int((totalWidth / 368).rounded(.up))
        #expect(rows.count <= lowerBound + 1)
    }
}
