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
