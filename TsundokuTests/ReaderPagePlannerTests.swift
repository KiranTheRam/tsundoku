import CoreGraphics
import XCTest
@testable import Tsundoku

final class ReaderPagePlannerTests: XCTestCase {
    private let pages = [
        BookPage(number: 1, fileName: "cover.jpg", mediaType: "image/jpeg", width: 1000, height: 1500, sizeBytes: nil),
        BookPage(number: 2, fileName: "spread.jpg", mediaType: "image/jpeg", width: 2000, height: 1000, sizeBytes: nil),
        BookPage(number: 3, fileName: "page.jpg", mediaType: "image/jpeg", width: 1000, height: 1500, sizeBytes: nil)
    ]

    func testRTLWidePageSplitOrder() {
        var preferences = ReaderPreferences()
        preferences.mode = .pagedRightToLeft
        preferences.spreadMode = .single
        preferences.widePagePolicy = .split
        let units = ReaderPagePlanner.units(pages: pages, preferences: preferences, landscape: false)
        XCTAssertEqual(units.count, 4)
        XCTAssertEqual(units[1].segments[0].normalizedCrop.minX, 0.5)
        XCTAssertEqual(units[2].segments[0].normalizedCrop.minX, 0)
    }

    func testCoverStaysSingleInSpreadMode() {
        var preferences = ReaderPreferences()
        preferences.widePagePolicy = .fit
        preferences.spreadMode = .double
        let units = ReaderPagePlanner.units(pages: pages, preferences: preferences, landscape: true)
        XCTAssertEqual(units.first?.segments.count, 1)
        XCTAssertEqual(units.dropFirst().first?.segments.count, 1)
        XCTAssertEqual(units.dropFirst().first?.firstPage, 1)
    }

    func testLandscapeSpreadsPairConsecutivePagesInReadingDirection() {
        let portraitPages = (1...6).map {
            BookPage(number: $0, fileName: "page.jpg", mediaType: "image/jpeg", width: 700, height: 1000, sizeBytes: nil)
        }
        for mode in [ReaderMode.pagedLeftToRight, .pagedRightToLeft] {
            let preferences = ReaderPreferences(mode: mode)
            let units = ReaderPagePlanner.units(pages: portraitPages, preferences: preferences, landscape: true)
            XCTAssertEqual(units.map { $0.segments.count }, [1, 2, 2, 1])
            XCTAssertEqual(units[1].segments.map(\.pageIndex), mode == .pagedRightToLeft ? [2, 1] : [1, 2])
            XCTAssertEqual(units[1].pageRange, 1...2)
            XCTAssertEqual(units[1].lastReadingPage, 2)
            XCTAssertEqual(units[2].lastReadingPage, 4)
            XCTAssertEqual(Set(units.flatMap { $0.segments.map(\.pageIndex) }), Set(0..<6))
            XCTAssertEqual(ReaderPagePlanner.units(pages: portraitPages, preferences: preferences, landscape: false).count, 6)
        }
    }

    func testWideScansFillSpreadsAndNeverPairWithPortraitPages() {
        for mode in [ReaderMode.pagedLeftToRight, .pagedRightToLeft] {
            let preferences = ReaderPreferences(mode: mode, keepsCoverSingle: false)
            let units = ReaderPagePlanner.units(pages: pages, preferences: preferences, landscape: true)
            XCTAssertEqual(units.map { $0.segments.map(\.pageIndex) }, [[0], [1], [2]])
        }
    }

    func testExplicitSingleAndVerticalModesNeverPairPages() {
        for preferences in [ReaderPreferences(spreadMode: .single), ReaderPreferences(mode: .verticalContinuous, spreadMode: .double)] {
            XCTAssertTrue(ReaderPagePlanner.units(pages: pages, preferences: preferences, landscape: true).allSatisfy { $0.segments.count == 1 })
        }
    }

    func testReaderChromeDoesNotCreateSliderWithoutMultiplePages() {
        XCTAssertNil(ReaderChromeMetrics.pageSliderRange(pageCount: 0))
        XCTAssertNil(ReaderChromeMetrics.pageSliderRange(pageCount: 1))
        XCTAssertEqual(ReaderChromeMetrics.pageSliderRange(pageCount: 2), 0...1)
        XCTAssertEqual(ReaderChromeMetrics.pageSliderRange(pageCount: 500), 0...499)
    }

    func testReaderBottomChromeUsesCompactPaddingWithoutShrinkingControls() {
        XCTAssertEqual(ReaderChromeMetrics.bottomPanelSpacing, 6)
        XCTAssertEqual(ReaderChromeMetrics.bottomPanelHorizontalPadding, 12)
        XCTAssertEqual(ReaderChromeMetrics.bottomPanelVerticalPadding, 8)
        XCTAssertEqual(ReaderChromeMetrics.bottomPanelOuterPadding, 6)
    }

    func testReaderBottomChromeSitsJustBelowTheSystemTabBar() {
        // iPhone portrait: 34-point home indicator area. The tab bar sits 21
        // points up and the home indicator's top edge 13.
        XCTAssertEqual(ReaderChromeMetrics.bottomPanelScreenInset(safeAreaBottom: 34), 17)
        // iPad mini: 20-point area, tab bar about 15.5 points up.
        XCTAssertEqual(ReaderChromeMetrics.bottomPanelScreenInset(safeAreaBottom: 20), 13)
        // iPhone landscape: 21-point area.
        XCTAssertEqual(ReaderChromeMetrics.bottomPanelScreenInset(safeAreaBottom: 21), 13)
        // Without a home indicator the panel keeps its outer padding.
        XCTAssertEqual(ReaderChromeMetrics.bottomPanelScreenInset(safeAreaBottom: 0), 6)
    }

    func testReaderPanelsSitAsFarFromTheSidesAsTheBottomPanelFromTheBottom() {
        // Equal gaps keep the bottom panel's concentric lower corners an even
        // distance from the screen's corners.
        XCTAssertEqual(ReaderChromeMetrics.panelSideInset(safeAreaBottom: 34), 17)
        // iPad mini, iPhone landscape and devices without a home indicator
        // keep at least 16 points.
        XCTAssertEqual(ReaderChromeMetrics.panelSideInset(safeAreaBottom: 20), 16)
        XCTAssertEqual(ReaderChromeMetrics.panelSideInset(safeAreaBottom: 21), 16)
        XCTAssertEqual(ReaderChromeMetrics.panelSideInset(safeAreaBottom: 0), 16)
    }

    func testReaderTopBarWrapsOnlyTheDynamicIsland() {
        // Dynamic Island iPhones in portrait: 59 (iPhone 14 Pro to 16), 62
        // (iPhone 16 Pro and 17), 68.
        for top: CGFloat in [59, 62, 68] {
            XCTAssertTrue(ReaderChromeMetrics.topBarWrapsDynamicIsland(topSafeArea: top, isRegularWidth: false))
        }
        // Notched iPhones, landscape and iPad keep the row below the safe area.
        for top: CGFloat in [0, 20, 44, 47, 48, 50] {
            XCTAssertFalse(ReaderChromeMetrics.topBarWrapsDynamicIsland(topSafeArea: top, isRegularWidth: false))
        }
        XCTAssertFalse(ReaderChromeMetrics.topBarWrapsDynamicIsland(topSafeArea: 62, isRegularWidth: true))
    }

    func testReaderIslandBarWrapsTheIslandWithItsRowBelowIt() {
        // The bar starts a few points from the top, above the island.
        XCTAssertEqual(ReaderChromeMetrics.islandBarScreenInset(topSafeArea: 59), 6)
        XCTAssertEqual(ReaderChromeMetrics.islandBarScreenInset(topSafeArea: 62), 7)
        XCTAssertEqual(ReaderChromeMetrics.islandBarScreenInset(topSafeArea: 68), 10)
        // The panel never touches the screen's top edge.
        XCTAssertEqual(ReaderChromeMetrics.islandBarScreenInset(topSafeArea: 40), 4)
        // The row of controls starts below the island (which ends about 13
        // points above the bottom of the safe area) and above where the bar
        // used to start (8 points below the safe area).
        for top: CGFloat in [59, 62, 68] {
            let rowTop = ReaderChromeMetrics.islandBarRowTop(topSafeArea: top)
            XCTAssertGreaterThan(rowTop, top - 13)
            XCTAssertLessThan(rowTop, top + 8)
            XCTAssertGreaterThan(rowTop, ReaderChromeMetrics.islandBarScreenInset(topSafeArea: top) + 4)
        }
    }

    func testReaderSliderHandleIsSmallerThanTheSystemHandle() {
        // iOS 26's slider handle is about 37 × 24 points.
        XCTAssertEqual(ReaderPageSliderGeometry.thumbSize, CGSize(width: 28, height: 18))
        // While dragged it grows into a glass lens, like the system handle.
        XCTAssertEqual(ReaderPageSliderGeometry.grabbedThumbSize, CGSize(width: 44, height: 28))
        // The row keeps the system slider's height so the panel does not grow.
        XCTAssertEqual(ReaderPageSliderGeometry.height, 31)
    }

    func testReaderSliderHandleTravelsTheTrackAndMapsBackToWholeValues() {
        let range = 0.0...46.0
        let width: CGFloat = 328
        // The handle's edges meet the track's ends.
        XCTAssertEqual(ReaderPageSliderGeometry.thumbCenter(value: 0, range: range, width: width), 14)
        XCTAssertEqual(ReaderPageSliderGeometry.thumbCenter(value: 46, range: range, width: width), 314)
        XCTAssertEqual(ReaderPageSliderGeometry.thumbCenter(value: 23, range: range, width: width), 164)
        for page in stride(from: 0.0, through: 46, by: 1) {
            let center = ReaderPageSliderGeometry.thumbCenter(value: page, range: range, width: width)
            XCTAssertEqual(ReaderPageSliderGeometry.value(thumbCenter: center, range: range, width: width), page)
        }
        // Dragging past either end clamps, and values snap to whole pages.
        XCTAssertEqual(ReaderPageSliderGeometry.value(thumbCenter: -40, range: range, width: width), 0)
        XCTAssertEqual(ReaderPageSliderGeometry.value(thumbCenter: 900, range: range, width: width), 46)
        XCTAssertEqual(ReaderPageSliderGeometry.value(thumbCenter: 166, range: range, width: width), 23)
        XCTAssertEqual(ReaderPageSliderGeometry.value(thumbCenter: 168, range: range, width: width), 24)
        XCTAssertEqual(ReaderPageSliderGeometry.value(thumbCenter: 14, range: 1.0...1.0, width: width), 1)
    }

    func testReaderSliderOnlyStartsADragOnTheHandle() {
        // A 44-point target around the smaller handle; a touch elsewhere on
        // the track never jumps pages.
        XCTAssertTrue(ReaderPageSliderGeometry.grabs(offset: 0))
        XCTAssertTrue(ReaderPageSliderGeometry.grabs(offset: -22))
        XCTAssertTrue(ReaderPageSliderGeometry.grabs(offset: 22))
        XCTAssertFalse(ReaderPageSliderGeometry.grabs(offset: 23))
        XCTAssertFalse(ReaderPageSliderGeometry.grabs(offset: -60))
    }

    func testReaderTopChromeUsesLargerTargetsAtRegularWidth() {
        XCTAssertEqual(ReaderChromeMetrics.topControlSize(isRegularWidth: false), 44)
        XCTAssertEqual(ReaderChromeMetrics.topControlSize(isRegularWidth: true), 56)
    }

    func testRTLCollectionOrderKeepsPageIdentityExplicit() {
        let preferences = ReaderPreferences()
        let units = ReaderPagePlanner.units(pages: pages, preferences: preferences, landscape: false)
        let chronologicalPages = units.map(\.firstPage)

        XCTAssertEqual(ReaderCollectionOrder.displayUnits(units, mode: .pagedRightToLeft).map(\.firstPage), Array(chronologicalPages.reversed()))
        XCTAssertEqual(ReaderCollectionOrder.displayUnits(units, mode: .pagedLeftToRight).map(\.firstPage), chronologicalPages)
        XCTAssertEqual(ReaderCollectionOrder.displayUnits(units, mode: .verticalContinuous).map(\.firstPage), chronologicalPages)
    }

    func testRTLInitialPositionFindsRequestedPageAfterOrderReversal() {
        let units = (0..<5).map { page in
            ReaderDisplayUnit(segments: [PageSegment(pageIndex: page, normalizedCrop: CGRect(x: 0, y: 0, width: 1, height: 1))])
        }
        let rtl = ReaderCollectionOrder.displayUnits(units, mode: .pagedRightToLeft)
        XCTAssertEqual(ReaderInitialPosition.displayIndex(for: 1, in: rtl), 3)
        XCTAssertEqual(rtl[3].firstPage, 1)
    }

    func testVerticalVisiblePageUsesReadingLineNearTop() {
        let point = ReaderVisiblePageReference.point(
            bounds: CGRect(x: 0, y: 0, width: 390, height: 800),
            contentOffset: CGPoint(x: 0, y: 1_000),
            mode: .verticalContinuous
        )

        XCTAssertEqual(point.x, 195)
        XCTAssertEqual(point.y, 1_120)
    }

    func testPagedVisiblePageUsesViewportCenter() {
        let point = ReaderVisiblePageReference.point(
            bounds: CGRect(x: 0, y: 0, width: 390, height: 800),
            contentOffset: CGPoint(x: 390, y: 0),
            mode: .pagedLeftToRight
        )

        XCTAssertEqual(point.x, 585)
        XCTAssertEqual(point.y, 400)
    }
}
