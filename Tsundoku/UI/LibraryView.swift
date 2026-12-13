import SwiftData
import SwiftUI

enum LibraryCatalogScope: String, CaseIterable, Identifiable {
    case series, authors, genres, collections, readLists
    var grouping: LibraryGrouping? {
        switch self {
        case .authors: .author
        case .genres: .genre
        default: nil
        }
    }
    var id: String { rawValue }
    var title: String { self == .readLists ? "Readlists" : rawValue.capitalized }
    var systemImage: String {
        switch self {
        case .series: "square.grid.2x2"
        case .authors: "person.2"
        case .genres: "tag"
        case .collections: "rectangle.stack"
        case .readLists: "list.bullet"
        }
    }
}

struct LibraryView: View {

    @Environment(AppState.self) private var appState
    @State private var filter: CatalogLibraryFilter = .all
    @AppStorage("library.seriesSort") private var sort: LibrarySeriesSort = .title
    /// Series loads every page in both sorts, so changing the sort only
    /// reorders the same covers.
    private var usesTitlePages: Bool { scope == .series }
    private var sortsByAuthor: Bool { scope == .series && sort == .author }
    /// Until the writers arrive, author sort shows the title order.
    private var showsAuthorOrder: Bool { sortsByAuthor && !authorItems.isEmpty }
    @State private var items: [Series] = []
    @State private var authorResults = FolderResults<AuthorCatalogItem>()
    @State private var authorItems: [AuthorCatalogItem] = []
    @State private var authorIndex: [String: String] = [:]
    @State private var lastAuthorRefresh: Int?
    /// Series received since the last first page, per server; the rest of
    /// a server's series are dropped once its last page arrives.
    @State private var receivedKeys: [ServerID: Set<SeriesKey>] = [:]
    @State private var fullLoadID: UUID?
    @State private var gridEpochs: [SeriesKey: Int] = [:]
    @AppStorage(SeriesGridColumns.storageKey) private var gridColumns = SeriesGridColumns.defaultCount
    @State private var nextPages: [ServerID: Int] = [:]
    @State private var isLast = false
    @State private var isLoading = false
    @State private var activeLoadID: UUID?
    @State private var errorMessage: String?
    @Binding private var scope: LibraryCatalogScope
    @State private var configuredCatalog: CatalogLibraryConfiguration?
    @State private var isRefreshingFromServer = false
    @State private var catalogRefreshRevision = 0
    @State private var seriesIndex: [String: String] = [:]
    @State private var catalogIndexes: [LibraryCatalogScope: [String: String]] = [:]
    @State private var pendingIndexLetter: String?
    @State private var indexJump: LibraryIndexJump?
    @State private var pageTask: Task<Void, Never>?
    @State private var selectorHeight: CGFloat = 0

    init(scope: Binding<LibraryCatalogScope>) {
        _scope = scope
    }

    var body: some View {
        let index = showsAuthorOrder ? authorIndex : usesTitlePages ? seriesIndex : catalogIndexes[scope, default: [:]]
        let showsIndex = !index.isEmpty
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: !showsIndex) {
                VStack(spacing: 0) {
                    // The selector spans the full width; only the catalog
                    // below it makes room for the alphabet index.
                    VStack(spacing: 0) {
                        TabRootHeader("Library")
                        librarySelector
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { selectorHeight = $0 }
                    libraryContent
                        .padding(.trailing, showsIndex ? LibraryAlphabetIndex.reservedWidth : 0)
                }
            }
            .pullToRefresh { await refreshFromServer() }
            .tabRootCompactTitle("Library")
            .overlay(alignment: .trailing) {
                if showsIndex {
                    LibraryAlphabetIndex(
                        pendingLetter: pendingIndexLetter,
                        availableLetters: Set(index.keys)
                    ) { letter in
                        if usesTitlePages && !showsAuthorOrder {
                            pendingIndexLetter = letter
                            resolveSeriesIndexJump()
                        } else if let id = LibraryAlphabet.target(for: letter, in: index) {
                            pendingIndexLetter = nil
                            indexJump = LibraryIndexJump(id: id, scope: scope)
                        }
                    }
                    .id(scope)
                    .padding(.trailing, LibraryAlphabetIndex.edgePadding)
                    // Starts below the selector so the letters never sit on
                    // the banner, which reaches the trailing edge.
                    .padding(.top, selectorHeight)
                }
            }
            .onChange(of: indexJump) { _, jump in
                if let jump, jump.scope == scope {
                    proxy.scrollTo(jump.id, anchor: .top)
                }
            }
        }
        .appThemeBackground()
        .tabRootNavigation("Library")
        .onChange(of: appState.catalogLibraryConfiguration(), initial: true) { previous, configuration in
            let isFirst = configuredCatalog == nil
            configuredCatalog = configuration
            selectFilter(CatalogSessionFilterPolicy.filter(
                remembered: appState.sessionCatalogFilters[.library],
                previous: isFirst ? nil : previous,
                configuration: configuration
            ))
        }
        .task(id: appState.catalogConnectionID) { await loadLibraries() }
        .task(id: catalogTaskID) { if usesTitlePages { await reload() } }
        .task(id: authorTaskID) { if sortsByAuthor { await loadAuthors() } }
        .onChange(of: authorResults.revision) {
            let sorted = AuthorCatalogItem.sorted(authorResults.sources.flatMap { $0.1 })
            // Writers arriving while author sort shows the title order
            // reorder the grid like a sort change.
            let reorders = sortsByAuthor && authorItems.isEmpty && !sorted.isEmpty
            let before = displayedSeries.map(\.key)
            withAnimation(reorders ? LibrarySortAnimation.reorder : nil) {
                if reorders { reorderGrid(from: before, to: sorted.map(\.series.key)) }
                authorItems = sorted
                authorIndex = LibraryAlphabet.targets(in: sorted, title: \.sortName, id: \.series.id)
            }
        }
        .onPreferenceChange(LibraryCatalogIndexes.self) { catalogIndexes = $0 }
        .onChange(of: sort) { pendingIndexLetter = nil }
        .onChange(of: scope) {
            pendingIndexLetter = nil
            pageTask?.cancel()
        }
        .onDisappear {
            pendingIndexLetter = nil
            pageTask?.cancel()
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort By", selection: sortSelection) {
                Text("Title").tag(LibrarySeriesSort.title)
                Text("Author Last Name").tag(LibrarySeriesSort.author)
            }
            .pickerStyle(.inline)
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) {
                    Text("Sort By").font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.down").font(.caption2.bold())
                }
                .padding(.horizontal, 10)
                .fixedSize()
                Image(systemName: "arrow.up.arrow.down")
                    .frame(width: 40)
            }
            .frame(minHeight: 36)
            .foregroundStyle(sort == .title ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
            .background(Color.secondary.opacity(0.12), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .layoutPriority(2)
        .accessibilityLabel("Sort By")
        .accessibilityValue(sort == .title ? "Title" : "Author Last Name")
        .accessibilityIdentifier("library.sort")
    }

    /// Changing the sort animates the grid to its new order.
    private var sortSelection: Binding<LibrarySeriesSort> {
        Binding {
            sort
        } set: { newValue in
            guard newValue != sort else { return }
            let before = displayedSeries.map(\.key)
            let after = (newValue == .author && !authorItems.isEmpty ? authorItems.map(\.series) : items).map(\.key)
            withAnimation(LibrarySortAnimation.reorder) {
                reorderGrid(from: before, to: after)
                sort = newValue
            }
        }
    }

    private func reorderGrid(from before: [SeriesKey], to after: [SeriesKey]) {
        gridEpochs = LibrarySortAnimation.epochs(
            from: before, to: after, current: gridEpochs,
            window: SeriesGridColumns.count(stored: gridColumns, isPad: SeriesGridColumns.isPad) * LibrarySortAnimation.glideRows
        )
    }

    private var displayedSeries: [Series] { showsAuthorOrder ? authorItems.map(\.series) : items }

    private var scopeMenu: some View {
        Menu {
            Picker("Catalog", selection: $scope) {
                ForEach(LibraryCatalogScope.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            CatalogMenuLabel(systemImage: scope.systemImage, title: scope.title)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Catalog")
        .accessibilityValue(scope.title)
        .accessibilityIdentifier("library.scopePicker")
    }

    /// The library menu, or the servers that collections and readlists
    /// span, with the catalog menu on the trailing side.
    private var librarySelector: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if isServerWideScope {
                    Label(appState.catalogProfiles.count == 1 ? appState.catalogProfiles[0].name : "All Servers",
                          systemImage: "books.vertical")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    LibraryFilterMenu(
                        profiles: appState.catalogProfiles,
                        libraries: libraries,
                        selection: filter,
                        identifier: "library.libraryMenu",
                        select: { if $0 != filter { selectFilter($0) } }
                    )
                    if scope == .series { sortMenu }
                }
                Spacer(minLength: 0)
                scopeMenu.fixedSize()
            }
            if isServerWideScope {
                Label(
                    "Kavita collections and reading lists span all libraries.",
                    systemImage: "info.circle"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal)
        .padding(.bottom, 12)
    }

    @ViewBuilder private var libraryContent: some View {
        if scope == .collections {
            CollectionsCatalogView(refreshRevision: catalogRefreshRevision)
        } else if scope == .readLists {
            ReadListsCatalogView(refreshRevision: catalogRefreshRevision)
        } else if let grouping = scope.grouping {
            LibraryFoldersView(grouping: grouping, filter: filter, refreshRevision: catalogRefreshRevision)
                .id("\(grouping):\(filter)")
        } else if !showsAuthorOrder && items.isEmpty {
            if isLoading || sortsByAuthor && authorResults.loading {
                SeriesGridSkeleton().padding()
            } else if let errorMessage {
                LoadFailureView(title: "Couldn't load the library", message: errorMessage) {
                    Task { await reload() }
                }
                .frame(minHeight: 350)
            } else {
                ContentUnavailableView("No series", systemImage: "books.vertical", description: Text("This library is empty or unavailable."))
                    .frame(minHeight: 350)
            }
        } else {
            // A single branch for both sorts keeps the grid's identity.
            seriesCatalog
        }
    }

    /// One grid for both sorts: the covers keep their identity, so changing
    /// the sort (or the writers arriving) slides them to their new places.
    private var seriesCatalog: some View {
        let byAuthor = showsAuthorOrder
        return VStack(spacing: 12) {
            if sortsByAuthor {
                if authorResults.loading && authorItems.isEmpty {
                    ProgressView("Sorting by author…")
                        .font(.footnote)
                        .frame(maxWidth: .infinity)
                        .transition(.opacity)
                } else if authorResults.failed || authorItems.contains(where: { $0.fetchedAt == nil }) {
                    Text("Some series or authors are unavailable. Pull down to retry.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            SeriesGrid(
                series: displayedSeries,
                onLoadMore: byAuthor || isLast ? nil : { loadMore() },
                authorLabels: byAuthor
                    ? Dictionary(authorItems.map { ($0.series.key, $0.displayName) }, uniquingKeysWith: { first, _ in first })
                    : [:],
                identityEpochs: gridEpochs
            )
        }
        .padding()
    }


    private var libraries: [CatalogLibrary] { appState.catalogLibraries }

    private var isServerWideScope: Bool {
        (scope == .collections || scope == .readLists) && !appState.catalogClients.isEmpty
    }

    private var catalogTaskID: String {
        "\(appState.catalogConnectionID):\(configuredCatalog != nil):\(scope.rawValue):\(String(describing: filter))"
    }

    private var authorTaskID: String {
        "\(catalogTaskID):\(sort.rawValue):\(catalogRefreshRevision)"
    }

    /// Every series with its first credited writer. Writers are cached for
    /// a day; a pull to refresh looks them up again.
    private func loadAuthors() async {
        guard configuredCatalog != nil else { return }
        let refresh = lastAuthorRefresh.map { $0 != catalogRefreshRevision } ?? false
        lastAuthorRefresh = catalogRefreshRevision
        let library = filter.libraryID?.remoteID
        let serverFilter = filter.serverID
        let servers = appState.catalogProfiles.map(\.id).filter { serverFilter == nil || $0 == serverFilter }
        await authorResults.load(servers: servers, clients: appState.catalogClients,
                                 key: "author-sort:\(library ?? "all")") { client, cached in
            try await client.authorCatalog(libraryID: library, cached: cached, refresh: refresh)
        }
    }

    private func loadLibraries() async {
        let refreshed = await appState.refreshCatalogLibraries()
        if let fallback = filter.fallback(afterRefreshing: refreshed, libraries: libraries) {
            selectFilter(fallback)
        }
    }

    private func reload() async {
        guard configuredCatalog != nil else { return }
        pageTask?.cancel()
        isLast = false
        let cached = cachedSeries(for: filter)
        if !cached.isEmpty || items.isEmpty { setItems(cached) }
        // Kavita pages follow its own sort names, which keep a leading
        // "The", so the local order is only right once every page is here.
        let loadID = UUID()
        fullLoadID = loadID
        defer { if fullLoadID == loadID { fullLoadID = nil } }
        var loaded = await loadPage(replacing: true)
        while loaded, !isLast, !Task.isCancelled, fullLoadID == loadID {
            resolveSeriesIndexJump(canLoadMore: false)
            loaded = await loadPage(replacing: false)
        }
        if !Task.isCancelled, fullLoadID == loadID {
            fullLoadID = nil
            resolveSeriesIndexJump(canLoadMore: loaded)
        }
    }

    private func refreshFromServer() async {
        guard !isRefreshingFromServer else { return }
        isRefreshingFromServer = true
        defer { isRefreshingFromServer = false }
        await appState.refreshPosterArtwork()
        await loadLibraries()
        if !usesTitlePages || sortsByAuthor { catalogRefreshRevision &+= 1 }
        if usesTitlePages { await reload() }
    }

    private func loadMore() {
        guard !isLoading, !isLast, usesTitlePages, pageTask == nil, fullLoadID == nil else { return }
        pageTask = Task {
            let loaded = await loadPage(replacing: false)
            pageTask = nil
            if !Task.isCancelled { resolveSeriesIndexJump(canLoadMore: loaded) }
        }
    }

    private func loadPage(replacing: Bool) async -> Bool {
        guard replacing || !isLoading, configuredCatalog == appState.catalogLibraryConfiguration() else { return false }
        let requestedFilter = filter
        let clients = appState.catalogClients.filter {
            (requestedFilter.serverID == nil || requestedFilter.serverID == $0.profile.id)
                && (replacing || nextPages[$0.profile.id] != nil)
        }
        guard !clients.isEmpty else { return false }
        let selectionID = appState.catalogSelectionID
        let requestedPages = replacing ? [:] : nextPages
        let loadID = UUID()
        activeLoadID = loadID
        isLoading = true
        defer {
            if activeLoadID == loadID {
                isLoading = false
                activeLoadID = nil
            }
        }
        let responses = await ServerCatalog.fetch(clients) { client in
            try await client.series(
                page: requestedPages[client.profile.id, default: 0],
                pageSize: 100,
                libraryID: requestedFilter.libraryID?.remoteID
            )
        }
        guard !Task.isCancelled, activeLoadID == loadID, appState.catalogSelectionID == selectionID,
              requestedFilter == filter else { return false }
        if replacing {
            nextPages = [:]
            receivedKeys = [:]
        }
        var values = Dictionary(items.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var succeeded = false
        for response in responses {
            switch response.result {
            case .success(let result):
                succeeded = true
                for series in result.content { values[series.key] = series }
                receivedKeys[response.serverID, default: []].formUnion(result.content.map(\.key))
                let finished = result.isLast || result.page < requestedPages[response.serverID, default: 0]
                nextPages[response.serverID] = finished ? nil : result.page + 1
                // Cached series stay visible while pages arrive; once the
                // last page is in, those the server no longer has go.
                if finished, let received = receivedKeys[response.serverID] {
                    values = values.filter { $0.key.serverID != response.serverID || received.contains($0.key) }
                }
                cache(result.content)
            case .failure(let error):
                if items.isEmpty { errorMessage = error.localizedDescription }
                if !replacing { nextPages[response.serverID] = nil }
            }
        }
        if succeeded { errorMessage = nil }
        isLast = nextPages.isEmpty
        setItems(SeriesCatalogOrdering.sorted(Array(values.values)))
        return succeeded
    }

    private func setItems(_ values: [Series]) {
        items = values
        seriesIndex = LibraryAlphabet.targets(in: values, title: SeriesCatalogOrdering.effectiveTitle, id: \.id)
    }

    private func resolveSeriesIndexJump(canLoadMore: Bool = true) {
        guard usesTitlePages, !showsAuthorOrder, !isLoading, let letter = pendingIndexLetter else { return }
        if let id = seriesIndex[letter] {
            indexJump = LibraryIndexJump(id: id)
        } else if fullLoadID != nil, !isLast {
            return // The remaining pages are on their way.
        } else if canLoadMore, !isLast, !appState.catalogClients.isEmpty {
            loadMore()
            return
        } else if let id = LibraryAlphabet.target(for: letter, in: seriesIndex) {
            indexJump = LibraryIndexJump(id: id)
        }
        pendingIndexLetter = nil
    }

    private func cache(_ values: [Series]) {
        appState.cacheSeriesForSystemIntegration(values)
    }

    private func cachedSeries(for filter: CatalogLibraryFilter) -> [Series] {
        let records: [CachedSeriesRecord]
        if let libraryID = filter.libraryID {
            let server = libraryID.serverID.description
            let remote = libraryID.remoteID
            let descriptor = FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate {
                $0.serverID == server && $0.libraryID == remote
            })
            records = (try? appState.modelContainer.mainContext.fetch(descriptor)) ?? []
        } else {
            let ids = filter.serverID.map { [$0.description] } ?? Array(appState.catalogServerIDs)
            let descriptor = FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate { ids.contains($0.serverID) })
            records = (try? appState.modelContainer.mainContext.fetch(descriptor)) ?? []
        }
        return SeriesCatalogOrdering.sorted(records.compactMap { try? JSONDecoder().decode(Series.self, from: $0.payload) })
    }

    private func invalidateLoad() {
        pendingIndexLetter = nil
        pageTask?.cancel()
        activeLoadID = nil
        fullLoadID = nil
        receivedKeys = [:]
        isLoading = false
        nextPages = [:]
        isLast = false
        errorMessage = nil
    }

    private func selectFilter(_ filter: CatalogLibraryFilter) {
        invalidateLoad()
        if self.filter != filter {
            authorItems = []
            authorIndex = [:]
        }
        self.filter = filter
        appState.sessionCatalogFilters[.library] = filter
        setItems(cachedSeries(for: filter))
    }

}

/// The Library's sort change: quick, without overshoot. Covers that move
/// a few rows glide to their new places; covers that move farther fade out
/// and in where they belong, since sliding them across hundreds of rows
/// emptied the screen mid-animation.
enum LibrarySortAnimation {
    static let reorder: Animation = .snappy(duration: 0.35, extraBounce: 0)
    /// How many rows a cover may move and still glide.
    static let glideRows = 3

    /// Gives each series that moves more than `window` places (or appears
    /// in only one order) a new identity for the reorder.
    static func epochs(
        from before: [SeriesKey], to after: [SeriesKey],
        current: [SeriesKey: Int], window: Int
    ) -> [SeriesKey: Int] {
        let oldIndex = Dictionary(before.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        var epochs = current
        for (index, key) in after.enumerated() {
            if let old = oldIndex[key], abs(old - index) <= window { continue }
            epochs[key, default: 0] &+= 1
        }
        return epochs
    }
}

private struct LibraryIndexJump: Equatable {
    let id: String
    var scope: LibraryCatalogScope = .series
    private let revision = UUID()
}

struct LibraryCatalogIndexes: PreferenceKey {
    static let defaultValue: [LibraryCatalogScope: [String: String]] = [:]

    static func reduce(value: inout [LibraryCatalogScope: [String: String]], nextValue: () -> [LibraryCatalogScope: [String: String]]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

enum LibraryAlphabet {
    static let letters = ["#"] + "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init)
    private static let locale = Locale(identifier: "en_US_POSIX")

    static func letter(for title: String) -> String {
        let folded = title.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: locale)
            .uppercased(with: locale)
        guard let first = folded.first, ("A"..."Z").contains(first) else { return "#" }
        return String(first)
    }

    static func targets<Item>(in values: [Item], title: (Item) -> String, id: (Item) -> String) -> [String: String] {
        values.reduce(into: [:]) { targets, item in
            let letter = letter(for: title(item))
            if targets[letter] == nil { targets[letter] = id(item) }
        }
    }

    static func target(for letter: String, in targets: [String: String]) -> String? {
        guard let index = letters.firstIndex(of: letter) else { return nil }
        return letters[index...].lazy.compactMap { targets[$0] }.first
            ?? letters[..<index].reversed().lazy.compactMap { targets[$0] }.first
    }
}

/// One menu that chooses what Library and Downloads show: All Libraries,
/// then each server's libraries in a section named after the server (with
/// one server, just its libraries).
struct LibraryFilterMenu: View {
    let profiles: [ServerProfile]
    let libraries: [CatalogLibrary]
    let selection: CatalogLibraryFilter
    /// The menu's accessibility identifier.
    let identifier: String
    let select: (CatalogLibraryFilter) -> Void

    var body: some View {
        let options = LibraryFilterMenuOptions(profiles: profiles, libraries: libraries, selection: selection)
        Menu {
            option("All Libraries", isSelected: options.isAllLibrariesSelected) { select(.all) }
            ForEach(options.sections) { section in
                Section(options.showsServerNames ? section.title : "") {
                    ForEach(section.libraries) { library in
                        option(library.title, isSelected: selection.libraryID == library.id) {
                            select(.library(library.id))
                        }
                    }
                }
            }
        } label: {
            CatalogMenuLabel(systemImage: "books.vertical", title: options.title)
        }
        .buttonStyle(.plain)
        .layoutPriority(1)
        .accessibilityLabel("Library")
        .accessibilityValue(options.title)
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private func option(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if isSelected {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }
}

/// The capsule label shared by the Library's and Downloads' menus.
struct CatalogMenuLabel: View {
    let systemImage: String
    let title: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 36)
        .background(Color.secondary.opacity(0.12), in: Capsule())
        .contentShape(Capsule())
    }
}

/// What the library menu lists and shows for a selection.
struct LibraryFilterMenuOptions {
    struct ServerSection: Identifiable {
        let id: ServerID
        let title: String
        let libraries: [CatalogLibrary]
    }

    let profiles: [ServerProfile]
    let libraries: [CatalogLibrary]
    let selection: CatalogLibraryFilter

    var showsServerNames: Bool { profiles.count > 1 }

    /// With one server, the whole server is All Libraries.
    var isAllLibrariesSelected: Bool {
        showsServerNames ? selection == .all : selection.libraryID == nil
    }

    /// The menu's label: All Libraries, the library (with its server when
    /// there are several), or a whole server chosen as the default in
    /// Settings.
    var title: String {
        switch selection {
        case .all:
            return "All Libraries"
        case .server(let server):
            let name = profiles.first { $0.id == server }?.name ?? "Server"
            return showsServerNames ? "All on \(name)" : "All Libraries"
        case .library(let id):
            guard let library = libraries.first(where: { $0.id == id }) else { return "Library" }
            return showsServerNames ? library.name : library.title
        }
    }

    /// Each server's libraries, in server order; servers without libraries
    /// are left out.
    var sections: [ServerSection] {
        profiles.compactMap { server in
            let owned = libraries.filter { $0.id.serverID == server.id }
            return owned.isEmpty ? nil : ServerSection(id: server.id, title: server.name, libraries: owned)
        }
    }
}

/// The A–Z index on the trailing edge of Library and Downloads.
struct LibraryAlphabetIndex: View {
    let pendingLetter: String?
    let availableLetters: Set<String>
    let accessibilityName: String
    let identifier: String
    let jump: (String) -> Void
    @GestureState private var isScrubbing = false
    @State private var activeLetter: String?
    @State private var accessibilityLetter = "A"
    private let bubbleSize: CGFloat = 48
    /// Trailing space the catalog leaves for the index column. The column
    /// itself is 30 points (28 plus 2 of edge padding); the catalog's own
    /// 16-point padding covers the rest, leaving a 4-point gap between the
    /// covers and the column.
    static let reservedWidth: CGFloat = 18
    /// Space between the index column and the screen edge.
    static let edgePadding: CGFloat = 2

    init(
        pendingLetter: String?,
        availableLetters: Set<String>,
        accessibilityName: String = "Library alphabet index",
        identifier: String = "library.alphabetIndex",
        jump: @escaping (String) -> Void
    ) {
        self.pendingLetter = pendingLetter
        self.availableLetters = availableLetters
        self.accessibilityName = accessibilityName
        self.identifier = identifier
        self.jump = jump
    }

    var body: some View {
        GeometryReader { proxy in
            let spacing = min(18, max(0, proxy.size.height - 12) / CGFloat(LibraryAlphabet.letters.count))
            let height = spacing * CGFloat(LibraryAlphabet.letters.count)
            VStack(spacing: 0) {
                ForEach(LibraryAlphabet.letters, id: \.self) { letter in
                    let isActive = letter == (activeLetter ?? pendingLetter)
                    Text(letter)
                        .font(.system(size: min(12, spacing), weight: .semibold, design: .monospaced))
                        .foregroundStyle(isActive ? AnyShapeStyle(.tint) :
                            availableLetters.contains(letter) ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                        .frame(width: 28, height: spacing)
                }
            }
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isScrubbing) { _, isScrubbing, _ in isScrubbing = true }
                    .onChanged { value in
                        guard height > 0 else { return }
                        let offset = min(max(0, value.location.y), height)
                        let index = min(Int(offset / spacing), LibraryAlphabet.letters.count - 1)
                        let letter = LibraryAlphabet.letters[index]
                        guard activeLetter != letter else { return }
                        activeLetter = letter
                        accessibilityLetter = letter
                        jump(letter)
                    }
                    .onEnded { _ in activeLetter = nil }
            )
            .frame(maxHeight: .infinity)
            .overlay {
                if isScrubbing, let activeLetter,
                   let index = LibraryAlphabet.letters.firstIndex(of: activeLetter) {
                    let rowCenter = (proxy.size.height - height) / 2 + (CGFloat(index) + 0.5) * spacing
                    let inset = min(bubbleSize / 2, proxy.size.height / 2)
                    letterBubble(activeLetter)
                        .position(x: -bubbleSize / 2 - 8,
                                  y: min(max(rowCenter, inset), proxy.size.height - inset))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onChange(of: isScrubbing) { _, isScrubbing in
                if !isScrubbing { activeLetter = nil }
            }
        }
        .frame(width: 28)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(accessibilityLetter)
        .accessibilityIdentifier(identifier)
        .accessibilityAdjustableAction { direction in
            guard let index = LibraryAlphabet.letters.firstIndex(of: accessibilityLetter) else { return }
            let delta = direction == .increment ? 1 : -1
            let next = min(max(0, index + delta), LibraryAlphabet.letters.count - 1)
            accessibilityLetter = LibraryAlphabet.letters[next]
            jump(accessibilityLetter)
        }
    }

    private func letterBubble(_ letter: String) -> some View {
        let label = Text(letter)
            .font(.system(size: 26, weight: .bold, design: .monospaced))
            .foregroundStyle(.primary)
            .frame(width: bubbleSize, height: bubbleSize)
        return Group {
            if #available(iOS 26, *) {
                label.glassEffect(.regular, in: .circle)
            } else {
                label.background(.regularMaterial, in: Circle())
            }
        }
    }
}
