import Foundation
import SwiftData
import Testing
@testable import Tsundoku

@Suite("System integration")
struct SystemIntegrationTests {
    @Test("Widget resume URLs round-trip into navigation requests")
    func resumeURLRoundTrip() throws {
        let serverID = UUID().uuidString
        let item = SystemResumeItem(
            serverID: serverID,
            seriesID: "series",
            bookID: "book",
            seriesTitle: "Series",
            bookTitle: "Volume 1",
            page: 37,
            pageCount: 100,
            readAt: .now
        )
        let request = try #require(SystemNavigationRequest(url: item.resumeURL))
        #expect(request.kind == .series)
        #expect(request.serverID == serverID)
        #expect(request.seriesID == "series")
        #expect(request.bookID == "book")
        #expect(item.progress == 0.37)
    }

    @Test("Widget placeholders and malformed identities never route as real series")
    func invalidWidgetIdentityRefreshesSafely() {
        let previewItem = SystemResumeItem(
            serverID: "preview",
            seriesID: "series",
            bookID: "book",
            seriesTitle: "Preview Series",
            bookTitle: "Preview Book",
            page: 1,
            pageCount: 10,
            readAt: .now
        )

        #expect(!previewItem.hasValidNavigationIdentity)
        #expect(previewItem.resumeURL == TsundokuSharedStore.widgetRefreshURL)
        #expect(SystemNavigationRequest(url: URL(string: "tsundoku://read?server=preview&series=series&book=book")!) == nil)
        #expect(!SystemNavigationRequest.series(
            serverID: "preview",
            seriesID: "series",
            bookID: "book"
        ).hasValidPayload)
    }

    @Test("Cold widget launch activates a restored profile without a connected client")
    func coldWidgetLaunchRequiresConnection() {
        let serverID = ServerID()

        #expect(SystemNavigationConnectionPolicy.requiresActivation(
            connectedServerID: nil,
            requestedServerID: serverID
        ))
        #expect(!SystemNavigationConnectionPolicy.requiresActivation(
            connectedServerID: serverID,
            requestedServerID: serverID
        ))
        #expect(SystemNavigationConnectionPolicy.requiresActivation(
            connectedServerID: ServerID(),
            requestedServerID: serverID
        ))
    }

    @Test("Malformed items are removed from shared widget snapshots")
    func widgetSnapshotValidation() {
        let validServerID = UUID().uuidString
        let valid = SystemResumeItem(
            serverID: validServerID,
            seriesID: "valid-series",
            bookID: "valid-book",
            seriesTitle: "Valid Series",
            bookTitle: "Valid Book",
            page: 3,
            pageCount: 10,
            readAt: .now
        )
        let malformed = SystemResumeItem(
            serverID: "preview",
            seriesID: "preview-series",
            bookID: "preview-book",
            seriesTitle: "Preview Series",
            bookTitle: "Preview Book",
            page: 1,
            pageCount: 10,
            readAt: .now
        )
        let snapshot = TsundokuSystemSnapshot(
            series: [
                SystemSeriesSummary(serverID: validServerID, seriesID: "valid-series", title: "Valid Series"),
                SystemSeriesSummary(serverID: "preview", seriesID: "preview-series", title: "Preview Series")
            ],
            recentItems: [valid, malformed],
            statistics: .zero,
            generatedAt: .now
        ).validatedForSystemUse

        #expect(snapshot.series.map(\.seriesID) == ["valid-series"])
        #expect(snapshot.recentItems.map(\.bookID) == ["valid-book"])
    }

    @Test("Statistics merge independent devices without double counting stale buckets")
    func statisticsMerge() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        calendar.firstWeekday = 2
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 7, day: 17, hour: 12)))
        let today = calendar.startOfDay(for: now)
        let earlier = try #require(calendar.date(byAdding: .day, value: -2, to: today))
        let firstID = ReadingStatisticsPolicy.bucketID(day: today, deviceID: "phone")
        let stale = ReadingStatisticsBucket(id: firstID, day: today, deviceID: "phone", pages: 2, modifiedAt: .distantPast)
        let current = ReadingStatisticsBucket(id: firstID, day: today, deviceID: "phone", pages: 5, modifiedAt: now)
        let tablet = ReadingStatisticsBucket(
            id: ReadingStatisticsPolicy.bucketID(day: today, deviceID: "tablet"),
            day: today,
            deviceID: "tablet",
            pages: 3,
            modifiedAt: now
        )
        let priorDay = ReadingStatisticsBucket(
            id: ReadingStatisticsPolicy.bucketID(day: earlier, deviceID: "phone"),
            day: earlier,
            deviceID: "phone",
            pages: 4,
            modifiedAt: earlier
        )

        let merged = ReadingStatisticsPolicy.merge(
            [stale, priorDay],
            [current, tablet],
            now: now,
            calendar: calendar
        )
        let statistics = ReadingStatisticsPolicy.statistics(from: merged, now: now, calendar: calendar)
        #expect(merged.first(where: { $0.id == firstID })?.pages == 5)
        #expect(statistics.pagesToday == 8)
        #expect(statistics.pagesThisWeek == 12)
        #expect(statistics.currentWeek.count == 7)
        #expect(statistics.currentWeek.reduce(0) { $0 + $1.pages } == 12)
        #expect(statistics.currentWeek.first(where: { calendar.isDate($0.date, inSameDayAs: earlier) })?.pages == 4)
    }

    @Test("Older widget snapshots decode without daily statistics")
    func legacyStatisticsDecode() throws {
        let data = try #require(#"{"pagesToday":3,"pagesThisWeek":9}"#.data(using: .utf8))
        let statistics = try JSONDecoder().decode(ReadingStatistics.self, from: data)
        #expect(statistics.pagesToday == 3)
        #expect(statistics.pagesThisWeek == 9)
        #expect(statistics.currentWeek.isEmpty)
    }

    @MainActor
    @Test("Only forward settled positions add reading statistics")
    func forwardReadingOnly() throws {
        let suiteName = "SystemIntegrationTests.\(UUID().uuidString)"
        let otherSuiteName = "SystemIntegrationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let otherDefaults = try #require(UserDefaults(suiteName: otherSuiteName))
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            otherDefaults.removePersistentDomain(forName: otherSuiteName)
        }
        let container = try AppModelContainer.make(inMemory: true)
        let state = AppState(modelContainer: container, defaults: defaults)
        let serverID = ServerID()
        let book = Book(
            key: BookKey(serverID: serverID, remoteID: "book"),
            seriesKey: SeriesKey(serverID: serverID, remoteID: "series"),
            title: "Volume 1",
            number: "1",
            numberSort: 1,
            sizeBytes: 0,
            fileHash: "hash",
            mediaType: "application/zip",
            pageCount: 100,
            readPage: nil,
            completed: false,
            readProgressModifiedAt: nil,
            lastModified: nil
        )

        state.recordReadingAdvance(book: book, seriesTitle: "Series", from: 10, to: 13)
        state.recordReadingAdvance(book: book, seriesTitle: "Series", from: 13, to: 8)
        #expect(state.readingStatistics().pagesToday == 3)
        #expect(state.readingStatistics().pagesThisWeek == 3)

        let otherDevice = AppState(modelContainer: container, defaults: otherDefaults)
        #expect(otherDevice.readingStatistics().pagesToday == 3)
        otherDevice.recordReadingAdvance(book: book, seriesTitle: "Series", from: 13, to: 17)
        state.refreshReadingStatisticsBuckets()
        #expect(state.readingStatistics().pagesToday == 7)
        #expect(state.readingStatistics().currentWeek.reduce(0) { $0 + $1.pages } == 7)
    }

    @MainActor
    @Test("A duplicate of this device's bucket never loses its pages")
    func duplicateOwnBucketCountsOnFromTheLargest() throws {
        let suiteName = "SystemIntegrationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try AppModelContainer.make(inMemory: true)
        let state = AppState(modelContainer: container, defaults: defaults)
        let context = container.mainContext
        let day = Calendar.current.startOfDay(for: .now)
        let deviceID = state.installationDeviceID
        let id = ReadingStatisticsPolicy.bucketID(day: day, deviceID: deviceID)
        // An older build on another device copied this device's bucket from
        // the Keychain mirror into the CloudKit store; it arrives stale.
        for pages in [12, 50] {
            let bucket = ReadingStatisticsBucket(id: id, day: day, deviceID: deviceID, pages: pages, modifiedAt: .now)
            context.insert(PreferenceRecord(id: id, encodedValue: try JSONEncoder().encode(bucket)))
        }
        try context.save()
        state.refreshReadingStatisticsBuckets()
        #expect(state.readingStatistics().pagesToday == 50)

        let serverID = ServerID()
        let book = Book(
            key: BookKey(serverID: serverID, remoteID: "book"),
            seriesKey: SeriesKey(serverID: serverID, remoteID: "series"),
            title: "Volume 1", number: "1", numberSort: 1, sizeBytes: 0, fileHash: "hash",
            mediaType: "application/zip", pageCount: 100, readPage: nil, completed: false,
            readProgressModifiedAt: nil, lastModified: nil
        )
        state.recordReadingAdvance(book: book, seriesTitle: "Series", from: 1, to: 6)
        #expect(state.readingStatistics().pagesToday == 55)

        let records = try context.fetch(FetchDescriptor<PreferenceRecord>(predicate: #Predicate { $0.id == id }))
        #expect(records.count == 1)
        let stored = try JSONDecoder().decode(ReadingStatisticsBucket.self, from: try #require(records.first).encodedPreferences)
        #expect(stored.pages == 55)
    }

    @Test("This device counts on from the larger of its stored and mirrored bucket")
    func ownBucketBaseline() {
        let day = Date(timeIntervalSince1970: 1_000_000)
        let id = ReadingStatisticsPolicy.bucketID(day: day, deviceID: "phone")
        let stored = ReadingStatisticsBucket(id: id, day: day, deviceID: "phone", pages: 4, modifiedAt: day)
        let mirrored = ReadingStatisticsBucket(id: id, day: day, deviceID: "phone", pages: 9, modifiedAt: day)
        let other = ReadingStatisticsBucket(id: "other", day: day, deviceID: "tablet", pages: 99, modifiedAt: day)
        #expect(ReadingStatisticsPolicy.ownBucket(stored: stored, inMemory: mirrored, id: id, day: day, deviceID: "phone", now: day).pages == 9)
        #expect(ReadingStatisticsPolicy.ownBucket(stored: stored, inMemory: other, id: id, day: day, deviceID: "phone", now: day).pages == 4)
        #expect(ReadingStatisticsPolicy.ownBucket(stored: nil, inMemory: nil, id: id, day: day, deviceID: "phone", now: day).pages == 0)
    }

    @Test("Recent books merge by book and retain the newest checkpoint")
    func recentBookMerge() {
        let older = HomeBookActivity(
            serverID: "server",
            seriesID: "series",
            bookID: "book",
            seriesTitle: "Series",
            bookTitle: "Volume 1",
            page: 4,
            pageCount: 100,
            readAt: .distantPast
        )
        let newer = HomeBookActivity(
            serverID: "server",
            seriesID: "series",
            bookID: "book",
            seriesTitle: "Series",
            bookTitle: "Volume 1",
            page: 37,
            pageCount: 100,
            readAt: .now
        )
        let merged = HomeSyncPolicy.mergeBookActivities([older], [newer])
        #expect(merged.count == 1)
        #expect(merged.first?.page == 37)
    }

    @Test("Series suggestions tolerate several recent volumes from one series")
    func duplicateRecentSeriesSuggestions() {
        let ranks = SeriesAppEntityQuery.suggestionRanks(for: [
            "server:series:we-never-learn",
            "server:series:akira",
            "server:series:we-never-learn"
        ])
        #expect(ranks.count == 2)
        #expect(ranks["server:series:we-never-learn"] == 0)
        #expect(ranks["server:series:akira"] == 1)
    }

    @Test("Widget snapshots recover a stale server ID only from a unique catalog match")
    func snapshotRecoversUniqueServerMatch() {
        let configuredServerID = UUID().uuidString
        let staleServerID = UUID().uuidString
        let activity = HomeBookActivity(
            serverID: staleServerID,
            seriesID: "series",
            bookID: "book",
            seriesTitle: "Series",
            bookTitle: "Volume 1",
            page: 8,
            pageCount: 100,
            readAt: .now
        )

        let snapshot = SystemSnapshotPolicy.makeSnapshot(
            catalogSeries: [
                SystemSeriesSummary(
                    serverID: configuredServerID,
                    seriesID: "series",
                    title: "Series"
                )
            ],
            recentActivities: [activity],
            statistics: .zero
        )

        #expect(snapshot.recentItems.first?.serverID == configuredServerID)
        #expect(snapshot.series.filter { $0.seriesID == "series" }.count == 1)

        let otherConfiguredServerID = UUID().uuidString
        let ambiguous = SystemSnapshotPolicy.makeSnapshot(
            catalogSeries: [
                SystemSeriesSummary(
                    serverID: configuredServerID,
                    seriesID: "series",
                    title: "First Copy"
                ),
                SystemSeriesSummary(
                    serverID: otherConfiguredServerID,
                    seriesID: "series",
                    title: "Second Copy"
                )
            ],
            recentActivities: [activity],
            statistics: .zero
        )
        #expect(ambiguous.recentItems.first?.serverID == staleServerID)
    }

    @MainActor
    @Test("Catalog cache batches inserts and updates without duplicating series")
    func catalogCacheBatchUpsert() throws {
        let suiteName = "SystemCatalogCacheTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try AppModelContainer.make(inMemory: true)
        let state = AppState(modelContainer: container, defaults: defaults)
        let serverID = ServerID()
        let first = series(id: "first", title: "First", serverID: serverID)
        let second = series(id: "second", title: "Second", serverID: serverID)

        state.cacheSeriesForSystemIntegration([first, second])
        state.cacheSeriesForSystemIntegration([
            series(id: "first", title: "Renamed First", serverID: serverID)
        ])

        let records = try container.mainContext.fetch(FetchDescriptor<CachedSeriesRecord>())
        #expect(records.count == 2)
        #expect(records.first(where: { $0.remoteID == "first" })?.title == "Renamed First")
        #expect(records.first(where: { $0.remoteID == "second" })?.title == "Second")
    }

    @MainActor @Test func paginatedCacheAndBackgroundSnapshot() async throws {
        let suite = "CatalogPage.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = try AppModelContainer.make(inMemory: true)
        let state = AppState(modelContainer: container, defaults: defaults)
        let server = ServerID()
        let removed = ServerID()
        let items = (0..<47).map { series(id: String($0), title: "Book \($0)", serverID: server) }
        let catalog = Dictionary(uniqueKeysWithValues: items.map { ($0.key, $0) })
        #expect(await LibrarySnapshot.changed(catalog, comparedWith: items) == nil)
        let renamed = series(id: "1", title: "New title", serverID: server)
        var edited = catalog
        edited[renamed.key] = renamed
        #expect(await LibrarySnapshot.changed(edited, comparedWith: items)?.items.contains(renamed) == true)
        await state.cacheCatalogPage(items + [renamed, series(id: "5", title: "Removed", serverID: removed)])
        let result = await SystemSnapshotInput(container: container, catalog: nil, retired: [removed.description],
            activities: [], rail: nil, buckets: [], goal: 0, wordsPerPage: 200).prepare()
        #expect(result.catalog.count == 48)
        #expect(result.snapshot.series.count == 47)
        #expect(result.snapshot.series.contains { $0.title == "New title" })
        #expect(result.snapshot.series.allSatisfy { $0.serverID == server.description })
        let data = try #require(result.encoded)
        #expect(try JSONDecoder().decode(TsundokuSystemSnapshot.self, from: data) == result.snapshot)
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
