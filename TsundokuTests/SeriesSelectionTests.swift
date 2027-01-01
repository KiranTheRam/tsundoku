import Foundation
import SwiftData
import Testing
@testable import Tsundoku

struct SeriesSelectionTests {
    private let serverID = ServerID()

    @MainActor @Test func cachedResumeReadsOnlyPreferredUnlessComplete() async throws {
        let container = try AppModelContainer.make(inMemory: true)
        let first = book("1", sort: 1, page: 3)
        let second = book("2", sort: 2, completed: true)
        let series = first.seriesKey
        for value in [first, second] { container.mainContext.insert(CachedBookRecord(book: value)) }
        try container.mainContext.save()
        let exact = await HomeCatalogCache.books(for: [series], preferred: [series: "1"], container: container)
        #expect(exact.map(\.key) == [first.key])
        let fallback = await HomeCatalogCache.books(for: [series], preferred: [series: "2"], container: container)
        #expect(Set(fallback.map(\.key)) == [first.key, second.key])
    }

    @MainActor @Test func resumeRequiresMatchingCompletePackage() throws {
        let container = try AppModelContainer.make(inMemory: true)
        let context = container.mainContext
        let value = book("1", sort: 1)
        let record = DownloadRecord(book: value, seriesTitle: "Fixture")
        context.insert(record)
        #expect(DownloadReaderLauncher.completed(value.key, in: value.seriesKey, context: context) == nil)
        record.state = .complete
        #expect(DownloadReaderLauncher.completed(value.key, in: value.seriesKey, context: context) === record)
        let other = SeriesKey(serverID: serverID, remoteID: "other")
        #expect(DownloadReaderLauncher.completed(value.key, in: other, context: context) == nil)
    }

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

    @Test("Rows decide Mark previous as read from the earliest unread book, as a full scan would")
    func earlierUnreadCheckMatchesFullScan() {
        let lists: [[Book]] = [
            [
                book("3", sort: 3),
                book("1", sort: 1, completed: true),
                book("2", sort: 2, page: 5),
                book("10", sort: 10),
                book("4", sort: 4)
            ],
            // Equal sort numbers fall back to the number, title and ID.
            [book("7", sort: 5), book("6", sort: 5, completed: true), book("5", sort: 5), book("8", sort: 6)],
            [book("1", sort: 1, completed: true), book("2", sort: 2, completed: true)],
            [book("9", sort: 9)],
            []
        ]
        for books in lists {
            let first = SeriesBookOrdering.firstUnread(in: books)
            for target in books {
                #expect(
                    SeriesBookOrdering.hasUnreadBooks(before: target, firstUnread: first)
                        == !SeriesBookOrdering.unreadBooks(before: target, in: books).isEmpty,
                    "book \(target.key.remoteID)"
                )
            }
        }
        #expect(SeriesBookOrdering.firstUnread(in: lists[0])?.key.remoteID == "2")
    }

    @Test func automaticResumeRequiresAnExplicitBookOrProgress() {
        let unread = book("1", sort: 1)
        let finished = book("2", sort: 2, completed: true)
        let active = book("3", sort: 3, page: 4)
        #expect(SeriesBookOrdering.automaticResumeTarget(in: [unread], preferredBookID: nil) == nil)
        #expect(SeriesBookOrdering.automaticResumeTarget(in: [finished, unread], preferredBookID: "missing") == nil)
        #expect(SeriesBookOrdering.automaticResumeTarget(in: [unread, active], preferredBookID: nil) == active)
        #expect(SeriesBookOrdering.automaticResumeTarget(in: [unread, active], preferredBookID: "1") == unread)
    }

    @Test func mixedSeriesFollowsReadingHistoryThenPicker() {
        let volume = book("v1", sort: 1, unit: .volume)
        let chapter = book("5", sort: 5)
        let next = [volume, chapter]
        #expect(SeriesBookOrdering.readingTarget(in: next, selectedKind: .chapter) == chapter)
        #expect(SeriesBookOrdering.readingTarget(in: next, selectedKind: .volume) == volume)
        let previous = book("4", sort: 4, completed: true)
        #expect(SeriesBookOrdering.readingTarget(in: next + [previous], selectedKind: .volume) == chapter)
        #expect(SeriesBookOrdering.readingTarget(in: [previous, volume], selectedKind: .volume) == nil)
        let recent = book("v0", sort: 0, completed: true, unit: .volume, date: Date(timeIntervalSince1970: 100))
        #expect(SeriesBookOrdering.readingTarget(in: [recent, previous] + next, selectedKind: .chapter) == volume)
        let active = book("6", sort: 6, page: 2)
        #expect(SeriesBookOrdering.readingTarget(in: next + [recent, active], selectedKind: .volume) == active)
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

    private func book(_ id: String, sort: Double, page: Int? = nil, completed: Bool = false, unit: TrackerProgressUnit = .chapter, date: Date? = nil) -> Book {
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
            readProgressModifiedAt: date,
            lastModified: nil,
            contentKind: .images,
            trackerProgressUnit: unit
        )
    }
}

struct ReadingProgressPresentationTests {
    private let serverID = ServerID()

    private func series(
        title: String = "The Hunger Games",
        books: Int = 1,
        read: Int = 0,
        pages: Int? = nil,
        pagesRead: Int? = nil
    ) -> Series {
        Series(key: SeriesKey(serverID: serverID, remoteID: "s"), libraryID: "1", title: title, summary: "",
               status: "", readingDirection: "", genres: [], tags: [], booksCount: books,
               booksReadCount: read, booksInProgressCount: 0, lastModified: nil,
               pageCount: pages, pagesRead: pagesRead)
    }

    private func book(
        _ id: String = "b",
        title: String,
        number: String = "1",
        pageCount: Int = 100,
        page: Int? = nil,
        completed: Bool = false,
        kind: BookContentKind = .images
    ) -> Book {
        Book(key: BookKey(serverID: serverID, remoteID: id), seriesKey: SeriesKey(serverID: serverID, remoteID: "s"),
             title: title, number: number, numberSort: 1, sizeBytes: 0, fileHash: id, mediaType: "",
             pageCount: pageCount, readPage: page, completed: completed, readProgressModifiedAt: nil,
             lastModified: nil, contentKind: kind)
    }

    @Test("Series progress counts pages in partly read books")
    func seriesProgressUsesPages() {
        #expect(series(books: 4, read: 1, pages: 400, pagesRead: 150).readingProgress == 0.375)
        // Book counts are the fallback for series cached before pages were stored.
        #expect(series(books: 4, read: 1).readingProgress == 0.25)
        // An unfinished series never rounds up to complete.
        #expect(series(books: 2, read: 1, pages: 1000, pagesRead: 1000).readingProgress == 0.99)
        #expect(series(books: 2, read: 2, pages: 1000, pagesRead: 1000).readingProgress == 1)
        #expect(series(books: 1, read: 0, pages: 0, pagesRead: 0).readingProgress == 0)
    }

    @Test("Book progress is complete only once the book is read")
    func bookProgress() {
        #expect(book(title: "A", page: nil).readingProgress == 0)
        #expect(book(title: "A", page: 25).readingProgress == 0.25)
        #expect(book(title: "A", pageCount: 1, page: 1).readingProgress == 0.99)
        #expect(book(title: "A", page: 100, completed: true).readingProgress == 1)
    }

    @Test("Cover percentages never read 0% or 100% while reading")
    func percentLabels() {
        #expect(ReadingProgressPolicy.percentLabel(0.001) == "1%")
        #expect(ReadingProgressPolicy.percentLabel(0.424) == "42%")
        #expect(ReadingProgressPolicy.percentLabel(0.999) == "99%")
        #expect(ReadingProgressPolicy.percentLabel(1) == "100%")
    }

    @Test("Older cached series decode without page totals")
    func olderSeriesDecode() throws {
        var payload = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(series(books: 3, read: 1, pages: 30, pagesRead: 10))
        ) as! [String: Any]
        payload.removeValue(forKey: "pageCount")
        payload.removeValue(forKey: "pagesRead")
        let decoded = try JSONDecoder().decode(Series.self, from: JSONSerialization.data(withJSONObject: payload))
        #expect(decoded.pageCount == nil)
        #expect(decoded.readingProgress == 1.0 / 3.0)
    }

    @Test("A refreshed series keeps cached page totals only when the refresh has none")
    func preserveDetailsKeepsPages() {
        let cached = series(books: 3, read: 1, pages: 30, pagesRead: 10)
        #expect(HomeSyncPolicy.preserveDetails(in: series(books: 1), from: cached).pagesRead == 10)
        let fresh = series(books: 1, pages: 30, pagesRead: 20)
        #expect(HomeSyncPolicy.preserveDetails(in: fresh, from: cached).pagesRead == 20)
    }

    @Test("Continue Reading names a novel, but keeps manga under the series")
    func cardTitles() {
        let hungerGames = series()
        let novel = CardTitles.make(series: hungerGames, resumeBook: book(title: "Sunrise on the Reaping", number: "5"))
        #expect(novel == CardTitles(primary: "Sunrise on the Reaping", secondary: "The Hunger Games"))

        let manga = series(title: "One Piece")
        #expect(CardTitles.make(series: manga, resumeBook: book(title: "Volume 3", number: "3"))
            == CardTitles(primary: "One Piece", secondary: "Volume 3"))
        #expect(CardTitles.make(series: manga, resumeBook: book(title: "Ch. 12.5", number: "12.5"))
            == CardTitles(primary: "One Piece", secondary: "Ch. 12.5"))
        #expect(CardTitles.make(series: manga, resumeBook: book(title: "1050", number: "1050"))
            == CardTitles(primary: "One Piece", secondary: "1050"))

        let standalone = series(title: "Pet Sematary")
        #expect(CardTitles.make(series: standalone, resumeBook: book(title: "pet sematary"))
            == CardTitles(primary: "Pet Sematary", secondary: nil))
        #expect(CardTitles.make(series: standalone, resumeBook: nil) == CardTitles(primary: "Pet Sematary", secondary: nil))
    }

    @Test("A Continue Reading card never names a different book than its play button opens")
    func displayedResumeBooks() {
        let resolved = ["a": book("1", title: "One"), "b": book("2", title: "Two")]
        let shown = ContinueReadingBookPolicy.displayedBooks(preferredIDs: ["a": "1", "b": "9"], resolved: resolved)
        #expect(shown["a"]?.key.remoteID == "1")
        #expect(shown["b"] == nil)
        #expect(ContinueReadingBookPolicy.displayedBooks(preferredIDs: [:], resolved: resolved).count == 2)
    }

    @Test("A refreshed series takes finished or reset state from fresh page totals")
    func preserveDetailsFollowsFreshCompletion() {
        let cached = series(books: 3, read: 1, pages: 30, pagesRead: 10)
        // Finished elsewhere: the stale count must not hold the cover at 99%.
        let finished = HomeSyncPolicy.preserveDetails(in: series(books: 1, pages: 30, pagesRead: 30), from: cached)
        #expect(finished.booksReadCount == 3)
        #expect(finished.readingProgress == 1)
        // Marked unread elsewhere.
        let reset = HomeSyncPolicy.preserveDetails(in: series(books: 1, pages: 30, pagesRead: 0), from: cached)
        #expect(reset.booksReadCount == 0)
        // Part read: the cached count stays, but never claims every book.
        #expect(HomeSyncPolicy.preserveDetails(in: series(books: 1, pages: 30, pagesRead: 20), from: cached).booksReadCount == 1)
        let allRead = series(books: 3, read: 3, pages: 30, pagesRead: 30)
        #expect(HomeSyncPolicy.preserveDetails(in: series(books: 1, pages: 30, pagesRead: 20), from: allRead).booksReadCount == 2)
        // No page totals: the cached count stays.
        #expect(HomeSyncPolicy.preserveDetails(in: series(books: 1), from: cached).booksReadCount == 1)
    }

    @Test("A finished book this device last read gives way to the series' next book")
    func finishedPreferredBooks() {
        let key = SeriesKey(serverID: serverID, remoteID: "s")
        let other = SeriesKey(serverID: serverID, remoteID: "t")
        let books = [book("3", title: "Three", completed: true), book("4", title: "Four")]
        #expect(ContinueReadingBookPolicy.finishedPreferredIDs(preferredIDs: [key: "3"], books: books) == [key: "3"])
        #expect(ContinueReadingBookPolicy.finishedPreferredIDs(preferredIDs: [key: "4"], books: books).isEmpty)
        // The same book ID in another series is a different book.
        #expect(ContinueReadingBookPolicy.finishedPreferredIDs(preferredIDs: [other: "3"], books: books).isEmpty)

        let effective = ContinueReadingBookPolicy.effectivePreferredIDs([key: "3", other: "7"], finished: [key: "3"])
        #expect(effective == [other: "7"])
        // A newer preferred book in the same series is no longer the finished one.
        #expect(ContinueReadingBookPolicy.effectivePreferredIDs([key: "4"], finished: [key: "3"]) == [key: "4"])

        // With the preference dropped, the card shows Kavita's continue point.
        let resolved = [key: book("4", title: "Four")]
        #expect(ContinueReadingBookPolicy.displayedBooks(preferredIDs: effective, resolved: resolved)[key]?.key.remoteID == "4")
    }

    @Test("A card shows this device's newer position until the server has it")
    func localProgressOverlay() {
        func activity(_ bookID: String, page: Int, at seconds: TimeInterval) -> HomeBookActivity {
            HomeBookActivity(serverID: serverID.description, seriesID: "s", bookID: bookID, seriesTitle: "", bookTitle: "",
                             page: page, pageCount: 0, readAt: Date(timeIntervalSince1970: seconds))
        }
        let server = Book(key: BookKey(serverID: serverID, remoteID: "b"), seriesKey: SeriesKey(serverID: serverID, remoteID: "s"),
                          title: "B", number: "1", numberSort: 1, sizeBytes: 0, fileHash: "b", mediaType: "",
                          pageCount: 100, readPage: 20, completed: false,
                          readProgressModifiedAt: Date(timeIntervalSince1970: 100), lastModified: nil)
        // The final checkpoint has not reached the server yet.
        #expect(ContinueReadingBookPolicy.withLocalProgress(server, activities: [activity("b", page: 45, at: 200)]).readPage == 45)
        // The server's newer position wins, and other books are ignored.
        #expect(ContinueReadingBookPolicy.withLocalProgress(server, activities: [activity("b", page: 5, at: 50)]).readPage == 20)
        #expect(ContinueReadingBookPolicy.withLocalProgress(server, activities: [activity("c", page: 90, at: 300)]).readPage == 20)
        // A position past the end is clamped to the last page, not complete.
        let clamped = ContinueReadingBookPolicy.withLocalProgress(server, activities: [activity("b", page: 140, at: 300)])
        #expect(clamped.readPage == 100)
        #expect(clamped.readingProgress == 0.99)
    }

    @Test("A single book's paused or failed download can restart from its page")
    func singleBookDownloadRetry() {
        #expect(SingleBookPresentation.downloadRetryTitle(for: .failed) == "Retry Download")
        #expect(SingleBookPresentation.downloadRetryTitle(for: .paused) == "Resume Download")
        #expect(SingleBookPresentation.downloadRetryTitle(for: .queued) == nil)
        #expect(SingleBookPresentation.downloadRetryTitle(for: .downloading) == nil)
        #expect(SingleBookPresentation.downloadRetryTitle(for: .complete) == nil)
    }

    @Test("Home refetches only series that are new, changed, stale or just read")
    func resumeBookRefresh() {
        let now = Date(timeIntervalSince1970: 10_000)
        let a = SeriesKey(serverID: serverID, remoteID: "a")
        let b = SeriesKey(serverID: serverID, remoteID: "b")
        let c = SeriesKey(serverID: serverID, remoteID: "c")
        let d = SeriesKey(serverID: serverID, remoteID: "d")
        let e = SeriesKey(serverID: serverID, remoteID: "e")
        let recent = now.addingTimeInterval(-60)
        let resolutions: [SeriesKey: ContinueReadingResolution] = [
            a: .init(preferredID: "1", resolvedAt: recent),
            b: .init(preferredID: "1", resolvedAt: recent),
            c: .init(preferredID: nil, resolvedAt: now.addingTimeInterval(-ContinueReadingRefreshPolicy.refreshInterval)),
            d: .init(preferredID: nil, resolvedAt: recent)
        ]
        let needed = ContinueReadingRefreshPolicy.seriesNeedingFetch(
            rail: [a, b, c, d, e],
            preferredIDs: [a: "1", b: "2"],
            resolutions: resolutions,
            lastActivity: [a: recent.addingTimeInterval(-1), d: recent.addingTimeInterval(1)],
            now: now
        )
        // a is fresh; b's preferred book changed; c is stale; d was read since; e is new.
        #expect(needed == [b, c, d, e])
        #expect(ContinueReadingRefreshPolicy.seriesNeedingFetch(
            rail: [a], preferredIDs: [a: "1"], resolutions: resolutions,
            serverDates: [a: recent.addingTimeInterval(-10)], lastActivity: [:], now: now
        ) == [a])
        #expect(ContinueReadingRefreshPolicy.seriesNeedingFetch(
            rail: [a], preferredIDs: [a: "1"], resolutions: resolutions,
            refreshRevision: 1, lastActivity: [:], now: now
        ) == [a])
    }

    @Test("Last activity is grouped by series on enabled servers")
    func lastActivityBySeries() {
        func activity(_ server: String, _ series: String, _ seconds: TimeInterval) -> HomeBookActivity {
            HomeBookActivity(serverID: server, seriesID: series, bookID: "b", seriesTitle: "", bookTitle: "",
                             page: 1, pageCount: 0, readAt: Date(timeIntervalSince1970: seconds))
        }
        let result = ContinueReadingRefreshPolicy.lastActivity([
            activity(serverID.description, "s", 10),
            activity(serverID.description, "s", 30),
            activity(ServerID().description, "s", 50)
        ], profiles: [serverID])
        #expect(result == [SeriesKey(serverID: serverID, remoteID: "s"): Date(timeIntervalSince1970: 30)])
    }

    @Test("Cached resume books prefer this device's last book, else the latest unfinished one")
    func cachedResumeBooks() {
        let cached = [
            book("1", title: "One", completed: true),
            book("2", title: "Two", page: 40),
            book("3", title: "Three")
        ]
        let series = SeriesKey(serverID: serverID, remoteID: "s")
        #expect(ContinueReadingBookPolicy.cachedBooks(for: [series], preferredIDs: [series: "3"], from: cached)[series]?.key.remoteID == "3")
        #expect(ContinueReadingBookPolicy.cachedBooks(for: [series], preferredIDs: [:], from: cached)[series]?.key.remoteID == "2")
        // A preferred book that is not cached waits for the server.
        #expect(ContinueReadingBookPolicy.cachedBooks(for: [series], preferredIDs: [series: "9"], from: cached)[series] == nil)
        // The same series ID on another server is a different series.
        let other = SeriesKey(serverID: ServerID(), remoteID: "s")
        #expect(ContinueReadingBookPolicy.cachedBooks(for: [other], preferredIDs: [:], from: cached)[other] == nil)
    }

    @Test("A series of one book is shown as that book")
    func singleBookPresentation() {
        let only = book(title: "Pet Sematary", pageCount: 77, page: 30, kind: .epub)
        #expect(SingleBookPresentation.book(in: [only], isMixed: false) == only)
        #expect(SingleBookPresentation.book(in: [only], isMixed: true) == nil)
        #expect(SingleBookPresentation.book(in: [only, book("2", title: "Two")], isMixed: false) == nil)
        #expect(SingleBookPresentation.book(in: [], isMixed: false) == nil)

        #expect(SingleBookPresentation.progressText(for: only) == "Section 30 of 77 · 39%")
        #expect(SingleBookPresentation.progressText(for: book(title: "A", pageCount: 1)) == "Unread · 1 page")
        #expect(SingleBookPresentation.progressText(for: book(title: "A", completed: true)) == "Read")
        #expect(SingleBookPresentation.readActionTitle(for: only) == "Continue Reading")
        #expect(SingleBookPresentation.readActionTitle(for: book(title: "A")) == "Start Reading")
        #expect(SingleBookPresentation.readActionTitle(for: book(title: "A", completed: true)) == "Read Again")

        // A list's placeholder count of one is not shown as "1 of 1 books read".
        #expect(!SingleBookPresentation.showsBookCount(series: series(books: 1), loadedBooks: []))
        #expect(SingleBookPresentation.showsBookCount(series: series(books: 5), loadedBooks: []))
        #expect(SingleBookPresentation.showsBookCount(series: series(books: 1), loadedBooks: [only, book("2", title: "Two")]))
    }
}
