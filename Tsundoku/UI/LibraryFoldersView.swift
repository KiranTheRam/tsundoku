import SwiftUI
import CryptoKit

/// Each server replaces only its own cached results after a successful refresh.
private actor FolderCache {
    static let shared = FolderCache()

    private func url(_ key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return URL.cachesDirectory.appending(path: "library-\(digest).json")
    }

    func read<T: Codable & Sendable>(_ type: T.Type, key: String) -> [T]? {
        try? JSONDecoder().decode([T].self, from: Data(contentsOf: url(key)))
    }

    func write<T: Codable & Sendable>(_ items: [T], key: String) {
        try? JSONEncoder().encode(items).write(to: url(key), options: .atomic)
    }
}

@MainActor @Observable
private final class FolderResults<Item: Codable & Sendable> {
    var sources: [(ServerID, [Item])] = [] {
        didSet { revision &+= 1 }
    }
    private(set) var revision = 0
    var loading = true
    var failed = false
    private var request = UUID()

    func load(servers: [ServerID], clients: [ServerClient], key: String,
              fetch: @escaping @Sendable (ServerClient, [Item]) async throws -> [Item]) async {
        let token = UUID()
        request = token
        loading = true
        failed = false
        var values: [ServerID: [Item]] = [:]
        for server in servers {
            values[server] = await FolderCache.shared.read(Item.self, key: "\(server):\(key)")
        }
        guard !Task.isCancelled, token == request else { return }
        func ordered() -> [(ServerID, [Item])] {
            servers.compactMap { server in values[server].map { (server, $0) } }
        }
        sources = ordered()
        let cached = values
        let responses = await ServerCatalog.fetch(clients.filter { servers.contains($0.profile.id) }) { client in
            try await fetch(client, cached[client.profile.id] ?? [])
        }
        guard !Task.isCancelled, token == request else { return }
        failed = responses.count < servers.count || servers.isEmpty
        for response in responses {
            switch response.result {
            case .success(let items):
                values[response.serverID] = items
                await FolderCache.shared.write(items, key: "\(response.serverID):\(key)")
            case .failure:
                failed = true
            }
            guard !Task.isCancelled, token == request else { return }
        }
        sources = ordered()
        loading = false
    }
}

struct LibraryFoldersView: View {
    @Environment(AppState.self) private var appState
    @AppStorage(SeriesGridColumns.storageKey) private var columns = SeriesGridColumns.defaultCount
    let grouping: LibraryGrouping
    let filter: CatalogLibraryFilter
    let refreshRevision: Int
    @State private var results = FolderResults<LibraryFolderEntry>()
    @State private var folders: [LibraryFolder] = []

    var body: some View {
        VStack {
            if results.failed {
                Text("Some libraries are unavailable. Pull down to retry.").font(.footnote).foregroundStyle(.secondary)
            }
            if folders.isEmpty {
                if results.loading { ProgressView().frame(minHeight: 200) }
                else {
                    ContentUnavailableView(grouping == .author ? "No authors" : "No genres", systemImage: "folder")
                }
            }
            LazyVGrid(columns: SeriesGridColumns.items(stored: columns), spacing: 20) {
                ForEach(folders) { folder in
                    NavigationLink(value: folder) { FolderCard(folder: folder) }
                        .buttonStyle(PressableCardButtonStyle())
                        .id(folder.id)
                }
            }
        }
        .padding()
        .preference(key: LibraryCatalogIndexes.self, value: [
            (grouping == .author ? .authors : .genres): LibraryAlphabet.targets(in: folders, title: \.name, id: \.id)
        ])
        .navigationDestination(for: LibraryFolder.self) { FolderSeriesView(folder: $0) }
        .task(id: "\(appState.catalogConnectionID):\(refreshRevision)") {
            let library = filter.libraryID?.remoteID
            let servers = appState.catalogProfiles.map(\.id).filter { filter.serverID == nil || $0 == filter.serverID }
            await results.load(servers: servers, clients: appState.catalogClients,
                               key: "\(grouping.rawValue):\(library ?? "all")") { client, _ in
                try await client.folderEntries(by: grouping, libraryID: library)
            }
        }
        .onChange(of: results.revision, initial: true) {
            folders = LibraryFolder.merge(results.sources, by: grouping, libraryID: filter.libraryID?.remoteID)
        }
    }
}

private struct FolderCard: View {
    @Environment(AppState.self) private var appState
    let folder: LibraryFolder
    @State private var portrait: UIImage?

    var body: some View {
        VStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 16)
                .fill(.tint.opacity(0.10))
                .aspectRatio(1.35, contentMode: .fit)
                .overlay {
                    if folder.grouping == .genre {
                        Image(systemName: "folder.fill").font(.largeTitle).foregroundStyle(.tint)
                    } else {
                        Circle().fill(.tint.opacity(0.15)).overlay {
                            if let portrait {
                                Image(uiImage: portrait).resizable().scaledToFill().clipShape(Circle())
                            } else {
                                Text(folder.name.split(separator: " ").prefix(2).map { $0.prefix(1) }.joined().uppercased())
                                    .font(.title2.bold()).foregroundStyle(.tint).minimumScaleFactor(0.5)
                            }
                        }.padding(10)
                    }
                }
            Text(folder.name).font(.subheadline.weight(.semibold)).lineLimit(2)
        }
        .task(id: "\(folder.portraits):\(appState.posterCacheRevision):\(appState.catalogConnectionID)") {
            portrait = nil
            for source in folder.portraits {
                guard let client = appState.client(for: source.server) else { continue }
                let image = try? await appState.posters.image(for: "person-\(source.server)-\(source.person)") {
                    try await client.portraitData(personID: source.person)
                }
                guard !Task.isCancelled else { return }
                if let image { portrait = image; break }
            }
        }
    }
}

private struct FolderSeriesView: View {
    @Environment(AppState.self) private var appState
    let folder: LibraryFolder
    @State private var results = FolderResults<Series>()

    var body: some View {
        ScrollView {
            if results.failed {
                Text("Some libraries are unavailable. Pull down to retry.").font(.footnote).foregroundStyle(.secondary)
            }
            let series = SeriesCatalogOrdering.sorted(results.sources.flatMap { $0.1 })
            if !series.isEmpty {
                SeriesGrid(series: series, onLoadMore: nil).padding()
            } else if results.loading {
                SeriesGridSkeleton().padding()
            } else {
                ContentUnavailableView("No series", systemImage: "books.vertical")
            }
        }
        .appThemeBackground()
        .navigationTitle(folder.name)
        .task(id: appState.catalogConnectionID) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        let servers = appState.catalogProfiles.map(\.id).filter { folder.members[$0] != nil }
        await results.load(servers: servers, clients: appState.catalogClients,
                           key: "\(folder.grouping.rawValue):\(folder.libraryID ?? "all"):\(folder.id)") { client, _ in
            try await client.series(in: folder)
        }
    }
}

enum LibrarySeriesSort: String { case title, author }

struct AuthorSortedSeriesView: View {
    @Environment(AppState.self) private var appState
    let filter: CatalogLibraryFilter
    let refreshRevision: Int
    @State private var lastRefresh: Int?
    @State private var results = FolderResults<AuthorCatalogItem>()
    @State private var items: [AuthorCatalogItem] = []

    var body: some View {
        VStack {
            if results.failed || items.contains(where: { $0.fetchedAt == nil }) {
                Text("Some series or authors are unavailable. Pull down to retry.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if results.loading {
                ProgressView("Sorting by author…").padding()
            }
            if !items.isEmpty {
                SeriesGrid(series: items.map(\.series), onLoadMore: nil,
                           authorLabels: Dictionary(uniqueKeysWithValues: items.map {
                               ($0.series.key, $0.displayName)
                           }))
            } else if !results.loading && !results.failed {
                ContentUnavailableView("No series", systemImage: "books.vertical")
            }
        }
        .padding()
        .preference(key: LibraryCatalogIndexes.self, value: [
            .series: LibraryAlphabet.targets(in: items, title: \.sortName, id: \.series.id)
        ])
        .task(id: "\(appState.catalogConnectionID):\(refreshRevision)") {
            let refresh = lastRefresh != nil && lastRefresh != refreshRevision
            lastRefresh = refreshRevision
            let library = filter.libraryID?.remoteID
            let servers = appState.catalogProfiles.map(\.id).filter { filter.serverID == nil || $0 == filter.serverID }
            await results.load(servers: servers, clients: appState.catalogClients,
                               key: "author-sort:\(library ?? "all")") { client, cached in
                try await client.authorCatalog(libraryID: library, cached: cached, refresh: refresh)
            }
        }
        .onChange(of: results.revision, initial: true) {
            items = AuthorCatalogItem.sorted(results.sources.flatMap { $0.1 })
        }
    }
}
