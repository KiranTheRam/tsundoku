import CoreGraphics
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

struct LibrarySelectorChipIDTests {
    @Test func collapsedRowScrollsToTheSelectedBubble() {
        let server = ServerID()
        let library = CatalogLibraryID(serverID: server, remoteID: "3")
        #expect(LibrarySelectorChipID(.library(library), isMultiServer: true) == .library(library))
        #expect(LibrarySelectorChipID(.library(library), isMultiServer: false) == .library(library))
        #expect(LibrarySelectorChipID(.server(server), isMultiServer: true) == .server(server))
        #expect(LibrarySelectorChipID(.all, isMultiServer: true) == .all)
    }

    @Test func singleServerUsesAllLibrariesForTheWholeServer() {
        #expect(LibrarySelectorChipID(.server(ServerID()), isMultiServer: false) == .all)
    }

    @Test func serverMenuJumpsToEachServersFirstBubble() {
        let server = ServerID()
        #expect(LibrarySelectorPage.all.firstChip == .all)
        #expect(LibrarySelectorPage.server(server).firstChip == .server(server))
        #expect(LibrarySelectorPage.server(server).serverID == server)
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

struct LibrarySelectorPageTests {
    @Test func everyServerHasNoPageOfItsOwn() {
        let server = ServerID()
        #expect(LibrarySelectorPage.page(for: .all, servers: [server]) == nil)
        #expect(LibrarySelectorPage.page(for: .server(server), servers: [server]) == .server(server))
        let library = CatalogLibraryID(serverID: server, remoteID: "1")
        #expect(LibrarySelectorPage.page(for: .library(library), servers: [server]) == .server(server))
        #expect(LibrarySelectorPage.page(for: .server(server), servers: []) == nil)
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

struct LibrarySelectorOpeningTests {
    @Test func reopensWhereItWasLeftThisSession() {
        let first = ServerID(), second = ServerID()
        let pages: [LibrarySelectorPage] = [.server(first), .server(second)]
        #expect(LibrarySelectorPage.opening(remembered: second, selection: .server(first), pages: pages) == .server(second))
        #expect(LibrarySelectorPage.opening(remembered: nil, selection: .server(second), pages: pages) == .server(second))
        #expect(LibrarySelectorPage.opening(remembered: ServerID(), selection: nil, pages: pages) == .server(first))
    }

    @Test func bubblesBelongToTheirServer() {
        let server = ServerID()
        #expect(LibrarySelectorChipID.server(server).serverID == server)
        #expect(LibrarySelectorChipID.library(CatalogLibraryID(serverID: server, remoteID: "2")).serverID == server)
        #expect(LibrarySelectorChipID.all.serverID == nil)
    }
}
