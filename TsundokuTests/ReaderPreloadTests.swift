import Foundation
import Testing
@testable import Tsundoku

@Suite("Reader preloading")
struct ReaderPreloadTests {
    @Test func visibleWaiterPromotesExistingTransferAndRetries() async {
        let priority = PageTransferPriority(.prefetch)
        let task = URLSession.shared.downloadTask(with: URL(string: "https://example.invalid/page")!)
        defer { task.cancel() }
        priority.attach(task)
        #expect(task.priority == URLSessionTask.lowPriority)
        priority.promote()
        await priority.waitForPromotion()
        #expect(task.priority == URLSessionTask.highPriority)
        #expect(PageLoadRetryPolicy.shouldRetry(URLError(.timedOut), attempt: 1, priority: priority.value))
        #expect(priority.value.attemptTimeout == .seconds(30))
    }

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

    @Test func overlappingWindowsKeepNearPagesAndOnlyAddNewDistantPages() {
        var window = ReaderPreloadWindow()
        func advance(_ index: Int, _ mode: ReaderMode = .verticalContinuous) -> [Int] {
            let indexes = ReaderPreloadPlanner.displayIndexes(around: index, unitCount: 100, mode: mode)
            return window.advance(to: index, indexes: indexes)
        }
        #expect(Set(advance(10)) == Set(7...20).subtracting([10]))
        #expect(advance(11) == [12, 13, 14, 10, 9, 8, 21])
        #expect(advance(10) == [11, 12, 13, 9, 8, 7])
        #expect(Set(advance(60)) == Set(57...70).subtracting([60]))
        window = ReaderPreloadWindow()
        #expect(advance(60).count == 13)
        window = ReaderPreloadWindow()
        #expect(advance(40, .pagedRightToLeft).count == 8)
        #expect(advance(39, .pagedRightToLeft) == [38, 37, 36, 40, 41, 33])
    }

    @Test func decodedBudgetKeepsNearbyPagesThroughOverflowAndReversal() {
        var budget = PageImageBudget(byteLimit: 30, countLimit: 4)
        budget.prioritize(["current", "next", "previous", "far"])
        for key in ["current", "previous", "next"] {
            let evicted = budget.admit(key, cost: 10) { _ in true }
            #expect(evicted.isEmpty)
        }
        let distant = budget.admit("far", cost: 10) { _ in true }
        #expect(distant == ["far"])
        budget.prioritize(["previous", "earlier", "current", "next"])
        let reversed = budget.admit("earlier", cost: 10) { _ in true }
        #expect(reversed == ["next"])
        let tooLarge = budget.admit("wide", cost: 31) { _ in true }
        #expect(tooLarge == ["wide"])
        let afterPressure = budget.admit("next", cost: 10) { $0 != "current" }
        #expect(afterPressure.isEmpty)
    }

    @Test func decodedBudgetHonorsCountAndVariablePageSizes() {
        var budget = PageImageBudget(byteLimit: 30, countLimit: 3)
        for key in ["oldest", "second", "third"] {
            let evicted = budget.admit(key, cost: 8) { _ in true }
            #expect(evicted.isEmpty)
        }
        let countEviction = budget.admit("fourth", cost: 1) { _ in true }
        #expect(countEviction == ["oldest"])
        budget.prioritize(["large", "fourth"])
        let costEviction = budget.admit("large", cost: 25) { _ in true }
        #expect(costEviction == ["second", "third"])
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

    @Test("A transfer cancelled before URLSession starts resumes its caller")
    func cancellationBeforeTransferStart() async {
        let gate = ReaderTransferGate()
        let transfer = PageTransferSession()
        let task = Task {
            await gate.wait()
            return try await transfer.data(
                for: URLRequest(url: URL(string: "https://example.invalid/page")!),
                priority: URLSessionTask.highPriority,
                progress: { _ in }
            )
        }

        task.cancel()
        await gate.open()

        await #expect(throws: CancellationError.self) {
            try await task.value
        }
    }

    @Test("Concurrent transfers share one URLSession task namespace")
    func concurrentTransferIdentifiersAreUnique() async {
        let transfer = PageTransferSession()
        let request = URLRequest(url: URL(string: "https://example.invalid/page")!)
        let identifiers = await withTaskGroup(of: Int.self, returning: [Int].self) { group in
            for _ in 0..<24 {
                group.addTask {
                    transfer.taskIdentifierForTesting(request: request)
                }
            }
            var values: [Int] = []
            for await value in group { values.append(value) }
            return values
        }

        #expect(identifiers.count == 24)
        #expect(Set(identifiers).count == identifiers.count)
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

private actor ReaderTransferGate {
    private var isOpen = false
    private var continuation: CheckedContinuation<Void, Never>?

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func open() {
        isOpen = true
        continuation?.resume()
        continuation = nil
    }
}
