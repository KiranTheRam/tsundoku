import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(AppState.self) private var appState
    @Query(sort: \HistoryRecord.readAt, order: .reverse) private var storedHistory: [HistoryRecord]
    @Query(filter: #Predicate<DownloadRecord> { $0.stateRaw == "complete" })
    private var storedDownloads: [DownloadRecord]
    @State private var pinnedSeries: [Series] = []
    @State private var recentlyUpdated: [Series] = []
    @State private var continueReading: [Series] = []
    @State private var wantToRead: [Series] = []
    @State private var wantToReadError: String?
    @State private var isLoadingUpdates = false
    @State private var updateError: String?

    private var history: [HistoryRecord] {
        let ids = appState.catalogServerIDs
        return storedHistory.filter { ids.contains($0.serverID) }
    }

    private var completedDownloads: [DownloadRecord] {
        let ids = appState.catalogServerIDs
        return storedDownloads.filter { ids.contains($0.serverID) }
    }

    var body: some View {
        let downloads = HomeDownloadIndex(records: completedDownloads)
        let resumeBookIDs = preferredResumeBookIDs
        ScrollView {
            TabRootHeader("Home")
            LazyVStack(alignment: .leading, spacing: HomeLayout.sectionSpacing) {
                if !pinnedSeries.isEmpty {
                    HomeSeriesRail(
                        title: "Pinned",
                        symbol: "pin.fill",
                        series: pinnedSeries,
                        removal: HomeRailRemoval(title: "Unpin", systemImage: "pin.slash") { item in
                            appState.setPinned(false, series: item)
                        }
                    )
                }

                if !continueReading.isEmpty {
                    HomeSeriesRail(
                        title: "Continue Reading",
                        symbol: "play.circle.fill",
                        series: continueReading,
                        resumeBookIDs: resumeBookIDs,
                        isDownloaded: { downloads.isDownloaded($0, resumeBookID: resumeBookIDs[$0.key]) }
                    )
                }

                if !downloads.groups.isEmpty {
                    HomeDownloadsRail(groups: downloads.groups)
                }

                if !wantToRead.isEmpty {
                    HomeSeriesRail(
                        title: "Want to Read",
                        symbol: "star.fill",
                        series: wantToRead,
                        removal: HomeRailRemoval(title: "Remove from Want to Read", systemImage: "star.slash") { item in
                            Task { await removeFromWantToRead(item) }
                        }
                    )
                }

                if !recentlyUpdated.isEmpty {
                    HomeSeriesRail(title: "Recently Updated", symbol: "sparkles", series: recentlyUpdated)
                } else if isLoadingUpdates {
                    VStack(alignment: .leading, spacing: HomeLayout.headerSpacing) {
                        sectionHeader("Recently Updated", symbol: "sparkles")
                        SeriesRailSkeleton()
                    }
                } else if let updateError {
                    LoadFailureView(title: "Recent updates unavailable", message: updateError) {
                        Task { await loadRecentlyUpdated() }
                    }
                    .frame(maxWidth: .infinity, minHeight: 180)
                }

                if !history.isEmpty {
                    VStack(alignment: .leading, spacing: HomeLayout.headerSpacing) {
                        sectionHeader("Recent History", symbol: "clock.arrow.circlepath")
                        VStack(spacing: 10) {
                            ForEach(history.prefix(8)) { entry in
                                HStack {
                                    Image(systemName: "book.pages").frame(width: 36).foregroundStyle(.tint)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.seriesTitle).font(.headline).lineLimit(1)
                                        Text("\(entry.bookTitle) · Page \(entry.page)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Text(entry.readAt, style: .relative).font(.caption).foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .cardSurface()
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .padding(.horizontal)
                    }
                }

                if pinnedSeries.isEmpty && continueReading.isEmpty && wantToRead.isEmpty && recentlyUpdated.isEmpty
                    && downloads.groups.isEmpty && history.isEmpty && !isLoadingUpdates && updateError == nil {
                    ContentUnavailableView("Your reading home", systemImage: "books.vertical", description: Text("Connect a content server and start reading to fill this page."))
                        .frame(maxWidth: .infinity, minHeight: 400)
                }
            }.padding(.bottom)
        }
        .pullToRefresh { await refreshFromServer() }
        .tabRootCompactTitle("Home")
        .appThemeBackground()
        .tabRootNavigation("Home")
        .navigationDestination(for: Series.self) { SeriesDetailView(series: $0) }
        .navigationDestination(for: DownloadedSeriesRoute.self) { DownloadedSeriesView(route: $0) }
        .navigationDestination(for: HomeResumeDestination.self) { destination in
            SeriesDetailView(
                series: destination.series,
                preferredBookID: destination.preferredBookID,
                resumesReading: true
            )
        }
        .task(id: pinnedSeriesTaskID) { await loadPinnedSeries() }
        .task(id: homeLoadTaskID) { await loadRecentlyUpdated() }
        .task(id: continueReadingTaskID) { await loadContinueReading() }
        .task(id: wantToReadTaskID) { await loadWantToRead() }
        .alert("Want to Read", isPresented: Binding(
            get: { wantToReadError != nil },
            set: { if !$0 { wantToReadError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(wantToReadError ?? "")
        }
    }

    private func sectionHeader(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol).displayHeader().padding(.horizontal)
    }

    private var preferredResumeBookIDs: [SeriesKey: String] {
        let localHistory = history.map {
            HomeBookActivity(
                serverID: $0.serverID,
                seriesID: $0.seriesID,
                bookID: $0.bookID,
                seriesTitle: $0.seriesTitle,
                bookTitle: $0.bookTitle,
                page: $0.page,
                pageCount: 0,
                readAt: $0.readAt
            )
        }
        let activity = appState.recentBookActivities + localHistory
        return appState.catalogProfiles.reduce(into: [:]) { ids, profile in
            for (seriesID, bookID) in HomeSyncPolicy.preferredResumeBookIDs(serverID: profile.id.description, from: activity) {
                ids[SeriesKey(serverID: profile.id, remoteID: seriesID)] = bookID
            }
        }
    }

    private var continueReadingTaskID: String {
        let updates = history.prefix(30).map { "\($0.id):\($0.readAt.timeIntervalSince1970)" }
            + appState.continueReadingActivities.map { "\($0.id):\($0.readAt.timeIntervalSince1970)" }
        return appState.catalogConnectionID + ":" + updates.joined(separator: ",")
    }

    private var wantToReadTaskID: String {
        "\(appState.catalogConnectionID):\(appState.wantToReadRevision)"
    }

    private var pinnedSeriesTaskID: String {
        appState.catalogConnectionID + ":" + appState.pinnedSeriesKeys.map(\.id).joined(separator: ",")
    }

    private var homeLoadTaskID: String {
        appState.catalogConnectionID + ":" + appState.catalogProfiles.map {
            appState.defaultLibraryID(for: $0.id) ?? "all"
        }.joined(separator: ",")
    }

    private func loadRecentlyUpdated() async {
        let connection = appState.catalogConnectionID
        let defaults = Dictionary(uniqueKeysWithValues: appState.catalogProfiles.compactMap { profile in
            appState.defaultLibraryID(for: profile.id).map { (profile.id, $0) }
        })
        var byServer = Dictionary(uniqueKeysWithValues: appState.catalogProfiles.map { profile in
            (profile.id, cachedSeries(serverID: profile.id, libraryID: defaults[profile.id]))
        })
        func sortedUpdates() -> [Series] {
            Array(byServer.values.flatMap { $0 }.sorted {
                let left = $0.lastModified ?? .distantPast
                let right = $1.lastModified ?? .distantPast
                return left == right ? $0.id < $1.id : left > right
            }.prefix(24))
        }
        recentlyUpdated = sortedUpdates()
        isLoadingUpdates = recentlyUpdated.isEmpty && !appState.catalogClients.isEmpty
        updateError = nil
        let responses = await ServerCatalog.fetch(appState.catalogClients) {
            try await $0.updatedSeries(pageSize: 24, libraryID: defaults[$0.profile.id]).content
        }
        guard !Task.isCancelled, appState.catalogConnectionID == connection else { return }
        for response in responses {
            switch response.result {
            case .success(let values):
                byServer[response.serverID] = values
                cache(values)
            case .failure(let error):
                updateError = error.localizedDescription
            }
        }
        recentlyUpdated = sortedUpdates()
        if !recentlyUpdated.isEmpty { updateError = nil }
        isLoadingUpdates = false
    }

    private func refreshFromServer() async {
        await appState.refreshPosterArtwork()
        async let pins: Void = loadPinnedSeries()
        async let updates: Void = loadRecentlyUpdated()
        async let resume: Void = loadContinueReading()
        async let wants: Void = loadWantToRead()
        _ = await (pins, updates, resume, wants)
    }

    private func loadWantToRead() async {
        let connection = appState.catalogConnectionID
        let ids = appState.catalogProfiles.map(\.id)
        var byServer = Dictionary(uniqueKeysWithValues: ids.map { serverID in
            let remoteIDs = appState.cachedWantToReadSeriesIDs(for: serverID)
            let cached = cachedSeries(serverID: serverID, remoteIDs: remoteIDs)
            return (serverID, HomeSyncPolicy.resolveSeries(ids: remoteIDs, from: cached))
        })
        wantToRead = ids.flatMap { byServer[$0, default: []] }
        let responses = await ServerCatalog.fetch(appState.catalogClients) { try await $0.wantToReadSeries() }
        guard !Task.isCancelled, appState.catalogConnectionID == connection else { return }
        for response in responses {
            guard case .success(let values) = response.result else { continue }
            byServer[response.serverID] = values
            appState.cacheWantToReadSeriesIDs(values.map(\.key.remoteID), for: response.serverID)
            cache(values)
        }
        wantToRead = ids.flatMap { byServer[$0, default: []] }
    }

    private func removeFromWantToRead(_ series: Series) async {
        guard let client = appState.client(for: series.key.serverID) else { return }
        do {
            try await appState.setWantToRead(false, series: series, client: client)
        } catch {
            guard ProgressSyncFailurePolicy.shouldReport(error) else { return }
            wantToReadError = "Couldn't remove \(series.title) from Want to Read. \(error.localizedDescription)"
        }
    }

    private func loadPinnedSeries() async {
        appState.refreshPinnedSeries()
        let connection = appState.catalogConnectionID
        let keys = appState.pinnedSeriesKeys.filter { appState.catalogServerIDs.contains($0.serverID.description) }
        let groups = Dictionary(grouping: keys, by: \.serverID).mapValues { $0.map(\.remoteID) }
        var resolved: [SeriesKey: Series] = [:]
        for (serverID, ids) in groups {
            for series in cachedSeries(serverID: serverID, remoteIDs: ids) { resolved[series.key] = series }
        }
        pinnedSeries = keys.compactMap { resolved[$0] }
        let clients = appState.catalogClients.filter { groups[$0.profile.id] != nil }
        let responses = await ServerCatalog.fetch(clients) { await $0.series(ids: groups[$0.profile.id, default: []]) }
        guard !Task.isCancelled, appState.catalogConnectionID == connection else { return }
        for response in responses {
            for item in (try? response.result.get()) ?? [] {
                let series = HomeSyncPolicy.preserveDetails(in: item, from: resolved[item.key])
                resolved[item.key] = series
                cache([series])
            }
        }
        pinnedSeries = keys.compactMap { resolved[$0] }
    }

    private struct ResumeResponse: Sendable {
        let local: [Series]
        let remote: [Series]?
    }

    private func loadContinueReading() async {
        let connection = appState.catalogConnectionID
        appState.refreshContinueReadingActivities()
        let catalogIDs = appState.catalogProfiles.map(\.id)
        let local = history.map {
            HomeSeriesActivity(serverID: $0.serverID, seriesID: $0.seriesID, seriesTitle: $0.seriesTitle, readAt: $0.readAt)
        }
        let activities = HomeSyncPolicy.mergeActivities(
            appState.continueReadingActivities.filter { appState.catalogServerIDs.contains($0.serverID) },
            local,
            limit: 20
        )
        let activityIDs = Dictionary(grouping: activities, by: \.serverID).mapValues { $0.map(\.seriesID) }
        let downloads = HomeDownloadIndex(records: completedDownloads)
        var cached: [SeriesKey: Series] = [:]
        var byServer: [ServerID: [Series]] = [:]
        for id in catalogIDs {
            let items = cachedSeries(serverID: id, libraryID: nil)
            for item in items { cached[item.key] = item }
            let localValues = HomeSyncPolicy.resolveSeries(
                ids: activityIDs[id.description, default: []],
                from: items + downloads.standInSeries(serverID: id)
            )
            let inProgress = items.filter { $0.booksInProgressCount > 0 }
            let orderedIDs = appState.cachedInProgressSeriesIDs(for: id)
            let ordered = HomeSyncPolicy.resolveSeries(ids: orderedIDs, from: inProgress)
                + SeriesCatalogOrdering.sorted(inProgress.filter { !orderedIDs.contains($0.key.remoteID) })
            byServer[id] = HomeSyncPolicy.mergeSeries(locallyActive: localValues, providerActive: ordered)
        }

        func mixedRail() -> [Series] {
            let queues = catalogIDs.map { byServer[$0, default: []] }
            let length = queues.map(\.count).max() ?? 0
            let values = (0..<length).flatMap { offset in
                queues.compactMap { $0.indices.contains(offset) ? $0[offset] : nil }
            }
            let indexed = Dictionary(uniqueKeysWithValues: values.map { ($0.key, $0) })
            let activitySeries = activities.compactMap { entry -> Series? in
                guard let id = ServerID(string: entry.serverID) else { return nil }
                return indexed[SeriesKey(serverID: id, remoteID: entry.seriesID)]
            }
            return HomeSyncPolicy.mergeSeries(locallyActive: activitySeries, providerActive: values)
        }

        // Preserve the visible order while refreshing catalog metadata.
        let selectedIDs = Set(catalogIDs)
        continueReading = HomeSyncPolicy.stableRefresh(
            previous: continueReading.filter { selectedIDs.contains($0.key.serverID) }, refreshed: mixedRail()
        )
        let responses = await ServerCatalog.fetch(appState.catalogClients) { client in
            async let localValues = client.series(ids: activityIDs[client.profile.id.description, default: []])
            async let serverValues = try? client.inProgressSeries(pageSize: 20).content
            return await ResumeResponse(local: localValues, remote: serverValues)
        }
        guard !Task.isCancelled, appState.catalogConnectionID == connection else { return }
        for response in responses {
            guard let values = try? response.result.get() else { continue }
            let fetchedLocal = values.local.map { HomeSyncPolicy.preserveDetails(in: $0, from: cached[$0.key]) }
            let remote = values.remote?.filter { $0.booksInProgressCount > 0 }
                .map { HomeSyncPolicy.preserveDetails(in: $0, from: cached[$0.key]) }
            let removed = appState.reconcileFinishedResumeActivities(
                with: fetchedLocal, preservingRecentActivityFor: HomeSyncPolicy.providerProgressReconciliationGracePeriod
            )
            let local = HomeSyncPolicy.resolveSeries(
                ids: activityIDs[response.serverID.description, default: []], from: fetchedLocal
            ).filter { !removed.contains($0.id) }
            if let remote {
                appState.cacheInProgressSeriesIDs(remote.map(\.key.remoteID), for: response.serverID)
            }
            let resolved = HomeSyncPolicy.mergeSeries(
                locallyActive: local, providerActive: remote ?? byServer[response.serverID, default: []]
            )
            if !resolved.isEmpty || !removed.isEmpty {
                byServer[response.serverID] = resolved.filter { !removed.contains($0.id) }
            }
            cache(fetchedLocal + (remote ?? []))
        }
        continueReading = HomeSyncPolicy.stableRefresh(previous: continueReading, refreshed: mixedRail())
        appState.publishWidgetContinueReading(continueReading, preferredBookIDs: preferredResumeBookIDs)
    }

    private func cache(_ seriesValues: [Series]) {
        appState.cacheSeriesForSystemIntegration(seriesValues)
    }

    private func cachedSeries(serverID: ServerID, libraryID: String?) -> [Series] {
        let serverID = serverID.description
        let records: [CachedSeriesRecord]
        if let libraryID {
            let descriptor = FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate {
                $0.serverID == serverID && $0.libraryID == libraryID
            })
            records = (try? appState.modelContainer.mainContext.fetch(descriptor)) ?? []
        } else {
            let descriptor = FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate {
                $0.serverID == serverID
            })
            records = (try? appState.modelContainer.mainContext.fetch(descriptor)) ?? []
        }
        return records
            .compactMap { try? JSONDecoder().decode(Series.self, from: $0.payload) }
    }

    private func cachedSeries(serverID: ServerID, remoteIDs: [String]) -> [Series] {
        guard !remoteIDs.isEmpty else { return [] }
        let serverID = serverID.description
        let descriptor = FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate {
            $0.serverID == serverID && remoteIDs.contains($0.remoteID)
        })
        return ((try? appState.modelContainer.mainContext.fetch(descriptor)) ?? [])
            .compactMap { try? JSONDecoder().decode(Series.self, from: $0.payload) }
    }
}

private struct HomeResumeDestination: Hashable {
    let series: Series
    let preferredBookID: String?
}

private struct HomeRailRemoval {
    let title: String
    let systemImage: String
    let action: (Series) -> Void
}

enum HomeLayout {
    static let sectionSpacing: CGFloat = 28
    /// Between a section's header and its row.
    static let headerSpacing: CGFloat = 16
}

/// What this device has downloaded, as Home needs it.
struct HomeDownloadIndex {
    /// Downloaded series, most recently downloaded first.
    let groups: [DownloadedSeriesGroup]
    private let bookIDs: Set<String>
    private let seriesIDs: Set<String>

    init(records: [DownloadRecord]) {
        let groups = DownloadedSeriesGroup.make(records)
        self.groups = DownloadedSeriesGroup.recentFirst(groups)
        bookIDs = Set(groups.flatMap(\.records).map(\.id))
        seriesIDs = Set(groups.compactMap(\.seriesKey?.id))
    }

    /// A Continue Reading card is marked downloaded when the book its play
    /// button resumes is on this device. When that book is unknown, any
    /// downloaded book in the series counts.
    func isDownloaded(_ series: Series, resumeBookID: String?) -> Bool {
        if let resumeBookID {
            return bookIDs.contains(BookKey(serverID: series.key.serverID, remoteID: resumeBookID).id)
        }
        return seriesIDs.contains(series.key.id)
    }

    /// Minimal series for this server's downloads, used only when the catalog
    /// cache has no entry for one.
    func standInSeries(serverID: ServerID) -> [Series] {
        groups.filter { $0.seriesKey?.serverID == serverID }.compactMap(\.posterSeries)
    }
}

private struct HomeSeriesRail: View {
    let title: String
    let symbol: String
    let series: [Series]
    let removal: HomeRailRemoval?
    let resumeBookIDs: [SeriesKey: String]?
    let isDownloaded: ((Series) -> Bool)?

    init(
        title: String,
        symbol: String,
        series: [Series],
        removal: HomeRailRemoval? = nil,
        resumeBookIDs: [SeriesKey: String]? = nil,
        isDownloaded: ((Series) -> Bool)? = nil
    ) {
        self.title = title
        self.symbol = symbol
        self.series = series
        self.removal = removal
        self.resumeBookIDs = resumeBookIDs
        self.isDownloaded = isDownloaded
    }

    var body: some View {
        VStack(alignment: .leading, spacing: HomeLayout.headerSpacing) {
            Label(title, systemImage: symbol).displayHeader().padding(.horizontal)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(series) { item in
                        ZStack(alignment: .topTrailing) {
                            NavigationLink(value: item) {
                                SeriesCard(series: item, showsDownloadBadge: isDownloaded?(item) ?? false)
                                    .frame(width: 142)
                            }
                            .buttonStyle(PressableCardButtonStyle())
                            .contextMenu {
                                if let removal {
                                    Button(removal.title, systemImage: removal.systemImage) { removal.action(item) }
                                }
                            }

                            if let resumeBookIDs {
                                VStack {
                                    Spacer(minLength: 0)
                                    HStack {
                                        Spacer(minLength: 0)
                                        NavigationLink(value: HomeResumeDestination(
                                            series: item,
                                            preferredBookID: resumeBookIDs[item.key]
                                        )) {
                                            Image(systemName: "play.fill")
                                                .font(.body.weight(.bold))
                                                .foregroundStyle(.white)
                                                .frame(width: 44, height: 44)
                                                .background(Color.accentColor, in: Circle())
                                                .overlay {
                                                    Circle().stroke(.white.opacity(0.24), lineWidth: 1)
                                                }
                                                .shadow(color: .black.opacity(0.28), radius: 5, y: 2)
                                                .frame(width: 52, height: 52)
                                                .contentShape(Circle())
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("Resume \(item.title)")
                                        .accessibilityHint("Opens the reader at your saved position")
                                        .accessibilityIdentifier("home.continue-reading.resume.\(item.key.remoteID)")
                                    }
                                }
                                .padding(6)
                                .frame(
                                    width: 142,
                                    height: 142 / SeriesCardMetrics.coverAspectRatio
                                )
                            }
                        }
                    }
                }
                .padding(.horizontal)
            }
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("home.\(title.lowercased().replacingOccurrences(of: " ", with: "-"))")
        }
    }
}

/// Downloaded series, newest first. A card opens the same downloaded-series
/// page as the Downloads tab, which reads from the device.
private struct HomeDownloadsRail: View {
    let groups: [DownloadedSeriesGroup]

    var body: some View {
        VStack(alignment: .leading, spacing: HomeLayout.headerSpacing) {
            Label("Downloads", systemImage: "arrow.down.circle.fill").displayHeader().padding(.horizontal)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(groups) { group in
                        NavigationLink(value: DownloadedSeriesRoute(id: group.id, title: group.title)) {
                            DownloadedSeriesCard(group: group, selection: nil).frame(width: 142)
                        }
                        .buttonStyle(PressableCardButtonStyle())
                    }
                }
                .padding(.horizontal)
            }
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("home.downloads")
        }
    }
}
