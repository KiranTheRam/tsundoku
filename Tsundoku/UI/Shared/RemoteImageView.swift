import SwiftUI

struct RemotePosterView: View {
    @Environment(AppState.self) private var appState
    let series: Series
    var contentMode: ContentMode = .fill
    @State private var image: UIImage?
    @State private var refreshKey: String?

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else {
                Image(systemName: "book.closed").font(.largeTitle).foregroundStyle(.secondary)
            }
        }
        .clipped()
        .task(id: "\(series.id):\(appState.client(for: series.key.serverID)?.profile.id.description ?? "pending"):\(appState.posterCacheRevision)") {
            image = nil
            let decoded = try? await appState.posters.image(
                for: series, client: appState.client(for: series.key.serverID)
            )
            guard !Task.isCancelled else { return }
            image = decoded
        }
        .onChange(of: appState.posterRefreshRevision) {
            if image != nil { refreshKey = series.id }
        }
        .task(id: "\(series.id):\(refreshKey ?? ""):\(appState.posterCacheRevision)") {
            guard let refreshKey, refreshKey == series.id else { return }
            defer { if !Task.isCancelled { self.refreshKey = nil } }
            guard let client = appState.client(for: series.key.serverID) else { return }
            if let replacement = try? await appState.posters.revalidate(refreshKey, load: {
                try await client.posterData(for: series)
            }), !Task.isCancelled {
                image = replacement
            }
        }
        .accessibilityLabel("Cover for \(series.title)")
    }
}

/// A book's own cover, falling back to its series cover while loading or
/// when the server has none for the book.
struct RemoteBookPosterView: View {
    @Environment(AppState.self) private var appState
    let book: Book
    let series: Series
    @State private var image: UIImage?
    @State private var refreshKey: String?

    var body: some View {
        ZStack {
            if let image {
                Rectangle().fill(.quaternary)
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                RemotePosterView(series: series)
            }
        }
        .clipped()
        .task(id: "\(book.id):\(appState.client(for: book.key.serverID)?.profile.id.description ?? "pending"):\(appState.posterCacheRevision)") {
            let decoded = try? await appState.posters.image(
                for: book, client: appState.client(for: book.key.serverID)
            )
            guard !Task.isCancelled else { return }
            image = decoded
        }
        .onChange(of: appState.posterRefreshRevision) {
            if image != nil { refreshKey = PosterCache.bookKey(book) }
        }
        .task(id: "\(PosterCache.bookKey(book)):\(refreshKey ?? ""):\(appState.posterCacheRevision)") {
            guard let refreshKey, refreshKey == PosterCache.bookKey(book) else { return }
            defer { if !Task.isCancelled { self.refreshKey = nil } }
            guard let client = appState.client(for: book.key.serverID) else { return }
            if let replacement = try? await appState.posters.revalidate(refreshKey, load: {
                try await client.bookPosterData(for: book)
            }), !Task.isCancelled {
                image = replacement
            }
        }
        .accessibilityLabel("Cover for \(book.displayTitle)")
    }
}
