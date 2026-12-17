import Foundation

/// One entry of Home's Continue Reading rail, in Home's order, with the
/// book its play button resumes when this device knows it.
struct WidgetRailSeries: Hashable, Sendable {
    let serverID: String
    let seriesID: String
    let title: String
    let preferredBookID: String?

    var seriesEntityID: String { "\(serverID):series:\(seriesID)" }
}

/// Home's Continue Reading rail, resolved to the book and page each play
/// button resumes, so the widgets show what Home shows.
struct WidgetContinueReadingRail: Codable, Equatable, Sendable {
    var items: [SystemResumeItem]
    /// The rail series and preferred books the items were resolved for.
    var signature: [String]
    var resolvedAt: Date
}

enum WidgetContinueReadingPolicy {
    static let limit = 8
    static let storageKey = "tsundoku.system.continue-reading-rail.v1"

    static func signature(_ rail: [WidgetRailSeries]) -> [String] {
        rail.map { "\($0.seriesEntityID):\($0.preferredBookID ?? "")" }
    }

    /// The item for each rail series. With the book Home's card shows, it
    /// is that book (the one its play button opens) at its newest page from
    /// Kavita or this device. Without one it is the series' previous item,
    /// else this device's latest book in the series, else the series alone.
    static func items(
        rail: [WidgetRailSeries],
        resumeBooks: [String: Book],
        activities: [HomeBookActivity],
        previous: [SystemResumeItem]
    ) -> [SystemResumeItem] {
        let previousBySeries = Dictionary(
            previous.map { ($0.seriesEntityID, $0) }, uniquingKeysWith: { first, _ in first }
        )
        let newestBySeries = newestActivities(activities, unfinishedOnly: true)
        return rail.prefix(limit).map { entry in
            if let book = resumeBooks[entry.seriesEntityID] {
                var page = book.readPage ?? 0
                var readAt = book.readProgressModifiedAt ?? .distantPast
                if let local = activities
                    .filter({ $0.serverID == entry.serverID && $0.bookID == book.key.remoteID })
                    .max(by: { $0.readAt < $1.readAt }),
                   local.readAt > readAt {
                    page = local.page
                    readAt = local.readAt
                }
                return SystemResumeItem(
                    serverID: entry.serverID,
                    seriesID: entry.seriesID,
                    bookID: book.key.remoteID,
                    seriesTitle: entry.title,
                    bookTitle: book.displayTitle,
                    page: page,
                    pageCount: book.pageCount,
                    readAt: readAt,
                    bookNumber: book.number,
                    completed: book.completed
                )
            }
            if let item = previousBySeries[entry.seriesEntityID] { return item }
            if let local = newestBySeries[entry.seriesEntityID] { return item(from: local, title: entry.title) }
            return seriesOnly(entry)
        }
    }

    /// The rail with this device's reading since it was resolved: a newer
    /// position replaces a series' item, and every series read since then,
    /// whether already listed or newly started, leads the list newest first,
    /// as it leads Home's rail.
    static func overlay(
        _ rail: WidgetContinueReadingRail,
        activities: [HomeBookActivity],
        configuredServerIDs: Set<String>
    ) -> [SystemResumeItem] {
        let newestBySeries = newestActivities(activities, unfinishedOnly: false)
        let railSeries = Set(rail.items.map(\.seriesEntityID))
        var recent: [SystemResumeItem] = []
        var rest: [SystemResumeItem] = []
        for item in rail.items {
            guard let local = newestBySeries[item.seriesEntityID],
                  local.readAt > item.readAt, !isFinished(local) else {
                rest.append(item)
                continue
            }
            // The same book keeps its number and the server's completion.
            let sameBook = local.bookID == item.bookID
            let updated = Self.item(
                from: local,
                title: item.seriesTitle,
                bookNumber: sameBook ? item.bookNumber : nil,
                completed: sameBook && item.completed == false ? false : nil
            )
            if local.readAt > rail.resolvedAt { recent.append(updated) } else { rest.append(updated) }
        }
        let started = newestBySeries.values
            .filter { !railSeries.contains("\($0.serverID):series:\($0.seriesID)") }
            .filter { $0.readAt > rail.resolvedAt && !isFinished($0) }
            .map { item(from: $0, title: $0.seriesTitle) }
        let leading = (started + recent).sorted { $0.readAt > $1.readAt }
        return Array((leading + rest).filter { configuredServerIDs.contains($0.serverID) }.prefix(limit))
    }

    private static func newestActivities(
        _ activities: [HomeBookActivity], unfinishedOnly: Bool
    ) -> [String: HomeBookActivity] {
        var newest: [String: HomeBookActivity] = [:]
        for activity in activities where !unfinishedOnly || !isFinished(activity) {
            let key = "\(activity.serverID):series:\(activity.seriesID)"
            if (newest[key]?.readAt ?? .distantPast) < activity.readAt { newest[key] = activity }
        }
        return newest
    }

    private static func isFinished(_ activity: HomeBookActivity) -> Bool {
        activity.pageCount > 0 && activity.page >= activity.pageCount
    }

    private static func item(
        from activity: HomeBookActivity,
        title: String,
        bookNumber: String? = nil,
        completed: Bool? = nil
    ) -> SystemResumeItem {
        SystemResumeItem(
            serverID: activity.serverID,
            seriesID: activity.seriesID,
            bookID: activity.bookID,
            seriesTitle: title,
            bookTitle: activity.bookTitle,
            page: activity.page,
            pageCount: activity.pageCount,
            readAt: activity.readAt,
            bookNumber: bookNumber,
            completed: completed
        )
    }

    private static func seriesOnly(_ entry: WidgetRailSeries) -> SystemResumeItem {
        SystemResumeItem(
            serverID: entry.serverID,
            seriesID: entry.seriesID,
            bookID: "",
            seriesTitle: entry.title,
            bookTitle: "",
            page: 0,
            pageCount: 0,
            readAt: .distantPast
        )
    }
}

extension AppState {
    /// Called by Home with its Continue Reading rail and the book each card
    /// shows, so the widgets list the same series in the same order, with the
    /// same book, cover and title. Home already asked Kavita for the books.
    func publishWidgetContinueReading(
        _ series: [Series],
        preferredBookIDs: [SeriesKey: String],
        resumeBooks: [SeriesKey: Book]
    ) {
        guard !Self.isRunningUnitTests else { return }
        let entries = Array(series.prefix(WidgetContinueReadingPolicy.limit))
        let rail = entries.map {
            WidgetRailSeries(
                serverID: $0.key.serverID.description,
                seriesID: $0.key.remoteID,
                title: $0.title,
                preferredBookID: resumeBooks[$0.key]?.key.remoteID ?? preferredBookIDs[$0.key]
            )
        }
        let books = Dictionary(
            entries.compactMap { series in resumeBooks[series.key].map { (series.id, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        widgetContinueReadingTask?.cancel()
        widgetContinueReadingTask = Task { [weak self] in
            // Home publishes its cached books, then the server's, in quick
            // succession; write only the settled rail.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            let current = loadedWidgetContinueReading()
            let items = WidgetContinueReadingPolicy.items(
                rail: rail,
                resumeBooks: books,
                activities: recentBookActivities,
                previous: current?.items ?? []
            )
            if current?.items != items {
                let resolved = WidgetContinueReadingRail(
                    items: items,
                    signature: WidgetContinueReadingPolicy.signature(rail),
                    resolvedAt: .now
                )
                widgetContinueReading = resolved
                if let data = try? JSONEncoder().encode(resolved) {
                    TsundokuSharedStore.defaults.set(data, forKey: WidgetContinueReadingPolicy.storageKey)
                }
                scheduleSystemIntegrationSnapshot(delay: .zero)
            }
            widgetContinueReadingTask = nil
            // The widgets read book covers from the shared cover folder. A
            // newly cached cover reloads their timelines (`PosterCache`).
            for book in books.values {
                guard !Task.isCancelled, let client = client(for: book.key.serverID) else { continue }
                _ = try? await posters.data(for: PosterCache.bookKey(book)) {
                    try await client.bookPosterData(for: book)
                }
            }
        }
    }

    /// The widgets' resume items, or nil before Home has published a rail.
    func widgetContinueReadingItems() -> [SystemResumeItem]? {
        guard let rail = loadedWidgetContinueReading() else { return nil }
        return WidgetContinueReadingPolicy.overlay(
            rail,
            activities: recentBookActivities,
            configuredServerIDs: catalogServerIDs.subtracting(retiredServerIDs)
        )
    }

    func clearWidgetContinueReading() {
        widgetContinueReadingTask?.cancel()
        widgetContinueReadingTask = nil
        widgetContinueReading = nil
        hasLoadedWidgetContinueReading = true
        TsundokuSharedStore.defaults.removeObject(forKey: WidgetContinueReadingPolicy.storageKey)
    }

    private func loadedWidgetContinueReading() -> WidgetContinueReadingRail? {
        if !hasLoadedWidgetContinueReading {
            hasLoadedWidgetContinueReading = true
            widgetContinueReading = TsundokuSharedStore.defaults
                .data(forKey: WidgetContinueReadingPolicy.storageKey)
                .flatMap { try? JSONDecoder().decode(WidgetContinueReadingRail.self, from: $0) }
        }
        return widgetContinueReading
    }
}
