import Foundation
import Testing
@testable import Tsundoku

struct PinnedSeriesTests {
    @MainActor
    @Test func pinsPersistInOrderAndCanBeRemoved() throws {
        let suiteName = "PinnedSeriesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try AppModelContainer.make(inMemory: true)
        let state = AppState(modelContainer: container, defaults: defaults)
        let serverID = ServerID()
        let first = series(id: "1", title: "First", serverID: serverID)
        let second = series(id: "2", title: "Second", serverID: serverID)

        state.setPinned(true, series: first)
        state.setPinned(true, series: second)
        state.setPinned(true, series: first)
        #expect(state.pinnedSeriesKeys == [first.key, second.key])

        let relaunched = AppState(modelContainer: container, defaults: defaults)
        #expect(relaunched.pinnedSeriesKeys == [first.key, second.key])
        #expect(relaunched.isPinned(first))

        relaunched.setPinned(false, series: first)
        #expect(relaunched.pinnedSeriesKeys == [second.key])
        #expect(!relaunched.isPinned(first))
    }

    private func series(id: String, title: String, serverID: ServerID) -> Series {
        Series(
            key: SeriesKey(serverID: serverID, remoteID: id),
            libraryID: "library",
            title: title,
            summary: "",
            status: "",
            readingDirection: "LEFT_TO_RIGHT",
            genres: [],
            tags: [],
            booksCount: 1,
            booksReadCount: 0,
            booksInProgressCount: 0,
            lastModified: nil
        )
    }
}
