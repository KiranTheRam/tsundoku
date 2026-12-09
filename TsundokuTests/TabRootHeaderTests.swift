import CoreGraphics
import Foundation
import Testing
@testable import Tsundoku

struct PullToRefreshPolicyTests {
    @Test func measuresPullBeyondTheRestingPosition() {
        #expect(PullToRefreshPolicy.pullDistance(contentOffsetY: -62, topInset: 62) == 0)
        #expect(PullToRefreshPolicy.pullDistance(contentOffsetY: -162, topInset: 62) == 100)
        #expect(PullToRefreshPolicy.pullDistance(contentOffsetY: 300, topInset: 62) == 0)
    }

    @Test func refreshesOnlyPastTheThreshold() {
        #expect(!PullToRefreshPolicy.isPastThreshold(PullToRefreshPolicy.threshold - 1))
        #expect(PullToRefreshPolicy.isPastThreshold(PullToRefreshPolicy.threshold))
    }

    @Test func spinnerFadesInWithThePull() {
        #expect(PullToRefreshPolicy.progress(0) == 0)
        #expect(PullToRefreshPolicy.progress(PullToRefreshPolicy.threshold / 2) == 0.5)
        #expect(PullToRefreshPolicy.progress(PullToRefreshPolicy.threshold * 3) == 1)
    }
}


struct CatalogSessionFilterPolicyTests {
    private let server = ServerID()
    private var library: CatalogLibraryFilter { .library(CatalogLibraryID(serverID: server, remoteID: "7")) }

    private func configuration(_ initial: CatalogLibraryFilter, servers: [ServerID]? = nil) -> CatalogLibraryConfiguration {
        CatalogLibraryConfiguration(serverIDs: Set((servers ?? [server]).map(\.description)), initialFilter: initial)
    }

    @Test func launchOpensOnTheDefault() {
        #expect(CatalogSessionFilterPolicy.filter(remembered: nil, previous: nil, configuration: configuration(.all)) == .all)
    }

    @Test func returningKeepsThisSessionsChoice() {
        #expect(CatalogSessionFilterPolicy.filter(remembered: library, previous: nil, configuration: configuration(.all)) == library)
        let same = configuration(.all)
        #expect(CatalogSessionFilterPolicy.filter(remembered: library, previous: same, configuration: same) == library)
    }

    @Test func aChangedDefaultReplacesTheChoice() {
        let changed = configuration(.server(server))
        #expect(CatalogSessionFilterPolicy.filter(
            remembered: library, previous: configuration(.all), configuration: changed
        ) == .server(server))
    }

    @Test func aChoiceOnAHiddenServerFallsBackToTheDefault() {
        let other = ServerID()
        #expect(CatalogSessionFilterPolicy.filter(
            remembered: library, previous: nil, configuration: configuration(.all, servers: [other])
        ) == .all)
    }
}


struct TabRootCompactTitlePolicyTests {
    @Test func smallTitleAppearsOnceTheLargeTitleScrollsAway() {
        let threshold = TabRootHeaderMetrics.compactTitleThreshold
        #expect(!TabRootCompactTitlePolicy.showsCompactTitle(contentOffsetY: -62, topInset: 62))
        #expect(!TabRootCompactTitlePolicy.showsCompactTitle(contentOffsetY: threshold - 62, topInset: 62))
        #expect(TabRootCompactTitlePolicy.showsCompactTitle(contentOffsetY: threshold - 61, topInset: 62))
    }
}


struct LibraryFilterMenuOptionsTests {
    private let kavita = Self.profile("Kavita")
    private let mirror = Self.profile("Mirror")

    private static func profile(_ name: String) -> ServerProfile {
        ServerProfile(id: ServerID(), name: name, baseURL: URL(string: "https://example.com")!,
                      userID: "1", username: "reader", isActive: false)
    }

    private func library(_ server: ServerProfile, _ id: String, _ name: String) -> CatalogLibrary {
        CatalogLibrary(library: Library(id: id, name: name, unavailable: false), profile: server, showServerNames: true)
    }

    @Test func allServersListsEveryServersLibrariesBySection() {
        let options = LibraryFilterMenuOptions(
            profiles: [kavita, mirror],
            libraries: [library(kavita, "1", "Manga"), library(mirror, "2", "Comics")],
            selection: .all
        )
        #expect(options.selectedServer == nil)
        #expect(options.serverTitle == "All Servers")
        #expect(options.libraryTitle == "All Libraries")
        #expect(options.librarySections.map(\.title) == ["Kavita", "Mirror"])
        #expect(options.allLibrariesFilter == .all)
    }

    @Test func aServerListsOnlyItsLibraries() {
        let manga = library(kavita, "1", "Manga")
        let options = LibraryFilterMenuOptions(
            profiles: [kavita, mirror],
            libraries: [manga, library(mirror, "2", "Comics")],
            selection: .library(manga.id)
        )
        #expect(options.selectedServer == kavita.id)
        #expect(options.serverTitle == "Kavita")
        #expect(options.libraryTitle == "Manga")
        #expect(options.librarySections.map(\.title) == ["Kavita"])
        #expect(options.allLibrariesFilter == .server(kavita.id))
    }

    @Test func oneServerAlwaysShowsItsLibraries() {
        let options = LibraryFilterMenuOptions(
            profiles: [kavita],
            libraries: [library(kavita, "1", "Manga")],
            selection: .all
        )
        #expect(options.selectedServer == kavita.id)
        #expect(options.librarySections.count == 1)
        #expect(options.allLibrariesFilter == .all)
    }
}

struct SeriesGridSizeTests {
    @Test func iPhoneRowsHoldThreeTwoAndOneCovers() {
        // An iPhone 17 Pro's grid: 402 points less 32 of padding and 18 for
        // the alphabet index.
        let width: CGFloat = 352
        #expect(SeriesGridSize.small.columnCount(width: width) == 3)
        #expect(SeriesGridSize.medium.columnCount(width: width) == 2)
        #expect(SeriesGridSize.large.columnCount(width: width) == 1)
    }

    @Test func largerSizesNeverFitMoreCovers() {
        for width in stride(from: CGFloat(300), through: 1300, by: 50) {
            let counts = SeriesGridSize.allCases.map { $0.columnCount(width: width) }
            #expect(counts == counts.sorted(by: >))
        }
    }

    @Test func mediumKeepsTheOriginalLayout() {
        #expect(SeriesGridSize.medium.minimumWidth == 132)
        #expect(SeriesGridSize.medium.maximumWidth == 184)
    }
}
