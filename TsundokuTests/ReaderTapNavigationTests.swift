import CoreGraphics
import Testing
@testable import Tsundoku

struct ReaderTapNavigationTests {
    @Test func disabledEdgesToggleControlsInBothDirections() {
        for direction in PagedDirection.allCases {
            for x: CGFloat in [0, 1, 200, 399, 400] {
                #expect(ReaderTapNavigation.action(
                    direction: direction, edgeTapPageTurns: false, x: x, width: 400
                ) == .toggleChrome)
            }
        }
    }

    @Test func verticalTapsNeverNavigate() {
        #expect(ReaderTapNavigation.action(direction: nil, edgeTapPageTurns: true, x: 1, width: 400) == .toggleChrome)
        #expect(ReaderTapNavigation.action(direction: nil, edgeTapPageTurns: true, x: 200, width: 400) == .toggleChrome)
        #expect(ReaderTapNavigation.action(direction: nil, edgeTapPageTurns: true, x: 399, width: 400) == .toggleChrome)
    }

    @Test func leftToRightEdgesFollowPhysicalDirection() {
        #expect(ReaderTapNavigation.action(direction: .leftToRight, edgeTapPageTurns: true, x: 1, width: 400) == .previousPage)
        #expect(ReaderTapNavigation.action(direction: .leftToRight, edgeTapPageTurns: true, x: 399, width: 400) == .nextPage)
        #expect(ReaderTapNavigation.action(direction: .leftToRight, edgeTapPageTurns: true, x: 200, width: 400) == .toggleChrome)
    }

    @Test func rightToLeftEdgesFollowPhysicalDirection() {
        #expect(ReaderTapNavigation.action(direction: .rightToLeft, edgeTapPageTurns: true, x: 1, width: 400) == .nextPage)
        #expect(ReaderTapNavigation.action(direction: .rightToLeft, edgeTapPageTurns: true, x: 399, width: 400) == .previousPage)
        #expect(ReaderTapNavigation.action(direction: .rightToLeft, edgeTapPageTurns: true, x: 200, width: 400) == .toggleChrome)
    }

    @Test func horizontalContentOffsetDoesNotTurnCenterTapIntoEdgeTap() {
        let viewportX = ReaderTapNavigation.viewportX(contentX: 1_400, boundsMinX: 1_200)
        #expect(viewportX == 200)
        #expect(ReaderTapNavigation.action(direction: .rightToLeft, edgeTapPageTurns: true, x: viewportX, width: 400) == .toggleChrome)
    }
}
