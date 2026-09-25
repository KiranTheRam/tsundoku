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
    func downloadedCheckpointIsLabeledAndCompared() throws {
        let conflict = try #require(ReaderProgressConflictPolicy.conflict(
            localOneBasedPage: 30,
            sourceOneBasedPage: 12,
            sourceCompleted: false,
            sourceOrigin: .downloadedCopy,
            pageCount: 50
        ))

        #expect(conflict.source.label == "Downloaded copy")
        #expect(conflict.source.zeroBasedPage == 11)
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
    func defaultResumeKeepsExistingPrecedenceWhenThereIsNoConflict() {
        #expect(ReaderProgressConflictPolicy.defaultPage(
            localOneBasedPage: 7,
            sourceOneBasedPage: 10,
            sourceCompleted: false,
            pageCount: 20
        ) == 6)
        #expect(ReaderProgressConflictPolicy.defaultPage(
            localOneBasedPage: nil,
            sourceOneBasedPage: 10,
            sourceCompleted: false,
            pageCount: 20
        ) == 9)
    }
}
