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
    @State private var libraries: [Library] = []
    @State private var selectedLibrary: String?
    @State private var items: [Series] = []
    @State private var page = 0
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
            HStack {
                Label("\(appState.activeProfile?.kind.title ?? "Server") Library", systemImage: "books.vertical.fill")
                    .font(.headline)
                Spacer()
                Text(selectedLibraryName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    Task { await refreshFromServer() }
                } label: {
                    if isRefreshingFromServer {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.borderless)
                .disabled(isRefreshingFromServer || appState.activeClient == nil)
                .accessibilityLabel("Refresh from server")
                .accessibilityHint("Reloads the catalog and fetches current cover artwork")
                .accessibilityIdentifier("library.refreshFromServer")
            }
            .padding(.horizontal)

            if isServerWideScope {
                Label(
                    "Kavita collections and reading lists span all libraries.",
                    systemImage: "info.circle"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
                .padding(.bottom, 12)
            } else {
                LibraryChipRow(libraries: availableLibraries, selection: selectedLibrary) { selectLibrary($0) }
            }
        }
        .padding(.top, 10)
        .background(appState.appAppearanceSettings.theme.design(for: colorScheme).surface)
    }

    @ViewBuilder private var libraryContent: some View {
        if scope == .collections {
            CollectionsCatalogView(libraryID: isServerWideScope ? nil : selectedLibrary, refreshRevision: catalogRefreshRevision)
        } else if scope == .readLists {
            ReadListsCatalogView(libraryID: isServerWideScope ? nil : selectedLibrary, refreshRevision: catalogRefreshRevision)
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

    private var availableLibraries: [Library] {
        libraries.filter { !$0.unavailable }
    }

    private var isServerWideScope: Bool {
        guard scope != .series,
              let serverID = appState.activeProfile?.id,
              let client = appState.client(for: serverID) else {
            return false
        }
        return scope == .collections
            ? !client.capabilities.collectionsAreLibraryScoped
            : !client.capabilities.readingListsAreLibraryScoped
    }

    private var catalogTaskID: String {
        "\(appState.activeProfile?.id.description ?? "none"):\(configuredServerID ?? "unconfigured"):\(appState.activeClient == nil ? "pending" : "ready"):\(scope.rawValue):\(selectedLibrary ?? "all")"
    }

    private var libraryLoadTaskID: String {
        "\(appState.activeProfile?.id.description ?? "none"):\(appState.activeClient == nil ? "pending" : "ready")"
    }

    private func loadLibraries() async {
        guard let profile = appState.activeProfile else { return }
        let serverID = profile.id.description
        if configuredServerID != serverID {
            configuredServerID = serverID
            libraries = appState.cachedLibraries(for: profile.id)
            selectedLibrary = appState.defaultLibraryID(for: profile.id)
            setItems(cachedSeries(libraryID: selectedLibrary))
            page = 0
            isLast = false
        }

        guard let client = appState.client(for: profile.id) else { return }
        do {
            let refreshed = try await client.libraries()
            guard configuredServerID == serverID, appState.activeProfile?.id == profile.id else { return }
            libraries = refreshed
            appState.cacheLibraries(refreshed, for: profile.id)
            if let selectedLibrary,
               !refreshed.contains(where: { $0.id == selectedLibrary && !$0.unavailable }) {
                selectLibrary(nil)
            }
        } catch is CancellationError {
            return
        } catch {
            guard appState.activeProfile?.id == profile.id else { return }
            if libraries.isEmpty { errorMessage = error.localizedDescription }
        }
    }

    private func reload() async {
        guard configuredServerID == appState.activeProfile?.id.description else { return }
        page = 0
        isLast = false
        let cached = cachedSeries(libraryID: selectedLibrary)
        if !cached.isEmpty || items.isEmpty { setItems(cached) }
        let loaded = await loadPage(0, replacing: true)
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
            let loaded = await loadPage(page + 1, replacing: false)
            pageTask = nil
            if !Task.isCancelled { resolveSeriesIndexJump(canLoadMore: loaded) }
        }
    }

    private func loadPage(_ target: Int, replacing: Bool) async -> Bool {
        guard replacing || !isLoading,
              let serverID = appState.activeProfile?.id,
              configuredServerID == serverID.description,
              let client = appState.client(for: serverID) else {
            return false
        }
        let requestedLibrary = selectedLibrary
        let loadID = UUID()
        activeLoadID = loadID
        isLoading = true
        defer {
            if activeLoadID == loadID {
                isLoading = false
                activeLoadID = nil
            }
        }
        do {
            let result = try await client.series(page: target, pageSize: 100, libraryID: requestedLibrary)
            try Task.checkCancellation()
            guard activeLoadID == loadID,
                  appState.activeProfile?.id == serverID,
                  configuredServerID == serverID.description,
                  requestedLibrary == selectedLibrary else {
                return false
            }
            if replacing {
                setItems(SeriesCatalogOrdering.sorted(result.content))
            } else {
                let existingIDs = Set(items.map(\.id))
                setItems(SeriesCatalogOrdering.sorted(items + result.content.filter { !existingIDs.contains($0.id) }))
            }
            page = result.page
            isLast = result.isLast || (!replacing && result.page < target)
            cache(result.content)
            errorMessage = nil
            return true
        } catch is CancellationError {
            return false
        } catch {
            guard activeLoadID == loadID,
                  appState.activeProfile?.id == serverID,
                  configuredServerID == serverID.description,
                  requestedLibrary == selectedLibrary else {
                return false
            }
            if items.isEmpty { setItems(cachedSeries(libraryID: requestedLibrary)) }
            if items.isEmpty { errorMessage = error.localizedDescription }
            return false
        }
    }

    private func setItems(_ values: [Series]) {
        items = values
        seriesIndex = LibraryAlphabet.targets(in: values, title: SeriesCatalogOrdering.effectiveTitle, id: \.id)
    }

    private func resolveSeriesIndexJump(canLoadMore: Bool = true) {
        guard scope == .series, !isLoading, let letter = pendingIndexLetter else { return }
        if let id = seriesIndex[letter] {
            indexJump = LibraryIndexJump(id: id)
        } else if canLoadMore, !isLast, appState.activeClient != nil {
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

    private func cachedSeries(libraryID: String?) -> [Series] {
        guard let serverID = appState.activeProfile?.id.description else { return [] }
        let records: [CachedSeriesRecord]
        if let libraryID {
            let descriptor = FetchDescriptor<CachedSeriesRecord>(
                predicate: #Predicate { $0.serverID == serverID && $0.libraryID == libraryID },
                sortBy: [SortDescriptor(\.title)]
            )
            records = (try? appState.modelContainer.mainContext.fetch(descriptor)) ?? []
        } else {
            let descriptor = FetchDescriptor<CachedSeriesRecord>(
                predicate: #Predicate { $0.serverID == serverID },
                sortBy: [SortDescriptor(\.title)]
            )
            records = (try? appState.modelContainer.mainContext.fetch(descriptor)) ?? []
        }
        return SeriesCatalogOrdering.sorted(
            records.compactMap { try? JSONDecoder().decode(Series.self, from: $0.payload) }
        )
    }

    private func selectLibrary(_ libraryID: String?) {
        pendingIndexLetter = nil
        pageTask?.cancel()
        activeLoadID = nil
        isLoading = false
        selectedLibrary = libraryID
        setItems(cachedSeries(libraryID: libraryID))
        page = 0
        isLast = false
        errorMessage = nil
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

/// The row of library choices under the Library and Downloads headers.
struct LibraryChipRow: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    let libraries: [Library]
    let selection: String?
    let select: (String?) -> Void

    private static let allLibrariesID = "__all_libraries__"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(title: "All Libraries", id: nil)
                        .id(Self.allLibrariesID)
                    ForEach(libraries) { library in
                        chip(title: library.name, id: library.id)
                            .id(library.id)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 12)
            }
            // A default library can sit past the screen edge; keep the
            // selected chip in view.
            .onAppear { proxy.scrollTo(selection ?? Self.allLibrariesID, anchor: .center) }
            .onChange(of: selection) { _, selection in
                withAnimation(.snappy) { proxy.scrollTo(selection ?? Self.allLibrariesID, anchor: .center) }
            }
            .onChange(of: libraries) { _, _ in
                proxy.scrollTo(selection ?? Self.allLibrariesID, anchor: .center)
            }
        }
    }

    private func chip(title: String, id: String?) -> some View {
        let selected = selection == id
        let design = appState.appAppearanceSettings.theme.design(for: colorScheme)
        return Button {
            select(id)
        } label: {
            HStack(spacing: 6) {
                if selected { Image(systemName: "checkmark") }
                Text(title).lineLimit(1)
            }
            .font(.subheadline.weight(selected ? .semibold : .regular))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .foregroundStyle(selected ? design.accentInk : design.ink)
            .background(selected ? Color.accentColor : Color.secondary.opacity(0.12), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show \(title)")
        .accessibilityAddTraits(selected ? .isSelected : [])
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
