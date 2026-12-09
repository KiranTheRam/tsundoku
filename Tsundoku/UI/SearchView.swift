import SwiftUI

struct SearchView: View {
    @Environment(AppState.self) private var appState
    let activationID: Int
    let requestedQuery: String?
    @State private var query = ""
    @State private var results: [Series] = []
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
                ContentUnavailableView("Search Tsundoku", systemImage: "magnifyingglass", description: Text("Search titles and metadata across your selected servers."))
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
                SeriesGrid(series: results, onLoadMore: nil).padding()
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
            try await $0.series(pageSize: 100, search: searchQuery).content
        }
        guard !Task.isCancelled, activeSearchID == searchID, searchTaskID == taskID else { return }
        var fetched: [Series] = []
        var failure: String?
        var succeeded = false
        for response in responses {
            switch response.result {
            case .success(let series):
                succeeded = true
                fetched += series
            case .failure(let error):
                failure = error.localizedDescription
            }
        }
        results = clients.count == 1 ? fetched : SeriesCatalogOrdering.sorted(fetched)
        errorMessage = succeeded ? nil : failure
        appState.cacheSeriesForSystemIntegration(fetched)
    }

    private func resetSearch() {
        activeSearchID = nil
        results = []
        isSearching = false
        errorMessage = nil
    }
}
