import SwiftUI

struct RemotePosterView: View {
    @Environment(AppState.self) private var appState
    let series: Series
    var contentMode: ContentMode = .fill
    @State private var image: UIImage?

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
        .accessibilityLabel("Cover for \(book.displayTitle)")
    }
}
