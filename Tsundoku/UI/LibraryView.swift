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
                LibraryFilterMenus(
                    profiles: appState.catalogProfiles,
                    libraries: libraries,
                    selection: filter,
                    identifier: "library",
                    select: { if $0 != filter { selectFilter($0) } }
                )
                .padding(.bottom, 10)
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

/// Two menus that choose what Library and Downloads show: a server (or
/// All Servers), then a library on it. They replace the bubble grid, which
/// took a lot of space with many libraries.
struct LibraryFilterMenus: View {
    let profiles: [ServerProfile]
    let libraries: [CatalogLibrary]
    let selection: CatalogLibraryFilter
    /// Prefix for the menus' accessibility identifiers: `<prefix>.serverMenu`
    /// and `<prefix>.libraryMenu`.
    let identifier: String
    let select: (CatalogLibraryFilter) -> Void

    var body: some View {
        let isMultiServer = profiles.count > 1
        HStack(spacing: 10) {
            if isMultiServer {
                serverMenu
            } else if let server = profiles.first {
                LibraryFilterMenuLabel(
                    systemImage: "server.rack", title: server.name, showsChevron: false
                )
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("\(identifier).serverMenu")
            }
            libraryMenu(isMultiServer: isMultiServer)
            Spacer(minLength: 0)
        }
        .padding(.horizontal)
    }

    private var serverMenu: some View {
        let options = LibraryFilterMenuOptions(profiles: profiles, libraries: libraries, selection: selection)
        return Menu {
            Picker("Server", selection: Binding(
                get: { options.selectedServer },
                set: { server in select(server.map(CatalogLibraryFilter.server) ?? .all) }
            )) {
                Text("All Servers").tag(ServerID?.none)
                ForEach(profiles) { server in
                    Text(server.name).tag(Optional(server.id))
                }
            }
            .pickerStyle(.inline)
        } label: {
            LibraryFilterMenuLabel(systemImage: "server.rack", title: options.serverTitle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Server")
        .accessibilityValue(options.serverTitle)
        .accessibilityIdentifier("\(identifier).serverMenu")
    }

    private func libraryMenu(isMultiServer: Bool) -> some View {
        let options = LibraryFilterMenuOptions(profiles: profiles, libraries: libraries, selection: selection)
        return Menu {
            Button {
                select(options.allLibrariesFilter)
            } label: {
                if selection.libraryID == nil {
                    Label("All Libraries", systemImage: "checkmark")
                } else {
                    Text("All Libraries")
                }
            }
            // With every server shown, each server's libraries are grouped
            // under its name; picking one also picks its server.
            ForEach(options.librarySections) { section in
                Section(isMultiServer && options.selectedServer == nil ? section.title : "") {
                    ForEach(section.libraries) { library in
                        Button {
                            select(.library(library.id))
                        } label: {
                            if selection.libraryID == library.id {
                                Label(library.title, systemImage: "checkmark")
                            } else {
                                Text(library.title)
                            }
                        }
                    }
                }
            }
        } label: {
            LibraryFilterMenuLabel(systemImage: "books.vertical", title: options.libraryTitle)
        }
        .buttonStyle(.plain)
        .layoutPriority(1)
        .accessibilityLabel("Library")
        .accessibilityValue(options.libraryTitle)
        .accessibilityIdentifier("\(identifier).libraryMenu")
    }
}

/// What the two menus offer and show for a selection.
struct LibraryFilterMenuOptions {
    struct LibrarySection: Identifiable {
        let id: ServerID
        let title: String
        let libraries: [CatalogLibrary]
    }

    let profiles: [ServerProfile]
    let libraries: [CatalogLibrary]
    let selection: CatalogLibraryFilter

    /// nil means All Servers.
    var selectedServer: ServerID? {
        profiles.count > 1 ? selection.serverID : profiles.first?.id
    }

    var serverTitle: String {
        guard let server = selectedServer else { return "All Servers" }
        return profiles.first { $0.id == server }?.name ?? "Server"
    }

    var libraryTitle: String {
        guard let library = selection.libraryID else { return "All Libraries" }
        return libraries.first { $0.id == library }?.title ?? "Library"
    }

    /// All Libraries keeps the chosen server; with one server it is
    /// everything.
    var allLibrariesFilter: CatalogLibraryFilter {
        guard profiles.count > 1, let server = selection.serverID else { return .all }
        return .server(server)
    }

    /// The libraries the library menu lists: the chosen server's, or every
    /// server's in server order.
    var librarySections: [LibrarySection] {
        let servers = selectedServer.map { server in profiles.filter { $0.id == server } } ?? profiles
        return servers.compactMap { server in
            let owned = libraries.filter { $0.id.serverID == server.id }
            return owned.isEmpty ? nil : LibrarySection(id: server.id, title: server.name, libraries: owned)
        }
    }
}

private struct LibraryFilterMenuLabel: View {
    let systemImage: String
    let title: String
    var showsChevron = true

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            if showsChevron {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 36)
        .background(Color.secondary.opacity(0.12), in: Capsule())
        .contentShape(Capsule())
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
