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
        #expect(!PullToRefreshPolicy.isPastThreshold(80))
        #expect(!PullToRefreshPolicy.isPastThreshold(110))
        #expect(PullToRefreshPolicy.isPastThreshold(120))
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
    private let gotham = Self.profile("Gotham")
    private let ram = Self.profile("Ram")

    private static func profile(_ name: String) -> ServerProfile {
        ServerProfile(id: ServerID(), name: name, baseURL: URL(string: "https://example.com")!,
                      userID: "1", username: "reader", isActive: false)
    }

    private func library(_ server: ServerProfile, _ id: String, _ name: String, several: Bool = true) -> CatalogLibrary {
        CatalogLibrary(library: Library(id: id, name: name, unavailable: false), profile: server, showServerNames: several)
    }

    @Test func severalServersListEachServersLibrariesInASection() {
        let options = LibraryFilterMenuOptions(
            profiles: [gotham, ram],
            libraries: [library(gotham, "1", "Manga"), library(ram, "2", "Comics"), library(ram, "3", "Manga")],
            selection: .all
        )
        #expect(options.showsServerNames)
        #expect(options.isAllLibrariesSelected)
        #expect(options.title == "All Libraries")
        #expect(options.sections.map(\.title) == ["Gotham", "Ram"])
        #expect(options.sections.map { $0.libraries.map(\.title) } == [["Manga"], ["Comics", "Manga"]])
    }

    @Test func aLibraryOnOneOfSeveralServersNamesItsServer() {
        let manga = library(ram, "3", "Manga")
        let options = LibraryFilterMenuOptions(profiles: [gotham, ram], libraries: [manga], selection: .library(manga.id))
        #expect(options.title == "Manga · Ram")
        #expect(!options.isAllLibrariesSelected)
        #expect(LibraryFilterMenuOptions(profiles: [gotham, ram], libraries: [], selection: .server(ram.id)).title == "All on Ram")
    }

    @Test func oneServerHasNoServerNames() {
        let manga = library(gotham, "1", "Manga", several: false)
        let options = LibraryFilterMenuOptions(profiles: [gotham], libraries: [manga], selection: .server(gotham.id))
        #expect(!options.showsServerNames)
        #expect(options.isAllLibrariesSelected)
        #expect(options.title == "All Libraries")
        #expect(LibraryFilterMenuOptions(profiles: [gotham], libraries: [manga], selection: .library(manga.id)).title == "Manga")
    }
}

struct SeriesGridColumnsTests {
    @Test func iPhoneAllowsUpToThreeAndIPadUpToSix() {
        #expect(SeriesGridColumns.maximum(isPad: false) == 3)
        #expect(SeriesGridColumns.maximum(isPad: true) == 6)
    }

    @Test func storedCountsAreClampedToTheDevice() {
        #expect(SeriesGridColumns.count(stored: 6, isPad: false) == 3)
        #expect(SeriesGridColumns.count(stored: 6, isPad: true) == 6)
        #expect(SeriesGridColumns.count(stored: 0, isPad: true) == 1)
    }

    @Test func defaultsMatchTheOriginalGrid() {
        #expect(SeriesGridColumns.defaultCount(isPad: false) == 2)
        #expect(SeriesGridColumns.defaultCount(isPad: true) == 4)
    }
}
