import SwiftUI

struct RemotePosterView: View {
    let series: Series
    var contentMode: ContentMode = .fill

    var body: some View {
        PosterArtwork(key: series.id, server: series.key.serverID, contentMode: contentMode) { client in
            try await client.posterData(for: series)
        } placeholder: {
            Image(systemName: "book.closed").font(.largeTitle).foregroundStyle(.secondary)
        }
        .accessibilityLabel("Cover for \(series.title)")
    }
}

/// A book's own cover, falling back to its series cover while loading or
/// when the server has none for the book.
struct RemoteBookPosterView: View {
    let book: Book
    let series: Series

    var body: some View {
        PosterArtwork(key: PosterCache.bookKey(book), server: book.key.serverID, contentMode: .fill) { client in
            try await client.bookPosterData(for: book)
        } placeholder: {
            RemotePosterView(series: series)
        }
        .accessibilityLabel("Cover for \(book.displayTitle)")
    }
}

struct PosterRequest: Equatable {
    let key: String
    let connected: Bool
    let cacheRevision: Int
    let refreshRevision: Int

    func shouldRevalidate(after previous: Self?) -> Bool {
        guard connected, let previous, previous.key == key, previous.cacheRevision == cacheRevision else { return false }
        return previous.refreshRevision != refreshRevision
    }
}

private struct PosterArtwork<Placeholder: View>: View {
    @Environment(AppState.self) private var appState
    let key: String
    let server: ServerID
    let contentMode: ContentMode
    let load: @Sendable (ServerClient) async throws -> Data
    @ViewBuilder let placeholder: () -> Placeholder
    @State private var displayed: (key: String, revision: Int, image: UIImage)?
    @State private var previous: PosterRequest?

    var body: some View {
        let cache = appState.posters
        let client = appState.client(for: server)
        let request = PosterRequest(key: key, connected: client != nil,
                                    cacheRevision: appState.posterCacheRevision,
                                    refreshRevision: appState.posterRefreshRevision)
        let prepared = cache.preparedImage(for: key)
        let retained = displayed?.key == key && displayed?.revision == request.cacheRevision
            ? displayed?.image : nil
        ZStack {
            Rectangle().fill(.quaternary)
            if let image = prepared ?? retained {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else {
                placeholder()
            }
        }
        .clipped()
        .task(id: request) {
            guard !Task.isCancelled else { return }
            let refresh = request.shouldRevalidate(after: previous)
            previous = request
            let decoded: UIImage?
            if refresh, let client {
                decoded = try? await cache.revalidate(key) { [load] in try await load(client) }
            } else if let prepared {
                decoded = prepared
            } else {
                decoded = try? await cache.image(for: key) { [load] in
                    guard let client else { throw URLError(.notConnectedToInternet) }
                    return try await load(client)
                }
            }
            guard !Task.isCancelled, let decoded, retained !== decoded else { return }
            displayed = (key, request.cacheRevision, decoded)
        }
        .onDisappear { previous = nil }
    }
}
