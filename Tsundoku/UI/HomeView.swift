import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(AppState.self) private var appState
    @Query(sort: \HistoryRecord.readAt, order: .reverse) private var storedHistory: [HistoryRecord]
    @Query(filter: #Predicate<DownloadRecord> { $0.stateRaw == "complete" })
    private var storedDownloads: [DownloadRecord]
    @State private var catalogCache = HomeCatalogCache()
    @State private var pinnedSeries: [Series] = []
    @State private var recentlyUpdated: [Series] = []
    @State private var continueReading: [Series] = []
    /// The book each Continue Reading series resumes.
    @State private var manualResumeRefresh = 0
    @State private var resumeBooks: [SeriesKey: Book] = [:]
    /// When each series' book was last fetched, so Home asks the server again
    /// only for series that changed (`ContinueReadingRefreshPolicy`).
    @State private var resumeBookResolutions: [SeriesKey: ContinueReadingResolution] = [:]
    /// Books this device last read that turned out to be finished. The card
    /// and play button move on to the series' next book instead.
    @State private var finishedPreferredIDs: [SeriesKey: String] = [:]
    @State private var wantToRead: [Series] = []
    @State private var wantToReadError: String?
    @State private var isLoadingUpdates = false
    @State private var updateError: String?
    @AppStorage(HomeLayoutConfiguration.storageKey) private var layoutStorage = ""
    @State private var isEditingLayout = false
    @State private var isDraggingSection = false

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
        let preferred = preferredResumeBookIDs
        let preferredIDs = ContinueReadingBookPolicy.effectivePreferredIDs(
            preferred, finished: finishedPreferredIDs
        )
        let railBooks = ContinueReadingBookPolicy.displayedBooks(preferredIDs: preferredIDs, resolved: resumeBooks)
        let resumeBookIDs = preferredIDs.merging(railBooks.mapValues(\.key.remoteID)) { preferred, _ in preferred }
        let layout = homeLayout
        let visible = layout.visibleSections
        ScrollView {
            TabRootHeader("Home") { editButton }
            LazyVStack(alignment: .leading, spacing: HomeLayout.sectionSpacing) {
                if isEditingLayout {
                    HomeLayoutEditor(
                        layout: layoutBinding,
                        isDragging: $isDraggingSection,
                        detail: { sectionDetail($0, downloads: downloads) }
                    )
                    .frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                } else {
                    ForEach(visible) { section in
                        sectionView(
                            section, downloads: downloads, resumeBookIDs: resumeBookIDs, railBooks: railBooks
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                    }
                    emptyState(visible: visible, downloads: downloads)
                }
            }
            .padding(.bottom)
        }
        .scrollDisabled(isDraggingSection)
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
        .navigationDestination(for: HomeReadingStatisticsRoute.self) { _ in ReadingStatisticsView() }
        .task(id: pinnedSeriesTaskID) { await loadPinnedSeries() }
        .task(id: homeLoadTaskID) { await loadRecentlyUpdated() }
        .task(id: continueReadingTaskID) { await loadContinueReading() }
        .task(id: resumeBooksTaskID(preferred: preferred)) { await loadResumeBooks() }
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

    // MARK: Layout

    private var homeLayout: HomeLayoutConfiguration { HomeLayoutConfiguration(storage: layoutStorage) }

    private var layoutBinding: Binding<HomeLayoutConfiguration> {
        Binding(get: { homeLayout }, set: { appState.saveHomeLayout($0.storage) })
    }

    @ViewBuilder private var editButton: some View {
        if isEditingLayout {
            Button("Done") { setEditing(false) }
                .font(.body.weight(.semibold))
                .buttonStyle(.glassProminent)
                .accessibilityIdentifier("home.edit")
        } else {
            Button("Edit") { setEditing(true) }
                .font(.body.weight(.semibold))
                .buttonStyle(.glass)
                .accessibilityLabel("Edit Home")
                .accessibilityIdentifier("home.edit")
        }
    }

    private func setEditing(_ editing: Bool) {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { isEditingLayout = editing }
    }

    @ViewBuilder
    private func sectionView(
        _ section: HomeSection,
        downloads: HomeDownloadIndex,
        resumeBookIDs: [SeriesKey: String],
        railBooks: [SeriesKey: Book]
    ) -> some View {
        switch section {
        case .pinned:
            if !pinnedSeries.isEmpty {
                HomeSeriesRail(
                    title: section.title,
                    symbol: section.symbol,
                    series: pinnedSeries,
                    removal: HomeRailRemoval(title: "Unpin", systemImage: "pin.slash") { item in
                        appState.setPinned(false, series: item)
                    }
                )
            }
        case .continueReading:
            if !continueReading.isEmpty {
                HomeSeriesRail(
                    title: section.title,
                    symbol: section.symbol,
                    series: continueReading,
                    resumeBookIDs: resumeBookIDs,
                    resumeBooks: railBooks,
                    isDownloaded: { downloads.isDownloaded($0, resumeBookID: resumeBookIDs[$0.key]) }
                )
            }
        case .readingStats:
            VStack(alignment: .leading, spacing: HomeLayout.headerSpacing) {
                sectionHeader(section.title, symbol: section.symbol)
                HomeReadingStatsCard()
            }
        case .readingCalendar:
            VStack(alignment: .leading, spacing: HomeLayout.headerSpacing) {
                sectionHeader(section.title, symbol: section.symbol)
                HomeReadingCalendarCard()
            }
        case .readingActivity:
            VStack(alignment: .leading, spacing: HomeLayout.headerSpacing) {
                sectionHeader(section.title, symbol: section.symbol)
                HomeReadingActivityCard()
            }
        case .downloads:
            if !downloads.groups.isEmpty {
                HomeDownloadsRail(groups: downloads.groups)
            }
        case .wantToRead:
            if !wantToRead.isEmpty {
                HomeSeriesRail(
                    title: section.title,
                    symbol: section.symbol,
                    series: wantToRead,
                    removal: HomeRailRemoval(title: "Remove from Want to Read", systemImage: "star.slash") { item in
                        Task { await removeFromWantToRead(item) }
                    }
                )
            }
        case .recentlyUpdated:
            if !recentlyUpdated.isEmpty {
                HomeSeriesRail(title: section.title, symbol: section.symbol, series: recentlyUpdated)
            } else if isLoadingUpdates {
                VStack(alignment: .leading, spacing: HomeLayout.headerSpacing) {
                    sectionHeader(section.title, symbol: section.symbol)
                    SeriesRailSkeleton()
                }
            } else if let updateError {
                LoadFailureView(title: "Recent updates unavailable", message: updateError) {
                    Task { await loadRecentlyUpdated() }
                }
                .frame(maxWidth: .infinity, minHeight: 180)
            }
        case .recentHistory:
            if !history.isEmpty {
                recentHistory
            }
        }
    }

    private var recentHistory: some View {
        VStack(alignment: .leading, spacing: HomeLayout.headerSpacing) {
            sectionHeader(HomeSection.recentHistory.title, symbol: HomeSection.recentHistory.symbol)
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

    /// Whether a section would show anything now (the stats cards always do).
    private func hasContent(_ section: HomeSection, downloads: HomeDownloadIndex) -> Bool {
        switch section {
        case .pinned: !pinnedSeries.isEmpty
        case .continueReading: !continueReading.isEmpty
        case .readingStats, .readingCalendar, .readingActivity: true
        case .downloads: !downloads.groups.isEmpty
        case .wantToRead: !wantToRead.isEmpty
        case .recentlyUpdated: !recentlyUpdated.isEmpty || isLoadingUpdates || updateError != nil
        case .recentHistory: !history.isEmpty
        }
    }

    @ViewBuilder
    private func emptyState(visible: [HomeSection], downloads: HomeDownloadIndex) -> some View {
        if visible.isEmpty {
            ContentUnavailableView {
                Label("Nothing on Home", systemImage: "rectangle.stack")
            } description: {
                Text("Every section is switched off.")
            } actions: {
                Button("Edit Home") { setEditing(true) }
                .buttonStyle(.glass)
            }
            .frame(maxWidth: .infinity, minHeight: 400)
            .transition(.opacity)
        } else if !visible.contains(where: { !$0.isReadingStatistics && hasContent($0, downloads: downloads) }) {
            ContentUnavailableView(
                "Your reading home",
                systemImage: "books.vertical",
                description: Text("Connect a content server and start reading to fill this page.")
            )
            .frame(maxWidth: .infinity, minHeight: visible.contains(where: \.isReadingStatistics) ? 260 : 400)
            .transition(.opacity)
        }
    }

    /// The editor's second line for a section: how much it holds now.
    private func sectionDetail(_ section: HomeSection, downloads: HomeDownloadIndex) -> String? {
        func series(_ count: Int) -> String {
            count == 0 ? "Empty right now" : "\(count.formatted()) series"
        }
        switch section {
        case .pinned: return series(pinnedSeries.count)
        case .continueReading: return series(continueReading.count)
        case .downloads: return series(downloads.groups.count)
        case .wantToRead: return series(wantToRead.count)
        case .recentHistory:
            let count = min(history.count, 8)
            return count == 0 ? "Empty right now" : count == 1 ? "1 book" : "\(count) books"
        case .recentlyUpdated, .readingStats, .readingCalendar, .readingActivity: return nil
        }
    }

    /// Reading on this device and the synced recent activity.
    private var homeBookActivities: [HomeBookActivity] {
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
        return appState.recentBookActivities + localHistory
    }

    private var preferredResumeBookIDs: [SeriesKey: String] {
        let activity = homeBookActivities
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

    private func resumeBooksTaskID(preferred: [SeriesKey: String]) -> String {
        let entries = continueReading.map {
            "\($0.key.id)=\(preferred[$0.key] ?? "")@\($0.lastReadAt?.timeIntervalSince1970 ?? 0)"
        }
        return "\(appState.catalogConnectionID):\(appState.readerDismissalRevision):\(manualResumeRefresh):\(entries.joined(separator: ","))"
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
        let servers = appState.catalogProfiles.map(\.id)
        let snapshot = await catalogCache.snapshot(servers: servers, container: appState.modelContainer)
        var byServer = await snapshot.recent(defaults: defaults)
        guard !Task.isCancelled, connection == appState.catalogConnectionID else { return }
        let sortedUpdates: @MainActor @Sendable () -> [Series] = {
            Array(byServer.values.flatMap { $0 }.sorted {
                let left = $0.lastModified ?? .distantPast
                let right = $1.lastModified ?? .distantPast
                return left == right ? $0.id < $1.id : left > right
            }.prefix(24))
        }
        recentlyUpdated = sortedUpdates()
        isLoadingUpdates = recentlyUpdated.isEmpty && !appState.catalogClients.isEmpty
        updateError = nil
        _ = await ServerCatalog.fetch(appState.catalogClients, onResponse: { response in
            guard !Task.isCancelled, appState.catalogConnectionID == connection else { return }
            switch response.result {
            case .success(let values):
                byServer[response.serverID] = values
                cache(values)
                recentlyUpdated = sortedUpdates()
                if !recentlyUpdated.isEmpty { isLoadingUpdates = false }
            case .failure(let error):
                if recentlyUpdated.isEmpty { updateError = error.localizedDescription }
            }
        }) { client in
            try await client.recentUpdates(limit: 24, libraryID: defaults[client.profile.id])
        }
        guard !Task.isCancelled, appState.catalogConnectionID == connection else { return }
        if !recentlyUpdated.isEmpty { updateError = nil }
        isLoadingUpdates = false
    }

    private func refreshFromServer() async {
        appState.refreshVisiblePosters()
        async let pins: Void = loadPinnedSeries()
        async let updates: Void = loadRecentlyUpdated()
        async let resume: Void = loadContinueReading(forceBookRefresh: true)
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
            await appState.cacheCatalogPage(values)
            guard !Task.isCancelled, appState.catalogConnectionID == connection else { return }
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

    private func loadContinueReading(forceBookRefresh: Bool = false) async {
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
        let snapshot = await catalogCache.snapshot(servers: catalogIDs, container: appState.modelContainer)
        guard !Task.isCancelled, connection == appState.catalogConnectionID else { return }
        let cached = snapshot.series
        var byServer: [ServerID: [Series]] = [:]
        for id in catalogIDs {
            let downloaded = downloads.standInSeries(serverID: id)
            let localValues = activityIDs[id.description, default: []].compactMap { remoteID in
                cached[SeriesKey(serverID: id, remoteID: remoteID)] ?? downloaded.first { $0.key.remoteID == remoteID }
            }
            let inProgress = snapshot.inProgress[id, default: []]
            let orderedIDs = appState.cachedInProgressSeriesIDs(for: id)
            let known = Set(orderedIDs)
            let ordered = HomeSyncPolicy.resolveSeries(ids: orderedIDs, from: inProgress)
                + inProgress.filter { !known.contains($0.key.remoteID) }
            byServer[id] = HomeSyncPolicy.mergeSeries(locallyActive: localValues, providerActive: ordered)
        }

        // Most recently read first, across servers and reading apps. Series
        // without a known time keep each server's order, taking turns.
        let mixedRail: @MainActor @Sendable () -> [Series] = {
            let queues = catalogIDs.map { byServer[$0, default: []] }
            let length = queues.map(\.count).max() ?? 0
            let values = (0..<length).flatMap { offset in
                queues.compactMap { $0.indices.contains(offset) ? $0[offset] : nil }
            }
            return HomeSyncPolicy.recentFirst(values, activities: activities)
        }

        continueReading = mixedRail()
        _ = await ServerCatalog.fetch(appState.catalogClients, onResponse: { (response: ServerCatalog.Response<ResumeResponse>) in
            guard !Task.isCancelled, appState.catalogConnectionID == connection,
                  let values = try? response.result.get() else { return }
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
            continueReading = mixedRail()
        }) { client in
            async let localValues = client.series(ids: activityIDs[client.profile.id.description, default: []])
            async let serverValues = try? client.inProgressSeries(pageSize: 20).content
            return await ResumeResponse(local: localValues, remote: serverValues)
        }
        guard !Task.isCancelled, appState.catalogConnectionID == connection else { return }
        if forceBookRefresh { manualResumeRefresh &+= 1 }
        // The widgets are published with each series' book by `loadResumeBooks`.
    }

    /// Shows cached books at once, then asks the server for the current book
    /// of each series that needs it: the one this device last read, else
    /// Kavita's continue point. A finished book gives way to the continue
    /// point. Series fetched in the last few minutes with no reading since
    /// are not asked again. A failed lookup keeps whatever was already shown.
    private func loadResumeBooks() async {
        let revision = manualResumeRefresh
        let rail = continueReading.map(\.key)
        let seriesByKey = Dictionary(continueReading.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let preferred = preferredResumeBookIDs
        let activities = homeBookActivities
        resumeBookResolutions = resumeBookResolutions.filter { seriesByKey[$0.key] != nil }
        let needed = ContinueReadingRefreshPolicy.seriesNeedingFetch(
            rail: rail,
            preferredIDs: preferred,
            resolutions: resumeBookResolutions,
            serverDates: seriesByKey.compactMapValues(\.lastReadAt),
            refreshRevision: revision,
            lastActivity: ContinueReadingRefreshPolicy.lastActivity(
                activities, profiles: appState.catalogProfiles.map(\.id)
            ),
            now: Date()
        )
        let neededSet = Set(needed)
        let candidates = await HomeCatalogCache.books(
            for: rail.filter { neededSet.contains($0) || resumeBooks[$0] == nil },
            preferred: ContinueReadingBookPolicy.effectivePreferredIDs(preferred, finished: finishedPreferredIDs),
            container: appState.modelContainer
        )
        guard !Task.isCancelled, revision == manualResumeRefresh else { return }

        var finished = finishedPreferredIDs.filter { preferred[$0.key] == $0.value }
        // The cache's word counts until the server has answered for that book.
        for (key, id) in ContinueReadingBookPolicy.finishedPreferredIDs(preferredIDs: preferred, books: candidates)
        where resumeBookResolutions[key]?.preferredID != id {
            finished[key] = id
        }
        finishedPreferredIDs = finished

        let cached = ContinueReadingBookPolicy.cachedBooks(
            for: rail,
            preferredIDs: ContinueReadingBookPolicy.effectivePreferredIDs(preferred, finished: finished),
            from: candidates
        )
        // Keep already resolved books visible during a failed refresh.
        var shown = resumeBooks.filter { seriesByKey[$0.key] != nil }
        shown.merge(cached) { kept, _ in kept }
        resumeBooks = shown.mapValues { ContinueReadingBookPolicy.withLocalProgress($0, activities: activities) }
        publishWidgetRail()
        guard !needed.isEmpty else { return }

        let connection = appState.catalogConnectionID
        let fetchList = needed.compactMap { seriesByKey[$0] }
        // A few at a time: the rail holds up to 20 series per server.
        for start in stride(from: 0, to: fetchList.count, by: 4) {
            let chunk = fetchList[start..<min(start + 4, fetchList.count)]
            var results: [ContinueReadingFetch] = []
            await withTaskGroup(of: ContinueReadingFetch?.self) { group in
                for series in chunk {
                    guard let client = appState.client(for: series.key.serverID) else { continue }
                    let preferredID = preferred[series.key]
                    group.addTask {
                        await ContinueReadingFetch.resolve(series: series, preferredID: preferredID, client: client)
                    }
                }
                for await result in group {
                    if let result { results.append(result) }
                }
            }
            guard !Task.isCancelled, appState.catalogConnectionID == connection else { return }
            let resolvedAt = Date()
            for result in results {
                // The server may not have this device's final checkpoint yet.
                resumeBooks[result.series] = ContinueReadingBookPolicy.withLocalProgress(result.book, activities: activities)
                resumeBookResolutions[result.series] = ContinueReadingResolution(
                    preferredID: preferred[result.series], resolvedAt: resolvedAt,
                    serverDate: seriesByKey[result.series]?.lastReadAt, refreshRevision: revision
                )
                if let id = preferred[result.series] {
                    if result.preferredIsFinished { finishedPreferredIDs[result.series] = id }
                    else { finishedPreferredIDs[result.series] = nil }
                }
            }
        }
        publishWidgetRail()
    }

    /// The widgets list Home's rail with the book, cover, title and progress
    /// each card shows.
    private func publishWidgetRail() {
        let preferred = ContinueReadingBookPolicy.effectivePreferredIDs(
            preferredResumeBookIDs, finished: finishedPreferredIDs
        )
        appState.publishWidgetContinueReading(
            continueReading,
            preferredBookIDs: preferred,
            resumeBooks: ContinueReadingBookPolicy.displayedBooks(preferredIDs: preferred, resolved: resumeBooks)
        )
    }

    private func cache(_ seriesValues: [Series]) {
        appState.cacheSeriesForSystemIntegration(seriesValues)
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

/// One server lookup of the book a Continue Reading series resumes.
private struct ContinueReadingFetch: Sendable {
    let series: SeriesKey
    let book: Book
    /// The book this device last read is complete, so `book` is Kavita's
    /// continue point instead.
    let preferredIsFinished: Bool

    static func resolve(series: Series, preferredID: String?, client: ServerClient) async -> ContinueReadingFetch? {
        if let preferredID {
            guard let book = try? await client.book(id: preferredID) else { return nil }
            guard book.completed else {
                return ContinueReadingFetch(series: series.key, book: book, preferredIsFinished: false)
            }
            guard let next = try? await client.continuePoint(for: series) else { return nil }
            return ContinueReadingFetch(series: series.key, book: next, preferredIsFinished: true)
        }
        guard let book = try? await client.continuePoint(for: series) else { return nil }
        return ContinueReadingFetch(series: series.key, book: book, preferredIsFinished: false)
    }
}

/// When Home last asked the server for a series' book, and for which
/// preferred book it asked.
struct ContinueReadingResolution: Equatable, Sendable {
    let preferredID: String?
    let resolvedAt: Date
    var serverDate: Date? = nil
    var refreshRevision = 0
}

/// Which Continue Reading series Home asks the server about. Closing the
/// reader refetches only the series just read, not the whole rail.
enum ContinueReadingRefreshPolicy {
    static let refreshInterval: TimeInterval = 5 * 60

    static func seriesNeedingFetch(
        rail: [SeriesKey],
        preferredIDs: [SeriesKey: String],
        resolutions: [SeriesKey: ContinueReadingResolution],
        serverDates: [SeriesKey: Date] = [:],
        refreshRevision: Int = 0,
        lastActivity: [SeriesKey: Date],
        now: Date
    ) -> [SeriesKey] {
        rail.filter { key in
            guard let resolution = resolutions[key] else { return true }
            if resolution.refreshRevision != refreshRevision { return true }
            if let date = serverDates[key], date != resolution.serverDate { return true }
            if resolution.preferredID != preferredIDs[key] { return true }
            if now.timeIntervalSince(resolution.resolvedAt) >= refreshInterval { return true }
            return (lastActivity[key] ?? .distantPast) > resolution.resolvedAt
        }
    }

    /// The newest reading in each series, from this device and synced activity.
    static func lastActivity(_ activities: [HomeBookActivity], profiles: [ServerID]) -> [SeriesKey: Date] {
        let profilesByID = Dictionary(profiles.map { ($0.description, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [SeriesKey: Date] = [:]
        for activity in activities {
            guard let serverID = profilesByID[activity.serverID] else { continue }
            let key = SeriesKey(serverID: serverID, remoteID: activity.seriesID)
            result[key] = max(result[key] ?? .distantPast, activity.readAt)
        }
        return result
    }
}

/// Which book each Continue Reading card shows.
enum ContinueReadingBookPolicy {
    /// The book this device last read in each series, except books known to
    /// be finished: those series resume their next book instead.
    static func effectivePreferredIDs<Key: Hashable>(_ preferredIDs: [Key: String], finished: [Key: String]) -> [Key: String] {
        preferredIDs.filter { finished[$0.key] != $0.value }
    }

    /// The book with this device's position when it is newer than the
    /// server's, which may not have received the final checkpoint yet.
    /// Completion stays the server's decision.
    static func withLocalProgress(_ book: Book, activities: [HomeBookActivity]) -> Book {
        guard !book.completed,
              let local = activities
                .filter({ $0.serverID == book.key.serverID.description && $0.bookID == book.key.remoteID })
                .max(by: { $0.readAt < $1.readAt }),
              local.page > 0,
              local.readAt > (book.readProgressModifiedAt ?? .distantPast)
        else { return book }
        return Book(
            key: book.key,
            seriesKey: book.seriesKey,
            title: book.title,
            number: book.number,
            numberSort: book.numberSort,
            sizeBytes: book.sizeBytes,
            fileHash: book.fileHash,
            mediaType: book.mediaType,
            pageCount: book.pageCount,
            readPage: min(local.page, max(1, book.pageCount)),
            completed: false,
            readProgressModifiedAt: local.readAt,
            lastModified: book.lastModified,
            contentKind: book.contentKind,
            remoteContext: book.remoteContext,
            contentRevision: book.contentRevision,
            trackerProgressUnit: book.trackerProgressUnit,
            trackerFileName: book.trackerFileName,
            trackerIsSpecial: book.trackerIsSpecial
        )
    }

    /// Preferred books that the given books show as complete.
    static func finishedPreferredIDs(preferredIDs: [SeriesKey: String], books: [Book]) -> [SeriesKey: String] {
        let completed = Set(books.filter(\.completed).map { "\($0.seriesKey.id)|\($0.key.remoteID)" })
        return preferredIDs.filter { completed.contains("\($0.key.id)|\($0.value)") }
    }

    /// A resolved book is shown only while it is the book this device last
    /// read in the series (or when this device has read none there), so a
    /// card never names one book while its play button opens another.
    static func displayedBooks<Key: Hashable>(preferredIDs: [Key: String], resolved: [Key: Book]) -> [Key: Book] {
        resolved.filter { series, book in
            guard let preferred = preferredIDs[series] else { return true }
            return book.key.remoteID == preferred
        }
    }

    /// Books already on this device: the preferred book when cached, else
    /// the series' most recently read unfinished book.
    static func cachedBooks(for series: [SeriesKey], preferredIDs: [SeriesKey: String], from books: [Book]) -> [SeriesKey: Book] {
        let bySeries = Dictionary(grouping: books, by: \.seriesKey)
        var result: [SeriesKey: Book] = [:]
        for key in series {
            let candidates = bySeries[key] ?? []
            if let preferred = preferredIDs[key] {
                if let book = candidates.first(where: { $0.key.remoteID == preferred }) { result[key] = book }
            } else if let book = SeriesBookOrdering.inProgressBook(in: candidates) {
                result[key] = book
            }
        }
        return result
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
    let resumeBooks: [SeriesKey: Book]
    let isDownloaded: ((Series) -> Bool)?

    init(
        title: String,
        symbol: String,
        series: [Series],
        removal: HomeRailRemoval? = nil,
        resumeBookIDs: [SeriesKey: String]? = nil,
        resumeBooks: [SeriesKey: Book] = [:],
        isDownloaded: ((Series) -> Bool)? = nil
    ) {
        self.title = title
        self.symbol = symbol
        self.series = series
        self.removal = removal
        self.resumeBookIDs = resumeBookIDs
        self.resumeBooks = resumeBooks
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
                                SeriesCard(
                                    series: item,
                                    showsDownloadBadge: isDownloaded?(item) ?? false,
                                    resumeBook: resumeBooks[item.key]
                                )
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
                                        .accessibilityLabel("Resume \(resumeBooks[item.key]?.displayTitle ?? item.title)")
                                        .accessibilityHint("Opens the reader at your saved position")
                                        .accessibilityIdentifier("home.continue-reading.resume.\(item.key.remoteID)")
                                    }
                                }
                                .padding(6)
                                // Clear of the cover's progress bar.
                                .padding(.bottom, hasProgressBar(item) ? CoverProgressBar.height - 6 : 0)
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

    private func hasProgressBar(_ item: Series) -> Bool {
        (resumeBooks[item.key]?.readingProgress ?? item.readingProgress) > 0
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

/// Concurrent Home sections share one decode. Release the snapshot when
/// those reads finish so future visits see newly committed records.
actor HomeCatalogCache {
    struct Snapshot: Sendable {
        let series: [SeriesKey: Series]
        let inProgress: [ServerID: [Series]]

        @concurrent func recent(defaults: [ServerID: String]) async -> [ServerID: [Series]] {
            let matching = series.values.filter { item in
                defaults[item.key.serverID].map { $0 == item.libraryID } ?? true
            }
            return Dictionary(grouping: matching, by: \.key.serverID).mapValues { items in
                Array(items.sorted {
                    let left = $0.lastModified ?? .distantPast
                    let right = $1.lastModified ?? .distantPast
                    return left == right ? $0.id < $1.id : left > right
                }.prefix(24))
            }
        }
    }

    private var reads: [[ServerID]: Task<Snapshot, Never>] = [:]

    func snapshot(servers: [ServerID], container: ModelContainer) async -> Snapshot {
        if let task = reads[servers] { return await task.value }
        let task = Task.detached(priority: .userInitiated) {
            let context = ModelContext(container)
            let ids = servers.map(\.description)
            let query = FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate { ids.contains($0.serverID) })
            let decoder = JSONDecoder()
            var series: [SeriesKey: Series] = [:]
            for row in (try? context.fetch(query)) ?? [] {
                if let value = try? decoder.decode(Series.self, from: row.payload) { series[value.key] = value }
            }
            let active = series.values.filter { $0.booksInProgressCount > 0 }
            return Snapshot(series: series, inProgress: Dictionary(grouping: active, by: \.key.serverID)
                .mapValues(SeriesCatalogOrdering.sorted))
        }
        reads[servers] = task
        defer { reads[servers] = nil }
        return await task.value
    }

    @concurrent static func books(for keys: [SeriesKey], preferred: [SeriesKey: String],
                                 container: ModelContainer) async -> [Book] {
        let context = ModelContext(container)
        let decoder = JSONDecoder()
        var result: [Book] = []
        for (server, group) in Dictionary(grouping: keys, by: \.serverID) {
            let serverID = server.description
            let exact = group.compactMap { preferred[$0] }
            var fallback = group.filter { preferred[$0] == nil }.map(\.remoteID)
            if !exact.isEmpty {
                let query = FetchDescriptor<CachedBookRecord>(predicate: #Predicate {
                    $0.serverID == serverID && exact.contains($0.remoteID)
                })
                for row in (try? context.fetch(query)) ?? [] {
                    guard let book = try? decoder.decode(Book.self, from: row.payload) else { continue }
                    if book.completed { fallback.append(book.seriesKey.remoteID) }
                    else { result.append(book) }
                }
            }
            guard !fallback.isEmpty else { continue }
            let seriesIDs = fallback
            let query = FetchDescriptor<CachedBookRecord>(predicate: #Predicate {
                $0.serverID == serverID && seriesIDs.contains($0.seriesID)
            })
            result += ((try? context.fetch(query)) ?? []).compactMap { try? decoder.decode(Book.self, from: $0.payload) }
        }
        return result
    }
}
