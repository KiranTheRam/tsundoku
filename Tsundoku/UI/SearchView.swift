import SwiftUI

struct SearchView: View {
    @Environment(AppState.self) private var appState
    let activationID: Int
    let requestedQuery: String?
    @State private var query = ""
    @State private var results: [Series] = []
    /// The matching author of series found through their writer.
    @State private var authorLabels: [SeriesKey: String] = [:]
    @State private var isSearching = false
    @State private var isSearchPresented = false
    @State private var errorMessage: String?
    @State private var activeSearchID: UUID?
    @FocusState private var isSearchFocused: Bool

    init(activationID: Int = 0, requestedQuery: String? = nil) {
        self.activationID = activationID
        self.requestedQuery = requestedQuery
    }

    @AppStorage(AppTabLayout.keepsTabBarExpandedKey) private var keepsTabBarExpanded = AppTabLayout.keepsExpandedByDefault

    private var searchFieldIsInTabBar: Bool {
        AppTabLayout.searchRole(
            usesPadTabLayout: AppTabLayout.usesPadTabLayout(userInterfaceIdiom: UIDevice.current.userInterfaceIdiom),
            keepsExpanded: keepsTabBarExpanded
        ) != nil
    }

    var body: some View {
        ScrollView {
            if searchFieldIsInTabBar {
                TabRootHeader("Search")
            }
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
        .tabRootCompactTitle("Search", isEnabled: searchFieldIsInTabBar)
        .appThemeBackground()
        .navigationTitle("Search")
        // The search field sits in the tab bar when Search has the search
        // role; otherwise (an expanded iPad bar) it needs the navigation bar.
        .toolbar(searchFieldIsInTabBar ? .hidden : .automatic, for: .navigationBar)
        .searchable(
            text: $query,
            isPresented: $isSearchPresented,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Search your library"
        )
        .searchFocused($isSearchFocused)
        .task(id: activationID) {
            if let requestedQuery { query = requestedQuery }
            await Task.yield()
            isSearchPresented = true
            isSearchFocused = true
        }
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
