import SwiftUI

/// The readers' top panel. On an iPhone with a Dynamic Island in portrait it
/// rises to the top of the screen and wraps the island: the close button and
/// the actions sit either side of it, and the title is centred below. Its top
/// corners then follow the screen's corners. Elsewhere (iPad, landscape, a
/// notch, no cutout) it is the single row below the top safe area.
///
/// The reader chrome is laid out ignoring the top and bottom safe areas (see
/// `ReaderChromeLayer`), so `safeArea` carries the root view's insets.
struct ReaderTopBar<Close: View, Title: View, Actions: View>: View {
    let safeArea: EdgeInsets
    let isRegularWidth: Bool
    @ViewBuilder let close: Close
    /// The title, centred under the island (`true`) or leading in the row.
    @ViewBuilder let title: (_ centered: Bool) -> Title
    @ViewBuilder let actions: Actions

    var body: some View {
        if ReaderChromeMetrics.topBarWrapsDynamicIsland(
            topSafeArea: safeArea.top, isRegularWidth: isRegularWidth
        ) {
            let inset = ReaderChromeMetrics.islandBarScreenInset(topSafeArea: safeArea.top)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    close
                    Spacer(minLength: 0)
                    actions
                }
                .padding(.top, ReaderChromeMetrics.islandBarRowTopPadding)
                title(true)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 8)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .readerChromePanel()
            .padding(.horizontal, inset)
            .padding(.top, inset)
        } else {
            HStack {
                close
                title(false)
                actions
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .readerChromePanel()
            .padding(.horizontal, ReaderChromeMetrics.panelSideInset(safeAreaBottom: safeArea.bottom))
            .padding(.top, safeArea.top + 8)
        }
    }
}
