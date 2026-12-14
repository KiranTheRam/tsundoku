import SwiftUI

/// Direct tab visits focus the current query. Only a new system search
/// request may replace what the user has typed.
struct SearchActivation: Equatable {
    private(set) var id = 0
    private(set) var requestedQuery: String?

    mutating func activate(query: String? = nil) {
        id &+= 1
        requestedQuery = query
    }
}

struct SearchView: View {
    @Environment(AppState.self) private var appState
    let activation: SearchActivation
    let isSelected: Bool
    @State private var handledActivation: Int?
    @State private var query = ""
    @State private var results: [Series] = []
    /// The matching author of series found through their writer.
    @State private var authorLabels: [SeriesKey: String] = [:]
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var activeSearchID: UUID?
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        ScrollView {
            TabRootHeader("Search")
            if query.isEmpty {
                ContentUnavailableView("Search Tsundoku", systemImage: "magnifyingglass", description: Text("Search titles and authors across your selected servers."))
                    .frame(minHeight: 400)
            } else if isSearching {
                SeriesGridSkeleton().padding()
            } else if let errorMessage {
                LoadFailureView(title: "Search failed", message: errorMessage) {
                    Task { await search() }
                }
                .frame(minHeight: 400)
            } else if results.isEmpty {
                ContentUnavailableView.search(text: query).frame(minHeight: 400)
            } else {
                SeriesGrid(series: results, onLoadMore: nil, authorLabels: authorLabels).padding()
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .tabRootCompactTitle("Search")
        .appThemeBackground()
        .tabRootNavigation("Search")
        // Keep a tappable field even when the system doesn't expand its
        // Search tab or when the keyboard has been dismissed.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 8) {
                searchField
                if isSearchFocused {
                    Button { isSearchFocused = false } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .frame(width: 50, height: 50)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("Dismiss keyboard")
                    .accessibilityIdentifier("search.dismissKeyboard")
                }
            }
            .frame(maxWidth: 680)
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .task(id: isSelected ? activation.id : nil) {
            guard isSelected, handledActivation != activation.id else { return }
            if let requested = activation.requestedQuery { query = requested }
            await Task.yield()
            guard !Task.isCancelled else { return }
            handledActivation = activation.id
            isSearchFocused = true
        }
        .onDisappear { isSearchFocused = false }
        .task(id: searchTaskID) {
            guard !query.isEmpty, !appState.catalogClients.isEmpty else {
                resetSearch()
                return
            }
            activeSearchID = nil
            isSearching = true
            errorMessage = nil
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await search()
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search your library", text: $query,
                      prompt: Text("Search your library").foregroundColor(Color(uiColor: .secondaryLabel)))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .onTapGesture { isSearchFocused = true }
                .focused($isSearchFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { isSearchFocused = false }
                .accessibilityIdentifier("search.field")
            if !query.isEmpty {
                Button {
                    query = ""
                    isSearchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, query.isEmpty ? 16 : 2)
        .frame(minHeight: 50)
        .glassEffect(.regular, in: .capsule)
    }

    private var searchTaskID: String { "\(appState.catalogConnectionID):\(query)" }

    private func search() async {
        let clients = appState.catalogClients
        guard !clients.isEmpty else { resetSearch(); return }
        let searchQuery = query
        let taskID = searchTaskID
        let searchID = UUID()
        activeSearchID = searchID
        isSearching = true
        errorMessage = nil
        defer {
            if activeSearchID == searchID {
                activeSearchID = nil
                isSearching = false
            }
        }
        var partial: [ServerID: CatalogSearchResult] = [:]
        let receive: @MainActor @Sendable (ServerID, CatalogSearchResult) -> Void = { id, response in
            guard !Task.isCancelled, activeSearchID == searchID, searchTaskID == taskID else { return }
            partial[id] = response
            // Preserve configured server order even when a later server answers first.
            let fetched = clients.compactMap { partial[$0.profile.id] }
            let items = CatalogSearchRanking.merged(fetched, query: searchQuery)
            guard !items.isEmpty else { return }
            display(items)
            isSearching = false
        }
        let responses = await ServerCatalog.fetch(clients, onResponse: { response in
            if case .success(let value) = response.result { receive(response.serverID, value) }
        }) { client in
            try await client.searchCatalog(searchQuery) { titles in
                await receive(client.profile.id, CatalogSearchResult(titles: titles, authors: []))
            }
        }
        guard !Task.isCancelled, activeSearchID == searchID, searchTaskID == taskID else { return }
        if isSearching {
            display([])
            if partial.isEmpty {
                errorMessage = responses.compactMap { response -> String? in
                    if case .failure(let error) = response.result { return error.localizedDescription }
                    return nil
                }.first
            }
        }
        appState.cacheSeriesForSystemIntegration(results)
    }

    private func display(_ items: [CatalogSearchRanking.Item]) {
        results = items.map(\.series)
        authorLabels = Dictionary(
            items.compactMap { item in item.author.map { (item.series.key, AuthorCatalogItem.displayName($0)) } },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private func resetSearch() {
        activeSearchID = nil
        results = []
        authorLabels = [:]
        isSearching = false
        errorMessage = nil
    }
}
