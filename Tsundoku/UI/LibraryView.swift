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
    @State private var libraries: [CatalogLibrary] = []
    @State private var selectedLibrary: CatalogLibraryID?
    @State private var items: [Series] = []
    @State private var nextPages: [ServerID: Int] = [:]
    @State private var isLast = false
    @State private var isLoading = false
    @State private var activeLoadID: UUID?
    @State private var errorMessage: String?
    @Binding private var scope: LibraryCatalogScope
    @State private var configuredServerID: String?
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
                    librarySelector
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { selectorHeight = $0 }
                    libraryContent
                        .padding(.trailing, showsIndex ? LibraryAlphabetIndex.reservedWidth : 0)
                }
            }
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
        .navigationTitle("Library")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Catalog", selection: $scope) {
                    ForEach(LibraryCatalogScope.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 360)
                .accessibilityIdentifier("library.scopePicker")
            }
        }
        .refreshable { await refreshFromServer() }
        .task(id: libraryLoadTaskID) { await loadLibraries() }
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

    private var librarySelector: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isServerWideScope {
                HStack {
                    Label(appState.catalogProfiles.count == 1 ? appState.catalogProfiles[0].name : "All Servers",
                          systemImage: "books.vertical.fill")
                        .font(.headline)
                        .lineLimit(1)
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
                    selection: selectedLibrary,
                    select: selectLibrary
                ) { selectorActions }
            }
        }
        .padding(.top, 10)
        .background(appState.appAppearanceSettings.theme.design(for: colorScheme).surface)
    }

    @ViewBuilder private var selectorActions: some View {
        Spacer()
        Text(selectedLibraryName)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        Button {
            Task { await refreshFromServer() }
        } label: {
            if isRefreshingFromServer {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "arrow.clockwise")
            }
        }
        .buttonStyle(.borderless)
        .disabled(isRefreshingFromServer || appState.catalogClients.isEmpty)
        .accessibilityLabel("Refresh from server")
        .accessibilityHint("Reloads the catalog and fetches current cover artwork")
        .accessibilityIdentifier("library.refreshFromServer")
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
        guard let selectedLibrary else { return "All Libraries" }
        return libraries.first(where: { $0.id == selectedLibrary })?.name ?? "Selected Library"
    }

    private var isServerWideScope: Bool {
        scope != .series && !appState.catalogClients.isEmpty
    }

    private var catalogTaskID: String {
        "\(libraryLoadTaskID):\(configuredServerID ?? "unconfigured"):\(scope.rawValue):\(String(describing: selectedLibrary))"
    }

    private var libraryLoadTaskID: String { appState.catalogConnectionID }

    private func loadLibraries() async {
        let selection = appState.catalogSelectionID
        if configuredServerID != selection {
            invalidateLoad()
            configuredServerID = selection
            libraries = appState.catalogLibraries
            selectedLibrary = nil
            if let onlyServer = appState.catalogProfiles.first, appState.catalogProfiles.count == 1,
               let libraryID = appState.defaultLibraryID(for: onlyServer.id) {
                selectedLibrary = CatalogLibraryID(serverID: onlyServer.id, remoteID: libraryID)
            }
            setItems(cachedSeries(libraryID: selectedLibrary))
        }
        await appState.refreshCatalogLibraries()
        guard !Task.isCancelled, appState.catalogSelectionID == selection else { return }
        libraries = appState.catalogLibraries
        if let selectedLibrary, !libraries.contains(where: { $0.id == selectedLibrary }) {
            selectLibrary(nil)
        }
    }

    private func reload() async {
        guard configuredServerID == appState.catalogSelectionID else { return }
        pageTask?.cancel()
        isLast = false
        let cached = cachedSeries(libraryID: selectedLibrary)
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
        guard replacing || !isLoading, configuredServerID == appState.catalogSelectionID else { return false }
        let requestedLibrary = selectedLibrary
        let clients = appState.catalogClients.filter {
            (requestedLibrary == nil || requestedLibrary?.serverID == $0.profile.id)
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
                libraryID: requestedLibrary?.remoteID
            )
        }
        guard !Task.isCancelled, activeLoadID == loadID, appState.catalogSelectionID == selectionID,
              requestedLibrary == selectedLibrary else { return false }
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

    private func cachedSeries(libraryID: CatalogLibraryID?) -> [Series] {
        let records: [CachedSeriesRecord]
        if let libraryID {
            let server = libraryID.serverID.description
            let remote = libraryID.remoteID
            let descriptor = FetchDescriptor<CachedSeriesRecord>(predicate: #Predicate {
                $0.serverID == server && $0.libraryID == remote
            })
            records = (try? appState.modelContainer.mainContext.fetch(descriptor)) ?? []
        } else {
            let ids = Array(appState.catalogServerIDs)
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

    private func selectLibrary(_ libraryID: CatalogLibraryID?) {
        invalidateLoad()
        selectedLibrary = libraryID
        setItems(cachedSeries(libraryID: libraryID))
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

/// The visible scroll target is independent of the active catalog filter.
private struct LibraryServerSelector<Trailing: View>: View {
    let profiles: [ServerProfile]
    let libraries: [CatalogLibrary]
    let selection: CatalogLibraryID?
    let select: (CatalogLibraryID?) -> Void
    @ViewBuilder let trailing: () -> Trailing

    @State private var leadingTarget: Target?
    @State private var viewportWidth: CGFloat = 0
    @State private var lastGroupWidth: CGFloat = 0

    private enum Target: Hashable {
        case all, server(ServerID)
    }

    var body: some View {
        let librariesByServer = Dictionary(grouping: libraries, by: \.id.serverID)
        let groups = profiles.filter { librariesByServer[$0.id] != nil }
        if groups.count > 1 {
            Group {
                let visibleServer = groups.first { leadingTarget == .server($0.id) } ?? groups[0]
                HStack {
                    Menu {
                        ForEach(groups) { server in
                            Button {
                                withAnimation(.snappy) {
                                    leadingTarget = .server(server.id)
                                }
                            } label: {
                                if server.id == visibleServer.id {
                                    Label(server.name, systemImage: "checkmark")
                                } else {
                                    Text(server.name)
                                }
                            }
                        }
                    } label: {
                        serverHeading(visibleServer.name, showsChevron: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(visibleServer.name)
                    .accessibilityHint("Jumps to a server’s libraries")
                    .accessibilityIdentifier("library.serverMenu")
                    trailing()
                }
                .padding(.horizontal)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        LibraryFilterChip(title: "All Libraries", isSelected: selection == nil) { select(nil) }
                            .id(Target.all)
                        ForEach(groups) { server in
                            HStack(spacing: 8) {
                                ForEach(librariesByServer[server.id, default: []]) { library in
                                    LibraryFilterChip(
                                        title: library.title, isSelected: selection == library.id
                                    ) { select(library.id) }
                                    .accessibilityLabel("Show \(library.name)")
                                }
                            }
                            .padding(.leading, 12)
                            .overlay(alignment: .leading) {
                                Divider().frame(height: 20).accessibilityHidden(true)
                            }
                            .onGeometryChange(for: CGFloat?.self) { geometry in
                                server.id == groups.last?.id ? geometry.size.width : nil
                            } action: { width in
                                if let width { lastGroupWidth = width }
                            }
                            .id(Target.server(server.id))
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.bottom, 12)
                    // Leave enough scroll range to align even a short final group.
                    .padding(.trailing, max(0, viewportWidth - lastGroupWidth - 32))
                }
                .contentMargins(.horizontal, 16, for: .scrollContent)
                .scrollPosition(id: $leadingTarget, anchor: .leading)
                .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.width } action: { _, width in
                    viewportWidth = width
                }
                .onAppear {
                    if let selection {
                        leadingTarget = .server(selection.serverID)
                    }
                }
            }
        } else {
            HStack {
                serverHeading(groups.first?.name ?? profiles.first?.name ?? "Library")
                trailing()
            }
            .padding(.horizontal)
            LibraryChipRow(libraries: libraries, selection: selection, select: select)
        }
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

/// The row of library choices under the Library and Downloads headers.
struct LibraryChipRow: View {
    let libraries: [CatalogLibrary]
    let selection: CatalogLibraryID?
    let select: (CatalogLibraryID?) -> Void

    private enum ScrollTarget: Hashable { case all, library(CatalogLibraryID) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    LibraryFilterChip(title: "All Libraries", isSelected: selection == nil) { select(nil) }
                        .id(ScrollTarget.all)
                    ForEach(libraries) { library in
                        LibraryFilterChip(title: library.name, isSelected: selection == library.id) { select(library.id) }
                            .id(ScrollTarget.library(library.id))
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 12)
            }
            // A default library can sit past the screen edge; keep the
            // selected chip in view.
            .onAppear { proxy.scrollTo(selection.map(ScrollTarget.library) ?? .all, anchor: .center) }
            .onChange(of: selection) { _, selection in
                withAnimation(.snappy) { proxy.scrollTo(selection.map(ScrollTarget.library) ?? .all, anchor: .center) }
            }
            .onChange(of: libraries) { _, _ in
                proxy.scrollTo(selection.map(ScrollTarget.library) ?? .all, anchor: .center)
            }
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
            HStack(spacing: 6) {
                if isSelected { Image(systemName: "checkmark") }
                Text(title).lineLimit(1)
            }
            .font(.subheadline.weight(isSelected ? .semibold : .regular))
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
