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
    /// A page turn from a bound keyboard, controller or Apple Pencil.
    var pageTurnRequest: ReaderPageTurnRequest?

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
        // A new book or layout starts a new controller; the request that
        // turned the previous one must not turn this one too.
        controller.ignorePageTurnRequest(pageTurnRequest)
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
        controller.updatePreferences(preferences)
        controller.handleNavigationRequest(
            id: navigationRequestID,
            page: initialPage,
            centerInVerticalMode: centersVerticalNavigation
        )
        controller.handlePageTurnRequest(pageTurnRequest)
    }
}

/// Asks the hosted reader to turn one page in reading order. Each request
/// has a new `id`, so SwiftUI updates never repeat a turn.
struct ReaderPageTurnRequest: Equatable {
    let id: Int
    let next: Bool
}
