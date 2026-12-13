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
        let responses = await ServerCatalog.fetch(clients) {
            try await $0.searchCatalog(searchQuery)
        }
        guard !Task.isCancelled, activeSearchID == searchID, searchTaskID == taskID else { return }
        var fetched: [CatalogSearchResult] = []
        var failure: String?
        for response in responses {
            switch response.result {
            case .success(let result):
                fetched.append(result)
            case .failure(let error):
                failure = error.localizedDescription
            }
        }
        let items = CatalogSearchRanking.merged(fetched, query: searchQuery)
        results = items.map(\.series)
        authorLabels = Dictionary(
            items.compactMap { item in item.author.map { (item.series.key, AuthorCatalogItem.displayName($0)) } },
            uniquingKeysWith: { first, _ in first }
        )
        errorMessage = fetched.isEmpty ? failure : nil
        appState.cacheSeriesForSystemIntegration(results)
    }

    private func resetSearch() {
        activeSearchID = nil
        results = []
        authorLabels = [:]
        isSearching = false
        errorMessage = nil
    }
}
