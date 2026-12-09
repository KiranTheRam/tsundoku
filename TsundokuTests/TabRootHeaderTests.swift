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
