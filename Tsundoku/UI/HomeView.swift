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
    /// The book each Continue Reading series resumes, by series remote ID.
    @State private var resumeBooks: [String: Book] = [:]
    @State private var wantToRead: [Series] = []
    @State private var wantToReadError: String?
    @State private var isLoadingUpdates = false
    @State private var updateError: String?

    private var history: [HistoryRecord] {
        storedHistory.filter { !appState.retiredServerIDs.contains($0.serverID) }
    }

    private var completedDownloads: [DownloadRecord] {
        storedDownloads.filter { !appState.retiredServerIDs.contains($0.serverID) }
    }

    var body: some View {
        let downloads = HomeDownloadIndex(records: completedDownloads)
        let preferredIDs = preferredResumeBookIDs
        let railBooks = ContinueReadingBookPolicy.displayedBooks(preferredIDs: preferredIDs, resolved: resumeBooks)
        let resumeBookIDs = preferredIDs.merging(railBooks.mapValues(\.key.remoteID)) { preferred, _ in preferred }
        ScrollView {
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
                        resumeBooks: railBooks,
                        isDownloaded: { downloads.isDownloaded($0, resumeBookID: resumeBookIDs[$0.key.remoteID]) }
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
            }.padding(.vertical)
        }
        .appThemeBackground()
        .navigationTitle("Home")
        .navigationDestination(for: Series.self) { SeriesDetailView(series: $0) }
        .navigationDestination(for: DownloadedSeriesRoute.self) { DownloadedSeriesView(route: $0) }
        .navigationDestination(for: HomeResumeDestination.self) { destination in
            SeriesDetailView(
                series: destination.series,
                preferredBookID: destination.preferredBookID,
                resumesReading: true
            )
        }
        .refreshable { await refreshFromServer() }
        .task(id: pinnedSeriesTaskID) { await loadPinnedSeries() }
        .task(id: homeLoadTaskID) { await loadRecentlyUpdated() }
        .task(id: continueReadingTaskID) { await loadContinueReading() }
        .task(id: resumeBooksTaskID) { await loadResumeBooks() }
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

    private var preferredResumeBookIDs: [String: String] {
        guard let serverID = appState.activeProfile?.id.description else { return [:] }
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
        return HomeSyncPolicy.preferredResumeBookIDs(
            serverID: serverID,
            from: appState.recentBookActivities + localHistory
        )
    }

    private var continueReadingTaskID: String {
        let profile = appState.activeProfile?.id.description ?? "none"
        let connection = appState.activeClient == nil ? "pending" : "ready"
        let seriesIDs = history.prefix(30).map(\.seriesID).joined(separator: ",")
        let syncedIDs = appState.continueReadingActivities.map { "\($0.id):\($0.readAt.timeIntervalSince1970)" }.joined(separator: ",")
        return "\(profile):\(connection):\(seriesIDs):\(syncedIDs)"
    }

    private var resumeBooksTaskID: String {
        let profile = appState.activeProfile?.id.description ?? "none"
        let connection = appState.activeClient == nil ? "pending" : "ready"
        let preferred = preferredResumeBookIDs
        let entries = continueReading.map { "\($0.key.remoteID)=\(preferred[$0.key.remoteID] ?? "")" }
        return "\(profile):\(connection):\(appState.readerDismissalRevision):\(entries.joined(separator: ","))"
    }

    private var wantToReadTaskID: String {
        let profile = appState.activeProfile?.id.description ?? "none"
        let connection = appState.activeClient == nil ? "pending" : "ready"
        return "\(profile):\(connection):\(appState.wantToReadRevision)"
    }

    private var pinnedSeriesTaskID: String {
        let profile = appState.activeProfile?.id.description ?? "none"
        let connection = appState.activeClient == nil ? "pending" : "ready"
        let pins = appState.pinnedSeriesKeys.map(\.id).joined(separator: ",")
        return "\(profile):\(connection):\(pins)"
    }

    private var homeLoadTaskID: String {
        let profile = appState.activeProfile
        let defaultLibrary = profile.flatMap { appState.defaultLibraryID(for: $0.id) } ?? "all"
        return "\(profile?.id.description ?? "none"):\(appState.activeClient == nil ? "pending" : "ready"):\(defaultLibrary)"
    }

    private func loadRecentlyUpdated() async {
        guard let serverID = appState.activeProfile?.id else {
            recentlyUpdated = []
            isLoadingUpdates = false
            updateError = nil
            return
        }
        let libraryID = appState.defaultLibraryID(for: serverID)
        let cached = cachedSeries(libraryID: libraryID).sorted {
            ($0.lastModified ?? .distantPast) > ($1.lastModified ?? .distantPast)
        }.prefix(24).map { $0 }
        recentlyUpdated = cached
        isLoadingUpdates = cached.isEmpty
        updateError = nil
        guard let client = appState.client(for: serverID) else { return }
        do {
            let values = try await client.updatedSeries(pageSize: 24, libraryID: libraryID).content
            guard !Task.isCancelled, appState.activeProfile?.id == serverID else { return }
            recentlyUpdated = values
            cache(values)
        } catch is CancellationError {
            return
        } catch {
            guard appState.activeProfile?.id == serverID else { return }
            if recentlyUpdated.isEmpty { updateError = error.localizedDescription }
        }
        if appState.activeProfile?.id == serverID { isLoadingUpdates = false }
    }

    private func refreshFromServer() async {
        await appState.refreshPosterArtwork()
        await loadPinnedSeries()
        await loadRecentlyUpdated()
        await loadContinueReading()
        await loadWantToRead()
    }

    /// Kavita-only. The last fetched list renders from cache while the live
    /// list refreshes, and a failed refresh keeps the cached rail visible.
    private func loadWantToRead() async {
        guard let profile = appState.activeProfile else {
            wantToRead = []
            return
        }
        let serverID = profile.id
        let cachedIDs = appState.cachedWantToReadSeriesIDs(for: serverID)
        let cachedByRemoteID = Dictionary(
            cachedSeries(remoteIDs: cachedIDs).map { ($0.key.remoteID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        wantToRead = cachedIDs.compactMap { cachedByRemoteID[$0] }
        guard let client = appState.client(for: serverID) else { return }
        do {
            let values = try await client.wantToReadSeries()
            guard !Task.isCancelled, appState.activeProfile?.id == serverID else { return }
            wantToRead = values
            appState.cacheWantToReadSeriesIDs(values.map(\.key.remoteID), for: serverID)
            cache(values)
        } catch {
            // Keep the cached rail; Want to Read is secondary to reading.
        }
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
        guard let activeServer = appState.activeProfile?.id else {
            pinnedSeries = []
            return
        }
        let keys = appState.pinnedSeriesKeys.filter { $0.serverID == activeServer }
        guard !keys.isEmpty else {
            pinnedSeries = []
            return
        }

        var resolved = Dictionary(
            cachedSeries(remoteIDs: keys.map(\.remoteID)).map { ($0.key, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        pinnedSeries = keys.compactMap { resolved[$0] }
        guard let client = appState.client(for: activeServer) else { return }
        let fetched = await client.series(ids: keys.map(\.remoteID)).map {
            HomeSyncPolicy.preserveDetails(in: $0, from: resolved[$0.key])
        }
        guard !Task.isCancelled, appState.activeProfile?.id == activeServer else { return }
        for series in fetched { resolved[series.key] = series }
        pinnedSeries = keys.compactMap { resolved[$0] }
        cache(fetched)
    }

    private func loadContinueReading() async {
        guard let activeServerID = appState.activeProfile?.id else {
            continueReading = []
            return
        }
        let activeServer = activeServerID.description
        appState.refreshContinueReadingActivities()
        let localActivities = history
            .filter { $0.serverID == activeServer }
            .map {
                HomeSeriesActivity(
                    serverID: $0.serverID,
                    seriesID: $0.seriesID,
                    seriesTitle: $0.seriesTitle,
                    readAt: $0.readAt
                )
            }
        let ids = HomeSyncPolicy.mergeActivities(
            appState.continueReadingActivities.filter { $0.serverID == activeServer },
            localActivities,
            limit: 20
        ).map(\.seriesID)

        let cachedByRemoteID = Dictionary(
            cachedSeries(libraryID: nil).map { ($0.key.remoteID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        // A locally recorded or cross-device activity is the immediate source
        // for this rail. Provider aggregate counters can lag a just-accepted
        // checkpoint, so they must not hide the series the user just opened.
        // Downloaded series stand in when the catalog cache lacks them, so
        // reading a download offline still appears here. Cached values win.
        let cachedLocal = HomeSyncPolicy.resolveSeries(
            ids: ids,
            from: Array(cachedByRemoteID.values)
                + HomeDownloadIndex(records: completedDownloads).standInSeries(serverID: activeServerID)
        )
        let cachedProviderValues = cachedByRemoteID.values.filter { $0.booksInProgressCount > 0 }
        let cachedProviderIDs = appState.cachedInProgressSeriesIDs(for: activeServerID)
        let cachedProvider = HomeSyncPolicy.resolveSeries(
            ids: cachedProviderIDs,
            from: Array(cachedProviderValues)
        ) + SeriesCatalogOrdering.sorted(cachedProviderValues.filter {
            !cachedProviderIDs.contains($0.key.remoteID)
        })
        let cachedRail = HomeSyncPolicy.mergeSeries(
            locallyActive: cachedLocal,
            providerActive: cachedProvider
        )
        continueReading = HomeSyncPolicy.stableRefresh(previous: continueReading, refreshed: cachedRail)

        guard let client = appState.client(for: activeServerID) else { return }
        async let providerPage = try? client.inProgressSeries(pageSize: 20)
        async let localSeries = client.series(ids: ids)
        let fetchedLocal = await localSeries.map {
            HomeSyncPolicy.preserveDetails(in: $0, from: cachedByRemoteID[$0.key.remoteID])
        }
        let fetchedProvider = await providerPage?.content
            .filter { $0.booksInProgressCount > 0 }
            .map { HomeSyncPolicy.preserveDetails(in: $0, from: cachedByRemoteID[$0.key.remoteID]) }
            ?? []
        guard !Task.isCancelled, appState.activeProfile?.id == activeServerID else { return }
        let removedLocalSeries = appState.reconcileFinishedResumeActivities(
            with: fetchedLocal,
            preservingRecentActivityFor: HomeSyncPolicy.providerProgressReconciliationGracePeriod
        )
        let resolvedLocal = HomeSyncPolicy.resolveSeries(ids: ids, from: fetchedLocal)
            .filter { !removedLocalSeries.contains($0.key.id) }
        let resolved = HomeSyncPolicy.mergeSeries(
            locallyActive: resolvedLocal,
            providerActive: fetchedProvider
        )
        if !resolved.isEmpty || continueReading.isEmpty {
            continueReading = HomeSyncPolicy.stableRefresh(previous: continueReading, refreshed: resolved)
        }
        appState.cacheInProgressSeriesIDs(fetchedProvider.map(\.key.remoteID), for: activeServerID)
        cache(fetchedLocal + fetchedProvider)
    }

    /// Shows cached books at once, then asks the server for each series'
    /// current book: the one this device last read, else Kavita's continue
    /// point. A failed lookup keeps whatever was already shown.
    private func loadResumeBooks() async {
        guard let serverID = appState.activeProfile?.id else {
            resumeBooks = [:]
            return
        }
        let rail = continueReading
        let preferred = preferredResumeBookIDs
        let cached = ContinueReadingBookPolicy.cachedBooks(
            for: rail.map(\.key.remoteID),
            preferredIDs: preferred,
            from: cachedBooks(seriesIDs: rail.map(\.key.remoteID))
        )
        resumeBooks = cached.merging(resumeBooks.filter { entry in
            rail.contains { $0.key.remoteID == entry.key }
        }) { cachedBook, _ in cachedBook }
        guard let client = appState.client(for: serverID), !rail.isEmpty else { return }
        var fetched: [String: Book] = [:]
        // A few at a time: the rail holds up to 20 series.
        for chunk in stride(from: 0, to: rail.count, by: 4).map({ Array(rail[$0..<min($0 + 4, rail.count)]) }) {
            await withTaskGroup(of: (String, Book?).self) { group in
                for series in chunk {
                    let preferredID = preferred[series.key.remoteID]
                    group.addTask {
                        let book: Book? = if let preferredID {
                            try? await client.book(id: preferredID)
                        } else {
                            try? await client.continuePoint(for: series)
                        }
                        return (series.key.remoteID, book)
                    }
                }
                for await (seriesID, book) in group {
                    if let book { fetched[seriesID] = book }
                }
            }
            guard !Task.isCancelled, appState.activeProfile?.id == serverID else { return }
        }
        resumeBooks.merge(fetched) { _, live in live }
    }

    private func cachedBooks(seriesIDs: [String]) -> [Book] {
        guard let serverID = appState.activeProfile?.id.description, !seriesIDs.isEmpty else { return [] }
        let descriptor = FetchDescriptor<CachedBookRecord>(predicate: #Predicate {
            $0.serverID == serverID && seriesIDs.contains($0.seriesID)
        })
        return ((try? appState.modelContainer.mainContext.fetch(descriptor)) ?? [])
            .compactMap { try? JSONDecoder().decode(Book.self, from: $0.payload) }
    }

    private func cache(_ seriesValues: [Series]) {
        appState.cacheSeriesForSystemIntegration(seriesValues)
    }

    private func cachedSeries(libraryID: String?) -> [Series] {
        guard let serverID = appState.activeProfile?.id.description else { return [] }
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

    private func cachedSeries(remoteIDs: [String]) -> [Series] {
        guard let serverID = appState.activeProfile?.id.description, !remoteIDs.isEmpty else { return [] }
        let descriptor = FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate {
            $0.serverID == serverID && remoteIDs.contains($0.remoteID)
        })
        return ((try? appState.modelContainer.mainContext.fetch(descriptor)) ?? [])
            .compactMap { try? JSONDecoder().decode(Series.self, from: $0.payload) }
    }
}

/// Which book each Continue Reading card shows.
enum ContinueReadingBookPolicy {
    /// A resolved book is shown only while it is the book this device last
    /// read in the series (or when this device has read none there), so a
    /// card never names one book while its play button opens another.
    static func displayedBooks(preferredIDs: [String: String], resolved: [String: Book]) -> [String: Book] {
        resolved.filter { seriesID, book in
            guard let preferred = preferredIDs[seriesID] else { return true }
            return book.key.remoteID == preferred
        }
    }

    /// Books already on this device: the preferred book when cached, else
    /// the series' most recently read unfinished book.
    static func cachedBooks(for seriesIDs: [String], preferredIDs: [String: String], from books: [Book]) -> [String: Book] {
        let bySeries = Dictionary(grouping: books, by: \.seriesKey.remoteID)
        var result: [String: Book] = [:]
        for seriesID in seriesIDs {
            let candidates = bySeries[seriesID] ?? []
            if let preferred = preferredIDs[seriesID] {
                if let book = candidates.first(where: { $0.key.remoteID == preferred }) { result[seriesID] = book }
            } else if let book = SeriesBookOrdering.inProgressBook(in: candidates) {
                result[seriesID] = book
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
    let resumeBookIDs: [String: String]?
    let resumeBooks: [String: Book]
    let isDownloaded: ((Series) -> Bool)?

    init(
        title: String,
        symbol: String,
        series: [Series],
        removal: HomeRailRemoval? = nil,
        resumeBookIDs: [String: String]? = nil,
        resumeBooks: [String: Book] = [:],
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
                                    resumeBook: resumeBooks[item.key.remoteID]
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
                                            preferredBookID: resumeBookIDs[item.key.remoteID]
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
                                        .accessibilityLabel("Resume \(resumeBooks[item.key.remoteID]?.displayTitle ?? item.title)")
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
        (resumeBooks[item.key.remoteID]?.readingProgress ?? item.readingProgress) > 0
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
