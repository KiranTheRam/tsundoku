import SwiftData
import SwiftUI

enum LibraryCatalogScope: String, CaseIterable, Identifiable {
    case series, collections, readLists
    var id: String { rawValue }
    var title: String { self == .readLists ? "Readlists" : rawValue.capitalized }
}

struct LibraryView: View {

    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    @State private var filter: CatalogLibraryFilter = .all
    @State private var items: [Series] = []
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
        let index = scope == .series ? seriesIndex : catalogIndexes[scope, default: [:]]
        let showsIndex = !index.isEmpty
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: !showsIndex) {
                VStack(spacing: 0) {
                    // The selector spans the full width; only the catalog
                    // below it makes room for the alphabet index.
                    VStack(spacing: 0) {
                        TabRootHeader("Library") { scopeMenu }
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
                        if scope == .series {
                            pendingIndexLetter = letter
                            resolveSeriesIndexJump()
                        } else if let id = LibraryAlphabet.target(for: letter, in: index) {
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
        .task(id: catalogTaskID) { if scope == .series { await reload() } }
        .onPreferenceChange(LibraryCatalogIndexes.self) { catalogIndexes = $0 }
        .onChange(of: scope) {
            pendingIndexLetter = nil
            pageTask?.cancel()
        }
        .onDisappear {
            pendingIndexLetter = nil
            pageTask?.cancel()
        }
    }

    /// Series, Collections or Readlists, chosen from a menu level with the
    /// title.
    private var scopeMenu: some View {
        Menu {
            Picker("Catalog", selection: $scope) {
                ForEach(LibraryCatalogScope.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 6) {
                Text(scope.title)
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.body.weight(.semibold))
        }
        .buttonStyle(.glass)
        .accessibilityLabel("Catalog")
        .accessibilityValue(scope.title)
        .accessibilityIdentifier("library.scopePicker")
    }

    private var librarySelector: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isServerWideScope {
                HStack {
                    Label(appState.catalogProfiles.count == 1 ? appState.catalogProfiles[0].name : "All Servers",
                          systemImage: "books.vertical.fill")
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    selectorActions
                }
                .padding(.horizontal)
                Label(
                    "Kavita collections and reading lists span all libraries.",
                    systemImage: "info.circle"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
                .padding(.bottom, 12)
            } else {
                LibraryServerSelector(
                    profiles: appState.catalogProfiles,
                    libraries: libraries,
                    selection: filter,
                    menuIdentifier: "library.serverMenu",
                    select: { if $0 != filter { selectFilter($0) } }
                ) { selectorActions }
            }
        }
        .padding(.top, 10)
        .background(appState.appAppearanceSettings.theme.design(for: colorScheme).surface)
    }

    @ViewBuilder private var selectorActions: some View {
        Text(selectedLibraryName)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    @ViewBuilder private var libraryContent: some View {
        if scope == .collections {
            CollectionsCatalogView(refreshRevision: catalogRefreshRevision)
        } else if scope == .readLists {
            ReadListsCatalogView(refreshRevision: catalogRefreshRevision)
        } else if isLoading && items.isEmpty {
            SeriesGridSkeleton().padding()
        } else if let errorMessage, items.isEmpty {
            LoadFailureView(title: "Couldn't load the library", message: errorMessage) {
                Task { await reload() }
            }
            .frame(minHeight: 350)
        } else if items.isEmpty {
            ContentUnavailableView("No series", systemImage: "books.vertical", description: Text("This library is empty or unavailable."))
                .frame(minHeight: 350)
        } else {
            SeriesGrid(series: items, onLoadMore: isLast ? nil : { loadMore() })
                .padding()
        }
    }

    private var selectedLibraryName: String {
        if isServerWideScope { return "All Libraries" }
        if filter == .all, appState.catalogProfiles.count > 1 { return "All Servers" }
        if case .server(let server) = filter, appState.catalogProfiles.count > 1 {
            return "All on " + (appState.catalogProfiles.first { $0.id == server }?.name ?? "Server")
        }
        guard let selectedLibrary = filter.libraryID else { return "All Libraries" }
        return libraries.first(where: { $0.id == selectedLibrary })?.name ?? "Selected Library"
    }

    private var libraries: [CatalogLibrary] { appState.catalogLibraries }

    private var isServerWideScope: Bool {
        scope != .series && !appState.catalogClients.isEmpty
    }

    private var catalogTaskID: String {
        "\(appState.catalogConnectionID):\(configuredCatalog != nil):\(scope.rawValue):\(String(describing: filter))"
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
        let loaded = await loadPage(replacing: true)
        if !Task.isCancelled { resolveSeriesIndexJump(canLoadMore: loaded) }
    }

    private func refreshFromServer() async {
        guard !isRefreshingFromServer else { return }
        isRefreshingFromServer = true
        defer { isRefreshingFromServer = false }
        await appState.refreshPosterArtwork()
        await loadLibraries()
        if scope == .series { await reload() }
        else { catalogRefreshRevision &+= 1 }
    }

    private func loadMore() {
        guard !isLoading, !isLast, scope == .series, pageTask == nil else { return }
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
        if replacing { nextPages = [:] }
        var values = Dictionary(items.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var succeeded = false
        for response in responses {
            switch response.result {
            case .success(let result):
                succeeded = true
                if replacing { values = values.filter { $0.key.serverID != response.serverID } }
                for series in result.content { values[series.key] = series }
                nextPages[response.serverID] = result.isLast || result.page < requestedPages[response.serverID, default: 0]
                    ? nil : result.page + 1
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
        guard scope == .series, !isLoading, let letter = pendingIndexLetter else { return }
        if let id = seriesIndex[letter] {
            indexJump = LibraryIndexJump(id: id)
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
        isLoading = false
        nextPages = [:]
        isLast = false
        errorMessage = nil
    }

    private func selectFilter(_ filter: CatalogLibraryFilter) {
        invalidateLoad()
        self.filter = filter
        appState.sessionCatalogFilters[.library] = filter
        setItems(cachedSeries(for: filter))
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

/// The visible page is independent of the active catalog filter.
struct LibraryServerSelector<Trailing: View>: View {
    @Environment(AppState.self) private var appState
    let profiles: [ServerProfile]
    let libraries: [CatalogLibrary]
    let selection: CatalogLibraryFilter
    let menuIdentifier: String
    let select: (CatalogLibraryFilter) -> Void
    @ViewBuilder let trailing: () -> Trailing

    /// Device-local, shared by Library and Downloads: one scrolling row of
    /// bubbles instead of the wrapped grid.
    @AppStorage(LibrarySelectorLayout.collapsedKey) private var storedCollapsed = false
    /// A change to `@AppStorage` loses its animation, so the toggle animates
    /// this copy and saves the stored value alongside it.
    @State private var animatedCollapsed: Bool?
    private var isCollapsed: Bool { animatedCollapsed ?? storedCollapsed }
    /// The server page in view (expanded, several servers).
    @State private var visiblePage: LibrarySelectorPage?
    /// The bubble at the centre of the collapsed row; setting it scrolls.
    @State private var visibleChip: LibrarySelectorChipID?
    @Namespace private var chipSpace

    var body: some View {
        let librariesByServer = Dictionary(grouping: libraries, by: \.id.serverID)
        let groups = profiles
        let isMultiServer = groups.count > 1
        // The header names the server whose bubbles are in view; the
        // trailing text says what is selected.
        let shownServer = isCollapsed ? visibleChip?.serverID : visiblePage?.serverID
        let visibleServer = groups.first { $0.id == shownServer } ?? groups.first
        HStack {
            if isMultiServer {
                serverMenu(groups: groups, visibleServer: visibleServer)
            } else {
                serverHeading(groups.first?.name ?? profiles.first?.name ?? "Library")
            }
            Spacer(minLength: 8)
            trailing()
            collapseButton
        }
        .padding(.horizontal)

        Group {
            if isCollapsed {
                collapsedRow(groups: groups, librariesByServer: librariesByServer, isMultiServer: isMultiServer)
            } else if isMultiServer {
                pagedGrid(groups: groups, librariesByServer: librariesByServer)
            } else {
                LibraryChipGrid {
                    singleServerChips
                }
            }
        }
        .onChange(of: storedCollapsed) { _, _ in
            // Follow a toggle made on the other screen's selector.
            animatedCollapsed = nil
        }
        .onChange(of: visiblePage) { _, page in
            if let server = page?.serverID { appState.sessionSelectorServers[menuIdentifier] = server }
        }
        .onChange(of: visibleChip) { _, chip in
            if let chip { appState.sessionSelectorChips[menuIdentifier] = chip }
        }
    }

    @ViewBuilder private var singleServerChips: some View {
        chip("All Libraries", id: .all, isSelected: selection.libraryID == nil) { select(.all) }
        ForEach(libraries) { library in
            chip(library.name, id: .library(library.id), isSelected: selection.libraryID == library.id) {
                select(.library(library.id))
            }
        }
    }

    private var collapseButton: some View {
        Button {
            let collapsed = !isCollapsed
            withAnimation(LibrarySelectorLayout.collapseAnimation) { animatedCollapsed = collapsed }
            storedCollapsed = collapsed
        } label: {
            Image(systemName: "chevron.up")
                .font(.subheadline.weight(.semibold))
                .rotationEffect(.degrees(isCollapsed ? 180 : 0))
                .frame(width: 32, height: 32)
                .background(Color.secondary.opacity(0.12), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isCollapsed ? "Show all libraries" : "Show libraries in one row")
        .accessibilityIdentifier("librarySelector.collapse")
    }

    private func serverMenu(groups: [ServerProfile], visibleServer: ServerProfile?) -> some View {
        Menu {
            Button {
                select(.all)
            } label: {
                if selection == .all {
                    Label("All Servers", systemImage: "checkmark")
                } else {
                    Text("All Servers")
                }
            }
            Divider()
            ForEach(groups) { server in
                Button {
                    // Selects the whole server and brings its bubbles into view.
                    if selection != .server(server.id) { select(.server(server.id)) }
                    show(server.id)
                } label: {
                    if selection.serverID == server.id {
                        Label(server.name, systemImage: "checkmark")
                    } else {
                        Text(server.name)
                    }
                }
            }
        } label: {
            serverHeading(visibleServer?.name ?? "All Servers", showsChevron: true)
                .contentTransition(.opacity)
                .animation(.snappy, value: visibleServer?.id)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(visibleServer?.name ?? "All Servers")
        .accessibilityHint("Shows every server, or one server and its libraries")
        .accessibilityIdentifier(menuIdentifier)
    }

    private func show(_ server: ServerID) {
        withAnimation(.snappy) {
            if isCollapsed {
                visibleChip = .server(server)
            } else {
                visiblePage = .server(server)
            }
        }
    }

    /// One page per server; All Servers is chosen from the server menu. The
    /// row takes the tallest page's height, so the catalog below stays put
    /// while swiping. Dots under the pages show that there is more to swipe
    /// to.
    private func pagedGrid(groups: [ServerProfile], librariesByServer: [ServerID: [CatalogLibrary]]) -> some View {
        let pages = groups.map { LibrarySelectorPage.server($0.id) }
        let selectedPage = LibrarySelectorPage.page(for: selection, servers: groups.map(\.id))
        return VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(groups) { server in
                        LibraryChipGrid(bottomPadding: LibrarySelectorLayout.pagedGridBottomPadding) {
                            serverChips(server, libraries: librariesByServer[server.id, default: []])
                        }
                        .containerRelativeFrame(.horizontal)
                        .id(LibrarySelectorPage.server(server.id))
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $visiblePage)
            .onChange(of: selection.serverID) { _, _ in
                if let selectedPage { withAnimation(.snappy) { visiblePage = selectedPage } }
            }
            .task {
                // Setting the position before the first layout is ignored,
                // which left the dots on one page and the bubbles on another.
                await Task.yield()
                visiblePage = LibrarySelectorPage.opening(
                    remembered: appState.sessionSelectorServers[menuIdentifier],
                    selection: selectedPage,
                    pages: pages
                )
            }
            LibrarySelectorPageDots(pages: pages, current: visiblePage ?? pages.first ?? .all)
                .padding(.bottom, LibrarySelectorLayout.dotsBottomPadding)
        }
    }

    /// Every bubble in one row that scrolls sideways. It reopens where it was
    /// left this session, else on the selection.
    private func collapsedRow(
        groups: [ServerProfile],
        librariesByServer: [ServerID: [CatalogLibrary]],
        isMultiServer: Bool
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if isMultiServer {
                    ForEach(groups) { server in
                        serverChips(server, libraries: librariesByServer[server.id, default: []])
                    }
                } else {
                    singleServerChips
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal)
        }
        .scrollPosition(id: $visibleChip, anchor: .center)
        .padding(.bottom, 12)
        .task {
            await Task.yield()
            visibleChip = appState.sessionSelectorChips[menuIdentifier]
                ?? LibrarySelectorChipID(selection, isMultiServer: isMultiServer)
        }
        .onChange(of: selection) { _, selection in
            withAnimation(.snappy) { visibleChip = LibrarySelectorChipID(selection, isMultiServer: isMultiServer) }
        }
    }

    @ViewBuilder private func serverChips(_ server: ServerProfile, libraries: [CatalogLibrary]) -> some View {
        chip("All on \(server.name)", id: .server(server.id), isSelected: selection == .server(server.id)) {
            select(.server(server.id))
        }
        ForEach(libraries) { library in
            chip(library.title, id: .library(library.id), isSelected: selection == .library(library.id)) {
                select(.library(library.id))
            }
            .accessibilityLabel("Show \(library.name)")
        }
    }

    /// A bubble that glides between the grid and the collapsed row.
    private func chip(
        _ title: String,
        id: LibrarySelectorChipID,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        LibraryFilterChip(title: title, isSelected: isSelected, select: action)
            .matchedGeometryEffect(id: id, in: chipSpace)
            .id(id)
    }

    private func serverHeading(_ name: String, showsChevron: Bool = false) -> some View {
        HStack(spacing: 6) {
            Label(name, systemImage: "books.vertical.fill")
                .lineLimit(1)
            if showsChevron {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
        }
        .font(.headline)
        .layoutPriority(1)
    }
}

enum LibrarySelectorLayout {
    static let collapsedKey = "librarySelector.collapsed"
    static let collapseAnimation = Animation.smooth(duration: 0.45)
    /// The paged grid leaves less space under its bubbles because the page
    /// dots sit there.
    static let pagedGridBottomPadding: CGFloat = 8
    static let dotsBottomPadding: CGFloat = 10
}

enum LibrarySelectorPage: Hashable {
    case all, server(ServerID)

    var serverID: ServerID? {
        if case .server(let id) = self { return id }
        return nil
    }

    var firstChip: LibrarySelectorChipID {
        serverID.map(LibrarySelectorChipID.server) ?? .all
    }

    /// The page the paged grid opens on: where it was left this session,
    /// else the selection's server, else the first.
    static func opening(
        remembered: ServerID?,
        selection: LibrarySelectorPage?,
        pages: [LibrarySelectorPage]
    ) -> LibrarySelectorPage? {
        if let remembered, pages.contains(.server(remembered)) { return .server(remembered) }
        return selection ?? pages.first
    }

    /// The server page that shows `filter`; nil for every server, which has
    /// no page of its own.
    static func page(for filter: CatalogLibraryFilter, servers: [ServerID]) -> LibrarySelectorPage? {
        guard let server = filter.serverID, servers.contains(server) else { return nil }
        return .server(server)
    }
}

enum LibrarySelectorChipID: Hashable {
    case all, server(ServerID), library(CatalogLibraryID)

    var serverID: ServerID? {
        switch self {
        case .all: nil
        case .server(let id): id
        case .library(let id): id.serverID
        }
    }

    /// The bubble that shows `filter` as selected. A single server has no
    /// per-server bubble: All Libraries stands for the whole server.
    init(_ filter: CatalogLibraryFilter, isMultiServer: Bool) {
        if let library = filter.libraryID {
            self = .library(library)
        } else if isMultiServer, let server = filter.serverID {
            self = .server(server)
        } else {
            self = .all
        }
    }
}

/// Small dots under the paged bubbles: one per page, the visible page
/// filled. They show that the bubbles swipe sideways and how many pages
/// there are; the server menu is the accessible way to change pages.
private struct LibrarySelectorPageDots: View {
    let pages: [LibrarySelectorPage]
    let current: LibrarySelectorPage

    var body: some View {
        HStack(spacing: 7) {
            ForEach(pages, id: \.self) { page in
                Capsule()
                    .fill(page == current ? Color.primary.opacity(0.55) : Color.secondary.opacity(0.28))
                    .frame(width: page == current ? 14 : 6, height: 6)
            }
        }
        .animation(.snappy, value: current)
        .accessibilityHidden(true)
        .accessibilityIdentifier("librarySelector.pageDots")
    }
}

/// Library bubbles packed into as few centered rows as fit, so bubbles of
/// different widths sit between the ones above rather than in columns.
private struct LibraryChipGrid<Content: View>: View {
    var bottomPadding: CGFloat = 12
    @ViewBuilder let content: () -> Content

    var body: some View {
        StaggeredChipLayout(spacing: 8, rowSpacing: 8) { content() }
            .padding(.horizontal)
            .padding(.bottom, bottomPadding)
            .frame(maxWidth: .infinity)
    }
}

/// Packs subviews into as few centered rows as fit the proposed width,
/// filling earlier rows first. Bubbles may move between rows to fill
/// them: the first stays at the front of the first row, and each row
/// keeps its bubbles in their original order. Every subview keeps its
/// ideal width, so no title is truncated unless it is wider than the row.
struct StaggeredChipLayout: Layout {
    var spacing: CGFloat
    var rowSpacing: CGFloat

    struct Row: Equatable {
        var indices: [Int]
        var width: CGFloat
        var height: CGFloat
    }

    /// Search steps tried for each row count before allowing another row.
    private static let searchBudget = 20_000

    static func rows(for sizes: [CGSize], maxWidth: CGFloat, spacing: CGFloat) -> [Row] {
        guard !sizes.isEmpty else { return [] }
        guard maxWidth > 0 else {
            // A zero-width probe: one bubble per row.
            return sizes.indices.map { Row(indices: [$0], width: 0, height: sizes[$0].height) }
        }
        let widths = sizes.map { min($0.width, maxWidth) }
        let total = widths.reduce(0, +) + spacing * CGFloat(widths.count - 1)
        guard maxWidth.isFinite, total > maxWidth else {
            return [Row(indices: Array(sizes.indices), width: total, height: sizes.map(\.height).max() ?? 0)]
        }
        // Widest first, so the leftovers fill the gaps.
        let order = sizes.indices.dropFirst().sorted {
            widths[$0] != widths[$1] ? widths[$0] > widths[$1] : $0 < $1
        }
        let estimate = ((total + spacing) / (maxWidth + spacing)).rounded(.up)
        let lowerBound = estimate.isFinite ? min(widths.count, max(1, Int(estimate))) : 1
        for rowCount in lowerBound...widths.count {
            guard let assignment = assign(order, widths: widths, rowCount: rowCount, maxWidth: maxWidth, spacing: spacing)
            else { continue }
            var rows = (0..<rowCount).map { row -> Row in
                let indices = sizes.indices.filter { assignment[$0] == row }
                return Row(
                    indices: indices,
                    width: indices.map { widths[$0] }.reduce(0, +) + spacing * CGFloat(max(0, indices.count - 1)),
                    height: indices.map { sizes[$0].height }.max() ?? 0
                )
            }
            .filter { !$0.indices.isEmpty }
            // The first row holds the first bubble; the fuller rows follow it.
            let first = rows.removeFirst()
            rows.sort { $0.width != $1.width ? $0.width > $1.width : $0.indices[0] < $1.indices[0] }
            return [first] + rows
        }
        return []
    }

    /// A row for each item, trying earlier rows first, or nil when the items
    /// do not fit in `rowCount` rows within the search budget. The first
    /// try is first-fit, which always succeeds once there are enough rows.
    private static func assign(
        _ order: [Int], widths: [CGFloat], rowCount: Int, maxWidth: CGFloat, spacing: CGFloat
    ) -> [Int]? {
        let limit = maxWidth + 0.001
        var loads = Array(repeating: CGFloat(0), count: rowCount)
        var counts = Array(repeating: 0, count: rowCount)
        var assignment = Array(repeating: 0, count: widths.count)
        loads[0] = widths[0]
        counts[0] = 1
        var steps = 0

        func place(_ position: Int) -> Bool {
            guard position < order.count else { return true }
            let item = order[position]
            var triedEmptyRow = false
            for row in 0..<rowCount {
                steps += 1
                if steps > searchBudget { return false }
                if counts[row] == 0 {
                    // Empty rows are interchangeable.
                    if triedEmptyRow { continue }
                    triedEmptyRow = true
                }
                let added = counts[row] == 0 ? widths[item] : spacing + widths[item]
                guard loads[row] + added <= limit else { continue }
                loads[row] += added
                counts[row] += 1
                assignment[item] = row
                if place(position + 1) { return true }
                loads[row] -= added
                counts[row] -= 1
            }
            return false
        }

        return place(0) ? assignment : nil
    }

    struct Cache {
        var sizes: [CGSize] = []
        var maxWidth: CGFloat = -1
        var rows: [Row] = []
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = Cache() }

    /// The rows for the subviews at this width, packed once per change.
    private func rows(_ subviews: Subviews, maxWidth: CGFloat, cache: inout Cache) -> ([CGSize], [Row]) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        if sizes != cache.sizes || maxWidth != cache.maxWidth {
            cache = Cache(sizes: sizes, maxWidth: maxWidth, rows: Self.rows(for: sizes, maxWidth: maxWidth, spacing: spacing))
        }
        return (sizes, cache.rows)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let (_, rows) = rows(subviews, maxWidth: proposal.width ?? .infinity, cache: &cache)
        let height = rows.map(\.height).reduce(0, +) + rowSpacing * CGFloat(max(0, rows.count - 1))
        let width = proposal.width ?? rows.map(\.width).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let (sizes, rows) = rows(subviews, maxWidth: bounds.width, cache: &cache)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX + (bounds.width - row.width) / 2
            for index in row.indices {
                let size = CGSize(width: min(sizes[index].width, bounds.width), height: sizes[index].height)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += row.height + rowSpacing
        }
    }
}

private struct LibraryFilterChip: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        let design = appState.appAppearanceSettings.theme.design(for: colorScheme)
        Button(action: select) {
            // Every chip reserves its selected width, so selecting one never
            // rewraps the rows around it.
            ZStack {
                label(selected: true).hidden()
                label(selected: isSelected)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .foregroundStyle(isSelected ? design.accentInk : design.ink)
            .background(isSelected ? Color.accentColor : Color.secondary.opacity(0.12), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show \(title)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func label(selected: Bool) -> some View {
        HStack(spacing: 6) {
            if selected { Image(systemName: "checkmark") }
            Text(title).lineLimit(1)
        }
        .font(.subheadline.weight(selected ? .semibold : .regular))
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
