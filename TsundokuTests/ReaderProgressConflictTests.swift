import Testing
@testable import Tsundoku

struct ReaderProgressConflictTests {
    @Test
    func differentTsundokuAndProviderPagesRequireAChoice() throws {
        let conflict = try #require(ReaderProgressConflictPolicy.conflict(
            localOneBasedPage: 18,
            sourceOneBasedPage: 9,
            sourceCompleted: false,
            sourceOrigin: .provider("Kavita"),
            pageCount: 40
        ))

        #expect(conflict.local.label == "Tsundoku")
        #expect(conflict.local.oneBasedPage == 18)
        #expect(conflict.source.label == "Kavita")
        #expect(conflict.source.oneBasedPage == 9)
    }

    @Test
    func pendingCheckpointRepresentsTsundokuProgress() throws {
        let conflict = try #require(ReaderProgressConflictPolicy.conflict(
            localOneBasedPage: 5,
            sourceOneBasedPage: 2,
            sourceCompleted: false,
            sourceOrigin: .provider("Kavita"),
            pageCount: 20
        ))

        #expect(conflict.local.oneBasedPage == 5)
    }

    @Test
    func matchingOrClampedPagesDoNotInterruptReading() {
        #expect(ReaderProgressConflictPolicy.conflict(
            localOneBasedPage: 12,
            sourceOneBasedPage: 12,
            sourceCompleted: false,
            sourceOrigin: .provider("Kavita"),
            pageCount: 20
        ) == nil)
        #expect(ReaderProgressConflictPolicy.conflict(
            localOneBasedPage: 500,
            sourceOneBasedPage: 300,
            sourceCompleted: true,
            sourceOrigin: .provider("Kavita"),
            pageCount: 200
        ) == nil)
    }

    @Test
    func offlineCatalogPageIsOnlyAFallback() {
        #expect(ReaderResumeLocation.resolve(
            remote: nil, pending: nil, saved: nil, historyPage: 7, historyDate: nil, offlineFallbackPage: 10
        ).page == 7)
        #expect(ReaderResumeLocation.resolve(
            remote: nil, pending: nil, saved: nil, historyPage: nil, historyDate: nil, offlineFallbackPage: 10
        ).page == 10)
    }
}
