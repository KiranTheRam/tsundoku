import SwiftUI

struct SeriesGrid: View {
    let series: [Series]
    let onLoadMore: (() -> Void)?
    @AppStorage(SeriesGridSize.storageKey) private var gridSize = SeriesGridSize.medium

    var body: some View {
        LazyVGrid(columns: SeriesGridMetrics.columns(for: gridSize), alignment: .leading, spacing: 22) {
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

enum SeriesGridMetrics {
    static func columns(for size: SeriesGridSize) -> [GridItem] {
        [GridItem(.adaptive(minimum: size.minimumWidth, maximum: size.maximumWidth), spacing: 14, alignment: .top)]
    }
}

/// Settings > Appearance > Grid Size: how large the covers are in the
/// Library, Downloads and other series grids. Device-local. On an iPhone
/// Small, Medium and Large show three, two and one covers per row.
enum SeriesGridSize: String, CaseIterable, Identifiable {
    case small, medium, large

    static let storageKey = "catalog.gridSize"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        }
    }

    var minimumWidth: CGFloat {
        switch self {
        case .small: 96
        case .medium: 132
        case .large: 200
        }
    }

    var maximumWidth: CGFloat {
        switch self {
        case .small: 130
        case .medium: 184
        case .large: 360
        }
    }

    /// How many covers fit in a row of `width` points, as the adaptive grid
    /// lays them out with 14 points between them.
    func columnCount(width: CGFloat, spacing: CGFloat = 14) -> Int {
        max(1, Int((width + spacing) / (minimumWidth + spacing)))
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
