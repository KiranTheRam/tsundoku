import AppIntents
import CoreSpotlight
import Foundation
import SwiftData
import WidgetKit

/// One device's reading on one day, or (with `adjustmentDeviceID`) the
/// manual correction for a day. Each device writes only its own buckets;
/// the adjustment is shared and the newest edit wins. Fields after
/// `modifiedAt` were added in build 178 and are absent from older buckets;
/// the word and book-time fields were added in build 184.
///
/// `pages` counts the image reader (manga, comics and PDFs). The EPUB reader
/// records `words` instead, which each device turns into pages with its own
/// reader settings (`EPUBPageEstimate`). Before build 184 EPUB sections were
/// counted in `pages`.
struct ReadingStatisticsBucket: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let day: Date
    let deviceID: String
    var pages: Int
    var modifiedAt: Date
    /// Seconds spent reading, in both readers.
    var seconds: Int?
    /// Pages by hour of the day ("0" to "23"), on the recording device.
    var hourlyPages: [String: Int]?
    /// Pages and time by book, keyed by `ReadingBookTally.key`.
    var books: [String: ReadingBookTally]?
    /// Words read in the EPUB reader (for an adjustment: the Books edit).
    var words: Int?
    /// Words by hour of the day, like `hourlyPages`.
    var hourlyWords: [String: Int]?
    /// The part of `seconds` spent in the EPUB reader.
    var bookSeconds: Int?

    var isAdjustment: Bool { deviceID == ReadingStatisticsPolicy.adjustmentDeviceID }
    var hasDetail: Bool { hourlyPages != nil || books != nil || hourlyWords != nil }
}

/// Reading on one book during one day.
struct ReadingBookTally: Codable, Equatable, Sendable {
    let serverID: String
    let seriesID: String
    let bookID: String
    var seriesTitle: String
    var bookTitle: String
    var pages: Int
    var seconds: Int
    /// Words read, for an EPUB; `nil` for the image reader and older tallies.
    var words: Int? = nil

    var key: String { "\(serverID):\(bookID)" }
    /// EPUB tallies carry words (zero when only time was recorded).
    var isText: Bool { words != nil }
    var seriesKey: String { "\(serverID):\(seriesID)" }
}

struct ReadingStatisticsSyncSnapshot: Codable, Equatable, Sendable {
    var version = 1
    let buckets: [ReadingStatisticsBucket]
    let modifiedAt: Date
}

/// The daily reading goal, synchronized through the CloudKit store.
struct ReadingGoal: Codable, Equatable, Sendable {
    static let recordID = "readingStatisticsGoal.v1"
    var pagesPerDay: Int
}

enum ReadingStatisticsPolicy {
    static let recordPrefix = "readingStatistics.v1."
    static let adjustmentDeviceID = "adjustment"
    /// The Keychain mirror only bridges sync delays, so it keeps recent days.
    static let mirrorRetentionDays = 32

    static func bucketID(day: Date, deviceID: String) -> String {
        "\(recordPrefix)\(Int(day.timeIntervalSince1970)).\(deviceID)"
    }

    static func adjustmentID(day: Date) -> String {
        bucketID(day: day, deviceID: adjustmentDeviceID)
    }

    /// Which of two copies of the same bucket to keep. A device's bucket only
    /// grows, so the larger count (then the longer reading time) wins, and
    /// a copy with hourly and per-book detail beats the Keychain mirror's
    /// copy without it. An adjustment can go either way, so the newest edit
    /// wins.
    static func prefers(_ candidate: ReadingStatisticsBucket, over existing: ReadingStatisticsBucket) -> Bool {
        if candidate.isAdjustment {
            return candidate.modifiedAt > existing.modifiedAt
        }
        if candidate.pages != existing.pages { return candidate.pages > existing.pages }
        if (candidate.words ?? 0) != (existing.words ?? 0) { return (candidate.words ?? 0) > (existing.words ?? 0) }
        let candidateSeconds = candidate.seconds ?? 0
        let existingSeconds = existing.seconds ?? 0
        if candidateSeconds != existingSeconds { return candidateSeconds > existingSeconds }
        if candidate.hasDetail != existing.hasDetail { return candidate.hasDetail }
        return candidate.modifiedAt > existing.modifiedAt
    }

    /// The Keychain mirror's copy of buckets: counts and time without the
    /// hourly and per-book detail, which would make the single synchronized
    /// Keychain value grow with every title read. The detail syncs through
    /// each device's CloudKit record.
    static func mirrorCopy(_ buckets: [ReadingStatisticsBucket]) -> [ReadingStatisticsBucket] {
        buckets.map { bucket in
            var copy = bucket
            copy.hourlyPages = nil
            copy.hourlyWords = nil
            copy.books = nil
            return copy
        }
    }

    /// Merges copies by ID. `retainingDays` drops older days (used for the
    /// Keychain mirror); `nil` keeps the whole history.
    static func merge(
        _ lhs: [ReadingStatisticsBucket],
        _ rhs: [ReadingStatisticsBucket],
        retainingDays: Int? = nil,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [ReadingStatisticsBucket] {
        let cutoff = retainingDays.flatMap {
            calendar.date(byAdding: .day, value: -$0, to: calendar.startOfDay(for: now))
        } ?? .distantPast
        var selected: [String: ReadingStatisticsBucket] = [:]
        for bucket in lhs + rhs where bucket.day >= cutoff {
            guard let existing = selected[bucket.id] else {
                selected[bucket.id] = bucket
                continue
            }
            if prefers(bucket, over: existing) { selected[bucket.id] = bucket }
        }
        return selected.values.sorted {
            if $0.day != $1.day { return $0.day > $1.day }
            return $0.deviceID < $1.deviceID
        }
    }

    /// The starting point for this device's bucket: the larger of the stored
    /// record and the merged copy (which can include this device's own count
    /// read back from the Keychain mirror, for example after a duplicate).
    static func ownBucket(
        stored: ReadingStatisticsBucket?,
        inMemory: ReadingStatisticsBucket?,
        id: String,
        day: Date,
        deviceID: String,
        now: Date
    ) -> ReadingStatisticsBucket {
        let candidates = [stored, inMemory].compactMap { $0 }.filter { $0.id == id }
        let best = candidates.reduce(nil as ReadingStatisticsBucket?) { best, candidate in
            guard let best else { return candidate }
            return prefers(candidate, over: best) ? candidate : best
        }
        return best ?? ReadingStatisticsBucket(id: id, day: day, deviceID: deviceID, pages: 0, modifiedAt: now)
    }

    /// Adds settled reading to a device bucket: image pages, EPUB words
    /// (`book.words`), and time (counted as book time for an EPUB tally).
    static func record(
        pages: Int,
        words: Int = 0,
        seconds: Int,
        book: ReadingBookTally,
        hour: Int?,
        into bucket: inout ReadingStatisticsBucket,
        at date: Date
    ) {
        bucket.pages += max(0, pages)
        if words > 0 { bucket.words = (bucket.words ?? 0) + words }
        if seconds > 0 {
            bucket.seconds = (bucket.seconds ?? 0) + seconds
            if book.isText { bucket.bookSeconds = (bucket.bookSeconds ?? 0) + seconds }
        }
        if pages > 0, let hour {
            var hourly = bucket.hourlyPages ?? [:]
            hourly[String(hour), default: 0] += pages
            bucket.hourlyPages = hourly
        }
        if words > 0, let hour {
            var hourly = bucket.hourlyWords ?? [:]
            hourly[String(hour), default: 0] += words
            bucket.hourlyWords = hourly
        }
        var books = bucket.books ?? [:]
        var tally = books[book.key] ?? book
        if books[book.key] != nil {
            tally.pages += book.pages
            tally.seconds += book.seconds
            if let words = book.words { tally.words = (tally.words ?? 0) + words }
            tally.seriesTitle = book.seriesTitle
            tally.bookTitle = book.bookTitle
        }
        books[book.key] = tally
        bucket.books = books
        bucket.modifiedAt = date
    }

    static func statistics(
        from buckets: [ReadingStatisticsBucket],
        goal: Int = 0,
        wordsPerPage: Double = EPUBPageEstimate.fallbackWordsPerPage,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> ReadingStatistics {
        let history = ReadingHistory(buckets: buckets, calendar: calendar, wordsPerPage: wordsPerPage)
        let today = calendar.startOfDay(for: now)
        let week = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? today
        let currentWeek = (0..<7).compactMap { offset -> DailyReadingStatistics? in
            guard let day = calendar.date(byAdding: .day, value: offset, to: week) else { return nil }
            let normalizedDay = calendar.startOfDay(for: day)
            return DailyReadingStatistics(date: normalizedDay, pages: history.pages(on: normalizedDay))
        }
        // The widgets show up to this year and last month as calendars, and
        // up to a year of weeks in the Activity widget.
        let lastMonth = calendar.date(byAdding: .month, value: -1, to: today)
            .flatMap { calendar.dateInterval(of: .month, for: $0)?.start } ?? today
        let yearStart = calendar.dateInterval(of: .year, for: today)?.start ?? today
        let activityStart = calendar.date(byAdding: .weekOfYear, value: -(ReadingStatistics.activityWeeks + 1), to: week) ?? today
        var recentDays: [DailyReadingStatistics] = []
        var day = min(lastMonth, yearStart, activityStart)
        while day <= today {
            let pages = history.pages(on: day)
            if pages > 0 { recentDays.append(DailyReadingStatistics(date: day, pages: pages)) }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        let streaks = history.streaks(today: now)
        return ReadingStatistics(
            pagesToday: history.pages(on: today),
            pagesThisWeek: currentWeek.reduce(0) { $0 + $1.pages },
            currentWeek: currentWeek,
            recentDays: recentDays,
            goal: goal,
            currentStreak: streaks.current,
            longestStreak: streaks.longest
        )
    }
}

enum SystemSnapshotPolicy {
    static func makeSnapshot(
        catalogSeries: [SystemSeriesSummary],
        recentActivities: [HomeBookActivity],
        continueReading: [SystemResumeItem]? = nil,
        statistics: ReadingStatistics,
        generatedAt: Date = .now
    ) -> TsundokuSystemSnapshot {
        var seriesByID: [String: SystemSeriesSummary] = [:]
        for summary in catalogSeries { seriesByID[summary.id] = summary }
        let catalogByRemoteID = Dictionary(grouping: catalogSeries, by: \.seriesID)

        let normalizedActivities = recentActivities.map { activity in
            let directID = "\(activity.serverID):series:\(activity.seriesID)"
            let matchingServerIDs = Set(
                catalogByRemoteID[activity.seriesID, default: []].map(\.serverID)
            )
            let uniqueLocalServerID = matchingServerIDs.count == 1 ? matchingServerIDs.first : nil
            return HomeBookActivity(
                serverID: seriesByID[directID] == nil
                    ? uniqueLocalServerID ?? activity.serverID
                    : activity.serverID,
                seriesID: activity.seriesID,
                bookID: activity.bookID,
                seriesTitle: activity.seriesTitle,
                bookTitle: activity.bookTitle,
                page: activity.page,
                pageCount: activity.pageCount,
                readAt: activity.readAt
            )
        }
        let mergedActivities = HomeSyncPolicy.mergeBookActivities([], normalizedActivities)
        for activity in mergedActivities where seriesByID["\(activity.serverID):series:\(activity.seriesID)"] == nil {
            let summary = SystemSeriesSummary(
                serverID: activity.serverID,
                seriesID: activity.seriesID,
                title: activity.seriesTitle
            )
            seriesByID[summary.id] = summary
        }
        // Home's rail, once Home has published it; before that, this
        // device's own unfinished books.
        if let continueReading {
            for item in continueReading where seriesByID[item.seriesEntityID] == nil {
                seriesByID[item.seriesEntityID] = SystemSeriesSummary(
                    serverID: item.serverID, seriesID: item.seriesID, title: item.seriesTitle
                )
            }
        }
        let recentItems = continueReading ?? mergedActivities
            .filter { $0.pageCount <= 0 || $0.page < $0.pageCount }
            .prefix(8)
            .map {
                SystemResumeItem(
                    serverID: $0.serverID,
                    seriesID: $0.seriesID,
                    bookID: $0.bookID,
                    seriesTitle: $0.seriesTitle,
                    bookTitle: $0.bookTitle,
                    page: $0.page,
                    pageCount: $0.pageCount,
                    readAt: $0.readAt
                )
            }
        return TsundokuSystemSnapshot(
            series: seriesByID.values.sorted(by: seriesSort),
            recentItems: recentItems,
            statistics: statistics,
            generatedAt: generatedAt
        )
    }

    static func seriesSort(_ lhs: SystemSeriesSummary, _ rhs: SystemSeriesSummary) -> Bool {
        let titleOrder = lhs.title.localizedStandardCompare(rhs.title)
        if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
        return lhs.id < rhs.id
    }
}

/// Copy only values out of AppState. A large library can take several
/// frames to sort and encode even when only the recent reading rail changed.
struct SystemSnapshotInput: Sendable {
    let container: ModelContainer
    let catalog: [SystemSeriesSummary]?
    let retired: Set<String>
    let activities: [HomeBookActivity]
    let rail: [SystemResumeItem]?
    let buckets: [ReadingStatisticsBucket]
    let goal: Int
    let wordsPerPage: Double

    struct Output: Sendable {
        let catalog: [SystemSeriesSummary]
        let snapshot: TsundokuSystemSnapshot
        let encoded: Data?
    }

    @concurrent func prepare() async -> Output { build() }

    func build() -> Output {
        let summaries = catalog ?? loadCatalog()
        let snapshot = SystemSnapshotPolicy.makeSnapshot(
            catalogSeries: summaries.filter { !retired.contains($0.serverID) },
            recentActivities: activities.filter { !retired.contains($0.serverID) },
            continueReading: rail,
            statistics: ReadingStatisticsPolicy.statistics(from: buckets, goal: goal, wordsPerPage: wordsPerPage)
        )
        return Output(catalog: summaries, snapshot: snapshot, encoded: try? JSONEncoder().encode(snapshot))
    }

    private func loadCatalog() -> [SystemSeriesSummary] {
        let context = ModelContext(container)
        var descriptor = FetchDescriptor<CachedSeriesRecord>()
        descriptor.propertiesToFetch = [\.serverID, \.remoteID, \.title]
        let records = (try? context.fetch(descriptor)) ?? []
        var summaries: [String: SystemSeriesSummary] = [:]
        for record in records {
            let summary = SystemSeriesSummary(serverID: record.serverID, seriesID: record.remoteID, title: record.title)
            summaries[summary.id] = summary
        }
        return Array(summaries.values)
    }
}

private struct CatalogCacheRow: Sendable {
    let series: Series
    let id: String
    let payload: Data

    static func encode(_ values: [Series]) -> [Self] {
        let encoder = JSONEncoder()
        return values.compactMap { series in
            guard let data = try? encoder.encode(series) else { return nil }
            return Self(series: series, id: series.id, payload: data)
        }
    }

    @concurrent static func prepare(_ values: [Series]) async -> [Self] {
        encode(values)
    }
}

extension AppState {
    func cacheSeriesForSystemIntegration(_ values: [Series]) {
        guard !values.isEmpty,
              let changed = saveCatalogRows(CatalogCacheRow.encode(values)[...], at: .now) else { return }
        didCacheSeries(values, changedSystemSeries: changed)
    }

    /// Keep the same context as detail edits and device resets. Give rendering
    /// a chance between small transactions rather than occupying an entire
    /// frame (or several) when a server returns a large page.
    func cacheCatalogPage(_ values: [Series]) async {
        guard !values.isEmpty else { return }
        let connection = catalogConnectionID
        let received = Date.now
        var remaining = await CatalogCacheRow.prepare(values)[...]
        var changed = false
        var saved = false
        while !remaining.isEmpty {
            guard !Task.isCancelled, connection == catalogConnectionID else { break }
            let batch = remaining.prefix(20)
            if let updated = saveCatalogRows(batch, at: received) {
                changed = changed || updated
                saved = true
            }
            remaining = remaining.dropFirst(batch.count)
            if !remaining.isEmpty { await Task.yield() }
        }
        if saved, connection == catalogConnectionID { didCacheSeries(values, changedSystemSeries: changed) }
    }

    private func saveCatalogRows(_ rows: ArraySlice<CatalogCacheRow>, at cachedAt: Date) -> Bool? {
        let context = modelContainer.mainContext
        let ids = rows.map(\.id)
        guard let records = try? context.fetch(FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate {
            ids.contains($0.id)
        })) else { return nil }
        var recordsByID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = false
        for row in rows {
            let series = row.series
            if let record = recordsByID[row.id] {
                // A detail or tracker update can arrive during preparation.
                guard record.cachedAt <= cachedAt else { continue }
                if record.title != series.title {
                    record.title = series.title
                    changed = true
                }
                if record.libraryID != series.libraryID { record.libraryID = series.libraryID }
                record.payload = row.payload
                record.cachedAt = cachedAt
            } else {
                let record = CachedSeriesRecord(series: series, encoded: row.payload)
                record.cachedAt = cachedAt
                context.insert(record)
                recordsByID[row.id] = record
                changed = true
            }
        }
        guard (try? context.save()) != nil else { return nil }
        return changed
    }

    private func didCacheSeries(_ values: [Series], changedSystemSeries: Bool) {
        if changedSystemSeries {
            hasLoadedSystemSeriesSummaries = false
            scheduleSystemIntegrationSnapshot(reindexSeries: true)
        }
        if let activeProfile,
           values.contains(where: {
               $0.key.serverID == activeProfile.id && $0.libraryContentType == .manga
           }) {
            // The scanner persists per-series revisions, so catalog refreshes
            // wake only new, changed, retryable, or explicitly rescanned work.
            Task { [weak self] in await self?.scanTrackerLibrary() }
        }
    }

    func recordReadingAdvance(
        book: Book,
        seriesTitle: String,
        from previousPosition: Int,
        to position: Int,
        at date: Date = .now,
        calendar: Calendar = .current
    ) {
        let pages = position - previousPosition
        guard pages > 0 else { return }
        updateOwnReadingBucket(at: date, calendar: calendar) { bucket in
            ReadingStatisticsPolicy.record(
                pages: pages,
                seconds: 0,
                book: Self.readingTally(book: book, seriesTitle: seriesTitle, pages: pages, seconds: 0),
                hour: calendar.component(.hour, from: date),
                into: &bucket,
                at: date
            )
        }
    }

    /// Adds words read in the EPUB reader. Each device shows them as pages
    /// laid out with its own reader settings.
    func recordBookReading(
        book: Book,
        seriesTitle: String,
        words: Int,
        at date: Date = .now,
        calendar: Calendar = .current
    ) {
        guard words > 0 else { return }
        updateOwnReadingBucket(at: date, calendar: calendar) { bucket in
            ReadingStatisticsPolicy.record(
                pages: 0,
                words: words,
                seconds: 0,
                book: Self.readingTally(book: book, seriesTitle: seriesTitle, pages: 0, seconds: 0, words: words),
                hour: calendar.component(.hour, from: date),
                into: &bucket,
                at: date
            )
        }
    }

    /// Counts reading time while a reader reports positions. Gaps longer
    /// than `ReadingTimeMeter.idleLimit` count only up to the limit.
    /// `isText` marks the EPUB reader, whose time counts under Books.
    func noteReadingActivity(
        book: Book,
        seriesTitle: String,
        isText: Bool = false,
        at date: Date = .now,
        calendar: Calendar = .current
    ) {
        for flush in readingTimeMeter.note(book: book, seriesTitle: seriesTitle, isText: isText, at: date, calendar: calendar) {
            recordReadingTime(flush, calendar: calendar)
        }
    }

    /// Saves the reading time counted so far; called when a reader closes or
    /// the app leaves the foreground.
    func endReadingSession(at date: Date = .now, calendar: Calendar = .current) {
        if let flush = readingTimeMeter.end(at: date) {
            recordReadingTime(flush, calendar: calendar)
        }
    }

    private func recordReadingTime(_ flush: ReadingTimeMeter.Flush, calendar: Calendar) {
        guard flush.seconds > 0 else { return }
        let date = flush.date
        updateOwnReadingBucket(at: date, calendar: calendar) { bucket in
            ReadingStatisticsPolicy.record(
                pages: 0,
                seconds: flush.seconds,
                book: Self.readingTally(book: flush.book, seriesTitle: flush.seriesTitle, pages: 0,
                                        seconds: flush.seconds, words: flush.isText ? 0 : nil),
                hour: nil,
                into: &bucket,
                at: date
            )
        }
    }

    private static func readingTally(book: Book, seriesTitle: String, pages: Int, seconds: Int, words: Int? = nil) -> ReadingBookTally {
        ReadingBookTally(
            serverID: book.key.serverID.description,
            seriesID: book.seriesKey.remoteID,
            bookID: book.key.remoteID,
            seriesTitle: seriesTitle,
            bookTitle: book.displayTitle,
            pages: pages,
            seconds: seconds,
            words: words
        )
    }

    private func updateOwnReadingBucket(
        at date: Date,
        calendar: Calendar,
        _ update: (inout ReadingStatisticsBucket) -> Void
    ) {
        let day = calendar.startOfDay(for: date)
        let deviceID = installationDeviceID
        let id = ReadingStatisticsPolicy.bucketID(day: day, deviceID: deviceID)
        // Builds up to 176 copied other devices' buckets from the Keychain
        // mirror into the CloudKit store, so this device's bucket can arrive
        // back as a duplicate record. Count on from the largest copy and keep
        // one record; adding to a stale copy would lose this device's pages.
        let (record, stored) = singleStatisticsRecord(id: id)
        var bucket = ReadingStatisticsPolicy.ownBucket(
            stored: stored,
            inMemory: readingStatisticsBuckets.first { $0.id == id },
            id: id,
            day: day,
            deviceID: deviceID,
            now: date
        )
        update(&bucket)
        saveStatisticsBucket(bucket, record: record)
    }

    /// The preferred copy of a statistics record; deletes the others.
    private func singleStatisticsRecord(id: String) -> (PreferenceRecord?, ReadingStatisticsBucket?) {
        let context = modelContainer.mainContext
        let records = (try? context.fetch(FetchDescriptor<PreferenceRecord>(predicate: #Predicate { $0.id == id }))) ?? []
        var kept: (PreferenceRecord, ReadingStatisticsBucket?)?
        for record in records {
            let bucket = try? JSONDecoder().decode(ReadingStatisticsBucket.self, from: record.encodedPreferences)
            guard let current = kept else { kept = (record, bucket); continue }
            let better: Bool
            switch (bucket, current.1) {
            case let (candidate?, existing?): better = ReadingStatisticsPolicy.prefers(candidate, over: existing)
            case (.some, nil): better = true
            default: better = false
            }
            if better {
                context.delete(current.0)
                kept = (record, bucket)
            } else {
                context.delete(record)
            }
        }
        return (kept?.0, kept?.1)
    }

    private func saveStatisticsBucket(_ bucket: ReadingStatisticsBucket, record: PreferenceRecord?) {
        let context = modelContainer.mainContext
        let encoded = (try? JSONEncoder().encode(bucket)) ?? Data()
        if let record {
            record.encodedPreferences = encoded
            record.modifiedAt = bucket.modifiedAt
        } else {
            let record = PreferenceRecord(id: bucket.id, encodedValue: encoded)
            record.modifiedAt = bucket.modifiedAt
            context.insert(record)
        }
        do { try saveReadingStatisticsContext(context) }
        catch { return } // Keep the pending model change for the next automatic save.
        // The bucket just saved is authoritative here, even when an edit
        // shares the previous edit's timestamp.
        // A page turn normally changes today's existing bucket. Its sort
        // fields are fixed, so only a new day/device needs a full merge.
        if let index = readingStatisticsBuckets.firstIndex(where: { $0.id == bucket.id }),
           readingStatisticsBuckets[index].day == bucket.day,
           readingStatisticsBuckets[index].deviceID == bucket.deviceID {
            readingStatisticsBuckets[index] = bucket
        } else {
            readingStatisticsBuckets = ReadingStatisticsPolicy.merge(
                readingStatisticsBuckets.filter { $0.id != bucket.id }, [bucket]
            )
        }
        scheduleReadingStatisticsMirror()
        scheduleSystemIntegrationSnapshot()
    }

    // MARK: Editing

    /// Makes a day's total `pages` of one kind (`.images` or `.books`),
    /// whatever was recorded. Reading recorded on that day later still adds
    /// to it. Book pages are stored as words at this device's page size.
    func setReadingTotal(
        _ pages: Int, on day: Date, kind: ReadingScope = .images,
        at date: Date = .now, calendar: Calendar = .current
    ) throws {
        try prepareManualStatisticsEdit()
        let start = calendar.startOfDay(for: day)
        let current = readingHistory(scope: kind, calendar: calendar).day(start)
        try saveReadingAdjustment(kind: kind, total: max(0, pages), current: current, on: start, at: date)
    }

    /// Adds (or with a negative value removes) pages of one kind from a
    /// day's total, never taking it below zero.
    func adjustReading(
        by pages: Int, on day: Date, kind: ReadingScope = .images,
        at date: Date = .now, calendar: Calendar = .current
    ) throws {
        try prepareManualStatisticsEdit()
        let start = calendar.startOfDay(for: day)
        let current = readingHistory(scope: kind, calendar: calendar).day(start)
        try saveReadingAdjustment(kind: kind, total: max(0, current.pages + pages), current: current, on: start, at: date)
    }

    /// Removes a day's manual edits of one kind (or with `.all` both),
    /// returning it to what was recorded.
    func resetReadingAdjustment(
        on day: Date, kind: ReadingScope = .all,
        at date: Date = .now, calendar: Calendar = .current
    ) throws {
        try prepareManualStatisticsEdit()
        let start = calendar.startOfDay(for: day)
        let current = readingHistory(calendar: calendar).day(start)
        try saveReadingAdjustment(
            pages: kind == .books ? current.imagePageAdjustment : 0,
            words: kind == .images ? current.wordAdjustment : 0,
            on: start, at: date
        )
    }

    /// One adjustment record holds both kinds' edits; editing one keeps the
    /// other's.
    private func saveReadingAdjustment(
        kind: ReadingScope, total: Int, current: ReadingDay, on day: Date, at date: Date
    ) throws {
        if kind == .books {
            let words = Int((Double(total) * readingWordsPerPage).rounded())
            try saveReadingAdjustment(
                pages: current.imagePageAdjustment, words: words - current.recordedWords, on: day, at: date
            )
        } else {
            try saveReadingAdjustment(
                pages: total - current.recordedImagePages, words: current.wordAdjustment, on: day, at: date
            )
        }
    }

    /// Automatic save failures retain pending model changes. Commit those
    /// first so an explicit total is based on every prior reading advance.
    /// On failure leave them pending and let the editor present the error.
    private func prepareManualStatisticsEdit() throws {
        let context = modelContainer.mainContext
        if context.hasChanges { try saveReadingStatisticsContext(context) }
        // Another operation may already have saved the retained model change.
        // Always refresh the baseline, even when this context is now clean.
        refreshReadingStatisticsBuckets()
    }

    private func saveReadingAdjustment(pages: Int, words: Int, on day: Date, at date: Date) throws {
        let id = ReadingStatisticsPolicy.adjustmentID(day: day)
        let bucket = ReadingStatisticsBucket(
            id: id,
            day: day,
            deviceID: ReadingStatisticsPolicy.adjustmentDeviceID,
            pages: pages,
            modifiedAt: date,
            words: words == 0 ? nil : words
        )
        try persistManualStatistics(id: id, encoded: JSONEncoder().encode(bucket), at: date)
        readingStatisticsBuckets = ReadingStatisticsPolicy.merge(
            readingStatisticsBuckets.filter { $0.id != id }, [bucket]
        )
        scheduleReadingStatisticsMirror()
        scheduleSystemIntegrationSnapshot()
    }

    /// Isolate manual edits so a failed save can roll back safely without
    /// discarding unrelated pending changes in the app's main context.
    private func persistManualStatistics(id: String, encoded: Data, at date: Date) throws {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        do {
            let records = try context.fetch(FetchDescriptor<PreferenceRecord>(predicate: #Predicate { $0.id == id }))
            if let record = records.max(by: { $0.modifiedAt < $1.modifiedAt }) {
                records.filter { $0 !== record }.forEach(context.delete)
                record.encodedPreferences = encoded
                record.modifiedAt = date
            } else {
                let record = PreferenceRecord(id: id, encodedValue: encoded)
                record.modifiedAt = date
                context.insert(record)
            }
            try saveReadingStatisticsContext(context)
        } catch {
            context.rollback()
            throw error
        }
    }

    // MARK: Goal

    func setReadingGoal(_ pagesPerDay: Int, at date: Date = .now) throws {
        try prepareManualStatisticsEdit()
        let goal = ReadingGoal(pagesPerDay: max(0, pagesPerDay))
        try persistManualStatistics(id: ReadingGoal.recordID, encoded: JSONEncoder().encode(goal), at: date)
        readingGoal = goal
        scheduleSystemIntegrationSnapshot()
    }

    // MARK: Reading

    func readingStatistics(
        now: Date = .now,
        calendar: Calendar = .current
    ) -> ReadingStatistics {
        ReadingStatisticsPolicy.statistics(
            from: readingStatisticsBuckets,
            goal: readingGoal.pagesPerDay,
            wordsPerPage: readingWordsPerPage,
            now: now,
            calendar: calendar
        )
    }

    func readingHistory(scope: ReadingScope = .all, calendar: Calendar = .current) -> ReadingHistory {
        ReadingHistory(
            buckets: readingStatisticsBuckets, calendar: calendar,
            scope: scope, wordsPerPage: readingWordsPerPage
        )
    }

    /// Words in one EPUB page on this device, from its EPUB reader defaults
    /// and screen. Unit tests use the fixed fallback.
    var readingWordsPerPage: Double {
        guard !Self.isRunningUnitTests else { return EPUBPageEstimate.fallbackWordsPerPage }
        return EPUBPageEstimate.current(preferences: epubReaderPreferences()).wordsPerPage
    }

    func refreshReadingStatisticsBuckets() {
        // Manual edits use an isolated context; read durable records rather
        // than potentially cached models from the main context.
        let context = ModelContext(modelContainer)
        let records = (try? context.fetch(FetchDescriptor<PreferenceRecord>())) ?? []
        let buckets = records
            .filter { $0.id.hasPrefix(ReadingStatisticsPolicy.recordPrefix) }
            .compactMap { try? JSONDecoder().decode(ReadingStatisticsBucket.self, from: $0.encodedPreferences) }
        // Statistics are never erased, so keep buckets already read from the
        // Keychain mirror; the store alone holds only what CloudKit imported.
        let merged = ReadingStatisticsPolicy.merge(readingStatisticsBuckets, buckets + Self.sampleStatisticsIfRequested())
        if merged != readingStatisticsBuckets { readingStatisticsBuckets = merged }
        let goal = records
            .filter { $0.id == ReadingGoal.recordID }
            .max { $0.modifiedAt < $1.modifiedAt }
            .flatMap { try? JSONDecoder().decode(ReadingGoal.self, from: $0.encodedPreferences) }
        if let goal, goal != readingGoal { readingGoal = goal }
    }

    /// Keep a compact second path for recent totals when Keychain delivery
    /// stalls. Never mirror book titles or hourly detail, or seed an empty store.
    @discardableResult
    func reconcileRecentStatistics(publish: Bool, force: Bool = false) -> Bool {
        guard !Self.usesSampleStatistics, let store = readerSettingsCloud else { return true }
        let key = "readingStatistics.recent.v1"
        let data = store.data(forKey: key)
        let remote = data.flatMap { try? PropertyListDecoder().decode([ReadingStatisticsBucket].self, from: $0) }
        guard data == nil || remote != nil else { return false }
        let merged = ReadingStatisticsPolicy.merge(readingStatisticsBuckets, remote ?? [])
        if merged != readingStatisticsBuckets { readingStatisticsBuckets = merged }
        guard publish else { return true }
        let recent = ReadingStatisticsPolicy.mirrorCopy(ReadingStatisticsPolicy.merge(
            [], merged, retainingDays: ReadingStatisticsPolicy.mirrorRetentionDays
        ))
        guard !recent.isEmpty, force || recent != remote else { return true }
        // Reserve space for the existing 950 KB reader settings allowance.
        guard let encoded = try? PropertyListEncoder().encode(recent), encoded.count <= 64_000 else { return false }
        store.set(encoded, forKey: key)
        return true
    }

    @discardableResult
    func reconcileReadingStatisticsMirror(force: Bool = false) async -> Bool {
        refreshReadingStatisticsBuckets()
        reconcileRecentStatistics(publish: false)
        defer {
            if force { refreshSystemIntegrationSnapshot() }
            else { scheduleSystemIntegrationSnapshot(delay: .zero) }
        }
        do {
            let remote = try await readingStatisticsMirror()
            let merged = ReadingStatisticsPolicy.merge(
                readingStatisticsBuckets,
                remote?.buckets ?? []
            )
            // Other devices' buckets from the mirror stay in memory: the
            // mirror is synchronized and durable itself. Builds up to 176
            // wrote them into the CloudKit store, creating duplicates of the
            // owning device's bucket. Each device stores only its own.
            if merged != readingStatisticsBuckets { readingStatisticsBuckets = merged }
            guard !Self.usesSampleStatistics else { return true }
            try await saveReadingStatisticsMirror(merged, replacing: remote, force: force)
        } catch {
            reconcileRecentStatistics(publish: true, force: force)
            return false
        }
        return reconcileRecentStatistics(publish: true, force: force)
    }

    /// Explicit flushes, including backgrounding, must finish before the
    /// caller returns. All routine foreground updates use the async path.
    func refreshSystemIntegrationSnapshot(reindexSeries: Bool = false) {
        guard !Self.isRunningUnitTests else { return }
        systemSnapshotRefreshTask?.cancel()
        systemSnapshotRefreshTask = nil
        let shouldReindex = reindexSeries || systemSnapshotNeedsReindex
        let result = snapshotInput(reindexSeries: shouldReindex).build()
        publishSystemIntegrationSnapshot(result, reindexSeries: shouldReindex)
    }

    func scheduleSystemIntegrationSnapshot(reindexSeries: Bool = false, delay: Duration = .seconds(1)) {
        guard !Self.isRunningUnitTests else { return }
        systemSnapshotNeedsReindex = systemSnapshotNeedsReindex || reindexSeries
        systemSnapshotRefreshTask?.cancel()
        systemSnapshotRefreshTask = Task(priority: .utility) { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, let self else { return }
            let shouldReindex = systemSnapshotNeedsReindex
            let result = await snapshotInput(reindexSeries: shouldReindex).prepare()
            // A newer edit, reset or synchronous background flush wins.
            // Keep reindex intent pending until a snapshot actually commits.
            guard !Task.isCancelled else { return }
            systemSnapshotRefreshTask = nil
            publishSystemIntegrationSnapshot(result, reindexSeries: shouldReindex)
        }
    }

    private func snapshotInput(reindexSeries: Bool) -> SystemSnapshotInput {
        SystemSnapshotInput(
            container: modelContainer,
            catalog: reindexSeries || !hasLoadedSystemSeriesSummaries ? nil : systemSeriesSummaries,
            retired: retiredServerIDs,
            activities: recentBookActivities,
            rail: widgetContinueReadingItems(),
            buckets: readingStatisticsBuckets,
            goal: readingGoal.pagesPerDay,
            wordsPerPage: readingWordsPerPage
        )
    }

    private func publishSystemIntegrationSnapshot(_ result: SystemSnapshotInput.Output, reindexSeries: Bool) {
        systemSnapshotNeedsReindex = false
        systemSeriesSummaries = result.catalog
        hasLoadedSystemSeriesSummaries = true
        let snapshot = result.snapshot
        if let encoded = result.encoded { TsundokuSharedStore.saveEncodedSnapshot(encoded) }
        TsundokuAppShortcuts.updateAppShortcutParameters()
        WidgetCenter.shared.reloadAllTimelines()

        if reindexSeries {
            let entities = snapshot.series.map(SeriesAppEntity.init)
            systemSearchIndexTask?.cancel()
            systemSearchIndexTask = Task {
                do {
                    try await CSSearchableIndex.default().deleteAppEntities(ofType: SeriesAppEntity.self)
                    try Task.checkCancellation()
                    try await CSSearchableIndex.default().indexAppEntities(entities)
                } catch {
                    // A newer catalog publication supersedes this indexing pass;
                    // transient Spotlight failures retry on the next refresh.
                }
            }
        }
    }

    private func scheduleReadingStatisticsMirror() {
        guard !Self.isRunningUnitTests, !Self.usesSampleStatistics else { return }
        readingStatisticsMirrorTask?.cancel()
        readingStatisticsMirrorTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            readingStatisticsMirrorTask = nil
            await saveReadingStatisticsMirror()
        }
    }

    func flushReadingStatisticsMirror() {
        guard !Self.isRunningUnitTests, readingStatisticsMirrorTask != nil else { return }
        readingStatisticsMirrorTask?.cancel()
        readingStatisticsMirrorTask = nil
        Task { [weak self] in
            guard let self else { return }
            await saveReadingStatisticsMirror()
        }
    }

    private func saveReadingStatisticsMirror() async {
        reconcileRecentStatistics(publish: true)
        do {
            let remote = try await readingStatisticsMirror()
            let merged = ReadingStatisticsPolicy.merge(remote?.buckets ?? [], readingStatisticsBuckets)
            try await saveReadingStatisticsMirror(merged, replacing: remote)
        } catch {
            // Best effort; foreground reconciliation retries it.
        }
    }

    private func readingStatisticsMirror() async throws -> ReadingStatisticsSyncSnapshot? {
        try await credentials.value(kind: .readingStatistics, account: "default")
            .flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONDecoder().decode(ReadingStatisticsSyncSnapshot.self, from: $0) }
    }

    /// Writes the recent days to the Keychain mirror when they changed.
    private func saveReadingStatisticsMirror(
        _ buckets: [ReadingStatisticsBucket],
        replacing remote: ReadingStatisticsSyncSnapshot?,
        force: Bool = false
    ) async throws {
        let recent = ReadingStatisticsPolicy.mirrorCopy(ReadingStatisticsPolicy.merge(
            [], buckets, retainingDays: ReadingStatisticsPolicy.mirrorRetentionDays
        ))
        guard !recent.isEmpty, force || recent != remote?.buckets else { return }
        try await saveReadingStatisticsSnapshot(ReadingStatisticsSyncSnapshot(buckets: recent, modifiedAt: .now))
    }

    private func saveReadingStatisticsSnapshot(_ snapshot: ReadingStatisticsSyncSnapshot) async throws {
        let data = try JSONEncoder().encode(snapshot)
        guard let value = String(data: data, encoding: .utf8) else { return }
        try await credentials.save(value, kind: .readingStatistics, account: "default")
    }
}

extension AppState {
    #if DEBUG
    /// Simulator UI checks only (`-sampleReadingStatistics`): a year of
    /// sample reading kept in memory, never saved or mirrored.
    static let usesSampleStatistics = ProcessInfo.processInfo.arguments.contains("-sampleReadingStatistics")

    static func sampleStatistics(now: Date = .now, calendar: Calendar = .current) -> [ReadingStatisticsBucket] {
        let titles = [("Sample Manga", "Volume 3"), ("Sample Comic", "Issue 12"), ("Sample Novel", "Part 1")]
        let today = calendar.startOfDay(for: now)
        return (1...400).compactMap { offset -> ReadingStatisticsBucket? in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            // Deterministic pseudo-random reading, with quiet stretches.
            let seed = (offset * 7_919) % 101
            guard seed % 4 != 0 else { return nil }
            let pages = 5 + (seed * 37) % 90
            let title = titles[seed % titles.count]
            let id = ReadingStatisticsPolicy.bucketID(day: day, deviceID: "sample")
            // The novel is an EPUB: its reading is words, about 250 a page.
            if seed % titles.count == 2 {
                let words = pages * 250
                return ReadingStatisticsBucket(
                    id: id, day: day, deviceID: "sample", pages: 0, modifiedAt: day,
                    seconds: pages * 80,
                    books: ["sample:2": ReadingBookTally(
                        serverID: "sample", seriesID: title.0, bookID: "2",
                        seriesTitle: title.0, bookTitle: title.1, pages: 0, seconds: pages * 80, words: words
                    )],
                    words: words,
                    hourlyWords: [String(21 + seed % 3): words],
                    bookSeconds: pages * 80
                )
            }
            return ReadingStatisticsBucket(
                id: id, day: day, deviceID: "sample", pages: pages, modifiedAt: day,
                seconds: pages * 50,
                hourlyPages: [String(19 + seed % 4): pages],
                books: ["sample:\(seed % 3)": ReadingBookTally(
                    serverID: "sample", seriesID: title.0, bookID: "\(seed % 3)",
                    seriesTitle: title.0, bookTitle: title.1, pages: pages, seconds: pages * 50
                )]
            )
        }
    }

    static func sampleStatisticsIfRequested() -> [ReadingStatisticsBucket] {
        usesSampleStatistics ? sampleStatistics() : []
    }
    #else
    static let usesSampleStatistics = false
    static func sampleStatisticsIfRequested() -> [ReadingStatisticsBucket] { [] }
    #endif
}
