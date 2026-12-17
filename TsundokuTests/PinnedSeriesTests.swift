import Foundation
import SwiftData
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

    @MainActor
    @Test func continueReadingActivityPersistsAndMergesByNewestSeriesVisit() throws {
        let suiteName = "HomeActivityTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try AppModelContainer.make(inMemory: true)
        let state = AppState(modelContainer: container, defaults: defaults)
        let serverID = ServerID()
        let series = series(id: "series", title: "Series", serverID: serverID)
        let book = Book(
            key: BookKey(serverID: serverID, remoteID: "book"),
            seriesKey: series.key,
            title: "Volume 1",
            number: "1",
            numberSort: 1,
            sizeBytes: 0,
            fileHash: "hash",
            mediaType: "application/zip",
            pageCount: 10,
            readPage: nil,
            completed: false,
            readProgressModifiedAt: nil,
            lastModified: nil
        )

        state.recordHistory(book: book, seriesTitle: series.title, page: 3)
        #expect(state.continueReadingActivities.map(\.seriesID) == ["series"])
        #expect(state.recentBookActivities.first?.bookID == "book")
        #expect(state.recentBookActivities.first?.page == 3)

        let relaunched = AppState(modelContainer: container, defaults: defaults)
        #expect(relaunched.continueReadingActivities.map(\.seriesID) == ["series"])
        #expect(relaunched.recentBookActivities.first?.page == 3)

        let older = HomeSeriesActivity(
            serverID: serverID.description,
            seriesID: "series",
            seriesTitle: "Old title",
            readAt: .distantPast
        )
        let merged = HomeSyncPolicy.mergeActivities(relaunched.continueReadingActivities, [older])
        #expect(merged.first?.seriesTitle == "Series")
    }

    @Test func continueReadingDoesNotWaitForProviderAggregateCounters() {
        let serverID = ServerID()
        let value = series(id: "series", title: "Series", serverID: serverID)

        let resolved = HomeSyncPolicy.resolveSeries(ids: ["series"], from: [value])

        #expect(resolved.map(\.key.remoteID) == ["series"])
        #expect(resolved.first?.booksInProgressCount == 0)
    }

    @Test func continueReadingMergesProviderProgressWithoutDuplicatingLocalActivity() {
        let serverID = ServerID()
        let local = series(id: "local", title: "Local", serverID: serverID)
        let sharedLocal = series(id: "shared", title: "Local Copy", serverID: serverID)
        let sharedProvider = series(id: "shared", title: "Provider Copy", serverID: serverID)
        let external = series(id: "external", title: "External", serverID: serverID)

        let merged = HomeSyncPolicy.mergeSeries(
            locallyActive: [local, sharedLocal],
            providerActive: [sharedProvider, external]
        )

        #expect(merged.map(\.key.remoteID) == ["local", "shared", "external"])
        #expect(merged[1].title == "Local Copy")
    }

    @Test func cachedCatalogUsesProviderSortTitles() {
        let serverID = ServerID()
        let after = series(id: "after", title: "After", serverID: serverID)
        let ancient = Series(
            key: SeriesKey(serverID: serverID, remoteID: "ancient"),
            libraryID: "library",
            title: "The Ancient Magus' Bride",
            catalogSortTitle: "Ancient Magus' Bride",
            summary: "",
            status: "",
            readingDirection: "RIGHT_TO_LEFT",
            genres: [],
            tags: [],
            booksCount: 1,
            booksReadCount: 0,
            booksInProgressCount: 0,
            lastModified: nil
        )

        #expect(SeriesCatalogOrdering.sorted([ancient, after]).map(\.key.remoteID) == ["after", "ancient"])
    }

    @Test func legacyCatalogTitlesIgnoreLeadingArticles() {
        let serverID = ServerID()
        let berserk = series(id: "berserk", title: "Berserk", serverID: serverID)
        let ancient = series(id: "ancient", title: "The Ancient Magus' Bride", serverID: serverID)

        #expect(SeriesCatalogOrdering.sorted([berserk, ancient]).map(\.key.remoteID) == ["ancient", "berserk"])
    }

    @Test func continueReadingListsTheMostRecentlyReadSeriesFirst() {
        let serverID = ServerID()
        let other = ServerID()
        func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }
        // Read in Tsundoku long ago, and on KOReader (server time) recently.
        let oldLocal = series(id: "old-local", title: "Old Local", serverID: serverID, lastReadAt: at(100))
        let koreader = series(id: "koreader", title: "KOReader", serverID: serverID, lastReadAt: at(500))
        // Kavita's time is stale, but Tsundoku read it most recently.
        let justRead = series(id: "just-read", title: "Just Read", serverID: other, lastReadAt: at(50))
        let undated = series(id: "undated", title: "Undated", serverID: serverID)
        let undatedSecond = series(id: "undated-2", title: "Undated 2", serverID: other)
        let activities = [
            HomeSeriesActivity(serverID: serverID.description, seriesID: "old-local", seriesTitle: "", readAt: at(10)),
            HomeSeriesActivity(serverID: other.description, seriesID: "just-read", seriesTitle: "", readAt: at(900)),
            HomeSeriesActivity(serverID: other.description, seriesID: "just-read", seriesTitle: "", readAt: at(20))
        ]

        let ordered = HomeSyncPolicy.recentFirst(
            [undated, oldLocal, undatedSecond, koreader, justRead, koreader],
            activities: activities
        )

        #expect(ordered.map(\.key.remoteID) == ["just-read", "koreader", "old-local", "undated", "undated-2"])
        #expect(HomeSyncPolicy.recentFirst([undated, oldLocal, koreader], activities: [], limit: 2)
            .map(\.key.remoteID) == ["koreader", "old-local"])
    }

    @Test func refreshedSeriesKeepTheirLastReadTimeWhenTheFreshCopyLacksIt() {
        let serverID = ServerID()
        let read = Date(timeIntervalSince1970: 1_000)
        let cached = series(id: "s", title: "S", serverID: serverID, lastReadAt: read)
        let fresh = series(id: "s", title: "S", serverID: serverID)
        #expect(HomeSyncPolicy.preserveDetails(in: fresh, from: cached).lastReadAt == read)
        let newer = series(id: "s", title: "S", serverID: serverID, lastReadAt: read.addingTimeInterval(60))
        #expect(HomeSyncPolicy.preserveDetails(in: newer, from: cached).lastReadAt == read.addingTimeInterval(60))
    }

    @Test func seriesLastReadTimeSurvivesTheCatalogCache() throws {
        let value = series(id: "s", title: "S", serverID: ServerID(), lastReadAt: Date(timeIntervalSince1970: 1_234))
        let decoded = try JSONDecoder().decode(Series.self, from: JSONEncoder().encode(value))
        #expect(decoded.lastReadAt == value.lastReadAt)
        var payload = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as! [String: Any]
        payload.removeValue(forKey: "lastReadAt")
        let older = try JSONDecoder().decode(Series.self, from: JSONSerialization.data(withJSONObject: payload))
        #expect(older.lastReadAt == nil)
    }

    @Test func libraryAlphabetIndexesFirstMatchesAndFindsNearbyLetters() {
        let titles = ["20th Century Boys", "Éden", "Erased", "Ｆullmetal Alchemist", "Zetman"]
        let targets = LibraryAlphabet.targets(in: titles, title: { $0 }, id: { $0 })
        #expect(LibraryAlphabet.target(for: "#", in: targets) == titles[0])
        #expect(LibraryAlphabet.target(for: "E", in: targets) == titles[1])
        #expect(LibraryAlphabet.target(for: "F", in: targets) == titles[3])
        #expect(LibraryAlphabet.target(for: "G", in: targets) == titles[4])
        #expect(LibraryAlphabet.target(for: "Z", in: ["A": "alpha"]) == "alpha")
    }

    @Test func libraryAlphabetLettersCoverLatinLettersAndSendTheRestToHash() {
        #expect(LibraryAlphabet.letter(for: "  Æon Flux") == "A")
        #expect(LibraryAlphabet.letter(for: "Ørsted") == "O")
        #expect(LibraryAlphabet.letter(for: "Łódź") == "L")
        #expect(LibraryAlphabet.letter(for: "Ébauche") == "E")
        #expect(LibraryAlphabet.letter(for: "ｂerserk") == "B")
        #expect(LibraryAlphabet.letter(for: "3-gatsu no Lion") == "#")
        #expect(LibraryAlphabet.letter(for: "[Oshi no Ko]") == "#")
        #expect(LibraryAlphabet.letter(for: "ワンピース") == "#")
        #expect(LibraryAlphabet.letter(for: "") == "#")
    }

    @Test func catalogOrderKeepsEachIndexLetterTogetherWithHashFirst() {
        let server = ServerID()
        let values = [
            series(id: "1", title: "Akira", serverID: server),
            series(id: "2", title: "ワンピース", serverID: server),
            series(id: "3", title: "Zetman", serverID: server),
            series(id: "4", title: "20th Century Boys", serverID: server),
            series(id: "5", title: "The Æon Saga", serverID: server),
            series(id: "6", title: "Ørsted", serverID: server),
            series(id: "7", title: "Oyasumi Punpun", serverID: server)
        ]
        let sorted = SeriesCatalogOrdering.sorted(values)
        let letters = sorted.map { LibraryAlphabet.letter(for: SeriesCatalogOrdering.effectiveTitle(for: $0)) }
        // Letters never decrease, so every index letter lands on its own run.
        let ranks = letters.map { LibraryAlphabet.letters.firstIndex(of: $0)! }
        #expect(ranks == ranks.sorted())
        #expect(letters.prefix(2) == ["#", "#"])
        #expect(Set(sorted.prefix(2).map(\.key.remoteID)) == ["2", "4"])

        let targets = LibraryAlphabet.targets(in: sorted, title: SeriesCatalogOrdering.effectiveTitle, id: \.id)
        // "#" goes to the top of the list, not to Japanese titles after Z.
        #expect(LibraryAlphabet.target(for: "#", in: targets) == sorted[0].id)
        #expect(LibraryAlphabet.firstTarget(in: targets) == sorted[0].id)
    }

    @Test func libraryAlphabetFirstTargetIsTheTopEntryWithoutHashTitles() {
        let titles = ["Akira", "Blame!", "Monster"]
        let targets = LibraryAlphabet.targets(in: titles, title: { $0 }, id: { $0 })
        // With no "#" titles, "#" falls through to the first entry, which is
        // the top of the page.
        #expect(targets["#"] == nil)
        #expect(LibraryAlphabet.target(for: "#", in: targets) == "Akira")
        #expect(LibraryAlphabet.firstTarget(in: targets) == "Akira")
        #expect(LibraryAlphabet.firstTarget(in: [:]) == nil)
    }

    @Test func authorOrderLeavesUncreditedSeriesOutOfTheIndex() {
        let server = ServerID()
        let items = [
            AuthorCatalogItem(series: series(id: "1", title: "Monster", serverID: server), writer: "Naoki Urasawa", fetchedAt: nil),
            AuthorCatalogItem(series: series(id: "2", title: "Unknown", serverID: server), writer: nil, fetchedAt: nil),
            AuthorCatalogItem(series: series(id: "3", title: "Gintama", serverID: server), writer: "Hideaki Sorachi", fetchedAt: nil)
        ]
        let sorted = AuthorCatalogItem.sorted(items)
        #expect(sorted.map(\.series.key.remoteID) == ["3", "1", "2"])
        let targets = LibraryAlphabet.targets(in: sorted, title: \.sortName, id: \.series.id)
        // Uncredited series sit last and must not become the "#" target.
        #expect(targets["#"] == nil)
        #expect(LibraryAlphabet.target(for: "#", in: targets) == sorted[0].series.id)
    }

    @MainActor
    @Test func providerContinueReadingOrderPersistsPerServer() throws {
        let suiteName = "ProviderContinueReadingOrderTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let state = AppState(modelContainer: try AppModelContainer.make(inMemory: true), defaults: defaults)
        let serverID = ServerID()

        state.cacheInProgressSeriesIDs(["one-piece", "ancient"], for: serverID)

        #expect(state.cachedInProgressSeriesIDs(for: serverID) == ["one-piece", "ancient"])
        #expect(state.cachedInProgressSeriesIDs(for: ServerID()).isEmpty)
    }

    @Test func catalogRefreshPreservesDetailedMetadataAndCounts() {
        let serverID = ServerID()
        let cached = Series(
            key: SeriesKey(serverID: serverID, remoteID: "series"),
            libraryID: "library",
            title: "Old title",
            summary: "Detailed summary",
            status: "ongoing",
            readingDirection: "RIGHT_TO_LEFT",
            genres: ["Fantasy"],
            tags: ["Favorite"],
            booksCount: 12,
            booksReadCount: 4,
            booksInProgressCount: 0,
            lastModified: .distantPast,
            libraryContentType: .manga
        )
        let fresh = Series(
            key: cached.key,
            libraryID: "library",
            title: "Current title",
            summary: "",
            status: "",
            readingDirection: "RIGHT_TO_LEFT",
            genres: [],
            tags: [],
            booksCount: 1,
            booksReadCount: 0,
            booksInProgressCount: 1,
            lastModified: .now,
            libraryContentType: .manga
        )

        let merged = HomeSyncPolicy.preserveDetails(in: fresh, from: cached)

        #expect(merged.title == "Current title")
        #expect(merged.summary == "Detailed summary")
        #expect(merged.genres == ["Fantasy"])
        #expect(merged.booksCount == 12)
        #expect(merged.booksReadCount == 4)
        #expect(merged.booksInProgressCount == 1)
        #expect(merged.lastModified == fresh.lastModified)
    }

    @Test func resumeSelectsTheNewestIncompleteBookForTheExactSeriesAndServer() {
        let now = Date.now
        let activities = [
            HomeBookActivity(
                serverID: "server",
                seriesID: "series",
                bookID: "older",
                seriesTitle: "Series",
                bookTitle: "Volume 1",
                page: 10,
                pageCount: 100,
                readAt: now.addingTimeInterval(-20)
            ),
            HomeBookActivity(
                serverID: "server",
                seriesID: "series",
                bookID: "finished",
                seriesTitle: "Series",
                bookTitle: "Volume 2",
                page: 100,
                pageCount: 100,
                readAt: now
            ),
            HomeBookActivity(
                serverID: "server",
                seriesID: "series",
                bookID: "newest-incomplete",
                seriesTitle: "Series",
                bookTitle: "Volume 3",
                page: 20,
                pageCount: 100,
                readAt: now.addingTimeInterval(-10)
            ),
            HomeBookActivity(
                serverID: "other-server",
                seriesID: "series",
                bookID: "wrong-server",
                seriesTitle: "Series",
                bookTitle: "Volume 4",
                page: 30,
                pageCount: 100,
                readAt: now.addingTimeInterval(10)
            )
        ]

        #expect(HomeSyncPolicy.preferredResumeBookID(
            serverID: "server",
            seriesID: "series",
            from: activities
        ) == "newest-incomplete")
    }

    @MainActor
    @Test func acknowledgedCompletionClearsExactResumeActivity() async throws {
        let suiteName = "CompletedResumeActivityTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try AppModelContainer.make(inMemory: true)
        let state = AppState(modelContainer: container, defaults: defaults)
        let serverID = ServerID()
        let series = series(id: "series", title: "Series", serverID: serverID)
        let book = book(id: "volume-1", series: series, serverID: serverID)
        state.recordHistory(book: book, seriesTitle: series.title, page: 10)

        let completion = ReadingCheckpoint(
            book: book,
            zeroBasedPage: 9,
            pageCount: 10,
            completed: true
        )
        await state.progress.onAcknowledged?(completion)

        #expect(state.recentBookActivities.isEmpty)
        #expect(state.continueReadingActivities.isEmpty)
        #expect(try container.mainContext.fetch(FetchDescriptor<HistoryRecord>()).isEmpty)
    }

    @MainActor
    @Test func markUnreadRemovesExactResumeActivity() throws {
        let suiteName = "ClearReadingProgressTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try AppModelContainer.make(inMemory: true)
        let state = AppState(modelContainer: container, defaults: defaults)
        let serverID = ServerID()
        let series = series(id: "series", title: "Series", serverID: serverID)
        let first = book(id: "volume-9", series: series, serverID: serverID)
        let reset = book(id: "volume-10", series: series, serverID: serverID)

        state.recordHistory(book: first, seriesTitle: series.title, page: 8)
        state.recordHistory(book: reset, seriesTitle: series.title, page: 1)
        state.clearReadingProgress(for: reset)

        #expect(state.recentBookActivities.map(\.bookID) == ["volume-9"])
        #expect(state.continueReadingActivities.map(\.seriesID) == ["series"])
        let history = try container.mainContext.fetch(FetchDescriptor<HistoryRecord>())
        #expect(history.map(\.bookID) == ["volume-9"])

        state.clearReadingProgress(for: first)
        #expect(state.recentBookActivities.isEmpty)
        #expect(state.continueReadingActivities.isEmpty)
    }

    @MainActor
    @Test func legacyPageOneResumeIsRemovedWhenServerReportsNoProgress() throws {
        let suiteName = "LegacyUnreadProgressTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try AppModelContainer.make(inMemory: true)
        let state = AppState(modelContainer: container, defaults: defaults)
        let serverID = ServerID()
        let series = series(id: "series", title: "Series", serverID: serverID)
        let book = book(id: "volume-10", series: series, serverID: serverID)

        state.recordHistory(book: book, seriesTitle: series.title, page: 1)
        let removed = state.reconcileFinishedResumeActivities(with: [series])

        #expect(removed == Set([series.key.id]))
        #expect(state.recentBookActivities.isEmpty)
        #expect(state.continueReadingActivities.isEmpty)
        #expect(try container.mainContext.fetch(FetchDescriptor<HistoryRecord>()).isEmpty)
    }

    @MainActor
    @Test func recentAcknowledgedActivitySurvivesTheProviderAggregateGracePeriod() throws {
        let suiteName = "RecentProviderLagTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try AppModelContainer.make(inMemory: true)
        let state = AppState(modelContainer: container, defaults: defaults)
        let serverID = ServerID()
        let series = series(id: "series", title: "Series", serverID: serverID)
        let book = book(id: "volume-1", series: series, serverID: serverID)

        state.recordHistory(book: book, seriesTitle: series.title, page: 4)
        let removed = state.reconcileFinishedResumeActivities(
            with: [series],
            preservingRecentActivityFor: HomeSyncPolicy.providerProgressReconciliationGracePeriod
        )

        #expect(removed.isEmpty)
        #expect(state.recentBookActivities.map(\.bookID) == ["volume-1"])
        #expect(state.continueReadingActivities.map(\.seriesID) == ["series"])
        #expect(try container.mainContext.fetch(FetchDescriptor<HistoryRecord>()).count == 1)
    }

    @MainActor
    @Test func seriesReadStatusClearsOnlyThatSeriesResumeActivity() throws {
        let suiteName = "SeriesReadStatusTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try AppModelContainer.make(inMemory: true)
        let state = AppState(modelContainer: container, defaults: defaults)
        let serverID = ServerID()
        let target = series(id: "target", title: "Target", serverID: serverID)
        let other = series(id: "other", title: "Other", serverID: serverID)

        state.recordHistory(
            book: book(id: "target-1", series: target, serverID: serverID),
            seriesTitle: target.title,
            page: 5
        )
        state.recordHistory(
            book: book(id: "other-1", series: other, serverID: serverID),
            seriesTitle: other.title,
            page: 6
        )
        state.clearReadingProgress(for: target)

        #expect(state.recentBookActivities.map(\.seriesID) == ["other"])
        #expect(state.continueReadingActivities.map(\.seriesID) == ["other"])
        let history = try container.mainContext.fetch(FetchDescriptor<HistoryRecord>())
        #expect(history.map(\.seriesID) == ["other"])
    }

    @MainActor
    @Test func legacyPartialResumeIsRemovedWhenServerReportsBookCompleted() throws {
        let suiteName = "LegacyReadProgressTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try AppModelContainer.make(inMemory: true)
        let state = AppState(modelContainer: container, defaults: defaults)
        let serverID = ServerID()
        let series = series(id: "series", title: "Series", serverID: serverID)
        let book = book(id: "volume-1", series: series, serverID: serverID)

        state.recordHistory(book: book, seriesTitle: series.title, page: 75)
        state.reconcileFinishedResumeActivities(with: [series])

        #expect(state.recentBookActivities.isEmpty)
        #expect(state.continueReadingActivities.isEmpty)
        #expect(try container.mainContext.fetch(FetchDescriptor<HistoryRecord>()).isEmpty)
    }

    @MainActor
    @Test func recentHistoryRestoresOnlySelectedBooksWithServerIsolationAndFallbacks() throws {
        let suiteName = "HistorySelectionTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try AppModelContainer.make(inMemory: true)
        let server = ServerID()
        let otherServer = ServerID()
        let value = series(id: "series", title: "Series", serverID: server)
        var expected: [HomeBookActivity] = []
        for index in 0..<25 {
            let item = book(id: "b\(index)", series: value, serverID: server)
            let record = HistoryRecord(book: item, seriesTitle: "Series", page: 3)
            record.readAt = Date(timeIntervalSince1970: Double(1_000 + index))
            container.mainContext.insert(record)
            if index != 24 { // Missing cache falls back to the history page.
                let cached = CachedBookRecord(book: item)
                if index == 23 { cached.payload = Data("invalid".utf8) }
                container.mainContext.insert(cached)
            }
            expected.append(HomeBookActivity(serverID: server.description, seriesID: "series", bookID: item.key.remoteID,
                                             seriesTitle: "Series", bookTitle: item.displayTitle, page: 3,
                                             pageCount: index >= 23 ? 3 : 10, readAt: record.readAt))
        }
        // Same remote ID on a different server must not supply the missing count.
        container.mainContext.insert(CachedBookRecord(book: book(id: "b24", series: value, serverID: otherServer)))
        for index in 0..<200 {
            container.mainContext.insert(CachedBookRecord(book: book(id: "unrelated\(index)", series: value, serverID: server)))
        }
        let duplicate = HistoryRecord(book: book(id: "b24", series: value, serverID: server), seriesTitle: "Old", page: 1)
        duplicate.readAt = Date(timeIntervalSince1970: 1)
        container.mainContext.insert(duplicate)
        try container.mainContext.save()
        let state = AppState(modelContainer: container, defaults: defaults)
        state.refreshContinueReadingActivities()
        #expect(state.recentBookActivities == HomeSyncPolicy.mergeBookActivities([], expected))
        #expect(state.recentBookActivities.count == 20)
        #expect(state.recentBookActivities.first?.bookID == "b24")
        #expect(state.recentBookActivities.first?.pageCount == 3)
    }

    private func series(id: String, title: String, serverID: ServerID, lastReadAt: Date? = nil) -> Series {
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
            lastModified: nil,
            lastReadAt: lastReadAt
        )
    }

    private func book(id: String, series: Series, serverID: ServerID) -> Book {
        Book(
            key: BookKey(serverID: serverID, remoteID: id),
            seriesKey: series.key,
            title: id,
            number: "",
            numberSort: 0,
            sizeBytes: 0,
            fileHash: "hash",
            mediaType: "application/zip",
            pageCount: 10,
            readPage: nil,
            completed: false,
            readProgressModifiedAt: nil,
            lastModified: nil
        )
    }
}
