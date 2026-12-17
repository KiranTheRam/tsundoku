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
    @State private var authorLoading = false
    @State private var authorFailed = false
    @State private var authorLabels: [SeriesKey: String] = [:]
    @State private var itemsRevision = 0
    @State private var authorItems: [Series] = []
    @State private var authorIndex: [String: String] = [:]
    @State private var lastAuthorRefresh: Int?
    @State private var gridEpochs: [SeriesKey: Int] = [:]
    @AppStorage(SeriesGridColumns.storageKey) private var gridColumns = SeriesGridColumns.defaultCount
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
                    LibraryAlphabet.topAnchor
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
                    LibraryAlphabet.scroll(proxy, to: jump.id, in: index)
                }
            }
        }
        .appThemeBackground()
        .tabRootNavigation("Library")
        .onChange(of: appState.catalogLibraryConfiguration(), initial: true) { previous, configuration in
            let isFirst = configuredCatalog == nil
            configuredCatalog = configuration
            if !isFirst && previous.serverIDs != configuration.serverIDs {
                activeLoadID = nil
                items = []
                seriesIndex = [:]
                authorItems = []
                authorIndex = [:]
                authorLabels = [:]
            }
            selectFilter(CatalogSessionFilterPolicy.filter(
                remembered: appState.sessionCatalogFilters[.library],
                previous: isFirst ? nil : previous,
                configuration: configuration
            ))
        }
        .task(id: appState.catalogConnectionID) { await loadLibraries() }
        .task(id: catalogTaskID) { if usesTitlePages { await reload() } }
        .task(id: authorTaskID) { if sortsByAuthor { await loadAuthors() } }
        .onPreferenceChange(LibraryCatalogIndexes.self) { catalogIndexes = $0 }
        .onChange(of: sort) { pendingIndexLetter = nil }
        .onChange(of: scope) {
            pendingIndexLetter = nil
        }
        .onDisappear {
            pendingIndexLetter = nil
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort By", selection: sortSelection) {
                Text("Title").tag(LibrarySeriesSort.title)
                Text("Author").tag(LibrarySeriesSort.author)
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
        .accessibilityValue(sort == .title ? "Title" : "Author")
        .accessibilityIdentifier("library.sort")
    }

    /// Changing the sort animates the grid to its new order.
    private var sortSelection: Binding<LibrarySeriesSort> {
        Binding {
            sort
        } set: { newValue in
            guard newValue != sort else { return }
            let before = displayedSeries.map(\.key)
            let after = (newValue == .author && !authorItems.isEmpty ? authorItems : items).map(\.key)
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

    private var displayedSeries: [Series] { showsAuthorOrder ? authorItems : items }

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
            if isLoading || sortsByAuthor && authorLoading {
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
                if authorLoading && authorItems.isEmpty {
                    ProgressView("Sorting by author…")
                        .font(.footnote)
                        .frame(maxWidth: .infinity)
                        .transition(.opacity)
                } else if authorFailed {
                    Text("Some series or authors are unavailable. Pull down to retry.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            SeriesGrid(
                series: displayedSeries,
                authorLabels: byAuthor ? authorLabels : [:],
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
        "\(catalogTaskID):\(sort.rawValue):\(catalogRefreshRevision):\(itemsRevision):\(isLoading)"
    }

    private func loadAuthors() async {
        guard configuredCatalog != nil else { return }
        let source = authorTaskID
        let revision = catalogRefreshRevision
        let refresh = lastAuthorRefresh.map { $0 != revision } ?? false
        let loadingCatalog = isLoading
        authorLoading = true
        defer { if source == authorTaskID { authorLoading = false } }
        let groups = Dictionary(grouping: items, by: \.key.serverID)
        var cached: [ServerID: [AuthorCatalogItem]] = [:]
        for (server, series) in groups {
            cached[server] = await FolderCache.shared.writers(for: series, server: server)
        }
        guard !Task.isCancelled, source == authorTaskID else { return }
        if items.isEmpty || cached.values.contains(where: { $0.contains { $0.fetchedAt != nil || $0.writer != nil } }) {
            await displayAuthors(cached.values.flatMap { $0 }, source: source)
        }
        guard !loadingCatalog, !Task.isCancelled, source == authorTaskID else { return }
        let previous = cached
        let clients = appState.catalogClients.filter { groups[$0.profile.id] != nil }
        let responses = await ServerCatalog.fetch(clients) { client in
            let id = client.profile.id
            return try await client.authorCatalog(series: groups[id] ?? [], cached: previous[id] ?? [], refresh: refresh)
        }
        guard !Task.isCancelled, source == authorTaskID else { return }
        for response in responses {
            guard let results = try? response.result.get() else { continue }
            cached[response.serverID] = results
            await FolderCache.shared.saveWriters(results, server: response.serverID)
        }
        guard !Task.isCancelled, source == authorTaskID else { return }
        lastAuthorRefresh = revision
        let all = cached.values.flatMap { $0 }
        authorFailed = clients.count < groups.count || all.contains { $0.fetchedAt == nil }
        await displayAuthors(all, source: source)
    }

    private func displayAuthors(_ values: [AuthorCatalogItem], source: String) async {
        let snapshot = await AuthorSnapshot.make(values)
        guard !Task.isCancelled, source == authorTaskID else { return }
        let reorders = sortsByAuthor && authorItems.isEmpty && !snapshot.items.isEmpty
        withAnimation(reorders ? LibrarySortAnimation.reorder : nil) {
            if reorders { reorderGrid(from: items.map(\.key), to: snapshot.items.map(\.key)) }
            authorItems = snapshot.items
            authorLabels = snapshot.labels
            authorIndex = snapshot.index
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
        let loadID = UUID()
        let source = catalogTaskID
        let requested = filter
        let clients = appState.catalogClients.filter { requested.serverID == nil || requested.serverID == $0.profile.id }
        activeLoadID = loadID
        isLoading = true
        errorMessage = nil
        func current() -> Bool {
            !Task.isCancelled && activeLoadID == loadID && source == catalogTaskID && usesTitlePages
        }
        defer {
            if activeLoadID == loadID {
                isLoading = false
                activeLoadID = nil
                if !Task.isCancelled { resolveSeriesIndexJump() }
            }
        }
        if items.isEmpty {
            let snapshot = await LibrarySnapshot.cached(container: appState.modelContainer,
                                                         filter: requested, servers: Array(appState.catalogServerIDs))
            guard current() else { return }
            install(snapshot)
        }
        var catalog = LibraryPageAccumulator(items)
        var lastPublish = ContinuousClock.now
        // Advance each server independently. A slow server never blocks
        // another server's next page or its completed catalog.
        await withTaskGroup(of: LibraryPage.self) { group in
            for client in clients {
                group.addTask { await LibraryPage.fetch(client, page: 0, filter: requested) }
            }
            while let response = await group.next() {
                guard current() else { group.cancelAll(); return }
                let client = response.client
                switch response.result {
                case .success(let page):
                    let finished = page.isLast
                    if !finished {
                        group.addTask { await LibraryPage.fetch(client, page: page.page + 1, filter: requested) }
                    }
                    catalog.merge(page.content, from: client.profile.id, finished: finished)
                    await appState.cacheCatalogPage(page.content)
                    guard current() else { group.cancelAll(); return }
                    if !finished && !items.isEmpty && lastPublish.duration(to: .now) < .milliseconds(750) {
                        continue
                    }
                case .failure(let error):
                    if items.isEmpty { errorMessage = error.localizedDescription }
                }
                let snapshot = await LibrarySnapshot.changed(catalog.values, comparedWith: items)
                guard current() else { group.cancelAll(); return }
                if let snapshot { install(snapshot) }
                lastPublish = .now
            }
        }
    }

    private func install(_ snapshot: LibrarySnapshot) {
        itemsRevision &+= 1
        items = snapshot.items
        seriesIndex = snapshot.index
        if !items.isEmpty { errorMessage = nil }
        resolveSeriesIndexJump()
    }

    private func refreshFromServer() async {
        guard !isRefreshingFromServer else { return }
        isRefreshingFromServer = true
        defer { isRefreshingFromServer = false }
        appState.refreshVisiblePosters()
        await loadLibraries()
        if !usesTitlePages || sortsByAuthor { catalogRefreshRevision &+= 1 }
        if usesTitlePages { await reload() }
    }

    private func resolveSeriesIndexJump() {
        guard usesTitlePages, !showsAuthorOrder, let letter = pendingIndexLetter else { return }
        if let id = seriesIndex[letter] {
            indexJump = LibraryIndexJump(id: id)
        } else if isLoading {
            return
        } else if let id = LibraryAlphabet.target(for: letter, in: seriesIndex) {
            indexJump = LibraryIndexJump(id: id)
        }
        pendingIndexLetter = nil
    }

    private func selectFilter(_ filter: CatalogLibraryFilter) {
        if self.filter != filter {
            pendingIndexLetter = nil
            activeLoadID = nil
            isLoading = false
            errorMessage = nil
            items = []
            seriesIndex = [:]
            authorItems = []
            authorLabels = [:]
            authorFailed = false
            authorIndex = [:]
        }
        self.filter = filter
        appState.sessionCatalogFilters[.library] = filter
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
    /// Latin letters that removing accents does not turn into A–Z.
    private static let latinLetters: [Character: String] = [
        "Æ": "A", "Đ": "D", "Ð": "D", "Ł": "L", "Ø": "O", "Œ": "O"
    ]

    /// The index letter for a title: its first letter without accents, or
    /// "#" for digits, symbols and other scripts.
    static func letter(for title: String) -> String {
        guard let first = title.first(where: { !$0.isWhitespace }) else { return "#" }
        let folded = String(first)
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: locale)
            .uppercased(with: locale)
        guard let character = folded.first else { return "#" }
        if ("A"..."Z").contains(character) { return String(character) }
        return latinLetters[character] ?? "#"
    }

    /// The position of a title's letter in the index: "#" is 0, A is 1.
    static func rank(of title: String) -> Int {
        letters.firstIndex(of: letter(for: title)) ?? 0
    }

    /// Catalog order: by index letter, then the standard comparison. Plain
    /// `localizedStandardCompare` puts Japanese, Korean and other non-Latin
    /// titles after Z, so "#" (above A) jumped to the end of the list.
    /// Ordering by letter first keeps each letter's titles together and in
    /// the same order as the index.
    static func compare(_ lhs: String, rank lhsRank: Int, _ rhs: String, rank rhsRank: Int) -> ComparisonResult {
        if lhsRank != rhsRank { return lhsRank < rhsRank ? .orderedAscending : .orderedDescending }
        return lhs.localizedStandardCompare(rhs)
    }

    static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        compare(lhs, rank: rank(of: lhs), rhs, rank: rank(of: rhs))
    }

    /// The first entry for each letter. Entries without a title (such as
    /// series with no credited writer, listed last) belong to no letter.
    static func targets<Item>(in values: [Item], title: (Item) -> String, id: (Item) -> String) -> [String: String] {
        values.reduce(into: [:]) { targets, item in
            let title = title(item)
            guard title.contains(where: { !$0.isWhitespace }) else { return }
            let letter = letter(for: title)
            if targets[letter] == nil { targets[letter] = id(item) }
        }
    }

    /// The entry the first available letter jumps to, which is the first
    /// entry of a list in catalog order. A jump to it should show the top of
    /// the page rather than hide the header above it.
    static func firstTarget(in targets: [String: String]) -> String? {
        letters.lazy.compactMap { targets[$0] }.first
    }

    static let topAnchorID = "alphabetIndex.top"

    /// Place first in an indexed page's scroll content.
    static var topAnchor: some View {
        Color.clear.frame(height: 0).id(topAnchorID)
    }

    /// Scrolls to an index target. The first entry has nothing before it, so
    /// "#" or the first letter shows the whole page from its top, leaving
    /// nothing above to scroll to.
    @MainActor
    static func scroll(_ proxy: ScrollViewProxy, to id: String, in targets: [String: String]) {
        proxy.scrollTo(id == firstTarget(in: targets) ? topAnchorID : id, anchor: .top)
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

private struct LibraryPage: Sendable {
    let client: ServerClient
    let result: Result<PageResult<Series>, Error>

    static func fetch(_ client: ServerClient, page: Int, filter: CatalogLibraryFilter) async -> Self {
        do {
            try Task.checkCancellation()
            let result = try await client.series(page: page, pageSize: 100, libraryID: filter.libraryID?.remoteID)
            guard result.page == page, result.isLast || !result.content.isEmpty else {
                throw ServerClientError.unsupported("The server returned inconsistent catalog pages. Please refresh and try again.")
            }
            return Self(client: client, result: .success(result))
        } catch {
            return Self(client: client, result: .failure(error))
        }
    }
}

/// Keep cached rows until that specific server has sent its final page.
struct LibraryPageAccumulator {
    private(set) var values: [SeriesKey: Series]
    private var received: [ServerID: Set<SeriesKey>] = [:]

    init(_ cached: [Series]) {
        values = Dictionary(cached.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
    }

    mutating func merge(_ page: [Series], from server: ServerID, finished: Bool) {
        for item in page {
            values[item.key] = item
            received[server, default: []].insert(item.key)
        }
        if finished {
            let live = received.removeValue(forKey: server) ?? []
            values = values.filter { $0.key.serverID != server || live.contains($0.key) }
        }
    }
}

struct LibrarySnapshot: Sendable {
    let items: [Series]
    let index: [String: String]

    /// An unchanged cached catalog needs neither another sort nor a grid update.
    @concurrent static func changed(_ values: [SeriesKey: Series], comparedWith displayed: [Series]) async -> Self? {
        if values.count == displayed.count, displayed.allSatisfy({ values[$0.key] == $0 }) { return nil }
        return await sorted(values)
    }

    @concurrent static func sorted(_ values: [SeriesKey: Series]) async -> Self {
        let items = SeriesCatalogOrdering.sorted(Array(values.values))
        return Self(items: items, index: LibraryAlphabet.targets(
            in: items, title: SeriesCatalogOrdering.effectiveTitle, id: \.id
        ))
    }

    @concurrent static func cached(container: ModelContainer, filter: CatalogLibraryFilter, servers: [String]) async -> Self {
        let context = ModelContext(container)
        let descriptor: FetchDescriptor<CachedSeriesRecord>
        if let library = filter.libraryID {
            let server = library.serverID.description
            let remote = library.remoteID
            descriptor = FetchDescriptor(predicate: #Predicate { $0.serverID == server && $0.libraryID == remote })
        } else {
            let ids = filter.serverID.map { [$0.description] } ?? servers
            descriptor = FetchDescriptor(predicate: #Predicate { ids.contains($0.serverID) })
        }
        let decoder = JSONDecoder()
        let items = ((try? context.fetch(descriptor)) ?? []).compactMap { try? decoder.decode(Series.self, from: $0.payload) }
        return await sorted(LibraryPageAccumulator(items).values)
    }
}

private struct AuthorSnapshot: Sendable {
    let items: [Series]
    let labels: [SeriesKey: String]
    let index: [String: String]

    @concurrent static func make(_ values: [AuthorCatalogItem]) async -> Self {
        let sorted = AuthorCatalogItem.sorted(values)
        return Self(items: sorted.map(\.series),
                    labels: Dictionary(sorted.map { ($0.series.key, $0.displayName) }, uniquingKeysWith: { first, _ in first }),
                    index: LibraryAlphabet.targets(in: sorted, title: \.sortName, id: \.series.id))
    }
}
