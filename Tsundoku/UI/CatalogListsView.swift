import SwiftUI

struct CollectionsCatalogView: View {
    @Environment(AppState.self) private var appState
    let libraryID: String?
    var refreshRevision = 0
    @State private var values: [CatalogCollection] = []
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
            ForEach(values) { collection in
                NavigationLink(value: CatalogCollectionRoute(
                    collection: collection,
                    serverID: loadedSource?.serverID
                )) {
                    HStack(spacing: 14) {
                        Image(systemName: collection.ordered ? "rectangle.stack.badge.play" : "rectangle.stack")
                            .font(.title2).frame(width: 42, height: 56).background(.quaternary, in: .rect(cornerRadius: 9))
                        VStack(alignment: .leading) {
                            Text(collection.name).font(.headline)
                            Text("\(collection.itemCount) series").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                    .padding()
                }
                .buttonStyle(.plain)
                .id("collection:\(collection.id)")
                Divider().padding(.leading, 70)
            }
        }
        .preference(key: LibraryCatalogIndexes.self, value: [
            .collections: LibraryAlphabet.targets(in: values, title: \.name) { "collection:\($0.id)" }
        ])
        .navigationDestination(for: CatalogCollectionRoute.self) {
            CollectionDetailView(collection: $0.collection, serverID: $0.serverID)
        }
        .task(id: loadSource) { await load() }
    }

    private func load() async {
        let source = loadSource
        if loadedSource?.serverID != source.serverID || loadedSource?.libraryID != source.libraryID {
            values = []
            errorMessage = nil
            hasLoaded = false
        } else if values.isEmpty {
            errorMessage = nil
            hasLoaded = false
        }
        loadedSource = source
        let loadID = UUID()
        activeLoadID = loadID
        guard let serverID = source.serverID,
              let client = appState.client(for: serverID) else {
            return
        }
        do {
            let fetched = try await client.allCollections(libraryID: libraryID)
            guard activeLoadID == loadID, loadSource == source else { return }
            values = fetched.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            errorMessage = nil
            hasLoaded = true
        } catch is CancellationError {
            return
        } catch {
            guard activeLoadID == loadID, loadSource == source else { return }
            errorMessage = error.localizedDescription
        }
    }

    private var loadSource: CatalogLoadSource {
        CatalogLoadSource(
            serverID: appState.activeProfile?.id,
            clientServerID: appState.activeClient?.profile.id,
            libraryID: libraryID,
            refreshRevision: refreshRevision
        )
    }
}

private struct CollectionDetailView: View {
    @Environment(AppState.self) private var appState
    let collection: CatalogCollection
    let serverID: ServerID?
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
        guard let serverID, let client = appState.client(for: serverID) else { return }
        do {
            let fetched = try await client.allCollectionSeries(collectionID: collection.id)
            guard activeLoadID == loadID, !Task.isCancelled, appState.activeProfile?.id == serverID else { return }
            series = fetched
            errorMessage = nil
            hasLoaded = true
        } catch is CancellationError {
            return
        } catch {
            guard activeLoadID == loadID, !Task.isCancelled, appState.activeProfile?.id == serverID else { return }
            errorMessage = error.localizedDescription
        }
    }

    private var loadTaskID: String {
        "\(serverID?.description ?? "none"):\(appState.activeClient?.profile.id.description ?? "pending")"
    }
}

struct ReadListsCatalogView: View {
    @Environment(AppState.self) private var appState
    let libraryID: String?
    var refreshRevision = 0
    @State private var values: [CatalogReadingList] = []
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
            ForEach(values) { readList in
                NavigationLink(value: CatalogReadListRoute(
                    readList: readList,
                    serverID: loadedSource?.serverID
                )) {
                    HStack(spacing: 14) {
                        Image(systemName: "list.bullet.rectangle").font(.title2).frame(width: 42, height: 56).background(.quaternary, in: .rect(cornerRadius: 9))
                        VStack(alignment: .leading) {
                            Text(readList.name).font(.headline)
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
                .id("readlist:\(readList.id)")
                Divider().padding(.leading, 70)
            }
        }
        .preference(key: LibraryCatalogIndexes.self, value: [
            .readLists: LibraryAlphabet.targets(in: values, title: \.name) { "readlist:\($0.id)" }
        ])
        .navigationDestination(for: CatalogReadListRoute.self) {
            ReadListDetailView(readList: $0.readList, serverID: $0.serverID)
        }
        .task(id: loadSource) { await load() }
    }

    private func load() async {
        let source = loadSource
        if loadedSource?.serverID != source.serverID || loadedSource?.libraryID != source.libraryID {
            values = []
            errorMessage = nil
            hasLoaded = false
        } else if values.isEmpty {
            errorMessage = nil
            hasLoaded = false
        }
        loadedSource = source
        let loadID = UUID()
        activeLoadID = loadID
        guard let serverID = source.serverID,
              let client = appState.client(for: serverID) else {
            return
        }
        do {
            let fetched = try await client.allReadLists(libraryID: libraryID)
            guard activeLoadID == loadID, loadSource == source else { return }
            values = fetched.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            errorMessage = nil
            hasLoaded = true
        } catch is CancellationError {
            return
        } catch {
            guard activeLoadID == loadID, loadSource == source else { return }
            errorMessage = error.localizedDescription
        }
    }

    private var loadSource: CatalogLoadSource {
        CatalogLoadSource(
            serverID: appState.activeProfile?.id,
            clientServerID: appState.activeClient?.profile.id,
            libraryID: libraryID,
            refreshRevision: refreshRevision
        )
    }
}

private struct ReadListDetailView: View {
    @Environment(AppState.self) private var appState
    let readList: CatalogReadingList
    let serverID: ServerID?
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
        .refreshable { await reloadBooks() }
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
        guard let serverID, let client = appState.client(for: serverID) else { return }
        do {
            let fetched = try await client.allReadListBooks(readListID: readList.id)
            guard activeLoadID == loadID, !Task.isCancelled, appState.activeProfile?.id == serverID else { return }
            books = fetched
            hasLoaded = true
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard activeLoadID == loadID, !Task.isCancelled, appState.activeProfile?.id == serverID else { return }
            errorMessage = error.localizedDescription
        }
    }

    private var loadTaskID: String {
        "\(serverID?.description ?? "none"):\(appState.activeClient?.profile.id.description ?? "pending")"
    }
}

struct CatalogLoadSource: Hashable {
    let serverID: ServerID?
    let clientServerID: ServerID?
    let libraryID: String?
    var refreshRevision = 0
}

private struct CatalogCollectionRoute: Hashable {
    let collection: CatalogCollection
    let serverID: ServerID?
}

private struct CatalogReadListRoute: Hashable {
    let readList: CatalogReadingList
    let serverID: ServerID?
}
