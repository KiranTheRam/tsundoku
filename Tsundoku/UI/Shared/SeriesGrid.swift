import SwiftUI

struct SeriesGrid: View {
    let series: [Series]
    let onLoadMore: (() -> Void)?
    @AppStorage(SeriesGridColumns.storageKey) private var columns = SeriesGridColumns.defaultCount

    var body: some View {
        LazyVGrid(columns: SeriesGridColumns.items(stored: columns), alignment: .leading, spacing: 22) {
            ForEach(series) { item in
                NavigationLink(value: item) { SeriesCard(series: item) }
                    .buttonStyle(PressableCardButtonStyle())
                    .id(item.id)
                    .onAppear {
                        if item.id == series.last?.id { onLoadMore?() }
                    }
            }
        }
        .navigationDestination(for: Series.self) { SeriesDetailView(series: $0) }
    }
}

/// Settings > Appearance > Covers per Row: the column count of the series
/// grids (Library, Downloads and the others built on `SeriesGrid`).
/// Device-local; up to 3 on an iPhone and 6 on an iPad.
enum SeriesGridColumns {
    static let storageKey = "catalog.gridColumns"
    static let spacing: CGFloat = 14

    static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    static func maximum(isPad: Bool) -> Int { isPad ? 6 : 3 }

    /// The column count of the original adaptive grid on an iPhone and an
    /// iPad mini in portrait.
    static func defaultCount(isPad: Bool) -> Int { isPad ? 4 : 2 }
    static var defaultCount: Int { defaultCount(isPad: isPad) }

    static func count(stored: Int, isPad: Bool) -> Int {
        min(max(stored, 1), maximum(isPad: isPad))
    }

    static func items(stored: Int) -> [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: spacing, alignment: .top),
            count: count(stored: stored, isPad: isPad)
        )
    }
}

struct SeriesCard: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    let series: Series
    /// Marks content that can be read from this device. It sits in the top
    /// trailing corner, directly below the unread count when there is one.
    var showsDownloadBadge = false

    var body: some View {
        let theme = appState.appAppearanceSettings.theme
        let design = theme.design(for: colorScheme)
        let badgeFill = theme == .spectrum
            ? theme.accent(for: series.libraryContentType, colorScheme: colorScheme)
            : design.badgeBackground
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { proxy in
                RemotePosterView(series: series)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipShape(.rect(cornerRadius: design.cardCornerRadius))
                    .contentShape(.rect(cornerRadius: design.cardCornerRadius))
                    .cardShadow()
                    .overlay(alignment: .topTrailing) {
                        VStack(alignment: .trailing, spacing: 4) {
                            if series.showsUnreadBadge {
                                Text("\(series.unreadCount)")
                                    .font(.caption.bold()).padding(.horizontal, 7).padding(.vertical, 4)
                                    .background(badgeFill, in: Capsule())
                                    .foregroundStyle(design.badgeInk)
                            }
                            if showsDownloadBadge {
                                Image(systemName: "arrow.down")
                                    .font(.caption.bold())
                                    .frame(width: SeriesCardMetrics.badgeHeight, height: SeriesCardMetrics.badgeHeight)
                                    .background(badgeFill, in: Circle())
                                    .foregroundStyle(design.badgeInk)
                                    .accessibilityLabel("Downloaded")
                                    .accessibilityIdentifier("series.downloadBadge")
                            }
                        }
                        .padding(7)
                    }
                }
            .aspectRatio(SeriesCardMetrics.coverAspectRatio, contentMode: .fit)
            VStack(alignment: .leading, spacing: 2) {
                let server = appState.catalogProfiles.count > 1
                    ? appState.catalogProfiles.first { $0.id == series.key.serverID } : nil
                Text(series.title)
                    .font(.headline)
                    .lineLimit(2, reservesSpace: server == nil)
                if let server {
                    Text(server.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

enum SeriesCardMetrics {
    /// A consistent 2:3 silhouette matches common manga volumes while allowing
    /// unusually sized source artwork to be center-cropped inside the frame.
    static let coverAspectRatio: CGFloat = 2.0 / 3.0
    /// Matches the unread capsule's height (caption bold plus 4-point padding).
    static let badgeHeight: CGFloat = 24
}
