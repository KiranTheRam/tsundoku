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
    /// How long a rail resolved for the same series is reused before Kavita
    /// is asked again. Reading on this device updates the items at once.
    static let refreshInterval: TimeInterval = 5 * 60
    static let storageKey = "tsundoku.system.continue-reading-rail.v1"

    static func signature(_ rail: [WidgetRailSeries]) -> [String] {
        rail.map { "\($0.seriesEntityID):\($0.preferredBookID ?? "")" }
    }

    /// The item for each rail series. With the series' books from Kavita it
    /// is the book the play button opens (the preferred book, else the
    /// latest in-progress one) at its newest page from Kavita or this device.
    /// Without them it is the series' previous item, else this device's
    /// latest book in the series, else the series alone.
    static func items(
        rail: [WidgetRailSeries],
        books: [String: [Book]],
        activities: [HomeBookActivity],
        previous: [SystemResumeItem]
    ) -> [SystemResumeItem] {
        let previousBySeries = Dictionary(
            previous.map { ($0.seriesEntityID, $0) }, uniquingKeysWith: { first, _ in first }
        )
        let newestBySeries = newestActivities(activities, unfinishedOnly: true)
        return rail.prefix(limit).map { entry in
            if let seriesBooks = books[entry.seriesEntityID] {
                let preferred = entry.preferredBookID.flatMap { id in
                    seriesBooks.first { $0.key.remoteID == id }
                }
                guard let book = preferred ?? SeriesBookOrdering.inProgressBook(in: seriesBooks) else {
                    return seriesOnly(entry)
                }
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
                    readAt: readAt
                )
            }
            if let item = previousBySeries[entry.seriesEntityID] { return item }
            if let local = newestBySeries[entry.seriesEntityID] { return item(from: local, title: entry.title) }
            return seriesOnly(entry)
        }
    }

    /// The rail with this device's reading since it was resolved: a newer
    /// position replaces a series' item, and a series started since then
    /// leads the list, as it leads Home's rail.
    static func overlay(
        _ rail: WidgetContinueReadingRail,
        activities: [HomeBookActivity],
        configuredServerIDs: Set<String>
    ) -> [SystemResumeItem] {
        let newestBySeries = newestActivities(activities, unfinishedOnly: false)
        let railSeries = Set(rail.items.map(\.seriesEntityID))
        let items = rail.items.map { item -> SystemResumeItem in
            guard let local = newestBySeries[item.seriesEntityID],
                  local.readAt > item.readAt, !isFinished(local) else { return item }
            return Self.item(from: local, title: item.seriesTitle)
        }
        let started = newestBySeries.values
            .filter { !railSeries.contains("\($0.serverID):series:\($0.seriesID)") }
            .filter { $0.readAt > rail.resolvedAt && !isFinished($0) }
            .sorted { $0.readAt > $1.readAt }
            .map { item(from: $0, title: $0.seriesTitle) }
        return Array((started + items).filter { configuredServerIDs.contains($0.serverID) }.prefix(limit))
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

    private static func item(from activity: HomeBookActivity, title: String) -> SystemResumeItem {
        SystemResumeItem(
            serverID: activity.serverID,
            seriesID: activity.seriesID,
            bookID: activity.bookID,
            seriesTitle: title,
            bookTitle: activity.bookTitle,
            page: activity.page,
            pageCount: activity.pageCount,
            readAt: activity.readAt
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
    /// Called with Home's Continue Reading rail whenever Home finishes
    /// loading it, so the widgets list the same series in the same order.
    func publishWidgetContinueReading(_ series: [Series], preferredBookIDs: [SeriesKey: String]) {
        guard !Self.isRunningUnitTests else { return }
        let rail = series.prefix(WidgetContinueReadingPolicy.limit).map {
            WidgetRailSeries(
                serverID: $0.key.serverID.description,
                seriesID: $0.key.remoteID,
                title: $0.title,
                preferredBookID: preferredBookIDs[$0.key]
            )
        }
        let signature = WidgetContinueReadingPolicy.signature(rail)
        if let current = loadedWidgetContinueReading(), current.signature == signature,
           Date.now.timeIntervalSince(current.resolvedAt) < WidgetContinueReadingPolicy.refreshInterval {
            return
        }
        widgetContinueReadingTask?.cancel()
        widgetContinueReadingTask = Task { [weak self] in
            // Home loads its rail twice in quick succession (cache, then
            // server); resolve only the settled one.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            let clients = rail.compactMap { entry -> (String, String, ServerClient)? in
                guard let serverID = ServerID(string: entry.serverID),
                      let client = client(for: serverID) else { return nil }
                return (entry.seriesEntityID, entry.seriesID, client)
            }
            var books: [String: [Book]] = [:]
            await withTaskGroup(of: (String, [Book]?).self) { group in
                for (key, seriesID, client) in clients {
                    group.addTask { (key, try? await client.allBooks(seriesID: seriesID)) }
                }
                for await (key, value) in group {
                    if let value { books[key] = value }
                }
            }
            guard !Task.isCancelled else { return }
            let resolved = WidgetContinueReadingRail(
                items: WidgetContinueReadingPolicy.items(
                    rail: rail,
                    books: books,
                    activities: recentBookActivities,
                    previous: widgetContinueReading?.items ?? []
                ),
                signature: signature,
                resolvedAt: .now
            )
            widgetContinueReading = resolved
            if let data = try? JSONEncoder().encode(resolved) {
                TsundokuSharedStore.defaults.set(data, forKey: WidgetContinueReadingPolicy.storageKey)
            }
            widgetContinueReadingTask = nil
            refreshSystemIntegrationSnapshot()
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
