import Foundation
import Testing
@testable import Tsundoku

@Suite("Reader preloading")
struct ReaderPreloadTests {
    @Test("Vertical scrolling keeps a wider preload window than paged reading")
    func forwardPreloadWindow() {
        #expect(
            ReaderPreloadPlanner.displayIndexes(around: 10, unitCount: 30, mode: .pagedLeftToRight)
                == [11, 12, 13, 14, 15, 16, 9, 8]
        )
        #expect(
            ReaderPreloadPlanner.displayIndexes(around: 10, unitCount: 30, mode: .verticalContinuous)
                == [11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 9, 8, 7]
        )
    }

    @Test("Color-page cache retains a fast-fling working set")
    func colorPageCachePolicy() {
        #expect(PageMemoryCachePolicy.compressedByteLimit == 192 * 1024 * 1024)
        #expect(PageMemoryCachePolicy.decodedByteLimit == 256 * 1024 * 1024)
        #expect(PageMemoryCachePolicy.decodedCountLimit == 24)
    }

    @Test("RTL preloads toward decreasing display indexes")
    func rightToLeftPreloadWindow() {
        #expect(
            ReaderPreloadPlanner.displayIndexes(around: 10, unitCount: 30, mode: .pagedRightToLeft)
                == [9, 8, 7, 6, 5, 4, 11, 12]
        )
    }

    @Test("Preload window is clamped at book boundaries")
    func clampedPreloadWindow() {
        #expect(
            ReaderPreloadPlanner.displayIndexes(around: 0, unitCount: 4, mode: .pagedLeftToRight)
                == [1, 2, 3]
        )
        #expect(ReaderPreloadPlanner.displayIndexes(around: 0, unitCount: 0, mode: .pagedLeftToRight).isEmpty)
    }

    @Test("Active preload window finishes before the newest position starts")
    func stablePreloadHandoff() {
        var state = ReaderPreloadSchedulingState()
        #expect(state.request(5) == 5)
        #expect(state.request(6) == nil)
        #expect(state.request(9) == nil)
        #expect(state.finish() == 9)
        #expect(state.finish() == nil)
        #expect(state.request(10) == 10)
    }

    @Test("Byte progress handles known and unknown response lengths")
    func byteProgress() {
        #expect(PageLoadingProgress.fraction(totalBytesWritten: 25, expectedBytes: 100) == 0.25)
        #expect(PageLoadingProgress.fraction(totalBytesWritten: 125, expectedBytes: 100) == 1)
        #expect(PageLoadingProgress.fraction(totalBytesWritten: 25, expectedBytes: -1) == nil)
    }

    @Test("Large-page progress updates are coalesced")
    func progressCoalescing() {
        #expect(!PageLoadingProgress.shouldEmit(previous: 0, next: 0))
        #expect(!PageLoadingProgress.shouldEmit(previous: 0.10, next: 0.12))
        #expect(PageLoadingProgress.shouldEmit(previous: 0.10, next: 0.15))
        #expect(PageLoadingProgress.shouldEmit(previous: 0.92, next: 1))
        #expect(PageLoadingProgress.shouldEmit(previous: 0.70, next: 0))
        #expect(PageLoadingProgress.shouldEmit(previous: nil, next: 0.2))
        #expect(PageLoadingProgress.shouldEmit(previous: 0.2, next: nil))
        #expect(!PageLoadingProgress.shouldEmit(previous: nil, next: nil))
    }

    @Test("Visible page loads retry transient transport failures")
    func visiblePageRetryPolicy() {
        #expect(PageLoadRetryPolicy.shouldRetry(URLError(.timedOut), attempt: 1, priority: .visible))
        #expect(PageLoadRetryPolicy.shouldRetry(URLError(.timedOut), attempt: 2, priority: .visible))
        #expect(!PageLoadRetryPolicy.shouldRetry(URLError(.timedOut), attempt: 3, priority: .visible))
        #expect(!PageLoadRetryPolicy.shouldRetry(URLError(.timedOut), attempt: 1, priority: .prefetch))
        #expect(!PageLoadRetryPolicy.shouldRetry(URLError(.cancelled), attempt: 1, priority: .visible))
    }

    @Test("Late progress cannot replace a finished page")
    func terminalPagePresentation() {
        var loadedPage = ReaderPagePresentationGate()
        #expect(loadedPage.acceptsProgress)
        loadedPage.finish()
        #expect(!loadedPage.acceptsProgress)

        var failedPage = ReaderPagePresentationGate()
        failedPage.finish()
        #expect(!failedPage.acceptsProgress)
    }
}
