import Foundation
import Testing
@testable import Tsundoku

struct SeriesSelectionTests {
    private let serverID = ServerID()

    @Test("A range drag scrolls only near the visible edges, faster deeper in")
    func selectionAutoscrollSpeed() {
        let top: CGFloat = 100, bottom: CGFloat = 800
        #expect(SeriesSelectionAutoscroll.speed(fingerY: 450, visibleTop: top, visibleBottom: bottom) == 0)
        #expect(SeriesSelectionAutoscroll.speed(fingerY: top + SeriesSelectionAutoscroll.edgeZone, visibleTop: top, visibleBottom: bottom) == 0)

        let gentleUp = SeriesSelectionAutoscroll.speed(fingerY: 150, visibleTop: top, visibleBottom: bottom)
        let fastUp = SeriesSelectionAutoscroll.speed(fingerY: 105, visibleTop: top, visibleBottom: bottom)
        #expect(gentleUp < 0 && fastUp < gentleUp)
        #expect(SeriesSelectionAutoscroll.speed(fingerY: 20, visibleTop: top, visibleBottom: bottom) == -SeriesSelectionAutoscroll.maximumSpeed)

        let down = SeriesSelectionAutoscroll.speed(fingerY: 790, visibleTop: top, visibleBottom: bottom)
        #expect(down > 0)
        #expect(SeriesSelectionAutoscroll.speed(fingerY: 900, visibleTop: top, visibleBottom: bottom) == SeriesSelectionAutoscroll.maximumSpeed)

        // A list too short for two edge zones never scrolls by itself.
        #expect(SeriesSelectionAutoscroll.speed(fingerY: 101, visibleTop: top, visibleBottom: 200) == 0)
    }

    @Test("Only real multi-book counts show an unread badge")
    func unreadBadgeNeedsARealCount() {
        func series(books: Int, read: Int) -> Series {
            Series(key: SeriesKey(serverID: serverID, remoteID: "s"), libraryID: "1", title: "S", summary: "",
                   status: "", readingDirection: "", genres: [], tags: [], booksCount: books,
                   booksReadCount: read, booksInProgressCount: 0, lastModified: nil)
        }
        // Kavita series lists record every series as one book.
        #expect(!series(books: 1, read: 0).showsUnreadBadge)
        #expect(series(books: 27, read: 0).showsUnreadBadge)
        #expect(series(books: 27, read: 0).unreadCount == 27)
        #expect(!series(books: 27, read: 27).showsUnreadBadge)
    }

    @Test("Unfinished downloads describe their progress beneath the book")
    func inlineDownloadProgress() {
        #expect(BookDownloadProgress(state: .downloading, completedPages: 34, pageCount: 120).label == "Downloading · 34 of 120")
        #expect(BookDownloadProgress(state: .queued, completedPages: 0, pageCount: 120).label == "Waiting to download")
        #expect(BookDownloadProgress(state: .paused, completedPages: 60, pageCount: 120).fraction == 0.5)
        #expect(BookDownloadProgress(state: .failed, completedPages: 3, pageCount: 120).label == "Download failed")
        #expect(BookDownloadProgress(state: .downloading, completedPages: 0, pageCount: 0).fraction == 0)
    }

    @Test("Mark previous as read targets earlier incomplete books in reading order")
    func previousUnreadBooksFollowReadingOrder() {
        let books = [
            book("3", sort: 3),
            book("1", sort: 1, completed: true),
            book("2", sort: 2, page: 5),
            book("10", sort: 10),
            book("4", sort: 4)
        ]
        let target = books.first { $0.key.remoteID == "4" }!

        let previous = SeriesBookOrdering.unreadBooks(before: target, in: books)

        #expect(previous.map(\.key.remoteID) == ["2", "3"])
        #expect(SeriesBookOrdering.unreadBooks(before: books[1], in: books).isEmpty)
    }

    @Test("Mixed Kavita entries can be separated without changing their order")
    func mixedBookKinds() {
        let chapter = book("1", sort: 1)
        let volume = book("2", sort: 2, unit: .volume)
        #expect(!SeriesBookKind.isMixed([]))
        #expect(!SeriesBookKind.isMixed([volume]))
        #expect(!SeriesBookKind.isMixed([chapter]))
        #expect(SeriesBookKind.isMixed([chapter, volume]))
        #expect([chapter, volume].filter(SeriesBookKind.volume.includes).map(\.id) == [volume.id])
        #expect([chapter, volume].filter(SeriesBookKind.chapter.includes).map(\.id) == [chapter.id])
    }

    @Test("A catalog refresh excludes newly hidden books from bulk selection")
    func catalogRefreshHidesSelectedChapter() {
        let chapter = book("1", sort: 1)
        let cachedBooks = [chapter]
        let selectedIDs = Set(cachedBooks.map(\.id))
        #expect(!SeriesBookKind.isMixed(cachedBooks))
        #expect(SeriesSelectionPolicy.selectedBooks(in: cachedBooks, matching: selectedIDs) == [chapter])

        let volume = book("2", sort: 1, unit: .volume)
        let refreshedBooks = cachedBooks + [volume]
        #expect(SeriesBookKind.isMixed(refreshedBooks))
        let visibleVolumes = refreshedBooks.filter(SeriesBookKind.volume.includes)

        #expect(SeriesSelectionPolicy.selectedBooks(in: visibleVolumes, matching: selectedIDs).isEmpty)
        #expect(SeriesSelectionPolicy.selectedBooks(in: visibleVolumes, matching: selectedIDs.union([volume.id])) == [volume])
    }

    @Test("Selection titles and bulk toasts count books")
    func selectionCopy() {
        #expect(SeriesSelectionPolicy.title(selectedCount: 0) == "Select Books")
        #expect(SeriesSelectionPolicy.title(selectedCount: 1) == "1 Selected")
        #expect(SeriesSelectionPolicy.title(selectedCount: 12) == "12 Selected")
        #expect(ProgressSyncNotice.bulkSubject(bookCount: 1) == "1 book")
        #expect(ProgressSyncNotice.bulkSubject(bookCount: 3) == "3 books")
    }

    @Test func selectUnreadIncludesInProgressBooksInTheVisibleScope() {
        let complete = book("1", sort: 1, completed: true)
        let inProgress = book("2", sort: 2, page: 4)
        let unread = book("3", sort: 3)
        #expect(SeriesSelectionPolicy.unreadIDs(in: [complete, inProgress, unread]) == [inProgress.id, unread.id])
        #expect(SeriesSelectionPolicy.unreadIDs(in: [complete]).isEmpty)
    }

    @Test func draggingSelectsARangeAndReversingRestoresItsPreviousSelections() {
        let select = SeriesSelectionDrag(anchor: "c", order: ["e", "d", "c", "b", "a"], initialSelection: ["a"])
        #expect(select.selection(through: "e") == ["a", "c", "d", "e"])
        #expect(select.selection(through: "d") == ["a", "c", "d"])
        #expect(select.selection(through: "b") == ["a", "b", "c"])

        let deselect = SeriesSelectionDrag(anchor: "b", order: ["a", "b", "c", "d"], initialSelection: ["a", "b", "c", "d"])
        #expect(deselect.selection(through: "d") == ["a"])
        #expect(deselect.selection(through: "c") == ["a", "d"])
    }

    @Test("Confirmed Want to Read changes update the cached list without duplicates")
    func wantToReadCacheUpdates() {
        #expect(WantToReadPolicy.updatedIDs(["1", "2"], seriesID: "3", included: true) == ["3", "1", "2"])
        #expect(WantToReadPolicy.updatedIDs(["1", "2"], seriesID: "2", included: true) == ["2", "1"])
        #expect(WantToReadPolicy.updatedIDs(["1", "2"], seriesID: "1", included: false) == ["2"])
        #expect(WantToReadPolicy.updatedIDs([], seriesID: "1", included: false) == [])
    }

    @MainActor
    @Test("Want to Read IDs are cached per server")
    func wantToReadCacheIsServerScoped() throws {
        let suiteName = "SeriesSelectionTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let appState = AppState(
            modelContainer: try AppModelContainer.make(inMemory: true),
            defaults: defaults
        )
        let other = ServerID()

        appState.cacheWantToReadSeriesIDs(["286", "12"], for: serverID)

        #expect(appState.cachedWantToReadSeriesIDs(for: serverID) == ["286", "12"])
        #expect(appState.cachedWantToReadSeriesIDs(for: other).isEmpty)
    }

    private func book(_ id: String, sort: Double, page: Int? = nil, completed: Bool = false, unit: TrackerProgressUnit = .chapter) -> Book {
        Book(
            key: BookKey(serverID: serverID, remoteID: id),
            seriesKey: SeriesKey(serverID: serverID, remoteID: "series"),
            title: "Volume \(id)",
            number: id,
            numberSort: sort,
            sizeBytes: 0,
            fileHash: id,
            mediaType: "application/zip",
            pageCount: 20,
            readPage: page,
            completed: completed,
            readProgressModifiedAt: nil,
            lastModified: nil,
            contentKind: .images,
            trackerProgressUnit: unit
        )
    }
}
