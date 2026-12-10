import AppIntents
import CoreSpotlight
import Foundation
import SwiftData
import WidgetKit

struct ReadingStatisticsBucket: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let day: Date
    let deviceID: String
    var pages: Int
    var modifiedAt: Date
}

struct ReadingStatisticsSyncSnapshot: Codable, Equatable, Sendable {
    var version = 1
    let buckets: [ReadingStatisticsBucket]
    let modifiedAt: Date
}

enum ReadingStatisticsPolicy {
    static let recordPrefix = "readingStatistics.v1."

    static func bucketID(day: Date, deviceID: String) -> String {
        "\(recordPrefix)\(Int(day.timeIntervalSince1970)).\(deviceID)"
    }

    static func merge(
        _ lhs: [ReadingStatisticsBucket],
        _ rhs: [ReadingStatisticsBucket],
        retainingDays: Int = 32,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [ReadingStatisticsBucket] {
        let cutoff = calendar.date(byAdding: .day, value: -retainingDays, to: calendar.startOfDay(for: now))
            ?? .distantPast
        var selected: [String: ReadingStatisticsBucket] = [:]
        for bucket in lhs + rhs where bucket.day >= cutoff {
            guard let existing = selected[bucket.id] else {
                selected[bucket.id] = bucket
                continue
            }
            if bucket.pages > existing.pages ||
                (bucket.pages == existing.pages && bucket.modifiedAt > existing.modifiedAt) {
                selected[bucket.id] = bucket
            }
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
        return candidates.max { $0.pages < $1.pages }
            ?? ReadingStatisticsBucket(id: id, day: day, deviceID: deviceID, pages: 0, modifiedAt: now)
    }

    static func statistics(
        from buckets: [ReadingStatisticsBucket],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> ReadingStatistics {
        let today = calendar.startOfDay(for: now)
        let week = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? today
        let pagesByDay = Dictionary(grouping: buckets, by: { calendar.startOfDay(for: $0.day) })
            .mapValues { values in values.reduce(0) { $0 + $1.pages } }
        let currentWeek = (0..<7).compactMap { offset -> DailyReadingStatistics? in
            guard let day = calendar.date(byAdding: .day, value: offset, to: week) else { return nil }
            let normalizedDay = calendar.startOfDay(for: day)
            return DailyReadingStatistics(date: normalizedDay, pages: pagesByDay[normalizedDay] ?? 0)
        }
        return ReadingStatistics(
            pagesToday: buckets.lazy.filter { $0.day >= today }.reduce(0) { $0 + $1.pages },
            pagesThisWeek: currentWeek.reduce(0) { $0 + $1.pages },
            currentWeek: currentWeek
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

extension AppState {
    func cacheSeriesForSystemIntegration(_ values: [Series]) {
        guard !values.isEmpty else { return }
        let context = modelContainer.mainContext
        let ids = values.map(\.id)
        let records = (try? context.fetch(FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate {
            ids.contains($0.id)
        }))) ?? []
        var recordsByID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var changedSystemSeries = false
        let cachedAt = Date.now

        for series in values {
            guard let payload = try? JSONEncoder().encode(series) else { continue }
            if let record = recordsByID[series.id] {
                changedSystemSeries = changedSystemSeries ||
                    record.serverID != series.key.serverID.description ||
                    record.remoteID != series.key.remoteID ||
                    record.title != series.title
                record.serverID = series.key.serverID.description
                record.remoteID = series.key.remoteID
                record.payload = payload
                record.libraryID = series.libraryID
                record.title = series.title
                record.cachedAt = cachedAt
            } else {
                let record = CachedSeriesRecord(series: series)
                record.cachedAt = cachedAt
                context.insert(record)
                recordsByID[series.id] = record
                changedSystemSeries = true
            }
        }
        guard (try? context.save()) != nil else { return }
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
        let day = calendar.startOfDay(for: date)
        let deviceID = installationDeviceID
        let id = ReadingStatisticsPolicy.bucketID(day: day, deviceID: deviceID)
        let context = modelContainer.mainContext
        let descriptor = FetchDescriptor<PreferenceRecord>(predicate: #Predicate { $0.id == id })
        // Builds up to 176 copied other devices' buckets from the Keychain
        // mirror into the CloudKit store, so this device's bucket can arrive
        // back as a duplicate record. Count on from the largest copy and keep
        // one record; adding to a stale copy would lose this device's pages.
        let records = (try? context.fetch(descriptor)) ?? []
        let decoded = records.map {
            ($0, try? JSONDecoder().decode(ReadingStatisticsBucket.self, from: $0.encodedPreferences))
        }
        let newest = decoded.max { ($0.1?.pages ?? -1) < ($1.1?.pages ?? -1) }
        let existingRecord = newest?.0
        for (record, _) in decoded where record !== existingRecord { context.delete(record) }
        var bucket = ReadingStatisticsPolicy.ownBucket(
            stored: newest?.1,
            inMemory: readingStatisticsBuckets.first { $0.id == id },
            id: id,
            day: day,
            deviceID: deviceID,
            now: date
        )
        bucket.pages += pages
        bucket.modifiedAt = date
        let encoded = (try? JSONEncoder().encode(bucket)) ?? Data()
        if let existingRecord {
            existingRecord.encodedPreferences = encoded
            existingRecord.modifiedAt = date
        } else {
            let record = PreferenceRecord(id: id, encodedValue: encoded)
            record.modifiedAt = date
            context.insert(record)
        }
        try? context.save()

        readingStatisticsBuckets = ReadingStatisticsPolicy.merge(
            readingStatisticsBuckets,
            [bucket],
            now: date,
            calendar: calendar
        )
        scheduleReadingStatisticsMirror()
        scheduleSystemIntegrationSnapshot()
    }

    func readingStatistics(
        now: Date = .now,
        calendar: Calendar = .current
    ) -> ReadingStatistics {
        ReadingStatisticsPolicy.statistics(
            from: readingStatisticsBuckets,
            now: now,
            calendar: calendar
        )
    }

    func refreshReadingStatisticsBuckets() {
        let records = (try? modelContainer.mainContext.fetch(FetchDescriptor<PreferenceRecord>())) ?? []
        let buckets = records
            .filter { $0.id.hasPrefix(ReadingStatisticsPolicy.recordPrefix) }
            .compactMap { try? JSONDecoder().decode(ReadingStatisticsBucket.self, from: $0.encodedPreferences) }
        // Statistics are never erased, so keep buckets already read from the
        // Keychain mirror; the store alone holds only what CloudKit imported.
        readingStatisticsBuckets = ReadingStatisticsPolicy.merge(readingStatisticsBuckets, buckets)
    }

    func reconcileReadingStatisticsMirror() async {
        refreshReadingStatisticsBuckets()
        do {
            let remote: ReadingStatisticsSyncSnapshot? = try await credentials.value(
                kind: .readingStatistics,
                account: "default"
            )
            .flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONDecoder().decode(ReadingStatisticsSyncSnapshot.self, from: $0) }
            let merged = ReadingStatisticsPolicy.merge(
                readingStatisticsBuckets,
                remote?.buckets ?? []
            )
            // Other devices' buckets from the mirror stay in memory: the
            // mirror is synchronized and durable itself. Builds up to 176
            // wrote them into the CloudKit store, creating duplicates of the
            // owning device's bucket. Each device stores only its own.
            readingStatisticsBuckets = merged
            let snapshot = ReadingStatisticsSyncSnapshot(buckets: merged, modifiedAt: .now)
            if !merged.isEmpty, merged != remote?.buckets {
                try await saveReadingStatisticsSnapshot(snapshot)
            }
        } catch {
            // CloudKit-backed preference buckets remain the source of truth.
        }
        refreshSystemIntegrationSnapshot()
    }

    func refreshSystemIntegrationSnapshot(reindexSeries: Bool = false) {
        guard !Self.isRunningUnitTests else { return }
        systemSnapshotRefreshTask?.cancel()
        systemSnapshotRefreshTask = nil
        let shouldReindex = reindexSeries || systemSnapshotNeedsReindex
        systemSnapshotNeedsReindex = false
        publishSystemIntegrationSnapshot(reindexSeries: shouldReindex)
    }

    func scheduleSystemIntegrationSnapshot(reindexSeries: Bool = false) {
        guard !Self.isRunningUnitTests else { return }
        systemSnapshotNeedsReindex = systemSnapshotNeedsReindex || reindexSeries
        systemSnapshotRefreshTask?.cancel()
        systemSnapshotRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            let shouldReindex = systemSnapshotNeedsReindex
            systemSnapshotNeedsReindex = false
            systemSnapshotRefreshTask = nil
            publishSystemIntegrationSnapshot(reindexSeries: shouldReindex)
        }
    }

    private func publishSystemIntegrationSnapshot(reindexSeries: Bool) {
        if reindexSeries || !hasLoadedSystemSeriesSummaries {
            let records = (try? modelContainer.mainContext.fetch(
                FetchDescriptor<CachedSeriesRecord>(sortBy: [SortDescriptor(\.title)])
            )) ?? []
            var summariesByID: [String: SystemSeriesSummary] = [:]
            for record in records {
                let summary = SystemSeriesSummary(
                    serverID: record.serverID,
                    seriesID: record.remoteID,
                    title: record.title
                )
                summariesByID[summary.id] = summary
            }
            systemSeriesSummaries = summariesByID.values.sorted(by: SystemSnapshotPolicy.seriesSort)
            hasLoadedSystemSeriesSummaries = true
        }
        let snapshot = SystemSnapshotPolicy.makeSnapshot(
            catalogSeries: systemSeriesSummaries.filter { !retiredServerIDs.contains($0.serverID) },
            recentActivities: recentBookActivities.filter { !retiredServerIDs.contains($0.serverID) },
            continueReading: widgetContinueReadingItems(),
            statistics: readingStatistics()
        )
        TsundokuSharedStore.saveSnapshot(snapshot)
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
        guard !Self.isRunningUnitTests else { return }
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
        do {
            let remote: ReadingStatisticsSyncSnapshot? = try await credentials.value(
                kind: .readingStatistics,
                account: "default"
            )
            .flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONDecoder().decode(ReadingStatisticsSyncSnapshot.self, from: $0) }
            let merged = ReadingStatisticsPolicy.merge(
                remote?.buckets ?? [],
                readingStatisticsBuckets
            )
            let snapshot = ReadingStatisticsSyncSnapshot(buckets: merged, modifiedAt: .now)
            if !merged.isEmpty, merged != remote?.buckets {
                try await saveReadingStatisticsSnapshot(snapshot)
            }
        } catch {
            // Best effort; foreground reconciliation retries it.
        }
    }

    private func saveReadingStatisticsSnapshot(_ snapshot: ReadingStatisticsSyncSnapshot) async throws {
        let data = try JSONEncoder().encode(snapshot)
        guard let value = String(data: data, encoding: .utf8) else { return }
        try await credentials.save(value, kind: .readingStatistics, account: "default")
    }
}
