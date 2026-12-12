import Foundation
import Testing
@testable import Tsundoku

struct WidgetContinueReadingTests {
    private let serverID = ServerID()
    private let otherServerID = ServerID()

    @Test func widgetFollowsHomeRailOrderAndShowsHomesBook() {
        let rail = [entry("onePiece", title: "One Piece"), entry("dune", title: "Dune", preferred: "dune-2")]
        // Home's card books: for One Piece, Kavita's continue point.
        let books = [
            key("onePiece"): book("op-2", series: "onePiece", page: 12, date: 200, title: "Volume 2"),
            key("dune"): book("dune-2", series: "dune", page: 40, date: 100, title: "Dune Messiah")
        ]
        let items = WidgetContinueReadingPolicy.items(rail: rail, resumeBooks: books, activities: [], previous: [])
        #expect(items.map(\.seriesID) == ["onePiece", "dune"])
        #expect(items.map(\.bookID) == ["op-2", "dune-2"])
        #expect(items.map(\.page) == [12, 40])
        #expect(items.map(\.bookNumber) == ["op-2", "dune-2"])
        #expect(items.map(\.completed) == [false, false])
        // Titles follow Home's cards: a numbered volume under its series, a
        // novel over its series.
        #expect(items[0].titles == ResumeTitles(primary: "One Piece", secondary: "Volume 2"))
        #expect(items[1].titles == ResumeTitles(primary: "Dune Messiah", secondary: "Dune"))
        #expect(items[1].detailLabel == "Dune · Page 40 of 50")
    }

    @Test func aNewerPageOnThisDeviceBeatsKavitasCheckpoint() {
        let rail = [entry("dune")]
        let books = [key("dune"): book("dune-1", series: "dune", page: 5, date: 100)]
        let newer = activity("dune", book: "dune-1", page: 9, at: 200)
        let older = activity("dune", book: "dune-1", page: 2, at: 50)
        #expect(WidgetContinueReadingPolicy.items(rail: rail, resumeBooks: books, activities: [newer], previous: [])[0].page == 9)
        #expect(WidgetContinueReadingPolicy.items(rail: rail, resumeBooks: books, activities: [older], previous: [])[0].page == 5)
    }

    @Test func withoutKavitaTheSeriesKeepsItsLastItemThenUsesThisDevice() {
        let rail = [entry("a"), entry("b"), entry("c")]
        let previous = [item("a", book: "a-3", page: 7, at: 100)]
        let local = [activity("b", book: "b-1", page: 4, at: 100)]
        let items = WidgetContinueReadingPolicy.items(rail: rail, resumeBooks: [:], activities: local, previous: previous)
        #expect(items.map(\.bookID) == ["a-3", "b-1", ""])
        #expect(items[2].progressLabel == "In progress")
        #expect(items[2].resumeBookID == nil)
        #expect(items[2].hasValidNavigationIdentity)
        #expect(!items[2].resumeURL.absoluteString.contains("book="))
    }

    @Test func aSeriesWithoutAHomeBookOpensItsSeriesPage() {
        let items = WidgetContinueReadingPolicy.items(rail: [entry("a")], resumeBooks: [:], activities: [], previous: [])
        #expect(items[0].bookID.isEmpty)
        #expect(items[0].bookCoverURL == nil)
        #expect(items[0].coverURL == items[0].seriesCoverURL)
    }

    @Test func bookCoversShareThePosterCacheFile() {
        let value = book("b-7", series: "s", page: 3, date: 10)
        let item = item("s", book: "b-7", page: 3, at: 10)
        #expect(item.bookCoverURL == TsundokuSharedStore.coverURL(for: PosterCache.bookKey(value)))
        // Until the app caches the book's cover, the widget shows the series'.
        #expect(item.coverURL == item.seriesCoverURL)
    }

    @Test func widgetProgressReadsCompleteOnlyForACompletedBook() {
        func progress(page: Int, completed: Bool?) -> Double {
            SystemResumeItem(serverID: serverID.description, seriesID: "s", bookID: "b", seriesTitle: "S", bookTitle: "B",
                             page: page, pageCount: 50, readAt: .now, completed: completed).progress
        }
        #expect(progress(page: 50, completed: false) == 0.99)
        #expect(progress(page: 10, completed: true) == 1)
        #expect(progress(page: 25, completed: false) == 0.5)
        // Items stored before this build have no completion and keep pages.
        #expect(progress(page: 50, completed: nil) == 1)
    }

    @Test func olderStoredItemsDecodeWithoutNumberOrCompletion() throws {
        var payload = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(item("s", book: "b", page: 3, at: 10))
        ) as! [String: Any]
        payload.removeValue(forKey: "bookNumber")
        payload.removeValue(forKey: "completed")
        let decoded = try JSONDecoder().decode(SystemResumeItem.self, from: JSONSerialization.data(withJSONObject: payload))
        #expect(decoded.bookNumber == nil)
        #expect(decoded.completed == nil)
    }

    @Test func readingOnThisDeviceUpdatesTheRailAtOnce() {
        let rail = WidgetContinueReadingRail(
            items: [item("a", book: "a-1", page: 3, at: 100), item("b", book: "b-1", page: 8, at: 100)],
            signature: [],
            resolvedAt: Date(timeIntervalSince1970: 150)
        )
        let activities = [
            activity("b", book: "b-2", page: 2, at: 200),       // newer book in a rail series
            activity("new", book: "new-1", page: 1, at: 300),   // series started since
            activity("old", book: "old-1", page: 1, at: 120),   // before the rail: Home left it out
            activity("a", book: "a-1", page: 50, pageCount: 50, at: 400) // finished: Home decides
        ]
        let items = WidgetContinueReadingPolicy.overlay(rail, activities: activities, configuredServerIDs: [serverID.description])
        // Read since the rail was resolved: newest first, ahead of the rest.
        #expect(items.map(\.seriesID) == ["new", "b", "a"])
        #expect(items.map(\.bookID) == ["new-1", "b-2", "a-1"])
    }

    @Test func aRailSeriesReadAgainMovesToTheFront() {
        let rail = WidgetContinueReadingRail(
            items: [
                item("a", book: "a-1", page: 3, at: 100),
                item("b", book: "b-1", page: 8, at: 90),
                item("c", book: "c-1", page: 1, at: 80)
            ],
            signature: [],
            resolvedAt: Date(timeIntervalSince1970: 150)
        )
        let activities = [
            activity("c", book: "c-1", page: 4, at: 300),
            activity("b", book: "b-1", page: 9, at: 200)
        ]
        let items = WidgetContinueReadingPolicy.overlay(rail, activities: activities, configuredServerIDs: [serverID.description])
        #expect(items.map(\.seriesID) == ["c", "b", "a"])
        #expect(items.map(\.page) == [4, 9, 3])
    }

    @Test func overlayDropsServersNoLongerInTheCatalog() {
        let rail = WidgetContinueReadingRail(
            items: [item("a", book: "a-1", page: 3, at: 100), item("x", book: "x-1", page: 1, at: 100, server: otherServerID)],
            signature: [],
            resolvedAt: .now
        )
        let items = WidgetContinueReadingPolicy.overlay(rail, activities: [], configuredServerIDs: [serverID.description])
        #expect(items.map(\.seriesID) == ["a"])
    }

    @Test func snapshotUsesHomesRailOnceAvailable() {
        let local = activity("local", book: "l-1", page: 2, at: 100)
        let rail = [item("home", book: "h-1", page: 5, at: 50)]
        let fallback = SystemSnapshotPolicy.makeSnapshot(catalogSeries: [], recentActivities: [local], statistics: .zero)
        #expect(fallback.recentItems.map(\.seriesID) == ["local"])
        let snapshot = SystemSnapshotPolicy.makeSnapshot(
            catalogSeries: [], recentActivities: [local], continueReading: rail, statistics: .zero
        )
        #expect(snapshot.recentItems.map(\.seriesID) == ["home"])
        #expect(snapshot.series.contains { $0.seriesID == "home" })
    }

    private func key(_ series: String) -> String { "\(serverID.description):series:\(series)" }

    private func entry(_ series: String, title: String? = nil, preferred: String? = nil) -> WidgetRailSeries {
        WidgetRailSeries(serverID: serverID.description, seriesID: series, title: title ?? series, preferredBookID: preferred)
    }

    private func book(
        _ id: String, series: String, page: Int?, completed: Bool = false, date: TimeInterval?, title: String? = nil
    ) -> Book {
        Book(key: BookKey(serverID: serverID, remoteID: id), seriesKey: SeriesKey(serverID: serverID, remoteID: series),
             title: title ?? "Volume \(id)", number: id, numberSort: 0, sizeBytes: 0,
             fileHash: id, mediaType: "application/zip", pageCount: 50,
             readPage: page, completed: completed,
             readProgressModifiedAt: date.map(Date.init(timeIntervalSince1970:)),
             lastModified: nil, contentKind: .images)
    }

    private func activity(_ series: String, book: String, page: Int, pageCount: Int = 50, at time: TimeInterval) -> HomeBookActivity {
        HomeBookActivity(serverID: serverID.description, seriesID: series, bookID: book, seriesTitle: series,
                         bookTitle: book, page: page, pageCount: pageCount, readAt: Date(timeIntervalSince1970: time))
    }

    private func item(_ series: String, book: String, page: Int, at time: TimeInterval, server: ServerID? = nil) -> SystemResumeItem {
        SystemResumeItem(serverID: (server ?? serverID).description, seriesID: series, bookID: book, seriesTitle: series,
                         bookTitle: book, page: page, pageCount: 50, readAt: Date(timeIntervalSince1970: time))
    }
}
