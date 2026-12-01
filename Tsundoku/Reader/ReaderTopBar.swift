import SwiftUI

/// The readers' top panel: close, the title and the actions on one row. On an
/// iPhone with a Dynamic Island in portrait the panel rises to the top of the
/// screen and wraps the island, with the row just below it, and its top
/// corners follow the screen's corners. Elsewhere (iPad, landscape, a notch,
/// no cutout) the panel sits below the top safe area.
///
/// The reader chrome is laid out ignoring the top and bottom safe areas (see
/// `ReaderChromeLayer`), so `safeArea` carries the root view's insets.
struct ReaderTopBar<Close: View, Title: View, Actions: View>: View {
    let safeArea: EdgeInsets
    let isRegularWidth: Bool
    @ViewBuilder let close: Close
    @ViewBuilder let title: Title
    @ViewBuilder let actions: Actions

    var body: some View {
        let wrapsIsland = ReaderChromeMetrics.topBarWrapsDynamicIsland(
            topSafeArea: safeArea.top, isRegularWidth: isRegularWidth
        )
        let islandInset = ReaderChromeMetrics.islandBarScreenInset(topSafeArea: safeArea.top)
        HStack {
            close
            title
            actions
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        // Room for the island above the row.
        .padding(.top, wrapsIsland
            ? ReaderChromeMetrics.islandBarRowTop(topSafeArea: safeArea.top) - islandInset - 4
            : 0)
        .readerChromePanel()
        .padding(.horizontal, wrapsIsland
            ? islandInset
            : ReaderChromeMetrics.panelSideInset(safeAreaBottom: safeArea.bottom))
        .padding(.top, wrapsIsland ? islandInset : safeArea.top + 8)
    }
}

/// The two lines of a reader's title. A line that repeats the one above it
/// is dropped, so a book named like its series is shown once.
struct ReaderTitleLines: Equatable {
    let primary: String
    let secondary: String?

    init(primary: String, secondary: String?) {
        self.primary = primary
        let secondary = secondary?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.secondary = secondary.flatMap { value in
            value.isEmpty || Self.matches(value, primary) ? nil : value
        }
    }

    /// EPUB: the current section's contents entry, with the book below. Before
    /// the first entry (or without a contents list) the book, with the series
    /// below.
    static func epub(sectionTitle: String?, bookTitle: String, seriesTitle: String) -> ReaderTitleLines {
        if let sectionTitle = sectionTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !sectionTitle.isEmpty {
            return ReaderTitleLines(primary: sectionTitle, secondary: bookTitle)
        }
        return ReaderTitleLines(primary: bookTitle, secondary: seriesTitle)
    }

    /// Image reader: the series, with the chapter or volume below.
    static func image(seriesTitle: String, bookTitle: String) -> ReaderTitleLines {
        ReaderTitleLines(primary: seriesTitle, secondary: bookTitle)
    }

    private static func matches(_ lhs: String, _ rhs: String) -> Bool {
        lhs.compare(rhs, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
}
