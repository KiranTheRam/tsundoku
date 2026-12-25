import Foundation
import Testing
import UIKit
@testable import Tsundoku

struct ReaderPageNavigatorTests {
    @Test("Grid and scrub jumps stay inside the book")
    func pageJumpsAreClamped() {
        #expect(ReaderPageThumbnailMetrics.clampedPage(-3, pageCount: 10) == 0)
        #expect(ReaderPageThumbnailMetrics.clampedPage(4, pageCount: 10) == 4)
        #expect(ReaderPageThumbnailMetrics.clampedPage(12, pageCount: 10) == 9)
        #expect(ReaderPageThumbnailMetrics.clampedPage(0, pageCount: 0) == nil)
    }

    @Test("iPad grids use larger thumbnails than iPhone grids")
    func gridCellWidthFollowsSizeClass() {
        #expect(ReaderPageThumbnailMetrics.minimumCellWidth(isRegularWidth: true)
            > ReaderPageThumbnailMetrics.minimumCellWidth(isRegularWidth: false))
    }

    @Test("Reader slider can regrab immediately from the last committed page")
    func sliderRegrabsAtCommittedPage() throws {
        let range = 0.0...10.0
        let width: CGFloat = 128
        let firstDrag = try #require(ReaderPageSliderDrag(startX: 14, value: 0, range: range, width: width))
        let page = try #require(firstDrag.target(at: 44, range: range, width: width))
        let nextDrag = try #require(ReaderPageSliderDrag(startX: 48, value: page, range: range, width: width))
        #expect(nextDrag.target(at: 68, range: range, width: width) == 5)
    }

    @Test("A slider drag returning to its starting page has no jump target")
    func sliderDragBackToStartIsNoOp() throws {
        let range = 0.0...10.0
        let width: CGFloat = 128
        let drag = try #require(ReaderPageSliderDrag(startX: 36, value: 2, range: range, width: width))
        #expect(drag.target(at: 66, range: range, width: width) == 5)
        #expect(drag.target(at: 36, range: range, width: width) == nil)
        #expect(ReaderPageSliderDrag(startX: 57, value: 2, range: range, width: width) == nil)
    }

    @Test("Live Text claims touches only while it is on and over text or a selection")
    func liveTextTouchOwnership() {
        #expect(!ReaderLiveTextTouchPolicy.interactionOwnsTouch(isActive: false, hasActiveSelection: true, hitsInteractiveItem: true))
        #expect(!ReaderLiveTextTouchPolicy.interactionOwnsTouch(isActive: true, hasActiveSelection: false, hitsInteractiveItem: false))
        #expect(ReaderLiveTextTouchPolicy.interactionOwnsTouch(isActive: true, hasActiveSelection: false, hitsInteractiveItem: true))
        #expect(ReaderLiveTextTouchPolicy.interactionOwnsTouch(isActive: true, hasActiveSelection: true, hitsInteractiveItem: false))
    }

    @Test("Downloaded pages become thumbnails locally without a server")
    func downloadedPagesAreDownsampledLocally() async throws {
        let book = makeBook(serverID: ServerID())
        let key = PageKey(book: book.key, index: 0)
        defer { try? FileManager.default.removeItem(at: DownloadPaths.book(book.key)) }
        let page = UIGraphicsImageRenderer(size: CGSize(width: 1_200, height: 1_800)).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1_200, height: 1_800))
        }
        try page.write(to: DownloadPaths.page(key))
        try DownloadPaths.saveImageRevision(book.contentRevision, for: book.key)

        let thumbnail = try #require(await PageLoader().thumbnail(for: book, zeroBasedPage: 0, client: nil))

        #expect(max(thumbnail.size.width, thumbnail.size.height) * thumbnail.scale
            <= CGFloat(PageThumbnailPolicy.maxPixelSize))
    }

    @MainActor
    @Test("A vertical jump aligns a page that is only partly visible")
    func verticalJumpAlignsPartlyVisiblePage() {
        let book = makeBook(serverID: ServerID())
        let pages = (1...3).map { number in
            BookPage(number: number, fileName: "\(number).jpg", mediaType: "image/jpeg",
                     width: 700, height: 1_000, sizeBytes: nil)
        }
        let preferences = ReaderPreferences(mode: .verticalContinuous)
        let controller = ReaderCollectionController(
            units: ReaderPagePlanner.units(pages: pages, preferences: preferences, landscape: false),
            pages: pages, book: book, client: nil, loader: PageLoader(),
            preferences: preferences, initialPage: 0, initialNavigationRequestID: 0
        )
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 400, height: 600)
        controller.view.layoutIfNeeded()
        controller.collectionView.contentOffset.y = 250
        controller.collectionView.layoutIfNeeded()

        #expect(controller.collectionView.indexPathsForVisibleItems.contains(IndexPath(item: 1, section: 0)))
        controller.navigate(toPage: 1, animated: false)
        #expect(controller.collectionView.contentOffset.y > 500)
    }

    @MainActor
    @Test("Vertical grid jumps center their target on iPhone and iPad")
    func verticalGridJumpCentersPage() throws {
        let book = makeBook(serverID: ServerID())
        let pages = (1...5).map { number in
            BookPage(number: number, fileName: "\(number).jpg", mediaType: "image/jpeg",
                     width: 1_000, height: 1_000, sizeBytes: nil)
        }
        let preferences = ReaderPreferences(mode: .verticalContinuous)
        for size in [CGSize(width: 400, height: 600), CGSize(width: 1_024, height: 1_366)] {
            let controller = ReaderCollectionController(
                units: ReaderPagePlanner.units(pages: pages, preferences: preferences, landscape: false),
                pages: pages, book: book, client: nil, loader: PageLoader(),
                preferences: preferences, initialPage: 0, initialNavigationRequestID: 0
            )
            controller.loadViewIfNeeded()
            controller.view.frame = CGRect(origin: .zero, size: size)
            controller.view.layoutIfNeeded()

            // Page two already crosses the reading line, but a grid selection
            // must still move its center to the middle of the screen.
            controller.collectionView.contentOffset.y = size.width + 40
            controller.collectionView.layoutIfNeeded()
            controller.navigate(toPage: 1, animated: false, centerInVerticalMode: true)
            controller.collectionView.layoutIfNeeded()

            let attributes = try #require(controller.collectionView.layoutAttributesForItem(
                at: IndexPath(item: 1, section: 0)
            ))
            let pageCenterOnScreen = attributes.center.y - controller.collectionView.contentOffset.y
            #expect(abs(pageCenterOnScreen - controller.collectionView.bounds.height / 2) < 2)

            // The same alignment applies when the next page only peeks in.
            controller.collectionView.contentOffset.y = 100
            controller.collectionView.layoutIfNeeded()
            controller.navigate(toPage: 1, animated: false, centerInVerticalMode: true)
            controller.collectionView.layoutIfNeeded()
            let partlyVisibleJumpCenter = attributes.center.y - controller.collectionView.contentOffset.y
            #expect(abs(partlyVisibleJumpCenter - controller.collectionView.bounds.height / 2) < 2)
        }
    }

    @MainActor
    @Test("A short final image counts at the vertical bottom and during a pull to the next book")
    func verticalShortLastPage() throws {
        let book = makeBook(serverID: ServerID())
        let pages = (1...3).map { number in
            BookPage(number: number, fileName: "page.jpg", mediaType: "image/jpeg",
                     width: 1_920, height: number == 3 ? 1_200 : 2_951, sizeBytes: nil)
        }
        let preferences = ReaderPreferences(mode: .verticalContinuous)
        for size in [CGSize(width: 756, height: 1_158), CGSize(width: 402, height: 874)] {
            let controller = ReaderCollectionController(
                units: ReaderPagePlanner.units(pages: pages, preferences: preferences, landscape: false),
                pages: pages, book: book, client: nil, loader: PageLoader(),
                preferences: preferences, initialPage: 0, initialNavigationRequestID: 0
            )
            var reading = [Int](), settled = [Int]()
            controller.onReadingPageChanged = { reading.append($0) }
            controller.onPageSettled = { settled.append($0) }
            controller.loadViewIfNeeded()
            controller.view.frame = CGRect(origin: .zero, size: size)
            controller.view.layoutIfNeeded()
            let view = try #require(controller.collectionView)
            let bottom = view.contentSize.height - view.bounds.height
            // A layout callback at the bottom must not finish the book.
            view.contentOffset.y = bottom
            controller.scrollViewDidEndScrollingAnimation(view)
            #expect(reading.isEmpty && settled.isEmpty)

            controller.scrollViewWillBeginDragging(view)
            view.contentOffset.y = bottom - 20
            controller.scrollViewDidEndDragging(view, willDecelerate: false)
            #expect(settled == [1])

            controller.scrollViewWillBeginDragging(view)
            view.contentOffset.y = bottom + ReaderBoundaryNavigation.overscrollThreshold
            controller.scrollViewDidScroll(view)
            // The outgoing checkpoint can be flushed before deceleration.
            #expect(reading.last == 2)
            #expect(settled == [1])
            view.contentOffset.y = bottom
            controller.scrollViewDidEndDecelerating(view)
            #expect(settled == [1, 2])
            let checkpoint = ReaderBookTransitionPolicy.outgoingCheckpoint(
                book: book, currentPage: try #require(settled.last), pageCount: pages.count
            )
            #expect(checkpoint.completed)

            // Scrolling away must still allow an intentional regression.
            controller.scrollViewWillBeginDragging(view)
            view.contentOffset.y = bottom - 80
            controller.scrollViewDidEndDragging(view, willDecelerate: false)
            #expect(settled == [1, 2, 1])

            // A normal stop also works without pulling beyond the edge.
            controller.scrollViewWillBeginDragging(view)
            view.contentOffset.y = bottom
            controller.scrollViewDidEndDragging(view, willDecelerate: false)
            #expect(settled == [1, 2, 1, 2])
            controller.navigate(toPage: 1, animated: false)
            controller.scrollViewDidEndScrollingAnimation(view)
            #expect(settled.last == 1)
        }
    }

    @MainActor
    @Test("Folding retains the image page and vertical reading-line fraction without checkpoints")
    func foldingPreservesPositionWithoutProgress() throws {
        let sizes = [CGSize(width: 390, height: 844), CGSize(width: 740, height: 650),
                     CGSize(width: 600, height: 820), CGSize(width: 390, height: 844)]
        for mode in ReaderMode.allCases {
            let book = makeBook(serverID: ServerID())
            let pages = (1...12).map {
                BookPage(number: $0, fileName: "page.jpg", mediaType: "image/jpeg",
                         width: 700, height: 1_000, sizeBytes: nil)
            }
            let preferences = ReaderPreferences(mode: mode, spreadMode: .automatic)
            let controller = ReaderCollectionController(
                units: ReaderPagePlanner.units(pages: pages, preferences: preferences, landscape: false),
                pages: pages, book: book, client: nil, loader: PageLoader(),
                preferences: preferences, initialPage: 6, initialNavigationRequestID: 0
            )
            var visible = [Int](), settled = [Int](), boundaries = 0
            controller.onPageChanged = { visible.append($0) }
            controller.onPageSettled = { settled.append($0) }
            controller.onBoundaryReached = { _ in boundaries += 1; return false }
            controller.loadViewIfNeeded()
            controller.view.frame = CGRect(origin: .zero, size: sizes[0])
            controller.view.layoutIfNeeded()
            var expectedFraction: CGFloat = 0
            if mode == .verticalContinuous {
                controller.collectionView.contentOffset.y += 137
                controller.scrollViewDidScroll(controller.collectionView)
                let frame = try #require(controller.collectionView.layoutAttributesForItem(at: IndexPath(item: 6, section: 0))?.frame)
                let line = min(120, sizes[0].height * 0.15)
                expectedFraction = (controller.collectionView.contentOffset.y + line - frame.minY) / frame.height
            }
            for size in sizes.dropFirst() {
                controller.view.frame = CGRect(origin: .zero, size: size)
                controller.view.setNeedsLayout()
                controller.view.layoutIfNeeded()
                // UIKit may finish a pre-fold scrolling animation after layout.
                controller.scrollViewDidEndScrollingAnimation(controller.collectionView)
                #expect(visible.last == 6)
                if mode == .verticalContinuous {
                    let frame = try #require(controller.collectionView.layoutAttributesForItem(at: IndexPath(item: 6, section: 0))?.frame)
                    let line = min(120, size.height * 0.15)
                    let fraction = (controller.collectionView.contentOffset.y + line - frame.minY) / frame.height
                    #expect(abs(fraction - expectedFraction) < 0.002)
                }
            }
            #expect(settled.isEmpty)
            #expect(boundaries == 0)
            // Real navigation must still report progress after the last fold.
            controller.navigate(toPage: 8, animated: false)
            controller.scrollViewDidEndScrollingAnimation(controller.collectionView)
            #expect(settled.last == 8)
        }
    }

    @MainActor
    @Test("A deliberate spread turn checkpoints both displayed pages in either direction")
    func spreadTurnReportsLastReadingPage() {
        for mode in [ReaderMode.pagedLeftToRight, .pagedRightToLeft] {
            let pages = (1...6).map {
                BookPage(number: $0, fileName: "page.jpg", mediaType: "image/jpeg",
                         width: 700, height: 1000, sizeBytes: nil)
            }
            let preferences = ReaderPreferences(mode: mode, keepsCoverSingle: false)
            let controller = ReaderCollectionController(
                units: ReaderPagePlanner.units(pages: pages, preferences: preferences, landscape: true),
                pages: pages, book: makeBook(serverID: ServerID()), client: nil, loader: PageLoader(),
                preferences: preferences, initialPage: 0, initialNavigationRequestID: 0
            )
            var settled: [Int] = []
            controller.onPageSettled = { settled.append($0) }
            controller.loadViewIfNeeded()
            controller.view.frame = CGRect(x: 0, y: 0, width: 1366, height: 1024)
            controller.view.layoutIfNeeded()
            #expect(settled.isEmpty)
            controller.navigate(toPage: 4, animated: false)
            controller.scrollViewDidEndScrollingAnimation(controller.collectionView)
            #expect(settled == [5])
        }
    }

    private func makeBook(serverID: ServerID) -> Book {
        Book(
            key: BookKey(serverID: serverID, remoteID: "book-1"),
            seriesKey: SeriesKey(serverID: serverID, remoteID: "series-1"),
            title: "Volume 1",
            number: "1",
            numberSort: 1,
            sizeBytes: 0,
            fileHash: "thumbnail-test-\(UUID().uuidString)",
            mediaType: "application/zip",
            pageCount: 1,
            readPage: nil,
            completed: false,
            readProgressModifiedAt: nil,
            lastModified: nil,
            contentKind: .images,
            remoteContext: RemoteBookContext(seriesID: "series-1", chapterID: "book-1")
        )
    }
}
