import SwiftUI

struct CollectionsCatalogView: View {
    @Environment(AppState.self) private var appState
    var refreshRevision = 0
    @State private var values: [CatalogCollectionRoute] = []
    @State private var errorMessage: String?
    @State private var hasLoaded = false
    @State private var loadedSource: CatalogLoadSource?
    @State private var activeLoadID: UUID?

    var body: some View {
        LazyVStack(spacing: 0) {
            if values.isEmpty && errorMessage == nil && !hasLoaded {
                CatalogRowSkeleton()
            } else if let errorMessage, values.isEmpty {
                LoadFailureView(title: "Couldn't load collections", message: errorMessage) {
                    Task { await load() }
                }
                .frame(minHeight: 300)
            } else if values.isEmpty {
                ContentUnavailableView("No collections", systemImage: "rectangle.stack", description: Text("This server has no collections."))
                    .frame(minHeight: 300)
            }
            ForEach(values) { entry in
                let collection = entry.collection
                NavigationLink(value: entry) {
                    HStack(spacing: 14) {
                        Image(systemName: collection.ordered ? "rectangle.stack.badge.play" : "rectangle.stack")
                            .font(.title2).frame(width: 42, height: 56).background(.quaternary, in: .rect(cornerRadius: 9))
                        VStack(alignment: .leading) {
                            Text(collection.name).font(.headline)
                            if appState.catalogProfiles.count > 1,
                               let profile = appState.catalogProfiles.first(where: { $0.id == entry.serverID }) {
                                Text(profile.name).font(.caption).foregroundStyle(.secondary)
                            }
                            Text("\(collection.itemCount) series").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                    .padding()
                }
                .buttonStyle(.plain)
                .id(entry.id)
                Divider().padding(.leading, 70)
            }
        }
        .preference(key: LibraryCatalogIndexes.self, value: [
            .collections: LibraryAlphabet.targets(in: values, title: \.collection.name, id: \.id)
        ])
        .navigationDestination(for: CatalogCollectionRoute.self) {
            CollectionDetailView(collection: $0.collection, serverID: $0.serverID)
        }
        .task(id: loadSource) { await load() }
    }

    private func load() async {
        let source = loadSource
        let ids = appState.catalogServerIDs
        values = values.filter { ids.contains($0.serverID.description) }
        if loadedSource?.connectionID != source.connectionID {
            errorMessage = nil
            hasLoaded = false
        }
        loadedSource = source
        let loadID = UUID()
        activeLoadID = loadID
        let responses = await ServerCatalog.fetch(appState.catalogClients) { try await $0.allCollections() }
        guard !Task.isCancelled, activeLoadID == loadID, loadSource == source else { return }
        var results = values
        var failure: String?
        for response in responses {
            switch response.result {
            case .success(let fetched):
                results.removeAll { $0.serverID == response.serverID }
                results += fetched.map { CatalogCollectionRoute(collection: $0, serverID: response.serverID) }
            case .failure(let error):
                failure = error.localizedDescription
            }
        }
        values = results.sorted {
            let comparison = $0.collection.name.localizedStandardCompare($1.collection.name)
            return comparison == .orderedSame ? $0.id < $1.id : comparison == .orderedAscending
        }
        hasLoaded = true
        errorMessage = values.isEmpty ? failure : nil
    }

    private var loadSource: CatalogLoadSource {
        CatalogLoadSource(connectionID: appState.catalogConnectionID, refreshRevision: refreshRevision)
    }
}

private struct CollectionDetailView: View {
    @Environment(AppState.self) private var appState
    let collection: CatalogCollection
    let serverID: ServerID
    @State private var series: [Series] = []
    @State private var activeLoadID: UUID?
    @State private var errorMessage: String?
    @State private var hasLoaded = false

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            if series.isEmpty && errorMessage == nil && !hasLoaded {
                SeriesGridSkeleton().padding()
            } else if let errorMessage, series.isEmpty {
                LoadFailureView(title: "Couldn't load the collection", message: errorMessage) {
                    Task { await load() }
                }
                .frame(minHeight: 300)
            } else {
                SeriesGrid(series: series, onLoadMore: nil).padding()
            }
        }
        .appThemeBackground()
        .navigationTitle(collection.name)
        .task(id: loadTaskID) { await load() }
    }

    private func load() async {
        let loadID = UUID()
        activeLoadID = loadID
        guard let client = appState.client(for: serverID) else { return }
        do {
            let fetched = try await client.allCollectionSeries(collectionID: collection.id)
            guard activeLoadID == loadID, !Task.isCancelled, appState.client(for: serverID) != nil else { return }
            series = fetched
            errorMessage = nil
            hasLoaded = true
        } catch is CancellationError {
            return
        } catch {
            guard activeLoadID == loadID, !Task.isCancelled, appState.client(for: serverID) != nil else { return }
            errorMessage = error.localizedDescription
        }
    }

    private var loadTaskID: String {
        "\(serverID.description):\(appState.client(for: serverID) == nil ? "pending" : "ready")"
    }
}

struct ReadListsCatalogView: View {
    @Environment(AppState.self) private var appState
    var refreshRevision = 0
    @State private var values: [CatalogReadListRoute] = []
    @State private var errorMessage: String?
    @State private var hasLoaded = false
    @State private var loadedSource: CatalogLoadSource?
    @State private var activeLoadID: UUID?

    var body: some View {
        LazyVStack(spacing: 0) {
            if values.isEmpty && errorMessage == nil && !hasLoaded {
                CatalogRowSkeleton()
            } else if let errorMessage, values.isEmpty {
                LoadFailureView(title: "Couldn't load readlists", message: errorMessage) {
                    Task { await load() }
                }
                .frame(minHeight: 300)
            } else if values.isEmpty {
                ContentUnavailableView("No readlists", systemImage: "list.bullet.rectangle", description: Text("This server has no reading lists."))
                    .frame(minHeight: 300)
            }
            ForEach(values) { entry in
                let readList = entry.readList
                NavigationLink(value: entry) {
                    HStack(spacing: 14) {
                        Image(systemName: "list.bullet.rectangle").font(.title2).frame(width: 42, height: 56).background(.quaternary, in: .rect(cornerRadius: 9))
                        VStack(alignment: .leading) {
                            Text(readList.name).font(.headline)
                            if appState.catalogProfiles.count > 1,
                               let profile = appState.catalogProfiles.first(where: { $0.id == entry.serverID }) {
                                Text(profile.name).font(.caption).foregroundStyle(.secondary)
                            }
                            let summary = CatalogDescription.plainText(readList.summary)
                            if !summary.isEmpty { Text(summary).lineLimit(2).foregroundStyle(.secondary) }
                            Text("\(readList.itemCount) books").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                    .padding()
                }
                .buttonStyle(.plain)
                .id(entry.id)
                Divider().padding(.leading, 70)
            }
        }
        .preference(key: LibraryCatalogIndexes.self, value: [
            .readLists: LibraryAlphabet.targets(in: values, title: \.readList.name, id: \.id)
        ])
        .navigationDestination(for: CatalogReadListRoute.self) {
            ReadListDetailView(readList: $0.readList, serverID: $0.serverID)
        }
        .task(id: loadSource) { await load() }
    }

    private func load() async {
        let source = loadSource
        let ids = appState.catalogServerIDs
        values = values.filter { ids.contains($0.serverID.description) }
        if loadedSource?.connectionID != source.connectionID {
            errorMessage = nil
            hasLoaded = false
        }
        loadedSource = source
        let loadID = UUID()
        activeLoadID = loadID
        let responses = await ServerCatalog.fetch(appState.catalogClients) { try await $0.allReadLists() }
        guard !Task.isCancelled, activeLoadID == loadID, loadSource == source else { return }
        var results = values
        var failure: String?
        for response in responses {
            switch response.result {
            case .success(let fetched):
                results.removeAll { $0.serverID == response.serverID }
                results += fetched.map { CatalogReadListRoute(readList: $0, serverID: response.serverID) }
            case .failure(let error):
                failure = error.localizedDescription
            }
        }
        values = results.sorted {
            let comparison = $0.readList.name.localizedStandardCompare($1.readList.name)
            return comparison == .orderedSame ? $0.id < $1.id : comparison == .orderedAscending
        }
        hasLoaded = true
        errorMessage = values.isEmpty ? failure : nil
    }

    private var loadSource: CatalogLoadSource {
        CatalogLoadSource(connectionID: appState.catalogConnectionID, refreshRevision: refreshRevision)
    }
}

private struct ReadListDetailView: View {
    @Environment(AppState.self) private var appState
    let readList: CatalogReadingList
    let serverID: ServerID
    @State private var books: [Book] = []
    @State private var hasLoaded = false
    @State private var isLoading = false
    @State private var activeLoadID: UUID?
    @State private var errorMessage: String?

    var body: some View {
        List {
            if books.isEmpty && isLoading {
                CatalogRowSkeleton().listRowSeparator(.hidden).themedListRow()
            } else if books.isEmpty && hasLoaded && errorMessage == nil {
                ContentUnavailableView("No books", systemImage: "books.vertical", description: Text("This reading list is empty."))
                    .themedListRow()
            }
            if let errorMessage, books.isEmpty, !isLoading {
                LoadFailureView(title: "Couldn't load the readlist", message: errorMessage) {
                    Task { await reloadBooks() }
                }
                .listRowSeparator(.hidden)
                .themedListRow()
            }
            ForEach(books) { book in
                Button {
                    appState.presentReader(
                        book: book,
                        seriesTitle: readList.name,
                        seriesReadingDirection: book.remoteContext.readingDirection ?? "RIGHT_TO_LEFT",
                        seriesTags: []
                    )
                } label: {
                    HStack {
                        Image(systemName: book.completed ? "checkmark.circle.fill" : "book.closed")
                        VStack(alignment: .leading) {
                            Text(book.displayTitle)
                            Text("\(book.pageCount) pages").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .themedListRow()
            }
        }
        .themedScrollContent()
        .navigationTitle(readList.name)
        .task(id: loadTaskID) { await reloadBooks() }
        .pullToRefresh { await reloadBooks() }
        .onChange(of: appState.readerDismissalRevision) {
            Task { await reloadBooks() }
        }
    }

    private func reloadBooks() async {
        let loadID = UUID()
        activeLoadID = loadID
        isLoading = true
        errorMessage = nil
        defer { if activeLoadID == loadID { isLoading = false } }
        guard let client = appState.client(for: serverID) else { return }
        do {
            let fetched = try await client.allReadListBooks(readListID: readList.id)
            guard activeLoadID == loadID, !Task.isCancelled, appState.client(for: serverID) != nil else { return }
            books = fetched
            hasLoaded = true
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard activeLoadID == loadID, !Task.isCancelled, appState.client(for: serverID) != nil else { return }
            errorMessage = error.localizedDescription
        }
    }

    private var loadTaskID: String {
        "\(serverID.description):\(appState.client(for: serverID) == nil ? "pending" : "ready")"
    }
}

struct CatalogLoadSource: Hashable {
    let connectionID: String
    var refreshRevision = 0
}

private struct CatalogCollectionRoute: Hashable, Identifiable {
    let collection: CatalogCollection
    let serverID: ServerID
    var id: String { "\(serverID):collection:\(collection.id)" }
}

private struct CatalogReadListRoute: Hashable, Identifiable {
    let readList: CatalogReadingList
    let serverID: ServerID
    var id: String { "\(serverID):readlist:\(readList.id)" }
}
