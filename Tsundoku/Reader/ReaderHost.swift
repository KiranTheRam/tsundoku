import SwiftUI

struct ReaderHost: UIViewControllerRepresentable {
    let units: [ReaderDisplayUnit]
    let pages: [BookPage]
    let book: Book
    let client: ServerClient?
    let loader: PageLoader
    let preferences: ReaderPreferences
    let initialPage: Int
    let navigationRequestID: Int
    let centersVerticalNavigation: Bool
    let onPageChanged: (Int) -> Void
    let onPageSettled: (Int) -> Void
    let onBoundaryReached: (Bool) async -> Bool
    let onToggleChrome: () -> Void
    var liveTextActive = false
    var onLiveTextRequested: (() -> Void)?
    var onBoundaryPull: ((ReaderBoundaryPull?) -> Void)?
    var onReadingPageChanged: ((Int) -> Void)?

    func makeUIViewController(context: Context) -> ReaderCollectionController {
        let controller = ReaderCollectionController(
            units: units,
            pages: pages,
            book: book,
            client: client,
            loader: loader,
            preferences: preferences,
            initialPage: initialPage,
            initialNavigationRequestID: navigationRequestID
        )
        controller.onPageChanged = onPageChanged
        controller.onReadingPageChanged = onReadingPageChanged
        controller.onPageSettled = onPageSettled
        controller.onBoundaryReached = onBoundaryReached
        controller.onToggleChrome = onToggleChrome
        controller.onLiveTextRequested = onLiveTextRequested
        controller.onBoundaryPull = onBoundaryPull
        controller.setLiveTextActive(liveTextActive)
        return controller
    }

    func updateUIViewController(_ controller: ReaderCollectionController, context: Context) {
        controller.onPageChanged = onPageChanged
        controller.onReadingPageChanged = onReadingPageChanged
        controller.onPageSettled = onPageSettled
        controller.onBoundaryReached = onBoundaryReached
        controller.onToggleChrome = onToggleChrome
        controller.onLiveTextRequested = onLiveTextRequested
        controller.onBoundaryPull = onBoundaryPull
        controller.setLiveTextActive(liveTextActive)
        controller.handleNavigationRequest(
            id: navigationRequestID,
            page: initialPage,
            centerInVerticalMode: centersVerticalNavigation
        )
    }
}
