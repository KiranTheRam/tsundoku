import UIKit
import VisionKit

@MainActor
final class ReaderCollectionController: UICollectionViewController, UICollectionViewDelegateFlowLayout, UIGestureRecognizerDelegate {
    private var units: [ReaderDisplayUnit]
    private let pages: [BookPage]
    private let book: Book
    private let client: ServerClient?
    private let loader: PageLoader
    private var preferences: ReaderPreferences
    private let initialPage: Int
    private var lastNavigationRequestID: Int
    private var lastPageTurnRequestID: Int?
    private var pageReportingState = ReaderPageReportingState()
    private var preloadTask: Task<Void, Never>?
    private var preloadSchedulingState = ReaderPreloadSchedulingState()
    private var lastPreloadedDisplayIndex: Int?
    private var preloadWindow = ReaderPreloadWindow()
    private var hasPositionedInitially = false
    private var laidOutSize = CGSize.zero
    private var isRestoringLayout = false
    private var isApplyingLayout = false
    private var navigationIsUserInitiated = false
    // The anchor belongs to this book/controller, never to a screen shape.
    private var positionAnchor: (segment: PageSegment, fraction: CGFloat)?
    private var boundaryRequestState = ReaderBoundaryRequestState()
    private var boundaryTask: Task<Void, Never>?
    private var isLiveTextActive = false
    private let advanceTap = UITapGestureRecognizer()
    private var liveTextLongPress: UILongPressGestureRecognizer?
    var onPageChanged: ((Int) -> Void)?
    var onReadingPageChanged: ((Int) -> Void)?
    var onPageSettled: ((Int) -> Void)?
    var onBoundaryReached: ((Bool) async -> Bool)?
    var onBoundaryPull: ((ReaderBoundaryPull?) -> Void)?
    private var reportedBoundaryPull: ReaderBoundaryPull?
    var onToggleChrome: (() -> Void)?
    var onLiveTextRequested: (() -> Void)?

    init(
        units: [ReaderDisplayUnit],
        pages: [BookPage],
        book: Book,
        client: ServerClient?,
        loader: PageLoader,
        preferences: ReaderPreferences,
        initialPage: Int,
        initialNavigationRequestID: Int
    ) {
        self.units = ReaderCollectionOrder.displayUnits(units, mode: preferences.mode)
        self.pages = pages
        self.book = book
        self.client = client
        self.loader = loader
        self.preferences = preferences
        self.initialPage = initialPage
        lastNavigationRequestID = initialNavigationRequestID
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = preferences.mode == .verticalContinuous ? .vertical : .horizontal
        layout.minimumLineSpacing = preferences.mode == .verticalContinuous ? preferences.pageGap : 0
        super.init(collectionViewLayout: layout)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = .black
        collectionView.isPagingEnabled = preferences.mode != .verticalContinuous
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.showsVerticalScrollIndicator = preferences.mode == .verticalContinuous
        collectionView.delaysContentTouches = false
        // ReaderScreen expands this controller beneath the system safe areas.
        // Prevent UIKit from adding a second inset around the page surface.
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.contentInset = .zero
        collectionView.scrollIndicatorInsets = .zero
        view.insetsLayoutMarginsFromSafeArea = false
        collectionView.insetsLayoutMarginsFromSafeArea = false
        collectionView.register(ReaderPageCell.self, forCellWithReuseIdentifier: ReaderPageCell.reuseIdentifier)
        let tapGesture = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tapGesture.cancelsTouchesInView = false
        tapGesture.delegate = self
        collectionView.addGestureRecognizer(tapGesture)
        advanceTap.addTarget(self, action: #selector(tapped(_:)))
        advanceTap.numberOfTapsRequired = 2
        advanceTap.delegate = self
        advanceTap.isEnabled = preferences.advancesOnDoubleTap
        collectionView.addGestureRecognizer(advanceTap)
        tapGesture.require(toFail: advanceTap)
        if ReaderLiveText.isSupported {
            let longPress = UILongPressGestureRecognizer(target: self, action: #selector(longPressed(_:)))
            longPress.delegate = self
            collectionView.addGestureRecognizer(longPress)
            liveTextLongPress = longPress
        }
    }

    /// Applies settings edited while this controller is on screen. Mode and
    /// spread changes start a new controller (see `ReaderScreen`'s `.id`);
    /// everything else that shapes pages is laid out again here, silently and
    /// around the current position, like a rotation.
    func updatePreferences(_ newValue: ReaderPreferences) {
        let old = preferences
        guard newValue != old else { return }
        preferences = newValue
        advanceTap.isEnabled = newValue.advancesOnDoubleTap
        guard ReaderLivePreferencePolicy.requiresRelayout(from: old, to: newValue) else { return }
        if let layout = collectionViewLayout as? UICollectionViewFlowLayout {
            layout.minimumLineSpacing = newValue.mode == .verticalContinuous ? newValue.pageGap : 0
        }
        guard isViewLoaded, hasPositionedInitially else { return }
        if newValue.mode == .verticalContinuous,
           ReaderLivePreferencePolicy.onlyGapChanged(from: old, to: newValue) {
            applyGapChange()
            return
        }
        // A zero size makes the next layout pass rebuild units, reload the
        // cells and restore the anchor without reporting a reading event.
        laidOutSize = .zero
        view.setNeedsLayout()
    }

    /// Vertical pages are one segment per cell, so a new gap only moves
    /// cells: keep them (no reload flash) and hold the reading line on the
    /// same point of the same page.
    private func applyGapChange() {
        let anchor = positionAnchor
        isRestoringLayout = true
        defer { isRestoringLayout = false }
        collectionView.collectionViewLayout.invalidateLayout()
        collectionView.layoutIfNeeded()
        guard let anchor,
              let index = units.firstIndex(where: { $0.segments.contains(anchor.segment) }),
              let frame = collectionView.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame
        else { return }
        let line = ReaderVisiblePageReference.point(bounds: collectionView.bounds,
            contentOffset: .zero, mode: preferences.mode).y
        let offset = frame.minY + anchor.fraction * frame.height - line
        collectionView.contentOffset.y = min(max(0, offset),
            max(0, collectionView.contentSize.height - collectionView.bounds.height))
    }

    func setLiveTextActive(_ active: Bool) {
        guard active != isLiveTextActive else { return }
        isLiveTextActive = active
        guard isViewLoaded else { return }
        collectionView.visibleCells
            .compactMap { $0 as? ReaderPageCell }
            .forEach { $0.setLiveTextActive(active) }
    }

    override func viewWillLayoutSubviews() {
        if hasPositionedInitially, collectionView.bounds.size != laidOutSize {
            isRestoringLayout = true
            navigationIsUserInitiated = false
        }
        super.viewWillLayoutSubviews()
    }

    override func viewDidLayoutSubviews() {
        guard !isApplyingLayout else { return }
        super.viewDidLayoutSubviews()
        let size = collectionView.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        guard !hasPositionedInitially || size != laidOutSize else {
            isRestoringLayout = false
            return
        }
        isApplyingLayout = true
        defer { isApplyingLayout = false }
        isRestoringLayout = true
        navigationIsUserInitiated = false
        let anchor = positionAnchor
        let page = anchor?.segment.pageIndex ?? initialPage
        units = ReaderCollectionOrder.displayUnits(
            ReaderPagePlanner.units(pages: pages, preferences: preferences,
                                    landscape: size.width > size.height), mode: preferences.mode
        )
        laidOutSize = size
        lastPreloadedDisplayIndex = nil
        preloadWindow = ReaderPreloadWindow()
        collectionView.collectionViewLayout.invalidateLayout()
        collectionView.reloadData()
        collectionView.layoutIfNeeded()
        let index = anchor.flatMap { saved in
            units.firstIndex { $0.segments.contains(saved.segment) }
        } ?? ReaderInitialPosition.displayIndex(for: page, in: units)
        if let index {
            if preferences.mode == .verticalContinuous, let anchor,
               let frame = collectionView.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame {
                let line = ReaderVisiblePageReference.point(bounds: collectionView.bounds,
                    contentOffset: .zero, mode: preferences.mode).y
                let offset = frame.minY + anchor.fraction * frame.height - line
                collectionView.contentOffset.y = min(max(0, offset),
                    max(0, collectionView.contentSize.height - size.height))
            } else {
                collectionView.scrollToItem(at: IndexPath(item: index, section: 0),
                    at: preferences.mode == .verticalContinuous ? .top : .centeredHorizontally, animated: false)
            }
            collectionView.layoutIfNeeded()
            hasPositionedInitially = true
            // Layout is never a reading action, even if a pending animation ends.
            report(page: page, settled: false)
            if anchor == nil { capturePosition(at: index, page: page) }
            preload(aroundDisplayIndex: index)
        }
        isRestoringLayout = false
    }

    private func capturePosition(at index: Int, page: Int) {
        guard let segment = units[index].segments.first(where: { $0.pageIndex == page }),
              let frame = collectionView.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame else { return }
        let reference = ReaderVisiblePageReference.point(bounds: collectionView.bounds,
            contentOffset: collectionView.contentOffset, mode: preferences.mode)
        // A short final page can start below the reading line. Anchor its
        // top on resize instead of restoring a point on the preceding page.
        positionAnchor = (segment, max(0, reference.y - frame.minY) / max(1, frame.height))
    }

    deinit {
        preloadTask?.cancel()
        boundaryTask?.cancel()
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        // A running window would immediately refill the purged caches.
        // Visible cells retain their own waiters. Resume on the next turn.
        preloadTask?.cancel()
        preloadTask = nil
        preloadSchedulingState = ReaderPreloadSchedulingState()
        preloadWindow = ReaderPreloadWindow()
        Task { await loader.purgeMemory() }
    }

    override var keyCommands: [UIKeyCommand]? {
        // A key the user bound in Page Turn Controls does only what they
        // chose, so the built-in command for that key steps aside.
        let bound = ReaderRemoteControls.shared.bindings.boundKeyUsages
        return ReaderBuiltInKeys.commands(excluding: bound).map { key in
            UIKeyCommand(title: key.next ? "Next page" : "Previous page",
                         action: key.next ? #selector(nextUnit) : #selector(previousUnit),
                         input: key.input, modifierFlags: [])
        }
    }

    func ignorePageTurnRequest(_ request: ReaderPageTurnRequest?) {
        lastPageTurnRequestID = request?.id
    }

    func handlePageTurnRequest(_ request: ReaderPageTurnRequest?) {
        guard let request, request.id != lastPageTurnRequestID else { return }
        lastPageTurnRequestID = request.id
        guard hasPositionedInitially, !isRestoringLayout else { return }
        if request.next { nextUnit() } else { previousUnit() }
    }

    func navigate(toPage page: Int, animated: Bool, centerInVerticalMode: Bool = false) {
        guard let index = units.firstIndex(where: { $0.segments.contains(where: { $0.pageIndex == page }) }) else { return }
        let centerVertically = centerInVerticalMode && preferences.mode == .verticalContinuous
        // A grid selection should center even when the selected page already
        // crosses the reading line. Other jumps keep their reading-line check.
        let reference = ReaderVisiblePageReference.point(
            bounds: collectionView.bounds,
            contentOffset: collectionView.contentOffset,
            mode: preferences.mode
        )
        let readingIndex = verticalEndIndex ?? collectionView.indexPathForItem(at: reference)?.item
        guard centerVertically || readingIndex != index else { return }
        navigationIsUserInitiated = true
        collectionView.scrollToItem(
            at: IndexPath(item: index, section: 0),
            at: centerVertically ? .centeredVertically
                : (preferences.mode == .verticalContinuous ? .top : .centeredHorizontally),
            animated: animated
        )
    }

    func handleNavigationRequest(id: Int, page: Int, centerInVerticalMode: Bool) {
        guard id != lastNavigationRequestID else { return }
        lastNavigationRequestID = id
        navigate(toPage: page, animated: true, centerInVerticalMode: centerInVerticalMode)
    }

    override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { units.count }

    override func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ReaderPageCell.reuseIdentifier, for: indexPath) as! ReaderPageCell
        cell.zoomTap.require(toFail: advanceTap)
        cell.configure(
            unit: units[indexPath.item],
            book: book,
            client: client,
            loader: loader,
            preferences: preferences,
            liveTextActive: isLiveTextActive
        )
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        guard preferences.mode == .verticalContinuous, let segment = units[indexPath.item].segments.first, pages.indices.contains(segment.pageIndex) else { return collectionView.bounds.size }
        let page = pages[segment.pageIndex]
        let width = collectionView.bounds.width
        return CGSize(width: width, height: max(120, width / max(0.1, page.aspectRatio)))
    }

    override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard hasPositionedInitially, !isRestoringLayout, collectionView.bounds.size == laidOutSize else { return }
        reportVisiblePage(settled: false)
        requestAdjacentBookIfOverscrolling(scrollView)
        reportBoundaryPull(scrollView)
    }

    override func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        navigationIsUserInitiated = true
    }

    override func scrollViewWillEndDragging(
        _ scrollView: UIScrollView,
        withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        // Vertical reading moves on only if the pull is still past the
        // threshold when the finger lifts, so easing back cancels it.
        guard preferences.mode == .verticalContinuous, navigationIsUserInitiated, !isRestoringLayout,
              let pull = boundaryPull(in: scrollView), pull.isArmed else { return }
        requestAdjacentBook(next: pull.next)
    }

    override func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { reportVisiblePage(settled: true) }
    }

    override func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        reportVisiblePage(settled: true)
    }

    override func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        reportVisiblePage(settled: true)
    }

    /// A short last page can never reach the reading line. Count it at
    /// the bottom, including the pull before a book transition. Layout
    /// alone can preserve that page but must never advance to it.
    private var verticalEndIndex: Int? {
        guard preferences.mode == .verticalContinuous,
              let last = units.indices.last,
              navigationIsUserInitiated || positionAnchor?.segment.pageIndex == units[last].firstPage,
              collectionView.contentSize.height > collectionView.bounds.height,
              collectionView.bounds.maxY >= collectionView.contentSize.height - 0.5 else { return nil }
        return last
    }

    private func reportVisiblePage(settled: Bool) {
        guard hasPositionedInitially, !isRestoringLayout,
              collectionView.bounds.size == laidOutSize else { return }
        let reference = ReaderVisiblePageReference.point(
            bounds: collectionView.bounds,
            contentOffset: collectionView.contentOffset,
            mode: preferences.mode
        )
        let directIndex = verticalEndIndex ?? collectionView.indexPathForItem(at: reference)?.item
        let candidate = directIndex ?? collectionView.indexPathsForVisibleItems.min { lhs, rhs in
            distanceFromReference(for: lhs, reference: reference) < distanceFromReference(for: rhs, reference: reference)
        }?.item
        guard let index = candidate, units.indices.contains(index) else { return }
        let savedPage = positionAnchor?.segment.pageIndex
        let page = !navigationIsUserInitiated && units[index].segments.contains(where: { $0.pageIndex == savedPage })
            ? (savedPage ?? units[index].firstPage) : units[index].lastReadingPage
        capturePosition(at: index, page: page)
        preload(aroundDisplayIndex: index)

        report(page: page, settled: settled && navigationIsUserInitiated)
        if settled { navigationIsUserInitiated = false }
    }

    private func report(page: Int, settled: Bool) {
        let changes = pageReportingState.changes(for: page, settled: settled, userInitiated: navigationIsUserInitiated)
        if let visiblePage = changes.visible {
            onPageChanged?(visiblePage)
            if navigationIsUserInitiated { onReadingPageChanged?(visiblePage) }
        }
        if let settledPage = changes.settled { onPageSettled?(settledPage) }
    }

    private func distanceFromReference(for indexPath: IndexPath, reference: CGPoint) -> CGFloat {
        guard let attributes = collectionView.collectionViewLayout.layoutAttributesForItem(at: indexPath) else {
            return .greatestFiniteMagnitude
        }
        return preferences.mode == .verticalContinuous
            ? abs(attributes.frame.midY - reference.y)
            : abs(attributes.frame.midX - reference.x)
    }

    private func preload(aroundDisplayIndex index: Int) {
        guard index != lastPreloadedDisplayIndex else { return }
        lastPreloadedDisplayIndex = index
        // A vertical scroll can cross several reading-line boundaries before a
        // large color page finishes downloading. Keep the current bounded
        // window alive rather than cancelling and restarting the same bytes on
        // every boundary; when it drains, continue from the newest position.
        guard let nextIndex = preloadSchedulingState.request(index) else { return }
        startPreload(aroundDisplayIndex: nextIndex)
    }

    private func startPreload(aroundDisplayIndex index: Int) {
        let indexes = ReaderPreloadPlanner.displayIndexes(
            around: index,
            unitCount: units.count,
            mode: preferences.mode
        )
        let cropPolicy = preferences.cropPolicy
        let requested = preloadWindow.advance(to: index, indexes: indexes)
        let jobs = requested.flatMap { units[$0].segments }
        let nearest = ([index] + indexes.sorted { abs($0 - index) < abs($1 - index) })
            .flatMap { units[$0].segments }
        preloadTask = Task(priority: .utility) { [weak self, book, client, loader, cropPolicy] in
            guard !Task.isCancelled else { return }
            await loader.prioritize(nearest, book: book, cropPolicy: cropPolicy)
            await withTaskGroup(of: Void.self) { group in
                var iterator = jobs.makeIterator()
                for _ in 0..<min(3, jobs.count) {
                    guard let job = iterator.next() else { break }
                    group.addTask {
                        guard !Task.isCancelled else { return }
                        _ = try? await loader.image(
                            for: book,
                            segment: job,
                            cropPolicy: cropPolicy,
                            client: client,
                            priority: .prefetch
                        )
                    }
                }
                while await group.next() != nil {
                    guard let job = iterator.next(), !Task.isCancelled else { continue }
                    group.addTask {
                        guard !Task.isCancelled else { return }
                        _ = try? await loader.image(
                            for: book,
                            segment: job,
                            cropPolicy: cropPolicy,
                            client: client,
                            priority: .prefetch
                        )
                    }
                }
            }
            guard !Task.isCancelled else { return }
            self?.preloadDidFinish()
        }
    }

    private func preloadDidFinish() {
        preloadTask = nil
        guard let index = preloadSchedulingState.finish() else { return }
        startPreload(aroundDisplayIndex: index)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view = touch.view
        while let current = view {
            if current is UIControl { return false }
            if let pageView = current as? ReaderPageImageView, pageView.liveTextOwnsTouch(touch) { return false }
            view = current.superview
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        // Once Live Text is on, press-and-hold selects text through the system
        // interaction instead of re-requesting Live Text.
        guard gestureRecognizer === liveTextLongPress else { return true }
        return !isLiveTextActive
    }

    @objc private func longPressed(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, !isLiveTextActive else { return }
        onLiveTextRequested?()
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        // Like Photos, the first tap away from a Live Text selection only
        // clears it; the next tap turns pages or toggles chrome as usual.
        if isLiveTextActive {
            let cleared = collectionView.visibleCells
                .compactMap { $0 as? ReaderPageCell }
                .map { $0.clearLiveTextSelection() }
            if cleared.contains(true) { return }
        }
        if gesture === advanceTap {
            nextUnit()
            return
        }
        let contentX = gesture.location(in: collectionView).x
        let action = ReaderTapNavigation.action(
            direction: preferences.mode.direction,
            edgeTapPageTurns: preferences.edgeTapPageTurns,
            x: ReaderTapNavigation.viewportX(contentX: contentX, boundsMinX: collectionView.bounds.minX),
            width: collectionView.bounds.width
        )
        switch action {
        case .previousPage: previousUnit()
        case .nextPage: nextUnit()
        case .toggleChrome: onToggleChrome?()
        }
    }

    @objc private func nextUnit() { moveUnit(by: preferences.mode == .pagedRightToLeft ? -1 : 1, next: true) }
    @objc private func previousUnit() { moveUnit(by: preferences.mode == .pagedRightToLeft ? 1 : -1, next: false) }

    private func moveUnit(by delta: Int, next: Bool) {
        let current = verticalEndIndex ?? collectionView.indexPathsForVisibleItems.sorted().first?.item ?? 0
        let proposed = current + delta
        guard units.indices.contains(proposed) else {
            requestAdjacentBook(next: next)
            return
        }
        navigationIsUserInitiated = true
        let destination = proposed
        collectionView.scrollToItem(at: IndexPath(item: destination, section: 0), at: preferences.mode == .verticalContinuous ? .top : .centeredHorizontally, animated: true)
    }

    private func requestAdjacentBookIfOverscrolling(_ scrollView: UIScrollView) {
        // Vertical reading waits for release (see scrollViewWillEndDragging).
        guard preferences.mode != .verticalContinuous,
              scrollView.isDragging, navigationIsUserInitiated, !isRestoringLayout else { return }
        let vertical = preferences.mode == .verticalContinuous
        let offset = vertical ? scrollView.contentOffset.y : scrollView.contentOffset.x
        let viewportLength = vertical ? scrollView.bounds.height : scrollView.bounds.width
        let contentLength = vertical ? scrollView.contentSize.height : scrollView.contentSize.width
        let leadingInset = vertical ? scrollView.adjustedContentInset.top : scrollView.adjustedContentInset.left
        let trailingInset = vertical ? scrollView.adjustedContentInset.bottom : scrollView.adjustedContentInset.right
        let minimumOffset = -leadingInset
        let maximumOffset = max(minimumOffset, contentLength - viewportLength + trailingInset)
        guard let next = ReaderBoundaryNavigation.requestedNext(
            mode: preferences.mode,
            offset: offset,
            minimumOffset: minimumOffset,
            maximumOffset: maximumOffset
        ) else { return }
        requestAdjacentBook(next: next)
    }

    /// Vertical reading shows how far a pull past the chapter edge has gone.
    /// A fling that merely bounces at the edge never draws the arrow; once a
    /// drag has drawn it, it recedes with the rubber band after release.
    private func boundaryPull(in scrollView: UIScrollView) -> ReaderBoundaryPull? {
        let minimumOffset = -scrollView.adjustedContentInset.top
        let maximumOffset = max(
            minimumOffset,
            scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom
        )
        return ReaderBoundaryPull.measure(
            offset: scrollView.contentOffset.y,
            minimumOffset: minimumOffset,
            maximumOffset: maximumOffset,
            threshold: ReaderBoundaryNavigation.overscrollThreshold
        )
    }

    private func reportBoundaryPull(_ scrollView: UIScrollView) {
        guard preferences.mode == .verticalContinuous, let onBoundaryPull else { return }
        var pull = boundaryPull(in: scrollView)
        if !scrollView.isDragging || !navigationIsUserInitiated, let current = pull {
            if let previous = reportedBoundaryPull, previous.next == current.next {
                pull = current.distance <= previous.distance ? current : previous
            } else {
                pull = nil
            }
        }
        guard pull != reportedBoundaryPull else { return }
        reportedBoundaryPull = pull
        onBoundaryPull(pull)
    }

    private func requestAdjacentBook(next: Bool) {
        guard let onBoundaryReached, boundaryRequestState.begin() else { return }
        boundaryTask = Task { [weak self] in
            let moved = await onBoundaryReached(next)
            guard !Task.isCancelled else { return }
            self?.boundaryTask = nil
            // A successful request replaces this controller. Keep its latch set
            // until deinit so the same rubber-band gesture cannot advance twice
            // while SwiftUI installs the incoming book.
            if !moved { self?.boundaryRequestState.finish() }
        }
    }
}

enum ReaderBoundaryNavigation {
    static let overscrollThreshold: CGFloat = 36

    static func requestedNext(
        mode: ReaderMode,
        offset: CGFloat,
        minimumOffset: CGFloat,
        maximumOffset: CGFloat,
        threshold: CGFloat = overscrollThreshold
    ) -> Bool? {
        if offset <= minimumOffset - threshold {
            return mode == .pagedRightToLeft
        }
        if offset >= maximumOffset + threshold {
            return mode != .pagedRightToLeft
        }
        return nil
    }
}

struct ReaderBoundaryRequestState {
    private(set) var isPending = false

    mutating func begin() -> Bool {
        guard !isPending else { return false }
        isPending = true
        return true
    }

    mutating func finish() {
        isPending = false
    }
}

struct ReaderPageReportingState {
    private var lastVisiblePage: Int?
    private var lastSettledPage: Int?

    mutating func changes(for page: Int, settled: Bool, userInitiated: Bool = false) -> (visible: Int?, settled: Int?) {
        let visibleChange = page == lastVisiblePage ? nil : page
        if visibleChange != nil {
            lastVisiblePage = page
            // A different visible page may have been saved while the app was
            // inactive. Report the actual resting page even if it returns.
            if userInitiated && !settled { lastSettledPage = nil }
        }

        let settledChange = settled && page != lastSettledPage ? page : nil
        if settledChange != nil { lastSettledPage = page }
        return (visibleChange, settledChange)
    }
}

enum ReaderTapAction: Equatable {
    case previousPage
    case nextPage
    case toggleChrome
}

enum ReaderTapNavigation {
    static func viewportX(contentX: CGFloat, boundsMinX: CGFloat) -> CGFloat {
        contentX - boundsMinX
    }

    static func action(
        direction: PagedDirection?, edgeTapPageTurns: Bool, x: CGFloat, width: CGFloat
    ) -> ReaderTapAction {
        guard let direction, edgeTapPageTurns, width > 0 else { return .toggleChrome }
        let edgeWidth = min(64, max(44, width * 0.15))
        if x <= edgeWidth {
            return direction == .rightToLeft ? .nextPage : .previousPage
        }
        if x >= width - edgeWidth {
            return direction == .rightToLeft ? .previousPage : .nextPage
        }
        return .toggleChrome
    }
}

/// The reader's own keyboard shortcuts, by USB HID usage.
@MainActor enum ReaderBuiltInKeys {
    struct Command: Equatable {
        let input: String
        let usage: Int
        let next: Bool
    }

    static let all: [Command] = [
        Command(input: UIKeyCommand.inputLeftArrow, usage: 0x50, next: false),
        Command(input: UIKeyCommand.inputRightArrow, usage: 0x4F, next: true),
        Command(input: " ", usage: 0x2C, next: true)
    ]

    static func commands(excluding boundUsages: Set<Int>) -> [Command] {
        all.filter { !boundUsages.contains($0.usage) }
    }
}

/// Which edited image-reader settings must lay the open reader out again.
enum ReaderLivePreferencePolicy {
    static func requiresRelayout(from old: ReaderPreferences, to new: ReaderPreferences) -> Bool {
        old.pageGap != new.pageGap
            || old.widePagePolicy != new.widePagePolicy
            || old.cropPolicy != new.cropPolicy
            || old.keepsCoverSingle != new.keepsCoverSingle
    }

    static func onlyGapChanged(from old: ReaderPreferences, to new: ReaderPreferences) -> Bool {
        var adjusted = old
        adjusted.pageGap = new.pageGap
        adjusted.edgeTapPageTurns = new.edgeTapPageTurns
        adjusted.doubleTapToAdvance = new.doubleTapToAdvance
        adjusted.brightness = new.brightness
        adjusted.showsStatusBar = new.showsStatusBar
        return old.pageGap != new.pageGap && adjusted == new
    }
}

enum ReaderCollectionOrder {
    static func displayUnits(_ units: [ReaderDisplayUnit], mode: ReaderMode) -> [ReaderDisplayUnit] {
        mode == .pagedRightToLeft ? Array(units.reversed()) : units
    }
}

enum ReaderInitialPosition {
    static func displayIndex(for page: Int, in units: [ReaderDisplayUnit]) -> Int? {
        units.firstIndex { unit in
            unit.segments.contains { $0.pageIndex == page }
        }
    }
}

enum ReaderVisiblePageReference {
    static func point(bounds: CGRect, contentOffset: CGPoint, mode: ReaderMode) -> CGPoint {
        let x = contentOffset.x + bounds.width / 2
        guard mode == .verticalContinuous else {
            return CGPoint(x: x, y: contentOffset.y + bounds.height / 2)
        }

        // Treat a page as current when it reaches a reading line near the top
        // of the viewport. Center-based sampling can skip several short pages
        // and makes a freshly restored checkpoint appear to jump forward.
        let readingLine = min(120, max(1, bounds.height * 0.15))
        return CGPoint(x: x, y: contentOffset.y + readingLine)
    }
}

/// Each new page enters the full decode window once. Large color pages can
/// exceed the cache budget before the window drains. Recheck nearby pages
/// for eviction, without decoding the entire overlapping window again.
struct ReaderPreloadWindow {
    private var previous: Set<Int> = []

    mutating func advance(to current: Int, indexes: [Int]) -> [Int] {
        defer { previous = Set(indexes) }
        let nearby = indexes.filter { abs($0 - current) <= 3 }
        let entering = indexes.filter { abs($0 - current) > 3 && !previous.contains($0) }
        return nearby + entering
    }
}

enum ReaderPreloadPlanner {
    /// Keeps a wider display-ready window for vertical flings while paged modes
    /// retain the smaller window they need for one-page-at-a-time navigation.
    /// Display units are reversed for RTL, so its forward direction is negative.
    static func displayIndexes(
        around current: Int,
        unitCount: Int,
        mode: ReaderMode,
        aheadCount: Int? = nil,
        behindCount: Int? = nil
    ) -> [Int] {
        guard unitCount > 0, (0..<unitCount).contains(current) else { return [] }
        let aheadCount = aheadCount ?? (mode == .verticalContinuous ? 10 : 6)
        let behindCount = behindCount ?? (mode == .verticalContinuous ? 3 : 2)
        let forward = mode == .pagedRightToLeft ? -1 : 1
        var result: [Int] = []
        if aheadCount > 0 {
            for distance in 1...aheadCount {
                let index = current + distance * forward
                if (0..<unitCount).contains(index) { result.append(index) }
            }
        }
        if behindCount > 0 {
            for distance in 1...behindCount {
                let index = current - distance * forward
                if (0..<unitCount).contains(index) { result.append(index) }
            }
        }
        return result
    }
}

struct ReaderPreloadSchedulingState {
    private var activeIndex: Int?
    private var pendingIndex: Int?

    /// Starts immediately only when the bounded scheduler is idle. While it is
    /// active, retain just the newest reading position for the next window.
    mutating func request(_ index: Int) -> Int? {
        guard activeIndex == nil else {
            pendingIndex = index
            return nil
        }
        activeIndex = index
        return index
    }

    mutating func finish() -> Int? {
        activeIndex = nil
        guard let pendingIndex else { return nil }
        self.pendingIndex = nil
        activeIndex = pendingIndex
        return pendingIndex
    }
}

@MainActor
private final class ReaderPageCell: UICollectionViewCell, UIScrollViewDelegate {
    static let reuseIdentifier = "ReaderPageCell"
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private var pageViews: [ReaderPageImageView] = []
    let zoomTap = UITapGestureRecognizer()
    private var loadTasks: [Task<Void, Never>] = []
    fileprivate var configurationID = UUID()

    override init(frame: CGRect) {
        super.init(frame: frame)
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 4
        scrollView.delegate = self
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        stack.axis = .horizontal
        stack.distribution = .fillEqually
        stack.spacing = 0
        contentView.addSubview(scrollView)
        scrollView.addSubview(stack)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor), scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: contentView.topAnchor), scrollView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor), stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor), stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor), stack.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor)
        ])
        zoomTap.addTarget(self, action: #selector(doubleTapped(_:)))
        zoomTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(zoomTap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTasks.forEach { $0.cancel() }
        loadTasks.removeAll()
        configurationID = UUID()
        pageViews.forEach { $0.reset() }
        scrollView.zoomScale = 1
    }

    func configure(
        unit: ReaderDisplayUnit,
        book: Book,
        client: ServerClient?,
        loader: PageLoader,
        preferences: ReaderPreferences,
        liveTextActive: Bool
    ) {
        loadTasks.forEach { $0.cancel() }
        loadTasks.removeAll()
        let configurationID = UUID()
        self.configurationID = configurationID
        // Reuse the image views and their constraints across pages. Only
        // change the stack when switching between single pages and spreads.
        while pageViews.count > unit.segments.count {
            pageViews.removeLast().removeFromSuperview()
        }
        while pageViews.count < unit.segments.count {
            let view = ReaderPageImageView()
            stack.addArrangedSubview(view)
            pageViews.append(view)
        }
        stack.spacing = unit.segments.count > 1 ? preferences.pageGap : 0
        pageViews.forEach { $0.setLiveTextActive(liveTextActive) }
        loadTasks = zip(unit.segments, pageViews).compactMap { segment, pageView in
            if let image = loader.preparedImage(for: book, segment: segment, cropPolicy: preferences.cropPolicy) {
                pageView.show(image: image)
                return nil
            }
            let progressRelay = ReaderPageProgressRelay(cell: self, pageView: pageView, configurationID: configurationID)
            return Task { [weak self, weak pageView] in
                do {
                    let image = try await loader.image(
                        for: book,
                        segment: segment,
                        cropPolicy: preferences.cropPolicy,
                        client: client,
                        priority: .visible,
                        progress: { fraction in progressRelay.update(fraction) }
                    )
                    guard !Task.isCancelled, self?.configurationID == configurationID else { return }
                    if let image { pageView?.show(image: image) }
                    else { pageView?.showFailure() }
                } catch is CancellationError {
                    return
                } catch {
                    guard self?.configurationID == configurationID else { return }
                    pageView?.showFailure()
                }
            }
        }
    }

    func clearLiveTextSelection() -> Bool {
        pageViews.map { $0.clearLiveTextSelection() }
            .contains(true)
    }

    func setLiveTextActive(_ active: Bool) {
        pageViews.forEach { $0.setLiveTextActive(active) }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { stack }

    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        if scrollView.zoomScale > 1 { scrollView.setZoomScale(1, animated: true); return }
        let point = gesture.location(in: stack)
        let size = CGSize(width: scrollView.bounds.width / 2.5, height: scrollView.bounds.height / 2.5)
        scrollView.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }
}

private final class ReaderPageProgressRelay: @unchecked Sendable {
    private weak var cell: ReaderPageCell?
    private weak var pageView: ReaderPageImageView?
    private let configurationID: UUID

    @MainActor
    init(cell: ReaderPageCell, pageView: ReaderPageImageView, configurationID: UUID) {
        self.cell = cell
        self.pageView = pageView
        self.configurationID = configurationID
    }

    nonisolated func update(_ fraction: Double?) {
        Task { @MainActor [self] in
            guard cell?.configurationID == configurationID else { return }
            pageView?.showProgress(fraction)
        }
    }
}

struct ReaderPagePresentationGate {
    private(set) var isFinished = false

    var acceptsProgress: Bool { !isFinished }

    mutating func finish() {
        isFinished = true
    }
}

@MainActor
private final class ReaderPageImageView: UIView {
    private let imageView = UIImageView()
    private let progressView = UIProgressView(progressViewStyle: .default)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let label = UILabel()
    private var presentationGate = ReaderPagePresentationGate()
    private var liveTextInteraction: ImageAnalysisInteraction?
    private var liveTextTask: Task<Void, Never>?
    private var isLiveTextActive = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        imageView.contentMode = .scaleAspectFit
        imageView.backgroundColor = .black
        label.text = "Loading page…"
        label.textColor = .white
        label.font = .preferredFont(forTextStyle: .caption1)
        label.textAlignment = .center
        progressView.progressTintColor = .white
        progressView.trackTintColor = UIColor.white.withAlphaComponent(0.25)
        [imageView, progressView, spinner, label].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
            progressView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 44),
            progressView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -44),
            progressView.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.topAnchor.constraint(equalTo: progressView.bottomAnchor, constant: 10),
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            spinner.bottomAnchor.constraint(equalTo: progressView.topAnchor, constant: -12),
            spinner.centerXAnchor.constraint(equalTo: centerXAnchor)
        ])
        isAccessibilityElement = true
        accessibilityLabel = "Loading page"
        showProgress(0)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func reset() {
        setLiveTextActive(false)
        imageView.image = nil
        presentationGate = ReaderPagePresentationGate()
        label.isHidden = false
        isAccessibilityElement = true
        accessibilityLabel = "Loading page"
        showProgress(0)
    }

    func showProgress(_ fraction: Double?) {
        // URLSession progress callbacks are relayed through independent main
        // actor tasks and may arrive after decoding has completed. Once an
        // image or failure is displayed, stale progress must never replace it
        // with an indefinite loading placeholder.
        guard presentationGate.acceptsProgress else { return }
        imageView.image = nil
        progressView.isHidden = fraction == nil
        if let fraction {
            spinner.stopAnimating()
            progressView.setProgress(Float(fraction), animated: fraction > 0 && fraction < 1)
            let percentage = Int((fraction * 100).rounded())
            label.text = "Loading page… \(percentage)%"
            accessibilityValue = "\(percentage) percent"
        } else {
            spinner.startAnimating()
            label.text = "Loading page…"
            accessibilityValue = nil
        }
    }

    func show(image: UIImage) {
        presentationGate.finish()
        imageView.image = image
        progressView.isHidden = true
        spinner.stopAnimating()
        label.isHidden = true
        isAccessibilityElement = false
        if isLiveTextActive { analyzeLiveText() }
    }

    func setLiveTextActive(_ active: Bool) {
        guard active != isLiveTextActive else { return }
        isLiveTextActive = active
        if active {
            analyzeLiveText()
        } else {
            removeLiveText()
        }
    }

    func clearLiveTextSelection() -> Bool {
        guard let interaction = liveTextInteraction, interaction.hasActiveTextSelection else { return false }
        interaction.resetTextSelection()
        return true
    }

    func liveTextOwnsTouch(_ touch: UITouch) -> Bool {
        guard let interaction = liveTextInteraction else { return false }
        return ReaderLiveTextTouchPolicy.interactionOwnsTouch(
            isActive: isLiveTextActive,
            hasActiveSelection: interaction.hasActiveTextSelection,
            hitsInteractiveItem: interaction.hasInteractiveItem(at: touch.location(in: imageView))
        )
    }

    private func analyzeLiveText() {
        guard ReaderLiveText.isSupported, let image = imageView.image else { return }
        let interaction: ImageAnalysisInteraction
        if let existing = liveTextInteraction {
            interaction = existing
        } else {
            interaction = ImageAnalysisInteraction()
            // The reader's own Live Text control owns this mode; VisionKit's
            // per-image Live Text and Copy All buttons would sit over artwork.
            interaction.isSupplementaryInterfaceHidden = true
            imageView.addInteraction(interaction)
            imageView.isUserInteractionEnabled = true
            liveTextInteraction = interaction
        }
        liveTextTask?.cancel()
        liveTextTask = Task { [weak self] in
            let analysis = try? await ReaderLiveText.analyze(image, using: ReaderLiveText.analyzer)
            guard let self, let analysis, !Task.isCancelled,
                  self.isLiveTextActive, self.imageView.image === image else { return }
            interaction.analysis = analysis
            interaction.preferredInteractionTypes = ReaderLiveText.interactionTypes
            interaction.selectableItemsHighlighted = true
        }
    }

    private func removeLiveText() {
        liveTextTask?.cancel()
        liveTextTask = nil
        if let interaction = liveTextInteraction {
            interaction.preferredInteractionTypes = []
            interaction.analysis = nil
            imageView.removeInteraction(interaction)
            liveTextInteraction = nil
        }
        imageView.isUserInteractionEnabled = false
    }

    func showFailure() {
        presentationGate.finish()
        progressView.isHidden = true
        spinner.stopAnimating()
        label.isHidden = false
        label.text = "Page couldn't be loaded"
        accessibilityLabel = "Page couldn't be loaded"
        accessibilityValue = nil
    }
}
