import CoreGraphics
import Foundation
import Testing
@testable import Tsundoku

struct ReaderBoundaryNavigationTests {
    @Test func leftToRightAndVerticalTrailingOverscrollContinueForward() {
        #expect(ReaderBoundaryNavigation.requestedNext(
            mode: .pagedLeftToRight,
            offset: 1_037,
            minimumOffset: 0,
            maximumOffset: 1_000
        ) == true)
        #expect(ReaderBoundaryNavigation.requestedNext(
            mode: .verticalContinuous,
            offset: 1_037,
            minimumOffset: 0,
            maximumOffset: 1_000
        ) == true)
    }

    @Test func rightToLeftLeadingOverscrollContinuesForward() {
        #expect(ReaderBoundaryNavigation.requestedNext(
            mode: .pagedRightToLeft,
            offset: -37,
            minimumOffset: 0,
            maximumOffset: 1_000
        ) == true)
        #expect(ReaderBoundaryNavigation.requestedNext(
            mode: .pagedRightToLeft,
            offset: 1_037,
            minimumOffset: 0,
            maximumOffset: 1_000
        ) == false)
    }

    @Test func ordinaryScrollingDoesNotRequestAnotherBook() {
        #expect(ReaderBoundaryNavigation.requestedNext(
            mode: .pagedLeftToRight,
            offset: 1_035,
            minimumOffset: 0,
            maximumOffset: 1_000
        ) == nil)
        #expect(ReaderBoundaryNavigation.requestedNext(
            mode: .pagedLeftToRight,
            offset: 500,
            minimumOffset: 0,
            maximumOffset: 1_000
        ) == nil)
    }

    @Test func oneBoundaryGestureProducesOnlyOneRequestUntilItFinishes() {
        var state = ReaderBoundaryRequestState()
        let firstRequest = state.begin()
        let duplicateRequest = state.begin()
        #expect(firstRequest)
        #expect(!duplicateRequest)
        state.finish()
        let retryRequest = state.begin()
        #expect(retryRequest)
    }

    @Test func outgoingFinalPageIsACompletedProgressCheckpoint() {
        let serverID = ServerID()
        let book = Book(
            key: BookKey(serverID: serverID, remoteID: "chapter-1"),
            seriesKey: SeriesKey(serverID: serverID, remoteID: "series-1"),
            title: "Chapter 1",
            number: "1",
            numberSort: 1,
            sizeBytes: 0,
            fileHash: "hash",
            mediaType: "application/zip",
            pageCount: 20,
            readPage: nil,
            completed: false,
            readProgressModifiedAt: nil,
            lastModified: nil
        )

        let checkpoint = ReaderBookTransitionPolicy.outgoingCheckpoint(
            book: book,
            currentPage: 19,
            pageCount: 20
        )

        #expect(checkpoint.page == 20)
        #expect(checkpoint.completed)
        #expect(checkpoint.remoteContext == book.remoteContext)
    }

    @Test func boundaryTransitionsEnterAtTheContinuousReadingEdge() {
        #expect(ReaderBookTransitionPolicy.destinationPage(next: true, pageCount: 20) == 0)
        #expect(ReaderBookTransitionPolicy.destinationPage(next: false, pageCount: 20) == 19)
        #expect(ReaderBookTransitionPolicy.destinationPage(next: true, pageCount: 0) == 0)
        #expect(ReaderBookTransitionPolicy.destinationPage(next: false, pageCount: 0) == 0)
    }

    @Test func lateOutgoingReaderCallbacksCannotMutateTheIncomingBook() {
        #expect(ReaderBookCallbackGate.accepts(
            hostedBookID: "chapter-1",
            currentBookID: "chapter-1"
        ))
        #expect(!ReaderBookCallbackGate.accepts(
            hostedBookID: "chapter-1",
            currentBookID: "chapter-2"
        ))
    }

    @Test func bookTransitionMovesInTheReadingDirectionAndReversesCleanly() {
        #expect(ReaderBookTransitionMotion.insertionEdge(
            mode: .pagedLeftToRight,
            next: true
        ) == .trailing)
        #expect(ReaderBookTransitionMotion.insertionEdge(
            mode: .pagedLeftToRight,
            next: false
        ) == .leading)
        #expect(ReaderBookTransitionMotion.insertionEdge(
            mode: .pagedRightToLeft,
            next: true
        ) == .leading)
        #expect(ReaderBookTransitionMotion.insertionEdge(
            mode: .pagedRightToLeft,
            next: false
        ) == .trailing)
        #expect(ReaderBookTransitionMotion.insertionEdge(
            mode: .verticalContinuous,
            next: true
        ) == .bottom)
        #expect(ReaderBookTransitionMotion.insertionEdge(
            mode: .verticalContinuous,
            next: false
        ) == .top)
    }

    @Test func transitionNoticeIdentifiesChapterOrVolumeAndDirection() {
        let nextVolume = ReaderBookTransitionNotice(
            next: true,
            book: transitionBook(title: "Volume 2", progressUnit: .volume)
        )
        let previousChapter = ReaderBookTransitionNotice(
            next: false,
            book: transitionBook(title: "Chapter 14", progressUnit: .chapter)
        )

        #expect(nextVolume.heading == "Continued to Next Volume")
        #expect(nextVolume.destinationTitle == "Volume 2")
        #expect(previousChapter.heading == "Returned to Previous Chapter")
        #expect(previousChapter.destinationTitle == "Chapter 14")
    }

    private func transitionBook(
        title: String,
        progressUnit: TrackerProgressUnit
    ) -> Book {
        let serverID = ServerID()
        return Book(
            key: BookKey(serverID: serverID, remoteID: title),
            seriesKey: SeriesKey(serverID: serverID, remoteID: "series-1"),
            title: title,
            number: "2",
            numberSort: 2,
            sizeBytes: 0,
            fileHash: "hash",
            mediaType: "application/zip",
            pageCount: 20,
            readPage: nil,
            completed: false,
            readProgressModifiedAt: nil,
            lastModified: nil,
            trackerProgressUnit: progressUnit
        )
    }

    @Test func boundaryPullMeasuresOverscrollPastEitherEdge() {
        #expect(ReaderBoundaryPull.measure(offset: 500, minimumOffset: 0, maximumOffset: 1_000, threshold: 36) == nil)
        #expect(ReaderBoundaryPull.measure(offset: 1_000.3, minimumOffset: 0, maximumOffset: 1_000, threshold: 36) == nil)

        let end = ReaderBoundaryPull.measure(offset: 1_018, minimumOffset: 0, maximumOffset: 1_000, threshold: 36)
        #expect(end?.next == true)
        #expect(end?.distance == 18)
        #expect(end?.progress == 0.5)
        #expect(end?.isArmed == false)

        let start = ReaderBoundaryPull.measure(offset: -50, minimumOffset: 0, maximumOffset: 1_000, threshold: 36)
        #expect(start?.next == false)
        #expect(start?.progress == 1)
        #expect(start?.isArmed == true)
    }

    @Test func boundaryArrowBendsFromALineIntoAChevronFacingThePull() {
        let rect = CGRect(x: 0, y: 0, width: 46, height: 20)
        let flat = ReaderBoundaryArrowShape(bend: 0, pointsUp: true).path(in: rect).boundingRect
        #expect(flat.height < 0.01)
        #expect(abs(flat.width - 46) < 0.01, "A flat bar spans the full width")

        let up = ReaderBoundaryArrowShape(bend: 1, pointsUp: true).path(in: rect)
        let angle = ReaderBoundaryArrowShape.maximumAngle
        // Each half keeps its length, so the ends draw inward as it bends.
        #expect(abs(up.boundingRect.width - 46 * cos(angle)) < 0.01)
        #expect(abs(up.boundingRect.height - 23 * sin(angle)) < 0.01)
        // An upward arrow's ends sit lower than its apex.
        #expect((up.currentPoint?.y ?? 0) > rect.midY)
        let down = ReaderBoundaryArrowShape(bend: 1, pointsUp: false).path(in: rect)
        #expect((down.currentPoint?.y ?? 0) < rect.midY)
        // A gentle chevron, not a sharp one.
        #expect(angle < .pi / 6)
    }

    @Test func boundaryArrowIsClearlyVisibleEarlyInThePull() {
        #expect(ReaderBoundaryPullLayout.opacity(progress: 0) >= 0.5)
        #expect(ReaderBoundaryPullLayout.opacity(progress: 0.34) > 0.9)
        #expect(ReaderBoundaryPullLayout.opacity(progress: 1) == ReaderBoundaryPullLayout.opacity(progress: 0.5))
    }

    @Test func boundaryArrowStaysClearOfTheDynamicIslandAndHomeIndicator() {
        // Small pulls hug the safe area instead of hiding under the island.
        #expect(ReaderBoundaryPullLayout.edgeOffset(distance: 30, safeInset: 62) == 72)
        // A long pull centres the arrow in the revealed gap.
        #expect(ReaderBoundaryPullLayout.edgeOffset(distance: 180, safeInset: 62) == 90)
        #expect(ReaderBoundaryPullLayout.edgeOffset(distance: 400, safeInset: 62) == 96)
        // The bottom edge only clears the home indicator.
        #expect(ReaderBoundaryPullLayout.edgeOffset(distance: 10, safeInset: 0) == 20)
        #expect(ReaderBoundaryPullLayout.edgeOffset(distance: 80, safeInset: 0) == 40)
    }
}
