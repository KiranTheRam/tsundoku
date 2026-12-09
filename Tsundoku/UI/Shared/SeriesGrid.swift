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
    /// The book Continue Reading resumes. The card then shows that book's
    /// cover, title and progress, with the series as context.
    var resumeBook: Book? = nil

    var body: some View {
        let theme = appState.appAppearanceSettings.theme
        let design = theme.design(for: colorScheme)
        let badgeFill = theme == .spectrum
            ? theme.accent(for: series.libraryContentType, colorScheme: colorScheme)
            : design.badgeBackground
        let titles = CardTitles.make(series: series, resumeBook: resumeBook)
        let progress = resumeBook?.readingProgress ?? series.readingProgress
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { proxy in
                cover
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .overlay(alignment: .bottom) {
                        if progress > 0 {
                            CoverProgressBar(
                                value: progress,
                                accent: theme.accent(for: series.libraryContentType, colorScheme: colorScheme)
                            )
                        }
                    }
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
                Text(titles.primary)
                    .font(.headline)
                    .lineLimit(titles.secondary == nil ? 2 : 1, reservesSpace: server == nil)
                if let secondary = titles.secondary {
                    Text(secondary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let server {
                    Text(server.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var cover: some View {
        if let resumeBook {
            RemoteBookPosterView(book: resumeBook, series: series)
        } else {
            RemotePosterView(series: series)
        }
    }
}

/// Reading progress along the bottom edge of a cover, with its percentage.
struct CoverProgressBar: View {
    /// The strip's height, so controls over the cover can sit above it.
    static let height: CGFloat = 34

    let value: Double
    let accent: Color

    var body: some View {
        let fraction = min(1, max(0, value))
        HStack(spacing: 6) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.3))
                    Capsule().fill(accent)
                        .frame(width: max(4, proxy.size.width * fraction))
                }
            }
            .frame(height: 4)
            Text(ReadingProgressPolicy.percentLabel(fraction))
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
                .fixedSize()
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 7)
        .frame(height: Self.height, alignment: .bottom)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
        }
        .environment(\.colorScheme, .dark)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue(ReadingProgressPolicy.percentLabel(fraction))
        .accessibilityIdentifier("cover.progress")
    }
}

/// The lines under a card. Continue Reading names the book being read, so a
/// later novel in a series is not shown under the first one's name. Numbered
/// volumes and chapters ("Volume 3") read better under the series' name.
struct CardTitles: Equatable {
    let primary: String
    let secondary: String?

    static func make(series: Series, resumeBook: Book?) -> CardTitles {
        guard let resumeBook else { return CardTitles(primary: series.title, secondary: nil) }
        let bookTitle = resumeBook.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if bookTitle.isEmpty || sameTitle(bookTitle, series.title) {
            return CardTitles(primary: series.title, secondary: nil)
        }
        if isNumberedLabel(bookTitle, number: resumeBook.number) {
            return CardTitles(primary: series.title, secondary: bookTitle)
        }
        return CardTitles(primary: bookTitle, secondary: series.title)
    }

    private static func sameTitle(_ lhs: String, _ rhs: String) -> Bool {
        lhs.trimmingCharacters(in: .whitespacesAndNewlines)
            .compare(rhs.trimmingCharacters(in: .whitespacesAndNewlines),
                     options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    /// "Volume 3", "Vol. 3", "Chapter 12.5", "Book 2", "#4" or a bare number.
    static func isNumberedLabel(_ title: String, number: String) -> Bool {
        if sameTitle(title, number) { return true }
        let pattern = #"^(volume|vol\.?|chapter|ch\.?|book|issue|episode|part|#)?\s*\d+([.,]\d+)?$"#
        return title.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

enum SeriesCardMetrics {
    /// A consistent 2:3 silhouette matches common manga volumes while allowing
    /// unusually sized source artwork to be center-cropped inside the frame.
    static let coverAspectRatio: CGFloat = 2.0 / 3.0
    /// Matches the unread capsule's height (caption bold plus 4-point padding).
    static let badgeHeight: CGFloat = 24
}
