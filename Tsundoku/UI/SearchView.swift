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

    var body: some View {
        ScrollView {
            if query.isEmpty {
                ContentUnavailableView("Search Tsundoku", systemImage: "magnifyingglass", description: Text("Search titles and metadata across the active server."))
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
        .appThemeBackground()
        .navigationTitle("Search")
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
            guard !query.isEmpty, appState.activeClient != nil else {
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

    private var searchTaskID: String {
        let profileID = appState.activeProfile?.id.description ?? "none"
        let clientID = appState.activeClient?.profile.id.description ?? "pending"
        return "\(profileID):\(clientID):\(query)"
    }

    private func search() async {
        guard let serverID = appState.activeProfile?.id,
              let client = appState.client(for: serverID) else {
            resetSearch()
            return
        }
        let searchQuery = query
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
        do {
            let fetched = try await client.series(pageSize: 100, search: searchQuery).content
            guard activeSearchID == searchID,
                  query == searchQuery,
                  appState.activeProfile?.id == serverID else {
                return
            }
            results = fetched
            appState.cacheSeriesForSystemIntegration(fetched)
        }
        catch is CancellationError { return }
        catch {
            guard activeSearchID == searchID,
                  query == searchQuery,
                  appState.activeProfile?.id == serverID else {
                return
            }
            errorMessage = error.localizedDescription
        }
    }

    private func resetSearch() {
        activeSearchID = nil
        results = []
        isSearching = false
        errorMessage = nil
    }
}
