import SwiftUI

struct CollectionsCatalogView: View {
    @Environment(AppState.self) private var appState
    let libraryID: String?
    @State private var values: [CatalogCollection] = []
    @State private var errorMessage: String?

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(values) { collection in
                NavigationLink(value: collection) {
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
                Divider().padding(.leading, 70)
            }
        }
        .navigationDestination(for: CatalogCollection.self) { CollectionDetailView(collection: $0) }
        .task(id: libraryID) { await load() }
        .overlay { if values.isEmpty && errorMessage == nil { ProgressView() } }
        .alert("Collections error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("Retry") { Task { await load() } }
        } message: { Text(errorMessage ?? "") }
    }

    private func load() async {
        guard let client = appState.activeClient else { return }
        do { values = try await client.collections(libraryID: libraryID).content }
        catch { errorMessage = error.localizedDescription }
    }
}

private struct CollectionDetailView: View {
    @Environment(AppState.self) private var appState
    let collection: CatalogCollection
    @State private var series: [Series] = []
    @State private var errorMessage: String?

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) { SeriesGrid(series: series, onLoadMore: nil).padding() }
            .navigationTitle(collection.name)
            .task {
                guard let client = appState.activeClient else { return }
                do { series = try await client.collectionSeries(collectionID: collection.id).content }
                catch { errorMessage = error.localizedDescription }
            }
            .alert("Collection error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK") {}
            } message: { Text(errorMessage ?? "") }
    }
}

struct ReadListsCatalogView: View {
    @Environment(AppState.self) private var appState
    let libraryID: String?
    @State private var values: [CatalogReadingList] = []
    @State private var errorMessage: String?

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(values) { readList in
                NavigationLink(value: readList) {
                    HStack(spacing: 14) {
                        Image(systemName: "list.bullet.rectangle").font(.title2).frame(width: 42, height: 56).background(.quaternary, in: .rect(cornerRadius: 9))
                        VStack(alignment: .leading) {
                            Text(readList.name).font(.headline)
                            if !readList.summary.isEmpty { Text(readList.summary).lineLimit(2).foregroundStyle(.secondary) }
                            Text("\(readList.itemCount) books").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                    .padding()
                }
                .buttonStyle(.plain)
                Divider().padding(.leading, 70)
            }
        }
        .navigationDestination(for: CatalogReadingList.self) { ReadListDetailView(readList: $0) }
        .task(id: libraryID) { await load() }
        .overlay { if values.isEmpty && errorMessage == nil { ProgressView() } }
        .alert("Readlists error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("Retry") { Task { await load() } }
        } message: { Text(errorMessage ?? "") }
    }

    private func load() async {
        guard let client = appState.activeClient else { return }
        do { values = try await client.readLists(libraryID: libraryID).content }
        catch { errorMessage = error.localizedDescription }
    }
}

private struct ReadListDetailView: View {
    @Environment(AppState.self) private var appState
    let readList: CatalogReadingList
    @State private var books: [Book] = []
    @State private var selection: Book?
    @State private var errorMessage: String?

    var body: some View {
        List(books) { book in
            Button { selection = book } label: {
                HStack {
                    Image(systemName: book.completed ? "checkmark.circle.fill" : "book.closed")
                    VStack(alignment: .leading) {
                        Text(book.displayTitle)
                        Text("\(book.pageCount) pages").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .foregroundStyle(.primary)
        }
        .navigationTitle(readList.name)
        .task {
            guard let client = appState.activeClient else { return }
            do { books = try await client.readListBooks(readListID: readList.id).content }
            catch { errorMessage = error.localizedDescription }
        }
        .fullScreenCover(item: $selection, onDismiss: {
            Task { await reloadBooks() }
        }) { book in
            if book.contentKind == .epub {
                EPUBReaderScreen(book: book, seriesTitle: readList.name)
            } else {
                ReaderScreen(
                    book: book,
                    seriesTitle: readList.name,
                    seriesReadingDirection: book.remoteContext.readingDirection ?? "RIGHT_TO_LEFT",
                    seriesTags: []
                )
            }
        }
        .alert("Readlist error", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") {}
        } message: { Text(errorMessage ?? "") }
    }

    private func reloadBooks() async {
        guard let client = appState.activeClient else { return }
        do { books = try await client.readListBooks(readListID: readList.id).content }
        catch { errorMessage = error.localizedDescription }
    }
}
